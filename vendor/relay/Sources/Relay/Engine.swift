import Foundation

enum Kind: String, CaseIterable, Codable {
    case conversation = "Conversation", behavioral = "Behavioral", coding = "Coding", design = "System Design", ml = "Applied AI", technical = "Technical"
    var icon: String {
        switch self {
        case .conversation: "bubble.left.and.bubble.right"
        case .behavioral: "person.2"
        case .coding: "chevron.left.forwardslash.chevron.right"
        case .design: "square.3.layers.3d"
        case .ml: "point.3.connected.trianglepath.dotted"
        case .technical: "cpu"
        }
    }
    var instructions: String {
        switch self {
        case .conversation: "Give me a natural, direct spoken response in one or two sentences, in the relaxed words people use when they talk. Ground the response in the discussion. Give an actual suggestion and reason when asked for an opinion. If my view or plan is not known, give a sensible general one without claiming a fact about me."
        case .behavioral: "Tell it the way I would tell the person in front of me, without labels such as situation or result. Say \"we\" for shared work and \"I\" only for my part. Use only evidence from ONE relevant story. If I am asked how something was built or decided, give the exact technical details from the notes. For experience questions say what was going on, what my part was, what I did and how it ended. Do not invent ownership, impact, names, dates or metrics. If no story fits, take the closest real one and end with how I would handle the situation asked about. For motivation or introduction, keep it conversational."
        case .coding: "Think aloud in the order I would work. First say the problem back in half a sentence with the one assumption that matters. Then the idea, why it is correct, and the steps in order. Then runnable, concise code in the language requested (default Python 3), in a single fenced code block that starts with the language name, with clear names and a short comment only where a step needs one. After the code, time and space complexity, then one concrete test with its expected result and the edge case to watch. Do not claim you executed code. If a complete solution would need several files or services, do not write it out. Describe the parts, how the data moves and the core algorithm in words, and name the one function I would write first."
        case .design: "The first sentence names the design I would choose and the one assumption it rests on. The bullets follow the data through the simplest version, step by step. Go deep on the one part that is hardest to get right: how it breaks and what I would give up for it. In words, no code. No made-up numbers."
        case .ml: "For a concept question, say what it is, how it works inside, and the one catch that matters in practice. For a how-would-you question, say what I would try first as a baseline, how I would know it works, and the failure I would watch for. Keep training, inference and evaluation apart. Avoid invented performance claims."
        case .technical: "Say what it is in one sentence, then how it works inside: the real mechanism, the data structure or the steps in order. Go deep on the hardest point and name the main trade-off. No beginner's example. Give an exact figure or default only if you are sure of it. If you are not sure of something, say so in half a sentence and go on with what you do know."
        }
    }
    // About half of what I could say, because a long text is hard to read while talking.
    // I can add half as much again, twice.
    var length: String {
        switch self {
        case .conversation: "One or two short sentences, at most 30 words."
        case .behavioral: "Two or three short sentences, at most 50 words, about 20 seconds spoken. The first one gives the main point and could stand on its own. Then my part and how it ended. If they ask how something of mine works or was built, one sentence and three to five bullets instead, at most 70 words. Stop there. They ask when they want more."
        case .coding: "Two short sentences on the approach, then the code, then one short line each for complexity, a test and an edge case."
        case .design: "One sentence, then three or four bullets, at most 70 words in all, about 30 seconds spoken. Leave the rest for follow-up questions."
        case .ml, .technical: "One sentence, then two to four bullets, at most 60 words in all, about 25 seconds spoken."
        }
    }
}

enum RecordType: String, Codable, CaseIterable {
    case story = "项目与经历", profile = "简历与背景", target = "岗位与公司", pair = "预备问答"
    var icon: String {
        switch self {
        case .story: "square.stack.3d.up"
        case .profile: "doc.text"
        case .target: "briefcase"
        case .pair: "text.bubble"
        }
    }
}

struct Record: Codable, Identifiable, Equatable {
    var id = UUID()
    var type: RecordType = .story
    var title = ""
    var tags = ""
    var body = ""
    var kind: Kind = .behavioral
    var active = true
    var approved: String? = nil
    var draftSource: UUID? = nil
    var needsReview: Bool? = nil
    /// Set when this stands for a knowledge card, which is edited in my notes rather than in Relay.
    var card: CardRef? = nil
}
struct CardRef: Codable, Equatable {
    var id: String
    var topic: String
    var secret: Bool
    /// False when the card records what other people did.
    var mine: Bool
    /// Keywords of a private card that name its subject, each as a phrase.
    var subjects: [String]
    /// The follow-up questions a prepared answer covers while its topic is the one we are talking about.
    var follows: [String]? = nil
    /// True when the card says that I built this or took part in it. A card about a company or about statistics says neither.
    var work: Bool? = nil
    func named(in questions:[String]) -> Bool { questions.contains { asked in subjects.contains(where:asked.contains) } }
}
struct Card: Identifiable, Codable {
    var id: String
    var kind: Kind
    var question: String
    var aliases: [String]
    var answer: String
    var follow: String
    var isGuide: Bool { kind == .behavioral }
}
struct Hit: Equatable {
    let record: Record
    let excerpt: String
    let score: Int
}
struct Suggestion {
    var kind: Kind
    var text: String
    var label: String
    var hits: [Hit] = []
    var generate = false
    var follow = ""
    /// The first hit is a prepared answer to this very question or a similar one, not one carried over from the question before.
    var ownDraft = false
    /// Set for a short remark about the answer we are on.
    var angle: Angle? = nil
    /// The text only bridges the wait for a model and says nothing about the question.
    var bridges = false
    /// The prepared answers that share most with the question, the closest one first. Only a guess, which the model checks.
    var near: [Record] = []
    /// The first of them is so far ahead that it may stand in when no model answers.
    var clear = false
    /// The knowledge card that may stand in when no prepared answer does.
    var card: Record? = nil
    /// A story of mine about what they ask, in my own words.
    var story: Hit? = nil
    /// The answer to one of several questions in the same breath.
    var part: (kind: Kind,text: String,hits: [Hit])? = nil
    /// The text is only close to what they asked, so I have to look at it before I say it.
    var guess = false
    /// The language of the texts that need no model.
    var tongue = Tongue.english
    /// The tool they ask about when nothing of mine mentions it, as in "Have you used Kafka?".
    var unfamiliar: String? = nil
    /// What to show when no model will finish the answer: a similar prepared answer, the closest card, or how I would go about it.
    /// There is always something to say.
    func alone(for question:String) -> Suggestion {
        guard generate, bridges else { return self }
        var said = standIn(question)
        said.near = near
        return said
    }
    private func standIn(_ question:String) -> Suggestion {
        // My notes are in English, so none of them can be read out here.
        if tongue == .chinese { return Suggestion(kind:kind,text:Mandarin.fallback(kind,angle,for:question),label:"通用思路 · 请核对",hits:hits,follow:follow,angle:angle,tongue:tongue) }
        if let part { return Suggestion(kind:part.kind,text:part.text,label:Self.close,hits:part.hits,guess:true) }
        // An answer of mine about nearly the same thing says more than anything general.
        if clear, let record = near.first {
            return Suggestion(kind:record.kind,text:record.body,label:Self.close,hits:[Hit(record:record,excerpt:record.body,score:60)],guess:true)
        }
        if let angle, !ownDraft {
            // The cost copied from the answer on screen is better than anything general.
            let copied = angle == .cost && text != angle.opener(kind)
            return Suggestion(kind:kind,text:copied ? text : angle.fallback(kind),label:copied ? "取自上一条回答" : "通用思路 · 请核对",hits:hits,follow:follow,angle:angle)
        }
        if ownDraft, let hit = hits.first, hit.record.type == .pair { return Suggestion(kind:kind,text:hit.record.body,label:Self.close,hits:hits,guess:true) }
        if let story { return Suggestion(kind:kind,text:story.excerpt,label:"个人资料原文",hits:[story],follow:follow,guess:true) }
        if let card, kind != .coding, kind != .design {
            return Suggestion(kind:kind,text:Fact.lead(card.body),label:"知识卡原文",hits:[Hit(record:card,excerpt:card.body,score:50)],follow:follow,guess:true)
        }
        return Suggestion(kind:kind,text:Engine.approach(kind,question,unfamiliar:unfamiliar),label:"通用思路 · 请核对",hits:hits,follow:follow)
    }
    private static let close = "相近原稿 · 请核对条件"
}

/// Only the latest implementation, never a transcript of model answers.
struct CodeReference {
    let question: String
    let code: String
    var sources: [Record] = []
}

struct Turn: Identifiable {
    var id = UUID()
    var lineID: UUID?
    var question: String
    var suggestion: Suggestion
    var time = Date()
    /// Order a manual reply by the time of the passage it answers, not the click.
    var passageTime: Date?
    var dialogueTime: Date { passageTime ?? time }
    var latency: Int?
    var completedMS: Int?
    var contribution: Interjection?
    var contextLabel = ""
    var automatic = false
    /// Asked aloud by the other side, so the feed marks the question with the signal color.
    var addressed = false
    var fromScreen = false
    /// The question as I said it back. The line itself may have been heard wrongly.
    var confirmed = false
    /// A short word about the answer above it, which stays in view.
    var aside = false
    var isQA = false
    var hadImage = false
    var passageIDs: [UUID] = []
    var joinedPassage: Bool { !passageIDs.isEmpty && !addressed }
    /// The same line of speech has gained a second question or a condition since it was answered.
    func grew(to text: String) -> Bool {
        if Mandarin.spoken(text) { return Mandarin.length(text) >= Mandarin.length(question) + 3 && (automatic || text.normalized.hasPrefix(question.normalized)) }
        let old = question.normalized.split(separator:" "), new = text.normalized.split(separator:" ")
        return new.count >= old.count + 3 && (automatic || new.starts(with:old))
    }
    /// It failed, broke off or was stopped, so asking again makes sense.
    var unfinished: Bool { completedMS == nil && contribution == nil && notice != nil && !suggestion.label.contains("请求受限") && issue?.hasSuffix(Self.unchanged) != true }
    /// Closes the note on a rewrite that failed: the answer itself is as good as before.
    static let unchanged = "，原文保留"
    /// The full request when an interviewer adds a detail to an earlier question.
    var request: String?
    /// The original question that a chain of added details refers to, and those details in order.
    var origin: String?
    var details: [String] = []
    /// Sentences added later on request. The first answer stays untouched above them.
    var more = ""
    /// How many times it has been made longer. The button allows two.
    var added = 0
    static let extensions = 2
    /// Half of the first answer, which is what each press adds.
    var half: Int { min(80,max(20,(suggestion.text.split(whereSeparator:\.isWhitespace).count + 1) / 2)) }
    /// Rewritten on request as a short version.
    var brief = false
    struct Original {
        let text: String
        let more: String
        let added: Int
        let label: String
        let guess: Bool
    }
    var original: Original?
    var previousCode: CodeReference?
    mutating func shorten(to text: String) {
        if original == nil { original = Original(text:suggestion.text,more:more,added:added,label:suggestion.label,guess:suggestion.guess) }
        suggestion.text = text
        // A short version of the real answer is no guess. Without one, it is still the answer that was only close.
        suggestion.guess = suggestion.guess && completedMS == nil
        more = ""
        added = 0
        brief = true
    }
    mutating func restore() {
        guard let original else { return }
        suggestion.text = original.text
        more = original.more
        added = original.added
        suggestion.label = original.label
        suggestion.guess = original.guess
        brief = false
        self.original = nil
    }
    // Keep the last complete code block across spoken explanations and short versions.
    // Never promote a placeholder, a partial stream or a prior draft to [Me].
    var codeReference: CodeReference? {
        guard suggestion.kind == .coding, contribution == nil else { return nil }
        // A word about one case may show a changed line. The solution is still the whole one from before.
        if suggestion.angle?.brief == true, let previousCode { return previousCode }
        let source = original.map { $0.text + "\n" + $0.more } ?? full
        let parts = source.components(separatedBy:"```")
        if parts.count >= 3, !parts[1].trimmed.isEmpty {
            var sources = previousCode?.sources ?? []
            for hit in suggestion.hits where !sources.contains(hit.record) { sources.append(hit.record) }
            return CodeReference(question:thread,code:"```" + parts[1] + "```",sources:sources)
        }
        return previousCode ?? CodeReference(question:thread,code:"")
    }
    /// What went wrong, in words I can act on. Shown even when a usable answer is on screen.
    var issue: String?
    var hasDraft: Bool { notice == nil || completedMS != nil }
    /// Something to check before saying the answer. It stays when the answer is made shorter or longer.
    var warning: String?
    /// Private cards sent with this question. Its answer may repeat them whether or not the model cited them.
    var personal: [Record] = []
    // Keep actionable failures visible without model or draft badges.
    var notice:String? {
        if let issue { return issue }
        let label = suggestion.label
        if label.contains("失败") || label.contains("中断") || label.contains("未完成") { return "未完成，可重试" }
        if label.contains("不可用") { return "当前模型不可用" }
        if label.contains("请求受限") { return "正在等待重试" }
        return nil
    }
    var topic: String { request ?? question }
    var subject: String { origin ?? question }
    /// The question and its added details, without any request wording, for judging relevance.
    var thread: String { ([subject] + details).joined(separator:" ") }
    var full: String { more.isEmpty ? suggestion.text : suggestion.text + "\n\n" + more }
    /// The subject we were on before this question.
    var inherited: String?
    /// The project or job that the question names, or that the closest answers are about.
    var named: String?
    /// This question only made sense with the one before it, so the subject is still the same.
    var leaned = false
    /// This is about something they have described, and not about any work of mine.
    private(set) var theirs = false
    private var own: String? {
        // Until a model has said which cards it used, the ones that were found for it are only a guess.
        // An answer about something of theirs may use a card of mine as well. That does not change what it is about.
        let settled = !theirs && (!suggestion.generate || completedMS != nil || suggestion.ownDraft || !suggestion.bridges)
        return (settled ? suggestion.hits.lazy.compactMap(\.record.card).first { !$0.secret }?.topic : nil) ?? named
    }
    /// Notes what this question is about, for the ones that follow.
    mutating func place(after prior:Turn?,in engine:Engine) {
        let described = prior?.subject(for:question) == Engine.theirs
        named = engine.work(in:question,near:described ? [] : suggestion.near)
        // My own story, shown at once, brings the talk back to me.
        theirs = described && named == nil && (suggestion.generate || suggestion.hits.first?.record.card == nil)
        guard !SpeechRules.switchesTopic(question) else { return }
        inherited = prior?.about
        // "What is an index?" "How does it work?" "And how would you test it?" are all about the index.
        leaned = prior?.subject(for:question) != nil &&
            (suggestion.angle != nil || SpeechRules.leansOnContext(question) || SpeechRules.pointsBack(question) || SpeechRules.aspect(question) != nil)
    }
    /// The project, job or paper we are on, which survives a side question and something they have described.
    var about: String? { own ?? inherited }
    /// What a short follow-up refers to. After "What is an index?", "How does it work?" means the index,
    /// but "What was the hardest part?" still means the project from before.
    func subject(for question:String) -> String? {
        if let own { return own }
        if theirs { return SpeechRules.asksWhatHappened(question) ? inherited ?? Engine.theirs : Engine.theirs }
        return leaned || SpeechRules.asksWhatIDid(question) ? inherited : nil
    }
}
extension Turn {
    /// What they say before they ask stands between my last answer and the question. It names a piece of my work, or it is about something of theirs.
    init(said:String,naming work:String?,after prior:Turn?) {
        self.init(question:said,suggestion:Suggestion(kind:prior?.suggestion.kind ?? .technical,text:prior?.suggestion.text ?? "",label:""))
        named = work
        inherited = prior?.about
        theirs = work == nil
    }
}

/// Where a word that people use every day is the name of a project or an employer.
enum Naming {
    /// `own` are the words of the topic that the statement has.
    static func names(_ topic:String,_ own:Set<String>,in plain:String) -> Bool {
        let words = topic.split(separator:" ").map(String.init)
        return words.indices.contains { i in
            guard let root = Phrasing.root(words[i].lowercased()), own.contains(root) else { return false }
            // "Harbor app" is called Harbor. "Compiler thesis" is what it is, so only "your thesis" and the like name it.
            let rules = words[i].first?.isUppercase == true ? asName : i == words.count - 1 ? asThing : []
            return rules.contains { SpeechRules.has(plain,$0.replacingOccurrences(of:"NAME",with:NSRegularExpression.escapedPattern(for:words[i].lowercased()))) }
        }
    }
    private static let aside = "(?:(?:okay|ok|so|and|now|next|then|right|well|first|also|or|alright|great|cool|please|again|too|for a (?:second|moment|minute)) )*"
    /// "Let's get into Harbor", and not "The camera comes into focus".
    private static let delve = "(?:dive|diving|dig|digging|(?:let s|let us|we|you|i|like to|love to|want to|going to) (?:(?:just|also|now|quickly|really) )*(?:get|go|look|jump))(?: (?:right|straight|back|deeper|more|a (?:bit|little)(?: (?:more|deeper|further))?))?"
    private static let asName = [
        " NAME (?:app|project|internship|job|team|tool|paper|part|role|experience|story|demo) ",
        "^ \(aside)(?:the |your )?NAME \(aside)$",
        " (?:about|at|saw|see|seen|called|named|\(delve) into|discuss|mentioned|mention|cover|pick|take|noticed|(?:go|come|back|move|turn|switch|get|jump|over|return|skip|going|coming|moving|turning|switching) (?:back |over |on |ahead )?to) (?:the |your )?NAME (?!on (?!your |the (?:resume|cv|list) |here )|group|script|command|prompt)",
        " (?:you|your) (?:(?!(?:keep|stay|hold|get|bring|put|come|be|is|are) )\\w+ )*(?:from|with|for|by|in) NAME (?!on |group|script|command|prompt)",
        " (?:parts?|side|results?|outcome|tests?|testing|architecture|design|goal|limits|limitations|accuracy|status|users) (?:of|behind) NAME (?!on |group|script|command|prompt)",
        "^ \(aside)NAME (?:sounds|looks|seems|caught|was|interests|is (?:really |very |quite |also )*(?:interesting|next|your|the one)) "
    ]
    /// "On paper" is no paper, and neither is a paper form.
    private static let between = "(?:(?!(?:on|in|of|with|from|for|to|and|or|is|are|was|were|down|by|as|than|that|who|which) )\\w+ ){0,3}"
    private static let asThing = [
        " (?:your|you (?:\\w+ ){0,3}?(?:wrote|written|published|submitted|have|had|got|did|worked on)) \(between)NAME (?!forms?|cop(?:y|ies)|trails?|work|towels?|trays?|jams?|cups?|bags?)",
        " (?:about|(?:back|on|go|come|move|turn|switch|get|jump|over|return|skip|going|coming|moving|turning|switching) to|discuss|(?:\(delve)|walk|talk|run|(?:take|walk|talk|run) (?:me|us)) (?:into|through)|read|reading|like|liked|saw|see) the \(between)NAME (?:$|(?:first|now|next|again|then|too|for|as|you|itself|a bit) )",
        "^ \(aside)(?:the|your|that) \(between)NAME \(aside)$",
        " NAME (?:\\w+ ){0,4}(?:on|in) your (?:resume|cv|page|site|website|profile|list|github) "
    ]
}

