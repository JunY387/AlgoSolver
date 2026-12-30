import SwiftUI

struct Preparation {
    static let profile = [
        "Tell me about yourself.",
        "Walk me through your resume.",
        "What are you looking for in your next role?",
        "Why are you interested in software engineering and applied AI?",
        "Which project are you most proud of and why?",
        "What is your biggest technical strength?",
        "What is an area you are actively working to improve?",
        "Tell me about a time you disagreed with a teammate.",
        "Describe a mistake you made and how you fixed it.",
        "Tell me about a time you had to deliver under a tight deadline.",
        "How did you prioritize conflicting requests?",
        "Tell me about a time you had to influence someone without authority.",
        "What was the hardest feedback you received, and what changed?",
        "Describe a project where the requirements were unclear.",
        "What did you have to learn quickly, and how did you do it?",
        "What would you like to ask our team?"
    ]
    static let project = [
        "Walk me through @.",
        "What did you personally own on @, and what did your teammates own?",
        "Who needed @, and what evidence did you have that this was a real problem?",
        "Trace one request or example through @ from input to output.",
        "What was the hardest technical decision on @?",
        "Why did you choose that technology for @ over a simpler alternative?",
        "What did working with that technology on @ teach you?",
        "How did you measure the improvement on @, and what was the baseline?",
        "What else might explain the result you reported for @?",
        "How did you validate @ on cases you had not seen during development?",
        "Where did @ fail, and how did you isolate the root cause?",
        "How would you detect a regression in @ after deployment?",
        "If traffic grew tenfold, what would break first on @?",
        "What trade-off did you make between speed, cost and quality on @?",
        "Describe a disagreement about the design of @ and how you resolved it.",
        "With hindsight, what would you do differently on @?"
    ]
    static let company = [
        "What interests you about @?",
        "Which experience best prepares you for @?",
        "What would you want to understand about the users of @?",
        "How would you approach the first month in the role at @?",
        "Which requirement at @ would stretch you the most?",
        "What technical questions do you have for the team at @?"
    ]
    static func questions(_ source:Record?) -> [String] {
        guard let source else { return profile }
        let base = source.type == .target ? company : source.type == .story ? project : profile
        return base.map { $0.replacingOccurrences(of:"@",with:source.title.trimmed.clipped(90)) }
    }
    static func evidence(_ item:Record,for question:String) -> Hit {
        let words = Engine.words(question)
        let excerpt = Engine.chunks(item.body).max { a,b in
            words.intersection(Engine.words(a)).count < words.intersection(Engine.words(b)).count
        } ?? item.body
        return Hit(record:item,excerpt:excerpt.clipped(1000),score:1)
    }
    /// Whole cards, closest first, so a restriction is never cut off.
    static func evidence(_ cards:[Record],for question:String,limit:Int) -> [Hit] {
        let words = Engine.words(question)
        func score(_ card:Record) -> Int { words.intersection(Engine.words(card.title + " " + card.tags + " " + card.body)).count }
        return cards.map { Hit(record:$0,excerpt:$0.body,score:score($0)) }.sorted { ($0.score,$1.record.title) > ($1.score,$0.record.title) }.prefix(limit).map { $0 }
    }
    /// A technical answer may use general numbers, such as a status code. One about my own work needs a source, so it is marked
    /// and cannot be used before I remove the mark.
    static func flagged(_ answer:String,where unsupported:(String) -> Bool) -> String {
        var text = answer
        for sentence in answer.sentences.reversed() where unsupported(sentence) && (" " + sentence.normalized + " ").contains(#/ (i|we|my|our) /#) {
            if let spot = text.range(of:sentence,options:.backwards) { text.insert(contentsOf:" [check this number]",at:spot.upperBound) }
        }
        return text
    }
    static func draft(_ question:String,source:Record,cards:[Record] = [],background:Record?,kind:Kind = .behavioral,
                      related:[Record] = [],shared:(text:String,numbers:Set<String>)? = nil,cloud:CloudClient?,onWait:(Int) async -> Void = { _ in }) async throws -> Record {
        let whole = cloud?.provider == .claude && cloud?.useLibrary == true
        var notes = cards.isEmpty ? [evidence(source,for:question)] : evidence(cards,for:question,limit:whole ? 30 : 3)
        if let background, background.id != source.id { notes.append(evidence(background,for:question)) }
        // Without the full library the model sees only what is picked here, so the closest projects come along.
        let words = Engine.words(question + " " + source.title)
        func closeness(_ row:Record) -> Int { 3 * words.intersection(Engine.words(row.title + " " + row.tags)).count + words.intersection(Engine.words(row.body)).count }
        notes += related.map { ($0,closeness($0)) }.filter { $0.1 > 0 }.sorted { ($0.1,$1.0.title) > ($1.1,$0.0.title) }.prefix(3)
            .map { $0.0.card == nil ? evidence($0.0,for:question) : Hit(record:$0.0,excerpt:$0.0.body,score:1) }
        let suggestion = Suggestion(kind:kind,text:"",label:"",hits:notes)
        let isClaude = cloud?.provider == .claude
        let prompt = LocalModel.prompt(question:question,suggestion:suggestion,context:"",includeNotes:!isClaude) + """
        
        Prepare a 40–90 word answer for practice. I check this one before I use it, so here a blank is right:
        use literal [missing detail] for any fact the notes do not establish. Do not attribute company requirements to me. Never invent a personal anecdote.
        Address the specific follow-up in the first sentence. Include the exact technology if the notes name it.
        """
        var answer = ""
        if let cloud {
            // The shared copy is the one live answers use, so it is cached and holds everything I have enabled.
            let library = isClaude ? (cloud.useLibrary ? shared?.text ?? ClaudeMessages.library(notes.map(\.record)) : LocalModel.notes(suggestion)) : ""
            try await cloud.stream(prompt,kind:kind,preparing:true,library:library,onWait:onWait) { answer = $0 }
        } else {
            guard LocalModel.available else { throw AudioProblem("请先启用本机模型或连接 API。") }
            try await LocalModel.stream(prompt,kind:kind,using:LocalModel.session()) { answer = $0 }
        }
        try Task.checkCancellation()
        // Check numbers against everything the model was given, not only the closest excerpt.
        let sent = isClaude && cloud?.useLibrary == true ? notes.filter { $0.record.type != .target }.map { Fact.claims($0.record.body) }.joined(separator:" ") : ""
        let allowed = isClaude && cloud?.useLibrary == true ? shared?.numbers ?? [] : []
        let unsupported: (String) -> Bool = { LocalModel.hasUnsupportedNumber($0,hits:notes,known:sent,allowed:allowed) }
        if answer.trimmed.isEmpty || (kind == .behavioral && unsupported(answer)) {
            answer = "Please check the source for this answer. [verified example and outcome]"
        } else if unsupported(answer) { answer = flagged(answer,where:unsupported) }
        return Record(type:.pair,title:question,body:answer,kind:kind,active:false,draftSource:source.id,needsReview:true)
    }
}

