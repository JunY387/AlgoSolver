import Foundation
import AVFoundation
import Speech
import AppKit

struct AudioProblem: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}

struct SourceApp: Identifiable, Hashable {
    let id: String
    let name: String
    static let system = SourceApp(id:"system",name:"全部系统声音")
    static let microphone = SourceApp(id: "mic", name: "麦克风 · 单人练习")
    var displayName:String { id == MeetingAudio.zoomID ? "Zoom" : name }
    // These hints only organize the picker. They never grant audio access.
    var browser:Bool {
        ["com.google.Chrome",
         "com.microsoft.edgemac","org.mozilla.firefox","company.thebrowser.Browser",
         "com.brave.Browser","com.operasoftware.Opera","com.vivaldi.Vivaldi"].contains(id)
    }
    var meetingClient:Bool {
        [MeetingAudio.zoomID,"com.microsoft.teams","com.microsoft.teams2","com.cisco.webexmeetingsapp",
         "Cisco-Systems.Spark","com.tencent.meeting","com.tinyspeck.slackmacgap",
         "com.hnc.Discord","com.electron.lark","com.electron.lark.global","com.tencent.xinWeChat"].contains(id)
        || ["microsoft teams","webex","腾讯会议","飞书","lark","钉钉","dingtalk","voov meeting","google meet","wechat","微信"].contains(name.lowercased())
    }
    /// Their audio comes from shared system processes, which an app capture cannot follow.
    var unsupported:Bool {
        ["com.apple.Safari","com.apple.SafariTechnologyPreview","com.apple.FaceTime"].contains(id)
    }
    static var running: [Self] {
        var seen = Set<String>()
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> SourceApp? in
            guard let name = app.localizedName, let bundle = app.bundleIdentifier,
                  !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier else { return nil }
            let choice = SourceApp(id:bundle,name:name)
            guard app.activationPolicy == .regular || (app.activationPolicy == .accessory && choice.meetingClient),
                  seen.insert(bundle).inserted else { return nil }
            return choice
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return apps
    }
}

struct AudioActivity:OptionSet, Sendable {
    let rawValue:Int
    static let input = Self(rawValue:1)
    static let output = Self(rawValue:2)
    static let duplex:Self = [.input,.output]
}

/// A browser can be playing a video rather than a call. Show the evidence
/// for the recommendation and never auto-start or widen the capture scope.
struct SourceCatalog:Equatable, Sendable {
    let apps:[SourceApp]
    let activity:[String:AudioActivity]
    func state(_ app:SourceApp) -> AudioActivity { activity[app.id] ?? [] }
    var duplex:[SourceApp] { apps.filter { state($0) == .duplex } }
    var playback:[SourceApp] { apps.filter { state($0) == .output } }
    var idle:[SourceApp] { apps.filter { !state($0).contains(.output) } }
    var candidates:[SourceApp] {
        let calls = duplex
        return calls.isEmpty ? playback.filter { $0.browser || $0.meetingClient } : calls
    }
    var recommended:SourceApp? {
        let options = candidates
        return options.count == 1 ? options.first : nil
    }
}

// Conversion happens serially, on either the selected app's audio output queue
// or a microphone tap. Every yielded buffer owns its samples.
final class InputSink: @unchecked Sendable {
    /// Missing when the sound is only measured. The speech framework ends the app when it is handed a format it does not take.
    private let speech: (format: AVAudioFormat, send: AsyncStream<AnalyzerInput>.Continuation)?
    private var converter: AVAudioConverter?
    private let onError: (String) -> Void
    private var failed = false
    private var lastLevel = 0.0
    private var peak: Float = 0
    var meter: ((Float) -> Void)?

    init(_ format: AVAudioFormat, _ stream: AsyncStream<AnalyzerInput>.Continuation, error: @escaping (String) -> Void) {
        speech = (format,stream)
        onError = error
    }
    /// Only measures how loud it is. Nothing is converted, kept or passed on.
    init(meter: @escaping (Float) -> Void) {
        speech = nil
        onError = { _ in }
        self.meter = meter
    }