/// What they said right before a question, when the question refers to that and not to my last answer.
struct LeadIn {
    /// Stands for the last answer.
    let turn: Turn?
    /// The question without what came before it in the same breath.
    let question: String
    /// The question with what they have described, if they have.
    let whole: String?
}

/// "Find the two numbers in an array that add up to a target." and "You have a list of intervals. Merge the ones that overlap." want code,
/// though nobody says "function". "Find a time that works for you" and "How would you find the fault in the power tree?" do not.
enum Exercise {
    static func isOne(_ q: String) -> Bool {
        // In a long paste the task stands at the beginning or at the end.
        let text = q.count > 1600 ? q.prefix(1000) + "\n" + q.suffix(600) : Substring(q)
        let sentences = String(text).sentences
        let said = sentences.map { " " + Engine.canonical($0) + " " }, whole = said.joined()
        if found(wantsCode,whole) || said.contains(where:{ found(write,$0) || found(writes,$0) }) { return true }
        let handed = found(given,whole), data = handed || found(anyData,whole)
        guard data || found(inLanguage,whole) else { return false }
        return zip(sentences,said).contains { raw,sentence in
            // "I have a sorted array, and I want you to find a number in it." asks in its second half.
            // In "Given a table of parts with a price, find the cheapest one." it comes after the comma.
            let clauses = handed ? raw.components(separatedBy:",").dropFirst().map { "\n" + Engine.canonical($0) + " " }.joined() : ""
            let rest = " " + swap(before,in:swap(given,in:sentence,with:" ") + clauses,with:"\n") + " "
            guard !found(aboutUs,rest), !found(diagnosis,sentence) else { return false }
            if handed, found(wanted,sentence) { return true }
            let how = found(asksHow,sentence)
            return rest.components(separatedBy:"\n").contains { step in
                let step = " " + step.trimmed + " "
                guard found(how && !handed ? plainOrder : anyOrder,step) else { return false }
                return how ? handed || found(strongData,step) : data || found(inLanguage,step)
            }
        }
    }
    private static func rule(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern:pattern) }
    private static func found(_ rule: NSRegularExpression,_ s: String) -> Bool { rule.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) != nil }
    private static func swap(_ rule: NSRegularExpression,in s: String,with word: String) -> String {
        rule.stringByReplacingMatches(in:s,range:NSRange(s.startIndex...,in:s),withTemplate:word)
    }
    private static let start = "^ (?:then |and |first |next |just |quickly |also |now )*"
    private static let orders = "return(?! to )|count|merge|sort(?! out)|remove|delete|rotate|compute|calculate|reverse|check that|determine|detect|flatten|swap|validate|traverse|invert|split|rearrange"
    private static let plainOrder = rule(start + "(?:\(orders)|find(?! out)|check (?:if|whether)) ")
    /// "Give me a number." and "Those are good numbers. Let's move on." are talk about my results.
    private static let talk = "(?!(?:(?:a|an|one|two|three|some|the|your|any|me) )*(?:(?:rough|exact|big|right|good|first|single) )*(?:numbers?|words?) (?:$|you |that matters|that comes|for |up |hold |are (?:right|real|correct|good) |in the paper))(?!(?:it|that|this|them) up )"
    private static let anyOrder = rule(start + "(?:(?:\(orders)|get|parse|group|print|convert|turn (?:\\w+ ){1,3}into|generate|combine|select|add up|move(?! on )|multiply|shuffle|compress|encode|decode|balance|insert|search|output|pick (?:out|a random)) |(?:give me|tell me (?:if|whether)|check (?:if|whether)|find(?! out)|sum(?: up)?) \(talk))")
    private static let items = "numbers|integers|strings|words|names|values|characters|objects|elements|intervals|dictionaries|tuples|pairs|lists|events|orders|temperatures|timestamps"
    private static let array = "(?<!grid |sensor |antenna |microphone |led )arrays?(?! of (?!\(items)|measurements|readings))"
    /// Things that only programs work with. A net list and a power tree belong to the hardware.
    private static let strong = "\(array)|(?<!parts |check |net |ranked |to do )lists?(?! of (?!\(items)))|strings?(?! of )|integers?|sub(?:string|array|sequence)s?|intervals|parenthes[ei]s|" +
        "(?<!power |clock |fault |decision |file |process |supply |reset )trees?|matri(?:x|ces)|palindromes?|anagrams?|permutations?"
    private static let strongData = rule(" (?:\(strong)) ")
    private static let anyData = rule(" (?:\(strong)|numbers?(?! of )|digits?|elements?|characters?|letters|words?|text|paragraph|(?:log|csv|text) (?:files?|lines?)|csv|rows|columns|nodes|graph|grid|maze|stack|queue|heap|dictionar(?:y|ies)|tuples?|pairs|duplicates?|primes?|variables|stream) ")
    /// What they hand over at the beginning, as in "You're given a log of test results".
    private static let given = rule(" (?:(?:you|i|we) (?:have|get|are given|re given|ve got)|you ll get|there (?:is|are|s)|given|suppose|imagine|take|here (?:is|are|s)|(?:let s )?say(?: there is| you have| we have)?|the input is) (?:a |an |the |two |three |some |n |this )?(?:\\w+ ){0,2}?" +
        "(?:\(array)|lists? of (?:\\w+ )?(?:\(items))|sorted (?:lists?|arrays?)|strings?(?! of )|(?:binary |search )trees?|(?<!test )matrix|csv|log(?: file)?|stream of|tables? (?:of|with|called|named|where|that has)|text file) | (?:two|three|an?|n) sorted (?:lists?|arrays?) ")
    /// "Merge them" or "I need the largest sum", said about such data.
    private static let wanted = rule(" (?:merge|sort|combine|reverse|flatten|rotate|swap|split) (?:them|it|those|these|both) | (?:need|want|like|looking for|return|find|give me) (?:\\w+ ){0,3}(?:largest|smallest|longest|shortest|maximum|minimum|sum|number|position|index|first|last|two|pairs?) ")
    private static let languages = "(?:sql|python|java|javascript|typescript|c|c plus plus|swift|go|rust|bash|pandas)"
    private static let inLanguage = rule(" (?:in|with|using) (?:plain |pure )?\(languages) $")
    /// What one writes in code. "Write a test plan" and "write a class diagram" are no such thing.
    private static let program = "(?:(?:sub)?quer(?:y|ies)|sql|statement|script|function|method|class|program|regex|regular expression|(?:for |while )?loop|decorator|generator|iterator|component|hook|endpoint|parser|unit tests?|" +
        "tests? (?=for (?:that|this|it|the (?:\\w+ )?(?:function|method|class|code|parser|query)) )|pseudo ?code|code|snippet|algorithm|solution|join|stack|queue|heap|linked list|cache|trie|(?:recursive|iterative|shorter|faster) version)(?! (?:plan|report|diagram|review|name|description)s? )"
    private static let anyProgram = "(?:(?!(?:plan|report|document|guide|spec|requirements?|prompt|about|for|of|to|that|which|and|or|good|better|clean|great|safe|readable) )\\w+ ){0,3}\(program)"
    /// "Write a query that counts them", "Could you write the query?" and "How would you write that query?". "Can you write clean code?" asks about me,
    /// "How do you write a good query?" is a general question, and "Would you write a script or do it by hand?" asks what I would choose.
    private static let write = rule("(?:^ (?:(?:then|and|now|please|just|first|next|also|so) )*|(?<! (?:when|why|where|how|what|often)) (?:can|could|would|will) you (?:(?:please|just|quickly|maybe|now|also) )*| (?:i|we) (?:want|need|d like|would like) you to | (?:let s|try to|go ahead and|your task is to) )" +
        "(?:write|type|sketch|code)(?: out| up| down)? (?:me |us )?(?:(?:a|an|the|some|that|this|your|another|one more) \(anyProgram)|\(anyProgram)(?= (?:that|which|to|for) )|(?:that|this|it) (?:down |out |up )?(?:in|as) (?:code|a query|a function|\(languages)))\\b(?!.* or (?:do|use|just|would|by hand) )" +
        "| how (?:would|do|can|could|should|might) (?:you|we|i|one) write (?:(?:that|this) (?:\\w+ )?\(program) |(?:a|an|the|some) \(anyProgram) (?=(?:that|which|to|for|in|with|where|using) ))")
    /// "First task: write a function that adds two numbers." and "Take a few minutes and write a function that counts words." But not "I had to write a function that …".
    private static let writes = rule("^(?! (?:(?:so|and|but|then) )?(?:when|why(?! don t)|where|how|what|which|who|did|do|have|has) ).*(?<! (?:i|we|they|he|she|ever|did|do|does|have|has|had|must|should|how|when|why|what|had to|have to|used to|like to|love to|hate to|rather|often|usually|always|never) )(?<! (?:did|do|have|had|to|when|how|if) you )(?<! you (?:ever|usually|often|also) ) write (?:me |us )?(?:a|an|some|the) \(anyProgram)(?= (?:that|which|to|for) | $)")
    /// They name a well-known exercise, or say that they want to see code.
    private static let wantsCode = rule(" (?:do|solve|code|sketch|write|show me|try|program) (?:\\w+ )?(?:fizz ?buzz|(?:two|three) sum|(?:quick|merge|bubble|insertion|heap|selection) ?sort|binary search|(?:breadth|depth) first search|bfs|dfs|dijkstra(?: s)?|(?:an |a )?lru cache|fibonacci|(?:the )?factorial|n queens|(?:the )?tower of hanoi) " +
        "| (?:what|how) (?:would|does|will|might|could|should) (?:the|that|your|this) (?:code|function|query|sql) look | (?:what|which) (?:sql )?query would | (?:give|show) me (?:the |some |a )?(?:sql|query|code|python code) (?!base|review)" +
        "| (?:(?:can|could|would) you|how (?:would|do|can|could) (?:you|we|i)) (?:do|write|solve|code|express|say) (?:that|it|this) (?:in|with|using) (?:plain |pure )?\(languages) | (?:what s|what is|what would be|give me|show me) the (?:sql|query|code) for (?:that|this|it) " +
        "|^ (?:let s|can we|could we|i d like to|we ll) (?:do|try|start with|have|take) (?:a|an|some|one|another|the) (?:\\w+ )?(?:sql|coding|code|python|programming) (?:question|problem|exercise|task|challenge)s? |^ (?:then |and |now |please )*group (?:\\w+ ){1,3}by (?=.*(?:give me|show|count|return|average|sum|rate))| write (?:me |us )?(?:something (?:that|which|to)|(?:that |it |this )?(?:as )?a one liner) | takes? (?:\\w+ ){0,3}?(?:lists?|arrays?|strings?(?! of )|numbers?|integers?|words?|text|dictionar(?:y|ies)|trees?|matrix|input) (?:\\w+ ){0,3}(?:and|then) (?:return|print)s? (?!to )")
    /// They look for a fault in hardware or a process, not for a value in data.
    private static let diagnosis = rule(" (?:root cause|cause|faults?|bad|broken|failing|faulty|defects?|test matri(?:x|ces)) ")
    private static let asksHow = rule(" (?:how|what|where|why) (?:would|do|does|did|can|could|should|might) ")
    private static let aboutUs = rule("\\b(?:your|yourself|my|our|us|you(?! need the))\\b")
    private static let before = rule("\\b(?:(?:i|we) (?:want|need|d like|would like) (?:you )?to|your (?:task|job|goal) is to|the (?:task|goal|idea) is to|you (?:need|have) to|(?:how|what) (?:would|do|can|could|should|might) (?:you|we|i|one)(?: go about)?|(?:can|could|would|will) you(?: please| just| quickly)?|let s|try to|please|and then|and)\\b")
}

