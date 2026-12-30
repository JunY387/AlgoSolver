import SwiftUI
import AVFoundation
import CoreAudio

/// Listens for a moment and reports only how loud it was. Nothing is transcribed or kept.
enum SoundProbe {
    private final class Peak: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Float = 0
        func add(_ level:Float) { lock.withLock { value = max(value,level) } }
        var top: Float { lock.withLock { value } }
    }
    static let audible: Float = 0.002
    /// A quiet room is already audible to a microphone, so a voice has to be clearly louder.
    static let voice: Float = 0.03
    /// Stops early once there is something to hear. A chime from another process proves that system recording works.
    @MainActor static func peak(of source:SourceApp,seconds:Double,until enough:Float = audible,chime:Bool = false) async throws -> Float {
        let peak = Peak()
        let sink = InputSink(meter:{ peak.add($0) })
        let meeting = MeetingAudio(), microphone = ProbeMicrophone(sink)
        defer { meeting.stop(); microphone.close() }
        if source == .microphone { try microphone.open() } else { try meeting.start(source,sink:sink) }
        var player: Process?
        defer { if player?.isRunning == true { player?.terminate() } }
        if chime {
            let sound = Process()
            sound.executableURL = URL(fileURLWithPath:"/usr/bin/afplay")
            sound.arguments = ["-v","0.4","/System/Library/Sounds/Glass.aiff"]
            try? sound.run()
            player = sound
        }
        for _ in 0..<Int(seconds*10) where peak.top < enough { try await Task.sleep(for:.milliseconds(100)) }
        return peak.top
    }
    /// True when sound leaves through the Mac's own speakers, where my microphone hears the other side too.
    static var usesSpeakers: Bool {
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&device) == noErr else { return false }
        var source: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address = AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyDataSource,mScope:kAudioObjectPropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
        // 'ispk' is the built-in speaker. A wired headset on the same device reports another source.
        return AudioObjectGetPropertyData(device,&address,0,nil,&size,&source) == noErr && source == 0x6973_706B
    }
}

/// A headset such as AirPods changes its mode when its microphone opens, and that stops the engine. Then it is opened again.
@MainActor private final class ProbeMicrophone {
    private let sink: InputSink
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var reopened = 0
    init(_ sink:InputSink) { self.sink = sink }
    func open() throws {
        close()
        let engine = AVAudioEngine(), node = engine.inputNode, format = node.outputFormat(forBus:0), sink = sink
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioProblem("没有可用的麦克风。") }
        node.installTap(onBus:0,bufferSize:2048,format:format) { pcm,_ in sink.push(pcm) }
        self.engine = engine
        // Later, on the main actor: releasing the engine inside this notification can deadlock.
        observer = NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,object:engine,queue:nil) { [weak self] _ in
            Task { @MainActor in self?.changed() }
        }
        engine.prepare()
        try engine.start()
    }
    private func changed() {
        guard engine != nil, reopened < 3 else { return }
        reopened += 1
        try? open()
    }
    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus:0)
        engine?.stop()
        engine = nil
    }
}

/// Everything that has to work before the other side joins, checked in one go.
@MainActor final class Preflight: ObservableObject {
    enum Item: String, CaseIterable, Identifiable {
        case recording = "系统录音", meeting = "会议声音", microphone = "我的麦克风", speech = "听写"
        case api = "API", material = "资料", answers = "自动回答", keys = "快捷键"
        var id: String { rawValue }
    }
    enum State { case waiting, running, good, note, bad }
    struct Result: Equatable { var state: State; var text: String }

