import SwiftUI
import AppKit

enum PromptPosition: String, CaseIterable {
    case middle = "正中", upper = "靠上", custom = "自定"
    func origin(size:NSSize,screen:NSRect,available:NSRect) -> NSPoint {
        let middleY = screen.midY-size.height/2
        let upperY = available.maxY-size.height-max(26,available.height*0.075)
        return NSPoint(x:round(screen.midX-size.width/2),y:round(self == .middle ? middleY : upperY))
    }
}

enum SideEdge: String { case left, right }

enum PromptDrag {
    case move, top, bottom
    static let minimumHeight: CGFloat = 220
    static func fitted(_ rect: NSRect, in area: NSRect) -> NSRect {
        let height = min(area.height,max(minimumHeight,rect.height))
        let width = min(rect.width,area.width)
        return NSRect(x:min(max(rect.minX,area.minX),area.maxX-width),
                      y:min(max(rect.minY,area.minY),area.maxY-height),width:width,height:height)
    }
    func frame(from start: NSRect, by delta: NSPoint, in area: NSRect) -> NSRect {
        var result = start
        switch self {
        case .move:
            result = start.offsetBy(dx:delta.x,dy:delta.y)
        case .top:
            result.size.height = min(area.maxY-start.minY,max(Self.minimumHeight,start.height+delta.y))
        case .bottom:
            result.size.height = min(start.maxY-area.minY,max(Self.minimumHeight,start.height-delta.y))
            result.origin.y = start.maxY-result.height
        }
        return Self.fitted(result,in:area)
    }
}

// Let the borderless panel accept keyboard input only while using its editor.
// Clicking an answer must leave the keyboard with the meeting app.
final class PromptPanel: NSPanel {
    var editing = false {
        didSet { if !editing && isKeyWindow { resignKey() } }
    }
    override var canBecomeKey:Bool { editing }
}

@MainActor final class Prompter {
    private var window: NSPanel?
    var isVisible: Bool { window?.isVisible == true }
    private var side: NSPanel?
    private weak var workspace: Workspace?
    /// The small window for typing or correcting a question. It waits for me, so moving the prompt has to close it.
    private var question: NSAlert?
    func ask(_ alert: NSAlert) -> NSApplication.ModalResponse {
        question = alert
        defer { question = nil }
        return alert.runModal()
    }
    func closeQuestion() { if question != nil { NSApp.abortModal() } }
    func setEditing(_ value:Bool) { (window as? PromptPanel)?.editing = value }
    private var moved: [NSObjectProtocol] = []
    private let frameKey = "promptCustomFrame"
    /// The prompt takes the middle third of the screen, so my eyes stay near the camera.
    static func frameSize(for area: NSSize) -> NSSize {
        NSSize(width:max(420,(area.width/3).rounded()),height:min(640,max(340,(area.height*0.52).rounded())))
    }
    private static func glassPanel(_ size: NSSize) -> NSPanel {
        let p = PromptPanel(contentRect:NSRect(origin:.zero,size:size),
                        styleMask:[.nonactivatingPanel,.borderless,.fullSizeContentView],backing:.buffered,defer:false)
        p.isReleasedWhenClosed = false
        p.level = .floating
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        p.isMovableByWindowBackground = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        return p
    }
    func show(workspace: Workspace) {
        self.workspace = workspace
        let screen = (workspace.position == .custom ? savedScreen : nil) ?? NSApp.keyWindow?.screen ?? NSScreen.main
        let area = screen?.visibleFrame.size ?? NSSize(width:1440,height:900)
        var size = Self.frameSize(for:area)
        // Width stays at one third of the screen; only the height is mine to drag, and it is remembered.
        let saved = UserDefaults.standard.double(forKey:"promptHeight")
        if saved > 0 { size.height = min(max(saved,PromptDrag.minimumHeight),area.height) }
        let p = Self.glassPanel(size)
        let host = NSHostingView(rootView:FloatingPrompt(w:workspace))
        host.sizingOptions = []
        p.contentView = host
        p.setContentSize(size)
        window = p
        align(workspace.position,on:screen)
        if !workspace.promptBlocked { p.orderFrontRegardless() }
        moved = [NSWindow.didMoveNotification,NSWindow.didResizeNotification].map {
            NotificationCenter.default.addObserver(forName:$0,object:p,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.placeSide()
                }
            }
        }
    }
    private var customFrame: NSRect? {
        guard let saved = UserDefaults.standard.string(forKey:frameKey) else { return nil }
        let rect = NSRectFromString(saved)
        return rect.isEmpty ? nil : rect
    }
    private var savedScreen: NSScreen? {
        guard let rect = customFrame else { return nil }
        return NSScreen.screens.first { $0.frame.contains(NSPoint(x:rect.midX,y:rect.midY)) }
    }
    func align(_ position: PromptPosition,on screen:NSScreen? = nil) {
        guard let window, let screen = screen ?? (position == .custom ? savedScreen : nil) ?? window.screen ?? NSScreen.main else { return }
        var frame = window.frame
        frame.size.width = Self.frameSize(for:screen.visibleFrame.size).width
        if position == .custom, let saved = customFrame, savedScreen != nil {
            frame.origin = saved.origin
        } else {
            frame.origin = (position == .custom ? PromptPosition.middle : position)
                .origin(size:frame.size,screen:screen.frame,available:screen.visibleFrame)
        }
        window.setFrame(PromptDrag.fitted(frame,in:screen.visibleFrame),display:true)
        placeSide()
    }
    func remember(_ frame:NSRect) {
        UserDefaults.standard.set(NSStringFromRect(frame),forKey:frameKey)
        UserDefaults.standard.set(frame.height,forKey:"promptHeight")
        if workspace?.position != .custom { workspace?.position = .custom }
    }
    // The translation panel sits in the left or right third, level with the prompt.
    func showSide(workspace: Workspace) {
        guard window != nil else { return }
        if side == nil {
            let p = Self.glassPanel(NSSize(width:320,height:300))
            p.isMovableByWindowBackground = false
            p.contentView = NSHostingView(rootView:SideGloss(w:workspace))
            side = p
        }
        placeSide()
        if !workspace.promptBlocked { side?.orderFrontRegardless() }
    }
    func placeSide() {
        guard let window, let side, let screen = window.screen ?? NSScreen.main else { return }
        let gap = 16.0
        let main = window.frame
        let area = screen.visibleFrame
        let rightRoom = area.maxX - main.maxX, leftRoom = main.minX - area.minX
        // Use the chosen side when it fits, otherwise the side with more room, and never leave the screen.
        var right = (workspace?.sideEdge ?? .right) == .right
        if (right ? rightRoom : leftRoom) < 240 + gap*2 { right = rightRoom >= leftRoom }
        let width = max(240,min(380,(right ? rightRoom : leftRoom) - gap*2))
        let x = min(max(area.minX,right ? main.maxX + gap : main.minX - gap - width),area.maxX - width)
        side.setFrame(NSRect(x:x,y:main.minY,width:width,height:main.height),display:true)
    }
    func hideSide() {
        side?.orderOut(nil)
        side?.contentView = nil
        side = nil
    }
    func suspend() { window?.orderOut(nil); side?.orderOut(nil) }
    func resume() { window?.orderFrontRegardless(); side?.orderFrontRegardless() }
    func hide() {
        hideSide()
        for token in moved { NotificationCenter.default.removeObserver(token) }
        moved = []
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }
}