    /// The channels of the current device that have carried any sound.
    private var sounding = Set<Int>(), channels = 0
    /// While another app is in a call, the built-in microphone delivers its three capsules as separate channels.
    /// The converter knows no speaker position for them and turns them into silence, so they are put together here.
    private func mixed(_ pcm:AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let count = Int(pcm.format.channelCount), frames = Int(pcm.frameLength)
        guard count > 2, let input = pcm.floatChannelData,
              let mono = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:pcm.format.sampleRate,channels:1,interleaved:false),
              let result = AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:pcm.frameLength), let output = result.floatChannelData?[0] else { return pcm }
        result.frameLength = pcm.frameLength
        if count != channels { channels = count; sounding = [] }
        for i in 0..<frames { output[i] = 0 }
        for channel in 0..<count {
            let samples = pcm.format.isInterleaved ? input[0] + channel : input[channel], step = pcm.format.isInterleaved ? count : 1
            var heard = false
            for i in 0..<frames { let sample = samples[i*step]; output[i] += sample; heard = heard || sample != 0 }
            if heard { sounding.insert(channel) }
        }
        // An interface with eight inputs and one microphone must not come out eight times quieter.
        let share = 1 / Float(max(1,sounding.count))
        for i in 0..<frames { output[i] *= share }
        return result
    }
    private func fail(_ detail: String) {
        if !failed { failed = true; onError(detail) }
    }

    func push(_ pcm: AVAudioPCMBuffer) {
        guard !failed, pcm.frameLength > 0 else { return }
        if let channels = pcm.floatChannelData {
            let step = pcm.format.isInterleaved ? Int(pcm.format.channelCount) : 1
            let buffers = pcm.format.isInterleaved ? 1 : Int(pcm.format.channelCount)
            for channel in 0..<buffers {
                let samples = channels[channel]
                for i in 0..<(Int(pcm.frameLength)*step) { peak = max(peak,abs(samples[i])) }
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastLevel > 0.1 {
            meter?(peak)
            lastLevel = now
            peak = 0
        }
        guard let (format,send) = speech else { return }
        let pcm = mixed(pcm)
        if converter?.inputFormat != pcm.format {
            converter = AVAudioConverter(from:pcm.format,to:format)
            converter?.primeMethod = .none
            if pcm.format.channelCount > 1 && format.channelCount == 1 {
                converter?.downmix = true
            }
        }
        let capacity = AVAudioFrameCount(ceil(Double(pcm.frameLength) * format.sampleRate / pcm.format.sampleRate)) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:capacity) else {
            fail("此音频格式无法转换，请切换输入设备。"); return
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to:out,error:&error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true
            state.pointee = .haveData
            return pcm
        }
        if status == .error { fail(error?.localizedDescription ?? "语音转换失败。"); return }
        if out.frameLength > 0 {
            if case .dropped = send.yield(AnalyzerInput(buffer:out)) { fail("语音处理积压，请停止后重试。") }
        }
    }
}

// A stream of zero-valued samples means the connection works but the caller
// is quiet. Only missing callbacks should cause an automatic rebind.
struct AudioWatchdog {
    enum Action { case none, reconnect, stalled }
    private var lastBuffer:Double
    private var retried = false
    private var lastRetry = 0.0
    init(now:Double) { lastBuffer = now }
    mutating func received(now:Double) {
        lastBuffer = now
        // A connection that has held for a while earns another automatic attempt.
        if retried && now - lastRetry >= 10 { retried = false }
    }
    mutating func check(now:Double) -> Action {
        guard now - lastBuffer >= 3 else { return .none }
        guard !retried else { return .stalled }
        retried = true
        lastRetry = now
        lastBuffer = now
        return .reconnect
    }
}

/// Knows from the loudness of my microphone that I have begun to speak. My words themselves arrive a second or more later.
struct Loudness {
    private var background: Float?
    private var loud = [Date]()
    /// Called about ten times a second with the highest level since the last call.
    mutating func add(_ value:Float,at now:Date = Date()) {
        // The background is the quietest it has been lately. Between two words it is quiet as well, so my own voice hardly raises it.
        let quiet = min(value,(background ?? value) * 1.02 + 0.0001)
        background = quiet
        loud.removeAll { now.timeIntervalSince($0) > 30 }
        if value > max(0.02,quiet * 5) { loud.append(now) }
    }
    /// A click is over at once. Three loud moments close together are a word. Three clicks within ten seconds are not.
    func spoke(since start:Date) -> Bool {
        let heard = loud.filter { $0 > start }
        return zip(heard,heard.dropFirst(2)).contains { $1.timeIntervalSince($0) < 0.35 }
    }
}

