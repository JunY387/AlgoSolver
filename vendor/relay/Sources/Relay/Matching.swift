import Foundation

/// A question boiled down to what matters when it is compared with another one: the words that carry the meaning,
/// what kind of answer it wants, and whether it is about me or about the thing itself.
/// The field in which a word is meant, as in "What is a join in SQL?" or "In Python, what is a decorator?".
enum Field {
    /// The question without its field, and the words of which the answer has to know at least one. A field like "programming" says nothing more.
    static func split(_ question: String) -> (question: String,words: Set<String>)? {
        for (rule,rest,name) in [(last,1,2),(first,2,1)] {
            guard let found = rule.firstMatch(in:question,range:NSRange(question.startIndex...,in:question)),
                  let left = Range(found.range(at:rest),in:question), let field = Range(found.range(at:name),in:question),
                  let words = known[question[field].lowercased().replacingOccurrences(of:"-",with:" ")] else { continue }
            let text = question[left].trimmingCharacters(in:.whitespaces)
            return (text.hasSuffix("?") ? text : text + "?",words)
        }
        return nil
    }
    private static let known: [String:Set<String>] = {
        var all = [String:Set<String>]()
        for line in """
            database/databases/relational database/relational databases/sql/postgres/postgresql/mysql: database table row column query sql index
            python: python tuple dictionary class
            java/c plus plus: java class interface
            javascript/js: javascript class
            typescript: typescript javascript class
            fastapi/django/flask/a web framework: fastapi django framework
            c/c language/c programming: pointer malloc free compiler header struct
            machine learning/ml/deep learning/neural network/neural networks/data science: model train predict learn neural
            ai/an llm/llm/llms/large language model/large language models/language model/language models/transformer/transformers/nlp/generative ai: model token prompt llm agent
            rag/retrieval: retrieval chunk document embedding
            object oriented programming/oop/object oriented design: class object method inherit
            operating system/operating systems/os/concurrency/concurrent programming/multithreading: process thread memory kernel lock
            git/version control/github: git commit branch repository
            docker/containers: docker container image
            kubernetes: kubernetes
            react/reactjs: react component
            networking/network/networks/computer networks/computer networking/http: network tcp packet connection server
            statistics/stats/probability/hypothesis testing: statistic sample probability distribution test
            testing/software testing/unit testing/pytest/qa: test
            web development/web/web app/web apps/web application/web applications/backend/backend development: browser server http page request
            distributed systems/distributed system/system design: server request node replica service
            security/web security/computer security: token attack password encrypt key browser
            cloud/cloud computing/aws: cloud aws server
            hardware/circuit/circuits/electronics/digital design/digital logic/digital circuits/pcb design: circuit voltage signal clock pin resistor register logic state chip board
            manufacturing/production/quality control: yield line unit defect
            computer science/cs/programming/software/software development/software engineering/computer programming/coding/algorithms/data structures:
            """.split(separator:"\n") {
            let parts = line.split(separator:":",maxSplits:1), words = parts.count > 1 ? Phrasing.roots(String(parts[1])) : []
            for name in parts[0].trimmingCharacters(in:.whitespaces).split(separator:"/") { all[String(name)] = words }
        }
        return all
    }()
    private static let names = known.keys.sorted { ($0.count,$0) > ($1.count,$1) }.map { $0.replacingOccurrences(of:" ",with:"[ -]") }.joined(separator:"|")
    private static let place = "(?:in|within|when it comes to) (?:the (?:context|world|field) of )?(?:a |an |the )?"
    private static let last = try! NSRegularExpression(pattern:"^(.*?\\w)[,]? \(place)(\(names))\\s*[?.!]*\\s*$",options:.caseInsensitive)
    private static let first = try! NSRegularExpression(pattern:"^\\s*(?:(?:so|okay|and|now),? )?\(place)(\(names)),? (.*\\w.*)$",options:.caseInsensitive)
}

struct Phrasing {
    enum Want { case open, how, why, purpose, when, place, who, count, time, skill, event }
    enum Voice { case me, way, world }
    let words: Set<String>
    /// What it is about, common nouns such as "team" included.
    let nouns: Set<String>
    /// The words that name its subject.
    let subject: Set<String>
    /// The same words as they were said, one after the other.
    let spoken: [String]
    /// The words of a condition, like "in a multilingual setting".
    let condition: Set<String>
    let want: Want
    let voice: Voice
    let negated: Bool
    let figures: Set<String>
    /// "It", "that" or "the tests" mean whatever we were just talking about.
    let refers: Bool
    /// So does "the agent", as long as we are on one of my projects.
    let points: Bool
    /// It asks for something to be written in code.
    let code: Bool
    /// It opens with that request, like "Implement a hash table".
    let task: Bool
    /// It asks for something that happened, like "Tell me about a time you failed" or "How did you find the leak?".
    let past: Bool
    /// It is about my own work and not about how such work is done.
    let lived: Bool
    /// It asks what a thing is, like "What is a heap?".
    let defines: Bool
    /// "Which model?", "How fast?" and "Is there a cache?" ask about the thing we are talking about, not what such a thing is.
    let brief: Bool
    /// Yes or no is an answer, as for "Is the store real?".
    let closed: Bool
    /// "Have you ever written one?" asks what I have done, and "Do you know what it is?" does not.
    let tried: Bool
    /// "My question" is theirs.
    let theirs: Bool
    /// "The server" is the one we are talking about, and "a server" is any.
    let definite: Set<String>
    /// "Which database would you use?" wants a choice.
    let picks: Bool
    /// "Do we need a queue?" wants a yes or a no.
    let decides: Bool
    /// "What do people get wrong about caching?" and "Is caching hard?" want an opinion on it.
    let judges: Judged?
    enum Judged { case mistakes, proof, effort, cost, worth }
    /// The side of the subject that they want, like "test" in "How would you test a cache?" or "wrong" in "What is wrong with a cache?".
    let side: String?
    /// A "file lock" is a lock, and a "lock file" is a file. Nothing if the words don't stand together, as in "bias and variance".
    private let head: String?
    /// The words stand together after "a" or "the", so they are the name of a thing. "How do you review code?" names none.
    private let thing: Bool
    /// Words that stand right next to each other. "Hash table" names one thing and not two.
    private let joined: Set<String>
    /// The words as they are, before "LLM" and "model" count as the same.
    private let literal: Set<String>
    /// For every pair of opposites, which side it names, or which one first.
    private let sides: [Int:String]
    /// What is preferred and to what, like "rules" and "a model" in "Why rules and not a model?".
    private let choice: (first:Set<String>,second:Set<String>)?

