import AppKit
import Combine
import CoreImage.CIFilterBuiltins
import dnssd
import Network
import SwiftUI

/// The Mac's side: waits for the paired phone and, while the prompt is over there, keeps it showing what the prompt would show.
/// Only the conversation and the answers go over. An answer can quote saved material, but the library and the API keys stay here.
@MainActor final class PhoneHost: ObservableObject {
    enum Status: Equatable { case off, waiting, connected, failed(String) }
    @Published private(set) var status = Status.off
    @Published private(set) var key: PairKey?
    /// Something about the pairing I should know, although the connection itself may be fine.
    @Published private(set) var notice: String?
    var connected: Bool { status == .connected }
    /// The phone has said that it is ready to show the prompt.
    private(set) var showing = false
    /// Why phones cannot reach this Mac, kept while one is still connected.
    private var blocked: String?
    /// Beside the library and readable by this user only. The keychain would ask for the login password
    /// again after every rebuild of an app without a developer signature.
    private let file: URL
    private weak var workspace: Workspace?
    private var listener: NWListener?
    private var nearby = false
    /// Tests stay on this computer, so they never announce anything or need a system permission.
    var local = false
    var port: NWEndpoint.Port? { listener?.port }
    var cipher: tls_ciphersuite_t? {
        (channel?.connection.metadata(definition:NWProtocolTLS.definition) as? NWProtocolTLS.Metadata)
            .map { sec_protocol_metadata_get_negotiated_tls_ciphersuite($0.securityProtocolMetadata) }
    }
    private var widen: Task<Void,Never>?
    private var again: Task<Void,Never>?
    private typealias Channel = PhoneChannel<PhoneMessage,MacMessage>
    private var channel: Channel?
    /// Connected but not yet known to be my phone.
    private var guests: [Channel] = []
    private var diff = PhoneDiff()
    private var changes: AnyCancellable?
    private var pending: Task<Void,Never>?
    private var beat: Task<Void,Never>?
    private var activity: NSObjectProtocol?

    init(beside library: URL) { file = library.deletingLastPathComponent().appendingPathComponent("phone.json") }

