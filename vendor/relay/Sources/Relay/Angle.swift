import Foundation

/// What a short remark wants from the answer we are on. It decides what I can say at once and how the model replies.
enum Angle: String, Codable, CaseIterable {
    /// "What's the time complexity?"
    case cost
    /// "What about an empty array?"
    case edge
    /// "Why a hash map?" or "How would you store the logs?"
    case detail
    /// "You could use a heap here." or "There's a bug in line three."
    case hint
    /// "That seems too good to be true."
    case doubt
    /// "Sorry, I didn't follow that."
    case again
    /// A statement nobody went on from, so they are waiting for me.
    case remark

    /// A few sentences at most, so the answer it belongs to stays in view above it.
    var brief: Bool { self != .hint }

    /// True whatever the details turn out to be, so I can say it before anything has been checked.
    func opener(_ kind: Kind) -> String {
        switch (self,kind) {
        case (.cost,_): "Let me count the work step by step."
        case (.edge,_): "Let me run that case through it."
        case (.detail,.coding): "Let me go back to that part of the code."
        case (.detail,_): "Let me take that part on its own."
        case (.hint,_): "That helps, thank you. Let me work it in."
        case (.doubt,.coding): "Let me check it with a small example."
        case (.doubt,.behavioral): "That’s a fair question. Let me separate what was measured from what it proves."
        case (.doubt,_): "Let me double-check that. I’d rather correct it than defend it."
        case (.again,_): "Of course. Let me put it more simply."
        case (.remark,_): "I see what you mean."
        }
    }
    /// Follows the opener when no model has answered in time. It claims nothing about me or about the solution.
    func fallback(_ kind: Kind) -> String {
        switch (self,kind) {
        case (.cost,_): "For the time, I look at how often each element is touched. For the memory, I look at what has to be kept until the end."
        case (.edge,_): "First I’d see what comes out, and then whether that’s the right answer. If it isn’t, I’d handle that case at the very start."
        case (.detail,.coding): "What matters is what goes in, what comes out, and why the step is needed. If I leave it out, one of my examples should fail."
        case (.detail,_): "I’d look at what it stores, who reads it, and what happens when it fails. Then I’d pick the simplest option that covers those three."
        case (.hint,.coding): "I’d ask what the idea saves, time or memory. Then I’d change only the part it touches and run the same example again."
        case (.hint,_): "I’d go back to where that changes the picture, and correct the part it affects."
        case (.doubt,.coding): "I’d trace one normal input and one empty input, and compare each result with what I expect."
        case (.doubt,.behavioral): "A number like that holds for the test and the data behind it, and I wouldn’t claim more than that. The next step would be to repeat it under the same conditions."
        case (.doubt,_): "I’d go back to the definition and try it on a small case. If the two don’t agree, I’d look it up before relying on it."
        case (.again,_): "Put simply, it does one job, and every other part is there to keep that job correct. Which part should I go back to?"
        case (.remark,_): "I’m happy to go into more detail on that, and I’d also like to hear how your team looks at it."
        }
    }
    func instructions(_ kind: Kind) -> String {
        switch (self,kind) {
        case (.cost,_): "Give the time and the space cost of the solution we are discussing in the first sentence, then the one reason that decides it. Name the worst case if it differs. No code."
        case (.edge,_): "Say what happens in that case and whether the solution handles it. Only if it has to change, show the changed lines in one fenced block."
        case (.detail,.coding): "Explain that one point about the solution the way I would say it out loud. No code unless they ask for it."
        case (.detail,_): "Answer that one part: what I would choose, why, and what could go wrong with it. Go into the real mechanism. In words, no code."
        case (.hint,.coding): "They gave me a hint or a correction. Say in one sentence what it changes and why it helps, or politely why it does not fit. Then give the updated code in one fenced block. Keep every earlier constraint."
        case (.hint,_): "They gave me a hint or a correction. If they are right, correct my earlier answer in the first sentence and go on from there. If it does not fit, say politely why."
        case (.doubt,.coding): "They doubt the solution. Walk one small example through it. If there is a mistake, say so first and show the corrected lines in one fenced block."
        case (.doubt,_): "They doubt what I said, and they may be right. Never defend it beyond what is known. For a number about my work, say where it comes from, how it was measured and what it does not show, only as far as the notes go. Where the notes leave something open, say so in half a sentence and how I would check it. If my earlier statement was wrong or too strong, correct it in the first sentence."
        case (.again,_): "They did not follow. Say it again in simpler words, with one concrete case if that makes it clearer. Do not repeat the same sentences."
        case (.remark,_): "This was a statement, and now they are waiting for me. React to what they actually said. Answer the concern or the expectation behind it, or connect it to something real from my notes. If it was about the team or the role, say what interests me about it and ask one short question."
        }
    }
    func length(_ kind: Kind) -> String {
        switch (self,kind) {
        case (.cost,_): "Two short sentences."
        case (.edge,_), (.detail,.coding), (.again,_), (.remark,_): "One or two short sentences, the answer first."
        case (.hint,.coding): "One or two sentences on the idea, then the code, then one short line for its complexity."
        case (.hint,_), (.detail,_), (.doubt,_): "Two or three short sentences, at most 45 words, the answer first."
        }
    }
    /// What the answer on screen already says about its cost, word for word. It can be read out at once.
    static func cost(in answer: String, for question: String) -> String? {
        let prose = answer.components(separatedBy:"```").enumerated().filter { $0.offset.isMultiple(of:2) }.map(\.element).joined(separator:"\n")
        // Judged line by line, because "O(n)." in the middle of a line can look like the end of a sentence.
        let lines = prose.components(separatedBy:.newlines).map(\.trimmed).filter { line in
            line.range(of:#"\bO\([^)]+\)|\b(constant|linear|quadratic|logarithmic) (time|space|memory)\b"#,options:[.regularExpression,.caseInsensitive]) != nil
        }
        guard !lines.isEmpty, lines.count <= 3 else { return nil }
        let asksSpace = question.normalized.range(of:#"\b(space|memory)\b"#,options:.regularExpression) != nil
        let asksTime = question.normalized.range(of:#"\b(time|fast|slow|long)\b"#,options:.regularExpression) != nil
        let about: (String,String) -> Bool = { $0.range(of:$1,options:[.regularExpression,.caseInsensitive]) != nil }
        let wanted = asksSpace && !asksTime ? lines.filter { about($0,#"\b(space|memory|extra)\b"#) } : lines
        let text = (wanted.isEmpty ? lines : wanted).joined(separator:" ")
        return text.count <= 260 && Opening.usable(text) ? text : nil
    }
}

extension SpeechRules {
    /// Words people put in front when they cut in. What they want to know comes after them.
    private static let cutIns = ["let me stop you there","let me stop you for a second","can i stop you there","can i stop you for a second","sorry to interrupt","sorry to cut you off","sorry to jump in",
        "before you go on","before you continue","before you move on","before we move on","before we go on","if i can jump in","can i jump in","let me interrupt you","let me jump in",
        "just to clarify","to clarify","just to be clear","just so i understand","quick question","one quick question","just a quick question","real quick","hold on a second","hold on","hang on a second","hang on",
        "wait a second","wait a minute","wait","one second","one sec","i m sorry","sorry","excuse me","go back","back up a second"]
    private static let softLeads = ["so","ok","okay","and","but","um","uh","well","actually","hm","hmm","yeah","yes","no","right","sure","also","then","now","oh","ah","i see","got it","great","good","cool","nice","perfect","interesting","thanks","thank you",
        "makes sense","that makes sense","fair enough","by the way","just curious","i m just curious","i m curious","out of curiosity","just out of curiosity","honestly","to be honest","i mean","like","maybe","perhaps","alright","all right"]
    /// The remark without what leads into it: "Sorry, wait, so why a hash map?" is "why a hash map".
    static func core(_ text: String) -> String {
        var s = text.normalized + " "
        let leads = cutIns + softLeads
        while let lead = leads.first(where:{ s.hasPrefix($0 + " ") }) {
            let rest = String(s.dropFirst(lead.count + 1))
            guard !rest.trimmed.isEmpty else { break }
            s = rest
        }
        return s.trimmed
    }
    /// "Wait, …" or "Let me stop you there": they want an answer now, not once I have finished.
    static func interrupts(_ text: String) -> Bool {
        if Mandarin.spoken(text) { return Mandarin.interrupts(text) }
        let s = text.normalized + " "
        return cutIns.contains { s.hasPrefix($0 + " ") }
    }
    static func has(_ s: String,_ pattern: String) -> Bool { rule(pattern).firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) != nil }
    /// What stands after the first place where the pattern fits.
    static func rest(of s: String,after pattern: String) -> String? {
        rule(pattern).firstMatch(in:s,range:NSRange(s.startIndex...,in:s)).flatMap { Range($0.range,in:s) }.map { String(s[$0.upperBound...]).trimmed }
    }
    static func replacing(_ pattern: String,in s: String,with text: String = "") -> String {
        rule(pattern).stringByReplacingMatches(in:s,range:NSRange(s.startIndex...,in:s),withTemplate:text)
    }
    /// Reading a long pattern takes longer than using it, so every one is read once.
    private static func rule(_ pattern: String) -> NSRegularExpression {
        patterns.object(forKey:pattern as NSString) ?? {
            let rule = try! NSRegularExpression(pattern:pattern)
            patterns.setObject(rule,forKey:pattern as NSString)
            return rule
        }()
    }
    private static let patterns = NSCache<NSString,NSRegularExpression>()
    private static func any(_ patterns: String...) -> String { patterns.joined(separator:"|") }
    /// Words that lead away from the code or the design to me, my work, the job or the interview itself.
    private static let personal = any(
        #"\b(apple|company|companies|team|teammates?|colleagues?|career|internships?|university|school|college|computer science|salary|visa|relocat\w*|start date|graduat\w*|resume|hobby|hobbies|weekend|projects?|interview|at work|outside (of )?(work|school))\b"#,
        // In a design a job can fail, a task can run in the background and a node has a degree.
        #"\b(your|this|a new|full time|current|last|previous|dream) job\b(?! (fail|run|is|was|does|take|crash)\w*)|\b(about the job|job (offer|title|description))\b|\b(your|this|the) role\b(?! (of|does|based))|\b(this|open|for the) position\b|\b(your|a) degree\b(?! of)|\byour (\w+ )?(background|major|experience|strengths?|weakness\w*|biggest|proudest|favou?rite|goals?|plans?|own work|work|day|process)\b"#,
        #"\b(have you ever|a time (when|you|that)|you ve (had|worked|done|seen|built)|you (last|learn|learned|usually|normally|typically|generally|disagree|disagreed)|in general)\b"#,
        #"\b(about|introduce|describe|see) yourself\b|\b(hire|pick|inspires?|motivates?) you\b|\bmakes you (unique|different|special|stand out|want|a good|the right)\b|\b(interested in|motivat\w*|proud|disagreements?|handle (conflict|pressure|feedback)|conflicts? with|deal with (feedback|pressure|conflict)|(tight|several|multiple|your) deadlines?|you (legally )?authori[sz]ed to|to work (here|for us|with us)|(know|think) about us)\b"#,
        #"\b(questions? (do you have )?for (me|us)|you d like to (add|ask|know|share)|would you like (some|more|a break|to (stop|take|move|continue|ask|hear|know))|(okay|ok|alright|fine) (with|for) you|(hear|see) (me|us|my)|still there|(short|quick) break)\b"#)
    /// A question about a term itself, which stands on its own. "What does that variable mean" does not.
    private static let definition = #"^(what (is|s|are|does) (a|an|the difference)\b|how (does|do|is|are) (an? |the )?(?!it\b|that\b|this\b|they\b|these\b|those\b|your\b|you\b|we\b|i\b)[\w ]{3,} (work|works|implemented)( internally| underneath| under the hood| in (java|python|c|go|swift|javascript|typescript|linux|sql|postgres\w*))?$|what happens when you (type|enter|open|visit)\b|what (does|is) the \w+ (keyword|operator|statement|protocol|command|theorem|principle)\b|define\b|have you (used|worked with)\b)"#

    /// How a remark relates to the answer we are on. Nil when it opens something new.
    static func angle(_ text: String,after prior: Kind?) -> Angle? {
        if Mandarin.spoken(text) { return Mandarin.angle(text,after:prior) }
        guard let prior, !switchesTopic(text), !newProblem(text), !largeBuild(text) else { return nil }
        let s = core(text)
        let count = s.split(separator:" ").count
        guard count > 0, count <= 24 else { return nil }
        if didNotFollow(s) { return .again }
        if hint(s,after:prior) { return .hint }
        // "How do you test your code at Shell?" is about my work, not about this solution.
        guard !has(s,personal) && !has(text,#"\bat (?!(Step|Line|Index|Node|Time)\b)[A-Z][a-z]+"#) || doubts(s) else { return nil }
        if prior == .coding, !has(s,definition) {
            // "Can you do better than n squared?" asks for another solution, not for a remark about this one.
            if improves(s) || spokenChange(text) || has(s,#"\b(write|rewrite|implement|change|modify|update|refactor|optimi[sz]e|add|fix)\b"#) { return nil }
            if has(s,costs) { return .cost }
            if doubts(s) { return .doubt }
            if count <= 18, has(s,edges), has(s,#"^(what|how|does|do|will|would|can|could|is|are|did|if|have|should|say|suppose|any|and)\b"#) { return .edge }
            if count <= 18, has(s,parts) { return .detail }
            return nil
        }
        if doubts(s) { return .doubt }
        // Another design, a coding task or a question about me or a model is not a part of this design.
        if prior == .design, count <= 18, !has(s,definition), !has(s,#"\b(write|code|implement|function|query|array|linked list|binary (search )?tree|matrix|anagrams?|palindromes?|strings?|integers?)\b|\b(design|build) (a|an)\b"#),
           leansOnContext(text) || !elsewhereKind(text,s),
           wantsDetail(text) || has(s,#"^(how|what|why|where|when|which|who|does|do|is|are|can|could|would|should|will|did|if)\b"#) { return .detail }
        return nil
    }
    /// The words belong to another kind of question. "The model" or "your prompt" is still a part of this design.
    private static func elsewhereKind(_ text: String,_ s: String) -> Bool {
        switch classify(Engine.canonical(text),raw:text,prior:nil) {
        case .behavioral, .coding: true
        case .ml: !has(s,#"\b(the|your|this|that|an?) (\w+ )?(model|prompt|agent|index|retrieval|evaluation|embeddings?)\b"#)
        default: false
        }
    }
    private static let costs = #"\bcomplexit(y|ies)\b|\bbig o\b|\brun ?time\b(?! (error|exception|check))|\brunning time\b|\b(worst|best|average) case\b|\bamorti[sz]ed\b|\bo of \w+|^how (fast|slow|expensive|efficient) (is|are|would|will|does)\b|\bhow (much|many) (extra )?(memory|space|time(?! (do|did|would|will|can|have) (you|we)\b)|passes|comparisons|operations|steps|iterations)\b|^how long (does|would|will) (it|that|this|the \w+|your \w+) (take|run)\b(?! you\b)|\b(constant|linear|quadratic|logarithmic|exponential) (time|space|memory)\b|\bscale (with|to)\b|^(what|how) about (the |its )?(memory|space|time|speed|running time)( usage)?$|^(is (this|that|it)|(this|that|it) (is|s|runs in|takes)) (still |also |really |actually |just |only |basically )*(n (squared|log|cubed|times|to)|log n|quadratic|linear|constant|cubic|exponential|logarithmic)\b"#
    private static let edges = #"\b(empty|null|nil|none|zero|negatives?|duplicates?|duplicated|repeated|repeats?|one (element|item|line|number|node|character)|single (element|item|line|number|node|character)|only one|odd|even number|overflow|sorted|unsorted|unique|distinct|invalid|missing|malformed|broken|not found|doesn t exist|no (answer|solution|match|matches|pair|pairs|result|results|such)|ties?|tied|huge|very (large|long|big)|edge cases?|corner cases?|unicode|whitespace|uppercase|floats?|cycles?|disconnected|the same|(giga|tera)bytes?|(million|billion) (lines|rows|items|elements|numbers)|is a (million|billion)|fit in memory|bigger than memory|larger than memory|concurrent|at the same time|at once|(two|multiple|several|many) threads|out of order)\b"#
    /// Words that point at the solution. "Explain the CAP theorem" or "What does REST stand for?" do not.
    private static let parts = any(
        #"\blines? (\d+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|twenty)\b"#,
        #"\b(first|second|third|last|next|inner|outer|this|that|the|your|these|those) (line|loop|loops|variable|variables|function|condition|check|return|branch|step|part|block|call|index|counter|pointer|pointers|method|helper|dictionary|hash ?map|map|set|stack|queue|heap|array|list|recursion|base case|invariant|test|tests|if|while|for)\b"#,
        #"^why (a|an|the|did you (use|choose|pick|go with|sort|start|return|initiali[sz]e|need|store|check|loop|write|put|call|set|keep)|do you (need|use|sort|return|check|store|loop|start|initiali[sz]e|call|set|keep)|(is|are|does) (it|that|this|the|there|your|you (using|sorting|storing|keeping|checking|starting|returning|looping|calling))|not|use|using|sort|return|start|that|this|it|so|two|one|plus|minus|n)\b|^why$|^why not\b|^how come\b"#,
        #"\bwhat (does|is|are|do|s|would) (that|this|it|these|those|the \w+( \w+)?) (do|doing|for|mean|there for|used for|here|return|store|hold|represent|stand for)\b|\bwhat (does|do|would) (?!you\b|we\b|they\b)\w+ (do|return|store|hold|represent)\b"#,
        #"\b((walk|talk|take) (me|us) through|explain)( (it|that|this|your|(how|what|why) (it|that|this|your|you)|(the|an) (code|solution|logic|idea|approach|algorithm|loop|steps?|example)|line by line)\b|$)"#,
        #"^how (does|do|did|is|are|would|will|can) (it|that|this|they|the (code|solution|function|loop|algorithm|map|set|dictionary|heap|stack|queue|pointers?|window|recursion|index|cache|test|tests)|your \w+|(you|we) (know|make sure|(test|verify|prove|check|debug|trace)( (it|that|this|the|your|these|those)\b|$)))\b"#,
        #"^(do|did|would) (you|we) (really |actually |even |still )?(need|have to)\b|^(what|which) data structures?\b|^where (do|does|is|are|would|did) (you|we|it|that|this|the)\b|^what s \w+ (for|doing)$"#,
        #"^(is|does|will|would|can|could) (it|that|this|your (code|solution|function|approach)|the (code|solution|function|loop|order))\b|\b(correct|stable|thread safe|deterministic|readable|optimal)\b|\btest(s|ed|ing)?( cases?)?\b"#)
    /// It asks for the code on screen to be changed or done another way.
    static func changes(_ text: String) -> Bool { codeChange(text) || spokenChange(text) || improves(text) }
    /// Asks for a different solution. The answer needs the code we have and usually new code.
    static func improves(_ text: String) -> Bool {
        let s = core(text)
        // "Can you use recursion?" wants it in the code.
        if has(s,#"^(can|could|would|will) (you|we) (also |just |maybe )*(use|try) "#), has(s,vocabulary) { return true }
        return has(s,#"\b(do|make|get|go) (it |this |that |any |even |much |a (bit|little) )*(better|faster|cheaper|simpler|lower)\b|\bbetter than\b|\b(one|a single|single|fewer|two) pass(es)?\b|\bin place\b|\bwithout (extra|additional|using|sorting|recursion|the|an?|any)\b|\b(less|constant|no extra|o of one) (extra )?(memory|space)\b|^(is it possible|is there a way|can (you|we|it)|could (you|we|it))\b.* in (constant|linear|log|logarithmic|o 1|o n|o log|o of)\b|\bin linear time\b|\bmore efficient(ly)?\b|\b(another|a different|a better|a faster|a simpler|some other) (way|approach|solution|data structure|algorithm|idea)\b|\b(iterative|recursive)(ly)?\b|\bhave you (considered|thought (about|of)|tried)\b|\bdid you (consider|think (about|of))\b|^what if (you|we) (used?|sort(ed)?|tr(y|ied)|start(ed)?|kept|keep|store[ds]?|had)\b|^(could|can|would|does) (an? |the )?(heap|stack|queue|hash ?map|hash ?table|dictionary|set|trie|two pointers?|sliding window|binary search|dynamic programming|recursion|cache|prefix sums?) (help|work|fit|be)\b"#) &&
            !has(s,personal)
    }
    /// "You could use a heap here", "Not quite", "You forgot the empty case": said to move me on, not to tell me something.
    private static func hint(_ s: String,after prior: Kind) -> Bool {
        guard prior == .coding || prior == .design || prior == .technical || prior == .ml, !has(s,meta), !has(s,setup) else { return false }
        if has(s,#"^(here s |i ll give you |let me give you )?(a |one |another |small |little |quick |tiny )*(hint|tip)\b"#) { return s.split(separator:" ").count > 3 || !has(s,#"^(here|i ll|let me)"#) }
        if has(s,#"^(not quite|not exactly|almost|close|that s (not (quite )?(right|correct|it|true)|wrong|incorrect|a bug)|that (isn t|is not) (quite )?(right|correct)|you re (close|almost there|on the right track|missing|forgetting)|you (missed|forgot|skipped|left out)|that (won t|wouldn t|doesn t|does not|will not) (work|handle|cover|hold|compile|scale)|(i think )?(there s|there is|i see|you have) (a|an|one|still a|another) (small |little |tiny )?(bug|mistake|error|problem|issue|typo|case|gap|off by one)|there s (a|an) (better|faster|simpler|cleaner|easier|smarter) (way|approach|solution|idea|data structure)|that s not (how|what|why|the (case|point|right|same))|(that|this|it) (fails|breaks|crashes|loops forever)|i (don t|do not) think (that|this|it|you)( s| is)? (quite |entirely |really |even )?(works?|right|correct|true|handles?|covers?|enough|need|necessary|the case|how))\b|^i (don t|do not) think so$"#) { return true }
        // Without a term from the solution, "You can start whenever you like" would count as a hint.
        guard has(s,vocabulary) else { return false }
        // "What about duplicates?" asks. "What about a heap?" suggests.
        if has(s,#"^(what|how) about\b"#), prior != .coding || has(s,edges) || has(s,#"\bmemory\b"#) { return false }
        return has(s,#"^((you|we) (could|can|might|may|should|might want to|may want to|could also|can also|don t (need|have) to|don t need)|try|consider|think (about|of)|remember|notice|look at|start (with|from)|focus on|keep|use|imagine|what about|how about) (?!me\b|us\b)"#)
    }
    private static let vocabulary = #"\b(heaps?|stacks?|queues?|hash\w*|dictionar\w+|sets?|tries|trie|trees?|graphs?|pointers?|windows?|binary search|dynamic programming|memo\w*|recurs\w*|iterat\w*|bfs|dfs|prefix sums?|bits?|sort\w*|arrays?|lists?|strings?|loops?|index\w*|counters?|caches?|caching|generators?|brute force|greedy|divide and conquer|modulo|complement|difference|empty|duplicates?|negative|sorted|invariant|edge cases?|base case|shard\w*|partition\w*|replica\w*|batch\w*|stream\w*|load balancer|retry|retries|idempoten\w*|transactions?|locks?|joins?|embeddings?|rerank\w*|tokens?|threads?|memory|latency|database|tables?|columns?|keys?|schemas?|pools?|proxy|cdn|webhooks?|schedul\w*|rate limit\w*|circuit breakers?|backoff|dead letter|cursors?|pagination|checkpoint\w*|snapshots?|logs?|events?|workers?|containers?|class(es)?|interface|function|variables?|pattern|regex\w*)\b"#
    /// The call or the plan for the hour, not the problem.
    private static let setup = any(
        #"\b(your|my|the) (audio|mic|microphone|sound|video|camera|webcam|screen|internet|wifi|(internet )?connection)\b(?! (pool|string|limit|into|file|files|chunks?|stream|service|data))|\bend of the (hour|session|call)\b|\btypo in the (prompt|question|problem|description|example)\b"#,
        #"^(almost|nearly) (done|finished|out of|time|at)\b|^we (can|could|should|might|will)\b.*\b(problem|question|exercise|round|topic|rest of the time)s?\b"#)
    /// "Can you see my screen?" is about the call, not about anything we are talking about.
    /// "Our camera sees the scratches" is about their product, and "I'd love to hear about your thesis" about mine.
    static func aboutTheCall(_ text: String) -> Bool {
        has(text.normalized,#"\b(?:hear(?! (?:(?:more|a (?:bit|little)(?: more)?|some more|something) )?(?:about|from|of|how|why|when|where|who|which|whether|what(?! i\b)|your)\b)|connection(?! (?:pool|string|limit|to|between|from|with)s?\b)|"# +
            #"(?<!\b(?:our|a|an|each|every|any|one|two) )(?:screen|audio|sound|camera|video|mic|microphone))\b"#)
    }
    /// The interview itself, not the problem.
    private static let meta = #"\b(next (question|round|step|part|section|topic)|get(ting)? started|move on|moving on|out of time|time left|minutes|take your time|take a (minute|moment|second)|whiteboard|any language|language you|whatever|pseudo ?code|share your screen|thank|thanks|no worries|no problem|don t worry|that s fine|that s (ok|okay)|sounds good|great answer|good answer|good point|questions for me|email|recruiter)\b"#
    static func didNotFollow(_ s: String) -> Bool {
        has(s,#"^(i (didn t|don t|did not|do not) (quite |really |fully )?(follow|get|catch|understand|see) (that|it|this|you|what you|the last|that part|how|why)\b(?! on your\b)|i m (not (quite |really )?following|not (quite |really )?sure (i (follow|understand|get)|how (that|it|this) works|what (that|you|it) means?)|(a (bit|little) )?(lost|confused)(?! in my))|you lost me|(that s|this is|that was) (a (bit|little) )?confusing|(can|could) you (say|explain|repeat|go over|put) (that|it) (again|once more|one more time|(more )?(simply|differently|slowly)|in (simpler|plain|other|simple) (words|terms|english))|(can|could) you repeat (that|it|the last part)|say that again|come again|what do you mean( by that)?$)"#)
    }
    /// "98 percent sounds very high", "How is that possible?", "Only 40 notes?": they do not believe it yet.
    static func doubts(_ text: String) -> Bool {
        let s = core(text)
        guard s.split(separator:" ").count <= 24, !has(s,elsewhere), !has(s,setup) else { return false }
        return has(s,doubtful)
    }
    /// Sounds like a doubt and is none: a hypothetical, the plan for the interview, small talk about a company, or praise.
    private static let elsewhere = any(
        #"^(if|when|suppose|imagine|what (if|would you do|do you do)|how do you (handle|deal|prevent|avoid)|tell me about|let me know|stop me|feel free|don t feel|we (don t|do not) want)\b"#,
        #"^are you (sure|certain) you (don t |do not )?(want|need)\b|^(our|we|the (team|company|office|culture))\b|\bcompany\b"#,
        #"\b(start date|salary|visa|hybrid|recruiter|hr|graduat\w*|(on|at|from) my (side|end)|you can (hear|see)|nice work|(good|great) job|well done|impressive|congrat\w*)\b"#)
    private static let doubtful = any(
        #"\btoo (good|high|low|fast|big|perfect|clean|optimistic)\b(?! (for|to) (a|an|the|your|our) (laptop|budget|small))|\b(doesn t|does not|don t|didn t) (really |quite |exactly )?(sound|seem|look|feel|add up|make sense)\b"#,
        #"\b(sounds|seems|looks|feels) (a (bit|little) |very |really |pretty |quite |rather |awfully |unusually |suspiciously |surprisingly |extremely |kind of )*(high|low|slow|fast|big|small|large|tiny|huge|odd|off|strange|weird|suspicious|unlikely|unrealistic|wrong|optimistic|surprising|arbitrary|exaggerated|inflated)\b"#,
        #"\b(hard|difficult) to (believe|imagine|accept)\b|^(that s|that is|it s|what|wow that s) (quite |such |really |pretty )?(a|an) (very |really |pretty |quite )?(big|huge|massive|large|dramatic|bold|strong|suspicious|surprising) (jump|improvement|drop|difference|gain|gap|claim|number|speedup|increase|change)\b|^(that s|that is|it s|that seems like) (only |just )?(a|an) (very |really |pretty |quite )?(small|tiny|low|limited|narrow|high) (sample|number|test|set|dataset|data set|percentage|figure|rate|score)\b"#,
        #"^i (don t|do not) think (that|this|it)( s| is)? (quite |really |even )?(right|true|correct|realistic|possible|accurate|fair|enough)\b|^(that|this|it) (s|is) (not (quite |really |even )?(right|correct|true|possible|realistic|accurate|enough)|wrong|incorrect|impossible)\b"#,
        #"^i (doubt|m (not (so |really |quite |entirely |very )?(sure|convinced|certain)(?! (how|when|where|what|who|which|(if|whether) (?!(that|this|it|these|those|your)\b)\w+|we|i m|i can|i should|i have|i ll|that s something)\b)|(a (bit|little) )?(skeptical|sceptical|suspicious|surprised)(?! how))|am (skeptical|sceptical|not convinced)|don t (quite |really )?(believe|buy|trust))\b"#,
        #"^are you (sure|certain|confident)\b(?! (with|in) (?!(that|this|it|the|your|those|these)\b))"#,
        #"^(is|was|are|were) (that|this|it|those|these|the \w+|that \w+) (really |even |actually )?(realistic|reasonable|plausible|accurate|significant|possible|believable|fair|representative|biased)\b(?! (to|for)\b)(?!.*\bfor you\b)|\bhow (is|was) (that|this|it) (even |actually )?possible\b"#,
        #"^(isn t|aren t|wasn t) (that|this|it|those|these|\d\w* \w+|\w+ \w+) (just |already |a |an |too |pretty |very |kind of |basically )*(small|tiny|low|high|slow|fast|fine|good enough|overfit\w*|bias\w*|cheating|circular|trivial|obvious|easy|toy|little|lucky|unfair|arbitrary)\b"#,
        // "Only 40 notes?" doubts a number. "Just one more question" and "Only one internship?" do not.
        #"^(only|just) (\d+|one|two|three|four|five|six|seven|eight|nine|ten|a (few|handful))\b(?! (more|quick|last|final|other|of (you|them))\b| (questions?|seconds?|moments?|things?|internships?|jobs?|offers?|projects?|courses?|languages?|people|persons?|engineers?|years?|months?|weeks?|days?|hours?)\b| minutes? (left|to go)\b)"#,
        #"(?<!build )(?<!write )(?<!make )(?<!create )\byour own (data|dataset|test|tests|notes|labels|benchmark|numbers|examples)\b|^(did|didn t|isn t|aren t|is (that|this|it)|you|it|that|this|so)\b.*\boverfit\w*|\bcherry pick\w*|\bby (chance|luck|accident)\b|\b(just|pure|that|it) luck\b"#,
        #"^(why|how come) (is|was|are|were) (it|that|this|the \w+|your \w+) (still |only |just )?(so )(low|high|slow|fast|bad|small|big)\b|\balready (fine|fast|good) enough\b|\b(fine|fast enough|good enough) already\b"#,
        #"^who (measured|checked|verified|labell?ed|reviewed|counted) (that|it|this|them|those|the \w+)\b|\b(can|should|do) (i|we) (trust|believe) (that|it|this|the)\b|\bprove (it|that|this)\b(?! (it|the|your|this|a|an|they)\b)|\bwhat s the evidence\b|^says who\b|^really$"#)
    /// "Go one level deeper on the ingestion part" asks for more without a question word.
    static func wantsDetail(_ text: String) -> Bool {
        let s = core(text)
        guard !has(s,meta) else { return false }
        return has(s,#"^(please )?(go|dig|drill|zoom|dive) (one level |a level |a (bit|little) |even |much )*(deeper|down|into|in on|further)\b|^(expand|elaborate) on\b|^unpack\b|^(be|get) (a (bit|little) )?(more )?(specific|concrete|precise)\b|^more (detail|details|specific|specifics|concrete|concretely)\b|^(i d|i would) (like|love|want) (to|you to) (hear|know|understand|see|go|dig|get|dive|explain|walk|talk)\b|^(i want|i m trying) to (hear|know|understand|see|go|dig|get|dive)\b|^let s (dig|drill|zoom|dive|go deeper)\b|^let s talk about (your|that|this|how you|what you)\b|^(surprise|convince|sell|teach) me\b"#)
    }
    /// Too big for one file: a service, an app or a pipeline. A plan in words helps more than pages of code.
    static func largeBuild(_ text: String) -> Bool {
        let s = " " + text.normalized + " "
        guard has(s,#"\b(implement|build|create|develop|code up|write|make|set up|program|code)\b"#),
              !has(s,#"\b(function|method|class|script|in memory|def|given an?|returns?|algorithm|query|one file|single file|parser|unit tests?)\b"#),
              text.range(of:#"[A-Za-z_]\w*\([^)]*\)"#,options:.regularExpression) == nil else { return false }
        if has(s,#"\b(built|worked|did you|have you|you ve|a time)\b"#) { return false }
        let product = has(s,#"\b(web ?site|web ?app|web application|mobile app|dashboard|platform|microservices?|back ?end|front ?end|data pipeline|\w+ pipeline|chat ?bot|chat (app|application|system|service|room)|((notification|messaging|payment|recommendation|monitoring|alerting|logging|search|booking|reservation|ticketing|streaming|video|e commerce|social|ordering|delivery|ride sharing|scheduling|authentication|billing|inventory|test) (service|system|platform|application|app|engine|server)))\b"#)
        let scale = has(s,#"\b(\w+ (million|billion|thousand) \w+|millions of|billions of|across (many|multiple|several|a hundred|hundreds of|thousands of) \w+|distributed|at scale|end to end|production ready)\b"#)
        return product || scale
    }
    /// They cut in with something short about what I am saying. It cannot wait until I have finished.
    static func cannotWait(_ text: String,cue: Cue,after prior: Kind?) -> Bool {
        if Mandarin.spoken(text) { return Mandarin.cannotWait(text,cue:cue,after:prior) }
        guard cue == .question || cue == .addendum, prior != nil else { return false }
        let count = core(text).split(separator:" ").count
        // Six words said over me are a question about what I am saying: "96 percent of what?"
        return count <= 18 && (interrupts(text) || angle(text,after:prior) != nil || (cue == .question && count <= 6) ||
                               (count <= 9 && (leansOnContext(text) || followUp(text) || (prior == .coding && improves(text)))))
    }
    /// A remark after which it is my turn if nobody goes on. "Let me pull up your resume" is not one.
    static func leavesFloor(_ text: String) -> Bool {
        if Mandarin.spoken(text) { return Mandarin.leavesFloor(text) }
        let s = core(text)
        guard s.split(separator:" ").count >= 5, !courtesy(text), !backchannel(text), !has(s,meta) else { return false }
        return !inTheCall(s) && !has(s,#"^(we ll|we re going|we are going|today|first|can you (see|hear))\b"#)
    }
    /// What they are about to do in the call, in words as `core` gives them.
    static func inTheCall(_ s: String) -> Bool {
        has(s,#"^(let me|give me|bear with me|just a|one (moment|minute)|i m (just |now )?(going|gonna|pulling|looking|checking|reading|writing|taking|typing|sharing|opening)|i ll (just |quickly )?(share|check|look|write|take|read|open|send|start|begin|give|tell|introduce|walk|explain)|this (interview|call|session))\b"#)
    }
}

/// "A board fails only when it is warm. How would you check it?" The question means the board. After "That's impressive." it means my project.
enum Situation {
    private enum Sentence { case new, back, neither }
    /// Where the description begins that they gave right before a question, or nil when all of it was about my last answer.
    /// `shown` is that answer with its question. When in doubt it counts as a description: the model then answers a second later,
    /// and nothing wrong is on screen.
    static func start(in said:[String],after shown:String) -> Int? {
        let known = Phrasing.roots(Phrasing.plain(shown)), kinds = said.map { kind(of:$0,known) }
        return kinds[((kinds.lastIndex(of:.back) ?? -1) + 1)...].firstIndex(of:.new)
    }
    /// "Suppose two processes write to the same file." describes something, though it sounds like a request.
    static func opens(_ sentence:String) -> Bool { !sentence.contains("?") && SpeechRules.has(Phrasing.plain(sentence),opening) }
    /// "Imagine every unit reports at once." and "I want to go back to the numbers." come before a question and are none.
    static func leads(_ sentence:String) -> Bool { opens(sentence) || !sentence.contains("?") && SpeechRules.has(Phrasing.plain(sentence),aboutTheTalk) }
    private static func kind(of sentence:String,_ known:Set<String>) -> Sentence {
        guard !SpeechRules.courtesy(sentence), !SpeechRules.backchannel(sentence), !SpeechRules.inTheCall(SpeechRules.core(sentence)) else { return .neither }
        let s = Phrasing.plain(sentence)
        let told = Phrasing.roots(s).filter { Phrasing.telling($0) && !numbers.contains($0) && !$0.contains(where:\.isNumber) }
        // What my answer did not have. One such word can be a comment, and with two there is something new.
        let fresh = told.subtracting(known).count
        if SpeechRules.has(s,opening) { return .new }
        if SpeechRules.praises(sentence), !SpeechRules.has(s,aboutThem) { return .back }
        if SpeechRules.has(s,aboutMyWords) || sentence.lowercased().hasPrefix("so ") && SpeechRules.has(s,"^\(did)") { return .back }
        if SpeechRules.has(s,aboutTheTalk) || SpeechRules.has(s,aboutThemselves) || SpeechRules.has(s,judging) && !SpeechRules.has(s," (?:our|we|every|each) (?:\\w+ ){0,3}must ") || fresh < 2 && SpeechRules.has(s,alike) { return .neither }
        if SpeechRules.has(s,aboutMe) { return fresh < 2 ? .back : .new }
        if SpeechRules.has(s,pointing) || SpeechRules.has(sentence.lowercased(),#", (?:so |and |but )?(?:that|this)(?:['’]s| is| was| sounds| must| would) "#) { return .neither }
        // Whatever my answer has in common with it, "our dashboard" is theirs.
        if !told.isEmpty, SpeechRules.has(s,aboutThem) { return .new }
        // "They glue the display by hand, and one in twenty comes loose." begins like a comment and is none.
        if SpeechRules.has(s,commenting) { return fresh < 3 ? .neither : .new }
        if told.count > fresh, fresh < 2 { return .back }
        return fresh >= (SpeechRules.has(s,introducing) ? 1 : 2) ? .new : .neither
    }
    private static let opening = "^ (?:imagine|suppose|picture|pretend|assume|say|let us say|let s say|what if|if (?!i (?:understand|understood|got|get|heard|remember|may|can|could|am) |you (?:like|want|prefer|do not|would like) |that |possible |not |so |it (?:helps|is easier|is okay|makes) )) (?!(?:that|this|it|so) $)"
    /// About what I have said, whatever they add to it.
    private static let aboutMyWords = " you (?:have |just |also |already |really |clearly |all )*(?:said|mentioned|told|talked|spoke|described|explained|brought|called|named|seem|sound|must (?:have|be)) | you (?:clearly|obviously) | the part (?:about|with|where|on) |^ if i (?:understand|understood|got|get|heard|remember) | i (?:did not|do not) (?:quite |fully |really )?(?:get|catch|follow|understand) " +
        "| your (?:\\w+ )?(?:answer|explanation|example|point|story|description|resume|cv|background|approach|project|work|app|tool|system|agent|voice) "
    /// The time that is left, what comes next, and where they want to go.
    private static let aboutTheTalk = " (?:we|you|i) (?:still |only |just |also )*(?:have|got|have got) (?:(?:about|around|only|still|just|maybe|roughly|another|like|some|enough|plenty of|a few|a couple of|more|\\w+(?:teen|ty)|\\w+(?:ty) \\w+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|half an|an|a) )*(?:minutes?|time|hours?|half hour|hard stop|(?:(?:quick|short|small|last|final|other|follow up) )*(?:questions?|things?|points?|topics?)) (?!that (?!i )|which |to (?:finish|test|check|build) |between )" +
        "|^ (?:(?:there is|there are|there s) )?(?:just |only )?(?:one|two|another|a few|a couple of|a couple|some) (?:(?:more|last|final|quick|small|other) )*(?:things?|questions?|points?) (?:$|i |we |that (?:i|we|stood|struck|caught|surprised) |stood |struck |caught |surprised |here |from |on |about |before |left )" +
        "|^ let (?:s|us) (?:just |also |now |first |quickly |maybe |all )*(?:go|talk|stay|dig|get|move|come|turn|look|start|continue|switch|jump|spend|step|zoom|stick|dive|drill|discuss|focus|keep|leave|park|pause|be|see|do|try|finish|wrap|make sure|take (?:a (?:step|look|closer|deeper|quick|short|minute|moment|second|break)|this|that|it)) (?!(?:about|at|with|to|through|into) (?:a|an|one of our|some of our) )" +
        "|^ i (?:would |will |just |also |really |still |d )*(?:want|wanted|like|love) to (?:just |also |quickly |really |briefly )*(?:go|push|dig|understand|come|talk|ask|hear|know|learn|get|be|see|look|focus|make sure|spend|stay|check|pick|follow|return|start|touch|challenge|move|jump) " +
        "|^ i (?:will|am going to|am gonna|would) (?:just |also |then |now |maybe )*(?:ask|leave|let|keep|come|go|push|stop|skip|try) " +
        "|^ we (?:will|can|could|should|are going to) (?:just |also |then |now |maybe )*(?:do|go|talk|get|come|move|start|finish|spend|cover|switch|look|stop|skip|wrap|pause|take) | before we (?:move|finish|go|wrap|end|start|continue|close) | (?:mindful|conscious|aware|out|short) of time | (?:halfway (?:mark|point|through (?:the|our|this) (?:call|interview|hour))|hard stop|end of the (?:call|interview|hour)) "
    /// "We also had something like that."
    private static let alike = " (?:something|anything|very|pretty|quite|a) similar | the same (?:thing|problem|issue|way|idea|approach|kind) | (?:too|as well) $| we (?:\\w+ )?also | also (?:have|had|do|did|use|used|see|saw) (?:that|this|these|those|it) | (?:like|of|with|about) (?:that|this|these|those|it) $"
    /// Who they are and what they have seen, and how I should answer.
    private static let aboutThemselves = "^ (?:\(leading) )*(?:i am (?:not |more |mostly |mainly |also |just |really |still )*(?:a|an|from|new|curious|glad|happy|sure|used) |i (?:come|came) from |i (?:have |had )?(?:just |also |once |never |not |always )*(?:studied|read|heard|worked|wondered|learned|grew) |i (?:do|did) not (?:know|have|understand|work) |my (?:son|daughter|wife|husband|partner|father|mother|dad|mom|brother|sister|kids?|friends?|parents|uncle|aunt|cousin) |a friend of (?:mine|ours) " +
        "|(?:my|our) (?:\\w+ )?(?:focus|background|interest|goal|priority|name|english|expertise) |(?:focus|concentrate|stick|stay|think|feel free|go ahead|no (?:need|rush|pressure|worries)|do not (?:worry|judge|hesitate|mind|overthink|rush)|take (?:your|a (?:moment|minute|second|breath|guess|break|seat))|keep (?:it|in mind|going)|start (?:with|from|at)) )"
    /// "Battery must be a nightmare." and "That sounds like a lot of work." say what they think of what I have told them.
    private static let judging = " (?:that|this|it) (?:\\w+ )?sounds (?:like|as if|as though) | must (?:be|have been) (?:a|an|so|very|really|pretty|quite|\(hard)) | (?:sounds?|looks?|seems?|feels?) (?:\\w+ ){0,2}(?:\(hard)|fun|interesting|cool|nice|great|exciting|impressive|useful|ambitious|simple|easy|solid|good) $"
    private static let hard = "hard|tough|tricky|difficult|painful|annoying|challenging|complicated|complex|expensive|frustrating|risky|scary"
    private static let aboutThem = " (?:we|our|ours|us) (?!all )"
    private static let aboutMe = " (?:your|yours) |" + did
    private static let did = " you (?:just |also |really |clearly |all |have |had )*(?:built|made|used|did|had|were|chose|picked|wrote|tested|tried|found|got|started|ended|planted|trained|keep|kept) "
    /// "That", "it" and "I like" stand for what I have just told them. "This station" and "on this line" bring in something else.
    private static let pointing = "^ (?:\(leading) )*(?:i (?:do |really |can |also |just |would |am )*(?:like|love|see|hear|agree|appreciate|impressed|curious|surprised|not (?:sure|convinced)|wondering) |(?:this|that|these|those) (?:(?:one|whole|last|first|second|other) )?(?:\(ours)|role|job|position) )" +
        "| (?:like|of|for|with|about|to|than|at|from|on|in|by|get|got|do|does|did|doing|see|hear|love|use|used|had) (?:that|this|these|those) (?:$|(?:at|in|on|with|for|before|after|and|but|so|when|because|as|from|to|a|an|the|all|too|here|there|now|today|yet|already|yourself|alone|\(ours)) )| (?:that|this|these|those) $"
    private static let commenting = "^ (?:\(leading) )*(?:they|it|(?:this|that|these|those) (?:is|are|was|were|will|would|could|can|might|may|must|should|has|have|had|does|do|did|sounds?|looks?|seems?|makes?|made|feels?|helps?|works?|happens?|gets?|got|goes|means?|takes?|took|brings?|depends|reminds?|really|actually|always|never|also|all|just|already)) "
    private static let leading = "(?:but|then|also|wow|nice|good|interesting|yeah|yes|right|oh|sure|hmm|i think|i guess|honestly|actually|basically)"
    /// General words for what I have told them about.
    private static let ours = "(?:parts?|projects?|things?|ideas?|approach|approaches|apps?|tools?|systems?|numbers?|results?|kinds?|sorts?|ways?|fields?|spaces?|areas?|problems?|questions?|answers?|cases?|one|ones|steps?|points?|agents?|stuff|topics?|data|bit|side|story)"
    private static let introducing = " (?:a|an|one of (?:our|the|my)|our|some|another|one|two|three|several) \\w+| (?:somebody|someone) | we (?:have|had|got|build|built|make|made|run|use|ship) | there (?:is|are|was|were) "
    private static let numbers = Set("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million percent".split(separator:" ").compactMap { Phrasing.root(String($0)) })
}