    /// `names` are the projects and employers I have answers about.
    init(_ question: String,names: Set<String> = []) {
        let plain = Self.swap(Self.approach,in:Self.plain(question),with:" how do you ")
        figures = Self.figures(question)
        negated = plain.contains(" not ") || plain.contains(" never ")
        want = Self.want(plain)
        // "Have you heard of a heap?" wants to know what a heap is, and nothing about me.
        let wanted = Self.swap(Self.request,in:plain,with:" ")
        voice = want == .skill ? .me : Self.voice(wanted)
        refers = Self.found(Self.pointers,plain)
        points = refers || Self.found(Self.parts,plain)
        // "Do you write SQL queries?" asks what I can do.
        code = want != .skill && Self.found(Self.program,plain) && Self.found(Self.order,plain)
        task = Self.found(Self.assignment,plain)
        past = Self.found(Self.happened,plain)
        lived = past || Self.found(Self.mine,wanted)
        defines = voice == .world && Self.found(Self.definition,plain)
        brief = Self.found(Self.elliptic,plain)
        closed = Self.found(Self.yesOrNo,plain)
        tried = want == .skill && Self.found(Self.done,plain)
        theirs = Self.found(Self.belonging,plain)
        sides = plain.split(separator:" ").compactMap { Self.opposites[String($0)] }.reduce(into:[:]) { all,named in
            if all[named.pair]?.contains(named.side) != true { all[named.pair,default:""] += named.side }
        }
        var text = Self.swap(Self.skill,in:plain,with:" skill ")
        for (rule,word) in Self.phrases { text = Self.swap(rule,in:text,with:word) }
        let roots = Self.roots(text,names:names)
        spoken = roots.compactMap { $0 }
        let run = roots.drop { $0.map(Self.passing.contains) != false }.prefix { $0.map(Self.passing.contains) == false }
        head = run.count == spoken.filter { !Self.passing.contains($0) }.count ? run.last ?? nil : nil
        thing = head != nil && run.startIndex > 0 && ["a","an","the"].contains(text.split(separator:" ")[run.startIndex - 1])
        joined = Set(zip(roots,roots.dropFirst()).compactMap { a,b in
            guard let a, let b, !(a + b).contains(where:\.isNumber) else { return nil }
            return a < b ? a + " " + b : b + " " + a
        })
        literal = Set(text.split(separator:" ").compactMap { Self.root(String($0)) == nil ? nil : Self.stem(Self.irregular[String($0)] ?? String($0)) })
        side = Self.aside.lazy.compactMap { rule in
            rule.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)).flatMap { Range($0.range,in:text) }.flatMap { Self.root(String(text[$0]).trimmed) }
        }.first { !Self.neutral.contains($0) }
        let said = text.split(separator:" ").map(String.init)
        // "The main database" is the database.
        definite = Set(said.indices.filter { said[$0] == "the" }.compactMap { i in
            said[(i + 1)...].prefix(3).map(Self.root).prefix { $0 != nil }.compactMap { $0 }.first(where:Self.telling)
        })
        picks = Self.found(Self.choosing,plain)
        decides = voice != .me && Self.found(Self.deciding,wanted)
        judges = voice == .me ? nil : Self.judging.first { Self.found($0.rule,wanted) }?.about
        words = Set(spoken)
        nouns = words.filter { !Self.soft.contains($0) }
        subject = nouns.filter { !Self.generic.contains($0) }
        if let than = Self.preference.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)).flatMap({ Range($0.range,in:text) }) {
            func named(_ part: Substring) -> Set<String> { Set(part.split(separator:" ").compactMap { Self.root(String($0)) }).filter { !Self.soft.contains($0) } }
            // In "vector search over keyword search", only "vector" and "keyword" tell the two apart.
            let first = named(text[..<than.lowerBound]), second = named(text[than.upperBound...])
            choice = (first.subtracting(second),second.subtracting(first))
        } else { choice = nil }
        condition = Self.ending.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)).flatMap { Range($0.range,in:text) }.map { range in
            Set(text[range].split(separator:" ").compactMap { Self.root(String($0)) }).filter(Self.telling)
        } ?? []
    }

    /// Lower-case words between single spaces, with "1.8" and "90,000" in one piece.
    static func plain(_ text: String) -> String {
        // A bus is called CAN. In capitals it is no verb.
        let text = text.contains("CAN") && text.contains(where:\.isLowercase) ? text.replacingOccurrences(of:#"\bCAN\b"#,with:"canbus",options:.regularExpression) : text
        guard text.contains(where:\.isNumber) else { return " " + Engine.plain(text) + " " }
        let whole = text.replacingOccurrences(of:#"(\d),(\d{3})"#,with:"$1$2",options:.regularExpression)
            .replacingOccurrences(of:#"(\d)\.(\d)"#,with:"$1point$2",options:.regularExpression)
        return " " + Engine.plain(whole) + " "
    }
    /// The numbers in a text. "Two attempts" is the number 2.
    static func figures(_ text: String) -> Set<String> {
        Fact.figures(text,digits:true).union(text.normalized.split(separator:" ").compactMap { numerals[String($0)] })
    }
    /// "Why is it slow?" is not answered by why it is fast, nor "Why rules and not a model?" by why a model and not rules.
    func contradicts(_ other: Phrasing) -> Bool {
        if let choice, let theirs = other.choice, choice.first.isDisjoint(with:theirs.first),
           !choice.first.isDisjoint(with:theirs.second), !choice.second.isDisjoint(with:theirs.first) { return true }
        // "How does a file lock work?" is no question about a lock file.
        if thing, other.thing, head != other.head, words.subtracting(Self.passing) == other.words.subtracting(Self.passing) { return true }
        // Whoever names both sides also says which one comes first, as in "passed and then failed".
        return sides.contains { pair,side in other.sides[pair].map { $0 != side && $0.count == side.count } == true }
    }
    /// How many things both name.
    func shared(with other: Phrasing) -> Int {
        let both = words.intersection(other.words).filter(Self.telling)
        let pairs = joined.intersection(other.joined).filter { $0.split(separator:" ").allSatisfy { both.contains(String($0)) } }
        return both.isEmpty ? 0 : max(1,both.count - pairs.count)
    }
    /// Both are about the thing with the same whole name, like "a hard link" or "a call stack". "In Python" may stand in only one of them.
    func isNamed(like other: Phrasing) -> Bool {
        words.subtracting(Self.passing) == other.words.subtracting(Self.passing) && (head == nil || other.head == nil || head == other.head)
    }
    private static let passing = roots("exactly really actually basically simply quickly briefly again now like look make know use work good time thing ever even first")
    /// "What is retrieval?" asks for that word, and not for another one that often means the same.
    func says(_ other: Phrasing) -> Bool {
        literal.allSatisfy { word in other.literal.contains { $0 == word || $0.commonPrefix(with:word).count >= 4 } }
    }
    private static func want(_ s: String) -> Want {
        if found(skill,s) { return .skill }
        if found(reason,s) { return .why }
        if found(purpose,s) { return .purpose }
        // "A time when you failed" asks for a story and "When would you use it?" for a reason. Neither asks for a date.
        let s = swap(relative,in:s,with:" ")
        if found(event,s) { return .event }
        if found(count,s) { return .count }
        if found(time,s) { return .time }
        for word in s.split(separator:" ") {
            switch word {
            case "why": return .why
            case "how": return .how
            case "when": return .when
            case "where": return .place
            case "who": return .who
            default: continue
            }
        }
        return .open
    }
    private static func voice(_ s: String) -> Voice {
        let mine = found(own,s)
        if !mine, s.contains(" how do you ") || s.contains(" how are you ") || found(habitual,s) { return .way }
        if mine || found(did,s) || found(built,s) { return .me }
        return s.contains(" you ") || found(others,s) ? .way : .world
    }

    // MARK: Words
    /// The bare forms of plain words, with nil for one that says nothing.
    static func roots(_ plain: String,names: Set<String>) -> [String?] {
        let words = plain.split(separator:" ").map(String.init)
        return words.indices.map { i in root(words[i]).map { names.contains($0) && ordinary(words,i) ? $0 + "'" : $0 } }
    }
    /// A project may be called Focus and an employer Shell. "What should we focus on?" and "a shell script" mean neither of them.
    static func ordinary(_ words: [String],_ i: Int) -> Bool {
        let before = i > 0 ? words[i - 1] : "", after = i + 1 < words.count ? words[i + 1] : ""
        // "Which shell do you use?" means neither of them as well.
        return ["you","we","i","they","should","must","main","stay","keep"].contains(before) || ["which","what"].contains(before) && (after.isEmpty || after == "skill" || empty.contains(after)) || after == "on" && ["to","not","would","will","could","can","people","mostly","mainly","really","us","me","them"].contains(before)
            || ["a","an","the"].contains(before) && (after.isEmpty || empty.contains(after)) || ["a","an"].contains(before) && ["work","do","run","start","handle","execute","find","know","command","prompt"].contains(after) || words[i] == "shell" && after.hasPrefix("script") || words[i].hasSuffix("ing") || words[i].hasSuffix("ed")
    }
    /// What "Have you used Kafka or Google Cloud?" names, as it is written. My own name may stand before "you" or "your".
    static func named(in question: String) -> [String] {
        let asked = question.range(of:#"\byour?\b.*"#,options:[.regularExpression,.caseInsensitive]).map { String(question[$0]) } ?? question
        return name.matches(in:asked,range:NSRange(asked.startIndex...,in:asked)).compactMap { Range($0.range,in:asked).map { String(asked[$0]) } }
    }
    private static let name = try! NSRegularExpression(pattern:#"(?<=[a-z] )(?!I\b)[A-Za-z]*[A-Z][\w+#]*(?:[.-]\w+)*(?: [A-Z][\w+#]*(?:[.-]\w+)*)*"#)
    /// The bare form of a word, or nil when it says nothing about the subject.
    static func root(_ word: String) -> String? {
        let word = irregular[word] ?? numerals[word] ?? word
        guard !empty.contains(word) else { return nil }
        let bare = stem(word)
        return groups[bare] ?? bare
    }
    static func stem(_ word: String) -> String {
        // Timing closure and static timing analysis are not about time.
        guard word.count > 3, word != "timing", !word.contains(where:\.isNumber) else { return word }
        var w = word
        if w.hasSuffix("ies"), w.count > 4 { w = w.dropLast(3) + "y" }
        else if ["xes","ses","ches","shes"].contains(where:w.hasSuffix) { w.removeLast(2) }
        else if w.hasSuffix("s"), !["ss","us","is"].contains(where:w.hasSuffix) { w.removeLast() }
        if w.hasSuffix("eed") { w.removeLast() }
        for ending in ["ing","ed"] where w.hasSuffix(ending) && w.count > ending.count + 2 {
            w.removeLast(ending.count)
            if w.count > 3, let last = w.last, last == w.dropLast().last, last != "l", last != "s" { w.removeLast() }
            break
        }
        if w.hasSuffix("e"), w.count > 3 { w.removeLast() }
        return w
    }
    /// A word that names the subject.
    static func telling(_ word: String) -> Bool { !soft.contains(word) && !generic.contains(word) }
    /// Words that appear in all sorts of questions. They count for little next to a word that names the subject.
    static let soft = roots("""
        time use run find know hear familiar good well comfortable like think want go get make do say show see need look take tell work come happen choose pick select decide \
        build write create handle deal approach big much many long most main first new way thing part ever still already here one ask call talk discuss experience hard \
        different difference learn last year month week day right wrong next possible people person someone something anything everything start end small high low old \
        feel care real exactly put add bring set up out down off over now ready else other another both only too all but more less very again yet able minute hour \
        suddenly unexpectedly basically simply quickly briefly currently usually often commonly sometimes normally typically generally mainly mostly specifically personally honestly obviously probably \
        definitely clearly finally recently originally eventually directly completely totally entirely properly correctly roughly nearly possibly truly essentially particularly especially
        """)
    /// Of these, the ones that change what a program has to do.
    static let spans = roots("minute hour day week month year first last most small big high low old new")
    static let difference = root("difference")!
    /// Nouns that every project has. Two questions that share only these are not about the same thing.
    static let generic = roots("""
        team project work job role company model data system service test code user design interview school course class tool answer question number program app software \
        engineer engineering intern internship result skill
        """)
    static func roots(_ text: String) -> Set<String> { Set(text.split(separator:" ").compactMap { root(String($0)) }) }
    private static let empty = Set("""
        the a an what is this how do does you i we can me tell about as with in of to that are your when why by on would could please give from have has did us my for was \
        where which and there example describe at through walk explain be or it were they had not our so if then than them his her their who will am been being some any \
        just really actually those these should kind let mean means point purpose benefit advantage whether between s
        """.split(whereSeparator:\.isWhitespace).map(String.init))
    private static let irregular: [String:String] = {
        let table = """
            choose chose chosen|build built|write wrote written|make made|know knew known|hear heard|get got gotten|go goes went|take took taken|lead led|leave left|good better best|\
            bad worse worst|do did done|say said|think thought|keep kept|find found|break broke broken|show shown|give gave|deal dealt|hold held|hard hardest harder tough toughest \
            tricky trickiest difficult challenging|big biggest bigger largest large greatest|proud proudest|favorite favourite|run ran|come came|see saw seen|teach taught|catch caught|\
            win won|lose lost|speed sped|start began begin|grow grew|test tests tested testing|intern interns|schematic schematics|\
            label labelled labelling|cancel cancelled|model modelled modelling|tls https ssl|\
            api apis|cpu cpus|gpu gpus|mcu mcus|cli clis|sku skus
            """
        var all = [String:String]()
        for row in table.split(separator:"|") {
            let words = row.split(whereSeparator:\.isWhitespace).map(String.init)
            for word in words.dropFirst() { all[word] = words[0] }
        }
        return all
    }()
    static let numerals: [String:String] = {
        let small = "two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(separator:" ").enumerated().map { (String($1),String($0 + 2)) }
        let tens = "twenty thirty forty fifty sixty seventy eighty ninety".split(separator:" ").enumerated().map { (String($1),String(($0 + 2) * 10)) }
        return Dictionary(uniqueKeysWithValues:small + tens)
    }()
    private static let opposites: [String:(pair:Int,side:String)] = {
        let table = """
            slow slower slowest:fast faster fastest quick quicker|high higher highest:low lower lowest|good better best:bad worse worst|right:wrong|first:last final|increase raise:reduce decrease|\
            big bigger biggest large larger largest:small smaller smallest|hard harder hardest difficult:easy easier easiest|succeed success pass passes passed passing:fail fails failed failing failure failures|zero:one single|on:off|with:without|most:least|\
            before:after|get gets gain gains win wins won:lose loses lost|start:stop end|up:down|strength strengths:weakness weaknesses
            """
        var all = [String:(pair:Int,side:String)]()
        for (i,pair) in table.split(separator:"|").enumerated() {
            for (side,words) in zip("+-",pair.split(separator:":")) { for word in words.split(whereSeparator:\.isWhitespace) { all[String(word)] = (i,String(side)) } }
        }
        return all
    }()
    private static let groups: [String:String] = {
        let table = """
            deploy deployment|improve improvement|measure measurement|accurate accuracy|safe safely secure security|approve approval|leak leakage|store storage|\
            scale scalable scalability|responsible responsibility|review reviewer|detect detection|extract extraction|predict prediction|automate automation automatic|\
            integrate integration|normalize normalization|calibrate calibration|\
            conflict disagreement disagree debate pushback friction|failure fail mistake setback|lead leadership leader|collaboration collaborate teamwork teammate team colleague coworker|\
            slow fast latency performance optimize p99 optimization speed|customer user client|rag retrieval retriever|evaluate evaluation eval metric assess|ai ml llm model|\
            background yourself resume introduction introduce|choose pick select decide decision choice|use using|build make create write develop|\
            difference versus vs differ compare comparison|know hear familiar aware|percent percentage|millisecond ms|graduate graduation|hackathon competition|\
            avoid prevent stop|number figure|check verify validate verification validation|bug defect|trust believe rely|example instance|allow let permit|class course|\
            calculate compute|block blocker|guess assumption|reliable robust reliability|production live
            """
        var all = [String:String]()
        for row in table.split(separator:"|") {
            let words = row.split(whereSeparator:\.isWhitespace).map { stem(irregular[String($0)] ?? String($0)) }
            for word in words { all[word] = words[0] }
        }
        return all
    }()

    // MARK: Patterns, all on lower-case words between single spaces
    private static func rule(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern:pattern) }
    private static func found(_ rule: NSRegularExpression,_ s: String) -> Bool { rule.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) != nil }
    private static func swap(_ rule: NSRegularExpression,in s: String,with word: String) -> String {
        rule.stringByReplacingMatches(in:s,range:NSRange(s.startIndex...,in:s),withTemplate:word)
    }
    /// "How comfortable are you with SQL?", "Have you used Docker?" and "Do you know C?" all ask what I can do.
    private static let skill = rule("(?<! how)(?<! what)(?<! why)(?<! when)(?<! where)(?<! who) (?:how (?:comfortable|familiar|experienced|good|strong|handy|confident|fluent|proficient|skilled) are you (?:with|in|at|on)|are you (?:comfortable|familiar|good|experienced|handy|confident|fluent|proficient|skilled) (?:with|in|at|on)|" +
        "have you (?:ever |already )*(?:worked|built (?:anything|something)|used|written|programmed|coded|done (?:anything|something))(?: with| in| on)?|" +
        "do you (?:know(?! what| how| why| if| who| where| when| the)|use|(?:write|code|program)(?: in)?(?! (?:down|up|a|an|the|your|this|that|it) )|have (?:any |much )*experience (?:with|in))|" +
        "(?:what is|tell (?:me|us) (?:(?:a bit|a little|more) )?about) your (?:experience|background) (?:with|in|using|working with)(?! (?:a|an|the|your|this|that|it|them|people|others|teams?|customers|clients) )|what (?:have|did) you (?:done|do|built|build|made|make|written|write) (?:with|in|on)|how good is your|how is your(?= (?:\\w+ ){1,3}$)|" +
        "(?:how|where) (?:have|did|do) you (?:used|use)(?! (?:a|an|the|your|this|that|it) )(?= (?:\\w+ ){1,4}$)|how much (?=\\w+ have you written)|how much experience (?:do you have|have you had) (?:with|in)|(?<=^ )(?:ever (?:used|tried|worked with)|any experience (?:with|in))|" +
        "tell me about your(?= (?!work |job |internship |project |research |past |previous )(?:\\w+ ){1,3}experience $)) ")
    private static let reason = rule(" (?:what made you|what is the reason|for what reason|how come|what led you) ")
    private static let purpose = rule(" what (?:is|are) the (?:point|purpose|use|benefit|advantage) of | what (?:is|are|do|does) .* for $| why (?:do|does|would) (?:you|we|one|people|anyone|i) (?:need|use|want) ")
    private static let relative = rule(" (?:time|situation|case|project|moment|place|one) (?:when|where) | when (?=(?:would|should|does|might|could) |\(habit) )")
    /// "When do you use a heap?" is about people in general.
    private static let habit = "do (?:you|we|i|people|engineers|developers|teams) (?:use|need|want|choose|pick|prefer)"
    private static let habitual = rule(" when \(habit) ")
    private static let count = rule(" how (?:many|much|big|large) (?!.*\\bcost)")
    private static let time = rule(" how (?:long|often|old) ")
    private static let ending = rule("(?<=\\w) (?:in|for|with|without|under|using|across|inside|within|during|if|when|on|at|by|from|than|after|before|as|like) " +
        "(?!(?:in|for|with|without|under|using|across|inside|within|during|if|when|on|at|by|from|than|after|before|as|like) )(?:\\w+ ){1,5}$")
    private static let event = rule(" (?:what if|what about when|(?:what|anything) (?:happens|would happen|will happen) (?:if|when|to)) ")
    private static let request = rule("^ (?:(?:can|could|would|will) you (?:please |just |briefly |quickly )*(?:explain|describe|tell me|tell us|walk me through|talk about|walk us through|give me|remind me|define|say)|" +
        "do you know (?=what|how|why)|are you able to explain|tell me|tell us|i would like to know|i want to know|i am curious|help me understand|" +
        "have you (?:ever )?(?:heard|come across)(?: of| about)?|what (?:do you know|can you (?:tell me|tell us|say)) about)\\b")
    private static let others = rule(" (?:do|does|would|should|can|could) (?:people|engineers|teams|companies|developers|we|they|one|someone) ")
    private static let own = rule(" (?:your|yours|yourself) ")
    private static let did = rule(" (?:did|have|were|are|do|had|was) you ")
    private static let built = rule(" the (?:agent|tool|judge|search|app|project|system|checks|fix|fixes|paper|reviewer|internship|hackathon) ")
    private static let pointers = rule(" (?:it|its|they|them|those|these|this|(?<! (?:a|an|any|one|some|the) \\w{1,20} )that) (?!(?:role|job|position|company|team|internship|opportunity|field|industry|summer|year|you|we|i) )" +
        "| the (?:questions?|tests?|code|data|results?|team(?! (?:that|who|behind) )|project|tool|system|app|model|bug|users?|numbers?|checks?|fix|fixes|(?:\\w+est|most \\w+) part|problem|error|errors|threshold|limits?|database|idea) |^ (?:(?:so|and|but|then) )*did you \\w+ $")
    private static let parts = rule(" the (?:agent|agents|agent s|complexity|search|searches|prompts?|reviewers?|rules?|loop|queries|query|answer key|key|judge|judges|ranking|weights?|index|cache|budget|dashboards?|alarms?|costs?|latency|delay) | here $| (?:is|are|was|were) there (?!an? difference|any difference)" +
        // "Which model did you use?" and "Did you use a cache?" mean the project we are on.
        "| (?:which|what) (?:\\w+ ){1,3}(?:did|do|were|are) you (?:use|using|choose|pick|run|train|need) | did you (?:use|need|train|try|consider) |^ (?:so )?what (?:is|was) the (?:stack|memory|throughput) $")
    private static let program = rule(" (?:sql|function|query|script|program|code) ")
    private static let order = rule(" (?:write|implement|find|group|count|compute|return|parse|read|calculate|code) ")
    private static let assignment = rule("^ (?:(?:can|could|would) you |please |now |let s )*(?:implement|code|program|write)(?: up| me| us)? ")
    private static let happened = rule(" (?:a|another|one|the last) (?:time|situation|case|moment|example)(?: of a time)? (?:when |where |that )?(?:you (?!would|could|should|might|can)|a |an |the |your |some|things |it )" +
        "| (?:did|were|had|was) you | have you (?:ever|actually|really) (?!used|worked|written|programmed|coded|heard)| (?:tell me|tell us|talk) about (?:a|an|the|one|some) (?:\\w+ ){1,4}you (?:did|had|made|built|caught|found|fixed|wrote|ran|solved|used) ")
    private static let mine = rule(" (?:have you|you (?:have|had|did)|your|yours|yourself) ")
    private static let definition = rule("^ (?:what (?:is|are|was|were) (?:a |an |the )?(?:\\w+ ){1,3}|what (?:does|do) (?:a |an |the )?(?:\\w+ ){1,3}mean |define (?:\\w+ ){1,4})$")
    private static let elliptic = rule("^ (?:(?:so|and|but|well|then) )*(?:(?:which|what (?:kind|sort|type) of) (?:\\w+ ){1,2}|what (?!is |are |was |were |does |do |did |has |have |would |could |should |can |will |if |about |else |happens |happened |next |now |exactly )(?:\\w+ ){1,2}|" +
        "how (?!come )\\w+ |why (?:a |an |the )?(?:\\w+ ){1,2})$|^ (?:(?:so|and|but|well|then) )*(?:is|are|was|were) there (?!an? difference |any difference )")
    private static let done = rule(" have you (?:ever |already |actually |really )*(?:worked|built|used|written|programmed|coded|done|made|run|tried|designed) | ever (?:used|tried|worked|written|built) ")
    private static let belonging = rule(" (?:my|mine|our|ours) ")
    private static let choosing = rule("^ (?:(?:so|and|but|well|then) )*(?:which |what (?:kind|sort|type) of |what (?:\\w+ ){1,2}(?:would|should|could|can) (?:you|we|i|one) )")
    private static let deciding = rule("^ (?:(?:so|and|but|well|then) )*(?:(?:is|are|was|were|does|do|did|should|shall|may|might) (?!you (?:know|remember) )|(?:can|could|would|will) (?!you )|" +
        "(?:can|could|would|will) you (?:please |just |ever |really |actually )*(?:use|need|pick|choose|add|build|show|write|implement|code|make|draw) |how new (?:is|are) )")
    /// "Why is it hard?" and "What is the hardest part?" want the same, "Is it worth it?" does not.
    private static let judging: [(about: Judged,rule: NSRegularExpression)] = {
        let often = "(?:(?:can|could|might|may|does|do|usually|often|people|things) )*", so = "(?:so |really |even )?", why = " why (?:is|are|was|were) (?:\\w+ ){1,4}", yes = "^ (?:(?:so|and|but|well|then) )*(?:is|are) (?:\\w+ ){1,5}"
        return [
            (.mistakes,rule(" what (?:do|does|did) (?:most |many |some )?(?:people|person|engineers|developers|teams|beginners|students) (?:often |usually |always )?(?:get|misunderstand|miss|forget|underestimate) " +
                "| (?:what|where) \(often)go(?:es)? wrong | (?:where|how|when) (?:can|could|might|may|does|do|would) (?:\\w+ ){1,5}?go wrong | what (?:is|s) \(so)(?:wrong|bad) (?:with|about) | what are the (?:\\w+ )?(?:problems|risks|dangers|pitfalls) (?:with|of|in) | what (?:is|are|was|were) the worst (?:things?|parts?) |\(why)bad ")),
            (.proof,rule(" how (?:do|would|can|could|did) (?:you|we|i|one) (?:know|tell|prove|make sure|ensure) (?:that |if |whether )?(?:\\w+ ){1,5}(?:works?|worked|(?:is|are|was|were) (?:right|correct)) " +
                "| how (?:do|would|can|could) (?:you|we|i|one) get (?:\\w+ ){1,4}right | how (?:is|are|was|were|should|can|could|would) (?:\\w+ ){1,5}?(?:be )?(?:tested|checked|verified) ")),
            (.effort,rule("\(why)(?:hard|difficult|tricky) | how (?:hard|difficult|easy|tricky) (?:is|are|was|were) | what (?:is|s) \(so)(?:hard|difficult|tricky) (?:with|about) | what (?:is|are|was|were) the (?:hardest|hard|easiest|trickiest) (?:things?|parts?) |\(yes)(?:hard|difficult|easy|tricky) $")),
            (.cost,rule("\(why)(?:slow|expensive|big) |\(yes)(?:slow|fast|expensive|cheap) $| (?:how much|what) (?:do|does|did|would|will|can) (?:\\w+ ){1,6}cost ")),
            (.worth,rule("\(why)(?:good|popular|useful|important) | how (?:good|bad|useful|important) (?:is|are) | how do you feel about | what do you think (?:of|about) " +
                "| what (?:is|s|are|would be|could be) \(so)(?:better|worse|faster|safer|cheaper|good|great) (?:than|with|about) | what (?:is|are|was|were) the best (?:things?|parts?) |\(yes)(?:safe|dangerous|worth it|a good idea|a bad idea|overrated|necessary) $"))
        ]
    }()
    /// "What is the best way to undo a commit?" is "How do you undo a commit?".
    private static let approach = rule(" what (?:is|s|would be) (?:the |a )(?:(?:best|right|good|easiest|simplest|proper|usual|normal|typical|standard) )?way to (?!\\w+ (?:with )?you )")
    private static let yesOrNo = rule("^ (?:(?:so|and|but|well|then) )*(?:is|are|was|were|does|do|did|has|have|had) (?!you know |you remember )")
    /// "How would you test it?" asks for a test and "What did you learn from it?" for what I learned.
    private static let aside = [
        rule("(?<= how (?:would|do|did|can|could|should|will) (?:you|we|i|one|they|people) (?:usually |normally |actually |even |best |go about )?)(?!usually |normally |actually |even |best |go about )\\w+ "),
        rule("(?<= what (?:did|do|would|could|can) (?:you|we|i|one) )(?:learn|change|improve|like|hate|miss|regret) "),
        rule("(?<= what (?:makes|does|is) (?:a |an |the |your )?)(?:good|great|bad|strong|poor|weak) ")]
    /// These say no more than "do".
    private static let neutral = roots("do go use handle deal approach explain describe define think know get work see say call tell mean feel involve happen")
    private static let preference = rule(" (?:and not|but not|instead of|rather than|over|(?:better|worse|faster|slower|safer|cheaper|more|less)(?: \\w+)? than|beats?|replaced?) ")
    private static let phrases: [(NSRegularExpression,String)] = [
        (rule("(?<= )have you written "),""),(rule("(?<= skill )((?:\\w+ ){1,3})experience $"),"$1"),(rule(" before $")," "),(rule(" an? before and after ")," comparison "),(rule(" cut offs? ")," cutoff "),
        (rule(" (?:kind|sort) of ")," "),(rule(" under the hood | in general | in your own words | (?:the )?mechanism ")," "),
        (rule(" fine tun(?:e|ed|ing) ")," finetune "),(rule(" ma(?:ke|de|king) sure ")," check "),(rule(" look(?:ing)? up ")," search "),
        (rule("(?<= (?:do|does|did|can|could|would|should) )(?:(?:most|many|some) )?(?:engineers|developers|teams|companies|programmers|beginners) "),"people "),
        (rule(" decision (?=trees? )")," decision"),(rule(" mean time between failures? ")," mtbf "),(rule(" (left|right|inner|outer|full|cross) (?:outer )?(?=joins? )")," $1join "),(rule(" can(?:bus)? bus ")," canbus "),(rule(" shell (?=script)")," bash "),(rule(" (react|vue) js ")," $1 "),(rule("(?<! node)(?<! next) js ")," javascript "),(rule(" (?:large )?language model(?=s? )")," llm"),
        (rule(" how (?:big|large) (?:is|was) (?:the|your) (?:team|group) (?=(?:that|who|behind|on|at|for|in) )")," how many people ")
    ]
}

/// Finds the prepared answer to a question that is worded differently. A rare word that both share says more than several common ones.
struct Matcher {
    struct Match {
        let record: Record
        /// Close enough to show at once. Otherwise it is a draft for the model, or for me when the model is late.
        let sure: Bool
        let score: Double
        let lead: Double
        /// Both name the same subject and want the same kind of answer.
        let whole: Bool
        /// They want the opposite, as with "Why should we not hire you?" and my answer to why they should.
        let opposite: Bool
    }
    private var records = [Record]()
    /// `defines` says that the answer was prepared for "What is it?".
    private var known = [(figures:Set<String>,words:Set<String>,defines:Bool)]()
    private var forms = [(record:Int,text:Phrasing)]()
    /// Every prepared answer with the ways to ask for it.
    private(set) var asked = [(record:Record,forms:[Phrasing])]()
    private var places = [String:[Int]]()
    private var weight = [String:Double]()
    private var rarest = 1.0
    /// Names of projects and employers. An answer about one is no answer about another.
    private(set) var names = Set<String>()
    /// The same names as they are written.
    private(set) var spelled = [String]()

    init(_ all: [(record:Record,forms:[String])]) {
        var seen = [String:Int](), written = Set<String>(), lower = Set<String>()
        // A name is written with a capital wherever it stands, and a topic is called by it.
        for text in all.flatMap(\.forms) {
            let parts = text.split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init), small = parts.map { $0.lowercased() }
            for (i,word) in parts.enumerated() {
                if word.first?.isUppercase == false { if !Phrasing.ordinary(small,i) { lower.insert(word) } }
                else if i > 0, word.contains(where:\.isLowercase) { written.insert(word) }
            }
        }
        let topics = Set(all.compactMap(\.record.card?.topic).flatMap { $0.split(separator:" ").map(String.init) })
        spelled = written.intersection(topics).filter { !lower.contains($0.lowercased()) }.sorted()
        let names = Set(spelled.compactMap { Phrasing.root($0.lowercased()) })
        self.names = names
        let read = all.spread { record,texts in
            let text = (texts + [record.body]).joined(separator:" ")
            return (forms:texts.map { Phrasing($0,names:names) },figures:Phrasing.figures(text),words:Phrasing.roots(Phrasing.plain(text)))
        }
        asked = zip(all,read).map { ($0.record,$1.forms) }
        // My own saved answer comes first. A card with the same question would only cancel it out.
        let own = Set(asked.filter { $0.record.card == nil }.flatMap { $0.forms.map(\.words) })
        for ((record,phrasings),read) in zip(asked,read) {
            let at = records.count
            records.append(record)
            var words = Set<String>()
            for form in phrasings where !form.words.isEmpty {
                words.formUnion(form.words)
                if record.card != nil, own.contains(form.words) { continue }
                for word in form.words { places[word,default:[]].append(forms.count) }
                forms.append((at,form))
            }
            for word in words { seen[word,default:0] += 1 }
            known.append((read.figures,words.union(read.words),phrasings.first?.defines == true))
        }
        // With a handful of answers no word would look rare.
        let count = Double(max(records.count,200)) + 1
        weight = seen.mapValues { log(count / (Double($0) + 0.5)) }
        rarest = log(count / 0.5)
    }
    /// A question as it is meant when I have these projects and employers.
    func read(_ question: String) -> Phrasing { Phrasing(question,names:names) }
    /// "Tell me about a project you are not proud of" wants the opposite of what this answer says. In a longer question
    /// a "not" may belong to anything.
    func opposes(_ question: String,_ record: Record) -> Bool {
        let last = read(SpeechRules.parts(question).last(where:SpeechRules.isQuestion) ?? question)
        guard last.negated, question.split(separator:" ").count <= 12, let at = records.firstIndex(where:{ $0.id == record.id }) else { return false }
        return asked[at].forms.max { $0.words.intersection(last.words).count < $1.words.intersection(last.words).count }?.negated == false
    }
    /// Whether a question or an answer here has this word.
    func uses(_ word: String) -> Bool { known.contains { $0.words.contains(word) } }
    var vocabulary: Set<String> { known.reduce(into:[]) { $0.formUnion($1.words) } }
    /// The project or employer that a topic is named after, if it is.
    func name(of topic: String) -> Set<String> { names.intersection(topic.normalized.split(separator:" ").compactMap { Phrasing.root(String($0)) }) }

    /// `subject` is the topic we are on, which is what "it" and "the tests" mean. With `onWork` it is a project or a task, and "the server" is a part of it.
    /// Only answers of the kinds that `fits` allows count.
    /// "What is overfitting in machine learning?" has the answer to "What is overfitting?", if that one is about machine learning.
    func best(_ question: String,about subject: String? = nil,onWork: Bool = false,fits: (Kind) -> Bool = { _ in true }) -> Match? {
        let whole = closest(question,about:subject,onWork:onWork,fits:fits)
        guard whole?.sure != true, let (bare,field) = Field.split(question) else { return whole }
        let asked = read(bare)
        guard asked.voice != .me, !asked.lived, let match = closest(bare,about:subject,onWork:onWork,fits:fits), match.sure, let at = records.firstIndex(where:{ $0.id == match.record.id }),
              field.isEmpty || !known[at].words.isDisjoint(with:field.subtracting(asked.words)) else { return whole }
        return match
    }
    private func closest(_ question: String,about subject: String?,onWork: Bool,fits: (Kind) -> Bool) -> Match? {
        let asked = read(question)
        guard !asked.words.isEmpty else { return nil }
        var found = [Int:Weighed]()
        for at in Set(asked.words.flatMap { places[$0] ?? [] }) {
            let form = forms[at]
            guard fits(records[form.record].kind) else { continue }
            let value = score(asked,form.text,of:form.record,about:subject,onWork:onWork)
            // Of two wordings that fit equally well, the one that says the same counts.
            if value.score > 0, found[form.record].map({ (value.score,value.same ? 1 : 0,value.whole ? 1 : 0) > ($0.score,$0.same ? 1 : 0,$0.whole ? 1 : 0) }) != false { found[form.record] = value }
        }
        let ranked = found.sorted { ($0.value.score,$1.key) > ($1.value.score,$0.key) }
        guard let first = ranked.first else { return nil }
        let next = ranked.dropFirst().first?.value, score = first.value.score, lead = score - (next?.score ?? 0)
        // One subject or number that my answer never mentions, like "in a hospital" or "in 2 seconds", makes it another question. Then the model decides.
        // It also has to be well ahead of the next one, or they may mean that. Only the very same question needs no distance.
        guard score >= 0.45, lead >= 0.1 || (first.value.same && next?.same != true) else { return nil }
        let sure = score >= 0.6 && asked.subject.isSubset(of:known[first.key].words)
        return Match(record:records[first.key],sure:sure,score:score,lead:lead,whole:first.value.whole,opposite:opposes(question,records[first.key]))
    }
    private func weighed(_ word: String) -> Double { ((weight[word] ?? rarest) * (Phrasing.soft.contains(word) ? 0.3 : Phrasing.generic.contains(word) ? 0.6 : 1)).stepped }

    /// "Tell me about a day at Shell" is about the company, whatever the question bank knows about a shell. "How does a shell work?" is not.
    func namesMine(_ question: String) -> Bool {
        let words = Phrasing.plain(question).split(separator:" ").map(String.init)
        return words.indices.contains { i in
            Phrasing.root(words[i]).map(names.contains) == true && !Phrasing.ordinary(words,i)
        }
    }
    private typealias Weighed = (score:Double,whole:Bool,same:Bool)
    private func score(_ asked: Phrasing,_ form: Phrasing,of record: Int,about subject: String?,onWork: Bool) -> Weighed {
        let both = asked.words.intersection(form.words)
        let telling = asked.shared(with:form)
        func sum(_ words: Set<String>) -> Double { words.reduce(0) { $0 + weighed($1) } }
        // A word that the prepared question lacks can change what is asked, however common it is, and most of all when both share a single subject.
        // Only a condition at the end leaves the rest of the question as it was.
        let missing = asked.words.subtracting(form.words).reduce(0) {
            $0 + (max(weighed($1),telling > 1 && Phrasing.soft.contains($1) ? 0.9 : 3) * (asked.condition.contains($1) ? 0.5 : 1)).stepped
        }
        let common = sum(both), fit = Self.fit(asked,form)
        var score = common / (common + missing + 0.5 * sum(form.words.subtracting(asked.words)))
        let same = asked.words == form.words && asked.want == form.want && asked.voice == form.voice && (telling > 0 || asked.theirs == form.theirs)
        if telling == 0, !same { score = min(score,0.5) }
        score *= fit
        // An answer that contains the number they named goes before one that does not.
        if !asked.figures.isSubset(of:known[record].figures) { score *= 0.8 }
        if (asked.code || asked.task) != (records[record].kind == .coding), !same { score *= 0.5 }
        if !asked.words.intersection(names).isSubset(of:known[record].words) { score *= 0.4 }
        if telling < 2, asked.refers {
            let here = subject.map { subject in records[record].card.map { Engine.covers(subject,$0.topic) } == true } == true
            score = !here ? score * 0.5 : fit >= 0.8 ? min(1,score * 1.15) : score
        }
        // What is left of another question is a draft for the model.
        if turns(asked,into:form,of:record,sharing:telling,about:subject,onWork:onWork) { score = min(score,0.59) }
        return (score,asked.nouns == form.nouns && fit == 1,same)
    }
    /// Small differences that make it another question, however many words both share.
    private func turns(_ asked: Phrasing,into form: Phrasing,of record: Int,sharing telling: Int,about subject: String?,onWork: Bool) -> Bool {
        if asked.negated != form.negated || asked.contradicts(form) { return true }
        // While we talk about a project or a task, this says something about others, or about such things in general.
        let away = onWork && form.voice != .me && subject.flatMap { subject in
            records[record].card.map { Engine.covers(subject,$0.topic) || !name(of:subject).isDisjoint(with:name(of:$0.topic)) }
        } != true
        // What such a thing is does not say which one it is here, or whether there is one. "Why Docker?" is the same as "Why do people use Docker?".
        if asked.brief, !form.brief, away || asked.want != .why || ![.why,.purpose].contains(form.want) { return true }
        // Code for "per test" is no code for "per day". The model can still name the prepared program.
        if asked.task || asked.code, asked.nouns != form.nouns || !asked.words.subtracting(form.words).isDisjoint(with:Phrasing.spans) { return true }
        // What people get wrong about it, or how to know that it works, is more than what it is.
        if asked.judges != nil, asked.judges != form.judges { return true }
        if telling < 2 {
            // Whether we need a queue, or which one, is more than what it is.
            if asked.decides && !asked.task && !form.decides || asked.picks && !form.picks { return true }
            // "What would you check first?" wants more than the yes or no that "Did the checks work the first time?" gets.
            if asked.voice == .way, !asked.closed, form.closed { return true }
            // "What is Python?" is not answered by the difference between two things in Python.
            if asked.defines, !asked.nouns.isEmpty, asked.nouns.isSubset(of:form.condition) { return true }
        }
        // "What does the server do?" means the one we are talking about. "The difference between the mean and the median" is always the same.
        if away, !asked.definite.isSubset(of:form.definite), !asked.words.contains(Phrasing.difference) { return true }
        // Whether I have written one is more than what it is, and so is the answer to "What is it?".
        if asked.want == .skill, form.want != .skill && form.voice == .world || asked.tried && known[record].defines { return true }
        // How to test it or what is wrong with it is more than what it is.
        if let side = asked.side, !form.words.contains(side) { return true }
        // They want to hear what happened, and this says how it is done.
        if asked.past, !form.lived { return true }
        // "What is a heap?" is not answered by how I deal with one, or by what makes a good one. "What is Orion?" is answered by my story about it.
        // "What is a function?" is not about function calling either, though "call" says little in other questions.
        if asked.defines, asked.side != form.side || asked.nouns != form.nouns || !asked.isNamed(like:form) || form.voice != .world || form.closed || !asked.says(form) || (records[record].kind == .behavioral && asked.subject.isDisjoint(with:names)) { return true }
        // "How do you measure success?" is not answered by how I did it at one company.
        // What I did with two tools answers any question about how well I know one of them.
        let apart = asked.voice != form.voice && asked.voice != .way && form.voice != .way, skills = asked.want == .skill && form.want == .skill
        if telling <= 2, !skills, asked.lived != form.lived || apart, !form.subject.isSubset(of:asked.words) { return true }
        // With a single subject, everything else has to agree as well.
        return telling < 2 && (apart || !skills && asked.nouns != form.nouns)
    }
    /// How far an answer to one kind of question also answers the other kind.
    private static func fit(_ a: Phrasing,_ b: Phrasing) -> Double {
        guard a.want != b.want, a.judges == nil || a.judges != b.judges else { return 1 }
        let pair = Set([a.want,b.want])
        // "What is it for?", "Why do we need it?" and "What is it?" get the same answer.
        if pair == [.purpose,.open] || pair == [.purpose,.why] { return 1 }
        if pair.contains(.skill) { return 0.8 }
        // "How does it work?" is close to "What is it?", but "How would you raise the yield?" is not "What is the yield?".
        if pair == [.how,.open] { return (a.voice == .world) == (b.voice == .world) ? 1 : 0.75 }
        return pair == [.how,.purpose] ? 0.75 : 0.55
    }
}

extension Double {
    /// Rounded to about a millionth. The words of a set come in another order each time the app starts, and only sums of such
    /// steps are the same in any order. Otherwise two answers that fit equally well would change places from one day to the next.
    var stepped: Double { (self * 1_048_576).rounded() / 1_048_576 }
}

extension Array {
    /// The same as `map`, on several cores. Reading a thousand cards one after the other would hold up the window for a second.
    func spread<T>(_ transform: (Element) -> T) -> [T] {
        guard count > 40 else { return map(transform) }
        return [T](unsafeUninitializedCapacity:count) { places, filled in
            let first = places.baseAddress!
            DispatchQueue.concurrentPerform(iterations:count) { i in (first + i).initialize(to:transform(self[i])) }
            filled = count
        }
    }
}

/// The prepared answers, or the knowledge cards, that have most in common with a question. A long spoken question shares few words
/// with the one I prepared, so this is only a guess: the model decides whether one of them fits, and the first may stand in for it.
struct Shortlist {
    struct Near {
        let record: Record
        let score: Double
        /// It shares more than small words like "old" with the question.
        let solid: Bool
    }
    /// Words and neighbouring pairs of words, with how often each occurs.
    private struct Bag {
        var count = [String:Double]()
        var size = 0.0
        init(_ texts: [[String]]) {
            for words in texts {
                size += Double(words.count)
                for word in words + Shortlist.pairs(words) { count[word,default:0] += 1 }
            }
        }
        /// More of the same word counts less and less, and in a long text it counts for less.
        func share(of word: String,mean: Double) -> Double {
            guard let n = count[word] else { return 0 }
            return n * 3 / (n + 2 * (0.5 + 0.5 * size / mean))
        }
    }
    private struct Entry {
        let record: Record
        /// How it is asked for, with its topic, and what the answer says.
        let asked: Bag, said: Bag
        let forms: [Set<String>]
        let wants: Set<Phrasing.Want>
        /// The projects and employers it mentions.
        let names: Set<String>
    }
    private let entries: [Entry]
    private let weight: [String:Double]
    private let names: Set<String>
    private let meanAsked: Double, meanSaid: Double

    init(_ matcher: Matcher) {
        self.init(matcher.asked.map { ($0.record,$0.forms.map(\.spoken),Set($0.forms.map(\.want))) },names:matcher.names)
    }
    /// A knowledge card is found by its title and its keywords.
    init(cards: [Record],names: Set<String>) {
        self.init(cards.map { ($0,([$0.title] + $0.tags.components(separatedBy:CharacterSet(charactersIn:",\n"))).map(Self.words),[]) },names:names)
    }
    private init(_ all: [(record:Record,forms:[[String]],wants:Set<Phrasing.Want>)],names: Set<String>) {
        self.names = names
        entries = all.spread { record,forms,wants in
            let asked = Bag(forms + [Self.words(record.card?.topic ?? "")]), said = Bag(record.body.sentences.map(Self.words))
            return Entry(record:record,asked:asked,said:said,forms:forms.map(Set.init),wants:wants,
                         names:names.filter { asked.count[$0] != nil || said.count[$0] != nil })
        }
        var seen = [String:Double]()
        for entry in entries { for word in Set(entry.asked.count.keys).union(entry.said.count.keys) { seen[word,default:0] += 1 } }
        // A word that only one of them has counts as 1, however many there are.
        let count = Double(max(entries.count,1)), rarest = log(1 + (count - 0.5) / 1.5)
        weight = seen.mapValues { (log(1 + (count - $0 + 0.5) / ($0 + 0.5)) / rarest).stepped }
        meanAsked = max(1,entries.reduce(0) { $0 + $1.asked.size } / count)
        meanSaid = max(1,entries.reduce(0) { $0 + $1.said.size } / count)
    }
    /// Whether any question or answer has every word of this.
    func knows(_ text: String) -> Bool { Self.words(text).allSatisfy { weight[$0] != nil } }
    private static func words(_ text: String) -> [String] { words(text,names:[]) }
    private static func words(_ text: String,names: Set<String>) -> [String] { Phrasing.roots(Phrasing.plain(text),names:names).compactMap { $0 } }
    private static func pairs(_ words: [String]) -> [String] { zip(words,words.dropFirst()).map { $0 < $1 ? $0 + " " + $1 : $1 + " " + $0 } }

    /// How much more the first one shares with the question than the next, where one rare word counts about 1.
    static func lead(_ ranked: [Near]) -> Double { (ranked.first?.score ?? 0) - (ranked.dropFirst().first?.score ?? 0) }
    /// `subject` is the project "it" and "that" mean when the question names none.
    func rank(_ question: String,about subject: Set<String> = []) -> [Near] {
        let asks = Phrasing(question)
        var want = [String:Double]()
        for words in question.sentences.map({ Self.words($0,names:names) }) { for word in words + Self.pairs(words) { want[word] = weight[word] ?? 0 } }
        let words = Set(want.keys.filter { !$0.contains(" ") }), named = words.intersection(names)
        let meant = named.isEmpty ? subject.intersection(names) : named
        return entries.compactMap { entry -> Near? in
            var score = want.reduce(0) { $0 + ($1.value * (entry.asked.share(of:$1.key,mean:meanAsked) + 0.55 * entry.said.share(of:$1.key,mean:meanSaid))).stepped }
            guard score > 0 else { return nil }
            // One wording that has many of the words says more than several that have one each.
            score += entry.forms.map { $0.intersection(words).reduce(0) { $0 + (want[$1] ?? 0) } }.max() ?? 0
            if !meant.isEmpty, meant.isDisjoint(with:entry.names) { score *= 0.6 }
            if !entry.wants.isEmpty, !entry.wants.contains(asks.want) { score *= 0.85 }
            return Near(record:entry.record,score:score,solid:words.contains { !Phrasing.soft.contains($0) && (entry.asked.count[$0] != nil || entry.said.count[$0] != nil) })
        }.sorted { $0.score > $1.score }
    }
}

// MARK: - What was heard

/// The recognizer writes a name it does not know with words it does know, like "Lumida" for "Lumeda" or "pie torch" for "PyTorch".
/// The names of my work are found by their sound. Tools have a list of what was really written for them in a test with several voices.
struct Hearing {
    private typealias Name = (written:String,sound:[Character])
    private let names: [Name]
    /// These mean something as they are, because the notes or the question bank use them.
    private let words: Set<String>

    init(names: [String] = [],words: Set<String> = []) {
        self.names = Self.heard(names)
        self.words = words
    }
    /// Anything shorter sounds like too many other words.
    private static func heard(_ names: [String]) -> [Name] {
        names.map { ($0,sound([$0])) }.filter { $0.1.count >= 4 }
    }

    /// The text with the names as they are written. `called` is what they call me.
    func read(_ text: String,called: [String] = []) -> String {
        var text = text
        for (pattern,name) in Self.tools { text = pattern.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:name) }
        let names = names + Self.heard(called)
        guard !names.isEmpty else { return text }
        var parts = text.split(separator:" ",omittingEmptySubsequences:false).map { Part(String($0)) }, at = 0
        while at < parts.count {
            if let (count,name) = name(at,in:parts,among:names,mine:called) {
                parts.replaceSubrange(at..<at + count,with:[Part(before:parts[at].before,word:name,after:parts[at + count - 1].after)])
            }
            at += 1
        }
        return parts.map { $0.before + $0.word + $0.after }.joined(separator:" ")
    }
    private struct Part {
        var before = "", word = "", after = ""
        init(before:String,word:String,after:String) { (self.before,self.word,self.after) = (before,word,after) }
        /// "(Lumeda's," is the word "Lumeda" with something before and after it.
        init(_ text:String) {
            guard let first = text.firstIndex(where:{ $0.isLetter || $0.isNumber }), let last = text.lastIndex(where:{ $0.isLetter || $0.isNumber }) else { before = text; return }
            before = String(text[..<first]); word = String(text[first...last]); after = String(text[text.index(after:last)...])
            for ending in ["'s","’s"] where word.lowercased().hasSuffix(ending) { word.removeLast(2); after = ending + after }
        }
    }
    /// How many words from here on are one of the names, and which one.
    private func name(_ at: Int,in parts: [Part],among names: [Name],mine: [String]) -> (Int,String)? {
        var best: (count:Int,name:String,far:Int)?
        for count in 1...4 where at + count <= parts.count {
            let part = parts[at..<at + count]
            // A name does not reach over a comma.
            guard part.allSatisfy({ !$0.word.isEmpty }), part.dropLast().allSatisfy({ $0.after.isEmpty }) else { break }
            let joined = part.map(\.word).joined().lowercased(), sound = Self.sound(part.map(\.word))
            if count == 1, names.contains(where:{ $0.written.lowercased() == joined }) { return nil }
            let before = at > 0 ? parts[at-1].word.lowercased() : "", next = at + count < parts.count && part.last!.after.isEmpty ? parts[at + count].word.lowercased() : ""
            let odd = part.contains { !knows($0.word) }
            let person = count == 1 && isPerson(at,in:parts,next:next)
            for name in names where abs(name.sound.count - sound.count) <= 2 && (!person || mine.contains(name.written)) {
                // The end of "at Lumeda" runs into the name, as in "a tlumeda".
                let joins = odd && name.sound.count >= 6 && sound.first == "t" && sound.dropFirst().elementsEqual(name.sound)
                let far = joins ? 0 : Self.distance(name.sound,sound), long = name.sound.count >= 8
                let fits = switch far {
                // "Did you find a remedy?" has an article, and a name has none, unless it is "the Lumeda project".
                case 0: long || joins || (odd ? count > 1 || !Self.articles.contains(before) || Self.things.contains(next) : Self.places.contains(before) && next.isEmpty)
                case 1: odd && name.sound.count >= (count == 1 ? 6 : 8) && name.sound.first == sound.first && Self.links.contains(before)
                case 2: long && odd && Self.links.contains(before)
                default: false
                }
                if fits, best.map({ far < $0.far }) ?? true { best = (count,name.written,far) }
            }
        }
        return best.map { ($0.count,$0.name) }
    }
    /// "Hi, this is Klove.", "I'm here with Klove." and "Klove will take over." are about somebody, and not about a project called Clove.
    private func isPerson(_ at: Int,in parts: [Part],next: String) -> Bool {
        let earlier = parts[..<at].suffix(2).map { $0.word.lowercased() }, before = earlier.last ?? ""
        let starts = at == 0 || !parts[at-1].after.isEmpty && ".?!:;".contains(parts[at-1].after.last!) || Self.starters.contains(before)
        return Self.introduced.contains(before) || Self.introducing.contains(earlier.joined(separator:" ")) || starts && (parts[at].after.hasPrefix(",") || Self.acts.contains(next))
    }
    private static let introduced: Set<String> = ["hi","hello","hey","thanks","am","i'm","i’m","colleague","manager","boss","friend","lead","mr","mrs","ms","dr"]
    private static let introducing: Set<String> = ["name is","name's","this is","here with","talk with","speak with","meet with","meeting with","work with","working with"]
    private static let starters: Set<String> = ["so","and","but","because","also","then","now","today","later"]
    private static let acts: Set<String> = ["will","has","is","was","from","here","wants","asked","told","said","says","who","can","joined","joins","would","runs","leads","works","might","should","and"]
    /// So does "aren't", which is never written as one word there.
    private func knows(_ word: String) -> Bool { word.contains("'") || word.contains("’") || (Phrasing.root(word.lowercased()).map(words.contains) ?? true) }
    private static let articles: Set<String> = ["a","an","the","any","no","this","that","some"]
    private static let things: Set<String> = ["project","app","application","team","company","startup","code","search","system","paper","tool","website","demo","internship"]
    /// A name stands after these, as in "at Lumeda" or "How did you test Lumeda?".
    private static let places: Set<String> = ["at","about","of","with","for","join","joined"]
    private static let links = places.union(["in","on","from","to","the","your","is","does","did","was","use","used","using","test","tested","build","built","leave","left","and","like","call","called"])

    /// Consonants that are easy to mix up count as the same, and all vowels do. "Lumeda", "Lometa" and "loom ada" sound alike.
    static func sound(_ words: [String]) -> [Character] {
        var s = words.map { word in
            Self.spellings.reduce(word.lowercased().map { digits[$0] ?? String($0) }.joined().filter { $0.isASCII && $0.isLetter }) { $0.replacingOccurrences(of:$1.0,with:$1.1) }
        }.joined()
        // The last "e" of "trace" is silent.
        if s.hasSuffix("e"), let second = s.dropLast().last, !"aeiouy".contains(second) { s.removeLast() }
        var sound = [Character]()
        for letter in s {
            guard let heard = same[letter] ?? Optional(letter), heard != "h", sound.last != heard else { continue }
            sound.append(heard)
        }
        return sound
    }
    private static let spellings = [("tch","x"),("sh","x"),("ch","x"),("ph","f"),("gh",""),("qu","k"),("x","ks"),("ce","se"),("ci","si"),("cy","sy")]
    private static let digits: [Character:String] = ["2":"two","3":"three","4":"four","5":"five","6":"six","7":"seven","8":"eight","9":"nine"]
    private static let same: [Character:Character] = ["e":"a","i":"a","o":"a","u":"a","y":"a","d":"t","b":"p","v":"f","z":"s","c":"k","g":"k","q":"k"]
    static func distance(_ a: [Character],_ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var last = row[0]; row[0] = i + 1
            for j in b.indices { (last,row[j+1]) = (row[j+1],min(row[j+1] + 1,row[j] + 1,last + (a[i] == b[j] ? 0 : 1))) }
        }
        return row[b.count]
    }

    /// What was written for a tool, and the tool. A space also stands for a hyphen. Ordinary words only count where nothing but a tool fits, as in "Have you used Docker?".
    /// "The cube needs a battery" and "a Raspberry Pi tests every unit" stay as they are.
    private static let tools: [(NSRegularExpression,String)] = [
        ("(?<!\\b(?:a|very|the|really) )\\b(?:fast|faust|fost) a?api\\b","FastAPI"), ("\\bnext (?:js|jase|chase|jays)\\b|\\bnick'?s js\\b","Next.js"), ("\\b(?:no|nore|node) (?:js|ajs|jase)\\b","Node.js"),
        ("\\b(?:pidantic|pard antig|p[yi]e? dantic)\\b|(?<=\\b(?:what is|what's|use|used|using|know|does) )pedantic\\b|\\bpedantic(?= (?:checks?|validates?|validation|models?|schemas?|library)\\b)","Pydantic"),
        ("\\b(?:(?:a|an|us|just) )?(?:async|sync|synth|syn|sink|sin|cent|st\\.?) ?pg\\b|\\b(?:us|just) in pg\\b","asyncpg"),
        ("\\bpost ?(?:\\w+ )?\\w* ?(?:sql|ql|q l)\\b","PostgreSQL"), ("\\bpost,? ?(?:guz|gers|giz|gaz|gus|agers|curse|gress?|grass|gris|grez|grease)\\b|(?<=\\b(?:what is|use|used|using|know) )posters\\b","Postgres"),
        ("\\b(?:pg|p g|p\\. ?g\\.) ?(?:vector|victor)\\b","pgvector"), ("\\bsql alchemy\\b","SQLAlchemy"),
        ("\\b(?:a limbic|a lambig|alamebic|a lembic)\\b|(?<=\\b(?:does|use|used|using|with|know|is) )olympic\\b(?! \\w*(?:game|team|medal|sport|athlet))","Alembic"),
        ("\\b(?:aws|oz|all'?s|orz|ors|o'?s|jaws|jaw's) (?=(?:lambda|glue|athena)\\b)|\\boars\\b","AWS "), ("\\b(?:a |the )?a?slamda\\b|\\ba islamda\\b","AWS Lambda"),
        ("\\b(?:a thema|afina)\\b","Athena"), ("(?<=\\b(?:use|used|using|what is|what's) )(?:darker|doca|doctor|dogger)(?= ?[?.!]|$)","Docker"), ("(?<=\\b(?:use|used|using) )(?:gid|geet|get|good)(?= ?[?.!]|$)","Git"),
        ("(?<!raspberry )\\b(?:pie|pi|py|par) tests?\\b|\\bpitest\\b","pytest"), ("\\blang ?chain\\b","LangChain"), ("\\b(?:lang|land) gra(?:ph|f)\\b|\\blangraf\\b","LangGraph"), ("\\bl?lama index\\b","LlamaIndex"),
        ("(?<=\\b(?:use|used|using|what is|what's) )face(?= ?[?.!]|$)","FAISS"), ("\\bhogging face\\b","Hugging Face"), ("(?<=\\b(?:use|used|using|what is|what's|built|build) )(?:drag|rack)(?= ?[?.!]|$)","RAG"),
        ("\\b(?:cuban|tuban|gibber|kuber|cuber) ?(?:eats|needs|netties|nettis|nets|netes)\\b|(?:(?<=\\b(?:what is|what's|use|used|using|know|with|about) )(?:cooper|cube|cuba) ?(?:eats|needs)|\\b(?:cooper|cube|cuba) ?(?:netties|nettis|nets|netes))\\b|\\bkubernates\\b","Kubernetes"), ("\\bpine co(?:ne|mb)\\b","Pinecone"),
        ("\\bnumb? ?(?:pie|py|pi|pai)\\b|\\bnumbi\\b|\\bnam pi\\b","NumPy"), ("\\b(?:pie|pi|par|py) torch\\b|(?<=\\b(?:use|used|using|know|is) )my torch\\b|\\bpitorch\\b","PyTorch"),
        ("\\b(?:thicket|sicket|sick it|secret|psychic|side kit|sikkid|secured|sci ?kit) learn\\b","scikit-learn"), ("\\bc plus plus\\b","C++"),
        ("(?<![-.`])\\bj\\.? ?s\\.? ?o\\.? ?n\\b","JSON"), ("\\bj\\.? ?t\\.? ?a\\.? ?g\\b|\\bjt[il]g\\b|\\bjtlg\\b","JTAG"), ("\\b(?:i|ice|eye) squared? [cz]\\b|\\bi ?2 ?[cz]\\b","I2C"),
        ("(?<=\\b(?:use|used|using|over|is|about) )your? (?:art|aunt|out)(?= ?[?.!]|$)","UART"), ("\\b(?:acic|a sick)(?= ?[?.!]|$)","ASIC"), ("\\b(?:lgm|algium|aldeum|jaltium)\\b|(?<=\\b(?:use|used|using|know|with|about|is) )all [gt]m(?= ?[?.!]|$)","Altium"),
        ("\\bvery (?:log|lord)\\b|\\bverlog\\b|(?<=\\b(?:what is|used|use|know|does|written) )very long(?= ?[?.!]|$)","Verilog"), ("\\b(?:mad ?lab|mat lab|maclab)\\b","MATLAB"), ("\\bbrown out\\b","brownout"),
        ("\\bgraph ql\\b","GraphQL"), ("\\bswift ?ui\\b|\\bswift (?:2i|too high|movie)\\b","SwiftUI"), ("\\bx code\\b","Xcode"), ("\\bbee ?tree\\b","B-tree"), ("\\bci ?cd\\b","CI/CD"), ("\\bbm 25\\b","BM25"), ("\\bweb ?r[td]c\\b","WebRTC"),
        ("\\bic[dg] ?10\\b","ICD-10"), ("\\b(?:in|en) h[ae]i?y?nn?e?s\\b","NHANES"), ("\\b(?:snow ?med|snoomed|gnomed|snoned|synomed|snowd)\\b","SNOMED"),
        ("\\bhi(?:ck|g) ?(?:picks|pigs)\\b|\\bpig pigs\\b","HCPCS"), ("\\b(?:dig ?extra'?s|dykstra'?s|dijkstras|digst?ra'?s|digit ?stra'?s|ditch extra'?s) (?=algorithm\\b)","Dijkstra's "),
        ("\\b(?:fenic|fenneck?|fenig|fenwig|phoenic|fen wick) tree\\b","Fenwick tree"), ("\\b(?:levenstein|le?i?vinstein|lev ?ench? ?(?:teen|team|stein))\\b","Levenshtein"), ("\\bcock'?s (?=(?:model|regression)\\b)","Cox "),
        ("\\b(?:web|wed|wet|wid) ?hooks\\b|\\bweb books\\b","webhooks"), ("\\bweb hook\\b","webhook"), ("\\bwe[bd] ?soc(?:ket|cer)(s?)\\b","WebSocket$1"), ("\\bht[db]p\\b","HTTP"),
        ("(?<=\\b(?:what is|what's|handle|enable) )(?:cause|cores|course)(?= ?[?.!]|$)","CORS"), ("\\b(?:(?:our|a|an) )?(?:o auth|oh auth|ooth|orth)\\b|(?<=\\b(?:what is|what's|use|used|using|know|with|does) )(?:an )?oath\\b","OAuth"),
        ("\\b(?:githug|jit hub)\\b|(?<=\\b(?:on|to|from|use|used|using|know|your|with|is) )gee?t ?hub\\b","GitHub"), ("\\b(?:rhodis|rad[iu]z|rhadis|radis|reddis)\\b","Redis"),
        ("\\bgr[aei]+(?:ff?|v)[ae]nn?a\\b","Grafana"), ("\\blow ra[hw]?\\b","LoRA"), ("\\bjava script\\b","JavaScript"), ("\\btype script\\b","TypeScript")
    ].map { (try! NSRegularExpression(pattern:$0.replacingOccurrences(of:" ",with:"[ -]"),options:.caseInsensitive),$1) }
}