    /// Picks up where the last launch left off.
    func resume(_ workspace: Workspace) {
        if UserDefaults.standard.bool(forKey:"phonePrompt") { turnOn(workspace) }
    }
    func turnOn(_ workspace: Workspace) {
        self.workspace = workspace
        do {
            if key == nil {
                let stored = FileManager.default.fileExists(atPath:file.path)
                if let saved = try? JSONDecoder().decode(PairKey.self,from:Data(contentsOf:file)) { key = saved }
                else {
                    try replaceKey()
                    if stored { notice = "原来的配对码读不出来，已经换成新的。手机要重新扫一次。" }
                }
            }
        } catch { status = .failed("配对码没能存到这台 Mac。看一下磁盘是不是满了，再打开这个开关。"); return }
        UserDefaults.standard.set(true,forKey:"phonePrompt")
        listen()
    }
    func turnOff() {
        UserDefaults.standard.set(false,forKey:"phonePrompt")
        close()
        blocked = nil; notice = nil
        status = .off
    }
    /// Locks out every phone that has the old code.
    func renew() {
        do { try replaceKey() } catch { notice = "新的配对码没能存到这台 Mac，现在用的还是旧码。看一下磁盘是不是满了，再试一次。"; return }
        notice = nil
        renewConnection()
    }
    /// Drops the phone without a word and waits for it again, like a network that went away.
    func renewConnection() {
        close()
        listen()
    }
    private func replaceKey() throws {
        let new = PairKey.random()
        let manager = FileManager.default
        try manager.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        // Closed to others from the first moment, then moved into place in one step.
        let fresh = file.appendingPathExtension("new")
        guard manager.createFile(atPath:fresh.path,contents:try JSONEncoder().encode(new),attributes:[.posixPermissions:0o600]),
              rename(fresh.path,file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        key = new
    }
    private func close() {
        widen?.cancel(); again?.cancel()
        listener?.cancel(); listener = nil
        for guest in guests { guest.close() }
        channel?.close()
        nearby = false
    }
    private func listen() {
        guard let key else { return }
        again?.cancel()
        listener?.cancel(); listener = nil
        do {
            let parameters = PhoneLink.parameters(key,nearby:nearby && !local)
            if local { parameters.requiredInterfaceType = .loopback }
            let made = try NWListener(using:parameters)
            if !local { made.service = NWListener.Service(name:key.service,type:PhoneLink.service) }
            made.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.admit(connection) }
            }
            made.stateUpdateHandler = { [weak self,weak made] state in
                MainActor.assumeIsolated {
                    guard let self, let made, self.listener === made else { return }
                    switch state {
                    case .ready:
                        self.blocked = nil
                        if !self.connected { self.status = .waiting }
                    case .waiting(let problem): self.report(problem)
                    case .failed(let problem): self.report(problem); self.retry()
                    default: break
                    }
                }
            }
            listener = made
            made.start(queue:.main)
        } catch {
            blocked = Self.retrying
            if !connected { status = .failed(Self.retrying) }
            retry()
            return
        }
        if !connected, blocked == nil { status = .waiting }
        widenLater()
    }
    private func widenLater() {
        widen?.cancel()
        guard !nearby, !local else { return }
        // Some networks keep devices apart. The direct link gets around that, but shares the radio with the
        // meeting, so it is only tried when the phone has not turned up and nobody is in a meeting.
        widen = Task { [weak self] in
            try? await Task.sleep(for:.seconds(12))
            while !Task.isCancelled, let self, self.workspace?.busy == true { try? await Task.sleep(for:.seconds(5)) }
            guard let self, !Task.isCancelled, !self.connected else { return }
            self.nearby = true
            self.listen()
        }
    }
    private func report(_ problem: NWError) {
        let text = if case .dns(let code) = problem, code == kDNSServiceErr_PolicyDenied {
            "Relay 还不能使用本地网络。打开「系统设置」，点「隐私与安全性」，再点「本地网络」，打开 Relay 的开关。"
        } else { Self.retrying }
        blocked = text
        if !connected { status = .failed(text) }
    }
    private static let retrying = "手机暂时连不上这台 Mac，正在重试。一直这样的话，把这个开关关掉再打开。"
    /// The direct link would share the radio with the meeting, so an unused one ends here.
    func meetingStarts() {
        guard nearby, !connected else { return }
        nearby = false
        listen()
    }
    private func retry() {
        again?.cancel()
        again = Task { [weak self] in
            try? await Task.sleep(for:.seconds(3))
            guard let self, !Task.isCancelled else { return }
            self.listen()
        }
    }

    private func admit(_ connection: NWConnection) {
        // Nobody here has shown the key yet. The newest is the most likely to be the phone.
        if guests.count >= 16 { guests.first?.close() }
        let guest = Channel(connection,limit:64_000)
        guests.append(guest)
        guest.received = { [weak self,weak guest] message in
            guard let self, let guest else { return }
            self.take(message,from:guest)
        }
        guest.closed = { [weak self,weak guest] in
            guard let self, let guest else { return }
            self.guests.removeAll { $0 === guest }
            if self.channel === guest { self.left() }
        }
        guest.start()
    }
    private func take(_ message: PhoneMessage,from sender: Channel) {
        if case .hello(let version) = message {
            sender.send(.welcome(version:PhoneLink.version),last:version != PhoneLink.version)
            if version == PhoneLink.version { welcome(sender) }
            return
        }
        guard sender === channel, let workspace else { return }
        switch message {
        case .shorter(let id): workspace.pressShort(id)
        case .longer(let id): workspace.pressLong(id)
        case .open(let id): workspace.openFromPhone(id)
        case .show(let id): workspace.showFromPhone(id)
        case .take: workspace.moveToPhone()
        case .give: workspace.moveToMac()
        case .bye: sender.close()
        case .beat: if !showing { showing = true; workspace.phoneArrived() }
        case .hello: break
        }
    }
    private func welcome(_ guest: Channel) {
        guard guest !== channel, let workspace else { return }
        guests.removeAll { $0 === guest }
        let old = channel
        channel = guest
        old?.close()
        diff = PhoneDiff()
        guest.drained = { [weak self] in self?.push() }
        widen?.cancel()
        status = .connected
        notice = nil
        // The system slows down apps in the background, which would look like a lost connection.
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"Showing the prompt on iPhone") }
        changes = workspace.objectWillChange.sink { [weak self] _ in self?.changed() }
        beat?.cancel()
        beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for:.seconds(PhoneLink.beat))
                guard let self, !Task.isCancelled else { return }
                // Whether the other side has taken over depends on time alone, so look again.
                self.push()
                self.channel?.send(.beat)
            }
        }
        push()
        // The phone came over the normal network, so the direct link can rest.
        if nearby, guest.connection.currentPath?.usesDirectLink != true { nearby = false; listen() }
    }
    private func left() {
        channel = nil
        changes = nil
        beat?.cancel(); pending?.cancel(); pending = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        showing = false
        status = listener == nil ? .off : blocked.map(Status.failed) ?? .waiting
        workspace?.phoneLeft()
        if listener != nil { widenLater() }
    }
    /// Published values change right after this is called, and often several at once.
    private func changed() {
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(70))
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.push()
        }
    }
    private func push(now: Bool = false) {
        // On a slow connection the next push carries everything that changed meanwhile.
        guard let channel, now || channel.sending == 0, let workspace else { return }
        if let update = diff.update(workspace.phoneState,workspace.phoneRows) { channel.send(.update(update)) }
    }
    /// The prompt has changed places. That goes out at once, even behind a message that is still on its way.
    func handOver() {
        pending?.cancel(); pending = nil
        push(now:true)
    }
}