/// Drag in screen coordinates so moving the window under the pointer does not
/// feed the movement back into the next event. No global event monitor.
final class PromptGripView: NSView {
    var edge: PromptDrag = .move
    /// Lies under buttons and text and takes the pointer wherever they leave a blank.
    var behind = false
    weak var workspace: Workspace?
    private var drag: (frame:NSRect, point:NSPoint, area:NSRect)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        // It would cover the buttons above as well.
        guard !behind else { return }
        addCursorRect(bounds,cursor:edge == .move ? .openHand : .resizeUpDown)
    }
    override func mouseDown(with event:NSEvent) {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        // A second click that just misses a button must not send the window away.
        if edge == .move && !behind && event.clickCount == 2 {
            workspace?.position = .middle
            return
        }
        drag = (window.frame,window.convertPoint(toScreen:event.locationInWindow),screen.visibleFrame)
    }
    override func mouseDragged(with event:NSEvent) {
        guard let drag, let window else { return }
        let point = window.convertPoint(toScreen:event.locationInWindow)
        let delta = NSPoint(x:(point.x-drag.point.x).rounded(),y:(point.y-drag.point.y).rounded())
        var area = drag.area
        if edge == .move, let screen = NSScreen.screens.first(where:{ $0.frame.contains(point) }) {
            area = screen.visibleFrame
        }
        window.setFrame(edge.frame(from:drag.frame,by:delta,in:area),display:true)
    }
    override func mouseUp(with event:NSEvent) {
        defer { drag = nil }
        guard let drag, let window, window.frame != drag.frame else { return }
        workspace?.panel.remember(window.frame)
    }
}

private struct PromptGrip: NSViewRepresentable {
    let edge: PromptDrag
    let w: Workspace
    var behind = false
    func makeNSView(context:Context) -> PromptGripView { PromptGripView() }
    func updateNSView(_ view:PromptGripView,context:Context) {
        view.edge = edge
        view.behind = behind
        view.workspace = w
        view.toolTip = behind ? nil : edge == .move ? "拖动提词窗 · 双击回到正中" : "上下拖动调节高度"
    }
}

private struct WindowBlur: NSViewRepresentable {
    func makeNSView(context:Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named:.darkAqua)
        return view
    }
    func updateNSView(_ view:NSVisualEffectView,context:Context) {}
}

