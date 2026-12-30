import CryptoKit
import Foundation
import Network
import Security

/// The secret both devices share. The Mac makes it, and the phone reads it once from a QR code.
/// It is long and random because anyone who records the traffic could try short codes at leisure.
struct PairKey: Equatable, Codable {
    /// Without I, L, O and U, which are easy to misread.
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let length = 20
    static let scheme = "relayprompt"
    let code: String

    static func random() -> PairKey {
        var source = SystemRandomNumberGenerator()
        return PairKey(code:String((0..<length).map { _ in letters.randomElement(using:&source)! }))
    }
    private init(code: String) { self.code = code }
    /// Accepts the link in the QR code, or the code typed with any spacing.
    init?(_ text: String) {
        let link = Self.scheme + "://pair/"
        let entered = text.trimmed
        let body = entered.lowercased().hasPrefix(link) ? String(entered.dropFirst(link.count)) : entered
        let letters = body.uppercased().filter { !$0.isWhitespace && $0 != "-" }
            .map { $0 == "O" ? "0" : $0 == "I" || $0 == "L" ? "1" : $0 }
        guard letters.count == Self.length, letters.allSatisfy(Self.letters.contains) else { return nil }
        code = String(letters)
    }
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let key = PairKey(text) else { throw CocoaError(.coderInvalidValue) }
        self = key
    }
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(code)
    }
    var grouped: String {
        stride(from:0,to:code.count,by:5).map { String(Array(code)[$0..<min($0+5,code.count)]) }.joined(separator:"-")
    }
    var link: String { Self.scheme + "://pair/" + grouped }
    private func derived(_ purpose: String) -> Data {
        Data(HKDF<SHA256>.deriveKey(inputKeyMaterial:SymmetricKey(data:Data(code.utf8)),
                                    info:Data("relay phone link 1 \(purpose)".utf8),outputByteCount:32).withUnsafeBytes { Data($0) })
    }
    /// The name announced on the network. It tells the phone which Mac is mine without giving away the key.
    var service: String { "Relay-" + derived("name").prefix(4).map { String(format:"%02X",$0) }.joined() }
    /// Enough to compare two screens by eye.
    var ending: String { String(code.suffix(5)) }
    var secret: Data { derived("encryption") }
}

enum PhoneLink {
    static let version = 3
    static let service = "_relay-prompt._tcp"
    /// Nothing heard for this long means the other side is gone.
    static let silence = 5.0
    static let beat = 1.5
    /// How long the phone keeps its text after losing the Mac. It may come right back, but the prompt may also have moved meanwhile.
    static var keeps = 10.0

    /// Encrypted with the shared key, and only that. There is no certificate to fall back to.
    /// `nearby` also uses the direct Wi-Fi link between Apple devices, for networks that keep devices apart.
    static func parameters(_ key: PairKey, nearby: Bool) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        func bytes(_ data: Data) -> __DispatchData { data.withUnsafeBytes { DispatchData(bytes:$0) } as __DispatchData }
        sec_protocol_options_set_min_tls_protocol_version(options,.TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options,.TLSv12)
        sec_protocol_options_add_pre_shared_key(options,bytes(key.secret),bytes(Data(service.utf8)))
        sec_protocol_options_append_tls_ciphersuite(options,cipher)
        sec_protocol_options_set_verify_block(options,{ _,_,done in done(false) },.main)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let result = NWParameters(tls:tls,tcp:tcp)
        result.includePeerToPeer = nearby
        return result
    }
    /// A fresh key for every connection, so an old recording stays unreadable even if the pairing code leaks later.
    static let cipher = tls_ciphersuite_t(rawValue:UInt16(TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256))!
}

/// One row of the conversation as the phone shows it.
struct PhoneRow: Codable, Equatable, Identifiable {
    enum Mark: String, Codable { case none, question, joined }
    struct Answer: Codable, Equatable {
        let id: UUID
        var text: String
        var more = ""
        /// The same with the marks for bold. An earlier version of the phone app only knows the plain text.
        var marked: String?, markedMore: String?
        var talk: Interjection?
        /// How far I have read it aloud.
        var recital = Recital()
        var notice: String?
        /// These words belong to a question that only comes close to this one.
        var close = false
        var writing = false
        /// 加长 makes sense here.
        var adjustable = false
        var shortened = false
        /// Chosen while the answer was still being written.
        var queuedShort = false, queuedLong = false
        /// The other side asked me to go on.
        var invited = false
        /// A short word about the answer above it.
        var aside = false
        /// It has been made longer twice, and that is the limit.
        var full: Bool?
    }
    let id: UUID
    var text: String
    var mark = Mark.none
    var note: String?
    var answer: Answer?
}