enum SpeechRules {
    static let asks = [
        "how", "why", "what", "which", "when", "where", "who", "whose", "can you", "could you",
        "will you", "would you", "can we", "could we", "do you", "did you", "have you", "are you",
        "was that", "is this", "would that", "will that", "could that", "does it", "did that",
        "should you", "should i", "would we", "have we", "were you", "has that", "can it",
        "any trade offs", "any tradeoffs", "any drawbacks", "any other options", "any alternatives",
        "talk us through", "take me through", "take us through", "help me understand", "break down",
        "is there", "is it", "does that", "does this", "do we", "would it", "should we", "are we", "is that", "may i", "did we", "any concerns", "was there", "tell me", "tell us", "walk me", "walk us", "talk me",
        "talk about", "give me", "give us", "share a", "describe", "design", "explain", "implement",
        "reverse", "build", "write", "find", "return", "solve", "compare", "discuss", "suppose",
        "imagine", "let s say", "let s design", "i want you to", "i d like you to", "your task is",
        "show me", "show us", "elaborate", "introduce yourself", "code up", "optimize", "given an", "given a",
        "change it so", "change the function", "modify the function", "modify it", "rewrite it", "rewrite the",
        "update the code", "update your code", "update the function", "refactor it", "refactor the code",
        "create a", "create an", "develop a", "develop an", "code a", "code an", "make a function", "make an api"
    ]
    static func isQuestion(_ phrase: String) -> Bool {
        if Mandarin.spoken(phrase) { return Mandarin.asks(phrase) }
        let normalized = phrase.normalized
        if normalized.isEmpty { return false }
        let padded = " " + normalized + " "
        if [" right ", " okay ", " sounds good ", " uh huh "].contains(padded) { return false }
        if phrase.contains("?") || phrase.contains("？") || ["why", "how so", "go on", "why not", "and then", "thoughts", "any feedback", "anything else", "any examples"].contains(normalized) { return true }
        let words = normalized.split(separator: " ")
        guard words.count >= 2 else { return false }
        if ["how are you","who are you","what about you","how about you","and you","is it okay with you","what do you think","does that work for you"].contains(normalized) { return true }
        if ["tell me", "can you", "how would you", "what is", "could you", "i want you to", "given a", "given an", "let s say"].contains(normalized) { return false }
        if unfinished(phrase) && normalized != "why you" { return false }
        if Exercise.isOne(phrase) || asksByOrder(phrase) { return true }
        let head = ["so ", "ok ", "okay ", "now ", "and ", "then ", "please ", "next ", "um ", "all right ", "first ", "actually ", "just ", "but ", "alright ", "well ", "yeah ", "quick question ", "one more thing "]
        // "80,000 tokens" is one number.
        let whole = phrase.lowercased().replacingOccurrences(of:"(?<=\\d),(?=\\d{3})",with:"",options:.regularExpression)
        return whole.components(separatedBy: CharacterSet(charactersIn: ".!:;\n")).contains { sentence in
            let parts = sentence.components(separatedBy: ",").map { part in
                var s = part.normalized + " "
                while let prefix = head.first(where: { s.hasPrefix($0) }) { s.removeFirst(prefix.count) }
                return (text:s.trimmed,joined:s.count <= part.normalized.count)
            }.filter { !$0.text.isEmpty }
            // "It failed twice, so who fixed it." begins anew after "so".
            return parts.indices.contains { i in asks.contains { (parts[i].text + " ").hasPrefix($0 + " ") } &&
                !tells(parts[i].text,after:parts[i].joined ? [] : parts[..<i].map(\.text),before:parts[(i + 1)...].map(\.text)) }
        } || [" can you ", " could you ", " how would you ", " what would you ", " tell me about ", " walk me through ", " i d like you to ", " your task is ", " how did you ", " why did you ", " how do you ", " what did you ", " what do you ", " what happens if ", " would you mind ", " what if we ", " how might you ", " what was your "].contains(where: padded.contains) && !has(padded,welcome)
    }
    /// Typed or screen-read questions name the code itself: allow(client_id, now) or top_endpoints.
    /// A name like that plus an explicit request to write code is a coding question. The verb is
    /// looked for with the names removed, so short_code or write_ahead_log cannot ask for code
    /// by themselves, and a design question that only mentions a field stays a design question.
    static func codeRequest(_ q: String) -> Bool {
        // A single parameter named s is very common in string problems. Require
        // the creation verb right before the name to avoid matching "model(s)".
        if q.range(of:#"(?i)\b(?:write|implement|rewrite)\s+[a-z_]\w*\(s\)"#,options:.regularExpression) != nil { return true }
        let signature = #"[A-Za-z_][A-Za-z0-9_]*\((?!s\))[^()]{0,60}\)"#
        let snake = #"\b[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]+\b"#
        let named = q.range(of:signature,options:.regularExpression) != nil || q.range(of:snake,options:.regularExpression) != nil
        guard named else { return false }
        let rest = q.replacingOccurrences(of:signature,with:" ",options:.regularExpression)
                    .replacingOccurrences(of:snake,with:" ",options:.regularExpression)
        let s = " " + rest.normalized + " "
        return [" write ", " implement ", " rewrite ", " code it ", " code up ", " call it ", " show me the "].contains(where:s.contains)
    }
    /// "Give me a function that reverses a string" is a task as soon as they name a language. "How does a function return two values?",
    /// "How much code have you written?" and "You have a program that runs out of memory" are not.
    private static func codeTask(_ sentence: String) -> Bool {
        let s = " " + Engine.canonical(sentence) + " "
        guard has(s,#" (write|implement|code|solve|debug|function|program|script|method|algorithm) "#) else { return false }
        let asks = #"^ (but |then |also )*((can |could |would |will )?(you )?(explain|tell me|describe|walk me through) how |how (?!(would|do|can|could|should) (you|we|i) (write|implement|code|solve|do) )|what (?!(i|you|we) )|(why|when|where|which|who|do|did|does|have|has|are|is|was|were) |(can|could|would|will|should|might) ((?!(you|we|i) )|(you|we|i) (let|allow|trust) )|(can|could) you (write|code|program)( (in|sql|python|java|javascript|typescript|c|swift|go|rust|code|queries|or|and|by hand|well|yourself|too))+ $)"#
        let tells = #" (i|you|we|they) (have|had|wrote|used|built|run|ran) | (in|inside|from|of) (a|an|one|the|your|my) (\w+ )?(function|program|script|method) "#
        return !has(s,asks) && !has(s,tells)
    }
    static func followUp(_ q: String) -> Bool {
        let s = " " + q.normalized + " "
        return ["learn from ", "you learned", "you learn ", "you take away", "your takeaway", "you choose", "you decide", "you pick", "go deeper", "more about", "what if", "in hindsight", "you change", "how come", "in that case", "why did you", "why not", "approach you", "earlier", "in practice", " that ", " those ", " it ", " this approach ", " this design ", " this solution ", " instead ", " you do next ", " your role ", " the result ", " differently ", " more detail ", " complexity ", " optimize ", " what about ", " trade offs ", " follow up ", " elaborate ", " how so ", " why not "].contains(where:s.contains) || q.normalized == "why"
    }
    /// A question that means nothing without the one before it, such as "Why?" or "How did you test that?".
    static func leansOnContext(_ q: String) -> Bool {
        if ["who are you","what do you do","how are you","why you"].contains(q.normalized) { return false }
        let words = q.normalized.replacingOccurrences(of:"tell me",with:"tell").replacingOccurrences(of:"give me",with:"give").split(separator:" ").map(String.init)
        let pointers:Set<String> = ["it","that","this","them","those","these","there","one","so"]
        let empty = pointers.union("why how what when where who which and or then else but is was are were do does did can could would will you i a an the not mean exactly more tell give about elaborate on explain say again go please further anything any other examples example thoughts really".split(separator:" ").map(String.init))
        return words.last.map(pointers.contains) == true || words.allSatisfy(empty.contains)
    }
    /// "The hardest part of that project" means the one we just talked about. "This role" and "a time that you failed" do not point back.
    static func pointsBack(_ q: String) -> Bool {
        // Neither does "a function that finds the largest number".
        q.normalized.range(of:#"(?<!\b(?:time|situation|case|project|example|something|moment|way|sure) )\b(?:(?<!\b(?:a|an|any|one|some|the) \w{1,20} )that|this|these|those) (?!(?:role|job|position|company|team|internship|opportunity|field|industry|summer|year|you|i|we|the|is|was|are|were|did|does|would)\b)\w+"#,options:.regularExpression) != nil
    }
    /// What a short follow-up asks about the work we are talking about, such as "What was the hardest part?" or "How do you know it works?".
    static func aspect(_ q: String) -> Aspect? { aspects(of:q).first }
    /// All that the question may ask for, the closest first. The next one counts when no answer covers the first.
    static func aspects(of q: String) -> [Aspect] {
        let s = Engine.canonical(q)
        guard s.split(separator:" ").count <= 16 else { return [] }
        let found = aspects.filter { s.range(of:"^(?:" + $0.pattern + ")" + tail,options:.regularExpression) != nil }.map(\.aspect)
        return found.isEmpty ? [quickFact(s)].compactMap { $0 } : found
    }
    /// "How did you do that?" means the last thing I said, and not always the whole project.
    static func meansLast(_ q: String) -> Bool { has(q.normalized,"\\bhow did you (?:do|implement|make|design) (?:it|that|this)\\b") }
    private static let work = "(?:it|that|this|them|(?:that|this|the|your(?: own)?) (?:project|work|tool|system|agent|app|paper|thing|internship|whole thing))"
    private static let tail = "(?: (?:of|in|about|with|for|on) \(work))?(?: (?:for you|then|exactly|overall|though|so far|back then|there|again|now|today|yet|next|first|actually|yourself|by yourself|on your own|alone|personally|next time|if you (?:did|built|started) (?:it|that) again|if you had more time|if you could start (?:over|again)))*$"
    private static let hard = "(?:hardest|most difficult|most challenging|toughest|trickiest|biggest)"
    private static let troubles = "(?:challenges|difficulties|problems|obstacles)"
    /// "right", "is right", "s actually working": how it turned out to be.
    private static let sound = "(?:(?:re|are|were|is|was|s|does|did|actually|really) )*(?:works?|worked|working|right|correct|accurate|reliable|good|good enough|any good)"
    private static let outcome = "how did \(work) (?:go|do|turn out|work out|perform)|what (?:is|are|was|were|s) (?:the|your) (?:(?:main|final|key|overall|end|biggest) )?(?:results?|outcome|impact|findings?)|what (?:is|are|was|were|s) the (?:(?:main|final|key|overall|biggest) )?takeaways?|what (?:impact|effect|difference) did \(work) (?:have|make)|what (?:(?:kind|sort) of )?results did you (?:get|have|see)|what (?:came out of \(work)|happened in the end)|what did (?:you|\(work)) achieve|how well (?:does|did) \(work) (?:work|do|perform)|how (?:good|accurate|reliable) (?:is|was) \(work)|(?:does|did) \(work) (?:actually |really )?(?:work|help)|\(about)(?:results?|outcome|impact)"
    private static let shortcomings = "(?:what (?:are|were) (?:some of )?(?:the |its )?|(?:does|did) \(work) have (?:any )?|are there any )(?:main |biggest |known |current )?(?:limits|limitations|weaknesses|weak points|downsides|drawbacks)|what (?:is|s|was) (?:the |its )?(?:biggest |main )?(?:limit|limitation|weakness|weak point|downside|drawback)"
    /// The first that fits comes first. "What are its limits?" asks for the limits, and what I'd change says something about them too.
    private static let aspects: [(aspect:Aspect,pattern:String)] = [
        (.hardest,"what (?:was|is|s|were|are|(?:has|have|s) been) (?:the |your )?(?:single )?\(hard) (?:technical )?(?:part|parts|thing|things|bit|challenge|challenges|problem|problems)(?: (?:that )?you (?:faced|had|ran into|encountered|solved|had to solve))?|(?:what|which) (?:(?:kinds?|sorts?) of )?\(troubles) did you (?:face|have|run into|hit|encounter)|what (?:were|are) (?:some of )?(?:the|your) (?:main |biggest )?\(troubles)|(?:were|are) there any \(troubles)|what was (?:hard|difficult|challenging|tricky)|which part was (?:the )?\(hard)|did you (?:face|have|run into|hit) any (?:big |major |real )?\(troubles)|(?:tell me|tell us|talk) about (?:a|an|the|one|some)(?: of the)? (?:big |major |real |main |technical |\(hard) )?(?:challenge|difficulty|problem|obstacle|\(troubles)) (?:that )?you (?:faced|had|hit|ran into|encountered)|what gave you (?:the (?:most|biggest) )?trouble|what did you struggle with(?: (?:the )?most)?|where did you (?:get stuck|struggle)(?: (?:the )?most)?|\(about)(?:\(hard) (?:technical )?(?:part|challenge|problem)|\(troubles))"),
        (.limits,"\(shortcomings)|(?:where|when) does \(work) (?:still )?(?:fail|break|break down|struggle|go wrong|not work)|what (?:does|did) (?:it|they) (?:still )?(?:miss|get wrong|struggle with)|what (?:doesn t|does not|can t|cannot|can not) (?:it|that|this|they) (?:do|catch|handle)(?: well)?|what (?:(?:kinds?|sorts?) of )?(?:mistakes|errors) does (?:it|that|this) (?:still )?make|what (?:is|s) (?:still )?missing|\(about)(?:limits|limitations|weaknesses|weak points|downsides|drawbacks)"),
        (.next,"what would you do next|what (?:would be|is|s|are) (?:the |your )?next (?:step|steps)(?: (?:for|with|on) \(work))?|what would (?:the |your )next (?:step|steps) be|what (?:is|s) next (?:for|with|on) \(work)|(?:what|where) would you (?:do|go|take \(work)) (?:next|from here|with more time)|\(about)next steps?"),
        (.redo,"(?:(?:looking back|in hindsight|if you (?:could |had to |were to )?(?:do|did|build|built|start|started)(?: \(work))?(?: (?:again|over|over again|from scratch|today|now))+) )?(?:what would you (?:do differently|do different|have done differently|do better|change|improve|do next|fix)(?: \(work))?|would you (?:do|have done) (?:it|that|this|anything|something|things) (?:differently|different)|would you (?:change|improve) (?:anything|something))|is there (?:anything|something) you (?:would|d) (?:change|improve|fix|do differently|do better)|how would you improve \(work)|what (?:could|would) (?:be better|be improved|make it better)|(?:do you have )?any regrets|\(shortcomings)"),
        (.result,"\(outcome)|\(about)(?:results?|outcome|impact)"),
        (.metric,"(?:how (?:do|did|can|could|would) you (?:know|be (?:so )?sure|make sure|check|verify|prove|tell)|how (?:sure|certain) are you) (?:that |if |whether )*(?:they|\(work)) \(sound)|how (?:do|did|would) you (?:test|measure|evaluate|verify|validate|check) \(work)|how did you measure (?:the )?(?:results?|performance|quality|accuracy)|\(outcome)"),
        (.role,"(?!.* (?:next|first)$)(?:what (?:was|is|s) your (?:own |exact |specific )?(?:role|part|contribution|responsibility)|(?:which|what) parts? did you (?:do|build|write|own|work on)|(?:which|what) parts? (?:was|were|is|are) (?:yours|your work)|what (?:exactly )?did you (?:actually |personally |really )?(?:do|build|write|own)|what (?:were|are) you responsible for|how much of \(work) (?:did you (?:do|build|write)|(?:was|is) (?:you|yours|your (?:own )?work))|did you (?:build|do|write|make) (?:all of |the whole )?(?:everything|\(work))|was (?:it|that|this) your (?:own )?(?:project|idea)|who (?:wrote|built|made) \(work)|(?:what about |tell (?:me|us) (?:more )?about )?your (?:own )?(?:role|part|contribution))"),
        (.team,"(?:did you work|were you) (?:alone|on your own|by yourself)|who (?:else )?(?:did you work with|worked on \(work)|was on the team)|who did what|how (?:big|large) was (?:the|your) team|how many (?:people|of you) (?:(?:were|worked) (?:on|in) (?:the team|\(work))|were (?:there|involved))|was (?:it|that|this) a (?:team|group|solo) (?:project|effort)|how (?:did you (?:split|divide|share)(?: up)? the (?:work|tasks)|was the work (?:split|divided|shared))(?: up)?|\(about)team"),
        (.status,"(?:is|was) (?:it|that|this) (?:still |ever |actually |already )*(?:live|in production|in use|used in production|being used|used|running|finished|done)|(?:does|is) any(?:one|body) (?:use|using) \(work)|do (?:people|real people|real users|customers) (?:actually |really )?use \(work)|are (?:people|real people|real users|customers) (?:actually |really |still )*using \(work)|who uses \(work)|did (?:it|that|this) (?:ever |actually )*(?:ship|go live|go into production|get used|make it (?:in)?to production)|where (?:is|s) \(work) (?:now|today)|what (?:is|s) (?:the |its )?(?:current )?status"),
        (.why,"(?!.* (?:yourself|on your own|alone)$)(?:why did you (?:build|make|do|start|create|write) \(work)|what made you (?:build|make|do|start|create|write) \(work)|where did the idea come from|how did you (?:come up with|get) (?:the|that|this) idea|how did you come up with \(work)|what was (?:the|your) motivation(?: behind \(work))?|what (?:motivated|inspired) you(?: to (?:build|make|do|start|create|write) \(work))?|why this project)"),
        (.how,"how (?:does|did) \(work) (?:actually )?work|how did you (?:build|make|do|implement|design) \(work)|how (?:is|was) \(work) (?:built|structured|designed|implemented|organized|set up)|what (?:is|s|was) the architecture(?: like)?|what does the (?:architecture|design|pipeline) look like|\(about)(?:architecture|design|implementation)|what happens (?:behind the scenes|under the hood|internally)|(?:can you |could you )?(?:explain|show me|walk me through|tell me) how \(work) works"),
        (.failure,"what went wrong|did anything (?:go wrong|break|fail)|what (?:broke|failed)|what (?:didn t|did not) work(?: well| out)?|what (?:did|does) (?:it|they) (?:miss|get wrong)"),
        (.metric,"(?:what|which) metrics?(?: (?:did|do) you use)?|\(about)(?:accuracy|metrics?|evaluation|validation|tests?|testing)(?: (?:part|side|bit))?")
    ]
    /// "What about the cost?" or, after "and" has been taken off, just "the cost?"
    private static let about = "(?:(?:(?:what|how) about|tell (?:me|us) (?:more |a (?:bit|little) (?:more )?)?about) (?:the |your |its )?|the |your )"
    /// The tools, the data, how long it took: a short question asks for one of these when it has a word of it and nothing else that matters.
    /// "What data did you use?" does. "Is the data clean?", "Which model would you use?", "What is a database?" and "Which databases have you used?" do not.
    private static let elsewhere = [
        // Me and the job: when I am free, what I earn, how much I work, what I know about them.
        "^(?:are|were) you (?!using)", "\\bpa(?:y|ys|id) (?:you|me)\\b|\\byou (?:get )?paid\\b|^(?:is|was) (?:it|that|this) paid", "\\bdo you work$|^how much time do you have|\\bbeen here$|\\byou got$|\\bdo we have$", "\\babout (?:us|me)$",
        "^how long (?:will|would|does|do|could) (?:you|it take you|that take you|this take you)\\b", "^how (?:fast|quick|quickly) (?:did|do|were|are|can|could|would|will) (?:you|we|they)\\b",
        "^what (?:would|will|do|did|can|could) you (?:learn here|teach)", "\\b(?:work|worked) with (?:\\w+ )?(?:customers?|users?|people)$",
        // A repeat, or something they send me.
        "^(?:can|could|may) (?:i|we) (?:send|share)\\b", "^(?:can|could) (?:i|we|you) .* again$", "\\b(?:what|how) you see\\b",
        // What the system does, not what I used, learned or spent.
        "^what (?:does|did|has|had|can|will) (?:it|that|this|they)\\b.*\\blearn", "^how long did (?:it|that) take to (?:run|load|train|answer|start)$", "^(?:does|did|is|was|where|what does|what did) .*\\bmodels? (?!(?:in|behind|inside|part|used|involved|anywhere|at all|here|too)\\b|do$)\\w+", "^where (?:is|was|does|did) the model\\b", "^did you (?:build|make|write) the model\\b",
        "\\bdata (?:does|did|do) (?:it|you|they|the app) collect$", "^where (?:does|did|do) (?:the |your |all the )?data go$", "\\bdo with (?:the |that |your |all the )?data$", "\\btools did you (?:build|make|write)\\b",
        // More data or people would be a chance here, not a load.
        "\\b(?:do with|get|got|find) (?:\\w+ ){0,2}?more\\b", "\\bif (?:you|we) (?:had|have|got) (?:\\w+ ){0,2}?more (?:data|people)$"
    ].joined(separator:"|")
    private static func quickFact(_ s: String) -> Aspect? {
        let general = "^what (?:(?:is|s|are) (?!the |your |it |that |this )|made |makes |caused )|have you (?:ever )?(?:used|tried|worked with)|do we have"
        guard s.range(of:general,options:.regularExpression) == nil, s.range(of:elsewhere,options:.regularExpression) == nil else { return nil }
        return quickFacts.first { fact in
            guard s.range(of:"^(?:" + fact.opening + ")\\b",options:.regularExpression) != nil else { return false }
            let rest = s.replacingOccurrences(of:"\\b(?:" + fact.words + ")\\b",with:" ",options:.regularExpression)
            return rest != s && rest.split(separator:" ").allSatisfy { plain.contains($0) || fact.also.contains($0) }
        }?.aspect
    }
    private static let plain = Set<Substring>("""
        a an the of in on at for to from with by about behind out there here this that these those it its they them you your i me we us is are was were be been did do does done
        have has had s t isn wasn and or so far now today currently then again just really actually exactly roughly approximately around total overall end what which who where when
        how much many any some all one each every single per kind sort type part whole project thing system tool app product agent paper study internship work worked working
        use used using run running runs take took get got build built make made write wrote choose chose pick picked go went try tried involved
        """.split { $0.isWhitespace })
    private static let quickFacts: [(aspect:Aspect,opening:String,words:String,also:Set<Substring>)] = [
        (.code,"did|was|is|how much|who wrote",#"ai generated|(?:by|from|with|did|much) (?:an )?ai(?: tools?)?|ai(?: tools?)? to|code yourself|code (?:is )?yours|(?:all )?the code yourself|(?:that|this|the|it) (?:code )?yourself|who wrote the code"#,["code","written","generate","help","helped"]),
        (.demo,"(?:can|could|may) (?:i|we)|(?:can|could|would) you (?:show|share|send)|is|are|do you have|where can|(?:what|how) about","demo|link|video|website|(?:publicly )?available|public|open sourced?|on github|online|see|find|try|look|show|share|play|read",["can","could","may","would","live","code","repo","repository","take","send"]),
        (.learned,"what|did you learn (?:anything|something)|any","learn(?:ed|t)?|lessons?|takeaways?|take away|teach|taught",["biggest","main","key","most","important","anything","something","new","doing","would","say"]),
        (.scale,"how (?:well )?(?:does|would|could|can|will|did)|does|would|could|can|will|what (?:if|happens|would|breaks|fails)|(?:what|how) about","scal(?:e|es|ing|ability)(?: up)?|(?:breaks?|fails?) first|(?:(?:ten|twenty|a hundred|a thousand|\\d+) times (?:more|as much|as many|the)|(?:many |far |much )?more|a million|millions of|a thousand|thousands of|a lot (?:more|of)) (?:users|people|data|traffic|load|products|requests|customers|rows|documents)",["well","would","could","can","will","if","happens","happen","handle"]),
        (.time,"how long (?:did|was|were|have)|how many (?:hours|days|weeks|months|years)|how much time|when (?:did|was|were)","how long|how many (?:hours|days|weeks|months|years)|how much time|when",["spend","spent","put","into","start","started","begin","finish","finished","complete","develop"]),
        (.speed,"how|what|is|was","how (?:fast|slow|quick|quickly)|latency(?: like)?|delay|response times?|speed|fast(?: enough)?|slow|quick|how long (?:does|will|would)(?!.* (?:build|make|write)\\b)|how long do (?:i|people|users) (?:have to )?wait",["answer","respond","response","request","query","call","reply","finish","result","enough"]),
        (.cost,"how much|how expensive|what|is|was|isn t|the|your","costs?|expensive|cheap|price|spend|spent|pay|paid",["would","month","day","money","request","query","call","answer","user"]),
        (.users,"who|how many|do|did|does|has|(?:what|how) about|what kind|the|your","who (?:is|was|s|are|were) (?:it|that|this|the \\w+) (?:\\w+ )?for|who (?:used|uses|would use|will use|(?:is|are|was|were) using)|users?|customers?|audience|people (?:use|used|using|(?:are|were) using)|any(?:one|body) (?:ever |actually |really )*used?",["ever"]),
        (.storage,"what|which|where|how about|the|your","databases?|db|where (?:do|did) you (?:store|keep|save)|stored|storage|where (?:does|do|did) (?:the |your |all the )?data (?:live|sit)",["data","results"]),
        (.data,"what|which|where|how (?:much|many|big|large)|how did you (?:get|collect)|how about|is|was|the|your","data ?sets?|data|records|samples|train(?:ed)? (?:it |the model )?on|test(?:ed)? (?:it |the model )?on",["come","came","look","like","big","large","real","synthetic","fake","public","collect"]),
        (.ai,"did|does|is|was|were|are|where|what does|which part","(?:large )?language models?|llms?|ai|machine learning|models?",["come","comes"]),
        (.model,"what|which|how about|the|your","models?|llms?",["language","ai","base","machine","learning"]),
        (.stack,"what|which|did you use any|how about|the|your","(?:tech |technology |technical )?stack|technolog(?:y|ies)|tech|frameworks?|librar(?:y|ies)|languages?|tools(?! (?:do|does|did) (?:it|they|this|that|the|your))|what (?:is|was|s) (?:it|that|this) (?:built|written|made) (?:with|in)|what did you (?:use to (?:build|write|make)(?: it| that| this)?|(?:build|write|make) (?:it|that|this) (?:with|in))",["programming","written"])
    ]
    /// The things said in one breath: every sentence, and a second question after "and".
    static func parts(_ q: String) -> [String] {
        q.sentences.flatMap { sentence in
            sentence.replacingOccurrences(of:#",? and (?=(?:what|how|why|when|where|who|which|did|do|does|are|can|could|would|tell me) )"#,with:"\n",options:[.regularExpression,.caseInsensitive])
                .components(separatedBy:"\n").map(\.trimmed).filter { !$0.isEmpty }
        }
    }
    /// "Great, thanks for sharing that." or "Hi Alex, nice to meet you." asks nothing and changes nothing.
    static func courtesy(_ q: String) -> Bool {
        let words = q.normalized.split(separator:" ").map(String.init)
        if let first = words.first, ["hi","hello","hey"].contains(first), words.count <= 10 { return true }
        return !words.isEmpty && words.allSatisfy(polite.contains)
    }
    private static let polite = Set("thanks thank you for that s sharing the explanation answer great good nice interesting okay ok i see got it makes sense sounds perfect wonderful awesome alright all right cool very really so much joining today to know meet hear fair enough sure yes yeah no problem next question let us move on moving now then my one more last um uh well helpful clear understood excellent fantastic love this is was a".split(separator:" ").map(String.init))
    /// "Hi, thanks for joining. Can you hear me okay?" asks about the call and "How are you?" about my day. What to say to that.
    static func smallAnswer(_ text: String,at now: Date = Date(),in zone: TimeZone = .current) -> String? {
        let asked = text.sentences.map { sentence in
            sentence.normalized.replacingOccurrences(of:#"^(?:hi|hello|hey|good (?:morning|afternoon|evening))\b(?: there\b| (?!how\b|can\b|could\b|do\b|are\b|is\b|nice\b|thanks?\b|it\b|what\b)\w+(?= (?:how|can|could)\b))?"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:#"^ ?(?:(?:so|and|okay|ok|great|good|well|sorry|first|first of all) )*"#,with:"",options:.regularExpression)
        }.filter { !$0.isEmpty && !courtesy($0) }
        guard asked.count == 1, let s = asked.first else { return nil }
        if has(s,#"^(?:can|could|do) you hear me(?: (?:now|okay|ok|well|clearly|fine|all right|alright|properly))*$|^(?:am i|is (?:my|the) (?:audio|sound|voice)) (?:clear|okay|ok|coming through|working|fine|good)(?: (?:for you|now|okay|on your end))*$"#) {
            return "I can hear you. Can you hear me clearly too?"
        }
        if has(s,#"^how are you(?: doing)?(?: today| this \w+| so far)?$|^how s (?:it going|everything)(?: today)?$"#) { return "Thanks for asking! How’s your day going?" }
        if has(s,#"^how (?:s|is|was|has) your (?:day|week|morning|afternoon|evening|weekend)(?: been)?(?: going)?(?: so far)?$"#) { return "It’s going well, thanks. How about yours?" }
        if has(s,#"^how (?:have you been|are things(?: going)?|are you feeling)(?: today| lately| so far)?$"#) { return "I’ve been well, thanks. How about you?" }
        if has(s,#"^(?:are you )?(?:all )?ready(?: to (?:start|begin|go|get started|dive in))?$|^(?:shall|should|can|may) we (?:start|begin|get started|get going|dive in)(?: now)?$|^is (?:now|this|it)(?: still)? a good time(?: (?:for you|to (?:talk|start|chat)))?$|^does this time (?:still )?work for you$"#) {
            return "Yes, I’m ready whenever you are."
        }
        // About the call. Whether I can see their screen is for me to tell.
        let please = "^(?:can|could|would) you (?:please |just |maybe |mind )*", bit = "(?: a (?:little )?bit| a little)?", end = "(?: (?:please|for (?:me|us)|now))*$"
        if has(s,please + "(?:speak|talk)(?:ing)?\(bit) (?:louder|up)\(bit)" + end) { return "Sure. Is this better?" }
        if has(s,please + "(?:(?:speak|talk|go)(?:ing)?\(bit) (?:slower|more slowly)|slow(?:ing)? down)\(bit)" + end) { return "Of course, I’ll slow down." }
        if has(s,please + "(?:shar(?:e|ing) your screen|turn(?:ing)? (?:on your (?:camera|video)|your (?:camera|video) on))" + end) { return "Sure, give me a second." }
        let city = zone.identifier.components(separatedBy:"/").last.map { $0.replacingOccurrences(of:"_",with:" ").normalized } ?? "there", here = "(?: (?:over )?there| for you| where you are| on your (?:end|side)| in \(NSRegularExpression.escapedPattern(for:city)))"
        if has(s,"^(?:and )?what (?:time is it|s the time|is the time)(?: (?:right )?now)?\(here)(?: (?:right )?now)?$|^is it (?:very |quite |pretty )?(?:late|early|morning|evening|night)(?: already)?\(here)$") { return "It’s about \(clock(now,in:zone)) here." }
        return nil
    }
    /// The model has no clock and would have to guess.
    private static func clock(_ now: Date,in zone: TimeZone) -> String {
        var calendar = Calendar(identifier:.gregorian); calendar.timeZone = zone
        let hour = calendar.component(.hour,from:now.addingTimeInterval(1800))
        return "\((hour + 11) % 12 + 1) " + (hour < 5 || hour > 20 ? "at night" : hour < 12 ? "in the morning" : hour < 17 ? "in the afternoon" : "in the evening")
    }
    /// Asked about something that already happened, so it means my work and not the idea we just talked about.
    static func asksWhatIDid(_ q: String) -> Bool {
        q.normalized.range(of:"\\b(?:did|was|were|do differently|done differently)\\b",options:.regularExpression) != nil
    }
    /// "How did you test it?" means my project after a description as well. "What would you do differently?" and "What was the cause?" may not.
    static func asksWhatHappened(_ q: String) -> Bool {
        has(q.normalized,"\\b(?:did|was|were)\\b") && !has(q.normalized,"\\b(?:did|was|were) (?:they|he|she|we|that|this|those|these)\\b|\\bdid it (?:work|happen|help|fail|break|stop)\\b") && !has(q.normalized,"\\b(?:was|were) (?:the |its |their )?(?:\\w+ )?(?:problem|cause|reason|issue|matter|wrong|bug|fault|going on|happening|broken|missing)\\b")
    }
    /// "Where would you start?" and "What would you check first?" don't say with what. After a description they mean that.
    static func openEnded(_ q: String) -> Bool {
        q.normalized.range(of:"^(?:(?:so|and|okay|well|now|then) )*(?:(?:what|where|how|who) (?:would|should|could|might|can) (?:you|we|i) (?!bring\\b|like\\b)\\w+|what do (?:you|we|i) (?:do|check|try|ask|measure|need|say|suspect|suggest|expect|change|look)|where do (?:you|we|i) (?:start|begin|look))(?: (?:first|next|then|now|at|about|for|with|to))*$",options:.regularExpression) != nil
    }
    /// "Is that a problem?" or "How would you handle that?" after a statement asks about the statement.
    static func asksWhatIThink(_ q: String) -> Bool {
        q.normalized.range(of:"^(?:is|would|will) (?:that|this|it) (?:be )?(?:a problem|an issue|a concern|okay|ok|fine|all right|alright|right|true|correct)(?: (?:with|for) you)?$|^how (?:would|will|do|did) you (?:handle|deal with|feel about|approach|manage|make up for|get around|address) (?:that|this|it)$|^what (?:do|would) you (?:think|say)(?: (?:about|to) (?:that|this|it))?$|^(?:any )?thoughts$",options:.regularExpression) != nil
    }
    static func switchesTopic(_ q: String) -> Bool {
        if Mandarin.spoken(q) { return Mandarin.switchesTopic(q) }
        // "Before we move on, one more thing." stays with it.
        let s = (" " + q.normalized + " ").replacingOccurrences(of:"before (?:we|you|i) move on",with:"",options:.regularExpression)
        return [" new topic ", " different topic ", " switch to ", " move on ", " next question ",
                " new question ", " another problem ", " new problem ", " start over "].contains(where:s.contains)
    }
    private static func withoutLead(_ q: String) -> String {
        var s = q.normalized + " "
        let lead = ["so ","ok ","okay ","now ","and ","then ","please ","next ","um ","all right ","alright ","great ","also ",
                    "can you ","could you ","i want you to ","i d like you to ","let s "]
        while let prefix = lead.first(where:s.hasPrefix) { s.removeFirst(prefix.count) }
        return s
    }
    /// "Implement an LRU cache" or "Given the head of a list" opens a new problem, even when it later says "the function".
    static func newProblem(_ q: String) -> Bool {
        let s = " " + withoutLead(q)
        guard ![" your code "," your solution "," your function "," your class "," same problem "," same solution "," instead of "].contains(where:s.contains) else { return false }
        if s.range(of:#"^ (write|implement|create|build|code|solve) (me )?(a|an) (?!(second|third|similar|separate) )(?!((couple|few|set|bunch|suite|number) (of )?)?(\w+ )?(unit )?(test|tests|version|variant|helper|solution) )"#,options:.regularExpression) != nil { return true }
        // "Given the array is already sorted, how would you optimize it?" is about the code on screen.
        return ![" optimize it "," optimize the "," rewrite it "," change the code "," update the code "," modify the code "].contains(where:s.contains) &&
            s.range(of:#"^ given (a|an|two|some|n|the (head|root|following)) "#,options:.regularExpression) != nil
    }
    private static let codeQuality = "faster|iterative|recursive|generic|in place|linear|constant|thread safe|async|asynchronous|concurrent|parallel|efficient|readable|cleaner|simpler|stable|lazy|robust|immutable|configurable|testable|work (for|with|on|when|if)|handle|support|return|accept|use|expire"
    private static let codeMeans = "(without|using|recursively|iteratively|in place|in one pass|in (a )?single pass|in (constant|linear|log|logarithmic|o) |in (python|java|javascript|typescript|go|golang|rust|c|swift|kotlin|scala|ruby|sql) |with (\\w+ ){0,3}(heap|stack|queue|hash|map|set|pointer|pointers|loop|trie|dictionary|array|window|recursion|generator|memory|space) )"
    private static let codeCases = "duplicate|duplicates|negative|negatives|empty|null|none|nil|zero|zeros|case|cases|input|inputs|overflow|unicode|concurrent|concurrency|ties|cycles|strings|numbers|values|errors|whitespace|spaces|punctuation|uppercase|failures|collisions|keys|requests|nodes|characters|ranges|timeouts|retries|bursts|updates|deletes|floats|integers"
    /// Plans and small talk use the same verbs: "Let's change it to Friday", "Let's do that in the last five minutes".
    private static func smallTalk(_ s: String) -> Bool {
        s.range(of:#" (monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|tonight|meeting|schedule|calendar|slides?|code review|change of plans) | (last|next|first|few|another|remaining|\d+|two|five|ten|fifteen|twenty|thirty) (\w+ )?minutes "#,options:.regularExpression) != nil
    }
    /// A spoken request to change the code just written, such as "Now do it without recursion".
    static func spokenChange(_ q: String) -> Bool {
        guard !switchesTopic(q), !newProblem(q) else { return false }
        let s = withoutLead(q)
        guard !smallTalk(" " + s) else { return false }
        return [#"^make it ((much|a lot|even|more|a bit|a little|fully|also) )?(\#(codeQuality)) "#,
                #"^(do it|do that) (\w+ly )?\#(codeMeans)"#,
                #"^handle (?!(it|that|this) )(\w+ ){0,4}(\#(codeCases)) "#].contains { s.range(of:$0,options:.regularExpression) != nil } ||
            (s.range(of:#"^(change|modify|rewrite|refactor|optimize|update) (it|this|the|your) "#,options:.regularExpression) != nil && codeChange(q))
    }
    /// Shared by the classifier, transcript trigger and prompt builder.
    static func codeChange(_ q: String) -> Bool {
        if Mandarin.spoken(q) { return Mandarin.changes(q) }
        let s = " " + q.normalized + " "
        guard !switchesTopic(q), !newProblem(q) else { return false }
        return [" change it ", " rewrite it ", " modify it ", " optimize it ", " update it ", " refactor it ",
                " change the code ", " update the code ", " modify the code ", " update your code ",
                " rewrite the function ", " the function ", " your function ", " the class ", " your class ",
                " your code ", " the code ", " your solution ", " same solution ", " same problem ",
                " previous solution ", " make it faster ", " make it iterative ", " do it without ", " handle duplicates ",
                " do it in ", " do that in ", " without recursion ", " in place instead ",
                " the updated code ", " the constructor "].contains(where:s.contains)
    }
    static func continuesCode(_ q: String) -> Bool {
        if Mandarin.spoken(q) { return Mandarin.angle(q,after:.coding) != nil || Mandarin.changes(q) || Mandarin.explains(q) }
        guard !switchesTopic(q), !newProblem(q) else { return false }
        let s = " " + q.normalized + " "
        if changes(q) || angle(q,after:.coding) != nil { return true }
        if [" given a ", " given an ", " given two ", " write a function ", " write a python ",
            " implement a ", " solve a "].contains(where:s.contains) { return false }
        let normalized = q.normalized
        return followUp(q) || ["now ", "instead ", "add a ", "add support ", "change ", "modify ", "two changes ", "two follow ups "].contains(where:normalized.hasPrefix)
    }
    static func explainCode(_ q: String) -> Bool {
        if Mandarin.spoken(q) { return Mandarin.explains(q) }
        let s = " " + q.normalized + " "
        guard ![" write ", " rewrite ", " change ", " modify ", " optimize ", " implement ", " update ", " fix "].contains(where:s.contains) else { return false }
        return [" complexity ", " explain ", " walk me through ", " why ", " how does ", " how would you test ",
                " edge cases ", " trade offs ", " how much memory "].contains(where:s.contains)
    }
    /// "A heap?", "And the cost?", "What about scale?" or "So rules, not a model?" picks up what was just said.
    static func aside(_ q: String) -> Bool {
        let s = Engine.canonical(q)
        if s.range(of:"^(?:what about|how about|do you mean|you mean|like|or) ",options:.regularExpression) != nil { return true }
        return s.split(separator:" ").count < 7 && !asks.contains { s.hasPrefix($0 + " ") } && !personalIntro(q)
    }
    static func personalIntro(_ q: String) -> Bool {
        // "Introduce yourself in one or two minutes, please."
        let s = q.normalized.replacingOccurrences(of:"(?: (?:please|first|to (?:start|begin)(?: with)?|(?:in|for|within) (?:about |just |under |maybe |around )?(?:a|one|two|three|\\d+|a (?:few|couple(?: of)?))(?: (?:or|to) (?:two|three|so|\\d+))? (?:minutes?|sentences?|words)(?: or (?:so|two))?))+$",with:"",options:.regularExpression)
        // However long the lead-in is, this is what the sentence asks for in the end.
        if ["tell me about yourself","tell us about yourself","a bit about yourself","a little about yourself","a little bit about yourself",
            "introduce yourself","walk me through your background","walk me through your resume","tell me about your background"].contains(where:s.hasSuffix) { return true }
        // "... and what you've been working on" is something every introduction says anyway.
        if Engine.plain(q).range(of:"\\b(?:about|introduce) yourself(?: (?:and |maybe |also )*(?:" + inIntro + "))+$",options:.regularExpression) != nil { return true }
        // "A project on your resume" asks about the project, not about me. "What's on your resume" does ask about me.
        if [" on"," in"," from"," at"].contains(where:{ s.hasSuffix($0 + " your resume") || s.hasSuffix($0 + " your background") }),
           s.range(of:#"\b(what s|what is|everything|(the|your) (experience|highlights)) (on|in|from|at) your (resume|background)$"#,options:.regularExpression) == nil { return false }
        // Neither does a question that compares my background with something.
        if (" " + s).range(of:#" (fit|fits|match|matches|differ|differs|change|changed|relevant|relate|relates|suit|suits|prepare|prepares|prepared) "#,options:.regularExpression) != nil { return false }
        if ["tell me about yourself","tell us about yourself","a bit about yourself","a little about yourself",
            "a little bit about yourself","introduce yourself","introducing yourself","introduction of yourself","who are you","who you are and what you do","your background",
            "your resume","yourself briefly","yourself to the team","yourself to the group","yourself to us"].contains(where:s.hasSuffix) { return true }
        let endings = [" introduction"," intro"," self introduction"," introduction about yourself"," introductions"]
        guard endings.contains(where:s.hasSuffix) || ["self introduction","your introduction"].contains(s) else { return false }
        return ["brief","quick","short","personal","self introduction","your introduction","start with","give me an introduction","give us an introduction"].contains(where:s.contains)
    }
    private static let inIntro = "(?:what|where) (?:you (?:have been|are|were)|have you been|are you|were you)(?: currently| now)? (?:working on|doing|up to|studying|building|at)(?: (?:lately|recently|now|right now|these days|at the moment|so far|at school|at university))?" +
        "|where you are (?:now|right now|today|in your (?:studies|degree))|what (?:brings|brought) you (?:here|to us)|what you (?:study|do|have done|have built|like)(?: so far)?|(?:your|the) (?:background|studies|experience|path|journey)(?: so far)?|how you got (?:here|to where you are(?: now| today)?)"
    /// "... and why you want to work here" asks the same as "Why do you want to work here?", "how you tested it" the same as "How did you test it?"
    /// and "what the hardest part was" the same as "What was the hardest part?"
    static func direct(_ part: String) -> String {
        let plain = Engine.plain(part)
        // "If you could change one thing, what would it be?" and "How come it was slow?" are questions as they are, and "When it fails, we restart it." is none.
        guard !has(plain,asksLater), !has(plain,"^how come "), !part.contains(",") || !has(plain,"^(?:when|where|if|whether) ") else { return part }
        let s = plain.replacingOccurrences(of:"^(?:whether|if) you (have|are|were|had|would|can|could|did|do|will) ",with:"$1 you ",options:.regularExpression)
        guard s == plain else { return s }
        let turned = s.replacingOccurrences(of:"^(what|who|where|why|when|how|(?:how|which) (?!(?:of|do|does|did|is|are|was|were|has|have|had|can|could|will|would|should) )\\w+) ((?:the|your|our|my|a|an|this|that)(?: (?!(?:do|does|did|has|have|had|needs?|wants?|says?|said|sees?|loves?|likes?|uses?|used|means?|makes?|works|adds|writes|awaits|matches|confirms|what|how|why|who|which|that|when|where) )\\w+){1,5}?) (is|was|are|were)( .+)?$",with:"$1 $3 $2$4",options:.regularExpression)
            .replacingOccurrences(of:"^(what|why|when|where|how|how (?:long|much|well|often|fast|big|many)) (it|this|that|they) (is|was|are|were)( .+)?$",with:"$1 $3 $2$4",options:.regularExpression)
        guard turned == s else { return turned }
        let words = s.split(separator:" ").map(String.init)
        // "What you did there is great." says something.
        if words.first == "what", let verb = words.dropFirst(3).firstIndex(where:{ ["is","was","are","were"].contains($0) }),
           !words[2..<verb].contains(where:{ ["when","if","while","because","after","before","once","where","that","which","who","how","why","until"].contains($0) }) { return part }
        // "How long it took" and "how it works" have their verb right after "it".
        if let it = words.firstIndex(where:{ ["it","this","that","they"].contains($0) }), (1...2).contains(it), it < words.count - 1, ["why","what","how","where","when"].contains(words[0]), it == 1 || words[0] == "how" {
            let verb = words[it + 1], base = past[verb] ?? itsPast[verb]
            if let base { return (words[..<it] + ["did",words[it],base] + words[(it + 2)...]).joined(separator:" ") }
            if itsPresent.contains(verb) { return (words[..<it] + ["does",words[it],String(verb.dropLast(["does","goes"].contains(verb) ? 2 : 1))] + words[(it + 2)...]).joined(separator:" ") }
        }
        guard let first = words.first, ["why","what","how","where","when","which","who"].contains(first), let you = words.firstIndex(of:"you"), you > 0, you < words.count - 1 else { return part }
        // "Which part of it you built" has a few words in between, while "what makes you different" is a question already.
        let between = words[1..<you]
        guard between.isEmpty || between.count < 6 && !["why","where","when","who"].contains(first) && !between.contains(where:{ helpers.contains($0) || past[$0] != nil || other.contains($0) }) else { return part }
        let before = Array(words[..<you]), verb = words[you + 1], after = Array(words[(you + 2)...])
        if helpers.contains(verb) { return (before + [verb,"you"] + after).joined(separator:" ") }
        if let base = past[verb] { return (before + ["did","you",base] + after).joined(separator:" ") }
        return present.contains(verb) ? (before + ["do","you",verb] + after).joined(separator:" ") : part
    }
    /// "When you test something, what do you look for?" asks in its second half.
    private static let asksLater = "^\\w+ .*(?<!and )(?<!or )\\b(?:(?:what|how|which)(?: (?!(?:it|you|i|we|they|that|this|the|a|an|your|my|our) )\\w+)?|why|where|when|who) (?:do|does|did|is|are|was|were|have|has|had|can|could|will|would|should) (?:you|i|we|they|it|that|this|the|a|an|your|my|our|there|people|somebody|someone)\\b"
    private static let helpers: Set<String> = ["are","were","have","had","would","can","could","will","should"]
    private static let other = Set("might must may shall d s re ll come the a an this that your our is was has do does did makes brings drives gets motivates motivated interests interested leads keeps helps helped inspires inspired attracts attracted happens happened goes comes changes changed matters means says shows works needs takes looks breaks fails after before while since until once as if when about like to for with than and or but because".split(separator:" ").map(String.init))
    private static let past: [String:String] = {
        let irregular = "built build made make chose choose got get came come found find wrote write did do dealt deal went go ran run kept keep split split set set debugged debug planned plan verified verify tried try led lead took take spent spend gave give told tell left leave saw see thought think knew know grew grow taught teach brought bring held hold said say met meet felt feel".split(separator:" ").map(String.init)
        var all = Dictionary(uniqueKeysWithValues:stride(from:0,to:irregular.count,by:2).map { (irregular[$0],irregular[$0 + 1]) })
        for verb in "test design pick implement train check learn start approach fix work end collect label add need want turn convert deploy monitor review present detect select".split(separator:" ").map(String.init) { all[verb + "ed"] = verb }
        for verb in "measure decide handle solve evaluate validate use improve organize compare manage store reduce change scale tune prioritize combine structure cache optimize choose remove move save".split(separator:" ").map(String.init) { all[verb + "d"] = verb }
        return all
    }()
    private static let itsPast = ["cost":"cost","broke":"break","failed":"fail","helped":"help","happened":"happen","looked":"look","mattered":"matter","meant":"mean","became":"become"]
    private static let itsPresent: Set<String> = ["works","does","takes","costs","matters","means","looks","runs","fails","helps","breaks","happens","comes","goes","needs"]
    private static let present = Set(past.filter { $0.key != $0.value }.values).union(["want","like","think","know","use","need","love","prefer","see","deal","learn","stay","care","enjoy","mean","debug","define","hope"])
    /// Only right after a request for an introduction, which covers it.
    static func partOfIntro(_ q: String) -> Bool {
        Engine.plain(q).range(of:"^(?:(?:maybe|also|just|tell me|a bit|a little|a little bit|something|about) )*(?:" + inIntro + ")$",options:.regularExpression) != nil
    }
    /// `raw` is the question before canonical cleanup, which keeps brackets and underscores.
    static func classify(_ q: String, raw: String? = nil, prior: Kind? = nil) -> Kind {
        if Mandarin.spoken(raw ?? q) { return Mandarin.kind(raw ?? q,prior:prior) }
        if personalIntro(q) { return .behavioral }
        // About the code or the design we are on, whatever words it uses.
        if let prior, prior == .coding || prior == .design, angle(raw ?? q,after:prior) != nil { return prior }
        let s = " " + q.normalized + " "
        func has(_ terms: [String]) -> Bool { terms.contains(where: s.contains) }
        if has([" what did you learn ", " what have you learned ", " what was your takeaway ", " what would you do differently "]) { return .behavioral }
        // "Did you write the code yourself?" is about me, "Can you write something that counts them?" is a task.
        if SpeechRules.has(s,#" (did|have|has|who) (you |they |else )?(really |actually |ever |all )?(write|wrote|written|code|coded) (the|this|that|all|any|these|your|it|most) |(?<! how) (do|did|have) you (\w+ ){0,2}(write(?! down)|written|code|coded|program|programmed) "#) { return .behavioral }
        if has(["a time you", "decision you made", "choice you made", "your favorite project", "your proudest", "about a project", "you built", "you had to", "you managed", "a time that you", "tell me about yourself","introduce yourself","your background","your resume","tell me about a time","tell us about a time","a situation where","time when you", "you ve worked","you worked on","your experience","describe a time","your biggest","your greatest","are you interested","why do you want","why this","why should we hire","have you ever","your strengths","your weaknesses","a project you","an example of when","a disagreement","your last","you re proud","your career","your most","you faced","your team","your contribution","what did you do","how did you","a time that","you have worked", "your role", "the most challenging","your responsibilities", "why did you leave"]) { return .behavioral }
        if largeBuild(raw ?? q) { return .design }
        let programmingLanguages = [" python ", " java ", " javascript ", " c plus plus ", " swift ", " go ", " rust ", " sql ", " typescript ", " kotlin "]
        if has(programmingLanguages), (raw ?? q).sentences.contains(where:codeTask) { return .coding }
        if s.range(of:#" given (?:two|three) (?:\w+ ){0,2}?(?:arrays?|lists?|strings?|numbers|integers|words|trees|nodes|sets|intervals|points|dates|files|matrices|sequences|vectors|tables|dictionaries|linked lists) "#,options:.regularExpression) != nil { return .coding }
        if codeRequest(raw ?? q) || Exercise.isOne(raw ?? q) { return .coding }
        if s.range(of:#" (can|could|would|will) you (please |just |quickly )?(write|code|program) (me |us |up )?(something|one|a (small|short|quick|simple|little|tiny) (function|script|program|piece|bit|parser|tool)) | let s (do|try|write|start with) (a bit of |some |a little |a short |a quick )*(coding|code|programming) "#,options:.regularExpression) != nil { return .coding }
        if s.range(of:#" (create|make|build|give me|show me) (a|an|me a) (\w+ )?(function|class|method|script|program|sql query) "#,options:.regularExpression) != nil { return .coding }
        if has([" def ", " traceback most recent call last ", " typeerror ", " syntaxerror ", " runtime error ", " fix this code ", " debug this ", " write the code ", " code a ", " implement "," sql query ","given an array","given a string","given a list","given a grid","given a matrix","given a dictionary","given a tree","given an integer"," implement a class"," code it up"," show me the code"," show me the updated","linked list","two sum","longest substring","binary tree","binary search","merge intervals","balanced parentheses","valid parentheses","anagrams","kth largest","top k frequent","leetcode", "coding problem"]) { return .coding }
        if has([" design "," scale a "," architect "," system for "," build a scalable ", "distributed system", "system design", "designing a "]) { return .design }
        // A request to change the code just written stays a coding question. A new design or
        // model question is caught above or below, so the words here point at the code itself.
        if prior == .coding, changes(q) { return .coding }
        if has(["llm","retrieval"," rag "," r a g ", "transformer","attention","prompt","evaluation","evaluate","model","embedding","fine tun","finetun","neural network","machine learning","overfit","bias variance","precision","recall","gradient","training","logistic regression","vector database","inference","hallucinat","tokeniz","data leakage","classification","classifier","feature drift","reinforcement learning","rerank","loss function","generative ai","agentic","cross validation"]) { return .ml }
        if let prior, prior == .technical || prior == .ml, angle(raw ?? q,after:prior) != nil { return prior }
        if let prior, !switchesTopic(q), followUp(q),
           q.normalized.split(separator:" ").count <= 12 || (prior == .coding && explainCode(q)) { return prior }
        if has(["feedback you","coworker","colleague","team member","motivate","achieve","yourself","your project", "mistake you", "missed a deadline", "leadership", "stakeholder", "your manager","about a challenge"]) { return .behavioral }
        return .technical
    }
}

// Volatile results replace one another. Final segments are appended once, even
// when a quiet pause has already triggered an answer for that segment.
struct Utterances {
    private var finished: [String] = []
    private var volatile = ""
    private var submitted = ""
    private var submittedAsQuestion = false
    private var lastFinal: Double = -.infinity
    var hasVolatile: Bool { !volatile.isEmpty }
    var current: String {
        let text = (finished + [volatile]).filter { !$0.isEmpty }.joined(separator:" ").trimmed
        return text.contains(where:\.isHan) ? Mandarin.tidy(text) : text
    }
    mutating func receive(_ text: String, start: Double, final: Bool) -> String? {
        // Noise and other languages come through as ", , , ,". Without a word there is nothing to answer.
        let text = text.replacingOccurrences(of:#"^(?:\s*[,，])+\s*|(?:\s*[,，]){2,}(?=\s*$)"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"(?:\s*,){2,}"#,with:",",options:.regularExpression).trimmed
        guard !text.isEmpty, start > lastFinal + 0.0001 else { return nil }
        volatile = text
        if final {
            lastFinal = start
            finished.append(volatile)
            volatile = ""
        }
        let sentence = current
        if final && !submitted.isEmpty && sentence.normalized == submitted {
            // The recognizer sometimes supplies the only question cue in the final punctuation.
            if !submittedAsQuestion && (sentence.contains("?") || sentence.contains("？")) {
                submitted = ""
                return sentence
            }
            reset()
            return nil
        }
        return sentence
    }
    mutating func consume() -> String? {
        let text = current
        guard !text.isEmpty && text.normalized != submitted else { return nil }
        if volatile.isEmpty { reset() } else {
            submitted = text.normalized
            submittedAsQuestion = text.contains("?") || text.contains("？")
        }
        return text
    }
    private mutating func reset() { finished = []; volatile = ""; submitted = ""; submittedAsQuestion = false }
}

struct Engine {
    private var prompts = [String: Card]()
    private var prepared = [String: Record]()
    private var introduction: Record?
    private let matcher: Matcher
    private let shortlist: Shortlist
    /// The knowledge cards about my own work.
    private let facts: Shortlist
    /// The question bank, without the frames that have blanks in them.
    private let bank: Matcher
    private var followUps = [String:[Record]]()
    /// The topics that have answers to short follow-ups.
    private var followed = Set<String>()
    /// The topics that have knowledge cards about what I did myself.
    private var made = Set<String>()
    /// What each topic is called besides its name, like "internship" or "hackathon".
    private var sorts = [String:Set<String>]()
    private static let sorts: Set<String> = ["internship","hackathon","competition","paper","thesis","assignment"]
    /// My pieces of work, each with the words that only its topic has.
    private var works = [(topic:String,words:Set<String>)]()
    /// The ones among those words that people also use for other things: what is written in small letters somewhere, here or in the question bank.
    private var everyday = Set<String>()
    /// What I tell about each piece of my work as a whole, with the words of its name and everything else I call it.
    private var overviews = [(record:Record,topic:String,name:Set<String>,called:Set<String>,words:Set<String>)]()
    private(set) var index: [(Record, Set<String>, [(String, Set<String>)])] = []
    private let hearing: Hearing
    /// What they call me, as I typed it. My introduction says it as well: "I'm Mirela, a student in Toronto."
    var called = ""
    private var introduced = [String]()
    private var me: [String] { SpeechRules.aliases(called) + introduced }
    init(cards: [Card], records: [Record]) {
        for card in cards {
            for form in [card.question] + card.aliases where !Self.canonical(form).isEmpty { prompts[Self.canonical(form)] = card }
        }
        let pairs = records.reversed().filter { $0.active && $0.needsReview != true && $0.type == .pair }.spread { r in
            let forms = ([r.title] + r.tags.components(separatedBy:CharacterSet(charactersIn:"|\n"))).filter { !$0.trimmed.isEmpty }
            return (record:r,forms:forms,keys:forms.map(Self.key),intro:forms.contains(where:SpeechRules.personalIntro))
        }
        for (r,_,keys,intro) in pairs {
            for key in Set(r.card?.follows ?? []) { followUps[key,default:[]].append(r) }
            for key in keys { prepared[key] = r }
            if intro { introduction = r }
        }
        introduced = introduction.flatMap { r in r.body.range(of:"(?<=\\b(?:I['’]m|I am|[Mm]y name is|[Cc]all me) )[A-Z][\\w-]+",options:.regularExpression).map { [String(r.body[$0])] } } ?? []
        followed = Set(followUps.values.joined().compactMap { $0.card?.topic })
        matcher = Matcher(pairs.map { ($0.record,$0.forms) })
        shortlist = Shortlist(matcher)
        let own = records.filter { r in r.active && r.needsReview != true && r.type != .pair && r.card.map { $0.mine && !$0.secret } == true }
        facts = Shortlist(cards:own,names:matcher.names)
        made = Set(own.compactMap(\.card).filter { $0.work == true }.map(\.topic))
        for r in records where r.active && r.needsReview != true {
            if let topic = r.card?.topic { sorts[topic,default:[]].formUnion(Set([topic,r.title,r.tags].joined(separator:" ").normalized.split(separator:" ").map(String.init)).intersection(Self.sorts)) }
        }
        bank = Matcher(cards.filter { !$0.isGuide }.map { (Record(type:.pair,title:$0.question,body:$0.answer,kind:$0.kind),[$0.question] + $0.aliases) })
        hearing = Hearing(names:matcher.spelled,words:matcher.vocabulary.union(bank.vocabulary))
        index = records.filter { $0.active && $0.needsReview != true }.spread { r in
            // A card is short and its restrictions must stay attached, so it is never split.
            (r, Self.words(r.title + " " + r.tags), (r.card == nil ? Self.chunks(r.body) : [r.body]).map { ($0, Self.words($0)) })
        }
        let topics = Set(records.compactMap(\.card?.topic)).sorted()
        let named = topics.map { topic in (topic,Set(topic.normalized.split(separator:" ").compactMap { Phrasing.root(String($0)) }).filter(Phrasing.telling)) }
        works = named.filter { isFollowed($0.0) }.map { topic,words in
            let name = matcher.name(of:topic)
            return (topic,name.isEmpty ? named.filter { $0.0 != topic }.reduce(words) { $0.subtracting($1.1) } : name)
        }
        let common = works.reduce(into:Set<String>()) { $0.formUnion($1.words) }
        everyday = common.filter { !matcher.names.contains($0) || bank.uses($0) }
        // "Tell me about Harbor" is that wording, and "Tell me about the tests in Harbor" is not.
        let about = prepared.filter { $0.key.hasPrefix("tell me about ") }.sorted { ($0.key.count,$0.key) < ($1.key.count,$1.key) }
            .map { (words:Phrasing.roots(Phrasing.plain(String($0.key.dropFirst(14)))),record:$0.value) }
        for (topic,name) in named where isWork(topic) {
            guard let record = about.first(where:{ $0.record.card?.topic == topic && $0.words.subtracting(Self.whole).isSubset(of:name) })?.record else { continue }
            let words = about.filter { $0.record.id == record.id }.map(\.words)
            overviews.append((record,topic,name,words.reduce(into:name) { if !$1.isDisjoint(with:Self.whole) { $0.formUnion($1.subtracting(Self.whole)) } },words.reduce(into:name.union(Self.whole)) { $0.formUnion($1) }))
        }
    }
    /// What the recognizer wrote, with my name, the names of my work and those of tools as they are spelled.
    func heard(_ text: String) -> String { Mandarin.spoken(text) ? Mandarin.tidy(text) : hearing.read(text,called:me) }
    /// "So Mirela, how did you test it?", "By the way, how did you test it?" and "How did you test it, if I may ask?" ask what
    /// "How did you test it?" asks. Nothing is left of "Thanks, Mirela."
    func bare(_ text: String) -> String {
        guard !text.contains("\n"), !Mandarin.spoken(text) else { return text }
        let name = me.map(NSRegularExpression.escapedPattern).joined(separator:"|")
        return text.sentences.map { sentence in
            var s = sentence
            func drop(_ pattern:String,keeping:String = "") { s = s.replacingOccurrences(of:pattern,with:keeping,options:[.regularExpression,.caseInsensitive]) }
            if !name.isEmpty {
                drop("^(?:(?:\(Self.openings)),? +)*(?:\(name))(?:[,.!?]+ *| +(?=(?:what|how|why|when|where|which|who|can|could|would|do|did|have|are|tell|walk)\\b))")
                drop(",? +(?:\(name))(?=[.?!]*$)")
            }
            // "Next, your thesis." asks for it, and "Your thesis." does not.
            drop("^((?:(?:\(Self.openings)), +)*(?:next|now|then)), +(?=your\\b)",keeping:"$1 ")
            drop("^(?:(?:\(Self.openings)), +)+")
            drop(", +(?:\(Self.asides))(?=[.?!]*$)")
            return s.prefix(1).uppercased() + s.dropFirst()
        }.filter { $0.contains(where:\.isLetter) }.reduce(into:[String]()) { kept,s in
            // "What did you do there? Then I'd like to hear about your thesis." asks one thing now.
            if !SpeechRules.comesLater(s) || !kept.contains(where:SpeechRules.isQuestion) { kept.append(SpeechRules.withoutAgenda(s)) }
        }.joined(separator:" ")
    }
    /// What people say before a question, followed by a comma.
    private static let openings = "so|ok|okay|and|now|well|right|alright|all right|great|good|perfect|cool|nice|awesome|excellent|wonderful|thanks|thank you|hi|hey|hello|yes|yeah|sure|sorry|actually|also|then|but|um|uh|oh|wow|hmm*|" +
        "no|not (?:quite|exactly|really)|basically|of course|absolutely|exactly|no (?:problem|worries)|" +
        "interesting|again|got it|i see|makes sense|fair enough|first|second|third|next|last|lastly|finally|honestly|by the way|before i forget|before we (?:finish|start|end|wrap up|move on)|first of all|to (?:start|begin|finish|wrap up)(?: with| off)?|" +
        "(?:just )?(?:curious|out of curiosity)|(?:(?:a|one|my|the|just|quick|last|next|final|more|other|another|follow[- ]?up) )*(?:question|one)|\(asides)"
    private static let asides = "if (?:i may ask|you don['’]t mind(?: me asking| my asking)?)|by the way"
    /// Words for a piece of work that say nothing about which one.
    private static let whole = Phrasing.roots("project app application tool system internship work job time experience model product program paper research thesis current whole write build make do work")
    static let stop = Set("the a an what is this how do you i we can me tell about as with in of to that are your when why by on would could please give from have has did us my for time was where which and there example describe at through walk talk explain be or it were they had".split(separator:" ").map(String.init))
    static let synonyms = [
        ["conflict","disagreement","disagree","disagreed","debate","pushback","friction"],
        ["failure","fail","failed","mistake","mistakes","wrong","setback"],
        ["manager","leadership","led","lead","leader","leading"], ["collaboration","teamwork","teammate","team","colleague","coworker"],
        ["slow","faster","latency","performance","optimize","p99","optimization"], ["deadline","pressure","deadlines"],
        ["customer","user","client"],["rag","retrieval","retriever"],["evaluate","evaluation","evals","evaluating","metrics"],
        ["ai","ml","llm","models","model"],["background","yourself","resume","introduction"], ["project","projects"]
    ]
    static let groups = Dictionary(uniqueKeysWithValues: synonyms.flatMap { group in group.map { ($0, group[0]) } })
    static func words(_ s: String) -> Set<String> {
        Set(s.normalized.split(separator:" ").map(String.init).filter { !stop.contains($0) }.map { groups[$0] ?? $0 })
    }
    static func chunks(_ s: String) -> [String] {
        var pieces: [String] = []
        var start = s.startIndex
        while start < s.endIndex {
            let end = s.index(start, offsetBy: 1050, limitedBy:s.endIndex) ?? s.endIndex
            pieces.append(String(s[start..<end]))
            if end == s.endIndex { break }
            start = s.index(end,offsetBy:-160)
        }
        return pieces
    }
    private static let generic = Set("team project projects work job role company model data system service test code time user build design interview school course class".split(separator:" ").flatMap { words(String($0)) })
    /// Words found in many questions. They say little about which card is meant.
    private static let common = generic.union("learn learned use used using do doing does make made get got take took thing things think know want like good best hard difficult challenging big biggest most more first last new way kind part tell say show went go worked working happen happened choose chose decide decided see yourself one two three four five six seven eight nine ten year month week day".split(separator:" ").flatMap { words(String($0)) })
    /// The words of the question that name the topic of a card, such as a project or an employer.
    private static func naming(_ card: CardRef, _ keys: Set<String>) -> Set<String> { keys.intersection(words(card.topic)).subtracting(common) }
    /// A card's own words may stand in until the answer arrives only when the question clearly points at this card:
    /// something besides the topic matches its title or keywords, or it names a topic with only a few cards, and no other topic fits as well.
    private func pointsAt(_ story: Hit, _ question: String, among ranked: [Hit]) -> Bool {
        guard let card = story.record.card else { return true }
        let keys = Self.words(question)
        let own = keys.subtracting(Self.common).subtracting(Self.naming(card,keys))
        guard !own.isDisjoint(with:Self.words(story.record.title + " " + story.record.tags)) ||
            (!Self.naming(card,keys).isEmpty && index.filter({ $0.0.card?.topic == card.topic && $0.0.type != .pair }).count <= 3) else { return false }
        return !ranked.contains { hit in hit.score >= story.score && hit.record.card.map { $0.topic != card.topic } == true }
    }
    /// A keyword of a private card must be a phrase that names its subject.
    static func pinpoints(_ keyword: String) -> Bool {
        let parts = words(keyword)
        return parts.count >= 2 && !parts.isSubset(of:generic)
    }
    /// The words in order, without small ones and without synonyms, so "performance review" never matches "code review got faster".
    static func phrase(_ s: String) -> String {
        let parts = s.normalized.split(separator:" ").map(String.init).filter { !stop.contains($0) }
        return " " + parts.map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 }.joined(separator:" ") + " "
    }
    /// The sentences that ask something about me, as phrases. A private card needs one that contains a keyword in full,
    /// so a benefits line in a job post followed by an ordinary question does not count.
    private static func personalQuestions(_ text: String, kind: Kind) -> [String] {
        guard kind != .coding, kind != .design else { return [] }
        return text.matches(of:#/[^.!?。！？\n]+[.!?。！？]?/#).map { String($0.output) }.filter { sentence in
            let s = " " + sentence.normalized + " "
            let aboutMe = [" your "," yourself "," my "].contains(where:s.contains) || (s.contains(" you ") && !s.contains(" our "))
            return aboutMe && SpeechRules.addressed(sentence)
        }.map(phrase)
    }
    private func related(_ question: String, kind: Kind) -> [Hit] {
        let keys = Self.words(question)
        let topic = question.normalized
        let intro = SpeechRules.personalIntro(question)
        let direct = index.contains { $0.0.card?.secret == true } ? Self.personalQuestions(question,kind:kind) : []
        return index.compactMap { r, title, chunks -> Hit? in
            guard r.type != .pair else { return nil }
            if let card = r.card, card.secret, !card.named(in:direct) { return nil }
            let boost = (r.type == .profile && intro) ? 9 : 0
            let target = r.type == .target && kind == .behavioral && ["role","company","position","job","join"].contains(where:topic.contains)
            let named = r.card.map { !Self.naming($0,keys).isEmpty } == true ? 3 : 0
            let base = 4 * keys.intersection(title).count + boost + (target ? 7 : 0) + named
            let ranked = chunks.map { ($0.0, base + keys.intersection($0.1).count * 2) }
            guard let best = ranked.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
            return Hit(record:r, excerpt:best.0, score:best.1)
        }.sorted { $0.score > $1.score }
    }
    /// The form a prepared question is looked up by. "What's your role?", "What is your role, please?" and "whats your role" are the same question.
    static func key(_ input: String) -> String {
        // "Five years" is "5 years", and "twenty five" is 25. The recognizer writes digits.
        var words = [String](), tens: Int?
        for word in plain(input).split(separator:" ").map(String.init) {
            let number = Phrasing.numerals[word]
            if let tens, let unit = number.flatMap(Int.init) ?? (word == "one" ? 1 : nil), unit < 10 { words[words.count-1] = String(tens + unit) } else { words.append(number ?? word) }
            tens = number.flatMap(Int.init).flatMap { $0 >= 20 ? $0 : nil }
        }
        return words.joined(separator:" ")
    }
    /// The question without fillers and contractions.
    static func plain(_ input: String) -> String {
        var words = [String](), text = canonical(input)
        // "How does Node work?" means Node.js. A node in a tree has an article.
        if text.contains("node") { text = text.replacingOccurrences(of:bareNode,with:"node js",options:.regularExpression) }
        for word in text.split(separator:" ").map(String.init) {
            let last = words.last ?? ""
            switch word {
            case "s" where ["what","that","who","how","where","it","there","here","when"].contains(last): words.append("is")
            case "d" where ["i","you","we","they"].contains(last): words.append("would")
            case "m" where last == "i": words.append("am")
            case "re" where ["you","we","they"].contains(last): words.append("are")
            case "ve" where ["i","you","we","they"].contains(last): words.append("have")
            case "ll" where ["i","you","we","they"].contains(last): words.append("will")
            case "t" where last == "won": words[words.count-1] = "will"; words.append("not")
            case "t" where last == "can": words.append("not")
            case "t" where last.count > 2 && last.hasSuffix("n"): words[words.count-1].removeLast(); words.append("not")
            // "Node.js" is also written as one word.
            case _ where word.count > 3 && word.hasSuffix("js"): words += [String(word.dropLast(2)),"js"]
            default: words += (written[word] ?? word).split(separator:" ").map(String.init)
            }
        }
        for ending in [["please"],["and","why"],["briefly"],["real","quick"],["for","me"],["for","us"]] where words.count > ending.count + 2 && Array(words.suffix(ending.count)) == ending {
            words.removeLast(ending.count)
        }
        return words.joined(separator:" ")
    }
    private static let bareNode = "(?<=\\b(?:is|s|use|used|using|does|do|with|in|know|and|or|versus|vs|than|like|about|on|learn|learned|for|why) )node(?= (?:works?|used|good|better|handles?|or|and|versus|vs|over|instead|on the)\\b|$)"
    /// Contractions typed without the apostrophe. "Id" and "well" are left out because they are words of their own.
    private static let written = ["whats":"what is","thats":"that is","whos":"who is","hows":"how is","wheres":"where is","im":"i am","ive":"i have","youre":"you are",
        "youve":"you have","youd":"you would","youll":"you will","dont":"do not","doesnt":"does not","didnt":"did not","isnt":"is not","arent":"are not","wasnt":"was not",
        "werent":"were not","wont":"will not","wouldnt":"would not","couldnt":"could not","shouldnt":"should not","cant":"can not","cannot":"can not","hasnt":"has not","havent":"have not"]
    static func canonical(_ input: String) -> String {
        var q = input.lowercased().replacingOccurrences(of:"c++",with:"c plus plus").replacingOccurrences(of:"c#",with:"c sharp").replacingOccurrences(of:"%",with:" percent ").normalized
        // Ignore conversational fillers, but preserve constraints and negations.
        let lead = ["okay ","ok ","so ","um ","uh ","now ","please ","and ","well ","alright ","all right ","great ","perfect ","cool ","awesome ","thanks ","thank you "]
        while let prefix = lead.first(where:q.hasPrefix) { q.removeFirst(prefix.count) }
        return q
    }
    /// "Harbor" also covers "Harbor map".
    static func covers(_ subject:String,_ topic:String) -> Bool { subject == topic || subject.hasPrefix(topic + " ") }
    /// The question names the subject of the topic, like "the search" or "your paper".
    static func names(_ topic:String,in asked:Phrasing) -> Bool {
        topic.normalized.split(separator:" ").contains { Phrasing.root(String($0)).map { Phrasing.telling($0) && asked.words.contains($0) } == true }
    }
    private func isFollowed(_ topic:String) -> Bool { followed.contains { Self.covers(topic,$0) } }
    /// A piece of work has answers to short follow-ups, or cards about what I did.
    private func isWork(_ topic:String) -> Bool { isFollowed(topic) || made.contains(topic) }
    /// Stands for something they have described. It is no work of mine, so none of my projects answers a question about it.
    static let theirs = "#theirs"
    /// Both topics are pieces of work of mine, and not the same one. What they have described is apart from all of them.
    private func apart(_ topic:String,_ subject:String) -> Bool {
        subject == Self.theirs ? isWork(topic) : !Self.covers(subject,topic) && isWork(subject) && isWork(topic) && matcher.name(of:topic).isDisjoint(with:matcher.name(of:subject))
    }
    /// The piece of work that a question is about: the one it names, like "Shell" or "your paper", or the one that all of the
    /// closest prepared answers are about.
    func work(in question:String,near:[Record]) -> String? {
        let words = matcher.read(question).words
        let named = works.filter { !$0.words.isDisjoint(with:words) }, clear = named.filter { !$0.words.intersection(words).isSubset(of:everyday) }
        // "Did you use AI for Harbor?" is about Harbor, though I have a paper about AI judges as well.
        let found = (clear.isEmpty ? named : clear).map(\.topic).sorted { $0.count < $1.count }
        if let first = found.first { return found.allSatisfy { Self.covers($0,first) } ? first : nil }
        guard near.count >= 3, let topic = near[0].card?.topic, isWork(topic), near.prefix(3).allSatisfy({ sameWork($0,near[0]) }) else { return nil }
        return topic
    }
    private func has(answerTo question:String) -> Bool {
        let q = Self.canonical(question)
        return exact(q) != nil || prompts[q] != nil
    }
    /// The answer that is prepared for this question. "Walk me through your Harbor project" asks for the same as "Tell me about Harbor",
    /// unless that is what they have just heard.
    private func exact(_ question:String,after shown:String? = nil) -> Record? {
        prepared[Self.key(question)] ?? overview(question).flatMap { shown?.contains($0.body) == true ? nil : $0 } ?? side(question,after:shown)
    }
    /// "How did you test your Harbor project?" asks what "How did you test it?" asks while we talk about Harbor.
    private func side(_ question:String,after shown:String?) -> Record? {
        // "How good is shell?" and "What are the problems with LLM judges?" are no questions about Shell and my paper on judges.
        guard let topic = named(in:question), let work = overviews.first(where:{ $0.topic == topic }) else { return nil }
        let words = Self.canonical(question).split(separator:" ").map(String.init), roots = words.map { Phrasing.root($0) }
        func has(_ i:Int,_ set:Set<String>) -> Bool { words.indices.contains(i) && roots[i].map(set.contains) == true }
        guard var first = words.indices.last(where:{ has($0,work.name) }) ?? words.indices.last(where:{ has($0,work.called) }) else { return nil }
        var last = first
        let name = work.called.union(Self.nouns)
        while has(last + 1,name) { last += 1 }
        while has(first - 1,name) { first -= 1 }
        // "Your internship at Harbor" and "your work on Harbor" are one name, and "Who worked on Harbor?" is not.
        let own = ["the","your","this","that","my"]
        if first > 2, ["at","on","with","for"].contains(words[first - 1]), ["internship","project","job","paper"].contains(words[first - 2]) || ["work","time","experience"].contains(words[first - 2]) && own.contains(words[first - 3]) {
            first -= 2
            while has(first - 1,name) { first -= 1 }
        }
        if first > 0, own.contains(words[first - 1]) { first -= 1 }
        let bare = (words[..<first] + ["it"] + words[(last + 1)...]).joined(separator:" ")
        return [bare,bare.replacingOccurrences(of:"(?: (?:of|in|on|for|at|with|from|about|during|behind|to))+ it\\b",with:"",options:.regularExpression)].lazy
            .compactMap { followUp($0,about:topic,after:shown,to:nil) }.first
    }
    private static let nouns = Phrasing.roots("project app application tool system internship job model product program paper research thesis")
    private func overview(_ question:String) -> Record? {
        // "What is an agent?" is no question about my agent project, and "What is a shell?" is none about Shell.
        guard let thing = SpeechRules.overview(question), !thing.hasPrefix("a "), !thing.hasPrefix("an ") else { return nil }
        let bare = thing.replacingOccurrences(of:"^(?:the|your|this|that) ",with:"",options:.regularExpression)
        let plain = Phrasing.plain(SpeechRules.has(question,"^(?:what|explain|describe|(?:can|could) you (?:explain|describe)) ") ? question : "tell me about " + thing)
        for name in bare == thing ? [thing] : [thing,"your " + bare] { if let record = prepared[Self.key("tell me about " + name)] { return record } }
        let words = Phrasing.roots(Phrasing.plain(thing)), own = words.subtracting(Self.whole), byName = overviews.filter { !$0.name.isDisjoint(with:words) }
        let found = (byName.isEmpty ? overviews : byName).filter { work in
            // By what else I call it, "your agent project", or by its name, "the Harbor project". "The robots in your paper" are about more than one.
            guard !byName.isEmpty else { return bare != thing && !own.isEmpty && own.isSubset(of:work.called) && !words.isDisjoint(with:Self.whole) }
            let named = words.intersection(work.name)
            return own.isSubset(of:work.name) && byName.allSatisfy { named.isSuperset(of:words.intersection($0.name)) } &&
                (!named.isSubset(of:everyday) || Naming.names(work.topic,named,in:plain))
        }.sorted { $0.name.count < $1.name.count }
        return found.first.flatMap { first in found.allSatisfy { $0.record.id == first.record.id || $0.name.isSuperset(of:first.name) } ? first.record : nil }
    }
    /// The question behind "Let's talk about your internship." or, before anything was asked, "Over to you."
    /// A question in the same breath is what they want, and "I'd like to understand your approach" in the middle of a task means that task.
    func invited(_ said:String,after prior:Turn?) -> String? {
        if prior == nil, SpeechRules.handsOver(said) { return "introduce yourself" }
        for sentence in said.sentences.reversed() {
            // "Please go ahead. We have about thirty minutes."
            if prior == nil, SpeechRules.handsOver(sentence) { return "introduce yourself" }
            if let asked = SpeechRules.invitation(sentence,isMine:{ named(in:$0) != nil || exact("tell me about " + $0) != nil },isKnown:has(answerTo:)) {
                // "Let's go back to your project." means the one we are on.
                if let on = prior?.about, isWork(on), means(on,by:asked) { return nil }
                if has(answerTo:sentence) { return sentence }
                let working = prior.map { [.coding,.design].contains($0.suggestion.kind) } == true
                return !working || named(in:asked) != nil || SpeechRules.requests.contains(asked) || has(answerTo:asked) ? asked : nil
            }
            if SpeechRules.isQuestion(sentence) { return nil }
        }
        return nil
    }
    /// The piece of my work that a statement names, as "I saw Shell on your resume" and "I have your paper here" do. "The camera loses focus"
    /// and "It looks simple on paper" name none, so a word that people use every day counts only where a name can stand.
    func named(in statement:String,on subject:String? = nil) -> String? {
        let words = matcher.read(statement).words, plain = Phrasing.plain(statement)
        let found = works.filter { work in
            let own = work.words.intersection(words)
            return !own.isSubset(of:everyday) || !own.isEmpty && Naming.names(work.topic,own,in:plain)
        }.map(\.topic).sorted { $0.count < $1.count }
        return found.isEmpty ? called(in:statement,on:subject) : found.first.flatMap { first in found.allSatisfy { Self.covers($0,first) } ? first : nil }
    }
    /// "I saw your agent project on your resume" means the work that I tell when somebody asks about my agent project.
    /// "Your internship" stays with the one we are on, when that is an internship as well.
    private func called(in statement:String,on subject:String?) -> String? {
        if let subject, SpeechRules.has(statement.normalized,"\\b(?:back|return(?:ing)?) to (?:your|the|that|this) (?:project|work|job)$") { return subject }
        let words = statement.normalized.split(separator:" ").map(String.init)
        for start in words.indices where ["your","the","that","this"].contains(words[start]) {
            for end in stride(from:min(start + 4,words.count - 1),to:start,by:-1) {
                let name = words[(start + 1)...end], asked = Self.key("tell me about your " + name.joined(separator:" ")), here = Self.key("tell me about the " + name.joined(separator:" "))
                // "The agent project" is mine, and "the paper jams" is about no paper of mine.
                let mine = words[start] == "your" || name.count > 1 && Phrasing.root(words[end]).map(Self.nouns.contains) == true
                guard !name.allSatisfy(Self.anyWork.contains), let topic = ((mine ? prepared[asked] : nil) ?? (mine || name.count > 1 ? prepared[here] : nil))?.card?.topic, isWork(topic) else { continue }
                return prepared.contains { $0.key.hasPrefix(asked + " ") && $0.value.card?.topic == subject && subject != nil } ? subject : topic
            }
        }
        return nil
    }
    /// "Tell me about your internship" while we are on an internship, and "your project" on any piece of work.
    private func means(_ topic:String,by asked:String) -> Bool {
        guard let thing = asked.normalized.range(of:"^tell me about (?:your|the|this|that) ",options:.regularExpression).map({ String(asked.normalized[$0.upperBound...]) }) else { return false }
        return ["project","work"].contains(thing) || matcher.name(of:topic).isDisjoint(with:matcher.read(asked).words) && called(in:asked,on:topic) == topic
    }
    private static let anyWork = Set("project projects work job role experience accomplishment main own favorite most interesting biggest current recent last latest personal side technical previous".split(separator:" ").map(String.init))
    /// "Is it in production?" is prepared for one project. While we are on another, it means that one.
    /// "What are the limits of your paper?" says itself what it is about, and so does a question with a number.
    private func fits(_ record:Record,_ question:String,about subject:String?) -> Bool {
        guard let subject, let topic = record.card?.topic else { return true }
        // After a description only a question about me, or about that work by name, means a piece of my work. "Tell me about a time you failed"
        // is one, and so is "How do you handle pressure?" if just that is prepared. "Where would you start?" is about what they have described.
        if subject == Self.theirs {
            let last = Self.split(question.sentences).question, asked = matcher.read(last)
            if SpeechRules.openEnded(last) { return false }
            if isWork(topic) {
                return !asked.points && (asked.voice == .me || asked.lived || prepared[Self.key(last)]?.id == record.id) || !matcher.name(of:topic).isDisjoint(with:asked.words) ||
                    named(in:last).map { Self.covers($0,topic) } == true
            }
        }
        let asked = matcher.read(question)
        return !asked.points || !asked.figures.isEmpty || Self.names(topic,in:asked) || !apart(topic,subject) || named(in:question).map { Self.covers($0,topic) } == true
    }
    /// What may stand in or go to the model as a draft. "How did you test the search?" names a thing that only one project has,
    /// but "Which model did you use?" could be about any of them.
    private func mayStand(_ record:Record,for question:String,about subject:String?) -> Bool {
        fits(record,question,about:subject) || !matcher.read(question).subject.isEmpty
    }
    /// What is said about the answer on screen, like "What about a heap?" or "Can you use recursion?", is no question of its own.
    private func remarks(_ question:String,on prior:Turn?) -> Bool {
        guard let kind = prior?.suggestion.kind else { return false }
        return SpeechRules.aside(question) || SpeechRules.angle(question,after:kind) != nil || kind == .coding && SpeechRules.changes(question)
    }
    /// The prepared answer to a question in other words. After a remark it has to be about the same subject, or about a number that was named.
    private func similar(_ question:String,remark:Bool,about subject:String?,on prior:Turn?) -> Matcher.Match? {
        guard let match = matcher.best(question,about:subject,onWork:onWork(subject,prior)) else { return nil }
        let asked = matcher.read(question), here = subject.map { subject in match.record.card.map { Self.covers(subject,$0.topic) } == true } == true
        // "How does the search work?" means the one of this project, not the search of another.
        if let subject, let topic = match.record.card?.topic, asked.points || !match.whole, asked.figures.isEmpty, !Self.names(topic,in:asked), apart(topic,subject) { return nil }
        if subject == Self.theirs, !fits(match.record,question,about:subject) { return nil }
        return !remark || here || !asked.figures.isEmpty ? match : nil
    }
    /// We are talking about a project of mine or about a task, so "the server" is a part of it.
    private func onWork(_ subject:String?,_ prior:Turn?) -> Bool {
        subject.map { $0 == Self.theirs || isWork($0) } == true || prior.map { [.coding,.design].contains($0.suggestion.kind) } == true
    }
    /// "Where would you start?" in the middle of code or a design means that. What I have prepared for it is about something else.
    private func tasked(_ q:String,_ prior:Turn?) -> Bool {
        prior.map { [.coding,.design].contains($0.suggestion.kind) } == true && SpeechRules.openEnded(q)
    }
    /// The question bank knows how things work in general, but nothing about what I did or about "the cache" of my project.
    /// "How does a rate limiter work?" asks for no design and no code.
    private func general(_ question:String,about subject:String?,on prior:Turn?) -> Card? {
        let asked = Phrasing(question)
        func fits(_ kind:Kind) -> Bool { kind == .design ? asked.words.contains("design") : kind != .coding || asked.task || asked.code }
        guard asked.voice != .me, !asked.points, !matcher.namesMine(question), let match = bank.best(question,onWork:onWork(subject,prior),fits:fits), match.sure, match.whole else { return nil }
        return prompts[Self.canonical(match.record.title)]
    }
    /// "The hardest part of the hackathon" is not about the internship we are on. It is about the only piece of work that was one, if there is only one.
    private func meant(_ question:String,_ subject:String?) -> String? {
        let named = Set(question.normalized.split(separator:" ").map(String.init)).intersection(Self.sorts)
        guard !named.isEmpty else { return subject }
        func was(_ topic:String) -> Bool { sorts.contains { Self.covers(topic,$0.key) && named.isSubset(of:$0.value) } }
        if let subject, was(subject) { return subject }
        let found = followed.filter(was)
        return found.count == 1 ? found.first : nil
    }
    /// The prepared answer to a short follow-up about the subject we are talking about. "Harbor" also covers "Harbor map",
    /// and the closest subject wins. The text that is on screen already is no answer to the next question.
    private func followUp(_ question:String,about topic:String?,after shown:String?,to before:String?) -> Record? {
        guard topic != nil, let topic = meant(question,topic) else { return nil }
        let q = Self.canonical(question)
        var aspects = SpeechRules.aspects(of:q)
        // That is the whole project only right after "Tell me about Harbor".
        if SpeechRules.meansLast(q), before.map({ introduces($0,topic) }) != true { aspects.removeAll { $0 == .how } }
        // They mean the number they name, or the one I have just said. An answer about another one would miss the point.
        let doubted = SpeechRules.doubts(q)
        if doubted { aspects += [.doubt,.metric] }
        let named = Fact.figures(question,digits:true), meant = named.isEmpty ? Fact.figures(shown ?? "") : named
        for (i,key) in ([Self.key(q)] + aspects.map(\.key)).enumerated() {
            let found = (followUps[key] ?? []).filter { r in
                shown?.contains(r.body) != true && r.card.map { Self.covers(topic,$0.topic) } == true &&
                    // The question itself is prepared, or the answer is about the number in doubt.
                    (i == 0 || !doubted || !meant.isDisjoint(with:Fact.figures(r.body,digits:!named.isEmpty)))
            }
            guard let closest = found.compactMap({ $0.card?.topic.count }).max() else { continue }
            let best = found.filter { $0.card?.topic.count == closest }
            if best.count == 1 { return best[0] }
        }
        return nil
    }
    /// "Tell me about your work at Harbor" names the topic and nothing else that matters. "What was the hardest part?" asks for one side of it.
    private func introduces(_ question:String,_ topic:String) -> Bool {
        let last = SpeechRules.parts(question).last ?? question
        return SpeechRules.aspect(last) == nil && matcher.read(last).words.subtracting(Phrasing.roots(Phrasing.plain(topic))).allSatisfy { !Phrasing.telling($0) }
    }
    /// "Tell me about a project you built. What was the hardest part?" gets both prepared answers, one after the other.
    /// "You don't have a hardware background. How would you handle that?" gets the one for the first sentence.
    /// Anything asked here without a prepared answer leaves the whole question to the model.
    private func inOneBreath(_ question:String,prior:Turn?) -> Suggestion? {
        let parts = SpeechRules.parts(question)
        guard parts.count > 1, parts.count <= 6 else { return nil }
        var found = [Record](), topic: String?, before = prior?.question
        for part in parts.map({ invited($0,after:prior) ?? SpeechRules.direct($0) }) where !SpeechRules.courtesy(part) {
            defer { before = part }
            // After the first part, what I have just said is the answer to that one.
            let q = Self.canonical(part), subject = topic ?? prior?.subject(for:q), shown = found.last?.body ?? prior?.suggestion.text
            if let last = found.last, last.id == introduction?.id, SpeechRules.partOfIntro(q) { continue }
            let own = SpeechRules.leansOnContext(q) ? nil : exact(q,after:shown).flatMap { fits($0,q,about:subject) ? $0 : nil } ??
                (SpeechRules.personalIntro(q) ? introduction : nil) ??
                similar(part,remark:remarks(part,on:prior),about:subject,on:prior).flatMap { $0.sure && !SpeechRules.pointsBack(q) ? $0.record : nil }
            if let r = own ?? followUp(part,about:subject,after:shown,to:before) {
                topic = r.card?.topic
                if !found.contains(where:{ $0.id == r.id }) { found.append(r) }
            } else if found.isEmpty || !SpeechRules.asksWhatIThink(q) && !SpeechRules.saysHow(part) { return nil }
        }
        let text = found.map(\.body).joined(separator:"\n\n")
        guard let first = found.first, found.count <= 2, text.count <= 3000, text != prior?.suggestion.text else { return nil }
        return Suggestion(kind:first.kind,text:text,label:found.count == 1 ? "已准备 · 个人问答" : "已准备 · 两问一起答",
                          hits:found.map { Hit(record:$0,excerpt:$0.body,score:95) })
    }
    /// What to show at once, and what the model should start from when it has to answer.
    func suggest(_ said: String, prior: Turn? = nil, forced: Kind? = nil, fresh: Bool = false,
                 contextTerms:String = "", adapting:Bool = false) -> Suggestion {
        let bare = bare(said), said = bare.isEmpty ? said : bare
        // "How you tested it?" is what many people say for "How did you test it?"
        let question = invited(said,after:prior) ?? (said.sentences.count == 1 && prepared[Self.key(said)] == nil ? SpeechRules.direct(said) : said)
        let q = Self.canonical(question), subject = prior?.subject(for:q), asked = matcher.read(question)
        let leans = SpeechRules.leansOnContext(q) || SpeechRules.pointsBack(q) || asked.refers
        let meant = leans ? subject.map(matcher.name(of:)) ?? [] : []
        // After an answer about one project, "What about the cost?" does not mean the cost of another. "Where would you start?" after a description means none of them.
        let open = subject == Self.theirs && SpeechRules.openEnded(Self.split(question.sentences).question)
        let others = subject.map { subject in
            open ? works.map(\.topic) : leans || remarks(question,on:prior) ? works.map(\.topic).filter { apart($0,subject) && !Self.names($0,in:asked) } : []
        } ?? []
        let tasked = tasked(q,prior)
        func here(_ near: Shortlist.Near) -> Bool { !tasked && near.record.card.map { others.contains($0.topic) } != true }
        // The text that is on screen already is no answer to the next question.
        let ranked = shortlist.rank(question,about:meant).filter { here($0) && prior?.suggestion.text.contains($0.record.body) != true }
        let first = ranked.prefix(3).map(\.record), cards = facts.rank(question,about:meant).filter(here), ahead = Shortlist.lead(cards)
        // A card has to be far ahead, or about the same work as the closest answers, or about the work that the question names.
        let card = cards.first.flatMap { $0.solid && mayStand($0.record,for:question,about:subject) ? $0 : nil }.flatMap { found in
            ahead >= 1.4 || (ahead >= 0.5 && first.contains { sameWork($0,found.record) }) || isNamed(found.record,in:question) ? found.record : nil
        }
        var found = lookUp(question,prior:prior,forced:forced,fresh:fresh,contextTerms:contextTerms,adapting:adapting,near:first,card:card)
        // A question about something private is answered from the private card or not at all.
        guard found.generate, found.angle == nil || found.angle == .doubt, found.hits.first?.record.card?.secret != true else { return found }
        found.near = ranked.prefix(Self.shortlisted).map(\.record)
        found.clear = clear(ranked,cards,asked) && ranked.first.map { near in
            (found.kind != .coding || near.record.kind == .coding) && mayStand(near.record,for:question,about:subject) && !matcher.opposes(question,near.record)
        } == true
        found.card = card
        found.part = partly(question,kind:found.kind,about:subject,on:prior)
        if asked.want == .skill { found.unfamiliar = Phrasing.named(in:question).first { !shortlist.knows($0) && !facts.knows($0) } }
        return found
    }
    /// "A board fails only when it is warm. How would you check it?" is about the board, and "I saw Shell on your resume. What did you do there?"
    /// is about Shell, whatever my last answer was about. nil when there is nothing before it, or when that belongs to the code or the design.
    /// `said` is what came right before `text`, which can begin with a description as well.
    func leadIn(to text:String,said:[String],after prior:Turn?) -> LeadIn? {
        let (told,question) = Self.split(bare(text).sentences.flatMap { turning($0,on:prior?.about) }), earlier = said.map(bare).flatMap(\.sentences), before = earlier + told
        var turn = prior, start = 0
        // "We'll get to Harbor after that." leaves us where we are.
        func brings(_ s:String) -> String? { SpeechRules.putsOff(s) ? nil : self.named(in:s,on:prior?.about) }
        if let index = before.lastIndex(where:{ brings($0) != nil }), let topic = brings(before[index]) {
            start = index + 1
            if prior?.theirs == true || prior?.about.map({ apart(topic,$0) }) != false { turn = Turn(said:before[index],naming:topic,after:prior) }
        }
        let named = turn?.id != prior?.id
        // A detail added to code or to a design belongs to that.
        guard !before.isEmpty, named || prior.map({ ![.coding,.design].contains($0.suggestion.kind) }) != false else { return nil }
        if let new = Situation.start(in:Array(before[start...]),after:named ? "" : turn.map { $0.question + " " + $0.suggestion.text } ?? "") {
            let scene = before[(start + new)...]
            return LeadIn(turn:Turn(said:scene.joined(separator:" "),naming:nil,after:turn),question:question,whole:(earlier.dropFirst(start + new) + [text]).joined(separator:" "))
        }
        return LeadIn(turn:turn,question:question,whole:nil)
    }
    /// "Going back to Harbor, how did you test it?" is "Let's go back to Harbor. How did you test it?", and so is "And Harbor, how did you test it?"
    /// "Besides Harbor, what have you built?" says more than a name before the comma and stays one question.
    private func turning(_ sentence:String,on subject:String?) -> [String] {
        guard let comma = sentence.firstIndex(of:",") else { return [sentence] }
        let lead = String(sentence[..<comma]), asked = String(sentence[sentence.index(after:comma)...]).trimmed
        let rest = SpeechRules.turnsTo(lead) ?? lead
        guard SpeechRules.isQuestion(asked), let topic = named(in:lead,on:subject) else { return [sentence] }
        guard Phrasing.roots(Phrasing.plain(rest)).filter(Phrasing.telling).isSubset(of:overviews.first { $0.topic == topic }?.words ?? matcher.name(of:topic)) else { return [sentence] }
        return [lead + ".",asked.prefix(1).uppercased() + asked.dropFirst()]
    }
    /// What they say before they ask, and the question.
    private static func split(_ sentences:[String]) -> (told:[String],question:String) {
        let at = sentences.firstIndex { SpeechRules.isQuestion($0) && !Situation.opens($0) } ?? 0
        return (Array(sentences[..<at]),sentences[at...].joined(separator:" "))
    }
    /// "What would you check first?" is looked up together with what they have described, while "Why do you want to join us?" and
    /// "How accurate is the Orion robot?" mean the same with or without it.
    func suggest(after lead:LeadIn,forced:Kind? = nil,fresh:Bool = false,contextTerms:String = "",adapting:Bool = false) -> Suggestion {
        let question = invited(lead.question,after:lead.turn) ?? lead.question, q = Self.canonical(question), asked = matcher.read(question)
        let alone = suggest(question,prior:lead.turn,forced:forced,fresh:fresh,contextTerms:contextTerms,adapting:adapting)
        guard let whole = lead.whole, lead.turn?.subject(for:q) == Self.theirs, work(in:question,near:[]) == nil else { return alone }
        let together = suggest(whole,prior:lead.turn,forced:forced,fresh:fresh,contextTerms:contextTerms,adapting:adapting)
        let clear = SpeechRules.personalIntro(q) || !SpeechRules.openEnded(q) &&
            (exact(q) != nil || !SpeechRules.leansOnContext(q) && !asked.refers)
        return clear && !alone.generate && together.kind != .coding ? alone : together
    }
    /// The answer to one of the questions in a longer passage, the last one first. What else they said may change what they want,
    /// so it only stands in until the model answers.
    private func partly(_ question: String,kind: Kind,about subject: String?,on prior: Turn?) -> (kind: Kind,text: String,hits: [Hit])? {
        let parts = SpeechRules.parts(question)
        guard parts.count > 1 else { return nil }
        for part in parts.map(SpeechRules.direct).reversed() where SpeechRules.isQuestion(part) && !SpeechRules.courtesy(part) {
            let q = Self.canonical(part)
            guard !SpeechRules.leansOnContext(q), !SpeechRules.pointsBack(q), !matcher.read(part).points else { continue }
            if let r = exact(q,after:prior?.suggestion.text).flatMap({ fits($0,q,about:subject) ? $0 : nil }) ?? similar(part,remark:false,about:subject,on:prior).flatMap({ $0.sure ? $0.record : nil }) {
                if (r.kind == .coding) == (kind == .coding) { return (r.kind,r.body,[Hit(record:r,excerpt:r.body,score:60)]) }
            } else if let card = prompts[q] ?? general(part,about:subject,on:prior), !card.isGuide, (card.kind == .coding) == (kind == .coding) { return (card.kind,card.answer,[]) }
        }
        return nil
    }
    /// Whether the closest prepared answer may stand in until the model answers: it is far ahead of the next one or of every other
    /// project, or it is ahead and the question or the closest knowledge card is about the same work.
    private func clear(_ ranked: [Shortlist.Near],_ cards: [Shortlist.Near],_ asked: Phrasing) -> Bool {
        // A knowledge card that shares much more with the question says more about it.
        guard let first = ranked.first, first.solid, first.score * 1.2 >= cards.first?.score ?? 0 else { return false }
        let lead = Shortlist.lead(ranked), away = first.score - (ranked.first { !sameWork($0.record,first.record) }?.score ?? 0)
        if lead >= 2 || away >= 3 { return true }
        return lead >= 1 && (cards.first.map { sameWork($0.record,first.record) } == true || Self.names(first.record.card?.topic ?? "",in:asked))
    }
    /// The question has the name of the project or employer that a card is about. Names are read from the prepared questions,
    /// so without any of those the words of the topic have to do. "The camera loses focus" does not name an app called Focus.
    private func isNamed(_ record: Record,in question: String) -> Bool {
        guard let card = record.card else { return false }
        guard !matcher.names.isEmpty else { return !Self.naming(card,Self.words(question)).isEmpty }
        let own = matcher.name(of:card.topic).intersection(matcher.read(question).words)
        return !own.isSubset(of:everyday) || !own.isEmpty && Naming.names(card.topic,own,in:Phrasing.plain(question))
    }
    /// Two cards are about the same project or job.
    private func sameWork(_ a: Record,_ b: Record) -> Bool {
        guard let a = a.card?.topic, let b = b.card?.topic else { return false }
        return a == b || !matcher.name(of:a).isDisjoint(with:matcher.name(of:b))
    }
    static let shortlisted = 8
    /// The notes that share most with a question, for a request that has to do without the whole library. `near` are the answers it has found already.
    /// With 24 answers and 12 cards, the one that a long question needs is among them nine times in ten. Twice as many hardly add to that.
    /// "And how did you test it?" names nothing, so what the last answer was about comes along as well.
    func closest(to question: String,near: [Record] = [],after prior: Turn? = nil) -> [Record] {
        let meant = prior?.subject(for:Self.canonical(question)).map(matcher.name(of:)) ?? []
        let answers = shortlist.rank(question,about:meant).prefix(24), cards = facts.rank(question,about:meant).prefix(12)
        let before = prior.map { facts.rank($0.question + ". " + $0.suggestion.text,about:meant).prefix(6) } ?? []
        var seen = Set<UUID>()
        return (near + (answers + cards + before).map(\.record)).filter { seen.insert($0.id).inserted }
    }
    /// `near` are the prepared answers that share most with the question. A draft that is not among them is about something else.
    /// `card` is the knowledge card that does, if there is one.
    private func lookUp(_ question: String,prior: Turn?,forced: Kind?,fresh: Bool,contextTerms:String,adapting:Bool,near:[Record],card:Record?) -> Suggestion {
        let q = Self.canonical(question)
        let followUp = SpeechRules.followUp(q) && prior != nil
        var kind = forced ?? SpeechRules.classify(q, raw: question, prior: prior?.suggestion.kind)
        if forced == nil && (question.contains("```") || question.contains(" -> ") && question.contains("func ")) { kind = .coding }
        let angle = SpeechRules.angle(question,after:prior?.suggestion.kind)
        // A doubt about my work is settled by my notes, and no number may appear that is not in them.
        if forced == nil, angle == .doubt, kind != .coding, prior?.about != nil { kind = .behavioral }
        // Earlier talk changes what "How did you test that?" means, but not a question that stands on its own.
        let tasked = tasked(q,prior), settled = !tasked && (!adapting || !SpeechRules.leansOnContext(q))
        let subject = prior?.subject(for:q)
        if !fresh, settled, let r = exact(q,after:prior?.suggestion.text), fits(r,q,about:subject) {
            return Suggestion(kind:r.kind,text:r.body,label:"已准备 · 个人问答",hits:[Hit(record:r,excerpt:r.body,score:100)])
        }
        if !fresh, forced == nil, let prior, let r = self.followUp(question,about:subject,after:prior.suggestion.text,to:prior.question) {
            return Suggestion(kind:r.kind,text:r.body,label:"已准备 · 追问",hits:[Hit(record:r,excerpt:r.body,score:95)])
        }
        if !fresh, forced == nil, !tasked, let several = inOneBreath(question,prior:prior) { return several }
        let intro = SpeechRules.personalIntro(q) && (forced == nil || forced == .behavioral)
        if intro && !fresh, let r = introduction {
            return Suggestion(kind:.behavioral,text:r.body,label:"已准备 · 自我介绍",hits:[Hit(record:r,excerpt:r.body,score:100)])
        }
        let ownFeet = settled && !SpeechRules.pointsBack(q)
        // "What is a control chart? Can you build one here?" asks two things, and the answer to one of them is not enough.
        let several = SpeechRules.parts(question).filter { !SpeechRules.courtesy($0) && SpeechRules.isQuestion($0) }.count > 1
        let remark = remarks(question,on:prior), similar = tasked ? nil : similar(question,remark:remark,about:subject,on:prior)
        let known = prompts[q] ?? (remark || several ? nil : general(question,about:subject,on:prior))
        // The question bank may have exactly this question. Then an answer of mine has to be about exactly the same thing.
        if !fresh, forced == nil, !intro, !several, let similar, similar.sure, similar.whole || known?.isGuide ?? true,
           !adapting || (ownFeet && (similar.record.card != nil || similar.record.kind == .behavioral)) {
            let r = similar.record
            return Suggestion(kind:r.kind,text:r.body,label:"相近问法 · 个人原稿",hits:[Hit(record:r,excerpt:r.body,score:90)])
        }
        let match = known.flatMap { forced == nil || $0.kind == forced ? $0 : nil }
        if let match { kind = match.kind }
        // What a deadlock is does not depend on what was said before. A design or a piece of code can.
        if let card = match, !card.isGuide, !fresh, !adapting || [.technical,.ml].contains(card.kind) {
            return Suggestion(kind:card.kind,text:card.answer,label:"内置题库",follow:card.follow)
        }
        var hits = related(question,kind:kind)
        // Shared words in a body are weak. A title or keyword match means the question names its own subject.
        let named = hits.contains { $0.score >= 4 }
        if !intro, !contextTerms.isEmpty {
            // Earlier talk about a subject is not a question about it, so it never brings in a private card.
            for h in related(contextTerms,kind:kind) where h.record.card?.secret != true && !hits.contains(where:{ $0.record.id == h.record.id }) {
                hits.append(h)
            }
        }
        if intro {
            hits = hits.filter { $0.record.type == .profile || ($0.record.type == .story && Engine.words($0.record.tags).contains("background")) }
        }
        if !intro && followUp, let prior {
            let previous = prior.suggestion.hits.filter { old in
                old.record.type != .target && old.record.card?.secret != true && prior.suggestion.kind == kind && index.contains(where: { $0.0 == old.record })
            }
            for h in previous.reversed() where !hits.contains(where: { $0.record.id == h.record.id }) { hits.insert(h,at:0) }
            // A private card is in no shared library, so "How did you handle that?" brings it along with its restrictions.
            // "What did you learn from the Order API?" names another subject and does not. Neither does anything later than
            // the question right after the one that named it.
            if !named, kind != .coding, kind != .design {
                let asked = Self.personalQuestions(prior.question,kind:prior.suggestion.kind)
                hits += prior.personal.filter { card in card.card?.named(in:asked) == true && index.contains { $0.0 == card } }.map { Hit(record:$0,excerpt:$0.body,score:1) }
            }
        }
        // Nothing else carries a private card, so it must survive the cut below.
        hits = hits.filter { $0.record.card?.secret == true } + hits.filter { $0.record.card?.secret != true }
        let draft = tasked ? nil : prepared[Self.key(q)].flatMap { mayStand($0,for:q,about:subject) ? $0 : nil } ?? (intro ? introduction : similar.flatMap { match in !match.opposite && (match.sure || near.contains { $0.id == match.record.id }) ? match.record : nil })
        if let draft, !hits.contains(where:{$0.record.id == draft.id}) {
            hits.insert(Hit(record:draft,excerpt:draft.body,score:70),at:0)
        }
        let ranked = hits
        hits = Array(hits.prefix(3))
        if let first = hits.first, first.record.type == .pair {
            return Suggestion(kind:forced ?? (similar?.sure == true ? first.record.kind : kind),
                              text:angle?.opener(kind) ?? "Let me start with what matters most here.",label:"正在结合相近原稿回答",hits:hits,generate:true,ownDraft:first.record.id == draft?.id,angle:angle,bridges:true)
        }
        // A remark about the answer we are on needs no story. What it wants is clear, so is the first sentence.
        if let angle, hits.first?.record.card?.secret != true {
            return Suggestion(kind:kind,text:angle.opener(kind),label:"开场提示",hits:hits,generate:true,angle:angle,bridges:true)
        }
        // Private words never appear by themselves. The model answers first.
        if hits.first?.record.card?.secret == true {
            return Suggestion(kind:kind,text:"Let me think about that for a moment.",label:"正在结合私人知识卡回答",hits:hits,generate:true,bridges:true)
        }
        // A story must be mine. Cards about other people's work stay as background only.
        let story = (hits + ranked).first { $0.record.type != .target && $0.record.card?.mine != false && $0.record.card?.secret != true }
        if kind == .behavioral && story == nil {
            return Suggestion(kind:kind,text:Self.example,label:Self.noStory,hits:hits,generate:true,follow:match?.follow ?? "",bridges:true)
        }
        if kind == .behavioral, let story {
            // One story may be spread over several cards of the same topic, never over different topics.
            let same = story.record.card.map { card in
                ranked.filter { $0.record.card?.topic == card.topic && $0.record.card?.secret == false && $0.record.id != story.record.id }.prefix(3)
            } ?? []
            hits = [story] + same + hits.filter { $0.record.type == .target }
            let approved = story.record.approved?.trimmed ?? ""
            if !fresh && !adapting && !followUp && !approved.isEmpty {
                return Suggestion(kind:kind,text:approved,label:"已准备 · 经历口述稿",hits:hits,follow:match?.follow ?? "")
            }
            // It is only close, so the model writes the answer. A story that I entered by hand stands in when the model is slow.
            return Suggestion(kind:kind,text:Self.example,label:"开场提示",hits:hits,generate:true,follow:match?.follow ?? "",bridges:true,story:story.record.card == nil ? story : nil)
        }
        let opener: String
        switch kind {
        case .conversation: opener = "Let me think about that for a moment."
        case .coding: opener = "Let me check the input, the output and one edge case first. Then I’ll talk you through how I’d do it."
        case .design: opener = "First I’d ask who uses this, how much traffic there is, and how fast it has to be. Most of the design comes from those answers."
        case .ml: opener = "I’d start with what the user needs. Then I’d try something simple and test it on real examples."
        default: opener = "Let me think about how to put that precisely."
        }
        return Suggestion(kind:kind,text:opener,label:"开场提示",hits:hits,generate:true,bridges:true)
    }
    /// Nothing in my notes answers this. The model still says something, and so does the text below without a model.
    static let noStory = "没有对应的经历"
    static let example = "Let me think of the best example for a second."
    /// How I would go about a question when neither a model nor my notes can answer it. It claims nothing about me.
    static func approach(_ kind:Kind,_ question:String,unfamiliar:String? = nil) -> String {
        let q = " " + canonical(question) + " "
        if kind != .coding, kind != .design, Phrasing(question).want == .skill {
            return unfamiliar.map { "I haven’t worked with \($0) much, and I’d rather say so than oversell it. When I need something new, I read the documentation, build something small with it, and test that before I rely on it." } ??
                "I’d rather give you an honest picture than oversell it. When I need to go deeper into something, I read up on it, build something small, and test that before I rely on it."
        }
        switch kind {
        case _ where SpeechRules.has(q,#" how old are you | are you (?:married|religious|single) | do you have (?:children|kids|a (?:girlfriend|boyfriend|partner)) | your (?:age|birthday|religion) "#):
            return "I’d rather keep that private, but I’m happy to talk about anything that has to do with the work."
        case .behavioral where SpeechRules.personalIntro(q) || q.contains(" yourself "):
            return "I like building software that people really use, and I like to check that it works. I’m happy to go into any part of my background."
        case .behavioral where q.contains(" why "):
            return "Two things matter most to me here. The first is the problem itself, because I do my best work on something people really need. The second is the team, because I learn fastest from people who know more than I do."
        case .behavioral:
            return "The way I’d handle that is simple. First I’d find out what’s really going on, because the first explanation is often wrong. Then I’d agree on the smallest next step with the people involved, and check that it worked."
        case .conversation:
            return "That’s a fair question. Let me take it one step at a time, starting with the part I know best."
        case .coding:
            return "I’d start with the simplest solution that’s correct. I’d try it on a small example and on an empty input, and then look at how much time and memory it needs."
        case .design:
            return "I’d start with the simplest version that works, with one service, one database and a clear path for the data. Then I’d measure where it gets slow or breaks, and fix that part first."
        case .ml:
            return "I’d start with a simple baseline and a small set of real examples where I know the right answer. Then I’d change one thing at a time and see whether the results really improve."
        case .technical:
            return "I’d reason it through from the basics: which problem it solves, how it works underneath, and what it costs. Where I’m not certain of a detail, I’d rather say so and tell you how I’d check it."
        }
    }
}