/// 加长 appends half as much again below the answer, twice at most.
struct LengthControl: View {
    @ObservedObject var w: Workspace
    let turn: Turn
    var light = false
    var body: some View {
        let busy = w.isGenerating(turn.id), full = turn.added >= Turn.extensions, invited = w.invited.contains(turn.id)
        HStack(spacing:0) {
            // An iPhone with an earlier version can still make an answer shorter.
            if turn.original != nil {
                segment("还原",on:true,tip:"恢复缩短前的回答，不调用 API") { w.restoreOriginal(turn.id) }
                Rectangle().fill(light ? Color.line : Color.white.opacity(0.2)).frame(width:1,height:13)
            }
            segment("加长",on:!turn.more.isEmpty || w.queued[turn.id] == .longer,invited:invited,
                    tip:full ? "已经加长两次" : invited ? "对方请你展开，点这里接着补一段" : "接着补一段，前面的内容不动，最多两次（⌥2）") { w.lengthen(turn.id) }
                .disabled(full).opacity(full ? 0.45 : 1)
        }
        .background(Capsule().fill(light ? Color.white : Color.white.opacity(0.06)))
        .overlay(Capsule().strokeBorder(light ? Color.line : Color.white.opacity(0.2)))
        .opacity(busy ? 0.45 : 1).disabled(busy)
    }
    private func segment(_ title: String, on: Bool, invited: Bool = false, tip: String, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Text(title).font(.system(size:12.5,weight:on || invited ? .semibold : .regular))
                .foregroundStyle(invited ? (light ? Color.signalInk : Color.signal)
                                 : on ? (light ? Color.accent : Color.ice) : (light ? Color.ink : Color.script.opacity(0.85)))
                .frame(width:44,height:23).contentShape(Rectangle())
        }.buttonStyle(.plain).help(tip).accessibilityLabel(tip)
    }
}

struct Passage: View {
    @ObservedObject var w:Workspace
    let block:PromptBlock
    var light = false
    @State private var hover = false
    @AppStorage("scriptFont") private var stored:ScriptFont = .system
    var body:some View {
        if let line = block.line {
            let joined = block.turn?.joinedPassage == true
            let pinned = w.sideOpen && w.pinnedTranslation == line.id
            let ink = light ? Color(hex:0x344959) : Color(hex:0xCAD6DF)
            let pen:Color? = block.question ? MarkerPen.red : joined ? MarkerPen.yellow :
                hover ? MarkerPen.yellow.opacity(light ? 0.38 : 0.24) : nil
            let tip = block.turn != nil ? "查看回答" : "回答这一段"
            Button {
                w.selectPassage(block,asQuestion:block.turn == nil)
            } label: {
                Text(verbatim:line.text)
                    .font(stored.font(light ? 15 : max(14,w.size*0.84),block.question || joined ? .medium : .regular))
                    .foregroundStyle(block.question || joined ? Color(hex:0x201A19) : ink)
                    .lineSpacing((light ? 15 : w.size)*0.29)
                    .textRenderer(MarkerPen(color:pen))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,8).padding(.vertical,4)
                    .overlay(alignment:.leading) {
                        if pinned { Capsule().fill(light ? Color.accent : Color.ice).frame(width:2).offset(x:-4) }
                    }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .onHover { hover = $0 }
                .help(tip + " · 右键翻译或编辑").accessibilityHint(tip)
                .contextMenu {
                    if !block.question && block.turn == nil {
                        Button("接这段话") { w.selectPassage(block) }
                    }
                    if joined {
                        Button("按问题回答") { w.selectPassage(block,asQuestion:true) }
                    }
                    Button("编辑后回答…") { w.enterQuestion(line) }
                    if !Mandarin.spoken(line.text) {
                        Button("翻译这一段") {
                            if !w.floating { w.togglePanel() }
                            w.translate(line)
                        }
                    }
                }
        }
    }
}

extension Workspace {
    func enterQuestion(_ line:Line? = nil) {
        // The menu may still be open when the conversation moves to the phone.
        guard !promptBlocked, !away else { return }
        let alert = NSAlert()
        alert.messageText = "补录问题"
        alert.informativeText = "输入或粘贴问题，按回车生成回答。使用当前回答设置。"
        let input = NSTextField(string:line?.text ?? "")
        input.frame = NSRect(x:0,y:0,width:390,height:28)
        input.placeholderString = "What would you change next time?"
        alert.accessoryView = input
        alert.addButton(withTitle:"生成回答")
        alert.addButton(withTitle:"取消")
        alert.window.initialFirstResponder = input
        alert.window.level = .floating
        panel.suspend()
        NSApp.activate(ignoringOtherApps:true)
        let result = panel.ask(alert)
        if floating && !promptBlocked { panel.resume() }
        let text = input.stringValue.trimmed
        if result == .alertFirstButtonReturn && !text.isEmpty {
            if let line { answerLine(line,correction:text) }
            else { ask(text,remember:.input,spoken:true) }
        }
    }
}