struct PreparationSheet: View {
    @ObservedObject var w: Workspace
    @Environment(\.dismiss) private var dismiss
    @State var sourceID: UUID?
    @State private var skipped = Set<String>()
    @State private var job: Task<Void,Never>?
    @State private var progress = ""
    var sources:[Record] { w.recordsInPlay.filter { $0.active && $0.type != .pair } + w.knowledgeTopics }
    var source:Record? { sources.first(where: { $0.id == sourceID }) ?? sources.first }
    var questions:[String] { Preparation.questions(source) }
    var saved:Set<String> { Set((w.recordsInPlay.filter { $0.type == .pair } + w.noteAnswers).flatMap { LibraryMerge.topics($0) }) }
    func exists(_ q:String) -> Bool { saved.contains(RecordType.pair.rawValue+"|"+Engine.canonical(q)) }
    var pending:[String] { questions.filter { !exists($0) && !skipped.contains($0) } }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("提前备稿").font(.title2.weight(.semibold))
            if let source {
                Picker("依据",selection:Binding(get:{source.id},set:{sourceID = $0; skipped = []; progress = ""})) {
                    ForEach(sources) { row in Text(row.type.rawValue+" · "+row.title).tag(row.id) }
                }.disabled(job != nil)
                Text("简历用于常见问答，项目用于技术追问，岗位用于公司准备。已有问答自动跳过。")
                    .font(.system(size:13)).foregroundStyle(Color.sub)
            } else {
                Text("先在「个人资料」添加简历、项目或岗位说明。这里可以先看常见题。").foregroundStyle(Color.sub)
            }
            HStack {
                Text("已选 \(pending.count) / \(questions.count)").font(.headline)
                Spacer()
                Button("全选") { skipped = [] }
                Button("取消全选") { skipped = Set(questions) }
            }.disabled(job != nil)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    ForEach(questions,id:\.self) { q in
                        HStack {
                            if exists(q) { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.mintDark); Text(q).foregroundStyle(Color.sub) }
                            else {
                                Toggle(q,isOn:Binding(get:{!skipped.contains(q)},set:{ if $0 { skipped.remove(q) } else { skipped.insert(q) } }))
                                    .disabled(job != nil)
                            }
                            Spacer()
                        }.padding(.vertical,4)
                    }
                }.padding(13)
            }.card()
            Text(w.cloud == nil ? "逐题在本机生成，存为待核实稿。核实并启用后才会参与实时检索。" :
                "每题使用 \(w.cloud?.provider.rawValue ?? "") API 计费。发送所选资料\(w.cloud?.useLibrary == true ? "全文" : "的相关片段")，岗位题另附简历资料。草稿核实后才参与检索。")
                .font(.caption).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
            if !progress.isEmpty { Text(progress).font(.system(size:13)).foregroundStyle(Color.accent).lineLimit(2) }
            HStack {
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("停止") { job?.cancel() }.buttonStyle(Action(kind:.danger))
                }
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(Action()).disabled(job != nil)
                Button("生成 \(pending.count) 份草稿") { prepare() }.buttonStyle(Action(kind:.primary))
                    .disabled(job != nil || source == nil || pending.isEmpty)
            }
        }.padding(23).frame(width:705,height:595).background(Color.paper).foregroundStyle(Color.ink)
            .environment(\.colorScheme,.light).interactiveDismissDisabled(job != nil)
            .onDisappear { job?.cancel() }
    }
    private func prepare() {
        guard let source else { return }
        let selected = pending
        let background = source.type == .target ? sources.first(where:{ $0.type == .profile }) : nil
        let cloud = w.cloud
        job = Task { @MainActor in
            defer { job = nil }
            var count = 0
            do {
                for q in selected {
                    try Task.checkCancellation()
                    progress = "正在准备 \(count+1) / \(selected.count)  ·  " + q
                    let draft = try await Preparation.draft(q,source:source,cards:w.cards(ofTopic:source.id),background:background,cloud:cloud) { seconds in
                        progress = "请求受限，\(seconds) 秒后重试"
                    }
                    try Task.checkCancellation()
                    if exists(q) { continue }
                    guard w.save(draft) else { throw AudioProblem("保存失败") }
                    count += 1
                }
                progress = "已保存 \(count) 份。到「个人问答」点「核实」即可编辑和启用。"
            } catch {
                let reason = Task.isCancelled ? "已停止" : error.localizedDescription
                progress = "已保留 \(count) 份草稿。"+reason
            }
        }
    }
}
