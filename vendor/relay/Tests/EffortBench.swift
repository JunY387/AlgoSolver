import Foundation

// Effort comparison for the Claude provider. Builds each request with Relay's own
// prompt and request code, then changes only output_config.effort.
// Usage: Scripts/effort-bench.sh [--dry-run] [--set hard|context] [--efforts low,medium] [--budget 5] [--out DIR]
@main struct EffortBench {
    enum Mode: String { case answer, interject, prepare }
    struct Item {
        let id: String
        let category: String
        let question: String
        var context: [(Voice,String)] = []
        var setting: Setting = .interview
        var mode: Mode = .answer
        var source: Record? = nil
        var background: Record? = nil
    }
    struct Built {
        let request: URLRequest
        let kind: Kind
        let appEffort: String
        let appWouldCall: Bool
        let engineLabel: String
        let chars: Int
        let hits: [Hit]
        let spoken: String
    }

    static let efforts = ["low","medium","high"]
    // USD per million tokens for claude-opus-5-6: input, output, 5-minute cache write, cache read.
    static let price = (input:4.0, output:20.0, write:5.0, read:0.2)
    static let worstCall = 0.10

    // Fictional candidate. No real personal data is sent.
    static let profile = Record(type:.profile, title:"Background: Alex Chen (fictional test candidate)",
        tags:"introduction background resume",
        body:"Fictional test profile. Fourth-year computer science student at Northfield University (fictional). Focus on backend engineering and applied AI. Languages: Python, Swift, TypeScript. Teaching assistant for an introductory data structures course for two terms.",
        kind:.behavioral)
    static let events = Record(type:.story, title:"Campus events app (team project)",
        tags:"redis cache node backend stale data bug versioned keys",
        body:"Team of four building a campus events app with a React Native client and a Node.js API. I owned the backend API and the database schema. Problem: after organizers edited an event, students kept seeing the old time because I had cached schedule responses in Redis with a 10-minute TTL. I first shortened the TTL, but that only reduced the window. I then switched to versioned cache keys: every edit bumps the event version, so reads miss the stale entry immediately. I added an integration test that edits an event and reads it back. Lesson: cache invalidation should follow the write path, not a timer.",
        kind:.behavioral)
    static let planner = Record(type:.story, title:"Course planner iOS app (solo project)",
        tags:"swift ios swiftui graph topological sort prerequisites offline",
        body:"Solo project. An iOS app in Swift that plans which courses to take each term. Prerequisites form a directed graph; I used a topological sort and reported a cycle when the course data was inconsistent. I chose Swift and SwiftUI because I wanted to learn native iOS development and the app needed to work offline. Used by a few friends; no formal user numbers.",
        kind:.behavioral)
    static let internship = Record(type:.story, title:"Internship: pipeline migration deadline (Lumen Analytics, fictional)",
        tags:"deadline pushback manager stakeholder migration pipeline",
        body:"Summer internship at Lumen Analytics (fictional). My manager asked me to migrate a nightly reporting pipeline to a new scheduler by Friday. While testing I found that two downstream dashboards depended on an undocumented column. I told my manager that finishing by Friday would risk breaking those dashboards and proposed a phased plan: migrate the jobs first, run the old and new pipelines in parallel for one week, then switch. My manager agreed. We switched one week later than the original date, and the parallel run caught one mismatch before any dashboard broke.",
        kind:.behavioral)
    static let target = Record(type:.target, title:"Target role: SWE intern at Brightpath AI (fictional)",
        tags:"job description employer",
        body:"Brightpath AI (fictional) is hiring a software engineering intern. Requirements: Python, distributed systems basics; experience with LLM evaluation is a plus. The team builds an AI assistant for customer support.",
        kind:.behavioral)
    static let library = [profile, events, planner, internship, target]