private struct FeedItem: View {
    @ObservedObject var w: Workspace
    let block:PromptBlock
    let focused: Bool
    let reviewing: Bool
    /// This is the answer on screen to be read, so report where it is.
    var reading = false
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            if block.line != nil {
                Passage(w:w,block:block)
                    .background {
                        if w.sideOpen {
                            GeometryReader { geo in
                                Color.clear.preference(key:GlossKey.self,value:GlossFrames(rows:[block.id:geo.frame(in:.named("prompt"))]))
                            }
                        }
                    }
            }
            if let turn = block.turn {
                if turn.confirmed || block.line == nil && (turn.contribution == nil || !w.dialogue.lines.contains(where:{ $0.incoming && $0.text == turn.question })) {
                    if turn.isQA {
                        Label(turn.hadImage ? "图片问答" : "问答",systemImage:turn.hadImage ? "photo" : "text.bubble")
                            .font(.caption.weight(.medium)).foregroundStyle(Color.ice)
                    } else if turn.fromScreen {
                        Label("读屏",systemImage:"text.viewfinder").font(.caption.weight(.medium)).foregroundStyle(Color.ice)
                    }
                    QuestionLine(text:turn.question,addressed:turn.addressed,addendum:turn.request != nil,
                                 size:max(14,w.size*0.81),lines:nil)
                        .contentShape(Rectangle()).onTapGesture { w.selected = turn }
                }
                response(turn)
                    .background { if reading { ReadingProbe(part:.answer) } }
                    .opacity(focused || reviewing ? 1 : 0.70)
            }
        }.background { if reading { ReadingProbe(part:.row) } }
    }
    private func response(_ turn:Turn) -> some View {
        VStack(alignment:.leading,spacing:9) {
            if turn.suggestion.guess { Text(onlyClose).font(.system(size:12,weight:.medium)).foregroundStyle(Color.ice) }
            if let parts = turn.contribution {
                ContributionText(parts:parts,size:w.size,dark:true)
            } else if turn.suggestion.text.contains("```") {
                AnswerText(text:turn.suggestion.text,size:w.size,dark:true)
            } else {
                let place = focused ? w.recital(turn) : Recital()
                SpokenPassage(text:turn.suggestion.text,size:w.size,said:place.said,next:place.next)
                    .background { if reading { ReadingProbe(part:.spoken) } }
            }
            if !turn.more.isEmpty {
                HStack(alignment:.top,spacing:12) {
                    Rectangle().fill(Color.ice.opacity(0.5)).frame(width:1)
                    if turn.more.contains("```") { AnswerText(text:turn.more,size:w.size,dark:true) }
                    else { SpokenPassage(text:turn.more,size:w.size,weight:.regular) }
                }.fixedSize(horizontal:false,vertical:true)
            }
            if focused {
                HStack(spacing:8) {
                    if w.isGenerating(turn.id) { ProgressView().controlSize(.mini).tint(Color.ice) }
                    if let issue = turn.notice ?? turn.warning { Text(issue).font(.system(size:12)).foregroundStyle(Color.ice) }
                    Spacer(minLength:8)
                    if turn.contribution == nil && w.history.contains(where:{ $0.id == turn.id }) { LengthControl(w:w,turn:turn) }
                }
            }
        }.shadow(color:.black.opacity(0.22),radius:1,y:1)
    }
}

