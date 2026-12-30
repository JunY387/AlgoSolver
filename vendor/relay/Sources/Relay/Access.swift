import SwiftUI
import AVFoundation

@MainActor
extension Workspace {
    func refreshAccess() {
        screenAllowed = CGPreflightScreenCaptureAccess()
        micAccess = AVCaptureDevice.authorizationStatus(for:.audio)
    }
    func systemSettings(_ item: String) {
        guard let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_" + item),
              NSWorkspace.shared.open(url) else {
            error = "请打开系统设置 → 隐私与安全性。"; return
        }
    }
    func askScreen() {
        if !CGPreflightScreenCaptureAccess() {
            if requestedScreen { systemSettings("ScreenCapture"); return }
            requestedScreen = true
            _ = CGRequestScreenCaptureAccess()
        }
        refreshAccess()
    }
    func askMic() {
        if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for:.audio)
                refreshAccess()
            }
        } else { systemSettings("Microphone") }
    }
    func openReader() {
        refreshAccess()
        if screenAllowed {
            readerOpen = true
        } else {
            page = .access
            askScreen()
        }
    }
    func openExample() {
        guard let pageURL = Bundle.main.url(forResource:"Practice",withExtension:"html"),
              NSWorkspace.shared.open(pageURL) else { error = "没有找到可打开本机测试页的浏览器。"; return }
    }
    func trial(_ app: SourceApp) {
        guard !busy else { return }
        includeMe = false
        selectSource(app)
        askToStart(testing:true)
    }
}

struct AccessView: View {
    @ObservedObject var w: Workspace
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Text("只为 Relay 授权。无需开启「系统与 App 保护覆盖」。").foregroundStyle(Color.sub)
                    Spacer()
                    Button { w.refreshAccess() } label: { Label("刷新状态",systemImage:"arrow.clockwise") }
                        .buttonStyle(Action(compact:true))
                }
                VStack(spacing:0) {
                    row("macwindow","读取窗口画面",w.screenAllowed ? "已允许" : "待授权",w.screenAllowed,
                        "选择一个窗口，读取一帧并识别题目。截图不写入磁盘。") {
                        if w.screenAllowed {
                            Button("读屏答题") { w.openReader() }.buttonStyle(Action(kind:.soft))
                        } else {
                            Button(w.requestedScreen ? "打开系统设置" : "允许录屏") { w.askScreen() }.buttonStyle(Action(kind:.primary))
                        }
                    }
                    Divider()
                    row("speaker.wave.2","系统录音",w.listening && w.source != .microphone ? "收音中" : (w.systemSignal ? "已收到声音" : "待试音"),w.systemSignal,
                        "用浏览器播放测试题。测试会收听 Mac 的全部系统声音。") {
                        trialButton(.system,"测试系统声音")
                    }
                    Divider()
                    row("mic","麦克风",micTitle,w.micAccess == .authorized,
                        "单人练习时，对着麦克风念一句英文问题。") {
                        if w.micAccess == .authorized {
                            trialButton(.microphone,"麦克风试说")
                        } else {
                            Button(w.micAccess == .notDetermined ? "允许麦克风" : "打开系统设置") { w.askMic() }
                                .buttonStyle(Action(kind:.primary))
                        }
                    }
                }.padding(.horizontal,19).card()
                if w.requestedScreen && !w.screenAllowed {
                    Text("在「录屏与系统录音」中为 Relay 允许录屏和系统录音。若已开启仍显示待授权，请按 ⌘Q 退出并重新打开。")
                        .font(.system(size:13)).foregroundStyle(Color.accent)
                }
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text("多轮对话练习").font(.system(size:16,weight:.semibold))
                        Spacer()
                        Button { w.openExample() } label: { Label("打开本地测试页",systemImage:"arrow.up.right.square") }
                            .buttonStyle(Action(kind:.soft,compact:true))
                    }
                    Text("How would you design a rate limiter?").font(.system(size:19,weight:.medium))
                    Text("测试页有 11 段英文音频。开始收音后逐句播放，可练代码追问、行为题和讨论接话。测试读屏时，选择浏览器窗口并框选英文题目。")
                        .lineSpacing(3).foregroundStyle(Color.sub)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(20).card()
                HStack {
                    Button("录屏与系统录音设置") { w.systemSettings("ScreenCapture") }
                    Text("·")
                    Button("麦克风设置") { w.systemSettings("Microphone") }
                    Spacer()
                    Text("Relay " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")).foregroundStyle(Color.sub)
                }.font(.system(size:12)).buttonStyle(.plain).foregroundStyle(Color.accent)
            }.padding(1)
        }
        .onAppear { w.refreshAccess() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in w.refreshAccess() }
    }
    var micTitle: String {
        switch w.micAccess {
        case .authorized: "已允许"
        case .notDetermined: "待授权"
        case .restricted: "已限制"
        default: "未允许"
        }
    }
    func trialButton(_ app: SourceApp,_ title: String) -> some View {
        Button(w.busy && w.source == app ? "停止收音" : title) {
            if w.busy { w.stop() } else { w.trial(app) }
        }.buttonStyle(Action(kind:w.busy && w.source == app ? .danger : .soft))
            .disabled(w.busy && w.source != app)
    }
    func row<Actions: View>(_ icon: String,_ title: String,_ status: String,_ on: Bool,_ detail: String,
                            @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing:14) {
            Image(systemName:icon).font(.system(size:19,weight:.medium)).foregroundStyle(Color.accent)
                .frame(width:43,height:43).background(Color.accentWash,in:RoundedRectangle(cornerRadius:12))
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text(title).font(.system(size:15,weight:.semibold))
                    Tag(text:status,color:on ? .mintDark : .sub)
                }
                Text(detail).foregroundStyle(Color.sub).font(.system(size:13)).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            actions()
        }.padding(.vertical,18)
    }
}