private extension NWPath {
    var usesDirectLink: Bool { availableInterfaces.first.map { $0.name.hasPrefix("awdl") || $0.name.hasPrefix("llw") } ?? false }
}

extension Workspace {
    private static let phoneLimit = 60
    private var readingRow: UUID? { selected?.lineID ?? selected?.id }
    /// Empty while the prompt is on this Mac, so there is nothing on the phone to hide.
    var phoneRows: [PhoneRow] {
        guard seat == .phone else { return [] }
        let all = timeline
        let reading = readingRow
        // Old rows go thirty at a time, so the text does not move with every new line for someone looking back.
        let first = max(0,(all.count - Self.phoneLimit)/30*30)
        let start = all.firstIndex { $0.turn != nil && $0.id == reading }.map { min(first,$0) } ?? first
        // An answer from long ago brings itself along, not everything since.
        let rows = start < first - Self.phoneLimit ? [all[start]] + all[first...] : Array(all[start...])
        return rows.map { phoneRow($0,reading:$0.id == reading) }
    }
    private func phoneRow(_ block: PromptBlock,reading: Bool) -> PhoneRow {
        guard let turn = block.turn else { return PhoneRow(id:block.id,text:block.line?.text ?? "",mark:block.question ? .question : .none) }
        var row = PhoneRow(id:block.id,text:"")
        if let line = block.line {
            row.text = turn.confirmed ? turn.question : line.text
            row.mark = block.question ? .question : turn.joinedPassage ? .joined : .none
        } else if turn.contribution == nil || !dialogue.lines.contains(where:{ $0.incoming && $0.text == turn.question }) {
            row.text = turn.question
            row.mark = turn.addressed ? .question : .none
            row.note = turn.isQA ? (turn.hadImage ? "图片问答" : "问答") : turn.fromScreen ? "读屏" : turn.request != nil ? "补充" : nil
        }
        let waiting = queued[turn.id]
        row.answer = PhoneRow.Answer(id:turn.id,text:SpokenPassage.plain(turn.suggestion.text),more:SpokenPassage.plain(turn.more),
                                     marked:turn.full.contains("**") ? turn.suggestion.text : nil,markedMore:turn.full.contains("**") ? turn.more : nil,talk:turn.contribution,
                                     recital:reading ? recital(turn) : Recital(),notice:turn.notice ?? turn.warning,close:turn.suggestion.guess,
                                     writing:isGenerating(turn.id),
                                     adjustable:turn.contribution == nil && history.contains { $0.id == turn.id },
                                     shortened:turn.original != nil,queuedShort:waiting == .shorter,queuedLong:waiting == .longer,
                                     invited:invited.contains(turn.id),aside:turn.aside,full:turn.added >= Turn.extensions)
        return row
    }
    var phoneState: PhoneState {
        guard seat == .phone else { return PhoneState(here:false) }
        var state = PhoneState(listening:listening)
        if !held.isEmpty { state.caption = "等你说完再答" }
        else if let captureProblem { state.caption = captureProblem }
        else if busy && (!connectionNote.isEmpty || !microphoneNote.isEmpty || liveText.isEmpty) { state.caption = listeningHint }
        guard let turn = selected, let id = readingRow, timeline.contains(where:{ $0.turn?.id == turn.id && $0.id == id }) else { return state }
        state.reading = id
        // One I just asked for is for reading aloud, not for looking back.
        state.cause = turn.automatic ? .heard : Date().timeIntervalSince(turn.time) > 2 ? .opened : .asked
        state.taken = !speaking && Floor.taken(by:remarks(since:turn.time))
        return state
    }
    func openFromPhone(_ id: UUID) {
        guard let block = timeline.first(where:{ $0.id == id }) else { return }
        if block.line != nil { selectPassage(block,asQuestion:block.turn == nil) } else { showFromPhone(id) }
    }
    func showFromPhone(_ id: UUID) {
        if let turn = timeline.first(where:{ $0.id == id })?.turn { selected = turn }
    }
}

