import AppKit
import SwiftUI

/// Reads the card folder, previews changes and shows what the cards still cannot answer.
struct KnowledgeCards: View {
    @ObservedObject var w: Workspace
    @State private var search = ""
    private var base: KnowledgeBase { w.knowledge }
    private var matches: [Fact] {
        base.facts.filter { search.isEmpty || [$0.title,$0.topic,$0.group,$0.body,$0.keywords.joined(separator:" "),($0.asks ?? []).joined(separator:" ")].contains { $0.localizedCaseInsensitiveContains(search) } }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                TextField("搜索知识卡",text:$search).field().disabled(base.facts.isEmpty)
                Button(base.folder.isEmpty ? "选择文件夹" : "换文件夹") { choose() }.buttonStyle(Action())
                Button { w.readKnowledge(from:URL(fileURLWithPath:base.folder)) } label: { Label("更新知识卡",systemImage:"arrow.clockwise") }
                    .buttonStyle(Action(kind:.primary)).disabled(base.folder.isEmpty)
            }.disabled(w.readingKnowledge)
            if w.readingKnowledge { HStack { ProgressView().controlSize(.small); Text("正在读取知识卡和来源笔记…") }.font(.system(size:13)).foregroundStyle(Color.sub) }
            if !w.knowledgeIssue.isEmpty { Text(w.knowledgeIssue).font(.system(size:13)).foregroundStyle(Color.signalInk).textSelection(.enabled) }
            if base.facts.isEmpty { empty } else {
                Text(summary).font(.system(size:13)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        if search.isEmpty {
                            groups
                            if !base.gaps.isEmpty { gaps }
                            if !base.coverage.isEmpty { coverage }
                        }
                        ForEach(matches) { fact in FactRow(w:w,fact:fact) }
                    }.padding(1)
                }
            }
        }
        .sheet(item:$w.knowledgeUpdate) { update in UpdateSheet(w:w,update:update) }
    }
    private var summary: String {
        let used = base.cards.count, answers = w.noteAnswers.count
        let date = base.updated.map { "上次更新 " + $0.formatted(date:.numeric,time:.shortened) + "。" } ?? ""
        let reach = w.cloud?.useLibrary == true ? "每次回答都会把它们发给 Claude，标为私人的只在问题直接问到时才发。" : "当前每次回答只用最相关的几张。连接 Claude 并打开「发送并缓存全部已启用资料」后才会全部参考。"
        return "启用了 \(used) 张知识卡" + (answers > 0 ? "和 \(answers) 份定稿" : "") + "，文件夹里共 \(base.facts.count) 个。\(date)\(reach)"
            + (answers > 0 ? "问到定稿里的问题时，会直接显示定稿。" : "")
    }
    private var empty: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("让回答用上你的全部经历").font(.system(size:20,weight:.semibold))
            Text("知识卡是笔记文件夹里的 Markdown 文件，每张讲一件核实过的事。常见问题的定稿也可以放在里面，一问到就直接显示。Relay 只读取，不会改动你的笔记。")
                .fixedSize(horizontal:false,vertical:true)
            Text("点「选择文件夹」后会先显示预览，确认后才启用。").foregroundStyle(Color.sub)
        }.font(.system(size:14)).frame(maxWidth:.infinity,alignment:.leading).padding(26).card()
    }
    private var groups: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("分组").font(.system(size:15,weight:.semibold))
            ForEach(base.groups,id:\.self) { name in
                let cards = base.facts.filter { $0.group == name }
                Toggle(isOn:Binding(get:{ !base.hiddenGroups.contains(name) },set:{ w.setGroup(name,on:$0) })) {
                    HStack(spacing:8) {
                        Text(name).font(.system(size:14))
                        Text("可用 \(cards.filter(\.usable).count) / \(cards.count)").foregroundStyle(Color.sub)
                        if cards.contains(where:\.secret) { Tag(text:"含私人内容",icon:"lock",color:.sub) }
                        Spacer(minLength:8)
                    }.font(.system(size:12))
                }.toggleStyle(.switch).controlSize(.small)
            }
            Text("关掉的分组不参与回答，也不会发送。").font(.system(size:12)).foregroundStyle(Color.sub)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).card()
    }
    private var gaps: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("待补 · 资料里没有的问题").font(.system(size:15,weight:.semibold))
            ForEach(base.gaps) { gap in
                HStack(alignment:.firstTextBaseline) {
                    Text(gap.question).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button("移除") { w.closeGap(gap.id) }.buttonStyle(Action(compact:true))
                }.font(.system(size:13))
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).card()
    }
    private var coverage: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("查漏 · 面试官常追问的角度").font(.system(size:15,weight:.semibold))
            ForEach(base.coverage) { item in
                HStack(alignment:.firstTextBaseline,spacing:10) {
                    Text(item.topic).fontWeight(.medium).frame(width:190,alignment:.leading)
                    if item.missing.isEmpty { Text("常见角度都有卡片").foregroundStyle(Color.mintDark) }
                    else { Text("还缺：" + item.missing.map(\.title).joined(separator:"、")).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true) }
                }.font(.system(size:13))
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).card()
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "读取并预览"
        if !base.folder.isEmpty { panel.directoryURL = URL(fileURLWithPath:base.folder) }
        if panel.runModal() == .OK, let folder = panel.url { w.readKnowledge(from:folder) }
    }
}

