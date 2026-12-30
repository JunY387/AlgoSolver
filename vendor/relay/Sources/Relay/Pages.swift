import SwiftUI

struct Knowledge: View {
    @ObservedObject var w: Workspace
    @State private var search = ""
    @AppStorage("showKnowledgeCards") private var showCards = false
    var items: [Record] {
        w.records.filter { $0.type != .pair && (search.isEmpty || ($0.title+" "+$0.tags+" "+$0.body).localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Picker("内容",selection:$showCards) {
                Text("手动添加的资料").tag(false)
                Text("知识卡").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            if showCards { KnowledgeCards(w:w) } else { entries }
        }
    }
    @ViewBuilder private var entries: some View {
            HStack {
                TextField("搜索经历、简历与岗位",text:$search).field()
                Button { w.importRecord() } label: { Label("批量导入",systemImage:"square.and.arrow.down") }.buttonStyle(Action())
                Button("导出资料包") {
                    do { try Library.export(w.records,plans:w.plans) } catch { w.error = error.localizedDescription }
                }.buttonStyle(Action()).disabled(w.records.isEmpty)
                Button { w.editor = Record() } label: { Label("添加资料",systemImage:"plus") }.buttonStyle(Action(kind:.primary))
            }
            if items.isEmpty {
                VStack(alignment:.leading,spacing:22) {
                    Text(search.isEmpty ? "用你的真实经历准备回答" : "没有找到匹配资料").font(.system(size:20,weight:.semibold))
                    if search.isEmpty {
                        ForEach([RecordType.story,.profile,.target],id:\.self) { type in
                            Button { w.editor = Record(type:type) } label: {
                                HStack(spacing:15) {
                                    Image(systemName:type.icon).font(.system(size:20)).foregroundStyle(Color.accent)
                                        .frame(width:44,height:44).background(Color.accentWash,in:RoundedRectangle(cornerRadius:12))
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(type.rawValue).font(.system(size:15,weight:.medium))
                                        Text(hint(type)).font(.system(size:13)).foregroundStyle(Color.sub)
                                    }
                                    Spacer()
                                    Image(systemName:"plus").foregroundStyle(Color.accent)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        Divider()
                        Text("可多选 PDF、DOCX、Markdown、TXT 或 Relay 资料包。合并前可预览并检查冲突。")
                            .font(.system(size:12)).foregroundStyle(Color.sub)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(26).card()
            } else {
                ScrollView {
                    LazyVStack(spacing:10) {
                        ForEach(items) { item in RecordRow(w:w,record:item) }
                    }.padding(1)
                }
            }
    }
    func hint(_ t: RecordType) -> String {
        switch t {
        case .story: "每个项目单独一条，写清背景、个人贡献、取舍和可核实的结果。"
        case .profile: "用于自我介绍和背景题。建议使用英文原文，便于与提问匹配。"
        default: "补充目标职位和团队需求。岗位要求不会作为个人经历使用。"
        }
    }
}

struct RecordRow: View {
    @ObservedObject var w: Workspace
    let record: Record
    var body: some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Tag(text:record.type == .pair ? record.kind.rawValue : record.type.rawValue,icon:record.type.icon)
                    if record.needsReview == true { Tag(text:"待核实",color:Color.orange) }
                    else if !record.active { Tag(text:"已停用",color:.sub) }
                    Text(record.tags).lineLimit(1).foregroundStyle(Color.sub).font(.caption)
                }
                Text(record.title).font(.system(size:15,weight:.semibold)).lineLimit(2)
                Text(record.body).font(.system(size:13)).foregroundStyle(Color.sub).lineLimit(2)
            }
            Spacer()
            if record.type == .pair && record.active {
                Button("练习") { w.ask(record.title,independent:true) }.buttonStyle(Action(kind:.soft,compact:true))
            }
            Button(record.needsReview == true ? "核实" : "编辑") { w.editor = record }.buttonStyle(Action(compact:true))
        }.padding(17).card(13)
    }
}
struct EditRecord: View {
    @ObservedObject var w: Workspace
    @State var record: Record
    @State private var deleting = false
    @State private var problem = ""
    var isPair: Bool { record.type == .pair }
    var existing: Bool { w.records.contains { $0.id == record.id } }
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text((existing ? "编辑" : "添加") + (isPair ? "预备问答" : "个人资料")).font(.title2.weight(.semibold))
                Spacer()
                Toggle(record.needsReview == true ? "已核实并启用" : "参与检索",isOn:$record.active).toggleStyle(.switch).controlSize(.small)
            }
            if isPair {
                Picker("题型",selection:$record.kind) { ForEach(Kind.allCases,id:\.self) { k in Text(k.rawValue).tag(k) } }
            } else {
                Picker("资料类型",selection:$record.type) {
                    ForEach([RecordType.story,.profile,.target],id:\.self) { t in Text(t.rawValue).tag(t) }
                }.pickerStyle(.segmented)
            }
            TextField(isPair ? "完整英文问题" : "标题，例如 Search relevance migration",text:$record.title,axis:.vertical)
                .lineLimit(1...3).field()
            TextField(isPair ? "其他等价问法，使用 | 分隔" : "英文检索词，例如 conflict, latency, ownership",text:$record.tags)
                .field()
            if isPair && !w.interviews.isEmpty {
                Picker("用于",selection:Binding(get:{ w.scope(record) },set:{ record.draftSource = $0 })) {
                    Text("所有面试").tag(nil as UUID?)
                    ForEach(w.interviews) { Text("只用于 " + $0.title.clipped(40)).tag($0.id as UUID?) }
                }.fixedSize()
            }
            if !w.editorWarning.isEmpty && !existing {
                Label(w.editorWarning,systemImage:"lock").font(.system(size:12)).foregroundStyle(Color.signalInk).fixedSize(horizontal:false,vertical:true)
            }
            Text(detail).font(.system(size:12)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
            TextEditor(text:$record.body).scrollContentBackground(.hidden)
                .font(.system(size:15)).lineSpacing(4).padding(10).card(10)
            if record.type == .story || record.type == .profile {
                TextField("可选 · 写一版核实过的英文口述稿，匹配这段经历时优先显示",text:Binding(
                    get: { record.approved ?? "" },set:{ record.approved = $0 }),axis:.vertical)
                    .lineLimit(2...5).field()
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red).font(.caption) }
            HStack {
                if existing {
                    Button("删除") { deleting = true }.buttonStyle(Action(kind:.danger))
                }
                Spacer()
                Button("取消") { w.editor = nil }.keyboardShortcut(.cancelAction).buttonStyle(Action())
                Button("保存") {
                    record.title = record.title.trimmed
                    record.body = record.body.trimmed
                    if isPair && w.rivals(of:record).contains(where:{ $0.title.normalized == record.title.normalized }) {
                        problem = "这道题已有预备回答，请到预备题库编辑原有条目。"; return
                    }
                    if record.active && isPair {
                        if let reason = w.approvalProblem(record) { problem = reason; return }
                        record.needsReview = nil
                    }
                    if w.save(record) { w.editor = nil } else { problem = w.error ?? "保存失败" }
                }.keyboardShortcut("s").buttonStyle(Action(kind:.primary))
                    .disabled(record.title.trimmed.isEmpty || record.body.trimmed.isEmpty)
            }
        }.padding(24).frame(width:605,height:570).background(Color.paper).foregroundStyle(Color.ink)
            .alert("删除这条资料？",isPresented:$deleting) {
                Button("取消",role:.cancel) {}
                Button("删除",role:.destructive) {
                    if w.persist(w.records.filter { $0.id != record.id }) { w.editor = nil }
                }
            } message: { Text(removal) }
            .modifier(EmptyWhileAway(w:w))
    }
    private var removal: String {
        let written = record.type == .target ? w.records.filter { $0.draftSource == record.id }.count : 0
        return "本机知识库将移除这条记录。" + (written > 0 ? "为这场准备的 \(written) 份回答会停用，留在「个人问答」里。" : "当前对话和存档里的旧回答不会一起删除。")
    }
    var detail: String {
        switch record.type {
        case .pair: record.needsReview == true ? "草稿暂不参与回答。请对照原始资料核实经历、数字和表述，再勾选右上角并保存。" : "填写核对过的英文回答。命中题目或等价问法后会直接显示原文。"
        case .story: "下方填写项目原始事实，建议写清背景、职责、行动和结果。末栏可单独保存核实过的英文口述稿。"
        case .target: "粘贴公司、团队和岗位要求。多份岗位资料只启用当前目标即可。"
        case .profile: "可写中英文。请用英文标题和检索词，检查导入后的文字是否完整，移除无关的联系方式。"
        }
    }
}
struct Deck: View {
    @ObservedObject var w: Workspace
    @State private var search = ""
    @State private var filter: Kind?
    @State private var personal = false
    @State private var preparing = false
    @State private var interviewing = false
    var matches: [Card] {
        w.cards.filter { (filter == nil || filter == $0.kind) &&
            (search.isEmpty || ($0.question + " " + $0.aliases.joined(separator:" ")).localizedCaseInsensitiveContains(search)) }
    }
    var mine: [Record] {
        w.records.filter { $0.type == .pair && (filter == nil || $0.kind == filter) &&
            (search.isEmpty || ($0.title + $0.body + $0.tags).localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(spacing:15) {
            HStack(spacing:10) {
                Picker("",selection:$personal) {
                    Text("内置题目").tag(false)
                    Text("个人问答").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:185)
                TextField("搜索问题",text:$search).field()
                Picker("题型",selection:$filter) {
                    Text("全部题型").tag(nil as Kind?)
                    ForEach(Kind.allCases,id:\.self) { kind in Text(kind.rawValue).tag(kind as Kind?) }
                }.labelsHidden().frame(width:130)
                Button("准备一场面试") { personal = true; interviewing = true }.buttonStyle(Action())
                Button("提前备稿") { personal = true; preparing = true }.buttonStyle(Action())
                Button { personal = true; w.editor = Record(type:.pair,draftSource:w.currentJob?.id) } label: {
                    Label("添加问答",systemImage:"plus")
                }.buttonStyle(Action(kind:.primary))
            }
            .sheet(isPresented:$preparing) { PreparationSheet(w:w) }
            .sheet(isPresented:$interviewing) { InterviewSheet(w:w) }
            if personal && mine.isEmpty {
                Text("还没有匹配的个人问答。添加英文问题、等价问法和已核实的回答，就能直接命中。").foregroundStyle(Color.sub).padding(22).frame(maxWidth:.infinity,alignment:.leading).card()
            } else if !personal && matches.isEmpty {
                Text("没有匹配的内置题，试试其他关键词或清除筛选。").foregroundStyle(Color.sub).padding(22).frame(maxWidth:.infinity,alignment:.leading).card()
            }
            ScrollView {
                LazyVStack(spacing:10) {
                    if personal {
                        ForEach(mine) { item in RecordRow(w:w,record:item) }
                    } else {
                        ForEach(matches) { card in
                            HStack(spacing:15) {
                                VStack(alignment:.leading,spacing:8) {
                                    Tag(text:card.kind.rawValue,icon:card.kind.icon)
                                    Text(card.question).font(.system(size:16,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                                    Text("追问   " + card.follow).font(.system(size:13)).foregroundStyle(Color.sub).lineLimit(2)
                                }
                                Spacer()
                                Button("练习  →") { w.practice(card) }.buttonStyle(Action(kind:.soft,compact:true))
                            }.padding(17).card(13)
                        }
                    }
                }.padding(1)
            }
        }
    }
}
struct Recent: View {
    enum Tab { case archive, turns, lines }
    @ObservedObject var w: Workspace
    @State private var clearing = false
    @State private var tab = Tab.archive
    private var captions: Bool { tab == .lines }
    var body: some View {
        VStack(spacing:15) {
            HStack {
                Picker("",selection:$tab) {
                    Text("存档  \(w.meetings.count)").tag(Tab.archive)
                    Text("这场的问题  \(w.history.count)").tag(Tab.turns)
                    Text("这场的对话  \(w.dialogue.count)").tag(Tab.lines)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if tab != .archive { Button("新一场") { clearing = true }.buttonStyle(Action(compact:true)).disabled(w.busy || w.restarting || (w.history.isEmpty && w.dialogue.count == 0)) }
            }
            ForEach([w.archiveIssue,w.shelfIssue].filter { !$0.isEmpty },id:\.self) { issue in
                Text(issue).font(.system(size:13)).foregroundStyle(Color.signalInk).frame(maxWidth:.infinity,alignment:.leading)
            }
            if tab == .archive { ArchiveView(w:w) } else { current }
        }.alert("开始新的一场？",isPresented:$clearing) {
            Button("取消",role:.cancel) {}
            Button("新一场") { if w.archived { w.nextMeeting() } else { w.clearSession() } }
        } message: { Text(w.archived ? "这一场已经存档。" : "这一场没有存档，问答和字幕会清掉。") }
    }
    @ViewBuilder private var current: some View {
        if captions ? w.dialogue.count == 0 : w.history.isEmpty {
            Text("还没有内容").foregroundStyle(Color.sub).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        ScrollView {
            LazyVStack(spacing:10) {
                if captions {
                    ForEach(w.dialogue.lines.reversed()) { line in
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Tag(text:line.voice.rawValue,color:line.voice == .mine ? .mintDark : .accent)
                                Text(line.time,style:.time).font(.caption).foregroundStyle(Color.sub)
                            }
                            Text(line.text).font(.system(size:15)).textSelection(.enabled)
                            Spacer()
                            Button("答题") { if line.incoming { w.answerLine(line) } else { w.ask(line.text) } }.buttonStyle(Action(kind:.soft,compact:true))
                        }.padding(15).card()
                    }
                } else {
                    ForEach(w.history) { turn in
                        HStack(spacing:12) {
                            VStack(alignment:.leading,spacing:7) {
                                HStack {
                                    Tag(text:turn.suggestion.kind.rawValue)
                                    if turn.fromScreen { Tag(text:"读屏",icon:"text.viewfinder") }
                                    Text(turn.time,style:.time)
                                    if let issue = turn.notice ?? turn.warning ?? (turn.suggestion.guess ? onlyClose : nil) { Text(issue).lineLimit(1) }
                                    if let latency = turn.latency, turn.suggestion.generate || turn.contribution != nil {
                                        Text("首段 \(latency) ms").monospacedDigit().fixedSize()
                                        if let total = turn.completedMS {
                                            Text("完成 \(total) ms").monospacedDigit().fixedSize()
                                                .help("从提交到首版回答完成，未计入收音和转写")
                                        }
                                    }
                                }.foregroundStyle(Color.sub).font(.caption)
                                Text(turn.question).font(.system(size:16,weight:.medium)).lineLimit(3)
                                Text(SpokenPassage.plain(turn.full)).foregroundStyle(Color.sub).lineLimit(2)
                            }
                            Spacer()
                            Button("回看") { w.replay(turn) }.buttonStyle(Action(compact:true))
                                .help("回看这条回答，提词窗会保留前后问答")
                        }.padding(16).card()
                    }
                }
            }.padding(1)
        }
    }
}
struct Preferences: View {
    @ObservedObject var w: Workspace
    @AppStorage("scriptFont") private var scriptFont: ScriptFont = .system
    private var earlyNote: String {
        let count = w.earlyAnswers.started == 0 ? "" : " 这次打开后准备了 \(w.earlyAnswers.started) 次，用上 \(w.earlyAnswers.used) 次。"
        return "问题说完时答案已经在写了。后半句改变了意思就作废重答，所以 API 花费会多一些。只在连接 API 时有效。" + count
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:19) {
                CloudSettings(w:w)
                Divider()
                Text("收音与提词").font(.headline)
                HStack {
                    Text("场景").frame(width:110,alignment:.leading)
                    Picker("场景",selection:$w.setting) { ForEach(Setting.allCases,id:\.self) { Text($0.rawValue) } }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    Spacer()
                }
                HStack {
                    Text("我的英文称呼").frame(width:110,alignment:.leading)
                    TextField("选填，多个名字用逗号分开",text:$w.names).field()
                }
                Text("填写后会尝试跳过明确点名其他人的问题。连接会议声音时可同时转写自己的麦克风，自己的话只进入上下文。").font(.caption).foregroundStyle(Color.sub)
                Toggle("识别到问题后自动回答",isOn:$w.autoAnswer).toggleStyle(.switch)
                Toggle("每场对话存档，方便复盘",isOn:$w.keepMeetings).toggleStyle(.switch)
                VStack(alignment:.leading,spacing:5) {
                    Toggle("对方还没说完就开始准备回答",isOn:$w.prepareEarly).toggleStyle(.switch)
                    Text(earlyNote).font(.system(size:13)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
                }
                HStack {
                    Text("等待停顿").frame(width:110,alignment:.leading)
                    Slider(value:$w.delay,in:0.45...1.65,step:0.1)
                    Text(String(format:"%.2f s",w.delay)).monospacedDigit().frame(width:65)
                }
                HStack {
                    Text("提词窗字号").frame(width:110,alignment:.leading)
                    Slider(value:$w.size,in:13...32,step:1)
                    Text("\(Int(w.size)) pt").monospacedDigit().frame(width:65)
                }
                HStack {
                    Text("全局快捷键").frame(width:110,alignment:.leading)
                    Picker("开关提词窗",selection:$w.shortcut) {
                        ForEach(PromptShortcut.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width:270)
                }
                if w.shortcut != .off {
                    Text(w.hotKeyReady ? "按快捷键可在其他应用中开关提词窗。如果同时打开了启动器，请换一个组合。" :
                         "快捷键注册失败，请换一个组合。主窗口内可用 ⌘ ⇧ P。")
                        .font(.system(size:13)).foregroundStyle(w.hotKeyReady ? Color.sub : Color.signalInk)
                }
                VStack(alignment:.leading,spacing:5) {
                    Toggle("面试中用快捷键控制回答",isOn:$w.answerKeysOn).toggleStyle(.switch)
                    Text(AnswerKey.guide + "只在收音或提词窗打开时生效，不用切换窗口。")
                        .font(.system(size:13)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
                    if w.answerKeysOn && !w.takenKeys.isEmpty {
                        Text(w.takenKeys.map(\.label).joined(separator:"、") + " 被其他应用占用，请改用提词窗里的按钮。")
                            .font(.system(size:13)).foregroundStyle(Color.signalInk)
                    }
                }
                HStack {
                    Text("提词窗字体").frame(width:110,alignment:.leading)
                    Picker("",selection:$scriptFont) {
                        ForEach(ScriptFont.allCases) { value in Text(value.title).tag(value) }
                    }.labelsHidden().frame(width:200)
                }
                HStack {
                    Text("背景不透明度").frame(width:110,alignment:.leading)
                    Slider(value:$w.shade,in:0.25...0.95,step:0.05)
                    Text("\(Int((w.shade*100).rounded()))%").monospacedDigit().frame(width:65)
                }
                HStack {
                    Text("提词位置").frame(width:110,alignment:.leading)
                    Picker("",selection:$w.position) {
                        ForEach(PromptPosition.allCases,id:\.self) { value in Text(value.rawValue).tag(value) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:208)
                    Spacer()
                    Button(w.floating ? "收起提词窗" : "预览提词窗") { w.togglePanel() }.buttonStyle(Action(compact:true))
                }
                Text("拖动提词窗上方或下方的空白处移动，双击左上角回到正中。拖动上、下边缘中间的横条调节高度。上滑回看时暂停跟随，滑到底部或点「回到最新」恢复。")
                    .font(.system(size:13)).foregroundStyle(Color.sub)
                Text("I’d start with a simple baseline.").font(scriptFont.font(w.size)).foregroundStyle(.white).padding(17)
                    .frame(maxWidth:.infinity,alignment:.leading).background(Color.glass.opacity(w.shade),in:RoundedRectangle(cornerRadius:13))
                Divider()
                HStack {
                    Text("系统语言模型").font(.headline)
                    Spacer()
                    Tag(text:w.hasModel ? "可用" : "不可用",color:w.hasModel ? .mintDark : .sub)
                }
                Toggle("只自动显示预备资料和答题框架，其他题目手动生成",isOn:$w.preparedOnly).toggleStyle(.switch)
                Text(w.hasModel ? "本机模式使用 Apple 智能。新生成的代码未执行，请核对逻辑、边界和复杂度。" : "本机模型不可用。你仍可使用已准备的问答、内置题库和资料检索。")
                Text("在「权限与测试」中分别设置录屏与系统录音、麦克风。读屏只在你选择窗口并点击读取时进行。手动输入无需授权。")
                Text("语音只用于本机英文识别，不保存音频。对话存档、资料和已保存的问答以本机 JSON 文件存储，未加密。")
                Text("⌘ ⇧ P  开关提词窗      ⌘ J  接一句      ⌘ ⇧ R  读屏答题      ⌘ ↩  提交问题").foregroundStyle(Color.sub)
            }.font(.system(size:14)).lineSpacing(4).padding(23).card().padding(1)
        }.onAppear { w.hasModel = LocalModel.available }
    }
}