/// The language the conversation is held in. It decides what is listened for and what I am given to say.
enum Tongue: String, CaseIterable {
    case english = "英文", chinese = "中文"
    var locale: Locale { Locale(identifier:self == .english ? "en-US" : "zh-CN") }
}

@MainActor final class SpeechFeed {
    typealias Receive = (String, Double, Bool) -> Void
    private let listening: Listening
    private var blend = Blend()
    /// Both languages were wanted, but the Chinese model is not here yet.
    private(set) var onlyEnglish = false
    private var second: Task<Void, Never>?
    private var analyzer: SpeechAnalyzer?
    private var listener: Task<Void, Never>?
    private var meeting: MeetingAudio?
    private var monitor: Task<Void,Never>?
    private var watchdog: AudioWatchdog?
    private var receivedAudio = false
    var connectionChanged: (String) -> Void = { _ in }
    private var connectionNote = "" {
        didSet { if connectionNote != oldValue { connectionChanged(connectionNote) } }
    }
    private var microphone: AVAudioEngine?
    private var microphoneObserver: NSObjectProtocol?
    private var rebinding: Task<Void,Never>?
    private var microphoneChanges = [TimeInterval]()
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var sink: InputSink?
    private var running = true
    private let failed: (String) -> Void
    private let receive: Receive

    private let onLevel: (Float) -> Void
    init(_ listening: Listening = .english, receive: @escaping Receive, failed: @escaping (String) -> Void, level: @escaping (Float) -> Void = { _ in }) {
        self.listening = listening
        self.onLevel = level
        self.failed = failed
        self.receive = receive
    }

    private func relayFailure(_ message: String) { if running { failed(message) } }

    func prepare(status: (String) -> Void) async throws -> InputSink {
        let tongue = listening.tongues[0]
        let requested = tongue.locale
        let spoken = await SpeechTranscriber.supportedLocale(equivalentTo:requested) ?? requested
        let dictationLocale = await DictationTranscriber.supportedLocale(equivalentTo:requested) ?? requested
        let module: any SpeechModule
        let full = SpeechTranscriber(locale:spoken,preset:.progressiveTranscription)
        let dictation = DictationTranscriber(locale:dictationLocale,preset:.progressiveLongDictation)
        let installed = await SpeechTranscriber.installedLocales
        let dictations = await DictationTranscriber.installedLocales
        if SpeechTranscriber.isAvailable, installed.contains(where: { $0.identifier == spoken.identifier }) {
            module = full
        } else if dictations.contains(where: { $0.identifier == dictationLocale.identifier }) {
            module = dictation
        } else {
            module = SpeechTranscriber.isAvailable ? full : dictation
        }
        // No request means no further download is necessary. Asset status and
        // installedLocales may update at different times after installation.
        if let request = try await AssetInventory.assetInstallationRequest(supporting:[module]) {
            status("正在准备\(tongue.rawValue)语音包…")
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        var modules = [module]
        if listening == .automatic, module is SpeechTranscriber, let both = await Self.both() {
            // A download can take minutes, and nobody waits that long for a conversation to begin. English starts without it.
            let missing = try? await AssetInventory.assetInstallationRequest(supporting:both)
            if let missing {
                onlyEnglish = true
                Task.detached {
                    do { try await missing.downloadAndInstall() } catch { captureLog.error("Chinese speech model unavailable") }
                }
            } else if await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:both) != nil { modules = both } else { onlyEnglish = true }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:modules) else {
            throw AudioProblem("无法初始化\(tongue.rawValue)语音识别。")
        }
        let (sequence, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingNewest(600))
        input = continuation
        let analyzer = SpeechAnalyzer(modules:modules)
        self.analyzer = analyzer
        let sink = InputSink(format,continuation) { [weak self] error in
            Task { @MainActor in self?.relayFailure(error) }
        }
        sink.meter = { [weak self] value in
            Task { @MainActor in
                guard let self, self.running else { return }
                if !self.receivedAudio {
                    self.receivedAudio = true
                    captureLog.notice("First PCM buffer received")
                }
                self.watchdog?.received(now:ProcessInfo.processInfo.systemUptime)
                self.connectionNote = ""
                self.onLevel(value)
            }
        }
        self.sink = sink
        try await analyzer.prepareToAnalyze(in:format)
        try Task.checkCancellation()
        if modules.count == 2 {
            listener = follow(modules[0],.english)
            second = follow(modules[1],.chinese)
        } else { listener = Task { [weak self] in
            do {
                if let module = module as? SpeechTranscriber {
                    for try await result in module.results {
                        guard let self, self.running else { return }
                        self.receive(String(result.text.characters), result.range.start.seconds, result.isFinal)
                    }
                } else if let module = module as? DictationTranscriber {
                    for try await result in module.results {
                        guard let self, self.running else { return }
                        self.receive(String(result.text.characters), result.range.start.seconds, result.isFinal)
                    }
                }
                // The results can simply end. Nothing would be heard from then on, so it counts as a failure as well.
                if !Task.isCancelled { self?.relayFailure("听写自己停了。") }
            } catch { self?.relayFailure("听写中断。\(error.localizedDescription)") }
        } }
        try await analyzer.start(inputSequence:sequence)
        return sink
    }