struct FloatingPrompt: View {
    @ObservedObject var w: Workspace
    @State private var hovering = false
    @State private var follow = FeedFollow()
    @State private var interacting = false
    @State private var showSetup = false
    @State private var position = ScrollPosition(edge:.bottom)
    @State private var place = ReadingPlace()
    /// The answer I have finished with. The feed follows the conversation until the next one.
    @State private var finished: UUID?
    /// The answer I am going back to. Its arrival must not look like opening an old one.
    @State private var returning: UUID?
    @State private var gliding: Date?
    /// Where the feed was last sent, to tell its own scrolling from mine. A request can take effect a moment later.
    @State private var asked:[Double] = []
    /// First row on screen. Older ones are added on request.
    @State private var oldest: UUID?
    private var hasContent: Bool { w.lastIncoming != nil || !w.history.isEmpty || w.selected != nil }
    private var setup: Bool { !w.busy && !w.restarting && (showSetup || !hasContent) }
    /// Listening has broken off for good. The answers stay readable, and the reason stands below them.
    private var broken: String? { !setup && !w.busy && !w.restarting ? w.captureProblem : nil }
    var body: some View {
        VStack(spacing:0) {
            VStack(spacing:0) {
                handle(.top)
                GeometryReader { proxy in
                    header(compact:proxy.size.width < 480).frame(height:34)
                }.frame(height:34).padding(.horizontal,16)
            }.background(PromptGrip(edge:.move,w:w,behind:true))
            if setup { startCard } else { feed }
            VStack(spacing:0) {
                if !w.seatNote.isEmpty || broken != nil || w.busy && w.questionSurface != .floating && (!w.held.isEmpty || !w.connectionNote.isEmpty || !w.microphoneNote.isEmpty || w.liveText.isEmpty) { caption.allowsHitTesting(false) }
                QuestionBar(w:w,surface:.floating)
                    .padding(.horizontal,18).padding(.top,4)
                handle(.bottom)
            }.background(PromptGrip(edge:.move,w:w,behind:true))
        }
            .foregroundStyle(Color.script).environment(\.colorScheme,.dark)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .background {
                ZStack {
                    WindowBlur().opacity(0.92)
                    Color.glass.opacity(w.shade)
                    LinearGradient(colors:[Color.ice.opacity(0.035),.clear],startPoint:.top,endPoint:.center)
                }.allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius:17,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:17,style:.continuous).strokeBorder(Color.dusk.opacity(0.32),lineWidth:1))
            .coordinateSpace(name:"prompt")
            .onPreferenceChange(GlossKey.self) { frames in
                if w.glossLayout.frames != frames { w.glossLayout.frames = frames }
            }
            .onHover { hovering = $0 }
            .onChange(of:w.busy) { _,busy in
                // A new meeting starts at the latest words, wherever the last one was left.
                if busy { showSetup = false; follow.resume() }
            }
            .onChange(of:w.history.isEmpty && w.dialogue.lines.isEmpty) { _,cleared in
                guard cleared else { return }
                follow.resume(); finished = nil; oldest = nil; asked = []; gliding = nil
                place.measured = false; place.said = 0
            }
            .onChange(of:w.selected?.id) { _,_ in
                if w.selected?.isQA == true { showSetup = false }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didLaunchApplicationNotification)) { _ in
                if !w.busy { w.refreshApps() }
            }
    }
    private var startCard:some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing:proxy.size.height < 230 ? 10 : 18) {
                    if proxy.size.height >= 260 {
                        Image(systemName:"waveform")
                            .font(.system(size:30,weight:.medium)).foregroundStyle(Color.ice)
                            .frame(width:68,height:68).background(Color.ice.opacity(0.09),in:RoundedRectangle(cornerRadius:15,style:.continuous))
                        Text(w.captureProblem == nil ? "选择要听的声音" : "收音未连接")
                            .font(.system(size:22,weight:.semibold)).foregroundStyle(Color.script)
                    }
                    if let issue = w.captureProblem {
                        Label(issue,systemImage:"exclamationmark.triangle.fill")
                            .font(.system(size:13,weight:.medium)).foregroundStyle(Color(hex:0xFFC5AE))
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    HStack(spacing:12) {
                        Menu { AudioSources(w:w) } label: {
                            Label(w.sourceTitle,systemImage:w.source == .microphone ? "mic.fill" : "speaker.wave.2.fill")
                                .lineLimit(1).truncationMode(.tail)
                        }.menuStyle(.borderlessButton).frame(maxWidth:.infinity).help(w.sourceHint)
                            .padding(.horizontal,14).frame(height:40)
                            .background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
                        Button { w.start() } label: {
                            Label("开始收音",systemImage:"waveform")
                                .font(.system(size:14,weight:.semibold)).foregroundStyle(Color.glass)
                                .padding(.horizontal,17).frame(height:40).fixedSize()
                                .background(Color.ice,in:RoundedRectangle(cornerRadius:11))
                        }.buttonStyle(.plain).disabled(w.source == nil || w.promptBlocked)
                    }
                    Text(w.recordingNote)
                        .font(.system(size:13)).lineSpacing(3).foregroundStyle(Color.script.opacity(0.8))
                        .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:382).padding(.horizontal,24).padding(.vertical,10)
                    .frame(maxWidth:.infinity,minHeight:proxy.size.height)
            }
        }
    }
    private func handle(_ edge:PromptDrag) -> some View {
        Capsule().fill(Color.white.opacity(hovering ? 0.53 : 0.21))
            .frame(width:42,height:3)
            // Only around the bar. The rest of the edge moves the window.
            .frame(width:160,height:15)
            .overlay(PromptGrip(edge:edge,w:w))
            .frame(maxWidth:.infinity)
    }
    private func header(compact: Bool) -> some View {
        HStack(spacing:hovering ? 4 : 7) {
            HStack(spacing:7) {
                HStack(spacing:3) {
                    ForEach(0..<2,id:\.self) { _ in
                        VStack(spacing:3) {
                            ForEach(0..<3,id:\.self) { _ in Circle().frame(width:2.5,height:2.5) }
                        }
                    }
                }.foregroundStyle(Color.dusk)
                Circle().fill(w.listening ? Color.live : Color.ice).frame(width:7,height:7)
                Text(w.listening ? "LIVE" : "未收音")
                    .font(.system(size:11,weight:.semibold,design:.monospaced)).tracking(0.6)
                    .foregroundStyle(w.listening ? Color.live : Color.dusk).fixedSize()
                if w.listening && !hovering {
                    Text(w.source.map { $0 == .microphone ? $0.displayName : w.includeMe ? $0.displayName + "和我" : "只听" + $0.displayName } ?? "").lineLimit(1).font(.system(size:12)).foregroundStyle(Color.ice)
                    HStack(spacing:2) {
                        ForEach(0..<6,id:\.self) { i in
                            Capsule().fill(Double(w.level.squareRoot())*12 > Double(i)+0.1 ? Color.live : Color.white.opacity(0.24))
                                .frame(width:3,height:CGFloat(5+i*2))
                        }
                    }
                }
            }.frame(maxWidth:.infinity,minHeight:32,alignment:.leading)
                .overlay(PromptGrip(edge:.move,w:w))
            if hovering {
                Mini(icon:"textformat.size.smaller",tip:"缩小") { w.size = max(13,w.size-1) }
                Mini(icon:"textformat.size.larger",tip:"放大") { w.size = min(32,w.size+1) }
                if !compact {
                    Slider(value:$w.shade,in:0.25...0.95,step:0.05)
                        .controlSize(.mini).frame(width:58).tint(Color.ice)
                        .help("背景不透明度  \(Int((w.shade*100).rounded()))%").accessibilityLabel("背景不透明度")
                }
                Mini(icon:w.position == .middle ? "arrow.up.to.line" : "scope",tip:w.position == .middle ? "对齐屏幕上部" : "回到屏幕正中") {
                    w.position = w.position == .middle ? .upper : .middle
                }
            }
            if !setup {
                Mini(icon:"square.and.pencil",tip:"补录或粘贴问题") { w.enterQuestion() }
            }
            if !w.busy {
                if hasContent {
                    Button(showSetup ? "回看对话" : "开始收音") { showSetup.toggle() }
                        .buttonStyle(.plain).foregroundStyle(Color.ice).font(.system(size:13,weight:.semibold))
                }
            } else if w.needsReconnect || (w.canReconnect && hovering) {
                Button("重连") { w.reconnect() }.buttonStyle(.plain)
                    .foregroundStyle(Color.ice).font(.system(size:13,weight:.semibold))
            }
            Button { w.speak(w.listeningTo.next) } label: {
                Text(String(w.listeningTo.rawValue.prefix(1))).font(.system(size:12.5))
                    .foregroundStyle(Color.script.opacity(0.9))
                    .frame(width:26,height:26)
                    .background(Circle().fill(Color.white.opacity(0.07)))
                    .contentShape(Circle())
            }.buttonStyle(.plain).help("\(w.listeningTo.help)。点一下换成\(w.listeningTo.next.rawValue)")
                .accessibilityLabel("语言").accessibilityValue(w.listeningTo.rawValue)
            // What is said in Chinese needs no translation.
            if !setup, w.listeningTo != .chinese {
                Button { w.toggleSide() } label: {
                    Text("译").font(.system(size:12.5,weight:w.sideOpen ? .semibold : .regular))
                        .foregroundStyle(w.sideOpen ? Color.glass : Color.script.opacity(0.9))
                        .frame(width:26,height:26)
                        .background(Circle().fill(w.sideOpen ? Color.ice : Color.white.opacity(0.07)))
                        .contentShape(Circle())
                }.buttonStyle(.plain).help(w.sideOpen ? "收起翻译侧栏" : "同步翻译最近发言，右键英文可指定段落")
            }
            ToPhone(w:w,phone:w.phone)
            if w.listening {
                Mini(icon:"stop.circle.fill",tip:"停止收音") { w.stop() }.foregroundStyle(Color.signal)
            }
            Mini(icon:"xmark",tip:"收起提词窗，保留收音状态") { w.togglePanel() }
        }
    }
    private var feed: some View {
        let all = w.timeline
        let rows = recent(all)
        let latest = rows.last?.id
        let latestAnswer = rows.last(where:{ $0.turn != nil })?.turn
        let selected = w.selected?.lineID ?? w.selected?.id
        let focus = follow.reviewing ? follow.anchor : (selected ?? latest)
        let reading = rows.last { $0.turn != nil && $0.id == selected }
        // Words that arrived after this answer appeared.
        let after = reading.map { row in rows.filter { $0.turn == nil && $0.time > row.turn!.time }.compactMap { $0.line?.text } } ?? []
        let holding = reading.map { $0.turn!.id != finished } ?? false
        let said = holding ? reading?.turn.map { w.recital($0).share } ?? 0 : 0
        return ScrollView {
            VStack(alignment:.leading,spacing:0) {
                // Every row is measured, so nothing above the answer can push it around later.
                VStack(alignment:.leading,spacing:15) {
                    if rows.isEmpty {
                        Text("点一段发言就回答，右键可翻译或接话。")
                            .font(.system(size:15)).foregroundStyle(Color.dusk).padding(.top,8)
                    }
                    if rows.count < all.count {
                        Button("显示更早的内容") { showEarlier(all,than:rows.first?.id) }
                            .buttonStyle(.plain).font(.system(size:12,weight:.medium)).foregroundStyle(Color.ice)
                            .frame(maxWidth:.infinity)
                    }
                    ForEach(rows) { row in
                        FeedItem(w:w,block:row,focused:row.id == focus,reviewing:follow.reviewing,reading:row.id == reading?.id).id(row.id)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,24).padding(.top,12).padding(.bottom,8)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { place.content = $0 }
                Color.clear.frame(height:place.filler)
            }.coordinateSpace(name:ReadingProbe.space)
        }
        .scrollPosition($position)
        .onPreferenceChange(ReadingKey.self) { frame in
            // Without an answer to read there is no row, and an old position would leave the window blank.
            place.measured = frame.row != nil
            if let row = frame.row { place.row = row.minY }
            if let answer = frame.answer { place.answer = answer.minY; place.answerHeight = answer.height }
            place.spokenHeight = frame.spoken.map { Double($0.height) } ?? 0
        }
        .background {
            if w.sideOpen {
                GeometryReader { geo in
                    Color.clear.preference(key:GlossKey.self,value:GlossFrames(viewport:geo.frame(in:.named("prompt"))))
                }
            }
        }
        .scrollIndicators(.automatic)
        .onScrollPhaseChange { _, phase in
            interacting = phase == .tracking || phase == .interacting || phase == .decelerating
            if !interacting { settle() }
        }
        .onScrollGeometryChange(for:FeedViewport.self) { geometry in
            FeedViewport(top:geometry.visibleRect.minY,height:geometry.containerSize.height,content:geometry.contentSize.height)
        } action: { old, new in
            place.viewport = new.height
            let wasReviewing = follow.reviewing
            if interacting && !wasReviewing && new.atEnd && place.holding && place.hidden && new.top > old.top {
                finished = reading?.turn?.id
            }
            // My own scrolling is never mistaken for someone looking back.
            let mine = !follow.reviewing && !interacting && (asked.contains { abs(new.top - $0) <= 1 } || (gliding ?? .distantPast) > Date())
            if !mine { follow.moved(from:old,to:new,latest:selected ?? latest,interactive:interacting,start:reading == nil ? nil : place.start) }
            if wasReviewing && !follow.reviewing {
                // Scrolled to the end by hand: stay there instead of jumping back up to the start of the answer.
                finished = latestAnswer?.id
                if let last = latestAnswer, last.id != w.selected?.id { returning = last.id; w.selected = last }
            }
            if abs(new.top - place.offset) > 1 { settle() }
        }
        .onChange(of:place) { old,new in
            if old.offset != new.offset || old.filler != new.filler { settle(gently:old.said < new.said || (old.holding && !new.holding)) }
        }
        .onChange(of:holding,initial:true) { place.holding = holding }
        .onChange(of:reading?.turn?.aside ?? false,initial:true) { _,aside in place.aside = aside }
        .onChange(of:said) { _,value in place.said = value }
        .onChange(of:!w.speaking && (reading?.turn).map { Floor.taken(by:w.remarks(since:$0.time)) } ?? false) { _,taken in
            if taken { finished = reading?.turn?.id }
        }
        .onAppear {
            oldest = start(all,showing:selected)
            if let id = selected, id != latest && (!w.busy || w.selected?.automatic != true) { review(id) }
        }
        .onChange(of:selected) { _,id in
            defer { returning = nil }
            guard let id else { follow.resume(); return }
            if follow.within, w.selected?.automatic == true { follow.resume() }
            // The place on screen changes now anyway, so this is the moment to drop the oldest rows.
            if !follow.reviewing || !rows.contains(where:{ $0.id == id }) { oldest = start(all,showing:id) }
            if rows.count == 1 && follow.anchor != id { follow.resume() }
            // An older answer I opened is for looking back. One I just asked for is for reading aloud.
            let asked = w.selected.map { Date().timeIntervalSince($0.time) < 2 } ?? false
            if w.selected?.automatic != true, w.selected?.id != returning { if asked { follow.resume() } else if id != latest { review(id) } }
        }
        .padding(.bottom,follow.reviewing ? 36 : 0)
        .overlay(alignment:.bottom) {
            if follow.reviewing {
                Button {
                    follow.resume()
                    finished = nil
                    if let last = latestAnswer, last.id != w.selected?.id { returning = last.id; w.selected = last }
                    settle()
                } label: {
                    Label("回到最新",systemImage:"arrow.down")
                        .font(.system(size:12,weight:.semibold)).foregroundStyle(Color.glass)
                        .padding(.horizontal,13).padding(.vertical,7)
                        .background(Color.ice,in:Capsule()).shadow(color:.black.opacity(0.32),radius:6,y:2)
                }.buttonStyle(.plain).padding(.bottom,5)
            } else if holding, place.hidden, let words = after.last {
                ticker(words) { finished = reading?.turn?.id }
            }
        }
    }
    /// What the other side is saying below the visible part, on one line, so the answer does not have to move.
    private func ticker(_ words:String,follow:@escaping () -> Void) -> some View {
        Button(action:follow) {
            HStack(spacing:8) {
                Image(systemName:"arrow.down").font(.system(size:10,weight:.semibold)).foregroundStyle(Color.ice)
                Text(verbatim:words).lineLimit(1).truncationMode(.head)
                    .font(.system(size:max(12,w.size*0.72))).foregroundStyle(Color.script.opacity(0.86))
            }.padding(.horizontal,14).frame(maxWidth:.infinity,alignment:.leading).frame(height:30)
                .background(Color.glass.opacity(0.94))
                .overlay(alignment:.top) { Color.white.opacity(0.1).frame(height:1) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("对方刚说的话。点这里跟到最新")
    }
    private static let shown = 40
    private func recent(_ rows:[PromptBlock]) -> [PromptBlock] {
        guard let oldest, let first = rows.firstIndex(where:{ $0.id == oldest }) else { return rows.count > Self.shown * 2 ? rows.suffix(Self.shown) : rows }
        return Array(rows[first...])
    }
    private func start(_ rows:[PromptBlock],showing id:UUID?) -> UUID? {
        let recent = max(0,rows.count - Self.shown)
        let wanted = rows.firstIndex { $0.id == id } ?? recent
        return rows.isEmpty ? nil : rows[max(0,min(recent,wanted - 4))].id
    }
    private func showEarlier(_ rows:[PromptBlock],than id:UUID?) {
        guard let id, let first = rows.firstIndex(where:{ $0.id == id }) else { return }
        oldest = rows[max(0,first - Self.shown)].id
        review(id)
    }
    private func review(_ id:UUID) {
        follow.pause(at:id)
        position.scrollTo(id:id,anchor:.top)
    }
    /// Puts the feed where it belongs, unless I am scrolling or looking back.
    private func settle(gently:Bool = false) {
        guard !follow.reviewing, !interacting, place.ready else { return }
        // Corrections during a slow scroll would cut it short. One follows when it ends.
        if let gliding, gliding > Date() { return }
        let target = place.offset
        asked = asked.suffix(3) + [target]
        guard gently else { position.scrollTo(y:target); return }
        gliding = Date().addingTimeInterval(0.5)
        withAnimation(.easeInOut(duration:0.45)) { position.scrollTo(y:target) }
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(520))
            settle()
        }
    }
    private var caption: some View {
        HStack(spacing:8) {
            Circle().fill(broken == nil ? Color.ice : Color.signal).frame(width:5,height:5)
            Text(!w.seatNote.isEmpty ? w.seatNote : broken.map { "收音断了：" + $0 } ?? (!w.held.isEmpty ? "等你说完再答" : w.listeningHint))
                .font(.system(size:13)).foregroundStyle(Color.script.opacity(0.84)).fixedSize(horizontal:false,vertical:true)
            Spacer()
        }.padding(.horizontal,24).padding(.vertical,6)
    }
}

