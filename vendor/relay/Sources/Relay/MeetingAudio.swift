import AppKit
import AVFoundation
import CoreAudio
import OSLog

// Only device state transitions. Never log samples, captions, meeting names or questions.
let captureLog = Logger(subsystem:AppID.current,category:"AudioSession")

// System-wide capture is a distinct, explicit source. A missing meeting
// process must never fall back to audio from unrelated applications.
final class MeetingAudio {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label:"Relay.audio.tap",qos:.userInitiated)
    private var attached = Set<AudioObjectID>()
    /// The output device or the tap's own format changed, so the running stream no longer matches.
    var changed:(() -> Void)?
    private var listeners:[(AudioObjectID,AudioObjectPropertyAddress,AudioObjectPropertyListenerBlock)] = []

    // Only the meeting and audio helpers shipped inside Zoom Workplace.
    static let zoomID = "us.zoom.xos"
    static let zoomHelpers = ["us.zoom.caphost","us.zoom.CptHost","us.zoom.ZoomMeeting","us.zoom.ZoomHybridConf"]
    static func belongs(_ bundle: String, to target: String) -> Bool {
        guard !target.isEmpty else { return false }
        if target == zoomID && zoomHelpers.contains(bundle) { return true }
        if bundle == target { return true }
        guard bundle.hasPrefix(target + ".") else { return false }
        let suffix = bundle.dropFirst(target.count+1).lowercased()
        return suffix == "helper" || suffix.hasPrefix("helper.")
    }

    // Both discovery and capture use the same process ownership checks. An
    // arbitrary substring, similar app name or shared web renderer isn't enough.
    struct Owner {
        let id:String
        let pids:Set<pid_t>
        let roots:Set<String>
        init(id:String,pids:Set<pid_t>,roots:Set<String> = []) {
            self.id = id; self.pids = pids; self.roots = roots
        }
        init(_ id:String,instances:[NSRunningApplication]) {
            self.init(id:id,pids:Set(instances.map(\.processIdentifier)),
                      roots:Set(instances.compactMap { $0.bundleURL?.standardizedFileURL.path }))
        }
        func matches(_ process:AudioProcess) -> Bool {
            guard !id.isEmpty && !pids.isEmpty else { return false }
            if pids.contains(process.pid) || MeetingAudio.belongs(process.bundle,to:id) { return true }
            guard let executable = process.executable else { return false }
            return roots.contains { executable.hasPrefix($0 + "/Contents/") }
        }
    }
    struct AudioProcess {
        let object:AudioObjectID
        let pid:pid_t
        let bundle:String
        let executable:String?
        let activity:AudioActivity
    }
    private static func processes(newOutputsBeyond attached:Set<AudioObjectID>? = nil) throws -> [AudioProcess] {
        try AudioHardwareSystem.shared.processes.compactMap { process in
            if let attached, attached.contains(process.id) { return nil }
            let playing = (try? process.isRunningOutput) == true
            if attached != nil && !playing { return nil }
            guard let pid = try? process.pid, pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return nil }
            var state:AudioActivity = []
            if attached == nil, (try? process.isRunningInput) == true { state.insert(.input) }
            if playing { state.insert(.output) }
            return AudioProcess(object:process.id,pid:pid,bundle:(try? process.bundleID) ?? "",
                executable:NSRunningApplication(processIdentifier:pid)?.executableURL?.standardizedFileURL.path,
                activity:state)
        }
    }
    static func activity(owners:[Owner],processes:[AudioProcess]) -> [String:AudioActivity] {
        var result = [String:AudioActivity]()
        for process in processes where !process.activity.isEmpty {
            for owner in owners where owner.matches(process) {
                result[owner.id,default:[]].formUnion(process.activity)
            }
        }
        return result
    }
    // Only process metadata. No audio tap, window inspection or microphone.
    static func discover() -> SourceCatalog {
        let apps = SourceApp.running
        let running = NSWorkspace.shared.runningApplications
        let owners = apps.map { app in Owner(app.id,instances:running.filter { $0.bundleIdentifier == app.id }) }
        return SourceCatalog(apps:apps,activity:activity(owners:owners,processes:(try? processes()) ?? []))
    }
    private static func matching(_ app:SourceApp,newOutputsBeyond attached:Set<AudioObjectID>? = nil) throws -> [AudioProcess] {
        let owner = Owner(app.id,instances:NSRunningApplication.runningApplications(withBundleIdentifier:app.id))
        guard !owner.pids.isEmpty else { throw AudioProblem("请先打开 \(app.displayName)，然后刷新应用列表。") }
        return try processes(newOutputsBeyond:attached).filter(owner.matches)
    }
    func needsRefresh(_ app:SourceApp) -> Bool {
        guard app != .system, app != .microphone else { return false }
        return (try? Self.matching(app,newOutputsBeyond:attached).isEmpty) == false
    }
    func start(_ app: SourceApp, sink: InputSink, stereo:Bool = false) throws {
        let description: CATapDescription
        if app == .system {
            let own = try AudioHardwareSystem.shared.processes.filter {
                (try? $0.pid) == ProcessInfo.processInfo.processIdentifier
            }
            description = CATapDescription(monoGlobalTapButExcludeProcesses:own.map(\.id))
        } else {
            description = try Self.appTap(app,stereo:stereo)
        }
        do {
            try connect(description, app:app, sink:sink)
            attached = Set(description.processes)
        }
        catch {
            stop()
            throw error
        }
    }
    static func appTap(_ app: SourceApp, stereo:Bool = false) throws -> CATapDescription {
        guard app != .system, app != .microphone, !app.id.isEmpty else { throw AudioProblem("请选择会议应用。") }
        return description(for:app,matching:try matching(app),stereo:stereo)
    }
    static func description(for app:SourceApp,matching processes:[AudioProcess],stereo:Bool) -> CATapDescription {
        let ids = processes.map(\.object)
        let tap = stereo ? CATapDescription(stereoMixdownOfProcesses:ids) : CATapDescription(monoMixdownOfProcesses:ids)
        // The app may not open an audio stream until joining a call. Helpers
        // identified only by their location are included by object ID only.
        var bundles = [app.id] + (app.id == zoomID ? zoomHelpers : [])
        for process in processes where belongs(process.bundle,to:app.id) && !bundles.contains(process.bundle) {
            bundles.append(process.bundle)
        }
        tap.bundleIDs = bundles
        tap.isExclusive = false
        tap.isProcessRestoreEnabled = true
        return tap
    }
    private func connect(_ description: CATapDescription, app: SourceApp, sink: InputSink) throws {
        description.name = "Relay · " + app.name
        description.isPrivate = true
        description.isExclusive = app == .system
        description.isProcessRestoreEnabled = app != .system
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description,&tap),"连接音源")
        let object = AudioHardwareTap(id:tap)
        var stream = try object.format
        guard let format = AVAudioFormat(streamDescription:&stream) else { throw AudioProblem("无法读取应用音频格式。") }
        let config: [String:Any] = [
            kAudioAggregateDeviceNameKey: "Relay Interview Audio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey:try object.uid,kAudioSubTapDriftCompensationKey:true]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary,&aggregate),"创建音频设备")
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc,aggregate,queue) { _, input, _, _, _ in
            Self.deliver(input,format:format,sink:sink)
        },"连接音频流")
        try check(AudioDeviceStart(aggregate,proc),"启动音频设备")
        watch(rate:stream.mSampleRate,channels:stream.mChannelsPerFrame)
        captureLog.notice("Audio device started, channels=\(format.channelCount,privacy:.public), rate=\(format.sampleRate,privacy:.public)")
    }
    private static func defaultOutput() -> AudioObjectID {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&device)
        return device
    }
    private static func address(_ selector:AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }
    /// Report real changes only. Core Audio also notifies when nothing relevant is different.
    private func watch(rate:Double,channels:UInt32) {
        let tap = tap, output = Self.defaultOutput()
        var reported = false
        let check:AudioObjectPropertyListenerBlock = { [weak self] _,_ in
            guard !reported else { return }
            let now = try? AudioHardwareTap(id:tap).format
            let same = now.map { $0.mSampleRate == rate && $0.mChannelsPerFrame == channels } ?? true
            guard !same || Self.defaultOutput() != output else { return }
            reported = true
            self?.changed?()
        }
        for (object,selector) in [(tap,kAudioTapPropertyFormat),(AudioObjectID(kAudioObjectSystemObject),kAudioHardwarePropertyDefaultOutputDevice)] {
            var address = Self.address(selector)
            if AudioObjectAddPropertyListenerBlock(object,&address,queue,check) == noErr { listeners.append((object,address,check)) }
        }
    }
    static func deliver(_ input:UnsafePointer<AudioBufferList>,format:AVAudioFormat,sink:InputSink) {
        guard input.pointee.mNumberBuffers > 0,
              input.pointee.mBuffers.mDataByteSize > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat:format,bufferListNoCopy:input) else { return }
        sink.push(pcm)
    }
    private func check(_ code: OSStatus,_ step:String) throws {
        if code != noErr {
            captureLog.error("Core Audio failed at \(step,privacy:.public), OSStatus=\(code,privacy:.public)")
            throw AudioProblem("\(step)失败（\(code)）。请检查 Relay 的系统录音权限，再点「开始收音」。")
        }
    }
    func stop() {
        attached = []
        for (object,address,block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object,&address,queue,block)
        }
        listeners = []
        if let proc {
            captureLog.notice("Audio device stopping")
            AudioDeviceStop(aggregate,proc)
            AudioDeviceDestroyIOProcID(aggregate,proc)
            self.proc = nil
        }
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { stop() }
}