struct FactRow: View {
    @ObservedObject var w: Workspace
    let fact: Fact
    var body: some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Tag(text:fact.topic.isEmpty ? "未分类" : fact.topic)
                    if fact.isAnswer { Tag(text:"定稿",icon:"text.bubble",color:.accent) }
                    if let role = fact.role { Tag(text:role.title,color:role == .others ? .orange : .mintDark) }
                    if fact.secret { Tag(text:"私人",icon:"lock",color:.sub) }
                    if fact.problem != nil { Tag(text:"有问题，未启用",color:.signalInk) }
                    else { switch fact.status {
                        case .active: EmptyView()
                        case .draft: Tag(text:"待核实",color:.orange)
                        case .conflict: Tag(text:"有冲突",color:.signalInk)
                        case .off: Tag(text:"已停用",color:.sub)
                    } }
                    if w.knowledge.hiddenGroups.contains(fact.group) { Tag(text:"分组已关闭",color:.sub) }
                }
                Text(fact.title.isEmpty ? fact.file : fact.title).font(.system(size:15,weight:.semibold)).lineLimit(2)
                if let problem = fact.problem { Text(problem).font(.system(size:12)).foregroundStyle(Color.signalInk) }
                if let note = fact.note { Text(note).font(.system(size:12)).foregroundStyle(Color.orange) }
                if let note = w.answerNotes[fact.id] { Text(note).font(.system(size:12)).foregroundStyle(Color.orange) }
                if let asks = fact.asks, !asks.isEmpty {
                    Text("也会这样问：" + asks.joined(separator:"  /  ")).font(.system(size:12)).foregroundStyle(Color.sub).lineLimit(3).help(asks.joined(separator:"\n"))
                }
                Text(fact.body).font(.system(size:13)).foregroundStyle(Color.sub).lineLimit(3)
            }
            Spacer()
            Button("打开笔记") { w.openCard(fact.id,file:fact.file) }.buttonStyle(Action(compact:true))
        }.padding(17).card(13)
    }
}

struct UpdateSheet: View {
    @ObservedObject var w: Workspace
    let update: KnowledgeUpdate
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("更新知识卡").font(.title2.weight(.semibold))
            Text("新增 \(update.added.count) 个，修改 \(update.changed.count) 个，停用 \(update.paused.count) 个，移除 \(update.removed.count) 个。更新后可用 \(next.cards.count + next.answers.count) 个，其中定稿 \(next.answers.count) 份。")
            Text("文件夹：" + update.folder).font(.caption).foregroundStyle(Color.sub).lineLimit(2).textSelection(.enabled)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    section("读不了的文件",update.found.unreadable,color:.signalInk)
                    section("有问题，不会启用",update.blocked.map { $0.file + "：" + ($0.problem ?? "") },color:.signalInk)
                    section("不同分组有相同的题目，关掉其中一个分组才会启用",next.clashes.compactMap { id,other in update.found.facts.first { $0.id == id }.map { $0.file + "：和 " + other + " 相同" } }.sorted(),color:.orange)
                    section("新的分组，会直接启用",openGroups)
                    section("停用",update.paused.map(name))
                    section("移除",update.removed.map(name))
                    section("修改",update.changed.map(name))
                    section("新增",update.added.map(name))
                    section("不是知识卡，已跳过",update.found.skipped,color:.sub)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
            }.card(10)
            if !w.knowledgeIssue.isEmpty { Text(w.knowledgeIssue).foregroundStyle(Color.signalInk) }
            HStack {
                Spacer()
                Button("取消") { w.knowledgeUpdate = nil }.buttonStyle(Action()).keyboardShortcut(.cancelAction)
                Button("启用这次更新") { if w.apply(update) { w.knowledgeUpdate = nil } }.buttonStyle(Action(kind:.primary))
            }
        }.padding(22).frame(width:675,height:545).background(Color.paper).foregroundStyle(Color.ink).environment(\.colorScheme,.light)
    }
    /// A renamed group that was switched off stays off, so only the others need a look.
    private var openGroups: [String] {
        guard !w.knowledge.facts.isEmpty else { return [] }
        return update.newGroups.filter { !next.hiddenGroups.contains($0) }
    }
    /// What would be in use after this update.
    private var next: KnowledgeBase { update.applied(to:w.knowledge) }
    private func name(_ fact:Fact) -> String { (fact.isAnswer ? "定稿" : fact.topic) + " · " + fact.title }
    @ViewBuilder private func section(_ title:String,_ rows:[String],color:Color = .ink) -> some View {
        if !rows.isEmpty {
            VStack(alignment:.leading,spacing:5) {
                Text("\(title)（\(rows.count)）").font(.system(size:13,weight:.semibold))
                ForEach(rows.indices,id:\.self) { index in Text(rows[index]).font(.system(size:13)).foregroundStyle(color).textSelection(.enabled) }
            }
        }
    }
}