/// Sends the prompt to the phone. There only while a phone is connected.
struct ToPhone: View {
    static let icon = "iphone.and.arrow.forward"
    static let tip = "切到手机  " + AnswerKey.move.label
    let w: Workspace
    @ObservedObject var phone: PhoneHost
    var light = false
    var body: some View {
        if phone.connected {
            if light {
                Button { w.moveToPhone() } label: { Image(systemName:Self.icon) }.buttonStyle(Action()).help(Self.tip).accessibilityLabel("切到手机")
            } else { Mini(icon:Self.icon,tip:Self.tip) { w.moveToPhone() } }
        }
    }
}

/// The button in the meeting page. It opens the pairing code.
struct PhoneButton: View {
    let w: Workspace
    @ObservedObject var phone: PhoneHost
    var compact = false
    @State private var open = false
    private var trouble: Bool { if case .failed = phone.status { true } else { phone.notice != nil } }
    var body: some View {
        let title = phone.connected ? "手机已连接" : trouble ? "手机连不上" : "手机"
        Button { open.toggle() } label: {
            Label(title,
                  systemImage:phone.connected ? "iphone.radiowaves.left.and.right" : trouble ? "exclamationmark.triangle" : "iphone")
                .labelStyle(PhoneLabel(compact:compact))
                .foregroundStyle(phone.connected ? Color.mintDark : trouble ? Color.signalInk : Color.ink)
        }.buttonStyle(Action()).help(compact ? title : "在 iPhone 上看提词，会议还在这台电脑上").accessibilityLabel(title)
            .popover(isPresented:$open,arrowEdge:.bottom) { PhonePairing(w:w,phone:phone) }
    }
}