/// The panels have the same top edge. Publish only paragraph frames in the
/// prompter's coordinates so scrolling never has to be estimated from text.
struct GlossFrames: Equatable {
    var rows:[UUID:CGRect] = [:]
    var viewport:CGRect = .zero
}
private struct GlossKey: PreferenceKey {
    static let defaultValue = GlossFrames()
    static func reduce(value:inout GlossFrames,nextValue:()->GlossFrames) {
        let next = nextValue()
        value.rows.merge(next.rows) { _,new in new }
        if next.viewport != .zero { value.viewport = next.viewport }
    }
}

@MainActor final class GlossLayout:ObservableObject {
    @Published var frames = GlossFrames()
}

private struct AlignedGloss: View {
    @ObservedObject var w:Workspace
    @ObservedObject var layout:GlossLayout
    var body:some View {
        let frames = layout.frames
        let view = frames.viewport
        GeometryReader { proxy in
            if view.height > 0 {
                ZStack(alignment:.topLeading) {
                    ForEach(Array(frames.rows.keys),id:\.self) { id in
                        if let rect = frames.rows[id], rect.intersects(view) {
                            let text = w.translated(id)
                            if !text.isEmpty {
                                ScrollView {
                                    Text(verbatim:text)
                                        .font(.system(size:max(13,min(20,w.size * 0.81))))
                                        .lineSpacing(max(3,w.size*0.2))
                                        .foregroundStyle(Color.script)
                                        .fixedSize(horizontal:false,vertical:true)
                                        .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                                }.scrollBounceBehavior(.basedOnSize)
                                    .frame(width:proxy.size.width - 36,height:rect.height+6)
                                    .offset(x:18,y:rect.minY-view.minY+3)
                            }
                        }
                    }
                }.frame(width:proxy.size.width,height:view.height,alignment:.topLeading)
                    .clipped().offset(y:view.minY)
            } else if !w.translation.isEmpty || !w.translationIssue.isEmpty {
                ScrollView {
                    Text(verbatim:w.translationIssue.isEmpty ? w.translation : w.translationIssue)
                        .lineSpacing(6).foregroundStyle(Color.script).textSelection(.enabled)
                }.padding(.horizontal,18).padding(.top,60)
            }
        }
    }
}