    static let items: [Item] = [
        Item(id:"C1", category:"coding", question:"Write a Python function min_rooms(meetings) that takes a list of [start, end] pairs and returns the minimum number of meeting rooms needed. A meeting that ends at time t frees its room for a meeting that starts at t."),
        Item(id:"C2", category:"coding", question:"Implement a Python class LRUCache with __init__(self, capacity), get(self, key) that returns -1 when the key is missing, and put(self, key, value). Both operations should be O(1)."),
        Item(id:"C3", category:"coding", question:"Write a Python function decode_string(s) that expands encoded strings like 3[a2[c]] into accaccacc. Repeat counts can have more than one digit, like 10[a]."),
        Item(id:"D1", category:"design", question:"How would you design a service that runs millions of delayed jobs, like sending an email three days after signup?"),
        Item(id:"D2", category:"design", question:"Design the backend for a live comment feed on a popular livestream."),
        Item(id:"T1", category:"technical", question:"What's the difference between a process and a thread?"),
        Item(id:"T2", category:"technical", question:"Why can adding an index make some database writes slower?"),
        Item(id:"M1", category:"applied-ai", question:"Our classifier has 98 percent accuracy, but the business team says it's useless. What could be going on?"),
        Item(id:"M2", category:"applied-ai", question:"How would you notice that an LLM feature in production has started to get worse?"),
        Item(id:"B1", category:"behavioral", question:"Tell me about a time you had to push back on a deadline."),
        Item(id:"B2", category:"follow-up", question:"Interesting. What did you learn from that?", context:[
            (.other,"Can you walk me through the campus events app?"),
            (.mine,"Sure. I owned the backend API. We cached schedule responses in Redis with a ten-minute TTL, and after organizers edited an event, students still saw the old time."),
            (.other,"So how did you fix it?"),
            (.mine,"At first I just shortened the TTL. Actually, that didn't really fix it, so I switched to versioned cache keys, so every edit makes the old entry unreachable.")]),
        Item(id:"J1", category:"interject", question:"", context:[
            (.other,"For the course Q&A bot, I think we should fine-tune a small model on last year's forum posts."),
            (.other,"Fine-tuning sounds expensive, and the syllabus changes every term."),
            (.mine,"We also only have two weeks before the demo."),
            (.other,"Maybe retrieval over the syllabus and the forum is enough, but I'm worried it will give wrong answers about deadlines.")],
            setting:.group, mode:.interject),
        Item(id:"P1", category:"prepare", question:"What was the hardest technical decision in the campus events app?", mode:.prepare, source:events, background:profile),
        Item(id:"P2", category:"prepare", question:"Why did you choose Swift for the course planner?", mode:.prepare, source:planner, background:profile),
    ]

    // Harder set: auto-graded coding problems and concept questions with a common wrong answer.
    static let hardItems: [Item] = [
        Item(id:"H1", category:"coding", question:"Implement a Python class LFUCache with __init__(self, capacity), get(self, key) that returns -1 when missing, and put(self, key, value). When full, evict the least frequently used key; break ties by evicting the least recently used one. get and put both count as a use. Both operations should be O(1)."),
        Item(id:"H2", category:"coding", question:"Write a Python function is_match(s, p) for regular expression matching with '.' and '*', where '.' matches any single character and '*' matches zero or more of the preceding element. The match must cover the entire string."),
        Item(id:"H3", category:"coding", question:"Write a Python function median_sliding_window(nums, k) that returns the median of every window of size k as a list of floats. For even k, the median is the mean of the two middle values."),
        Item(id:"H4", category:"coding", question:"Write a Python function min_window(s, t) that returns the shortest substring of s containing every character of t, including duplicates, or an empty string if none exists."),
        Item(id:"H5", category:"coding", question:"Write a Python function count_smaller(nums) that returns a list where entry i is the number of elements to the right of nums[i] that are strictly smaller. It must handle 100,000 elements quickly."),
        Item(id:"H6", category:"coding", question:"Write a Python function longest_valid(s) that returns the length of the longest well-formed parentheses substring in a string of '(' and ')'."),
        Item(id:"K1", category:"concept", question:"Is a hash map lookup always O(1)?"),
        Item(id:"K2", category:"concept", question:"If I increase the batch size when training a neural network, should I change the learning rate?"),
        Item(id:"K3", category:"concept", question:"Because of the GIL, can two Python threads safely increment a shared integer without a lock?"),
        Item(id:"K4", category:"concept", question:"Why might adding read replicas to a database make users see stale data?"),
        Item(id:"K5", category:"concept", question:"How would you guarantee exactly-once payment processing when a queue consumer calls a third-party payment API?"),
    ]

