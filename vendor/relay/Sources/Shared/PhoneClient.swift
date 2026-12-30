import dnssd
import Foundation
import Network

/// The phone's side: find the paired Mac, stay connected and hold what it last sent.
@MainActor final class PhoneClient: ObservableObject {
    enum Stage: Equatable { case unpaired, searching, connected }
    enum Trouble: Equatable { case localNetwork, notFound, version }
    @Published private(set) var stage: Stage
    @Published private(set) var trouble: Trouble?
    @Published private(set) var rows: [PhoneRow] = []
    @Published private(set) var state = PhoneState()
    private(set) var key: PairKey?
    /// Skips the search. For tests and the simulator.
    var address: NWEndpoint?
    /// The key works now but will be gone after a restart.
    @Published private(set) var unsaved = false
    private let save: (PairKey?) -> Bool
    private var running = false
    private var browser: NWBrowser?
    private var channel: PhoneChannel<MacMessage,PhoneMessage>?
    /// Places that carried the right name but did not let me in. Others with that name go first.
    private var refused: Set<NWEndpoint> = []
    private var beat: Task<Void,Never>?
    private var hint: Task<Void,Never>?
    private var retry: Task<Void,Never>?
    private var expiry: Task<Void,Never>?
    /// Sent back to the Mac, which has not confirmed it yet. Whatever still arrives was meant for the time before.
    /// This outlives a lost connection, because the Mac may never have heard it.
    private var leaving = false

    init(key: PairKey?, save: @escaping (PairKey?) -> Bool) {
        self.key = key
        self.save = save
        stage = key == nil ? .unpaired : .searching
    }
    /// False when the text is not a pairing code.
    @discardableResult func pair(_ text: String) -> Bool {
        guard let key = PairKey(text) else { return false }
        guard key != self.key else { start(); return true }
        disconnect()
        leaving = false
        self.key = key
        unsaved = !save(key)
        clear()
        start()
        return true
    }
    func forget() {
        stop()
        leaving = false
        key = nil
        unsaved = false
        _ = save(nil)
        stage = .unpaired
    }
    func start() {
        guard key != nil else { return }
        running = true
        if channel == nil { search() }
    }
    /// Tells the Mac at once and leaves nothing on the screen, which the system pictures for the app switcher.
    func stop() {
        running = false
        disconnect()
        clear()
        if key != nil { stage = .searching }
    }
    func shorter(_ id: UUID) { channel?.send(.shorter(id)) }
    func longer(_ id: UUID) { channel?.send(.longer(id)) }
    func open(_ id: UUID) { channel?.send(.open(id)) }
    func show(_ id: UUID) { channel?.send(.show(id)) }
    /// Brings the prompt to this phone.
    func take() { channel?.send(.take) }
    /// Sends it back to the Mac. This screen is empty at once, without waiting for an answer.
    func give() {
        guard stage == .connected, state.here, let channel else { return }
        leaving = true
        channel.send(.give)
        rows = []; state = PhoneState(here:false)
    }
    private func clear() {
        expiry?.cancel(); expiry = nil
        if !rows.isEmpty { rows = [] }
        if state != PhoneState() { state = PhoneState() }
    }

    private func disconnect() {
        trouble = nil
        retry?.cancel(); retry = nil
        hint?.cancel(); hint = nil
        beat?.cancel(); beat = nil
        browser?.cancel(); browser = nil
        if let channel {
            channel.closed = {}
            self.channel = nil
            if channel.ready { channel.send(.bye,last:true) } else { channel.close() }
        }
    }
    private func search() {
        guard running, let key, browser == nil, channel == nil else { return }
        stage = .searching
        if let address { connect(to:address,key:key); return }
        let plain = NWParameters()
        plain.includePeerToPeer = true
        let browser = NWBrowser(for:.bonjour(type:PhoneLink.service,domain:nil),using:plain)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                // The system is asking, or the answer was no. It goes on by itself once access is given.
                case .waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))): self.trouble = .localNetwork
                case .ready: if self.trouble == .localNetwork { self.trouble = nil; self.explainLater() }
                case .failed: self.searchAgain()
                default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results,_ in
            MainActor.assumeIsolated {
                guard let self, self.channel == nil else { return }
                let mine = results.map(\.endpoint).filter {
                    // The system adds a number when a name is still taken from a moment ago.
                    if case .service(let name,_,_,_) = $0 { return name == key.service || name.hasPrefix(key.service + " (") }
                    return false
                }
                guard let any = mine.first else { return }
                let fresh = mine.first { !self.refused.contains($0) }
                if fresh == nil { self.refused = [] }
                self.connect(to:fresh ?? any,key:key)
            }
        }
        browser.start(queue:.main)
        if hint == nil { explainLater() }
    }
    private func explainLater() {
        hint?.cancel()
        hint = Task { [weak self] in
            try? await Task.sleep(for:.seconds(8))
            guard let self, !Task.isCancelled, self.stage != .connected else { return }
            if self.trouble == nil { self.trouble = .notFound }
        }
    }
    private func searchAgain() {
        browser?.cancel(); browser = nil
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(700))
            guard let self, !Task.isCancelled else { return }
            self.search()
        }
    }
    private func connect(to endpoint: NWEndpoint, key: PairKey) {
        let channel = PhoneChannel<MacMessage,PhoneMessage>(NWConnection(to:endpoint,using:PhoneLink.parameters(key,nearby:true)),limit:4_000_000)
        self.channel = channel
        retry?.cancel(); retry = nil
        channel.opened = { [weak channel] in channel?.send(.hello(version:PhoneLink.version)) }
        channel.received = { [weak self] in self?.handle($0) }
        channel.closed = { [weak self,weak channel] in
            guard let self else { return }
            if channel?.garbled == true { self.trouble = .version }
            self.channel = nil
            if self.stage == .connected { self.refused = [] } else { self.refused.insert(endpoint) }
            self.beat?.cancel(); self.beat = nil
            if self.running { self.stage = .searching; self.expireLater(); self.searchAgain() }
        }
        channel.start()
    }
    private func expireLater() {
        guard expiry == nil else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for:.seconds(PhoneLink.keeps))
            guard let self, !Task.isCancelled else { return }
            self.clear()
        }
    }
    private func handle(_ message: MacMessage) {
        switch message {
        case .welcome(let version):
            if version != PhoneLink.version { trouble = .version }
        case .update(let update):
            if leaving {
                guard !update.state.here else {
                    // A new connection, and the Mac still thinks the conversation is here. Say it again.
                    if stage != .connected { settled(); channel?.send(.give) }
                    return
                }
                leaving = false
            }
            var known = Dictionary(rows.map { ($0.id,$0) },uniquingKeysWith:{ _,new in new })
            for row in update.rows { known[row.id] = row }
            let next = (update.order ?? rows.map(\.id)).compactMap { known[$0] }
            if next != rows { rows = next }
            if state != update.state { state = update.state }
            if stage != .connected { settled() }
        case .beat: break
        }
    }
    /// The first beat tells the Mac that this phone is ready to show the prompt.
    private func settled() {
        stage = .connected
        trouble = nil
        expiry?.cancel(); expiry = nil
        hint?.cancel(); hint = nil
        // Looking for devices costs battery and slows the connection.
        browser?.cancel(); browser = nil
        beat = Task { [weak self] in
            while !Task.isCancelled {
                self?.channel?.send(.beat)
                try? await Task.sleep(for:.seconds(PhoneLink.beat))
            }
        }
    }
}