struct SideGloss: View {
    @ObservedObject var w: Workspace
    var body: some View {
        ZStack(alignment:.topLeading) {
            AlignedGloss(w:w,layout:w.glossLayout)
            HStack(spacing:8) {
                Text("译").font(.system(size:13,weight:.semibold)).foregroundStyle(Color.glass)
                    .frame(width:22,height:22).background(Circle().fill(Color.ice))
                if w.pinnedTranslation != nil {
                    Button("跟随最新") { w.followTranslation() }.buttonStyle(.plain)
                        .font(.system(size:12,weight:.medium)).foregroundStyle(Color.ice)
                }
                if w.glossing { ProgressView().controlSize(.mini).tint(Color.ice) }
                Text(w.cloud.map { "发给 " + $0.provider.rawValue } ?? "仅在本机").font(.system(size:11)).lineLimit(1)
                Spacer(minLength:4)
                Mini(icon:"arrow.clockwise",tip:"重新翻译") { w.refreshGloss(force:true) }
                Mini(icon:"arrow.left.arrow.right",tip:w.sideEdge == .right ? "移到左侧" : "移到右侧") {
                    w.sideEdge = w.sideEdge == .right ? .left : .right
                }
                Mini(icon:"xmark",tip:"收起侧栏") { w.toggleSide() }
            }.foregroundStyle(Color.dusk)
                .frame(height:34).padding(.top,15).padding(.horizontal,18)
        }
            .environment(\.colorScheme,.dark)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .background {
                ZStack {
                    WindowBlur().opacity(0.92)
                    Color.glass.opacity(min(0.95,w.shade+0.08))
                }.allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius:15,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(Color.dusk.opacity(0.32),lineWidth:1))
    }
}
