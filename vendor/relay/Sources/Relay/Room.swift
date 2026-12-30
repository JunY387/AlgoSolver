import SwiftUI

struct Root: View {
    @ObservedObject var w: Workspace
    var body: some View {
        Group {
            if w.away { Away(w:w,phone:w.phone) } else { pages }
        }
        .frame(minWidth:950,minHeight:675)
        .background(Color.paper).foregroundStyle(Color.ink)
        .tint(.accent).environment(\.colorScheme,.light)
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.willBeginSheetNotification)) { _ in w.sheetChanged(open:true) }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didEndSheetNotification)) { _ in w.sheetChanged(open:false) }
        .sheet(isPresented:$w.checking) { PreflightSheet(w:w) }
        .sheet(isPresented:$w.readerOpen) {
            ScreenReaderView(w:w)
        }
        .sheet(item:$w.merging) { merge in ImportSheet(w:w,merge:merge) }
        .sheet(item:$w.editor) { record in
            EditRecord(w:w,record:record).environment(\.colorScheme,.light)
        }
        .alert("操作未完成",isPresented:Binding(get:{w.error != nil},set:{ if !$0 {w.error = nil} })) {
            Button("知道了") { w.error = nil }
        } message: { Text(w.error ?? "") }
        .alert("开始\(w.listeningTo.name)转写",isPresented:$w.consent) {
            Button("取消",role:.cancel) { w.trying = false }
            Button("确认并开始") { w.start() }
        } message: {
            Text(w.recordingNote)
        }
    }

    private var pages: some View {
        HStack(spacing:0) {
            sidebar
            Group {
                if w.page == .room { Room(w:w) }
                else {
                    VStack(alignment:.leading,spacing:20) {
                        Text(w.page.rawValue).font(.system(size:25,weight:.semibold))
                        Group {
                            switch w.page {
                            case .room: EmptyView()
                            case .access: AccessView(w:w)
                            case .library: Knowledge(w:w)
                            case .deck: Deck(w:w)
                            case .recent: Recent(w:w)
                            case .settings: Preferences(w:w)
                            }
                        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    }
                }
            }.padding(.horizontal,29).padding(.top,20).padding(.bottom,18).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }

    /// Icons only. The name of each page appears when the pointer rests on it.
    var sidebar: some View {
        VStack(spacing:8) {
            Brand(dimension:30).padding(.top,18).padding(.bottom,16)
            nav(.room,"mic"); nav(.library); nav(.deck); nav(.recent)
            Spacer()
            if w.busy && w.page != .room {
                Button { w.stop() } label: {
                    Image(systemName:"stop.fill").foregroundStyle(Color.signal).frame(width:44,height:42).contentShape(Rectangle())
                }.buttonStyle(.plain).help("停止收音").accessibilityLabel("停止收音")
            }
            nav(.access); nav(.settings)
        }.padding(.bottom,14).frame(width:64).background(Color.rail).environment(\.colorScheme,.dark)
    }
    func nav(_ page: Page,_ icon:String? = nil) -> some View {
        Button { w.page = page } label: {
            Image(systemName:icon ?? page.icon).font(.system(size:17,weight:.medium))
                .foregroundStyle(w.page == page ? Color.ice : Color.dusk)
                .frame(width:44,height:42)
                .background(w.page == page ? Color.railSelection : .clear,in:RoundedRectangle(cornerRadius:9))
                .overlay(alignment:.topTrailing) {
                    if page == .room && w.listening { Circle().fill(Color.live).frame(width:7,height:7).padding(6) }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(page.rawValue).accessibilityLabel(page.rawValue)
            .accessibilityAddTraits(w.page == page ? .isSelected : [])
    }
}

/// The whole window while the conversation is on the phone: the dial and the way back. Nothing here comes from what was said.
struct Away: View {
    @ObservedObject var w: Workspace
    @ObservedObject var phone: PhoneHost
    var body: some View {
        VStack(spacing:30) {
            Dial(w:w)
            WayBack(w:w)
            // Only a problem gets words.
            if !problems.isEmpty {
                HStack(spacing:10) {
                    Text(problems.joined(separator:"\n")).font(.system(size:13)).foregroundStyle(Color.signalInk).multilineTextAlignment(.center)
                    if w.needsReconnect { Mini(icon:"arrow.clockwise",tip:"重连声音") { w.reconnect() }.foregroundStyle(Color.signalInk) }
                }.frame(maxWidth:460)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    /// A lost phone must not hide that the sound has stopped as well.
    private var problems: [String] {
        let sound = w.restarting ? "听写断了，正在自动接上"
            : [w.archiveIssue,w.captureProblem ?? "",w.needsReconnect ? w.listeningHint : ""].first { !$0.isEmpty } ?? ""
        return [phone.connected ? "" : "手机断开了，正在等它回来",sound].filter { !$0.isEmpty }
    }
}

private struct WayBack: View {
    let w: Workspace
    var body: some View {
        Button { w.moveToMac() } label: { Label("切回电脑",systemImage:"macwindow") }
            .buttonStyle(Action()).help("切回电脑  " + AnswerKey.move.label)
    }
}

/// A sheet stays open with what I typed in it, but shows nothing except the way back while the conversation is on the phone.
struct EmptyWhileAway: ViewModifier {
    @ObservedObject var w: Workspace
    func body(content: Content) -> some View {
        content.opacity(w.away ? 0 : 1).disabled(w.away).accessibilityHidden(w.away).background(Color.paper)
            .overlay { if w.away { WayBack(w:w) } }
    }
}

struct AudioSources: View {
    @ObservedObject var w: Workspace
    var body: some View {
        Button { w.useAutomaticSource() } label: {
            Label("自动推荐",systemImage:w.manualSource == nil ? "checkmark" : "waveform")
        }
        group("正在使用输入和输出",w.sources.duplex)
        group("正在输出音频",w.sources.playback)
        let waiting = w.sources.idle
        group("会议应用与浏览器",waiting.filter { $0.browser || $0.meetingClient })
        let others = waiting.filter { !$0.browser && !$0.meetingClient }
        if !others.isEmpty {
            Menu("其他已打开的应用") { ForEach(others) { item($0) } }
        }
        Divider()
        item(.microphone)
        item(.system)
        Button("刷新应用列表") { w.refreshApps() }
    }
    @ViewBuilder private func group(_ title:String,_ apps:[SourceApp]) -> some View {
        if !apps.isEmpty {
            Section(title) { ForEach(apps) { item($0) } }
        }
    }
    private func item(_ app:SourceApp) -> some View {
        Button { w.selectSource(app) } label: {
            if w.manualSource?.id == app.id { Label(app.displayName,systemImage:"checkmark") }
            else { Text(app.displayName) }
        }
    }
}

/// One round button before the interview. Then the question, the answer and a dial that shows the hour.
struct Room: View {
    @ObservedObject var w: Workspace
    @State private var typing = false
    @State private var talk = false
    @FocusState private var writing: Bool
    private var idle: Bool { !w.busy && !w.restarting && w.selected == nil }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                if w.preparedOnly { Tag(text:"仅用预备资料",icon:"checkmark.shield") }
                Spacer()
                if w.cloud?.provider == .claude { SpendingButton(spending:.shared) }
                if w.seat == .mac { ToPhone(w:w,phone:w.phone,light:true) }
                PhoneButton(w:w,phone:w.phone,compact:true)
                Button { w.togglePanel() } label: { Image(systemName:w.floating ? "rectangle.inset.filled" : "rectangle") }
                    .buttonStyle(Action()).keyboardShortcut("p",modifiers:[.command,.shift]).accessibilityLabel("提词窗")
                    .help((w.floating ? "收起提词窗" : "打开提词窗") + (w.hotKeyReady ? "  \(w.shortcut.rawValue)" : "  ⌘⇧P"))
            }.frame(height:34).padding(.bottom,12)
            if idle { start } else { conversation }
            bar
        }
        // Shortcuts that work whether or not the text field is open.
        .background {
            Group {
                Button("") { w.openReader() }.keyboardShortcut("r",modifiers:[.shift,.command])
                if !typing { Button("") { w.joinDiscussion(useInput:false) }.keyboardShortcut("j",modifiers:.command) }
            }.opacity(0).accessibilityHidden(true)
        }
        .onAppear { w.refreshApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didLaunchApplicationNotification)) { _ in w.refreshApps() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in w.refreshApps() }
    }

    // MARK: Before
    private var start: some View {
        VStack(spacing:0) {
            Spacer()
            Button { w.askToStart() } label: {
                Image(systemName:"mic.fill").font(.system(size:46,weight:.medium)).foregroundStyle(.white)
                    .frame(width:172,height:172)
                    .background(w.source == nil ? Color.dusk : Color.accent,in:Circle())
                    .background { Circle().fill(Color.accentWash).padding(-14) }
                    .contentShape(Circle())
            }.buttonStyle(.plain).disabled(w.source == nil).help("开始收音").accessibilityLabel("开始收音")
            HStack(spacing:12) {
                source
            }.font(.system(size:15)).padding(.top,38)
            HStack(spacing:22) {
                check("资料",good:w.knowledgeIssue.isEmpty && !w.libraryText.isEmpty) { w.page = .library }
                check("模型",good:w.cloud != nil && w.cloudIssue.isEmpty) { w.page = .settings }
                check("声音",good:w.source != nil && w.source?.unsupported != true && w.captureProblem == nil) { w.checking = true }
            }.padding(.top,22)
            // Only a problem gets words.
            if let issue = [w.seatNote,w.archiveIssue,w.captureProblem,w.source?.unsupported == true ? w.sourceHint : nil,w.knowledgeIssue,w.cloudIssue].compactMap({ $0 }).first(where:{ !$0.isEmpty }) {
                Text(issue).font(.system(size:13)).foregroundStyle(Color.signalInk).multilineTextAlignment(.center)
                    .frame(maxWidth:460).padding(.top,16)
            }
            Spacer()
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    @ViewBuilder private var source: some View {
        Menu { AudioSources(w:w) } label: { Text(w.sourceTitle).lineLimit(1) }
            .menuStyle(.borderlessButton).fixedSize().help(w.sourceHint)
        if w.source != .microphone {
            Button { w.recordMe(!w.includeMe) } label: {
                Image(systemName:w.includeMe ? "person.wave.2.fill" : "person.wave.2")
                    .foregroundStyle(w.includeMe ? Color.accent : Color.sub).frame(width:28,height:28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(w.includeMe ? "也记我说的：开。建议戴耳机" : "也记我说的：关").accessibilityLabel("也记我说的")
                .accessibilityValue(w.includeMe ? "开" : "关")
        }
        TongueSwitch(w:w)
    }
    private func check(_ name:String,good:Bool,action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:5) {
                Image(systemName:good ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(good ? Color.mintDark : Color.signalInk)
                Text(name).foregroundStyle(Color.sub)
            }.font(.system(size:13)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(good ? "正常" : "要处理")
    }

    // MARK: During and after
    private var conversation: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(alignment:.top,spacing:28) {
                VStack(alignment:.leading,spacing:8) {
                    if let turn = w.selected {
                        QuestionLine(text:turn.question,addressed:turn.addressed,addendum:turn.request != nil,
                                     size:23,lines:3,light:true,joined:turn.joinedPassage).textSelection(.enabled)
                        HStack(spacing:7) {
                            if w.generating { ProgressView().controlSize(.mini) }
                            if turn.suggestion.guess { Text(onlyClose).font(.system(size:12,weight:.medium)).foregroundStyle(Color.accent) }
                            if let issue = turn.notice ?? turn.warning { Text(issue).font(.system(size:12)).foregroundStyle(Color.sub) }
                        }
                    } else {
                        Text(w.liveText.isEmpty ? w.listeningHint : w.liveText).font(.system(size:19)).foregroundStyle(Color.sub).lineLimit(3).truncationMode(.head)
                    }
                    if let trouble { Text(trouble).font(.system(size:12)).foregroundStyle(Color.signalInk) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                Dial(w:w)
            }
            if let turn = w.selected {
                ScrollView {
                    Group {
                        if let parts = turn.contribution { ContributionText(parts:parts) } else { AnswerText(text:turn.full,size:20) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,7).padding(.bottom,10)
                }.id(turn.id).padding(.top,20)
            } else { Spacer() }
            if talk {
                ScrollView {
                    LazyVStack(spacing:8) { ForEach(w.timeline.filter { $0.line != nil }) { Passage(w:w,block:$0,light:true) } }
                }.defaultScrollAnchor(.bottom).frame(height:150).padding(.top,8)
            } else if w.busy, w.selected != nil, !w.liveText.isEmpty {
                Text(w.liveText).font(.system(size:13)).foregroundStyle(Color.sub).lineLimit(1).truncationMode(.head)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
            }
        }.frame(maxHeight:.infinity)
    }
    private var trouble: String? {
        if !w.seatNote.isEmpty { return w.seatNote }
        if w.restarting { return "听写断了，正在自动接上" }
        if !w.archiveIssue.isEmpty { return w.archiveIssue }
        if let issue = w.captureProblem, !w.busy { return issue }
        if !w.held.isEmpty { return "等你说完再答" }
        // Without a turn or live text, the hint is already the large line above.
        if w.busy, w.selected != nil || !w.liveText.isEmpty,
           !w.connectionNote.isEmpty || !w.microphoneNote.isEmpty || (w.waitingForInput && !w.inputSignal) { return w.listeningHint }
        return [w.knowledgeIssue,w.selected?.issue == nil ? w.cloudIssue : ""].first { !$0.isEmpty }
    }
    private var bar: some View {
        VStack(spacing:8) {
            if typing || w.questionSurface == .room {
                HStack(spacing:10) {
                    QuestionBar(w:w,surface:.room)
                    if w.questionSurface != .room {
                        TextField("问题",text:$w.input,axis:.vertical).font(.system(size:15)).lineLimit(1...5).textFieldStyle(.plain)
                            .focused($writing).onAppear { writing = true }.onSubmit { w.sendInput() }
                        Mini(icon:"text.viewfinder",tip:"读屏答题  ⌘⇧R") { w.openReader() }.foregroundStyle(Color.sub)
                        JoinButton(w:w).keyboardShortcut("j",modifiers:.command)
                        Button { w.sendInput() } label: {
                            Image(systemName:"arrow.up").font(.system(size:16,weight:.semibold)).foregroundStyle(.white)
                                .frame(width:33,height:33).background(w.input.trimmed.isEmpty ? Color.dusk : Color.accent,in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain).disabled(w.input.trimmed.isEmpty).keyboardShortcut(.return,modifiers:.command).help("提交问题  ⌘↩").accessibilityLabel("提交问题")
                    }
                }.padding(.leading,16).padding(.trailing,10).padding(.vertical,8).card(13)
            }
            HStack(spacing:10) {
                Mini(icon:"keyboard",tip:"输入问题") { typing.toggle() }.foregroundStyle(typing ? Color.accent : Color.sub)
                if !idle { Mini(icon:"text.bubble",tip:"字幕") { talk.toggle() }.foregroundStyle(talk ? Color.accent : Color.sub) }
                if w.canReconnect { Mini(icon:"arrow.clockwise",tip:"重连声音") { w.reconnect() }.foregroundStyle(w.needsReconnect ? Color.signalInk : Color.sub) }
                if w.busy && !w.liveText.trimmed.isEmpty { Mini(icon:"questionmark.bubble",tip:"回答对方刚才说的  ⌥1") { w.answerMissed() }.foregroundStyle(Color.sub) }
                if !idle && !w.busy {
                    source.font(.system(size:13))
                    Mini(icon:"checklist",tip:"开场前检查") { w.checking = true }.foregroundStyle(Color.sub)
                    if w.archived {
                        Mini(icon:"plus.circle",tip:"新一场。这一场已存档") { w.nextMeeting() }.foregroundStyle(Color.sub)
                    }
                }
                Spacer()
                if let turn = w.selected { tools(turn) }
            }.frame(height:30)
        }.padding(.top,8)
    }
    @ViewBuilder private func tools(_ turn:Turn) -> some View {
        Group {
            if !turn.suggestion.hits.isEmpty {
                Menu {
                    ForEach(turn.suggestion.hits,id:\.record.id) { hit in
                        Button(hit.record.title) { if let card = hit.record.card { w.openCard(card.id) } else { w.editor = hit.record } }
                    }
                } label: { Image(systemName:"text.book.closed") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("依据").accessibilityLabel("依据")
            }
            if w.generating {
                Mini(icon:"stop.circle",tip:"中止生成") { w.stopGeneration() }
            } else if turn.contribution != nil {
                Mini(icon:"arrow.triangle.2.circlepath",tip:"换一个") { w.joinDiscussion(useInput:false) }
            } else if !turn.isQA && !turn.joinedPassage {
                Menu {
                    ForEach(Kind.allCases,id:\.self) { kind in Button(kind.rawValue) { w.ask(turn.question,forced:kind,fresh:true) } }
                } label: { Image(systemName:"arrow.triangle.2.circlepath") } primaryAction: {
                    w.ask(turn.question,forced:turn.suggestion.kind,fresh:true)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("重新生成。按住可选题型").accessibilityLabel("重新生成")
            }
            Mini(icon:w.lastCopied ? "checkmark" : "doc.on.doc",tip:"复制") { w.copyAnswer() }
            Mini(icon:"bookmark",tip:"存入预备题库") { w.editTurn() }.disabled(w.generating)
        }.foregroundStyle(Color.sub)
        if turn.contribution == nil && w.history.contains(where:{ $0.id == turn.id }) { LengthControl(w:w,turn:turn,light:true) }
    }
}

/// Sixty marks for sixty minutes. The marks fill as time passes, and the ring in the middle moves with the sound.
struct Dial: View {
    @ObservedObject var w: Workspace
    @State private var over = false
    /// Stop also stops an automatic restart that is on its way.
    private var active: Bool { w.busy || w.restarting }
    static func clock(_ seconds:Int) -> String {
        let s = max(0,seconds)
        return s < 3600 ? String(format:"%d:%02d",s/60,s%60) : String(format:"%d:%02d:%02d",s/3600,s/60%60,s%60)
    }
    var body: some View {
        TimelineView(.periodic(from:.now,by:1)) { now in
            let seconds = w.startedAt.map { Int((active ? now.date : w.stoppedAt ?? now.date).timeIntervalSince($0)) } ?? 0
            Button { if active { w.stop() } else { w.askToStart() } } label: {
                ZStack {
                    ForEach(0..<60,id:\.self) { minute in
                        Capsule().fill(minute < seconds/60 || (w.busy && minute == min(59,seconds/60)) ? Color.accent : Color.line)
                            .frame(width:2.5,height:minute % 15 == 0 ? 10 : 7).offset(y:-45).rotationEffect(.degrees(Double(minute)*6))
                    }
                    Circle().fill(w.listening ? Color.accentWash : .clear).frame(width:56 + 16*Double(min(1,w.level.squareRoot())))
                    if !w.preparing.isEmpty { ProgressView().controlSize(.small) }
                    else if over || !active { Image(systemName:active ? "stop.fill" : "mic.fill").font(.system(size:19)).foregroundStyle(active ? Color.signalInk : Color.accent) }
                    else { Text(Self.clock(seconds)).font(.system(size:seconds < 3600 ? 16 : 13,weight:.medium,design:.monospaced)) }
                }.frame(width:102,height:102).contentShape(Circle())
            }.buttonStyle(.plain).onHover { over = $0 }.disabled(!active && w.source == nil)
                .help(active ? "停止收音" : "继续收音").accessibilityLabel(active ? "停止收音" : "继续收音").accessibilityValue(Self.clock(seconds))
        }
    }
}

/// 自动, 英文 or 中文: what I listen for and what I am given to say. It can change in the middle of a conversation.
struct TongueSwitch: View {
    @ObservedObject var w: Workspace
    var body: some View {
        HStack(spacing:2) {
            ForEach(Listening.allCases,id:\.self) { tongue in
                let chosen = w.listeningTo == tongue
                Button { w.speak(tongue) } label: {
                    Text(tongue.rawValue).font(.system(size:13,weight:chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? Color.accent : Color.sub)
                        .padding(.horizontal,10).frame(height:26)
                        .background { if chosen { Capsule().fill(Color.accentWash) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).help(tongue.help)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}