    /// The parts that touch hardware, replaced in tests.
    struct Probes {
        var peak: @MainActor (SourceApp,Double,Bool) async throws -> Float = {
            try await SoundProbe.peak(of:$0,seconds:$1,until:$0 == .microphone ? SoundProbe.voice : SoundProbe.audible,chime:$2)
        }
        var speech: @MainActor (@escaping (String) -> Void) async throws -> Void = { status in
            let feed = SpeechFeed(Listening.stored,receive:{ _,_,_ in },failed:{ _ in })
            defer { feed.stop() }
            _ = try await feed.prepare(status:status)
        }
        var microphone: @MainActor () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for:.audio) }
        var speakers: @MainActor () -> Bool = { SoundProbe.usesSpeakers }
    }
    @Published private(set) var results: [Item:Result] = [:]
    @Published private(set) var running = false
    private var job: Task<Void,Never>?
    private let probes: Probes
    init(probes:Probes = Probes()) { self.probes = probes }

    var problems: Int { results.values.filter { $0.state == .bad }.count }
    var notes: Int { results.values.filter { $0.state == .note }.count }
    var summary: String {
        if running { return "正在检查，大约十秒。请说一句话，让 Relay 听听麦克风。" }
        if results.isEmpty { return "" }
        if problems > 0 { return "有 \(problems) 项要先处理。" }
        return notes > 0 ? "可以开始。另有 \(notes) 项建议看一下。" : "都好了，可以开始。"
    }
    func stop() { job?.cancel() }
    func start(_ w:Workspace) {
        guard !running, !w.busy else { return }
        job = Task { await run(w) }
    }
    /// Another meeting app was chosen. Only what depends on it is checked again, without calling the API.
    func sourceChanged(_ w:Workspace) {
        guard !running, !w.busy, !results.isEmpty else { return }
        running = true
        set(.meeting,.waiting,"")
        job = Task {
            defer { running = false }
            await checkMeeting(w,allowed:results[.recording]?.state == .good)
            if Task.isCancelled { results[.meeting] = Result(state:.note,text:"没有检查完。") }
        }
    }
    func run(_ w:Workspace) async {
        guard !running else { return }
        running = true
        defer { running = false }
        results = Dictionary(uniqueKeysWithValues:Item.allCases.map { ($0,Result(state:.waiting,text:"")) })
        settings(w)
        async let sound: Void = checkSound(w)
        async let answers: Void = checkAPI(w)
        _ = await (sound,answers)
        if Task.isCancelled { results = results.mapValues { [.waiting,.running].contains($0.state) ? Result(state:.note,text:"没有检查完。") : $0 } }
    }
    private func set(_ item:Item,_ state:State,_ text:String) {
        guard !Task.isCancelled else { return }
        results[item] = Result(state:state,text:text)
    }
    /// What can be read without waiting. Also called after one of these is changed from the sheet.
    func settings(_ w:Workspace) {
        if !w.autoAnswer { set(.answers,.bad,"已关闭，面试官问了也不会出答案。") }
        else if w.preparedOnly { set(.answers,.note,"只显示预备资料，其他题目要手动生成。") }
        else { set(.answers,.good,"问到你时自动回答。") }
        w.checkAnswerKeys()
        let taken = w.takenKeys.map(\.label) + (w.shortcut != .off && !w.hotKeyReady ? [w.shortcut.rawValue] : [])
        if !taken.isEmpty { set(.keys,.note,taken.joined(separator:"、") + " 被其他应用占用，请改用提词窗里的按钮。") }
        else {
            let toggle = w.shortcut == .off ? "" : w.shortcut.rawValue + " 开关提词窗。"
            // macOS does not report most conflicts, so trying them once is the only real check.
            set(.keys,.good,toggle + (w.answerKeysOn ? AnswerKey.guide : "控制回答的快捷键没有打开。") + (toggle.isEmpty && !w.answerKeysOn ? "" : "开始前各按一次，看有没有别的应用也响应。"))
        }
    }
    private func checkSound(_ w:Workspace) async {
        set(.speech,.running,"正在准备…")
        do {
            try await probes.speech { [weak self] in self?.set(.speech,.running,$0) }
            set(.speech,.good,"\(Listening.stored.rawValue)语音包已就绪。")
        } catch { set(.speech,.bad,"无法开始\(Listening.stored.rawValue)听写。" + error.localizedDescription) }
        if Task.isCancelled { return }
        // One at a time, so the chime is not mistaken for my voice or for the meeting.
        set(.recording,.running,"正在播放一声提示音…")
        var allowed = false
        do {
            allowed = try await probes.peak(.system,3,true) >= SoundProbe.audible
            set(.recording,allowed ? .good : .bad,allowed ? "能录到这台 Mac 的声音。" : "没有录到提示音。刚点过「允许」的话，再检查一次。还不行，就在系统设置的「录屏与系统录音」里允许 Relay，然后重新打开 Relay。")
        } catch { set(.recording,.bad,error.localizedDescription) }
        if Task.isCancelled { return }
        await checkMeeting(w,allowed:allowed)
        if Task.isCancelled { return }
        await checkMicrophone(w)
    }
    private func checkMeeting(_ w:Workspace,allowed:Bool) async {
        guard let source = w.source, !source.unsupported else { set(.meeting,.bad,w.sourceHint); return }
        if source == .microphone {
            guard probes.microphone() == .authorized else { set(.meeting,.bad,"现在选的是麦克风，但 Relay 还不能使用它。"); return }
            set(.meeting,.note,"现在选的是麦克风，只适合单人练习。会议请选择 Zoom 或浏览器。")
            return
        }
        guard allowed else { set(.meeting,.bad,"系统录音通过后才能检查。"); return }
        if source == .system { set(.meeting,.note,"会收听这台 Mac 的全部声音，包括通知。建议改选会议应用。"); return }
        set(.meeting,.running,"正在听 \(source.displayName)…")
        do {
            let heard = try await probes.peak(source,4,false) >= SoundProbe.audible
            set(.meeting,heard ? .good : .note,heard ? "听到了 \(source.displayName) 的声音。" :
                "\(source.displayName) 已打开，这几秒没有声音。请在它的音频设置里播放测试声音，再检查一次。")
        } catch { set(.meeting,.bad,error.localizedDescription) }
    }
    private func checkMicrophone(_ w:Workspace) async {
        guard w.includeMe else { set(.microphone,.note,"「也记我说的」没有打开。打开后，提词窗会跟着你念到的地方走，你说话时也不会插进新答案。"); return }
        guard probes.microphone() == .authorized else { set(.microphone,.bad,"Relay 还不能使用麦克风。"); return }
        set(.microphone,.running,"请说一句话…")
        do {
            let heard = try await probes.peak(.microphone,5,false) >= SoundProbe.voice
            if !heard { set(.microphone,.note,"没有听到你的声音。请检查系统设置里选中的输入设备。") }
            else if probes.speakers() { set(.microphone,.note,"能听到你。但现在是扬声器外放，麦克风也会录到对方的话，请戴耳机。") }
            else { set(.microphone,.good,"能听到你的声音。") }
        } catch { set(.microphone,.bad,error.localizedDescription) }
    }
    private func checkAPI(_ w:Workspace) async {
        material(w,sent:nil)
        guard let cloud = w.cloud else { set(.api,w.hasModel ? .note : .bad,w.hasModel ? "没有连接，会用本机模型回答，也用不上全部资料。" : "没有连接，本机模型也不可用。"); return }
        set(.api,.running,"正在连接 \(cloud.provider.rawValue)…")
        let start = Date()
        var first: Double?
        do {
            try await cloud.stream(Workspace.testQuestion,kind:.conversation,instructions:"Answer the test question in a short English sentence.") { text in
                if first == nil && !text.isEmpty { first = Date().timeIntervalSince(start) }
            }
            set(.api,(first ?? 9) < 4 ? .good : .note,String(format:"%@ 已连接，%.1f 秒出第一个词。",cloud.model.title,first ?? 0) + ((first ?? 9) < 4 ? "" : "网络偏慢。"))
        } catch { set(.api,.bad,error.localizedDescription); return }
        guard w.needsWarming else { return }
        set(.material,.running,"正在把资料提前送过去…")
        do { try await w.warmNow(); material(w,sent:true) } catch { material(w,sent:false,problem:error) }
    }
    private func material(_ w:Workspace,sent:Bool?,problem:Error? = nil) {
        let used = w.recordsInPlay.filter { $0.active && $0.needsReview != true }
        let pairs = used.filter { $0.type == .pair }.count + w.noteAnswers.count, drafts = w.recordsInPlay.filter { $0.needsReview == true }.count
        let cards = w.knowledge.cards.count, entries = used.filter { [.story,.profile].contains($0.type) }.count
        var text = w.currentJob.map { "这场是 \($0.title.clipped(50))。" } ?? ""
        text += "可用问答 \(pairs) 份，个人资料 \(entries) 条，知识卡 \(cards) 张。"
        var state = State.good
        if sent == true { text += "已提前送达，一小时内有效。" }
        if sent == false {
            // Without the whole library the closest notes go along. A bad key or an empty account stops every answer.
            let cause = problem as? ClaudeProblem, large = cause?.isTooMuch == true
            let slow = Workspace.answersAnyway(problem)
            text += large ? "整份资料太大，这个账户现在收不下。每题会改带最相关的几篇去问。" : slow ? "整份资料还没送到，先带最相关的几篇去问。" : "资料送不过去：\(problem?.localizedDescription ?? "")。这样每题都会失败，请先处理，或在设置里关掉发送全部资料。"
            state = slow ? .note : .bad
        }
        var hints = [String]()
        if drafts > 0 { hints.append("还有 \(drafts) 份草稿没核对，不会用上。") }
        let broken = w.knowledge.facts.filter { $0.problem != nil }.count
        if broken > 0 { hints.append("有 \(broken) 个笔记文件有问题，没有启用。") }
        if w.currentJob == nil && w.interviews.filter(\.active).count > 1 { hints.append("有几家公司的岗位同时启用，请选定这一场。") }
        if entries + cards == 0 { hints.append("没有个人经历，问到你自己时只能给框架。") }
        text += hints.joined()
        if !hints.isEmpty && state == .good { state = .note }
        set(.material,state,text)
    }
}