struct PhoneState: Codable, Equatable {
    /// Why that answer is up. One that came by itself never moves someone who is looking back.
    enum Cause: String, Codable { case heard, asked, opened }
    /// The prompt is on this phone. While it is on the Mac nothing of the conversation is sent.
    var here = true
    var listening = false
    /// One line about the sound or a held question. Empty when there is nothing to say.
    var caption = ""
    /// The row whose answer I am reading.
    var reading: UUID?
    var cause = Cause.heard
    /// The other side has taken over, so the feed can move on.
    var taken = false
}

/// Mac to phone. Only rows that changed are sent, and the order only when it changed.
struct PhoneUpdate: Codable, Equatable {
    var state: PhoneState
    var order: [UUID]?
    var rows: [PhoneRow] = []
}
enum MacMessage: Codable, Equatable {
    case welcome(version:Int)
    case update(PhoneUpdate)
    case beat
}
enum PhoneMessage: Codable, Equatable {
    case hello(version:Int)
    case shorter(UUID), longer(UUID)
    /// Answer this passage, or go back to its answer.
    case open(UUID)
    /// Go to an answer that is already there. Never asks for a new one.
    case show(UUID)
    /// Bring the prompt here, or back to the Mac.
    case take, give
    case beat
    case bye
}

/// Works out the smallest update since the last one.
struct PhoneDiff {
    private var state: PhoneState?
    private var order: [UUID]?
    private var rows: [UUID:PhoneRow] = [:]
    mutating func update(_ next: PhoneState, _ list: [PhoneRow]) -> PhoneUpdate? {
        let ids = list.map(\.id)
        let changed = list.filter { rows[$0.id] != $0 }
        guard state != next || order != ids || !changed.isEmpty else { return nil }
        let result = PhoneUpdate(state:next,order:order == ids ? nil : ids,rows:changed)
        state = next
        order = ids
        rows = Dictionary(list.map { ($0.id,$0) },uniquingKeysWith:{ _,new in new })
        return result
    }
}

/// Messages over one connection: four bytes of length, then JSON.
@MainActor final class PhoneChannel<Incoming: Decodable, Outgoing: Encodable> {
    /// The longest message accepted, in bytes.
    private let limit: Int
    let connection: NWConnection
    var opened: () -> Void = {}
    var received: (Incoming) -> Void = { _ in }
    /// Called once, whatever ended it.
    var closed: () -> Void = {}
    private(set) var ready = false
    /// It ended because the other side sent something this version cannot read.
    private(set) var garbled = false
    /// The last message has not left yet. Newer state can wait and replace what has not been sent.
    private(set) var sending = 0
    var drained: () -> Void = {}
    private var over = false
    private var heard = Date()
    private var watch: Task<Void,Never>?

    init(_ connection: NWConnection, limit: Int) { self.connection = connection; self.limit = limit }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, !self.over else { return }
                switch state {
                case .ready:
                    self.ready = true
                    self.heard = Date()
                    self.opened()
                    self.readLength()
                // The side that called keeps waiting after the other one refused its key. Trying again cannot help.
                case .failed,.cancelled,.waiting(.tls): self.close()
                default: break
                }
            }
        }
        connection.start(queue:.main)
        heard = Date()
        // Covers a handshake that never finishes, a phone out of range and a laptop lid that closes.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for:.milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                if Date().timeIntervalSince(self.heard) > PhoneLink.silence { self.close() }
            }
        }
    }
    func send(_ message: Outgoing, last: Bool = false) {
        guard ready, !over else { return }
        // Dropping it quietly would leave an old screen that looks alive.
        guard let body = try? JSONEncoder().encode(message) else { close(); return }
        var data = withUnsafeBytes(of:UInt32(body.count).bigEndian) { Data($0) }
        data.append(body)
        sending += 1
        let connection = connection
        connection.send(content:data,completion:.contentProcessed { [weak self] problem in
            // After a goodbye nobody else may be holding this channel.
            if last { connection.cancel() }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sending -= 1
                if problem != nil || last { self.close() }
                else if self.sending == 0 { self.drained() }
            }
        })
    }
    func close() {
        guard !over else { return }
        over = true
        ready = false
        watch?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        closed()
    }
    private func readLength() {
        read(4) { [weak self] data in
            let count = data.reduce(0) { $0 << 8 | Int($1) }
            guard let self, count > 0, count <= self.limit else { self?.close(); return }
            self.read(count) { [weak self] body in
                guard let self else { return }
                guard let message = try? JSONDecoder().decode(Incoming.self,from:body) else { self.garbled = true; self.close(); return }
                self.received(message)
                self.readLength()
            }
        }
    }
    private func read(_ count: Int, then: @escaping @MainActor (Data) -> Void) {
        guard !over else { return }
        connection.receive(minimumIncompleteLength:count,maximumLength:count) { [weak self] data,_,_,problem in
            MainActor.assumeIsolated {
                guard let self, !self.over else { return }
                guard problem == nil, let data, data.count == count else { self.close(); return }
                self.heard = Date()
                then(data)
            }
        }
    }
}