    static let contextItems = CodingCase.all.map {
        Item(id:$0.id, category:"coding", question:$0.question, context:$0.context)
    }

    static func build(_ item:Item, client:CloudClient, engine:Engine) throws -> Built {
        var dialogue = Dialogue()
        for (voice,text) in item.context { dialogue.append(Line(voice,text)) }
        switch item.mode {
        case .answer:
            // Mirrors Workspace.ask with a remote client attached.
            let link = dialogue.link(item.question)
            let context = dialogue.memory()
            var result = engine.suggest(item.question,contextTerms:link.terms,adapting:link.adapt)
            if result.label == "答题框架 · 缺少个人依据" { result.generate = true }
            let prompt = LocalModel.prompt(question:item.question,suggestion:result,
                                           context:context.tail,setting:item.setting,includeNotes:false,continued:!context.blocks.isEmpty)
            let library = ClaudeMessages.library(Self.library)
            let request = try client.request(prompt,kind:result.kind,instructions:LocalModel.rules,library:library,memory:context.blocks)
            return Built(request:request,kind:result.kind,appEffort:effort(request),appWouldCall:result.generate,
                         engineLabel:result.label,chars:request.httpBody?.count ?? 0,
                         hits:Self.library.map { Hit(record:$0,excerpt:$0.body,score:1) },spoken:context.text)
        case .interject:
            let context = dialogue.memory()
            let request = try client.request(context.tail,kind:.conversation,instructions:LocalModel.joining(item.setting),
                                             library:ClaudeMessages.library(Self.library),memory:context.blocks)
            return Built(request:request,kind:.conversation,appEffort:effort(request),appWouldCall:true,
                         engineLabel:"接话",chars:request.httpBody?.count ?? 0,
                         hits:Self.library.map { Hit(record:$0,excerpt:$0.body,score:1) },spoken:context.text)
        case .prepare:
            // Mirrors Preparation.draft with the Claude provider and the library toggle on.
            guard let source = item.source else { throw AudioProblem("missing source") }
            var notes = [Preparation.evidence(source,for:item.question)]
            if let background = item.background, background.id != source.id {
                notes.append(Preparation.evidence(background,for:item.question))
            }
            let suggestion = Suggestion(kind:.behavioral,text:"",label:"",hits:notes)
            let prompt = LocalModel.prompt(question:item.question,suggestion:suggestion,context:"",includeNotes:false) + """

            Prepare a 40–90 word answer for practice. Use literal [missing detail] for any fact the notes
            do not establish. Do not attribute company requirements to me. Never invent a personal anecdote.
            Address the specific follow-up in the first sentence. Include the exact technology if the notes name it.
            """
            let request = try client.request(prompt,kind:.behavioral,instructions:LocalModel.rules,preparing:true,
                                             library:ClaudeMessages.library(notes.map(\.record)))
            return Built(request:request,kind:.behavioral,appEffort:effort(request),appWouldCall:true,
                         engineLabel:"提前备稿",chars:request.httpBody?.count ?? 0,hits:notes,spoken:"")
        }
    }

