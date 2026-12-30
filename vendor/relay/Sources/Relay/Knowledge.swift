import Foundation

/// One checked fact about me, or one answer I prepared, kept as a Markdown file in my notes. Relay reads these files and never edits them.
/// The format is described in docs/knowledge-cards.md.
struct Fact: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case active, draft, conflict, off }
    enum Role: String, Codable {
        case built, contributed, others
        var sentence: String {
            switch self {
            case .built: "My role: I did this myself."
            case .contributed: "My role: shared work. Say \"we\" and name only my part."
            case .others: "My role: none. Other people did this, so never claim it."
            }
        }
        var title: String {
            switch self {
            case .built: "我做的"
            case .contributed: "我参与的"
            case .others: "别人做的"
            }
        }
    }
    var id = ""
    var group = ""
    var topic = ""
    var title = ""
    var body = ""
    var status = Status.draft
    var role: Role?
    var secret = false
    var keywords = [String]()
    var covers = [Aspect]()
    var sources = [String]()
    var checked = ""
    var file = ""
    /// The ways a question may be asked. Set only for a prepared answer, whose body is what I say.
    var asks: [String]?
    var kind: Kind?
    /// Questions that mean this answer only while we are talking about its topic, such as "Is the method yours?".
    var followUps: [String]?
    /// The ids of the answers this one stands in for while its group is on, such as a company's own introduction.
    var replaces: [String]?
    /// Why the card cannot be used, whatever its status says.
    var problem: String?
    /// Worth another look, but still usable.
    var note: String?

    static let limit = 1500, answerLimit = 2400
    var isAnswer: Bool { asks != nil }
    var usable: Bool { status == .active && problem == nil }
    /// One line per statement. Restrictions come first, so shortening the text can never drop them.
    var evidence: String {
        let lines = Self.statements(body)
        let guards = lines.filter(Self.restricts)
        return ([role?.sentence].compactMap { $0 } + guards + lines.filter { !Self.restricts($0) }).joined(separator:"\n")
    }
    var record: Record {
        guard !isAnswer else {
            let follows = (followUps ?? []).map(Engine.key) + covers.map(\.key)
            return Record(id:Self.stableID(id),type:.pair,title:title,tags:(asks ?? []).joined(separator:"\n"),body:body,kind:kind ?? .behavioral,
                          active:usable,card:CardRef(id:id,topic:topic,secret:false,mine:true,subjects:[],follows:follows.isEmpty ? nil : follows))
        }
        return Record(id:Self.stableID(id),type:.story,title:title,tags:([topic] + keywords).joined(separator:", "),body:evidence,
               active:usable,card:CardRef(id:id,topic:topic,secret:secret,mine:role != .others,
                            subjects:secret ? keywords.filter(Engine.pinpoints).map(Engine.phrase) : [],work:role == .built || role == .contributed))
    }
    private static func unmarked(_ line:String) -> String {
        ["- ","* ","+ "].contains(where:line.hasPrefix) ? String(line.dropFirst(2)).trimmed : line
    }
    /// Joins each top-level bullet with its wrapped lines and sub-bullets, so sorting never separates them.
    private static func statements(_ body:String) -> [String] {
        var result = [String](), afterGap = true
        for raw in body.components(separatedBy:"\n") {
            let line = raw.trimmed
            guard !line.isEmpty else { afterGap = true; continue }
            let nested = raw.first?.isWhitespace == true, bullet = unmarked(line) != line
            if let last = result.indices.last, nested || (!bullet && !afterGap) {
                let separator = !(nested && bullet) || ":：;；,".contains(result[last].last ?? " ") ? " " : "; "
                result[last] += separator + unmarked(line)
            } else { result.append("- " + unmarked(line)) }
            afterGap = false
        }
        return result
    }
    private static func label(_ line:String) -> (name:String,rest:String)? {
        let text = unmarked(line).replacingOccurrences(of:"**",with:"").replacingOccurrences(of:"__",with:"")
        guard let colon = text.firstIndex(where:{ $0 == ":" || $0 == "：" }), text.distance(from:text.startIndex,to:colon) <= 24 else { return nil }
        return (String(text[..<colon]).replacingOccurrences(of:"’",with:"'").normalized,String(text[text.index(after:colon)...]).trimmed)
    }
    private static let restrictions = ["do not","don t","never","avoid","not my","not mine","my role"]
    private static func restricts(_ line:String) -> Bool {
        guard let name = label(line)?.name else { return false }
        return restrictions.contains { name == $0 || name.hasPrefix($0 + " ") }
    }
    /// A restriction Relay cannot read must stop the card, or its content could be said aloud.
    private static func unclearRestriction(_ body:String) -> Bool {
        statements(body).contains { line in
            if restricts(line) { return label(line)?.rest.isEmpty != false }
            let text = " " + line.replacingOccurrences(of:"’",with:"'").normalized + " "
            return [" do not "," don t "," not my "].contains(where:text.hasPrefix) ||
                text.range(of:#" (do not|don t|never) (say|claim|mention) | please (do not|don t|never) | not mine |^ never (tell|reveal|share|disclose|discuss|bring|talk) "#,options:.regularExpression) != nil
        }
    }
    /// What the card supports, without the lines that say what must not be claimed. My role is a fact, so its numbers count.
    static func claims(_ evidence:String) -> String {
        evidence.components(separatedBy:"\n").filter { !restricts($0) || label($0)?.name == "my role" }.joined(separator:"\n")
    }
    /// The first facts of a card without labels, to show while an answer is generated.
    static func lead(_ evidence:String) -> String {
        evidence.components(separatedBy:"\n").filter { !restricts($0) }.prefix(2).map { label($0)?.rest ?? unmarked($0) }.joined(separator:" ")
    }
    /// The same card keeps its identity across updates and launches. Swift's own hash changes on each launch.
    static func stableID(_ key:String) -> UUID {
        func hash(_ seed:UInt64) -> UInt64 { key.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100000001b3 } }
        let bytes = [hash(0xcbf29ce484222325),hash(0x84222325cbf29ce4)].flatMap { value in (0..<8).map { UInt8(truncatingIfNeeded:value >> ($0*8)) } }
        return UUID(uuid:(bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                          bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
    static func numbers(_ text:String) -> Set<String> {
        Set(text.split(whereSeparator:{ !$0.isNumber }).map(String.init))
    }
    /// Whole figures, so 1.8 stays 1.8 and 300,000 is one number. Single digits turn up everywhere, so they count only on request.
    static func figures(_ text:String,digits:Bool = false) -> Set<String> {
        var found = Set<String>(), rest = text[...]
        while let range = rest.range(of:#"\d[\d,]*(\.\d+)?"#,options:.regularExpression) {
            let figure = rest[range].replacingOccurrences(of:",",with:"")
            if digits || figure.count > 1 { found.insert(figure) }
            rest = rest[range.upperBound...]
        }
        return found
    }

    /// Returns nil for a note that is not a card, which is any file without an `id` field.
    static func parse(_ text:String,file:String) -> Fact? {
        let lines = text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\u{feff}",with:"").components(separatedBy:"\n")
        // A file that was clearly meant for Relay says what is missing instead of passing for an ordinary note.
        func incomplete(_ reason:String) -> Fact? {
            guard lines.contains(where:{ $0.trimmed == "---" }),
                  lines.prefix(20).contains(where:{ $0.range(of:#"^(id|asks|my_role)\s*[:：]"#,options:.regularExpression) != nil }) else { return nil }
            var fact = Fact(id:"file:" + file,file:file)
            fact.problem = reason
            return fact
        }
        guard lines.first?.trimmed == "---" else { return incomplete("第一行要是 ---，后面写 id 等字段") }
        guard let end = lines.dropFirst().firstIndex(where:{ $0.trimmed == "---" }) else { return incomplete("字段后面缺少结束的 ---") }
        let (fields,stray) = Self.fields(lines[1..<end])
        guard let id = fields["id"]?.first, !id.isEmpty else { return incomplete("缺少 id，或者 id 前面有空格") }
        var fact = Fact(id:id,group:fields["group"]?.first ?? "",topic:fields["topic"]?.first ?? "",file:file)
        var problems = [String]()
        if lines[1..<end].contains(where:{ $0.range(of:#"^\s*[A-Za-z_]+\s*："#,options:.regularExpression) != nil }) { problems.append("字段名后面要用英文冒号") }
        if let stray { problems.append("这一行没有读到，请检查写法：" + stray.clipped(60)) }
        // Obsidian hides comments in reading view, so they are not part of the card.
        let content = ArraySlice(lines[(end+1)...].joined(separator:"\n")
            .replacingOccurrences(of:#"%%[\s\S]*?%%|<!--[\s\S]*?-->"#,with:"",options:.regularExpression).components(separatedBy:"\n"))
        let folded = lines[1..<end].contains { line in
            (line.first?.isWhitespace == true && !line.trimmed.isEmpty && !line.trimmed.hasPrefix("- ")) ||
                line.range(of:#":\s*[>|][+-]?\s*$"#,options:.regularExpression) != nil
        }
        if folded { problems.append("开头的字段有折行，请每项写在一行") }
        let heading = content.firstIndex { $0.hasPrefix("# ") }
        if let heading { fact.title = String(content[heading].dropFirst(2)).trimmed }
        fact.body = content[(heading.map { $0 + 1 } ?? 0)...].joined(separator:"\n").trimmed
        for (name,value) in [("group",fact.group),("topic",fact.topic),("标题",fact.title),("正文",fact.body)] where value.isEmpty {
            problems.append("缺少 " + name)
        }
        if let heading, content[..<heading].contains(where:{ !$0.trimmed.isEmpty }) { problems.append("标题前面还有内容，请移到标题下面") }
        if fact.body.contains("%%") || fact.body.contains("<!--") { problems.append("注释没有写完整") }
        if unclearRestriction(fact.body) { problems.append("「Do not say」或「Not mine」要单独写成一条，后面写明内容") }
        switch fields["status"]?.first ?? "draft" {
        case "active": fact.status = .active
        case "draft": fact.status = .draft
        case "conflict": fact.status = .conflict
        case "off","archived","deprecated": fact.status = .off
        case let other: problems.append("status 不认识：" + other)
        }
        if let value = fields["my_role"]?.first, !value.isEmpty {
            fact.role = Role(rawValue:value)
            if fact.role == nil { problems.append("my_role 不认识：" + value) }
        }
        switch fields["private"]?.first?.lowercased() ?? "false" {
        case "true","yes": fact.secret = true
        case "false","no","": break
        case let other: fact.secret = true; problems.append("private 不认识：" + other)
        }
        fact.keywords = fields["keywords"] ?? []
        for value in fields["covers"] ?? [] {
            if let aspect = Aspect(rawValue:value) { fact.covers.append(aspect) } else { problems.append("covers 不认识：" + value) }
        }
        if fields.keys.contains("asks") {
            fact.asks = (fields["asks"] ?? []).flatMap { $0.components(separatedBy:"|") }.map(\.trimmed).filter { !$0.isEmpty }
            // A list of questions left empty would never be matched, except by the title.
            if fact.asks?.isEmpty == true { problems.append("asks 是空的，请写上问法") }
            for ask in fact.asks ?? [] {
                if ask.hasPrefix("#") || ask.hasPrefix("[") || ask.contains(" #") || ask.contains("\"") || ask.contains("“") {
                    problems.append("这条问法的写法不对，每条单独一行并加英文引号：" + ask.clipped(60))
                } else if ask.range(of:"[A-Za-z]",options:.regularExpression) == nil { problems.append("问法要用英文：" + ask.clipped(60)) }
                // A long question names what its last "it" means.
                else if SpeechRules.leansOnContext(ask), ask.split(separator:" ").count < 12 { problems.append("这条问法离开上文看不出在问什么，请写完整：" + ask.clipped(60)) }
            }
            if fact.body.components(separatedBy:"\n").contains(where:{ $0.hasPrefix("# ") }), !fact.body.contains("```") { problems.append("一个文件只能放一道题，正文里还有一个标题") }
            if !fact.body.contains("```"), fact.body.range(of:#"(?<![\w\]])\[[A-Za-z][^\]\n]*\](?!\()"#,options:.regularExpression) != nil { problems.append("还有没补全的占位文字") }
            if fact.secret { problems.append("定稿会直接显示，不能标为私人") }
            if statements(fact.body).contains(where:restricts) { problems.append("定稿的正文会照着念，「Do not say」请写进知识卡") }
            if let name = fields["kind"]?.first?.lowercased() {
                fact.kind = Self.kinds[name]
                if fact.kind == nil { problems.append("kind 不认识：" + name) }
            }
            fact.followUps = fields["follow_ups"]?.filter { !$0.isEmpty }
            for ask in fact.followUps ?? [] where ask.range(of:"[A-Za-z]",options:.regularExpression) == nil { problems.append("追问要用英文：" + ask.clipped(60)) }
            fact.replaces = fields["replaces"]?.filter { !$0.isEmpty }
            if fact.replaces?.contains(id) == true { problems.append("replaces 不能写自己") }
        }
        else if fields["kind"] != nil || !Set(fields.keys).isDisjoint(with:["ask","question","questions","replaces","follow_ups"]) {
            problems.append("像是定稿，但没有 asks，问到时不会显示")
        }
        fact.sources = fields["sources"] ?? []
        fact.checked = fields["checked"]?.first ?? ""
        if fact.status == .active {
            if day(fact.checked) == nil { problems.append("缺少核实日期 checked，格式 2026-01-31") }
            if fact.sources.isEmpty { problems.append("缺少来源 sources") }
        }
        if fact.secret && fact.keywords.allSatisfy({ !Engine.pinpoints($0) }) {
            problems.append("私人卡片要有一个能说清主题的英文关键词，至少两个词，例如 knee injury。time、team 这类常用词不算")
        }
        let visible = fact.title + "\n" + fact.body
        let most = fact.isAnswer ? answerLimit : limit
        if fact.body.count > most { problems.append("超过 \(most) 字符，" + (fact.isAnswer ? "念起来太长，请精简" : "请拆成两张")) }
        if hasContact(([visible,fact.group,fact.topic] + fact.keywords).joined(separator:"\n")) { problems.append("含电话、邮箱、证件号或密钥，不能进卡片") }
        if ["TODO","待补","[missing"].contains(where:visible.contains) { problems.append("还有没补全的内容") }
        let han = visible.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        if han * 5 > visible.count { problems.append("正文要用英文，否则面试时匹配不到") }
        fact.problem = problems.isEmpty ? nil : problems.joined(separator:"；")
        return fact
    }
    private static let kinds: [String:Kind] = ["conversation":.conversation,"behavioral":.behavioral,"coding":.coding,"design":.design,"ai":.ml,"technical":.technical]
    /// Also returns the first list line that belongs to no field, because dropping it silently would lose what it says.
    private static func fields(_ lines:ArraySlice<String>) -> (values:[String:[String]],stray:String?) {
        var result = [String:[String]]()
        var open: String?, stray: String?
        for line in lines {
            let text = line.trimmed
            if text.hasPrefix("- "), let open { result[open,default:[]].append(unquoted(String(text.dropFirst(2)))); continue }
            if text.hasPrefix("-") { stray = stray ?? text; continue }
            guard !line.hasPrefix(" "), let colon = line.firstIndex(of:":") else { continue }
            let key = String(line[..<colon]).trimmed.lowercased(), value = String(line[line.index(after:colon)...]).trimmed
            open = value.isEmpty ? key : nil
            if value.isEmpty { result[key] = result[key] ?? [] }
            if value.hasPrefix("["), value.hasSuffix("]"), !value.hasPrefix("[[") { result[key] = list(String(value.dropFirst().dropLast())) }
            else if !value.isEmpty { result[key] = [unquoted(value)] }
        }
        return (result,stray)
    }
    private static func list(_ text:String) -> [String] {
        var items = [""], quote: Character?
        for character in text {
            if let current = quote { if character == current { quote = nil } }
            else if character == "\"" || character == "'" && items[items.count-1].trimmed.isEmpty { quote = character }
            if character == ",", quote == nil { items.append("") } else { items[items.count-1].append(character) }
        }
        return items.map(unquoted).filter { !$0.isEmpty }
    }
    private static func unquoted(_ text:String) -> String {
        let value = text.trimmed
        guard value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" else { return value }
        return String(value.dropFirst().dropLast())
    }
    static func hasContact(_ text:String) -> Bool {
        [#"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}"#,#"\(?\b\d{3}\)?[ .-]\d{3}[ .-]\d{4}\b"#,#"\+\d[\d ().-]{8,}\d"#,
         #"(?<!\d)1[3-9]\d[ -]?\d{4}[ -]?\d{4}(?!\d)"#,
         // Ten digits in a row, except the limits of 32-bit integers.
         #"(?<!\d)(?!214748364[78]|429496729[56])[2-9]\d{2}[2-9]\d{6}(?!\d)"#,
         #"(?<!\d)\d{17}[\dXx](?!\d)"#,
         #"\b(sk[-_]|ghp_|gho_|github_pat_|xox[bp]-|AKIA)[-_A-Za-z0-9]{12,}"#]
            .contains { text.range(of:$0,options:.regularExpression) != nil } || hasInsuranceNumber(text)
    }
    /// Three groups of three digits are often sizes, such as 512-256-128. A real social insurance number passes its checksum.
    private static func hasInsuranceNumber(_ text:String) -> Bool {
        var rest = text.startIndex..<text.endIndex
        while let found = text.range(of:#"(?<!\d)\d{3}[ -]\d{3}[ -]\d{3}(?!\d)"#,options:.regularExpression,range:rest) {
            let digits = text[found].compactMap(\.wholeNumberValue)
            let sum = digits.enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : $1.element*2/10 + $1.element*2%10) }
            if sum > 0 && sum % 10 == 0 { return true }
            rest = found.upperBound..<text.endIndex
        }
        return false
    }
    static func day(_ text:String) -> Date? {
        guard text.range(of:#"^\d{4}-\d{2}-\d{2}$"#,options:.regularExpression) != nil else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier:"en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.date(from:text)
    }
}

/// The follow-up angles an interviewer is likely to take on any piece of work.
enum Aspect: String, Codable, CaseIterable {
    case why, role, how, decision, hardest, failure, metric, team, redo, status, doubt
    case stack, storage, data, model, ai, time, users, speed, cost, demo, learned, scale, code, result, limits, next
    /// The ones every project needs a card for. The others are quick facts.
    static let core: [Aspect] = [.why,.role,.how,.decision,.hardest,.failure,.metric,.team,.redo,.status,.doubt]
    /// Stands for every short way to ask about this angle. No real question looks like it.
    var key: String { "#" + rawValue }
    var title: String {
        switch self {
        case .why: "为什么做"
        case .role: "我具体做了什么"
        case .how: "怎么实现的"
        case .decision: "为什么选这个方案"
        case .hardest: "最难的地方"
        case .failure: "出过什么错"
        case .metric: "数字怎么来的"
        case .team: "和谁合作"
        case .redo: "重做会怎么改"
        case .status: "现在什么状态"
        case .doubt: "数字被质疑时怎么说"
        case .stack: "用了什么技术"
        case .storage: "用什么数据库"
        case .data: "用了什么数据"
        case .model: "用了什么模型"
        case .ai: "有没有用 AI"
        case .time: "做了多久"
        case .users: "给谁用"
        case .speed: "有多快"
        case .cost: "花多少钱"
        case .demo: "能不能看"
        case .learned: "学到什么"
        case .scale: "量大了会怎样"
        case .code: "代码是谁写的"
        case .result: "结果怎么样"
        case .limits: "有什么局限"
        case .next: "下一步做什么"
        }
    }
}

/// A question the cards could not answer.
struct Gap: Codable, Equatable, Identifiable {
    var id = UUID()
    var question: String
    var date = Date()
}

/// The cards in use. This is a snapshot: later edits to the notes change nothing until I update.
struct KnowledgeBase: Codable, Equatable {
    var version = 1
    var folder = ""
    var updated: Date?
    var facts = [Fact]()
    var hiddenGroups = Set<String>()
    var gaps = [Gap]()

    /// Everything in use: cards and prepared answers.
    var enabled: [Fact] { facts.filter { $0.usable && !hiddenGroups.contains($0.group) } }
    var cards: [Fact] { enabled.filter { !$0.isAnswer } }
    /// Groups can hold the same question, for example one group per company. While two such groups are on, neither answer is used.
    var answers: [Fact] { settled.answers }
    /// The answers that share a question with an answer in another group that is also on, and the file they share it with.
    var clashes: [String:String] { settled.clashes }
    /// The answers that stay out of use because a more specific one stands in for them, and that one.
    var replaced: [String:Fact] { settled.replaced }
    var settled: (answers:[Fact],clashes:[String:String],replaced:[String:Fact]) {
        var live = enabled.filter(\.isAnswer), clashes = [String:String]()
        while true {
            let (answers,replaced) = Self.standIn(live)
            var shared = [String:String]()
            for same in KnowledgeFolder.sharing(answers) {
                for fact in same { shared[fact.id] = same.filter { $0.id != fact.id }.map(\.file).sorted().joined(separator:"、") }
            }
            guard !shared.isEmpty else { return (answers,clashes,replaced) }
            // An answer that is not used replaces nothing, so the general one comes back for it.
            clashes.merge(shared) { first,_ in first }
            live.removeAll { shared[$0.id] != nil }
        }
    }
    /// A stand-in also answers the questions of the answers it replaces. One that is replaced itself, or that names an answer naming it back, replaces nothing.
    private static func standIn(_ live:[Fact]) -> (answers:[Fact],replaced:[String:Fact]) {
        let named = Set(live.flatMap { $0.replaces ?? [] }), known = Dictionary(live.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        var replaced = [String:Fact]()
        let answers = live.map { fact -> Fact in
            guard !named.contains(fact.id) else { return fact }
            var next = fact
            for old in (fact.replaces ?? []).compactMap({ known[$0] }) {
                replaced[old.id] = fact
                let mine = Set(([next.title] + (next.asks ?? [])).map(Engine.key))
                next.asks = (next.asks ?? []) + ([old.title] + (old.asks ?? [])).filter { !mine.contains(Engine.key($0)) }
            }
            return next
        }
        return (answers.filter { replaced[$0.id] == nil },replaced)
    }
    var groups: [String] { Array(Set(facts.map(\.group))).filter { !$0.isEmpty }.sorted() }

    /// A renamed group keeps its switch: cards that were hidden stay hidden under the new name.
    mutating func replace(with found:[Fact],folder:String) {
        let known = Set(groups), hidden = Set(facts.filter { hiddenGroups.contains($0.group) }.map(\.id))
        for fact in found where !known.contains(fact.group) && hidden.contains(fact.id) { hiddenGroups.insert(fact.group) }
        facts = found
        self.folder = folder
        updated = Date()
    }
    mutating func miss(_ question:String) {
        let text = question.trimmed.clipped(300)
        guard !text.isEmpty, !gaps.contains(where:{ $0.question.normalized == text.normalized }) else { return }
        gaps.insert(Gap(question:text),at:0)
        gaps = Array(gaps.prefix(200))
    }
    struct Coverage: Identifiable {
        let topic: String
        let count: Int
        let missing: [Aspect]
        var id: String { topic }
    }
    /// Work topics only. A card about a hobby or a value has no role and needs no metric.
    var coverage: [Coverage] {
        Dictionary(grouping:facts.filter { $0.status != .off && !$0.isAnswer },by:\.topic).compactMap { topic,cards in
            guard cards.contains(where:{ $0.role == .built || $0.role == .contributed }) else { return nil }
            let covered = Set(cards.filter(\.usable).flatMap(\.covers))
            return Coverage(topic:topic,count:cards.filter(\.usable).count,missing:Aspect.core.filter { !covered.contains($0) })
        }.sorted { ($0.missing.count,$1.topic) > ($1.missing.count,$0.topic) }
    }
    /// The numbered cards sent with every Claude request. Order is fixed so the provider can reuse its cached copy.
    static func reference(_ facts:[Fact]) -> String {
        guard !facts.isEmpty else { return "" }
        var text = """
        Knowledge cards: checked facts about me, numbered and grouped by topic.
        Follow each card's "My role" line exactly. Never claim work that a card gives to other people.
        Never say anything listed under "Do not say". It overrides every other line.
        Keep numbers as written. If asked, explain how they were measured using the card's own words.
        Several cards may describe one topic. Combine them, but never mix facts from different projects into one story.
        """
        var topic = ""
        for (index,fact) in facts.enumerated() {
            let name = fact.group + " / " + fact.topic
            if name != topic { text += "\n\n# " + name; topic = name }
            text += "\n[\(index+1)] \(fact.title)\n" + fact.evidence
        }
        return text
    }
    /// Goes with a private card wherever it is sent.
    static let privately = "Private knowledge. Use this only if the question asks about that subject directly"
    /// Private cards never join the shared library. One travels only with a question that matches it.
    static func personal(_ cards:[Record],after count:Int) -> String {
        guard !cards.isEmpty else { return "" }
        return "\n\n\(privately):" +
            cards.enumerated().map { "\n[\(count+$0+1)] \($1.title)\n" + $1.body }.joined()
    }
}

/// The last line of an answer names the cards it used. It is removed before anything is shown.
enum Citation: Equatable {
    case cards([Int]), missing, general, other, absent
    private static let mark = "@@cards"
    static let request = """
    
    After the answer, add one final line that I will not read aloud, in exactly one of these forms:
    @@cards: 3, 14@@ lists the knowledge cards your answer relies on.
    @@cards: other@@ means it relies only on reference entries or [Me] lines, not on a card.
    @@cards: none@@ means the question asks for a fact about me that no card, reference entry or [Me] line gives.
    @@cards: general@@ means the question needs no facts about me.
    Use none for my records only. The answer itself still says something useful: the closest real fact, then how I would go about it, without guessing a detail.
    """
    /// `streaming` also hides the start of the line while it is still arriving.
    static func split(_ text:String,streaming:Bool = false) -> (text:String,citation:Citation) {
        guard let range = text.range(of:mark,options:[.backwards,.caseInsensitive]) else {
            guard streaming, let line = text.components(separatedBy:"\n").last?.trimmed, !line.isEmpty,
                  mark.hasPrefix(line.lowercased()) else { return (text,.absent) }
            return (String(text.dropLast(line.count)).trimmed,.absent)
        }
        let tail = text[range.upperBound...].lowercased()
        let numbers = tail.split(whereSeparator:{ !$0.isNumber }).compactMap { Int($0) }
        let citation: Citation = !numbers.isEmpty ? .cards(numbers) : tail.contains("none") ? .missing : tail.contains("general") ? .general : tail.contains("other") ? .other : .absent
        return (String(text[..<range.lowerBound]).trimmed,citation)
    }
}

/// The model may name an answer I have prepared, like [[A12]], instead of writing one. Its text then stands there in full
/// and word for word, because that is the version I know.
enum Choice {
    /// `near` are the closest ones by their words, with their ids.
    static func request(near:[(id:String,title:String)]) -> String {
        """

        One of my prepared references may already answer exactly this question, with every part and condition of it.
        Then write only its id in double square brackets, such as [[A0]], and nothing else. My screen shows the whole text, and I know it by heart.
        If the question has two parts and each has its own reference, write both ids. If one part is left over, add one or two sentences for it after the id.
        Do not use an id when the reference only comes close, when its first sentence would not answer this question, or when the conversation already contains it. Then write the answer yourself.
        """ + (near.isEmpty ? "" : "\nClosest by their words, which is only a guess: " + near.map { "\($0.id) “\($0.title)”" }.joined(separator:", ") + ".")
    }
    /// The next id in a text. "[[A12]]" counts anywhere except in code. Models also write [A12], [[A12, A15]] or [[A12: its title]], and forget a bracket.
    /// Those count when nothing else stands on the line: "[A1] All data fits in memory" is a label, and "[a1, a2] is split first" an example.
    private static func mark(in text:Substring,streaming:Bool) -> (range:Range<Substring.Index>,ids:Substring)? {
        let exact = text.matches(of:#/\[\[\s*(A\d+(?:\s*(?:[,;+&\/]|and|or)\s*(?:and\s+)?A\d+)*)\s*\]\]/#).first { !text[..<$0.range.lowerBound].inCode }.map { ($0.range,$0.output.1) }
        let loose = text.contains("```") ? nil : text.matches(of:#/(?m)^[ \t]*(\[{1,2})\s*(A\d+(?:[ \t\[\],;+&\/]*(?:and|or)?[ \t\[\]]*A\d+)?)\s*(?:[:“"–—-][^\[\]\n]*)?(\]{0,2})([ \t.,;]*$)?/#).first { found in
            let open = found.output.1.count, closed = found.output.3.count, line = found.output.4 != nil
            // While the text is arriving, "[A1]" can still become "[A1] All data fits in memory", and "[[A1" can become "[[A12]]".
            guard !streaming || text[found.range.upperBound...].contains("\n") else { return false }
            return line || open == 2 && closed == 2
        }.map { ($0.range,$0.output.2) }
        guard let exact, let loose else { return exact ?? loose }
        return loose.0.lowerBound < exact.0.lowerBound ? loose : exact
    }
    /// Puts the texts in place of their ids. `streaming` also hides an id that is still arriving, so the whole text needs one more pass without it.
    static func fill(_ text:String,from answers:[String:Record],streaming:Bool = false) -> (text:String,used:[Record]) {
        guard text.contains("[") else { return (text,[]) }
        // Without numbered answers "[[A1]]" is a slip of the model, and "[A1]" may be anything.
        guard !answers.isEmpty else { return (text.contains("```") ? text : text.replacing(#/\[\[\s*A\d+\s*\]\]/#,with:"").trimmed,[]) }
        var used = [Record](), parts = [String](), rest = text[...]
        while let mark = mark(in:rest,streaming:streaming) {
            parts.append(String(rest[..<mark.range.lowerBound]))
            for id in mark.ids.matches(of:#/A\d+/#) {
                if used.count < 2, let record = answers[String(id.output)], !used.contains(where:{ $0.id == record.id }) {
                    used.append(record)
                    parts.append(record.body)
                }
            }
            rest = rest[mark.range.upperBound...]
        }
        // Only the end of the text can be half an id. A line in the middle that has nothing but "[" belongs to a list.
        let half = streaming ? rest.firstMatch(of:#/\[(?:\[\s*(?:A\d*)?\s*\]?)?$|(?:^|\n)[ \t]*\[{1,2}\s*(?:A(?:\d[^\[\]\n]*)?)?\]{0,2}[ \t.,;]*$/#) : rest.firstMatch(of:#/\[\[\s*A?\s*$/#)
        if let half, !rest.inCode { rest = rest[..<half.range.lowerBound] }
        return ((parts + [String(rest)]).map(\.trimmed).filter { !$0.isEmpty }.joined(separator:"\n\n"),used)
    }
}
private extension Substring {
    /// A block of code has begun and not ended.
    var inCode: Bool { matches(of:#/```/#).count % 2 == 1 }
}

/// What the card folder holds right now.
struct KnowledgeFolder {
    var facts = [Fact]()
    /// Notes in the folder that are not cards, such as an index page.
    var skipped = [String]()
    var unreadable = [String]()

    static func read(_ folder:URL) throws -> KnowledgeFolder {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath:folder.path,isDirectory:&isFolder), isFolder.boolValue else {
            throw AudioProblem("找不到知识卡文件夹。请重新选择。")
        }
        guard let files = FileManager.default.enumerator(at:folder,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles]) else {
            throw AudioProblem("无法读取知识卡文件夹。")
        }
        var result = KnowledgeFolder()
        let root = folder.standardizedFileURL.path + "/"
        for case let url as URL in files where url.pathExtension.lowercased() == "md" {
            let name = url.standardizedFileURL.path.replacingOccurrences(of:root,with:"")
            guard let text = try? String(contentsOf:url,encoding:.utf8) else { result.unreadable.append(name); continue }
            if let fact = Fact.parse(text,file:name) { result.facts.append(fact) } else { result.skipped.append(name) }
        }
        let repeated = Dictionary(grouping:result.facts,by:\.id).filter { $0.value.count > 1 }
        for index in result.facts.indices {
            guard let same = repeated[result.facts[index].id] else { continue }
            let others = same.map(\.file).filter { $0 != result.facts[index].file }.sorted().joined(separator:"、")
            result.facts[index].problem = [result.facts[index].problem,"id 和 \(others) 重复"].compactMap { $0 }.joined(separator:"；")
        }
        result.markSharedQuestions()
        result.markUnknownReplacements()
        result.facts.sort { ($0.group,$0.topic,$0.id,$0.file) < ($1.group,$1.topic,$1.id,$1.file) }
        result.skipped.sort(); result.unreadable.sort()
        result.checkSources(from:folder)
        return result
    }
    /// Two answers to one question in one group would make it a matter of luck which one appears.
    /// Answers in different groups are compared when they are used, because one of the groups may be off.
    private mutating func markSharedQuestions() {
        for group in Dictionary(grouping:facts.filter { $0.usable && $0.isAnswer },by:\.group).values {
            for same in Self.sharing(group) {
                for index in facts.indices where same.contains(where:{ $0.file == facts[index].file }) {
                    facts[index].problem = "和 " + same.map(\.file).filter { $0 != facts[index].file }.sorted().joined(separator:"、") + " 有相同的问法，请改掉一处"
                }
            }
        }
    }
    /// A misspelled id replaces nothing. The answer still works, so this is a note and not a problem.
    private mutating func markUnknownReplacements() {
        let known = Set(facts.filter(\.isAnswer).map(\.id))
        for index in facts.indices {
            let lost = (facts[index].replaces ?? []).filter { !known.contains($0) }
            if !lost.isEmpty { facts[index].note = "要代替的定稿不存在：" + lost.joined(separator:"、") }
        }
    }
    /// The sets of answers that can be asked for in the same words.
    static func sharing(_ answers:[Fact]) -> [[Fact]] {
        var owners = [String:[Fact]]()
        for fact in answers {
            // Two answers that replace the same one would both take over its questions.
            for form in Set(([fact.title] + (fact.asks ?? [])).map(Engine.key) + (fact.replaces ?? []).map { "replaces " + $0 }) { owners[form,default:[]].append(fact) }
        }
        return owners.sorted { $0.key < $1.key }.map(\.value).filter { $0.count > 1 }
    }
    /// Flags cards whose source note is gone or was edited after the card was checked.
    private mutating func checkSources(from folder:URL) {
        // An area of a vault can be opened as a vault of its own. Links still reach across the outermost one.
        var parent = folder.standardizedFileURL, vault: URL?
        while parent.path != "/" {
            if FileManager.default.fileExists(atPath:parent.appendingPathComponent(".obsidian").path) { vault = parent }
            parent.deleteLastPathComponent()
        }
        guard let root = vault else { return }
        let names = Set(facts.flatMap { $0.sources.compactMap(Self.linkedNote) })
        guard !names.isEmpty, let files = FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles]) else { return }
        var edited = [String:Date]()
        for case let url as URL in files {
            // Links name a note without its extension and an attachment with it.
            let name = (url.pathExtension.lowercased() == "md" ? url.deletingPathExtension() : url).lastPathComponent.precomposedStringWithCanonicalMapping
            guard names.contains(name) else { continue }
            let date = (try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            edited[name] = max(edited[name] ?? .distantPast,date)
        }
        for index in facts.indices where facts[index].usable {
            guard let checked = Fact.day(facts[index].checked)?.addingTimeInterval(86400) else { continue }
            let notes = facts[index].sources.compactMap(Self.linkedNote)
            let lost = notes.filter { edited[$0] == nil }, newer = notes.filter { (edited[$0] ?? .distantPast) > checked }
            facts[index].note = [facts[index].note,lost.isEmpty ? nil : "找不到来源笔记：" + lost.joined(separator:"、"),
                                 newer.isEmpty ? nil : "核实后原文又改过：" + newer.joined(separator:"、")].compactMap { $0 }.joined(separator:"；")
            if facts[index].note?.isEmpty == true { facts[index].note = nil }
        }
    }
    static func linkedNote(_ source:String) -> String? {
        guard let start = source.range(of:"[["), let end = source.range(of:"]]",range:start.upperBound..<source.endIndex) else { return nil }
        let target = source[start.upperBound..<end.lowerBound].prefix { $0 != "|" && $0 != "#" && $0 != "\\" }
        let name = target.split(separator:"/").last.map(String.init)?.trimmed ?? ""
        return name.isEmpty ? nil : (name.hasSuffix(".md") ? String(name.dropLast(3)) : name).precomposedStringWithCanonicalMapping
    }
}

/// The difference between the cards in use and the folder, shown before anything changes.
struct KnowledgeUpdate: Identifiable {
    let id = UUID()
    let folder: String
    let found: KnowledgeFolder
    let added: [Fact]
    let changed: [Fact]
    let removed: [Fact]
    /// Was in use and no longer is, because of its status or a problem.
    let paused: [Fact]
    var blocked: [Fact] { found.facts.filter { $0.problem != nil } }
    let newGroups: [String]

    func applied(to base:KnowledgeBase) -> KnowledgeBase {
        var next = base
        next.replace(with:found.facts,folder:folder)
        return next
    }

    init(from old:[Fact],to found:KnowledgeFolder,folder:String) {
        func content(_ fact:Fact) -> Fact { var copy = fact; copy.note = nil; return copy }
        let before = Dictionary(old.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        let now = Set(found.facts.map(\.id))
        self.folder = folder
        self.found = found
        newGroups = Set(found.facts.map(\.group)).subtracting(old.map(\.group)).filter { !$0.isEmpty }.sorted()
        added = found.facts.filter { before[$0.id] == nil }
        paused = found.facts.filter { before[$0.id]?.usable == true && !$0.usable }
        changed = found.facts.filter { fact in before[fact.id].map { content($0) != content(fact) && !($0.usable && !fact.usable) } ?? false }
        removed = old.filter { !now.contains($0.id) }
    }
}

/// Saves the snapshot beside library.json, readable only by me.
struct KnowledgeStore {
    let file: URL
    init(beside library:URL) { file = library.deletingLastPathComponent().appendingPathComponent("knowledge.json") }
    func load() throws -> KnowledgeBase {
        guard FileManager.default.fileExists(atPath:file.path) else { return KnowledgeBase() }
        return try JSONDecoder().decode(KnowledgeBase.self,from:Data(contentsOf:file))
    }
    func save(_ base:KnowledgeBase) throws {
        let manager = FileManager.default
        try manager.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(base).write(to:file,options:.atomic)
        try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