    /// One recognizer for each language, with the certainty and the time of every word.
    private static func both() async -> [SpeechTranscriber]? {
        var result = [SpeechTranscriber]()
        for tongue in Listening.automatic.tongues {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo:tongue.locale) else { return nil }
            result.append(SpeechTranscriber(locale:locale,transcriptionOptions:[],reportingOptions:SpeechTranscriber.Preset.progressiveTranscription.reportingOptions,
                                            attributeOptions:[.transcriptionConfidence,.audioTimeRange]))
        }
        return result
    }
    private func follow(_ module:any SpeechModule,_ tongue:Tongue) -> Task<Void,Never>? {
        guard let module = module as? SpeechTranscriber else { return nil }
        return Task { [weak self] in
            do {
                for try await result in module.results {
                    guard let self, self.running else { return }
                    let words = result.text.runs.map { run in
                        Blend.Word(text:String(result.text[run.range].characters),start:run.audioTimeRange?.start.seconds ?? result.range.start.seconds,
                                   end:run.audioTimeRange?.end.seconds ?? result.range.end.seconds,sure:run.transcriptionConfidence ?? 0)
                    }
                    for heard in self.blend.hear(.init(tongue:tongue,text:String(result.text.characters),words:words,end:result.range.end.seconds,final:result.isFinal)) {
                        self.receive(heard.text,heard.start,heard.final)
                    }
                }
                if !Task.isCancelled { self?.relayFailure("听写自己停了。") }
            } catch { self?.relayFailure("听写中断。\(error.localizedDescription)") }
        }
    }

    func start(source: SourceApp, status:(String) -> Void) async throws {
        let sink = try await prepare(status:status)
        try Task.checkCancellation()
        if source == .microphone {
            status("等待麦克风授权…")
            guard await AVCaptureDevice.requestAccess(for:.audio) else {
                throw AudioProblem("请在系统设置 → 隐私与安全性 → 麦克风中允许 Relay。")
            }
            try Task.checkCancellation()
            try openMicrophone(sink)
        } else {
            status("等待系统音频授权…")
            let audio = MeetingAudio()
            meeting = audio
            audio.changed = { [weak self] in Task { @MainActor in self?.outputChanged(source) } }
            try audio.start(source,sink:sink)
            // Nothing playing can look the same as a lost connection here, so there is no automatic check.
            guard source != .system else { return }
            watchdog = AudioWatchdog(now:ProcessInfo.processInfo.systemUptime)
            monitor = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(1)) } catch { return }
                    guard let self, self.running else { return }
                    if NSRunningApplication.runningApplications(withBundleIdentifier:source.id).isEmpty {
                        self.relayFailure("会议应用已退出，转写已停止。"); return
                    }
                    // A retry in progress has no connection yet. Checking it would restart the attempts forever.
                    guard self.rebinding == nil else { continue }
                    // A newly spawned helper can leave the old tap delivering
                    // silence, so missing audio callbacks alone aren't enough.
                    if self.meeting?.needsRefresh(source) == true {
                        self.reconnect(source)
                        continue
                    }
                    switch self.watchdog?.check(now:ProcessInfo.processInfo.systemUptime) {
                    case .some(.reconnect): self.reconnect(source)
                    case .some(.stalled): self.connectionNote = "\(source.displayName) 未送来音频数据。请确认会议已连接电脑音频，再点重连。"
                    default: break
                    }
                }
            }
        }
    }

    /// The engine stops itself when the input device or its sample rate changes, for example when AirPods connect.
    private func openMicrophone(_ sink:InputSink) throws {
        closeMicrophone()
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus:0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioProblem("没有可用的麦克风。") }
        node.installTap(onBus:0,bufferSize:2048,format:format) { pcm,_ in sink.push(pcm) }
        microphone = engine
        // Rebuild later on the main actor. Releasing the engine inside this notification can deadlock.
        microphoneObserver = NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,object:engine,queue:nil) { [weak self] _ in
            Task { @MainActor in self?.microphoneChanged() }
        }
        engine.prepare()
        try engine.start()
    }
    private func closeMicrophone() {
        if let microphoneObserver { NotificationCenter.default.removeObserver(microphoneObserver) }
        microphoneObserver = nil
        microphone?.inputNode.removeTap(onBus:0)
        microphone?.stop()
        microphone = nil
    }
    private func microphoneChanged() {
        guard running, microphone != nil, let sink else { return }
        captureLog.notice("Microphone configuration changed")
        let now = ProcessInfo.processInfo.systemUptime
        microphoneChanges = microphoneChanges.filter { now - $0 < 15 } + [now]
        // Opening a headset microphone can change its mode once or twice. More than that will not settle.
        guard microphoneChanges.count <= 6 else {
            relayFailure("麦克风设备一直在切换，转写已停止。请在系统设置里选定一个麦克风，再重新开始收音。"); return
        }
        connectionNote = "麦克风设备已切换，正在重新连接…"
        rebind { try self.openMicrophone(sink) } failure: { _ in "麦克风设备已切换，转写已停止。请重新开始收音。" }
    }
    private func outputChanged(_ source:SourceApp) {
        guard running, meeting != nil else { return }
        captureLog.notice("Audio output changed")
        reconnect(source)
    }
    /// A device that has just appeared can need a moment before it accepts a connection.
    private func rebind(_ open:@escaping () throws -> Void,failure:@escaping (Error) -> String) {
        rebinding?.cancel()
        rebinding = Task { [weak self] in
            for attempt in 0..<4 {
                do { try await Task.sleep(for:.milliseconds(attempt == 0 ? 300 : 700)) } catch { return }
                guard let self, self.running, !Task.isCancelled else { return }
                do {
                    try open()
                    self.watchdog?.received(now:ProcessInfo.processInfo.systemUptime)
                    self.rebinding = nil
                    return
                } catch {
                    guard attempt == 3 else { continue }
                    self.rebinding = nil
                    self.relayFailure(failure(error))
                }
            }
        }
    }

    func reconnect(_ source:SourceApp) {
        guard running, let meeting, let sink, source != .microphone else { return }
        connectionNote = "正在重新连接 \(source.displayName)…"
        captureLog.notice("Reconnecting selected audio source")
        receivedAudio = false
        meeting.stop()
        watchdog?.received(now:ProcessInfo.processInfo.systemUptime)
        rebind {
            try meeting.start(source,sink:sink,stereo:true)
            if source == .system { self.connectionNote = "" }
        } failure: { $0.localizedDescription }
    }

    func finishTestInput() async throws {
        input?.finish()
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        await listener?.value
        await second?.value
    }

    func stop() {
        guard running else { return }
        running = false
        monitor?.cancel()
        monitor = nil
        watchdog = nil
        rebinding?.cancel()
        rebinding = nil
        closeMicrophone()
        listener?.cancel()
        second?.cancel()
        input?.finish()
        meeting?.stop()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        input = nil; meeting = nil; sink = nil; analyzer = nil
    }
}