    static func effort(_ request:URLRequest) -> String {
        guard let data = request.httpBody,
              let body = try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { return "?" }
        return (body["output_config"] as? [String:Any])?["effort"] as? String ?? "?"
    }
    static func override(_ request:URLRequest, effort:String) throws -> URLRequest {
        var copy = request
        guard let data = request.httpBody,
              var body = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw AudioProblem("no body") }
        body["output_config"] = ["effort":effort]
        copy.httpBody = try JSONSerialization.data(withJSONObject:body)
        // Generous limits so slow arms finish; the app's limits are checked from max_gap_ms and total_ms.
        copy.timeoutInterval = 150
        return copy
    }
    static func cost(_ usage:ClaudeUsage) -> Double {
        (Double(usage.input)*price.input + Double(usage.output)*price.output
         + Double(usage.written)*price.write + Double(usage.cached)*price.read) / 1_000_000
    }

    struct Outcome {
        var status = 0
        var firstByteMs: Int?
        var firstTextMs: Int?
        var totalMs = 0
        var maxGapMs = 0
        var usage = ClaudeUsage()
        var reason: String?
        var problem: String?
        var text = ""
        var retried = false
    }

    static func call(_ request:URLRequest, session:URLSession) async -> Outcome {
        var outcome = Outcome()
        var attempt = request
        for round in 0..<2 {
            outcome = Outcome()
            outcome.retried = round > 0
            let start = Date()
            var last = start
            func mark() -> Int {
                let now = Date()
                outcome.maxGapMs = max(outcome.maxGapMs,Int(now.timeIntervalSince(last)*1000))
                last = now
                return Int(now.timeIntervalSince(start)*1000)
            }
            do {
                let (bytes,response) = try await session.bytes(for:attempt)
                defer { bytes.task.cancel() }
                outcome.status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if outcome.status == 429, round == 0,
                   let delay = ClaudeMessages.retryDelay((response as? HTTPURLResponse)?.value(forHTTPHeaderField:"retry-after")),
                   delay <= 60 {
                    try await Task.sleep(for:.seconds(delay))
                    attempt = request
                    continue
                }
                guard outcome.status == 200 else {
                    var payload = Data()
                    for try await byte in bytes.prefix(16384) { payload.append(byte) }
                    let body = String(decoding:payload,as:UTF8.self)
                    let object = try? JSONSerialization.jsonObject(with:payload) as? [String:Any]
                    var problem = ClaudeProblem.decode(status:outcome.status,error:object?["error"] as? [String:Any] ?? object)
                    if body.localizedCaseInsensitiveContains("credit balance") { problem = .credits }
                    outcome.problem = "\(problem)"
                    outcome.totalMs = mark()
                    return outcome
                }
                var stream = ClaudeStream()
                for try await line in bytes.lines {
                    let at = mark()
                    if outcome.firstByteMs == nil { outcome.firstByteMs = at }
                    if try stream.read(line), outcome.firstTextMs == nil { outcome.firstTextMs = at }
                    if stream.complete { break }
                }
                outcome.totalMs = mark()
                outcome.text = stream.text
                outcome.reason = stream.reason
                outcome.usage = stream.usage
                do { try stream.finish() } catch { outcome.problem = "\(error)" }
            } catch {
                outcome.totalMs = mark()
                outcome.problem = "\(error)"
            }
            return outcome
        }
        return outcome
    }

    // Deterministic per-item order of the effort arms, so no level always runs first.
    static func order(_ index:Int) -> [String] {
        let all = [["low","medium","high"],["medium","high","low"],["high","low","medium"],
                   ["low","high","medium"],["medium","low","high"],["high","medium","low"]]
        return all[index % all.count]
    }

    static func main() async {
        let args = CommandLine.arguments
        let dry = args.contains("--dry-run")
        func value(_ flag:String) -> String? {
            args.firstIndex(of:flag).flatMap { args.index(after:$0) < args.endIndex ? args[args.index(after:$0)] : nil }
        }
        let budget = Double(value("--budget") ?? "5") ?? 5
        let items = value("--set") == "hard" ? hardItems : value("--set") == "context" ? contextItems : Self.items
        // --efforts low,medium limits the arms; the default runs all three.
        let arms = value("--efforts").map { $0.split(separator:",").map(String.init).filter(efforts.contains) } ?? efforts
        let out = URL(fileURLWithPath:value("--out") ?? ".build/effort-bench")
        try? FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)

        do {
            let cards = try JSONDecoder().decode([Card].self,from:Data(contentsOf:URL(fileURLWithPath:"Resources/Cards.json")))
            let engine = Engine(cards:cards,records:Self.library)
            // The key is read only for a real run, by this process, and is never printed or written.
            let key = dry ? "sk-ant-dry-run-placeholder" : try RelayKey(provider:.claude).read()
            let client = try CloudClient(key:key,model:.opus,useLibrary:true)
            let builds = try items.map { try build($0,client:client,engine:engine) }

            var planned = 0
            for (item,built) in zip(items,builds) {
                planned += arms.count
                print("\(item.id)\t\(item.category)\tkind=\(built.kind.rawValue)\tapp=\(built.appEffort)\tcallsAPI=\(built.appWouldCall)\tlabel=\(built.engineLabel)\tbody=\(built.chars) chars")
            }
            print("Planned calls: \(planned). Worst case per call ≈ $\(worstCall). Budget cap $\(budget).")
            if dry {
                if let data = builds.first(where:{ $0.kind == .behavioral })?.request.httpBody {
                    try data.write(to:out.appendingPathComponent("sample-request.json"))
                }
                print("Dry run: no network request, no keychain access.")
                return
            }

            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.timeoutIntervalForRequest = 150
            config.timeoutIntervalForResource = 300
            let session = URLSession(configuration:config)
            let file = out.appendingPathComponent("results.jsonl")
            FileManager.default.createFile(atPath:file.path,contents:nil)
            let handle = try FileHandle(forWritingTo:file)
            defer { try? handle.close() }
            var spent = 0.0

            run: for (index,(item,built)) in zip(items,builds).enumerated() {
                for effort in order(index) where arms.contains(effort) {
                    if spent + worstCall > budget {
                        print("STOP budget: spent $\(String(format:"%.4f",spent)) of $\(budget)")
                        break run
                    }
                    let request = try override(built.request,effort:effort)
                    let outcome = await call(request,session:session)
                    let price = cost(outcome.usage)
                    spent += price
                    let unsupported = !outcome.text.isEmpty && LocalModel.hasUnsupportedNumber(outcome.text,hits:built.hits,spoken:built.spoken)
                    let row: [String:Any] = [
                        "id":item.id, "category":item.category, "question":item.question,
                        "kind":built.kind.rawValue, "app_effort":built.appEffort, "effort":effort,
                        "app_calls_api":built.appWouldCall, "engine_label":built.engineLabel,
                        "status":outcome.status, "first_byte_ms":outcome.firstByteMs ?? -1,
                        "first_text_ms":outcome.firstTextMs ?? -1, "total_ms":outcome.totalMs,
                        "max_gap_ms":outcome.maxGapMs, "input_tokens":outcome.usage.input,
                        "output_tokens":outcome.usage.output, "cache_read":outcome.usage.cached,
                        "cache_write":outcome.usage.written, "fallback":outcome.usage.fallback,
                        "cost_usd":price, "stop_reason":outcome.reason ?? "", "problem":outcome.problem ?? "",
                        "unsupported_number":unsupported, "retried":outcome.retried, "text":outcome.text
                    ]
                    handle.write(try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]))
                    handle.write(Data("\n".utf8))
                    print("\(item.id) \(effort)\tstatus=\(outcome.status) first=\(outcome.firstTextMs ?? -1)ms total=\(outcome.totalMs)ms gap=\(outcome.maxGapMs)ms out=\(outcome.usage.output) $\(String(format:"%.4f",price)) \(outcome.reason ?? "") \(outcome.problem ?? "")")
                    if outcome.problem == "\(ClaudeProblem.credits)" || outcome.problem == "\(ClaudeProblem.invalidKey)" {
                        print("STOP \(outcome.problem ?? "")")
                        break run
                    }
                }
            }
            print("Total spent ≈ $\(String(format:"%.4f",spent))")
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
}