struct PreflightSheet: View {
    @ObservedObject var w: Workspace
    @StateObject var check = Preflight()
    @Environment(\.dismiss) private var dismiss
    var automatic = true
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(alignment:.firstTextBaseline) {
                Text("开场前检查").font(.title2.weight(.semibold))
                Spacer()
                Menu { AudioSources(w:w) } label: { Text(w.sourceTitle).lineLimit(1) }
                    .menuStyle(.borderlessButton).frame(maxWidth:210).fixedSize().disabled(check.running).help("选择会议所在的应用")
            }
            Text(check.summary).font(.system(size:14)).foregroundStyle(check.problems > 0 && !check.running ? Color.signalInk : Color.sub)
                .frame(height:20,alignment:.leading)
            VStack(spacing:0) {
                ForEach(Preflight.Item.allCases) { item in
                    row(item,check.results[item] ?? .init(state:.waiting,text:""))
                    if item != .keys { Divider().padding(.leading,42) }
                }
            }.padding(.horizontal,16).card()
            HStack {
                Text(cost).font(.system(size:12)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(Action()).keyboardShortcut(.cancelAction)
                Button(check.running ? "检查中…" : "再检查一次") { check.start(w) }.buttonStyle(Action()).disabled(check.running)
                Button("开始收音") { dismiss(); w.askAfterCheck() }.buttonStyle(Action(kind:.primary)).disabled(check.running || w.source == nil)
            }
        }.padding(24).frame(width:680).background(Color.paper).foregroundStyle(Color.ink).environment(\.colorScheme,.light)
            .onAppear { w.refreshApps(); w.refreshAccess(); if automatic { check.start(w) } }
            .onChange(of:w.source) { check.sourceChanged(w) }
            .onDisappear { check.stop() }
    }
    private var cost: String {
        guard let cloud = w.cloud else { return "未连接 API，不计费。" }
        guard cloud.provider == .claude, w.needsWarming else { return "检查会调用一次 API，不到 $0.01。" }
        return "检查会调用 API，\(Interview.price(Interview.estimate(requests:1,library:w.libraryText)))。资料一小时内不用重发。"
    }
    private func row(_ item:Preflight.Item,_ result:Preflight.Result) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            Group {
                switch result.state {
                case .waiting: Image(systemName:"circle").foregroundStyle(Color.line)
                case .running: ProgressView().controlSize(.mini)
                case .good: Image(systemName:"checkmark").foregroundStyle(Color.mintDark)
                case .note: Image(systemName:"exclamationmark").foregroundStyle(Color.orange)
                case .bad: Image(systemName:"xmark").foregroundStyle(Color.signalInk)
                }
            }.font(.system(size:13,weight:.bold)).frame(width:18)
            Text(item.rawValue).font(.system(size:14,weight:.medium)).frame(width:88,alignment:.leading)
            Text(result.text).font(.system(size:13)).foregroundStyle(result.state == .bad ? Color.signalInk : Color.sub)
                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
            if [.bad,.note].contains(result.state), !check.running { fix(item) }
        }.padding(.vertical,11).accessibilityElement(children:.combine)
    }
    @ViewBuilder private func fix(_ item:Preflight.Item) -> some View {
        switch item {
        case .recording: button("打开设置") { w.systemSettings("ScreenCapture") }
        case .microphone:
            if !w.includeMe { button("打开") { w.recordMe(true); w.refreshAccess(); if w.micAccess == .notDetermined { w.askMic() }; check.start(w) } }
            else if w.micAccess != .authorized { button("允许") { w.askMic() } }
        case .api: button("去设置") { dismiss(); w.page = .settings }
        case .material: button("准备面试") { dismiss(); w.page = .deck }
        case .answers: button("打开") { w.autoAnswer = true; w.preparedOnly = false; check.settings(w) }
        case .meeting, .speech, .keys: EmptyView()
        }
    }
    private func button(_ title:String,_ action:@escaping () -> Void) -> some View {
        Button(title,action:action).buttonStyle(Action(kind:.soft,compact:true)).fixedSize()
    }
}