private struct PhoneLabel: LabelStyle {
    let compact: Bool
    func makeBody(configuration:Configuration) -> some View {
        HStack(spacing:6) { configuration.icon; if !compact { configuration.title } }.accessibilityElement(children:.combine)
    }
}

struct PhonePairing: View {
    let w: Workspace
    @ObservedObject var phone: PhoneHost
    @State var showCode = false
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Toggle("在 iPhone 上看提词",isOn:Binding(get:{ phone.status != .off },set:{ $0 ? phone.turnOn(w) : phone.turnOff() }))
                .toggleStyle(.switch).font(.system(size:15,weight:.semibold))
            note(practiceOnly)
            switch phone.status {
            case .off:
                note("提词可以切到手机上，会议、收音和生成回答都留在这台电脑上。内容加密后在两台设备之间直接传，不经过云端。")
            case .failed(let problem):
                Label(problem,systemImage:"exclamationmark.triangle.fill").font(.system(size:13)).foregroundStyle(Color.signalInk)
                    .fixedSize(horizontal:false,vertical:true)
            case .connected:
                Label("iPhone 已连接",systemImage:"checkmark.circle.fill").font(.system(size:14,weight:.medium)).foregroundStyle(Color.mintDark)
                note("提词只在一个地方显示。按 \(AnswerKey.move.label)，或者点手机上的按钮，来回切换。")
            case .waiting:
                Label("等手机连接…",systemImage:"iphone").font(.system(size:14,weight:.medium)).foregroundStyle(Color.sub)
                note(w.busy ? "配对过的手机，打开 Relay 就会自己连上。开会时两台设备要用同一个 Wi-Fi。"
                     : "配对过的手机，打开 Relay 就会自己连上。两台设备要用同一个 Wi-Fi。没有的话，在开会前把手机放到电脑旁边，两边都开着 Wi-Fi。")
            }
            if let notice = phone.notice {
                Text(notice).font(.system(size:13)).foregroundStyle(Color.signalInk).fixedSize(horizontal:false,vertical:true)
            }
            if let key = phone.key, phone.status != .off {
                Divider()
                if showCode {
                    note("打开 iPhone 的「相机」，对准二维码，再点屏幕上出现的 Relay。")
                    HStack(alignment:.center,spacing:16) {
                        if let image = Self.code(key.link) {
                            Image(nsImage:image).interpolation(.none).resizable().frame(width:148,height:148)
                                .padding(8).background(.white,in:RoundedRectangle(cornerRadius:8)).accessibilityLabel("配对二维码")
                        }
                        VStack(alignment:.leading,spacing:6) {
                            Text("也可以在手机上输入").font(.system(size:12)).foregroundStyle(Color.sub)
                            ForEach(key.grouped.split(separator:"-"),id:\.self) { part in
                                Text(part).font(.system(size:17,weight:.medium,design:.monospaced)).textSelection(.enabled)
                            }
                        }
                    }
                    note("拿到这个码的人能看到你的提词，别在共享屏幕时打开。")
                    HStack {
                        Button("换一个新码") { phone.renew() }.buttonStyle(Action(compact:true)).help("旧手机会断开，要重新扫码")
                        Button("收起") { showCode = false }.buttonStyle(Action(kind:.clear,compact:true))
                    }
                } else {
                    Button("显示配对码") { showCode = true }.buttonStyle(Action(kind:.soft,compact:true))
                }
            }
        }.padding(18).frame(width:340,alignment:.leading).foregroundStyle(Color.ink).environment(\.colorScheme,.light)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size:13)).lineSpacing(3).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
    }
    static func code(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        // Large squares stay sharp on any screen.
        guard let output = filter.outputImage?.transformed(by:CGAffineTransform(scaleX:12,y:12)), let image = CIContext().createCGImage(output,from:output.extent) else { return nil }
        return NSImage(cgImage:image,size:output.extent.size)
    }
}
