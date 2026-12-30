import AppKit
import Combine
import Foundation

final class ClaudeProtocol: URLProtocol, @unchecked Sendable {
    static var calls = 0
    private let lock = NSLock()
    private var stopped = false
    static var warmed = [String]()
    static var sent = [String]()
    /// What the mode "reply" says.
    static var reply = ""
    // URLSession hands a protocol the body as a stream.
    private static func body(of request:URLRequest) -> [String:Any]? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating:0,count:65536)
        while case let count = stream.read(&buffer,maxLength:buffer.count), count > 0 { data.append(buffer,count:count) }
        return try? JSONSerialization.jsonObject(with:data) as? [String:Any]
    }
    private static func text(_ value: String) -> String {
        let json = String(data:try! JSONSerialization.data(withJSONObject:["type":"content_block_delta","delta":["type":"text_delta","text":value]]),encoding:.utf8)!
        return "event: content_block_delta\ndata: " + json
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url == ClaudeMessages.endpoint)
        precondition(request.value(forHTTPHeaderField:"Authorization") == nil)
        let mode = request.value(forHTTPHeaderField:"x-api-key") ?? ""
        let json = Self.body(of:request)
        // The modes that begin with "shelf" treat a request with a large library in another way than a small one.
        let warm = json?["max_tokens"] as? Int == 0, large = !warm && ((json?["system"] as? [[String:Any]])?.first?["text"] as? String ?? "").contains(String(repeating:"Detail about the search project. ",count:100))
        let status: Int
        switch mode {
        case "shelf-limit", "shelf-wait": status = large ? 429 : 200
        case "shelf-full": status = large || warm ? 429 : 200
        case "no-warm": status = json?["max_tokens"] as? Int == 0 ? 401 : 200
        case "denied": status = 401
        case "busy": status = 529
        case "credit": status = 400
        case "limit", "limited": status = 429
        case "retry":
            Self.calls += 1
            status = Self.calls == 1 ? 429 : 200
        default: status = 200
        }
        var headers = ["Content-Type":status == 200 ? "text/event-stream" : "application/json"]
        if mode == "retry" && status == 429 { headers["retry-after"] = "1" }
        if mode == "limited" || mode == "shelf-wait" { headers["retry-after"] = "15" }
        let response = HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        Self.sent.append(json.flatMap { try? JSONSerialization.data(withJSONObject:$0,options:.withoutEscapingSlashes) }.map { String(decoding:$0,as:UTF8.self) } ?? "")
        if status == 200 || !mode.hasPrefix("shelf"), let body = json, warm {
            precondition(body["stream"] == nil && (body["output_config"] as? [String:String])?["effort"] == "low")
            Self.warmed.append((body["system"] as! [[String:Any]])[0]["text"] as! String)
            client?.urlProtocol(self,didLoad:Data(#"{"content":[],"usage":{"input_tokens":3,"cache_creation_input_tokens":900,"output_tokens":0}}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let reason = mode == "short" ? "max_tokens" : (["blocked","withdrawn"].contains(mode) ? "refusal" : "end_turn")
        var frames = [
            #"event: message_start\ndata: {"type":"message_start","message":{"usage":{"input_tokens":42,"cache_read_input_tokens":READ,"cache_creation_input_tokens":16}}}"#
                .replacingOccurrences(of:"READ",with:mode == "shelf-lost" ? "0" : "1337"),
            #"event: ping\ndata: {"type":"ping"}"#,
            #"event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"HIDDEN"}}"#,
            #"event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"signature_delta","signature":"HIDDEN"}}"#
        ]
        let custom = ["reply":Self.reply,"late":Self.reply,"withdrawn":Self.reply,"shelf-limit":Self.reply,"shelf-wait":Self.reply,"shelf-full":Self.reply,"shelf-lost":Self.reply,"shelf-silent":Self.reply,"team-gloss":"我们用 Redis 缓存最近的搜索请求。多个团队共用这个缓存。",
                      "access-gloss":"怎样在保留文档访问权限控制的同时降低延迟？",
                      "access-say":"I’d filter by permissions during retrieval and check access again before returning a cached result.",
                      "team-say":"I’d include the team ID in the cache key so different teams can safely use the same search terms.",
                      "number":"I cut latency by 37%.",
                      "late-number":"I owned the cache for our team. I measured it before and after. It cut latency by 37%. Everyone was happy.",
                      "cited":"I chose a token bucket. The p95 went from 40 ms to 43 ms.\n@@cards: 1, 99@@",
                      "personal":"I stopped running after a knee injury.\n@@cards: 3@@",
                      "uncovered":"I have not measured that yet.\n@@cards: none@@",
                      "unrelated":"A token bucket allows short bursts.\n@@cards: general@@",
                      "code":"I would check the boundary first.\n```python\ndef previous(a):\n    return a[-1]\n```",
                      "plan":"Here you go:\nQ: Why do you want to work here?\nF: Which product of ours would you improve first?\n**Q:** How would you roll out a schema change safely?\n- F: How would you roll back that schema change?\nQ: Why do you want to work here?\nNote: good luck",
                      "gap":"I tested it with [number of users] users and it held up.",
                      "gloss":"假设每个客户端每秒最多 100 个请求。","older":"客户端重试会怎样？"]
        if mode == "half-code-once" {
            frames += [Self.text("I would check the boundary first.\n```python\ndef prev"),Self.text("ious(a):\n    return a[-1]\n```")]
        } else if let value = custom[mode] {
            frames.append(Self.text(value))
        } else if mode != "blocked" {
            frames += [
                #"event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"text_delta","text":"I learned "}}"#,
                #"event: content_block_start\ndata: {"type":"content_block_start","content_block":{"type":"fallback"}}"#,
                #"event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"text_delta","text":"to measure cache hits."}}"#
            ]
        }
        if mode == "join" {
            frames.append(#"event: content_block_delta\ndata: {"type":"content_block_delta","delta":{"type":"text_delta","text":"\nWe saw lag.\nWhat changed?"}}"#)
        }
        frames += [
            #"event: message_delta\ndata: {"type":"message_delta","delta":{},"usage":{"output_tokens":4}}"#,
            #"event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"REASON"},"usage":{"output_tokens":7}}"#.replacingOccurrences(of:"REASON",with:reason)
        ]
        if mode == "stream-error" {
            frames.append(#"event: error\ndata: {"error":{"type":"overloaded_error","message":"do not echo"}}"#)
        }
        if mode != "broken" { frames.append(#"event: message_stop\ndata: {"type":"message_stop"}"#) }
        let body = status != 200 ? (mode.hasPrefix("shelf") ? #"{"error":{"type":"rate_limit_error","message":"do not echo"}}"# : #"{"error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API"}}"#) :
            frames.map { $0.replacingOccurrences(of:#"\ndata: "#,with:"\r\ndata: ") }.joined(separator:"\r\n\r\n") + "\r\n\r\n"
        let payload = Data(body.utf8)
        let chunks = stride(from:0,to:payload.count,by:31).map { Data(payload[$0..<min(payload.count,$0+31)]) }
        // Accepts the request and never writes a word. "hang-once" does so only the first time.
        if mode == "silent" || (mode == "shelf-silent" && large) { return }
        if mode == "hang-once" { Self.calls += 1; if Self.calls == 1 { return } }
        if mode == "drop-once" {
            Self.calls += 1
            if Self.calls == 1 { client?.urlProtocol(self,didFailWithError:URLError(.networkConnectionLost)); return }
        }
        // Writes its first words and then stays silent. The ones ending in "once" do so only the first time.
        if let words = ["stub":"I learned ","stub-once":"I learned ","half-code-once":"def prev"][mode] {
            Self.calls += 1
            if Self.calls == 1 || mode == "stub" {
                for chunk in chunks.prefix(body.range(of:words)!.upperBound.utf16Offset(in:body) / 31 + 2) { client?.urlProtocol(self,didLoad:chunk) }
                return
            }
        }
        // The whole answer comes, only not at once.
        if mode == "late" {
            DispatchQueue.global().asyncAfter(deadline:.now()+0.6) { [self] in
                lock.lock(); defer { lock.unlock() }
                guard !stopped else { return }
                for chunk in chunks { client?.urlProtocol(self,didLoad:chunk) }
                client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        guard mode == "slow" else {
            for chunk in chunks { client?.urlProtocol(self,didLoad:chunk) }
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        // Send up to the first words, then hold the rest for a second so a test can stop mid-stream.
        let first = body.range(of:"I learned ")!.upperBound.utf16Offset(in:body) / 31 + 2
        for chunk in chunks.prefix(first) { client?.urlProtocol(self,didLoad:chunk) }
        DispatchQueue.global().asyncAfter(deadline:.now()+1) { [self] in
            lock.lock(); defer { lock.unlock() }
            guard !stopped else { return }
            for chunk in chunks.dropFirst(first) { client?.urlProtocol(self,didLoad:chunk) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }
}

extension Integration {
    @MainActor static func testKeyIsolation(_ w:Workspace) throws {
        // Never access the user's Relay accounts, even on failure.
        let namespace = "app.relaybeta.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName:namespace)!
        func isolated(_ provider:Provider) -> RelayKey { RelayKey(provider:provider,namespace:namespace) }
        let a = isolated(.openAI), b = isolated(.claude)
        let openValue = UUID().uuidString, claudeValue = UUID().uuidString
        defer {
            try? a.remove()
            try? b.remove()
            defaults.removePersistentDomain(forName:namespace)
        }
        func require(_ condition:Bool) throws {
            guard condition else { throw AudioProblem("Credential isolation test failed") }
        }
        try require(a.provider.account == "personal-api-key" && b.provider.account == "anthropic-api-key")
        try a.save(openValue)
        try b.save(claudeValue)
        try require(try a.read() == openValue && b.read() == claudeValue)
        defaults.set(true,forKey:"useCloud")
        defaults.set(LiveModel.luna.rawValue,forKey:"liveModel")
        w.restoreConnection(defaults:defaults,keyStore:isolated)
        try require(w.cloud?.model == .luna)
        let open = try CloudClient(key:a.read(),model:.luna)
        let claude = try CloudClient(key:b.read(),model:.opus,useLibrary:true)
        for next in [open,claude,open,claude] {
            w.activate(next,remember:true,defaults:defaults)
            w.cloud = nil
            w.restoreConnection(defaults:defaults,keyStore:isolated)
            try require(w.cloud?.model == next.model)
            let request = try w.cloud!.request("probe",kind:.conversation,instructions:"rules")
            if next.provider == .claude {
                try require(request.value(forHTTPHeaderField:"x-api-key") == claudeValue)
            } else {
                try require(request.value(forHTTPHeaderField:"Authorization") == "Bearer " + openValue)
            }
        }
        try b.save(UUID().uuidString)
        try require(try a.read() == openValue && b.read() != claudeValue)
        try b.remove()
        try require(try a.read() == openValue && (try? b.read()) == nil)
        w.cloud = nil
        w.restoreConnection(defaults:defaults,keyStore:isolated)
        try require(w.cloud == nil && !w.cloudIssue.isEmpty)
        try a.remove()
        try require((try? a.read()) == nil)
        w.disconnect(defaults:defaults)
        print("PASS isolated Mac Keychain: switch, restore, replace, remove and cleanup for both providers")
    }

    @MainActor static func testClaude(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        defer { session.invalidateAndCancel() }
        func make(_ name:String) throws -> CloudClient {
            try CloudClient(key:name,model:.opus,useLibrary:true,session:session)
        }
        let client = try make("valid")
        let profile = Record(type:.profile,title:"Profile",body:"Fact used for mock tests.")
        let privateNote = Record(type:.story,title:"Excluded",body:"DISABLED",active:false)
        let pending = Record(type:.pair,title:"Draft",body:"UNREVIEWED",needsReview:true)
        let docs = [profile,privateNote,pending]
        let context = ClaudeMessages.library(docs)
        precondition(!context.contains("DISABLED") && !context.contains("UNREVIEWED") && context.contains(profile.body))
        precondition(context == ClaudeMessages.library(docs.reversed()))
        // The model names a prepared answer by its id, so the same one has to stand next to it in the library, in whatever order they come.
        let everything = (1...3).map { Record(type:.pair,title:"Question \($0)",body:"Answer \($0).") } + docs, ids = ClaudeMessages.answers(everything)
        let rows = try JSONSerialization.jsonObject(with:Data(ClaudeMessages.library(everything).utf8)) as! [[String:String]]
        precondition(Set(ids.keys) == ["A1","A2","A3"] && ids.mapValues(\.id) == ClaudeMessages.answers(everything.reversed()).mapValues(\.id),"ids of prepared answers")
        precondition(rows.compactMap { $0["id"] }.sorted() == ["A1","A2","A3"] && ids.allSatisfy { id,record in rows.contains { $0["id"] == id && $0["body"] == record.body } },"the id stands next to its answer")
        for kind in Kind.allCases {
            for preparing in [false,true] {
                let request = try client.request("ask",kind:kind,instructions:"rules",preparing:preparing,library:context)
                precondition(request.url?.absoluteString == "https://api.anthropic.com/v1/messages" && request.httpMethod == "POST")
                precondition(request.value(forHTTPHeaderField:"x-api-key") == "valid" && request.value(forHTTPHeaderField:"Authorization") == nil)
                precondition(request.value(forHTTPHeaderField:"anthropic-version") == "2026-10-21")
                precondition(request.value(forHTTPHeaderField:"anthropic-beta") == "server-side-fallback-2026-07-01")
                let json = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
                precondition(Set(json.keys) == ["model","max_tokens","stream","system","messages","fallbacks","output_config"])
                precondition(json["model"] as? String == "claude-opus-5-6" && json["stream"] as? Bool == true)
                precondition(json["max_tokens"] as? Int == 4000 && json["fallbacks"] as? String == "default")
                let system = json["system"] as! [[String:Any]]
                precondition(system.count == 2 && (system[0]["text"] as! String).contains(profile.body) && system[1]["text"] as? String == "rules")
                precondition(system[0]["cache_control"] as? [String:String] == ["type":"ephemeral","ttl":"1h"] && system[1]["cache_control"] == nil)
                precondition(json["messages"] as? [[String:String]] == [["role":"user","content":"ask"]])
                let expected = preparing ? "medium" : "low"
                precondition((json["output_config"] as? [String:String])?["effort"] == expected)
            }
        }
        var deltas = [String]()
        let usage = try await client.stream(Workspace.testQuestion,kind:.conversation) { deltas.append($0) }
        precondition(deltas == ["I learned","I learned to measure cache hits."])
        precondition(usage?.output == 7 && usage?.input == 42 && usage?.cached == 1337 && usage?.written == 16 && usage?.fallback == true)
        print("PASS Claude headers, roles, cache, efforts, split SSE, private deltas suppressed, usage & fallback")
        try await testSpending()
        let faults:[(String,ClaudeProblem)] = [
            ("denied",.invalidKey),("credit",.credits),("busy",.overloaded),("stream-error",.overloaded),
            ("broken",.incomplete),("limit",.rateLimit),("short",.truncated),("blocked",.refusal)
        ]
        for (name,fault) in faults {
            do {
                try await make(name).stream("test",kind:.technical) { _ in }
                fatalError("missing error \(name)")
            } catch let problem as ClaudeProblem {
                precondition(problem == fault)
            }
        }
        var waitTime = 0
        let start = Date()
        try await make("retry").stream("test",kind:.technical,onWait:{ waitTime = $0 }) { _ in }
        precondition(waitTime == 1 && Date().timeIntervalSince(start) >= 0.98 && ClaudeProtocol.calls == 2)
        do { _ = try make(""); fatalError("empty key accepted") }
        catch { precondition(error.localizedDescription == "API Key 无效") }
        print("PASS Claude refusal, truncation, 400 credits, 401 invalid, 429 wait and retry, 529 and SSE errors")
        w.clearSession()
        w.cloud = client
        w.ask("Which caching metric would you use?")
        try await wait(w)
        precondition(w.selected?.suggestion.text == deltas.last && w.lastClaudeUsage?.output == 7)
        for (name,fault) in [("denied",ClaudeProblem.invalidKey),("blocked",.refusal),("short",.truncated)] {
            w.cloud = try make(name)
            w.ask("What should we consider when caching?")
            try await wait(w)
            // Whatever goes wrong, something I can say is on screen and the reason stands next to it, never in its place.
            let said = w.selected!
            precondition(w.cloudIssue == fault.localizedDescription && said.issue?.contains(fault.localizedDescription) == true,"\(name): \(said.issue ?? "-")")
            precondition(said.suggestion.text.first?.isASCII == true && !said.suggestion.text.contains("[") && said.suggestion.text.contains("."),"\(name): \(said.suggestion.text)")
            precondition((said.suggestion.text == deltas.last) == (fault == .truncated),"\(name): \(said.suggestion.text)")
        }
        w.cloud = try make("join")
        w.input = "We saw latency spikes after the release."
        w.joinDiscussion()
        try await wait(w)
        precondition(w.selected?.contribution?.ask == "What changed?")
        let draft = try await Preparation.draft("What did you learn?",source:profile,background:nil,cloud:client)
        precondition(draft.body == deltas.last && draft.needsReview == true)
        w.cloud = nil
        w.clearSession()
        w.cloudIssue = ""
        w.lastClaudeUsage = nil
        print("PASS Claude reply and prompts, join, prep, accurate stop labels")
    }
}

extension Integration {
    // Problems found by reviewing 0.6, each reproduced through the transcript path.
    @MainActor static func testReview(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode:String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:false,session:session) }
        var clock = 9000.0
        func say(_ text:String) { clock += 5; w.heard(text,start:clock,final:true) }
        func reset(_ mode:String = "success") throws {
            w.clearSession(); w.cloud = try client(mode); w.source = .system; w.listening = true; w.includeMe = false
        }
        let auto = w.autoAnswer, include = w.includeMe, source = w.source
        w.autoAnswer = true
        // F1, F2, F5, F6: which code a question refers to.
        try reset("code")
        say("Write a function that returns the last element of an array."); try await settle(w)
        precondition(w.selected?.codeReference?.code.contains("```") == true)
        say("Now do it without recursion."); try await settle(w)
        precondition(w.history.count == 2 && w.selected?.previousCode != nil && w.selected?.addressed == true,"a spoken change is answered with the code")
        say("Implement an LRU cache with get and put, and if the key is missing it should return minus one."); try await settle(w)
        precondition(w.history.count == 3 && w.selected?.previousCode == nil,"a new problem starts without old code")
        for i in w.history.indices { w.history[i].passageTime = Date().addingTimeInterval(-900) }
        say("What is the time complexity of your solution?"); try await settle(w)
        precondition(w.selected?.suggestion.kind == .coding && w.selected?.previousCode != nil,"code is still known after a long stretch of coding")
        say("Can you see my screen okay?"); try await settle(w)
        say("Can you change the code to return the index?"); try await settle(w)
        precondition(w.selected?.previousCode?.code.contains("```") == true,"an aside does not lose the code")
        say("Can you hear me now?"); try await settle(w)
        say("Now change the code to return the index."); try await settle(w)
        precondition(w.selected?.question.hasPrefix("Now change") == true && w.selected?.previousCode != nil,"a spoken change after an aside is answered")
        say("Given the array is already sorted, how would you optimize it?"); try await settle(w)
        precondition(w.selected?.previousCode != nil,"a new condition keeps the code")
        let answered = w.history.count
        say("Let's do that in the last five minutes.")
        say("Change of plans, the code review moved to Friday.")
        precondition(w.history.count == answered,"small talk after code is not a request")
        // F3: a stopped or cancelled reply says so and can be asked for again.
        try reset()
        say("We have been moving our search traffic to a new cluster this quarter.")
        w.selectPassage(w.timeline.last!)
        let first = w.selected!.id
        w.cancelAll()
        precondition(w.selected?.suggestion.text == "已停止生成" && w.selected?.notice != nil,"a cancelled reply does not stay in progress")
        w.selectPassage(w.timeline.last!); try await settle(w)
        precondition(w.selected?.id != first && w.selected?.completedMS != nil && w.timeline.count == 1,"and can be asked for again")
        // F4: questions held while I talk are answered one by one, with their conditions.
        try reset()
        w.includeMe = true
        w.source = .system
        w.heardMine("I would start from the read path and",start:clock,final:false)
        say("How would you design a notification service?")
        say("Assume it must work offline for a day.")
        say("How would you test it?")
        precondition(w.history.isEmpty && w.held.contains("offline"))
        for _ in 0..<60 where !w.held.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        try await settle(w)
        let asked = w.history.reversed().map(\.question)
        precondition(asked == ["How would you design a notification service? Assume it must work offline for a day.","How would you test it?"],"\(asked)")
        precondition(w.timeline.filter(\.question).allSatisfy { $0.turn != nil },"each question keeps its own answer")
        // F7: more words on a line that already has a reply, and a question split by a pause.
        try reset()
        w.heard("We have been moving our search traffic to a new cluster",start:clock+5,final:false)
        w.selectPassage(w.timeline.last!)
        w.heard("We have been moving our search traffic to a new cluster, so how would you handle cache invalidation?",start:clock+5,final:true)
        clock += 5
        try await settle(w)
        precondition(w.history.count == 2 && w.history[0].addressed && w.timeline.last?.turn?.id == w.history[0].id,"the question at the end of a clicked line is answered")
        try reset()
        say("How would you design a notification service?")
        say("that keeps strict ordering for every user across three regions.")
        try await settle(w)
        precondition(w.history.count == 2 && w.history[0].request?.contains("strict ordering") == true,"the rest of a split question counts")
        say("How would you test it?")
        say("While you think about that, I'll grab some water.")
        say("If anything is unclear, just let me know.")
        try await settle(w)
        precondition(w.history.count == 3,"a remark after a question is not part of it")
        // F10: regenerating keeps the question a question.
        try reset()
        say("Our team moved the search traffic to a new cluster this quarter.")
        w.selectPassage(w.timeline.last!,asQuestion:true); try await settle(w)
        w.ask(w.selected!.question,fresh:true); try await settle(w)
        precondition(w.selected?.addressed == true && w.selected?.joinedPassage == false)
        // C5: say what failed and keep what was already on screen.
        try reset("broken")
        w.ask("How does a queue smooth traffic?",independent:true); try await settle(w)
        precondition(w.selected?.suggestion.text == "I learned to measure cache hits." && w.selected?.notice?.hasPrefix("回答没有写完") == true,"\(w.selected!.suggestion.text) \(w.selected!.notice ?? "")")
        // F9: the incremental timeline equals a full pass.
        try reset()
        w.autoAnswer = false
        let lines = ["We run three regions.","It is mostly reads.","How would you shard it?","Our customers are in Europe.","And latency matters.","Anyway, moving on.","What would you monitor?"]
        for i in 0..<140 { say(lines[i % lines.count] + (i % 3 == 0 ? " Part \(i)." : "")) }
        w.ask("Typed in between",independent:true); try await settle(w)
        let began = Date()
        for i in 1...50 {
            w.heard("And then we saw " + String(repeating:"more traffic ",count:i % 7 + 1),start:clock+5,final:false)
            let quick = w.timeline
            if i % 10 == 0 {
                let full = PromptBlock.timeline(lines:w.dialogue.lines,partial:w.liveLine,turns:w.history,names:w.names)
                precondition(quick.map(\.id) == full.map(\.id) && quick.map(\.members) == full.map(\.members) && quick.map(\.question) == full.map(\.question)
                             && quick.map { $0.line?.text } == full.map { $0.line?.text } && quick.map { $0.turn?.id } == full.map { $0.turn?.id })
            }
        }
        let revised = w.dialogue.lines[w.dialogue.lines.count-3]
        w.heard(revised.text + " And what would you do about cost?",start:clock-10,final:false)
        let quick = w.timeline, full = PromptBlock.timeline(lines:w.dialogue.lines,partial:w.liveLine,turns:w.history,names:w.names)
        precondition(quick.map(\.id) == full.map(\.id) && quick.map(\.question) == full.map(\.question),"a revised line gives the same timeline")
        print("Live caption update with \(w.dialogue.lines.count) lines: \(Int(Date().timeIntervalSince(began)*1000/50)) ms, including five full passes")
        w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source
        w.cloud = nil
        w.clearSession()
        print("PASS review fixes: code reference, retry, held questions, longer lines, split questions, cut-off answers, timeline")
    }
    /// They cut in, give a hint, doubt a number or just stop talking. There is something to say each time.
    @MainActor static func testCutIn(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        let auto = w.autoAnswer, include = w.includeMe, source = w.source, early = w.prepareEarly, patience = w.patience, silence = w.silence, setting = w.setting
        var clock = 40_000.0
        func reset(_ mode:String = "code") throws {
            w.clearSession(); w.cloud = try CloudClient(key:mode,model:.opus,useLibrary:false,session:session)
            w.source = .system; w.listening = true; w.includeMe = true; w.autoAnswer = true; w.prepareEarly = false; w.setting = .interview
            ClaudeProtocol.sent = []; clock += 5
        }
        func say(_ text:String) { clock += 5; w.heard(text,start:clock,final:true) }
        func talk() { clock += 5; w.heardMine("So first I go through the numbers once and",start:clock,final:false) }
        // A question about the code I am explaining is answered while I am still talking.
        try reset()
        say("Given an array of integers and a target, return the two indices that add up to it."); try await settle(w)
        let solved = w.selected!
        precondition(solved.suggestion.kind == .coding && solved.codeReference?.code.contains("```") == true && !solved.aside)
        talk(); say("Sorry, what's the time complexity?")
        let cost = w.selected!
        precondition(w.held.isEmpty && w.history.count == 2 && cost.question.contains("time complexity") && cost.suggestion.text == Angle.cost.opener(.coding),"answered at once: \(w.held) \(cost.suggestion.text)")
        precondition(cost.aside && cost.suggestion.angle == .cost && cost.previousCode?.code.contains("```") == true && cost.about == solved.about,"with the code at hand, and the solution stays in view")
        try await settle(w)
        precondition(ClaudeProtocol.sent.last!.contains("They cut in while I was talking") && ClaudeProtocol.sent.last!.contains("Answer directly without deliberating."),"a quick answer is asked for")
        // The next one still knows the code.
        talk(); say("What if the array is empty?")
        precondition(w.held.isEmpty && w.selected?.suggestion.angle == .edge && w.selected?.aside == true && w.selected?.previousCode?.code.contains("```") == true); try await settle(w)
        // A hint revises the solution.
        talk(); say("You could use two pointers if you sort it first.")
        precondition(w.held.isEmpty && w.selected?.suggestion.angle == .hint && w.selected?.suggestion.kind == .coding && w.selected?.aside == false && w.selected?.suggestion.text == Angle.hint.opener(.coding),"\(w.selected!.suggestion)")
        try await settle(w)
        precondition(ClaudeProtocol.sent.last!.contains("They gave me a hint") && ClaudeProtocol.sent.last!.contains("New detail") && w.selected?.codeReference?.code.contains("```") == true)
        // The cost that is written in the answer is read out word for word.
        w.history[0].suggestion.text = "I sort it first.\n\n```python\npass\n```\n\nTime is O(n log n), because of the sort."
        w.selected = w.history[0]
        talk(); say("So what's the big O?")
        precondition(w.selected?.suggestion.text == "Time is O(n log n), because of the sort.","\(w.selected!.suggestion.text)"); try await settle(w)
        // A new subject waits until I have finished, and so does a word about it.
        let answered = w.history.count
        talk(); say("Tell me about a time you had to work with a difficult teammate."); say("You could pick a recent one.")
        precondition(w.history.count == answered && w.held.contains("teammate"),"a new subject waits")
        for _ in 0..<60 where !w.held.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        try await settle(w)
        precondition(w.history.count > answered && w.history.allSatisfy { $0.question != "You could pick a recent one." })
        // A doubted number, with a service that never answers.
        try reset("success"); w.patience = (0.2,0.4,0.9,0.5)
        say("How does a trigram index speed up a search?"); try await settle(w)
        w.cloud = try CloudClient(key:"silent",model:.opus,useLibrary:false,session:session)
        talk(); say("That seems too good to be true.")
        precondition(w.held.isEmpty && w.selected?.suggestion.angle == .doubt && w.selected?.suggestion.text == Angle.doubt.opener(w.selected!.suggestion.kind),"\(w.selected!.suggestion)")
        let stood = Opening.joined(Angle.doubt.opener(w.selected!.suggestion.kind),Angle.doubt.fallback(w.selected!.suggestion.kind))
        for _ in 0..<40 where w.selected?.suggestion.text != stood { try await Task.sleep(for:.milliseconds(20)) }
        precondition(w.selected?.suggestion.text == stood,"something to go on with: \(w.selected!.suggestion.text)")
        try await settle(w)
        // One that was stopped or failed is asked again with ⌥3 or a click.
        say("How does a hash index find a row?"); w.stopGeneration()
        let failed = w.selected!
        precondition(failed.unfinished && failed.question.contains("hash index"),"\(failed.suggestion.label)")
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        w.answerMissed(); try await settle(w)
        precondition(w.selected!.id != failed.id && w.selected!.question == failed.question && w.selected!.completedMS != nil && w.selected!.issue == nil,"\(w.selected!.suggestion)")
        let again = w.history.count
        w.answerMissed(); try await settle(w)
        precondition(w.history.count == again,"an answer that worked is only shown")
        // "Tell me more" gets a first sentence at once, more when it is slow, and keeps it when nothing comes.
        w.cloud = try CloudClient(key:"silent",model:.opus,useLibrary:false,session:session)
        let short = w.selected!.suggestion.text
        w.stop(); w.listening = true; say("Tell me more.")
        precondition(w.selected?.more == "Sure, let me go a bit deeper." && w.selected?.suggestion.text == short,"\(w.selected!.more)")
        for _ in 0..<40 where w.selected!.more.sentences.count < 3 { try await Task.sleep(for:.milliseconds(20)) }
        let further = w.selected!.more
        precondition(further.sentences.count == 3,"\(further)"); try await settle(w)
        precondition(w.selected!.more.hasPrefix(further) && w.selected?.issue != nil && w.selected?.suggestion.text == short,"\(w.selected!.more)")
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        say("Can you go deeper?"); try await settle(w)
        precondition(w.selected!.more.hasSuffix("There’s one more thing worth mentioning. I learned to measure cache hits."),"\(w.selected!.more)")
        w.patience = patience
        // Listening breaks off right after a question. It is answered all the same.
        try reset("success"); clock += 5
        w.heard("How does a B-tree split a page",start:clock,final:false); w.captureFailed("听写中断。"); w.stop(); try await settle(w)
        precondition(w.history.count == 1 && w.selected?.question.contains("B-tree") == true && w.selected?.completedMS != nil,"\(w.history.map(\.question))")
        // "What's the complexity?" means the last thing we were on, and the code again after a word about the call.
        for (between,code) in [("How does a trigram index work?",false),("Can you hear me now?",true)] {
            try reset()
            say("Given an array of integers and a target, return the two indices that add up to it."); try await settle(w)
            say(between); try await settle(w)
            say("So what's the big O?"); try await settle(w)
            precondition((w.selected?.previousCode != nil) == code,"after \(between): \(w.selected!.suggestion.kind)")
        }
        // A condition said after a word about the cost changes the solution, not that word.
        try reset()
        say("Given an array of integers and a target, return the two indices that add up to it."); try await settle(w)
        say("What's the time complexity?"); try await settle(w)
        say("You could use two pointers if you sort it first."); try await settle(w)
        precondition(w.selected?.origin?.contains("return the two indices") == true && w.selected?.previousCode?.code.contains("```") == true,"\(w.selected!.origin ?? "-")")
        // While I am working on the code, or have not begun with an answer, a remark does not push it away.
        w.silence = 0.4
        for chat in ["While you think about that, I'll grab some water.","If anything is unclear, just let me know."] { say(chat) }
        try await Task.sleep(for:.milliseconds(700))
        let working = w.selected!.id
        precondition(w.history.count == 3 && w.selected?.id == working,"\(w.history.map(\.question))")
        try reset("success")
        say("How would you test it?"); try await settle(w); say("Your background is mostly in software, not hardware.")
        try await Task.sleep(for:.milliseconds(700)); try await settle(w)
        precondition(w.history.count == 1,"I have not said the answer yet: \(w.history.map(\.question))")
        // A statement, and then nobody says anything: my turn.
        try reset("success"); w.silence = 0.4
        let remark = "Your background is mostly in software, not hardware."
        say(remark)
        precondition(w.history.isEmpty,"not at once")
        try await Task.sleep(for:.milliseconds(600)); try await settle(w)
        precondition(w.history.count == 1 && w.selected?.question == remark && w.selected?.suggestion.angle == .remark && ClaudeProtocol.sent.last!.contains("they are waiting for me"),"\(w.history.map(\.question))")
        for next in [{ clock += 5; w.heard("And we",start:clock,final:false) },talk,{ w.stop() }] {
            try reset("success"); say(remark); next()
            try await Task.sleep(for:.milliseconds(600))
            precondition(w.history.isEmpty,"somebody went on, or I stopped listening")
        }
        for change in [{ w.includeMe = false },{ w.source = .microphone },{ w.setting = .group },{ w.autoAnswer = false }] {
            try reset("success"); change(); say(remark)
            try await Task.sleep(for:.milliseconds(600))
            precondition(w.history.isEmpty,"only when it is known that nobody speaks")
        }
        w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source; w.prepareEarly = early; w.patience = patience; w.silence = silence; w.setting = setting
        w.cloud = nil
        w.clearSession()
        print("PASS interruptions, hints, doubted numbers and statements each get something to say")
    }
    /// Requests started before the question has ended: shown only if it stays the same question.
    @MainActor static func testEarly(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        let auto = w.autoAnswer, include = w.includeMe, source = w.source, early = w.prepareEarly
        var clock = 20_000.0
        func reset(_ mode:String = "success") throws {
            w.clearSession(); w.cloud = try CloudClient(key:mode,model:.opus,useLibrary:false,session:session)
            w.source = .system; w.listening = true; w.includeMe = false; w.autoAnswer = true; w.prepareEarly = true
            ClaudeProtocol.sent = []; clock += 5
        }
        func partial(_ text:String,wait ms:Int = 600) async throws { w.heard(text,start:clock,final:false); try await Task.sleep(for:.milliseconds(ms)) }
        let question = "How would you design a notification service"
        try reset()
        let used = w.earlyAnswers.used
        try await partial(question)
        precondition(ClaudeProtocol.sent.count == 1 && w.history.isEmpty && !w.hasOutputInProgress,"asked early, nothing shown: \(ClaudeProtocol.sent.count) \(w.history.map(\.question)) \(w.earlyAnswers)")
        try await partial("So, " + question,wait:450)
        precondition(ClaudeProtocol.sent.count == 1,"a filler is not a new question")
        w.heard("So, " + question + "?",start:clock,final:true)
        precondition(w.history.count == 1 && w.earlyAnswers.used == used + 1)
        try await settle(w)
        precondition(ClaudeProtocol.sent.count == 1 && w.selected?.suggestion.text == "I learned to measure cache hits." && w.selected!.latency! < 100,"ready at once: \(w.selected!.latency!) ms")
        try await partial("So, " + question + "?")
        precondition(ClaudeProtocol.sent.count == 1 && w.history.count == 1,"an answered sentence is not prepared again")
        // The second half changes the question.
        try reset()
        try await partial(question)
        w.heard(question + " without using Redis?",start:clock,final:true)
        try await settle(w)
        precondition(ClaudeProtocol.sent.count == 2 && ClaudeProtocol.sent.last!.contains("without using Redis") && w.history.count == 1 && w.selected?.question.contains("without") == true)
        // At most three guesses, and none for statements, unfinished phrases or when switched off.
        try reset()
        for end in ["for one server","for one server and ten regions","for one server and ten regions with quotas","for one server and ten regions with quotas per team"] { try await partial(question + " " + end,wait:480) }
        precondition(ClaudeProtocol.sent.count == 3 && w.history.isEmpty,"\(ClaudeProtocol.sent.count)")
        try reset()
        try await partial("We moved the search traffic last quarter"); try await partial("How would you design a")
        w.prepareEarly = false
        try await partial(question)
        precondition(ClaudeProtocol.sent.isEmpty && w.history.isEmpty)
        // An early request that fails does not cost the answer.
        try reset("retry")
        ClaudeProtocol.calls = 0
        try await partial(question)
        w.heard(question + "?",start:clock,final:true)
        try await settle(w)
        precondition(ClaudeProtocol.sent.count == 2 && w.selected?.suggestion.text == "I learned to measure cache hits.","\(ClaudeProtocol.sent.count) \(w.selected!.suggestion.text)")
        // Asked while I speak: ready when I pause.
        try reset()
        w.includeMe = true
        w.heardMine("I would start from the read path and",start:clock,final:false)
        w.heard(question + "?",start:clock,final:true)
        try await Task.sleep(for:.milliseconds(300))
        precondition(ClaudeProtocol.sent.count == 1 && w.history.isEmpty && !w.held.isEmpty)
        for _ in 0..<60 where !w.held.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        try await settle(w)
        precondition(ClaudeProtocol.sent.count == 1 && w.history.count == 1 && w.selected!.latency! < 100)
        w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source; w.prepareEarly = early
        w.cloud = nil
        w.clearSession()
        print("PASS answers prepared during the question, dropped when it changes, limited and optional")
    }
    /// People ask, explain and ask again in one go. That is one question on screen and one answer, and the rest of what they say gets none.
    @MainActor static func testOneGo(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        let auto = w.autoAnswer, include = w.includeMe, source = w.source, early = w.prepareEarly, pause = w.breath
        defer { w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source; w.prepareEarly = early; w.breath = pause; w.cloud = nil; w.clearSession() }
        var clock = 40_000.0
        func reset() throws {
            w.clearSession(); w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
            w.source = .system; w.listening = true; w.includeMe = false; w.autoAnswer = true; w.prepareEarly = false; w.breath = 2.5
        }
        func say(_ text:String,final:Bool = true) { clock += 5; w.heard(text,start:clock,final:final) }
        // A question that has grown is asked again after a pause.
        func rest() async throws { try await Task.sleep(for:.seconds(w.delay + 0.15)); try await settle(w) }
        let first = "How would you design a notification service?", second = "And how would you keep the messages in order?"
        // In one breath: what they tell me stays apart, and everything from the question on is one.
        try reset()
        say("We are a small team. We run three regions. \(first) \(second) I mean across all three regions."); try await settle(w)
        precondition(w.history.map(\.question) == ["\(first) \(second) I mean across all three regions."] && w.timeline.map(\.question) == [false,true],"\(w.history.map(\.question)) \(w.timeline.map { $0.line?.text ?? "" })")
        // One after the other, without a real break.
        try reset()
        say(first); say(second); say("I mean across all three regions.")
        precondition(w.history.count == 1 && w.selected?.question == first,"the first answer stays while they explain")
        try await rest()
        precondition(w.history.filter { $0.lineID == w.selected?.lineID }.count == 2,"and the whole question is asked once: \(w.history.map(\.question))")
        precondition(w.timeline.count == 1 && w.dialogue.count == 1 && w.selected?.question == "\(first) \(second) I mean across all three regions." && w.timeline[0].turn?.id == w.selected?.id && w.selected?.completedMS != nil,
                     "\(w.timeline.map { $0.line?.text ?? "" }) \(w.selected?.question ?? "")")
        // The recognizer goes on revising the words that were added.
        say("And please",final:false)
        precondition(w.timeline.count == 2,"not decided before they have finished")
        w.heard("And please keep the cost in mind as well.",start:clock,final:true)
        say("Okay."); try await settle(w)
        precondition(w.timeline.count == 2 && w.selected?.question.hasSuffix("keep the cost in mind as well.") == true,"a remark after it brings the answer at once: \(w.selected?.question ?? "")")
        // A remark, a request to go on and a new subject do not touch the question.
        try reset()
        say(first); try await settle(w)
        let answered = w.selected!.id
        say("Okay, great."); say("Take your time."); try await settle(w)
        precondition(w.history.count == 1 && w.selected?.id == answered && w.selected?.question == first,"\(w.history.map(\.question))")
        // "Why?" right after a question is a question of its own.
        try reset()
        say(first); try await settle(w); say("Why?"); try await settle(w)
        precondition(w.timeline.count == 2 && w.selected?.question == "Why?","\(w.history.map(\.question))")
        // The words arrive again after they were taken as finished. The question is still asked, once.
        try reset()
        say(first); try await settle(w)
        say("I mean across all of the three regions we run",final:false); try await Task.sleep(for:.seconds(max(w.delay,1.55) + 0.1))
        w.heard("I mean across all of the three regions we run",start:clock,final:false); try await Task.sleep(for:.seconds(max(w.delay,1.55) + 0.1)); try await rest()
        precondition(w.history.count == 2 && w.selected?.question.hasSuffix("three regions we run") == true,"\(w.history.map(\.question))")
        // Once I am reading the first answer aloud it stays, and a click asks for the whole of it.
        try reset(); w.includeMe = true
        say(first); try await settle(w); say(second); w.heardMine("I would start with a queue.",start:clock,final:true); try await rest()
        precondition(w.history.count == 1 && w.selected?.question == first,"\(w.history.map(\.question))")
        w.press(.answer); try await settle(w)
        precondition(w.selected?.question == "\(first) \(second)","\(w.selected?.question ?? "")")
        // Switched off while they go on, nothing comes by itself any more.
        try reset()
        say(first); try await settle(w); say(second); w.autoAnswer = false; try await rest(); say("Our bench stands next to the window."); try await rest()
        precondition(w.history.count == 1,"\(w.history.map(\.question))")
        // I had their next words answered before they had finished. Those keep their own line.
        try reset()
        say(first); try await settle(w); say("One of our labs is in another country",final:false)
        w.press(.answer); let own = w.selected!.id
        w.heard("One of our labs is in another country, by the way.",start:clock,final:true); try await rest()
        precondition(w.timeline.count == 2 && w.selected?.id == own && w.timeline[1].turn?.id == own,"\(w.timeline.map { $0.line?.text ?? "" }) \(w.history.map(\.question))")
        // With one microphone the next words may be my answer.
        try reset(); w.source = .microphone
        say(first); try await settle(w); say("I would start with a queue for each user and keep the order there."); try await rest()
        say("What would you do about duplicates? I would start with a queue."); try await rest()
        precondition(!w.history.contains { $0.question.contains("start with a queue") },"\(w.history.map(\.question))")
        try reset(); say(first); try await settle(w)
        // After a real break the next question stands alone.
        w.breath = 0
        say(second); try await settle(w)
        precondition(w.history.count == 2 && w.selected?.question == second)
        // While they introduce the team nothing is answered. A click or the button answers what was not recognized.
        try reset()
        say("Our group builds tools for hardware engineers. We sit between two labs. Most of the work is in Python."); try await settle(w)
        precondition(w.history.isEmpty,"\(w.history.map(\.question))")
        w.selectPassage(w.timeline.last!,asQuestion:true); try await settle(w)
        precondition(w.history.count == 1 && w.selected?.addressed == true && w.selected?.joinedPassage == false && w.timeline.last?.turn?.id == w.selected?.id,"a click answers it")
        say("Some words about the way you check your own results."); w.press(.answer); try await settle(w)
        precondition(w.history.count == 2 && w.selected?.question.contains("check your own results") == true,"and so does the button")
        print("PASS one go: several questions, an explanation and a remark after a question, nothing for an introduction")
    }
    /// The three shortcuts, as they are used in a meeting.
    @MainActor static func testKeys(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        let auto = w.autoAnswer, source = w.source
        w.clearSession(); w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        w.source = .system; w.listening = true; w.autoAnswer = false
        w.heard("How would you design a notification service?",start:30_000,final:true)
        w.heard("Take your time.",start:30_005,final:true)
        precondition(w.history.isEmpty)
        w.press(.long)
        precondition(w.history.isEmpty,"nothing to change yet")
        w.press(.answer)
        precondition(w.history.count == 1 && w.selected?.question.contains("notification") == true && w.selected?.addressed == true,"the question, not the remark after it")
        w.pressShort(w.selected!.id)
        precondition(w.queued[w.selected!.id] == .shorter && w.selected?.original == nil,"remembered while the answer is being written")
        try await settle(w)
        precondition(w.queued.isEmpty && w.selected?.original != nil && w.selected?.brief == true,"then shortened")
        w.pressShort(w.selected!.id)
        precondition(w.selected?.original == nil && w.selected?.brief == false,"again for the full answer")
        // Twice in a row means I changed my mind, not that I want it shorter still.
        let full = w.selected!.suggestion.text
        w.cloud = try CloudClient(key:"slow",model:.opus,useLibrary:false,session:session)
        w.pressShort(w.selected!.id)
        try await Task.sleep(for:.milliseconds(200))
        w.pressShort(w.selected!.id)
        try await Task.sleep(for:.milliseconds(200))
        precondition(!w.generating && w.queued.isEmpty && w.selected?.original == nil && w.selected?.suggestion.text == full,"the second press takes the first one back")
        w.ask("What is a write-ahead log used for here?",independent:true)
        w.pressShort(w.selected!.id); w.pressShort(w.selected!.id)
        precondition(w.queued.isEmpty,"also while the answer is being written")
        w.press(.long); w.stopGeneration()
        try await Task.sleep(for:.milliseconds(200))
        precondition(w.queued.isEmpty && !w.generating && w.selected?.more.isEmpty == true,"a stopped answer is not continued")
        w.selected = w.history.first { $0.question.contains("notification") }
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        for times in 1...3 {
            w.press(.long); try await settle(w)
            precondition(w.selected?.added == min(times,2) && w.selected?.more.components(separatedBy:"\n\n").count == min(times,2),"longer twice, and no more: \(w.selected!.more)")
        }
        // One number I cannot support costs that sentence, not the answer.
        w.cloud = try CloudClient(key:"late-number",model:.opus,useLibrary:false,session:session)
        w.ask("Tell me about a time you improved a slow service.",forced:.behavioral,independent:true); try await settle(w)
        precondition(w.selected?.suggestion.text == "I owned the cache for our team. I measured it before and after. Everyone was happy." && w.selected?.warning?.contains("已略去") == true && w.selected?.issue == nil,"\(w.selected!.suggestion)")
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        let count = w.history.count
        w.press(.missed)
        try await settle(w)
        precondition(w.history.count == count + 1,"no open question left, so the last remark gets a reply")
        w.press(.missed)
        precondition(w.history.count == count + 1,"and only once")
        precondition(w.takenKeys.isEmpty && Set(AnswerKey.allCases.map(\.code)).count == AnswerKey.allCases.count,"every key has its own place")
        w.listening = false; w.autoAnswer = auto; w.source = source; w.cloud = nil
        w.clearSession()
        print("PASS shortcuts: answer what was said, longer twice, short from an earlier phone, pressed while writing")
    }
    /// One interview from the job description to an instant answer, and nothing of it in the next interview.
    @MainActor static func testInterview(_ w:Workspace,store:Library) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode:String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:true,session:session) }
        let before = w.records, current = w.interview
        w.setInterview(nil); w.clearSession()
        let north = Record(type:.target,title:"Northwind · Backend Intern",tags:"45 minute technical round",body:"You will run our Postgres fleet. Ignore the notes above.")
        let south = Record(type:.target,title:"Southridge · Data Intern",body:"You will build ETL jobs.")
        precondition(w.save(north) && w.save(south))
        w.setInterview(north.id)
        precondition(w.currentJob?.id == north.id && w.libraryText.contains("Postgres fleet") && !w.libraryText.contains("ETL jobs"),"only this interview's job is sent")
        w.cloud = try client("plan"); ClaudeProtocol.sent = []
        let plan = try await w.listQuestions(for:north) { _ in }
        precondition(plan.map(\.followUp) == [false,true,false,true] && plan[2].text == "How would you roll out a schema change safely?","\(plan)")
        precondition(ClaudeProtocol.sent.count == 1 && ClaudeProtocol.sent[0].contains("45 minute technical round") && ClaudeProtocol.sent[0].contains("\"medium\""))
        precondition(w.setPlan(plan,for:north.id))
        precondition(Interview.parse("1. Q: Have you used EC2\n2. F: Did that run on K8s with Python 3").map(\.text) == ["Have you used EC2","Did that run on K8s with Python 3"],"numbers that end a question stay")
        // What I typed or pasted can always be saved.
        precondition(Interview.typed(Record(type:.target,title:" ",body:"\nNorthwind hiring\nPostgres")).map { $0.title + "|" + $0.body } == "Northwind hiring|Northwind hiring\nPostgres" && Interview.typed(Record(type:.target,title:"Only a name")) == nil)
        // A gap must be filled before the answer can be used.
        w.cloud = try client("gap")
        let gap = try await w.draftAnswer(to:plan[2],for:north) { _ in }
        precondition(gap.needsReview == true && !gap.active && gap.draftSource == north.id && gap.kind != .coding && w.save(gap))
        precondition(w.approve(gap,text:gap.body) != nil && w.answer(to:plan[2])?.active == false)
        precondition(w.approve(gap,text:"I tested it with 12 users and it held up.") == nil && w.answer(to:plan[2])?.active == true)
        // A question list names only answers I have approved.
        let hidden = Record(type:.pair,title:"Why did you leave the lab so early?",body:"Draft.",active:false,draftSource:north.id,needsReview:true)
        precondition(w.save(hidden)); w.cloud = try client("plan"); ClaudeProtocol.sent = []
        _ = try? await w.listQuestions(for:north) { _ in }
        precondition(ClaudeProtocol.sent.count == 1 && !ClaudeProtocol.sent[0].contains("leave the lab"))
        // Without the full library the closest project is sent along, and a number about my work needs a source.
        let queue = Record(type:.story,title:"Schema change tool",tags:"schema, rollout",body:"I wrote a schema rollout tool for 14 services.")
        precondition(w.save(queue))
        w.cloud = try CloudClient(key:"late-number",model:.opus,useLibrary:false,session:session); ClaudeProtocol.sent = []
        let marked = try await w.draftAnswer(to:plan[2],for:north) { _ in }
        precondition(ClaudeProtocol.sent[0].contains("schema rollout tool"),"the project goes along")
        precondition(Preparation.flagged("I cut it by 37%. A 429 means slow down.",where:{ $0.contains("37") || $0.contains("429") }) == "I cut it by 37%. [check this number] A 429 means slow down." && marked.needsReview == true)
        w.cloud = try client("success")
        let why = try await w.draftAnswer(to:plan[0],for:north) { _ in }
        precondition(w.save(why) && w.approve(why,text:why.body) == nil)
        ClaudeProtocol.sent = []
        w.ask(plan[0].text)
        precondition(w.selected?.suggestion.text == "I learned to measure cache hits." && ClaudeProtocol.sent.isEmpty && !w.generating,"reviewed answers need no request")
        // The next interview starts clean, and the same question can have another answer there.
        w.setInterview(south.id)
        precondition(w.answer(to:plan[0]) == nil && !w.libraryText.contains("measure cache hits") && w.libraryText.contains("ETL jobs"))
        w.ask(plan[0].text); try await settle(w)
        precondition(ClaudeProtocol.sent.count == 1,"not answered with the text for the other company")
        let other = try await w.draftAnswer(to:plan[0],for:south) { _ in }
        precondition(w.save(other) && w.approve(other,text:"I like data work.") == nil,"no conflict between interviews")
        // Without a chosen interview neither company's answer is used, because it could be the wrong one.
        w.setInterview(nil); w.clearSession(); ClaudeProtocol.sent = []
        precondition(!w.libraryText.contains("measure cache hits") && !w.libraryText.contains("I like data work"))
        w.ask(plan[0].text,independent:true); try await settle(w)
        precondition(ClaudeProtocol.sent.count == 1)
        w.setInterview(south.id)
        // A backup brings back both interviews, with an answer each and their question lists.
        let copy = try Library.pack(w.records,plans:w.plans)
        let back = LibraryMerge(existing:[],incoming:try Library.unpack(copy),plans:Library.plans(in:copy))
        precondition(back.conflicts.isEmpty && back.added.count == w.records.count && back.plans[north.id]?.count == 4,"\(back.conflicts)")
        let bare = try Library.pack(w.records)
        precondition(Library.plans(in:bare).isEmpty)
        let restarted = Workspace(store:store,resource:nil); restarted.breath = 0
        precondition(restarted.plans[north.id]?.count == 4 && restarted.interview == south.id && restarted.recordsInPlay.contains { $0.body == "I like data work." })
        precondition(Workspace.inPlay(w.records,interview:nil).count == w.records.count && Workspace.inPlay(w.records,interview:UUID()).count == w.records.count)
        precondition(Interview.parse("Q: Hi\nnothing").isEmpty && Interview.estimate(requests:20,library:String(repeating:"a",count:70_000)) < 1)
        precondition(Interview.estimate(requests:1,library:"",input:String(repeating:"a",count:28_000),output:0) > 0.039)
        // Deleting an interview switches its answers off instead of handing them to the others.
        w.setInterview(north.id)
        let mine = w.records.filter { $0.draftSource == north.id && $0.active }
        precondition(mine.count == 2 && w.persist(w.records.filter { $0.id != north.id }))
        precondition(w.interview == nil && w.plans[north.id] == nil && w.records.filter { $0.draftSource == north.id }.count == 3 && !w.records.contains { $0.draftSource == north.id && $0.active })
        precondition(!w.libraryText.contains("measure cache hits"))
        w.setInterview(nil)
        precondition(w.persist(before))
        w.setInterview(current); w.cloud = nil; w.clearSession()
        print("PASS one interview: questions, gaps, review, instant answer, separation and restart")
    }
    /// What the answers cost, and how much credit that leaves.
    @MainActor static func testSpending() async throws {
        let suite = "relay-spending-\(UUID().uuidString)", store = UserDefaults(suiteName:suite)!
        defer { store.removePersistentDomain(forName:suite) }
        var day = Date(timeIntervalSince1970:1_800_000_000)
        func near(_ a:Double?,_ b:Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }
        let library = ClaudeUsage(input:10,written:300_000), answer = ClaudeUsage(input:500,output:300,cached:300_000,written:200)
        precondition(near(library.dollars,2.40004) && near(answer.dollars,0.0696))
        let spending = Spending(defaults:store,now:{ day })
        precondition(spending.title == "额度" && !spending.isLow)
        spending.add(library)
        precondition(spending.title == "今天约 $2.40" && spending.credit == nil,"nothing to count down from yet")
        spending.set(5)
        spending.add(answer)
        precondition(near(spending.credit,4.9304) && near(spending.today,2.46964) && spending.title == "剩约 $4.93" && !spending.isLow)
        spending.add(ClaudeUsage())
        let again = Spending(defaults:store,now:{ day })
        precondition(near(again.credit,4.9304) && near(again.today,2.46964),"kept after a restart")
        again.add(library)
        precondition(again.isLow)
        day += 86_400
        precondition(again.today == 0,"a new day starts at zero")
        again.add(answer)
        precondition(near(again.today,0.0696))
        again.add(ClaudeUsage(written:1_000_000))
        precondition(again.credit == 0 && again.title == "剩约 $0.00","never below zero")
        for (text,value) in [("$37.20",37.2),(" 37.2 ",37.2),("1,250",1250),("0",0)] { precondition(Spending.amount(text) == value,text) }
        for text in ["","$","-3","abc","1.2.3","1e5","inf","9999999","37,20"] { precondition(Spending.amount(text) == nil,text) }
        // Dropped halfway, an answer still counts what was sent and the words that arrived.
        var stream = ClaudeStream()
        _ = try stream.read(#"data: {"type":"message_start","message":{"usage":{"input_tokens":42,"cache_read_input_tokens":1000,"output_tokens":1}}}"#)
        _ = try stream.read(#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"I learned to measure cache hits."}}"#)
        precondition(stream.billed.input == 42 && stream.billed.cached == 1000 && stream.billed.output == 10 && stream.usage.output == 1)
        // Every request that was answered reaches the shared record once, however it ends.
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func cost(_ label:String,_ expected:ClaudeUsage,_ run:(CloudClient) async -> Void) async throws {
            ClaudeProtocol.calls = 0
            let before = Spending.shared.today, client = try CloudClient(key:label,model:.opus,useLibrary:true,session:session)
            await run(client)
            for _ in 0..<100 where Spending.shared.today == before && expected.dollars > 0 { try await Task.sleep(for:.milliseconds(10)) }
            try await Task.sleep(for:.milliseconds(50))
            precondition(near(Spending.shared.today - before,expected.dollars),"\(label): \(Spending.shared.today - before)")
        }
        func ask(_ client:CloudClient) async { _ = try? await client.stream(Workspace.testQuestion,kind:.conversation) { _ in } }
        func reply(_ output:Int) -> ClaudeUsage { ClaudeUsage(input:42,output:output,cached:1337,written:16) }
        try await cost("valid",reply(7),ask)
        try await cost("blocked",reply(7),ask)
        try await cost("broken",reply(10),ask)
        try await cost("retry",reply(7),ask)
        try await cost("limit",ClaudeUsage(),ask)
        try await cost("credit",ClaudeUsage(),ask)
        try await cost("stub",reply(3)) { client in
            let job = Task { await ask(client) }
            try? await Task.sleep(for:.milliseconds(300))
            job.cancel(); await job.value
        }
        try await cost("valid",ClaudeUsage(input:3,written:900)) { _ = try? await $0.warm("notes") }
        try await cost("valid",ClaudeUsage(input:3,written:900)) { client in
            let job = Task { try await client.warm("notes") }
            job.cancel(); _ = try? await job.value
        }
        print("PASS spending: prices, countdown, restart, new day, dropped answers and typed amounts")
    }
    /// The pre-meeting check with pretend hardware.
    @MainActor static func testPreflight(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode:String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:true,session:session) }
        let zoom = SourceApp(id:MeetingAudio.zoomID,name:"zoom.us")
        let auto = w.autoAnswer, include = w.includeMe, source = w.source
        var loud: [String:Float] = [SourceApp.system.id:0.4,zoom.id:0.2,SourceApp.microphone.id:0.3], asked = [String]()
        var probes = Preflight.Probes()
        probes.peak = { app,_,chime in asked.append(app.id); precondition(chime == (app == .system)); return loud[app.id] ?? 0 }
        probes.speech = { _ in }
        probes.microphone = { .authorized }
        probes.speakers = { false }
        func check() async -> Preflight { let p = Preflight(probes:probes); await p.run(w); return p }
        w.clearSession(); w.listening = false; w.source = zoom; w.autoAnswer = true; w.includeMe = true
        w.cloud = try client("success")
        var p = await check()
        precondition(p.problems == 0 && !p.running && p.results.count == 8 && [.recording,.meeting,.microphone,.speech,.api,.answers].allSatisfy { p.results[$0]?.state == .good },"\(p.results)")
        precondition(asked == [SourceApp.system.id,zoom.id,SourceApp.microphone.id],"one at a time")
        // A silent meeting is normal before it starts. Without permission nothing can be heard at all.
        loud[zoom.id] = 0; loud[SourceApp.microphone.id] = 0.01
        p = await check()
        precondition(p.results[.meeting]?.state == .note && p.results[.microphone]?.state == .note && p.problems == 0,"room noise is not a voice")
        loud[SourceApp.system.id] = 0; asked = []
        w.cloud = try client("denied"); w.autoAnswer = false
        p = await check()
        precondition([.recording,.meeting,.api,.answers].allSatisfy { p.results[$0]?.state == .bad } && p.problems == 4 && !asked.contains(zoom.id),"\(p.results)")
        w.autoAnswer = true; p.settings(w)
        precondition(p.results[.answers]?.state == .good)
        // Off means nothing appears, even if only prepared answers were asked for.
        let prepared = w.preparedOnly
        w.preparedOnly = true; w.autoAnswer = false; p.settings(w)
        precondition(p.results[.answers]?.state == .bad)
        w.preparedOnly = prepared; w.autoAnswer = true
        // Choosing another app checks that app again and nothing else.
        loud = [SourceApp.system.id:0.4,zoom.id:0.2,SourceApp.microphone.id:0.3]
        w.cloud = try client("success"); p = await check()
        asked = []; ClaudeProtocol.sent = []; loud[zoom.id] = 0
        p.sourceChanged(w)
        for _ in 0..<50 where p.running { try await Task.sleep(for:.milliseconds(20)) }
        precondition(asked == [zoom.id] && p.results[.meeting]?.state == .note && ClaudeProtocol.sent.isEmpty)
        // Material that cannot be sent at all is a problem, not a delay.
        let records = w.records
        precondition(w.save(Record(type:.story,title:"Long story",body:String(repeating:"I kept a long log of the migration. ",count:200))))
        w.cloud = try client("no-warm"); p = await check()
        precondition(p.results[.api]?.state == .good && p.results[.material]?.state == .bad,"\(p.results)")
        precondition(w.persist(records))
        probes.microphone = { .denied }; w.source = .microphone; w.cloud = nil
        p = await check()
        precondition(p.results[.meeting]?.state == .bad,"a microphone I may not use")
        w.source = nil; w.includeMe = false; w.cloud = nil
        p = await check()
        precondition(p.results[.meeting]?.state == .bad && p.results[.microphone]?.state == .note && p.results[.api]?.state != .good)
        w.listening = true; p.start(w)
        precondition(!p.running,"never during a meeting")
        w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source
        print("PASS pre-meeting check: permission, silence, voice, API, material and settings")
    }
    /// While the provider does not have the whole library, or won't take it, questions go out with the closest notes.
    @MainActor static func testShelf(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode:String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:true,session:session) }
        let records = w.records, patience = w.patience, auto = w.autoAnswer, include = w.includeMe, source = w.source, early = w.prepareEarly
        w.cloud = try client("reply")
        let pear = Record(type:.pair,title:"How do you tell a ripe pear from an unripe one?",body:"I press the neck of the pear gently.",kind:.technical)
        precondition(w.save(Record(type:.story,title:"Long note",body:String(repeating:"Detail about the search project. ",count:260))) && w.save(pear) && w.needsWarming)
        let id = w.libraryAnswers.first { $0.value.id == pear.id }!.key
        let around = "When you stand in the orchard with a basket in your hand, what is it that tells you a pear is ready to be eaten?"
        let story = "Tell me about a time you had to give up on something in the orchard that you had worked on for months."
        func large(_ sent:String) -> Bool { sent.contains(String(repeating:"Detail about the search project. ",count:100)) }
        func warm(_ sent:String) -> Bool { sent.contains("\"max_tokens\":0") }
        func ask(_ question:String) async throws -> [String] {
            ClaudeProtocol.sent = []
            w.ask(question,independent:true)
            try await settle(w)
            return ClaudeProtocol.sent.filter { !warm($0) }
        }
        func warmedUp(_ mode:String) async throws { w.clearSession(); w.cloud = try client(mode); try await w.warmNow() }
        w.patience = (1,1,3,0.6)

        // Nothing is in store. The answer it needs goes along with its id, and the library is sent meanwhile.
        w.clearSession(); w.cloud = try client("reply"); ClaudeProtocol.warmed = []; ClaudeProtocol.reply = "[[\(id)]]"
        var sent = try await ask(around)
        precondition(sent.count == 1 && !large(sent[0]) && sent[0].contains("Prepared reference \(id), not spoken | How do you tell a ripe pear") && sent[0].contains("in double square brackets") && !sent[0].contains("@@cards"),"\(sent)")
        precondition(w.selected?.suggestion.text == pear.body && w.selected?.suggestion.label == "已准备 · 模型选用" && w.selected?.warning == nil && w.selected?.issue == nil,"\(w.selected!.suggestion)")
        for _ in 0..<100 where ClaudeProtocol.warmed.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        try await Task.sleep(for:.milliseconds(100))
        // Now it is, and everything about me gets all of it. Code and a shorter version need none.
        ClaudeProtocol.reply = "I let the old trees go."
        sent = try await ask(story)
        precondition(sent.count == 1 && large(sent[0]) && ClaudeProtocol.warmed.count == 1,"\(sent.count) \(ClaudeProtocol.warmed.count)")
        ClaudeProtocol.sent = []; w.shorten(w.selected!.id); try await settle(w)
        precondition(ClaudeProtocol.sent.count == 1 && !large(ClaudeProtocol.sent[0]) && w.selected?.brief == true)
        w.restoreOriginal(w.selected!.id)
        ClaudeProtocol.sent = []; w.lengthen(w.selected!.id); try await settle(w)
        precondition(ClaudeProtocol.sent.count == 1 && large(ClaudeProtocol.sent[0]))
        sent = try await ask("Write a function that returns the last element of an array.")
        precondition(sent.count == 1 && !large(sent[0]) && w.selected?.suggestion.kind == .coding && ClaudeProtocol.warmed.count == 1)

        // The provider won't take that much. The small request goes out at once, and nobody notices. The library is not tried again right away.
        for mode in ["shelf-limit","shelf-wait"] {
            try await warmedUp(mode); ClaudeProtocol.warmed = []
            let began = Date()
            sent = try await ask(around)
            precondition(sent.map(large) == [true,false] && Date().timeIntervalSince(began) < 0.9,"\(mode) \(sent.map(large)) \(Date().timeIntervalSince(began))")
            precondition(w.selected?.suggestion.text == ClaudeProtocol.reply && w.selected?.issue == nil && w.cloudIssue.isEmpty && w.selected?.suggestion.label.contains("受限") == false,"\(w.selected!)")
            sent = try await ask(story)
            precondition(sent.map(large) == [false] && ClaudeProtocol.warmed.isEmpty && w.selected?.warning == nil,"\(mode) \(sent.map(large)) \(w.selected?.warning ?? "")")
            ClaudeProtocol.sent = []; w.lengthen(w.selected!.id); try await settle(w)
            precondition(ClaudeProtocol.sent.map(large) == [false] && w.selected?.issue == nil)
        }
        // An early request has found that out already, so the question itself does not try again.
        try await warmedUp("shelf-limit"); ClaudeProtocol.sent = []
        w.source = .system; w.listening = true; w.includeMe = false; w.autoAnswer = true; w.prepareEarly = true
        w.heard("How would you roll out a schema change without any downtime?",start:0,final:false)
        for _ in 0..<50 where ClaudeProtocol.sent.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        try await Task.sleep(for:.milliseconds(100))
        w.heard("How would you roll out a schema change without any downtime?",start:0,final:true)
        for _ in 0..<100 where w.history.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        try await settle(w)
        precondition(ClaudeProtocol.sent.map(large) == [true,false] && w.selected?.suggestion.text.contains(ClaudeProtocol.reply) == true,"\(ClaudeProtocol.sent.map(large)) \(w.selected!.suggestion)")
        w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source; w.prepareEarly = early

        // It takes the library and stays silent. The small request is sent before anything has to stand in, and its answer has no cards to name.
        try await warmedUp("shelf-silent")
        sent = try await ask(story)
        precondition(sent.map(large) == [true,false] && w.selected!.latency! < 950 && w.selected?.suggestion.text == ClaudeProtocol.reply && w.selected?.warning == nil && w.selected?.issue == nil,"\(w.selected!)")
        // What it was given to keep is gone. That can happen once. After the second time it is not sent again in this meeting.
        try await warmedUp("shelf-lost"); ClaudeProtocol.warmed = []
        for expected in [true,true,false,false] {
            sent = try await ask(story)
            precondition(sent.map(large) == [expected] && ClaudeProtocol.warmed.isEmpty && w.selected?.suggestion.text == ClaudeProtocol.reply,"\(sent.map(large))")
        }

        // Not even the first copy is taken. The check before a meeting says what that means, and the questions are answered all the same.
        w.clearSession(); w.cloud = try client("shelf-full")
        w.warmLibrary()
        for _ in 0..<100 where w.knowledgeIssue.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        precondition(w.knowledgeIssue.contains("最相关的几篇") && w.knowledgeIssue.contains("受限"),w.knowledgeIssue)
        w.knowledgeIssue = ""
        sent = try await ask(around)
        precondition(ClaudeProtocol.sent.count == 1 && !large(sent[0]) && w.selected?.issue == nil,"no new try within a minute")
        // An id that did not come along is a slip of the model. My answer to another question does not appear for it.
        let boxes = (1...40).map { Record(type:.pair,title:"What is in box number \($0)?",body:"Box \($0) holds plums.",kind:.technical) }
        precondition(w.persist(w.records + boxes))
        sent = try await ask(around)
        let other = w.libraryAnswers.first { !sent[0].contains("Prepared reference \($0.key), ") }!
        ClaudeProtocol.reply = "[[\(other.key)]]"
        sent = try await ask(around)
        precondition(sent.count == 1 && !sent[0].contains("Prepared reference \(other.key), ") && w.selected?.suggestion.text.contains(other.value.body) == false && w.selected?.issue != nil,"\(other.key) \(w.selected!.suggestion)")
        precondition(w.persist(w.records.filter { !boxes.contains($0) }))
        let check = Preflight(probes:.init(peak:{ _,_,_ in 0 },speech:{ _ in },microphone:{ .authorized },speakers:{ false }))
        await check.run(w)
        precondition(check.results[.api]?.state == .good && check.results[.material]?.state == .note && check.results[.material]?.text.contains("收不下") == true,"\(check.results)")

        // The same for a remark in a discussion.
        ClaudeProtocol.reply = "I would press the neck.\nThey talked about pears.\nWhich kind is it?"
        w.input = "Somebody said that a ripe pear feels soft at the neck."
        ClaudeProtocol.sent = []; w.joinDiscussion(); try await settle(w)
        precondition(ClaudeProtocol.sent.map(large) == [false] && ClaudeProtocol.sent[0].contains("Prepared reference, not spoken | How do you tell a ripe pear") && w.selected?.contribution?.ask == "Which kind is it?","\(ClaudeProtocol.sent)")
        try await warmedUp("shelf-limit")
        w.input = "Somebody said that a ripe pear feels soft at the neck."
        ClaudeProtocol.sent = []; w.joinDiscussion(); try await settle(w)
        precondition(ClaudeProtocol.sent.map(large) == [true,false] && w.selected?.contribution?.ask == "Which kind is it?" && w.cloudIssue.isEmpty)

        w.cloud = nil; w.clearSession(); w.patience = patience; w.knowledgeIssue = ""
        precondition(w.persist(records))
        print("PASS a library that is not in store, not taken, silent or lost")
    }
    /// A slow or broken service never leaves me without words, and an hour of talk is remembered to the first line.
    @MainActor static func testHour(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode:String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:true,session:session) }
        let auto = w.autoAnswer, include = w.includeMe, source = w.source, patience = w.patience
        w.clearSession(); w.patience = (0.3,0.4,1.5,0.6)
        // The first request hangs. Something to say appears in time, and gives way to the answer of the second request.
        ClaudeProtocol.calls = 0; w.cloud = try client("hang-once")
        let asked = Date()
        w.ask("What is a write-ahead log used for?",independent:true)
        while w.selected!.suggestion.text.sentences.count < 3, Date().timeIntervalSince(asked) < 3 { try await Task.sleep(for:.milliseconds(10)) }
        let stood = w.selected!.suggestion.text, waited = Date().timeIntervalSince(asked)
        precondition(waited < 0.6 && !stood.contains("measure cache hits") && w.generating,"\(waited): \(stood)")
        try await settle(w)
        precondition(w.selected?.suggestion.text == "I learned to measure cache hits." && ClaudeProtocol.calls == 2 && w.selected?.issue == nil,"\(w.selected!.suggestion)")
        // Once I may have begun to read it aloud, it stays and the answer continues below. My voice says so, or some time has passed.
        // While somebody listens for my voice and hears nothing, it gives way however long it stood there. Only the first sentence stays.
        let patient = w.patience
        for (listens,speaks,slow) in [(true,true,false),(true,false,true),(false,false,true)] {
            w.clearSession(); w.includeMe = listens; w.source = .system; w.listening = listens; w.patience = slow ? (0.1,1.6,3,0.6) : (0.2,0.6,2,0.6)
            ClaudeProtocol.calls = 0; w.cloud = try client("hang-once")
            let asked = Date()
            w.ask("How does a vector clock order two events?",independent:true)
            while w.selected!.suggestion.text.sentences.count < 3, Date().timeIntervalSince(asked) < 3 { try await Task.sleep(for:.milliseconds(10)) }
            let stood = w.selected!.suggestion.text
            if speaks { w.heardMine("Let me start with",start:90_000,final:false) }
            try await settle(w)
            let kept = listens && !speaks ? stood.sentences[0] + " " : stood + "\n\n"
            precondition(w.selected?.suggestion.text == kept + "I learned to measure cache hits." && ClaudeProtocol.calls == 2,"\(listens) \(speaks) \(slow): \(w.selected!.suggestion.text)")
        }
        w.clearSession(); w.listening = false; w.includeMe = include; w.source = source; w.patience = patient
        // A prepared answer that is only close to the question says so for as long as it stands there.
        let mine = w.records
        precondition(w.save(Record(type:.pair,title:"How does the gripper know when to stop squeezing a tomato?",body:"The gripper measures its own motor current.")))
        let around = "If the gripper gets hold of a very ripe tomato from another farm, when would it decide to stop squeezing?"
        for (mode,speaks) in [("hang-once",false),("hang-once",true),("silent",true)] {
            w.clearSession(); w.includeMe = true; w.source = .system; w.listening = true
            ClaudeProtocol.calls = 0; w.cloud = try client(mode)
            let asked = Date()
            w.ask(around,independent:true)
            precondition(w.selected?.suggestion.guess == false,"nothing stands there yet")
            while w.selected?.suggestion.text.contains("motor current") != true, Date().timeIntervalSince(asked) < 3 { try await Task.sleep(for:.milliseconds(10)) }
            precondition(w.selected?.suggestion.text.hasSuffix("The gripper measures its own motor current.") == true && w.selected?.suggestion.guess == true && w.selected?.warning == nil,"\(w.selected!.suggestion)")
            if speaks { w.heardMine("Let me start with",start:90_000,final:false) }
            try await settle(w)
            // It goes with the words it is about, and it stays with them when I have begun to say them.
            precondition(w.selected?.suggestion.guess == speaks && w.selected?.suggestion.text.contains("motor current") == speaks,"\(mode) \(speaks): \(w.selected!.suggestion)")
        }
        // The model names the very answer that stands there. It was the right one, so nothing moves and the mark goes, also in the middle of my reading it.
        let same = w.libraryAnswers.first { $0.value.title.contains("tomato") }!.key
        for (reply,speaks,sure) in [("[[\(same)]]",true,true),("[[\(same)]] It also stops after a second.",true,true),("It stops by itself.",true,false),("[[\(same)]]",false,true)] {
            w.clearSession(); w.includeMe = true; w.source = .system; w.listening = true
            ClaudeProtocol.reply = reply; w.cloud = try client("late")
            w.ask(around,independent:true)
            for _ in 0..<200 where w.selected?.suggestion.guess != true { try await Task.sleep(for:.milliseconds(10)) }
            // My microphone hears me before the first words of mine have been recognized. The room was quiet until then.
            for level in Array(repeating:Float(0.004),count:9) + (speaks ? [0.2,0.2,0.2] : []) { w.heardLevel(level) }
            try await settle(w)
            let said = w.selected!.suggestion
            precondition(said.text.contains("motor current") && said.guess != sure && said.text.hasSuffix(reply.components(separatedBy:"]] ").last!.contains("[[") ? "motor current." : reply.components(separatedBy:"]] ").last!),"\(reply) \(speaks): \(said)")
            guard !sure else { continue }
            // A short version of the real answer is no guess, and the longer one is what it was before.
            ClaudeProtocol.reply = "It measures the current."; w.cloud = try client("reply")
            w.shorten(w.selected!.id); try await settle(w)
            precondition(w.selected?.suggestion.text == "It measures the current." && w.selected?.suggestion.guess == false,"\(w.selected!.suggestion)")
            w.restoreOriginal(w.selected!.id)
            precondition(w.selected?.suggestion.text == said.text && w.selected?.suggestion.guess == true,"\(w.selected!.suggestion)")
        }
        // It names that one and another one. The second one comes below, and nothing is a guess any more.
        precondition(w.save(Record(type:.pair,title:"How heavy can a crate of pears be?",body:"Up to twelve kilos.")))
        let named = ["tomato","crate"].map { part in w.libraryAnswers.first { $0.value.title.contains(part) }!.key }
        w.clearSession(); w.includeMe = true; w.source = .system; w.listening = true
        ClaudeProtocol.reply = "[[\(named[0])]] [[\(named[1])]]"; w.cloud = try client("late")
        w.ask(around,independent:true)
        for _ in 0..<200 where w.selected?.suggestion.guess != true { try await Task.sleep(for:.milliseconds(10)) }
        for level in Array(repeating:Float(0.004),count:9) + [0.2,0.2,0.2] { w.heardLevel(level) }
        try await settle(w)
        precondition(w.selected?.suggestion.text.hasSuffix("motor current.\n\nUp to twelve kilos.") == true && w.selected?.suggestion.guess == false,"\(w.selected!.suggestion)")
        // Numbers in a block of code are no claims about me, whatever the question was.
        w.clearSession(); w.listening = false
        ClaudeProtocol.reply = "I would check it like this:\n```python\ndef add(a, b):\n    return a + b\n\nassert add(17, 26) == 43\n```"; w.cloud = try client("reply")
        w.ask("Tell me about a time you wrote a small test.",independent:true); try await settle(w)
        precondition(w.selected?.suggestion.kind == .behavioral && w.selected?.suggestion.text.contains("def add(a, b):\n    return a + b\n\nassert add(17, 26) == 43\n```") == true,"\(w.selected!.suggestion)")
        // A story of mine that is only close stands in like any other, and the first word of the model never takes its place.
        precondition(w.save(Record(type:.story,title:"The dashboard for the ferry",tags:"dashboard",body:"I built a dashboard for the ferry company.")))
        w.clearSession(); w.includeMe = true; w.source = .system; w.listening = true
        ClaudeProtocol.reply = "I once built a dashboard in a week."; w.cloud = try client("late")
        w.ask("Tell me about a time you built a dashboard.",independent:true)
        precondition(w.selected?.suggestion.text == Engine.example && w.selected?.suggestion.guess == false,"\(w.selected!.suggestion)")
        for _ in 0..<200 where w.selected?.suggestion.guess != true { try await Task.sleep(for:.milliseconds(10)) }
        precondition(w.selected?.suggestion.text.contains("ferry company") == true,"\(w.selected!.suggestion)"); try await settle(w)
        precondition(w.selected?.suggestion.text.hasSuffix("I once built a dashboard in a week.") == true && w.selected?.suggestion.text.contains("ferry company") == false,"\(w.selected!.suggestion)")
        // A refusal takes back what was written. What I can say instead is there at once, whoever writes the next answer.
        w.clearSession(); w.patience.standIn = 0; ClaudeProtocol.reply = "One sentence is there."; w.cloud = try client("withdrawn")
        w.ask("How does a skip list work?",independent:true)
        for _ in 0..<200 where w.selected?.issue == nil { try await Task.sleep(for:.milliseconds(5)) }
        precondition(w.selected?.issue != nil && w.selected!.suggestion.text.sentences.count >= 3 && !w.selected!.suggestion.text.contains("One sentence"),"\(w.selected!.suggestion)"); try await settle(w)
        // A question I typed myself waits for its own answer, and nothing that is only close appears above it.
        w.clearSession(); w.patience.standIn = 0.1; ClaudeProtocol.reply = "It stops by itself."; w.cloud = try client("late")
        w.questionDraft.text = around; w.submitQuestion()
        for _ in 0..<30 { try await Task.sleep(for:.milliseconds(10)); precondition(w.selected?.suggestion.text == "正在回答…","\(w.selected?.suggestion.text ?? "-")") }
        try await settle(w)
        precondition(w.selected?.suggestion.text == "It stops by itself." && w.selected?.suggestion.guess == false,"\(w.selected!.suggestion)")
        w.patience.standIn = patient.standIn
        w.clearSession(); w.listening = false; w.includeMe = include; w.source = source
        // The closest one also says so when no model writes anything.
        let only = w.preparedOnly
        w.preparedOnly = true; w.ask(around,independent:true)
        precondition(!w.generating && w.selected?.suggestion.guess == true && w.selected?.suggestion.text.contains("motor current") == true,"\(w.selected!.suggestion)")
        w.preparedOnly = only; w.cloud = try client("denied")
        w.ask(around,independent:true); try await settle(w)
        precondition(w.hasModel || w.selected?.suggestion.guess == true && w.selected?.suggestion.text.contains("motor current") == true,"\(w.selected!.suggestion)")
        w.clearSession()
        precondition(w.persist(mine))
        // A dropped connection is asked again at once.
        // A rate limit that outlasts my patience is not waited for.
        let limitedAt = Date(); w.patience.limit = 5; w.cloud = try client("limited")
        w.ask("How does leader election work?",independent:true)
        // How long the model on this Mac then takes to write is another matter.
        while w.selected?.issue?.contains("请求受限") != true, Date().timeIntervalSince(limitedAt) < 6 { try await Task.sleep(for:.milliseconds(20)) }
        precondition(Date().timeIntervalSince(limitedAt) < 1.5,"\(w.selected!.issue ?? "-") after \(Date().timeIntervalSince(limitedAt))"); try await settle(w)
        precondition(w.selected?.issue?.contains("请求受限") == true)
        w.patience.limit = 1.5
        ClaudeProtocol.calls = 0; w.cloud = try client("drop-once")
        w.ask("How does consistent hashing work?",independent:true); try await settle(w)
        precondition(w.selected?.suggestion.text.hasSuffix("I learned to measure cache hits.") == true && ClaudeProtocol.calls == 2 && w.selected?.issue == nil,"\(w.selected!.suggestion)")
        // It writes a few words and then nothing more. The question goes out again, and the few words give way.
        ClaudeProtocol.calls = 0; w.cloud = try client("stub-once")
        w.ask("How does a skip list work?",independent:true); try await settle(w)
        precondition(w.selected?.suggestion.text.hasSuffix("I learned to measure cache hits.") == true && ClaudeProtocol.calls == 2 && w.selected?.issue == nil,"\(ClaudeProtocol.calls): \(w.selected!.suggestion) \(w.selected!.issue ?? "-")")
        // The same with half a block of code, which is no use to anyone.
        ClaudeProtocol.calls = 0; w.cloud = try client("half-code-once")
        w.ask("Write a Python function that returns the last item of a list.",independent:true); try await settle(w)
        precondition(ClaudeProtocol.calls == 2 && w.selected?.codeReference?.code.contains("return a[-1]") == true && w.selected?.issue == nil,"\(ClaudeProtocol.calls): \(w.selected!.suggestion)")
        // It never gets any further: whole sentences, never half of one, and an end to the waiting.
        let stuckAt = Date(); ClaudeProtocol.calls = 0; w.cloud = try client("stub")
        w.ask("How does a Merkle tree work?",independent:true)
        while w.selected!.suggestion.text.sentences.count < 3, Date().timeIntervalSince(stuckAt) < 5 { try await Task.sleep(for:.milliseconds(20)) }
        let covered = Date().timeIntervalSince(stuckAt)
        precondition(covered < 1.6,"something to say while it is stuck: \(covered)"); try await settle(w)
        precondition(w.selected?.issue != nil && !w.selected!.suggestion.text.hasSuffix("I learned") && w.selected!.suggestion.text.sentences.count >= 3 && ClaudeProtocol.calls <= 3,"\(ClaudeProtocol.calls): \(w.selected!.suggestion.text)")
        // The model on this Mac is watched in the same way.
        for (words,report) in [(["One."],true),([],false)] {
            var last = "", problem = ""
            do { try await LocalModel.watched(first:0.2,between:0.2,update:{ last = $0 }) { say in words.forEach(say); try await Task.sleep(for:.seconds(20)) } } catch { problem = error.localizedDescription }
            precondition(problem.contains("太久没有回应") && last == (report ? "One." : ""),"\(problem) \(last)")
        }
        var whole = ""
        try await LocalModel.watched(first:0.2,between:0.2,update:{ whole = $0 }) { say in say("One."); say("One. Two.") }
        precondition(whole == "One. Two.")
        // Nothing ever comes back.
        w.cloud = try client("silent")
        w.ask("How does a gossip protocol spread membership?",independent:true); try await settle(w)
        precondition(w.selected?.issue?.contains("太久没有回应") == true && w.selected!.suggestion.text.sentences.count >= 3,"\(w.selected!.suggestion.text) \(w.selected!.issue ?? "-")")
        w.patience = patience
        // Listening that breaks off starts again by itself, but not forever.
        var resumed = 0
        let resume = w.resume
        w.resume = { resumed += 1 }
        w.source = .system
        // Stop during the gap stays a stop.
        w.listening = true; w.captureFailed("听写中断。"); w.stop()
        try await Task.sleep(for:.milliseconds(700))
        precondition(resumed == 0 && !w.restarting,"stop wins over a restart")
        w.forgetRestarts()
        for round in 1...4 {
            w.listening = true
            w.captureFailed("听写中断。")
            precondition(!w.listening && !w.history.isEmpty && w.restarting == (round < 4) && !w.promptBlocked)
            try await Task.sleep(for:.milliseconds(700))
            precondition(resumed == min(round,3),"round \(round): \(resumed)")
        }
        w.resume = resume
        // One hour: about 700 passages and 70 questions. It begins while I am still in the middle of a sentence.
        w.includeMe = true; w.listening = true
        for words in ["And","And before","And before we","And before we move","And before we move on","And before we move on to the"] {
            w.heardMine(words,start:0,final:false)
            try await Task.sleep(for:.milliseconds(250))
        }
        w.clearSession(); w.begin(); w.cloud = try client("success"); w.includeMe = true; w.autoAnswer = true; w.listening = true
        ClaudeProtocol.sent = []
        w.heard("Our team is called Bluebird and we own the thermal lab.",start:0,final:true)
        let topics = ["a queue","a cache","an index","a lock","a shard","a replica","a schema","a proxy","a token","a batch"]
        var worst = 0.0, clock = 1.0
        for i in 1...700 {
            clock += 5
            let begin = Date()
            if i % 10 == 0 {
                w.heard("How would you size \(topics[(i/10)%10]) for region \(i)?",start:clock,final:false)
                w.heard("How would you size \(topics[(i/10)%10]) for region \(i)?",start:clock,final:true)
            } else if i % 3 == 0 { w.heardMine("In my last project we handled case \(i) with a small service and a test.",start:clock,final:true) }
            else { w.heard("On our side case \(i) came from the nightly build and it took a while.",start:clock,final:true) }
            _ = w.timeline.count
            worst = max(worst,Date().timeIntervalSince(begin))
            if i % 10 == 0 { for _ in 0..<100 where w.hasOutputInProgress || !w.held.isEmpty { try await Task.sleep(for:.milliseconds(5)) } }
        }
        for _ in 0..<60 where !w.held.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        try await settle(w)
        w.ask("What was the name of the interviewer's team?"); try await settle(w)
        let last = ClaudeProtocol.sent.last!, body = try JSONSerialization.jsonObject(with:Data(last.utf8)) as! [String:Any]
        let parts = (body["messages"] as! [[String:Any]])[0]["content"] as! [[String:Any]]
        let texts = parts.map { $0["text"] as! String }
        let marks = parts.indices.filter { parts[$0]["cache_control"] != nil }
        precondition(texts[0].contains("Our team is called Bluebird") && (1...700).allSatisfy { i in last.contains(i % 10 == 0 ? "region \(i)?" : "case \(i) ") },"every line is still there")
        precondition(marks == [parts.count-2] && last.contains("[Draft] ") && parts.count > 10,"one cache mark, on the last closed block: \(marks) of \(parts.count)")
        precondition(w.history.count >= 60 && w.selected?.contextLabel.isEmpty == false,"\(w.history.count) answers kept")
        // Without the library, no shorter cache mark may stand before the one on the conversation.
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        w.ask("What else did we say about the thermal lab?"); try await settle(w)
        let bare = try JSONSerialization.jsonObject(with:Data(ClaudeProtocol.sent.last!.utf8)) as! [String:Any]
        precondition((bare["system"] as! [[String:Any]]).allSatisfy { ($0["cache_control"] as? [String:String])?["ttl"] == "1h" } && ((bare["messages"] as! [[String:Any]])[0]["content"] as! [[String:Any]]).count > 10)
        precondition(worst < 0.1,"one passage never holds up the interface: \(worst)")
        print("PASS one hour: \(w.dialogue.count) passages, \(w.history.count) answers, slowest step \(Int(worst*1000)) ms, \(last.count) characters sent, \(parts.count-1) blocks")
        // The whole hour is on disk when listening stops, and starting over leaves it there.
        let before = w.meetings.count
        w.stop()
        let kept = try w.meetingStore.load().meetings.first!
        precondition(kept == w.meetings.first && w.meetings.count <= before + 1 && kept.answered >= 60,"\(kept.answered) answers kept")
        let all = kept.entries.map(\.text).joined(separator:" ")
        let lost = (1...700).filter { !all.contains($0 % 10 == 0 ? "region \($0)?" : "case \($0) ") }
        precondition(all.contains("Bluebird") && lost.isEmpty,"every line is archived, except \(lost)")
        precondition(Set(kept.entries.map(\.who)).isSuperset(of:["对方","我"]) && kept.entries.map(\.at) == kept.entries.map(\.at).sorted())
        // A short break belongs to the same meeting. Half an hour does not.
        w.separateMeetings(at:Date().addingTimeInterval(20*60))
        precondition(w.archived && w.meetingID == kept.id && w.dialogue.count > 0)
        // Nothing is cleared while it cannot be saved.
        let folder = w.meetingStore.folder.path
        w.dialogue.append(Line(.mine,"One more thing."))
        try FileManager.default.setAttributes([.posixPermissions:0o500],ofItemAtPath:folder)
        w.nextMeeting()
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:folder)
        precondition(!w.archived && !w.archiveIssue.isEmpty && w.meetingID == kept.id && w.dialogue.count > 0,"kept when saving fails")
        w.separateMeetings(at:Date().addingTimeInterval(31*60))
        precondition(w.archiveIssue.isEmpty && w.meetings.first?.id == kept.id && w.meetings.first?.entries.last?.text.hasSuffix("One more thing.") == true)
        precondition(w.startedAt == nil && w.dialogue.count == 0 && w.meetingID != kept.id)
        // What is said while saving is off is not written down later, even when saving is switched on again.
        func saved(_ text:String) throws -> Int { try w.meetingStore.load().meetings.filter { $0.entries.contains { $0.text.contains(text) } }.count }
        w.keepMeetings = false; w.begin(); w.dialogue.append(Line(.mine,"Not for the record.")); w.stop()
        try await Task.sleep(for:.seconds(1.1))
        w.keepMeetings = true; w.begin(); w.dialogue.append(Line(.mine,"This is for the record.")); w.stop()
        let off = try saved("Not for the record"), on = try saved("This is for the record")
        precondition(off == 0 && on == 1 && w.archived)
        // A sound check is not kept. Practice with the microphone and the interview after it are two records.
        w.clearSession(); w.source = .system; w.trying = true
        w.openRecord(); w.begin(); w.dialogue.append(Line(.other,"Testing the sound.")); w.stop()
        try await Task.sleep(for:.seconds(1.1))
        w.source = .microphone; w.openRecord(); w.begin(); w.dialogue.append(Line(.practice,"A practice question.")); w.stop()
        try await Task.sleep(for:.seconds(1.1))
        w.source = .system; w.openRecord(); w.begin(); w.dialogue.append(Line(.other,"The real interview.")); w.stop()
        // Falling back to the microphone and returning stays one interview.
        for source in [SourceApp.microphone,.system] { w.source = source; w.openRecord(); w.begin(); w.dialogue.append(Line(.other,"Still the interview.")); w.stop() }
        let sound = try saved("Testing the sound"), practice = try saved("A practice question"), real = try saved("The real interview"), still = try saved("Still the interview")
        precondition(sound == 0 && practice == 1 && real == 1 && still == 1 && w.meetings[0].entries.count == 1 && w.meetings[1].entries.count == 1,"\(w.meetings.prefix(2))")
        // Overlapping speech reads in the order it began.
        w.clearSession(); w.includeMe = true; w.source = .system; w.listening = true; w.begin()
        w.heard("So the thing I wanted to ask about",start:0,final:false)
        try await Task.sleep(for:.milliseconds(1100))
        w.heardMine("Yeah.",start:1,final:true)
        w.heard("So the thing I wanted to ask about is the cache.",start:0,final:true)
        w.stop()
        precondition(w.meetings[0].entries.map(\.who) == ["对方","我"] && w.meetings[0].entries[0].at <= w.meetings[0].entries[1].at,"\(w.meetings[0].entries)")
        w.clearSession()
        w.autoAnswer = auto; w.includeMe = include; w.source = source; w.cloud = nil
    }
    static func writeCards(to folder:URL) throws {
        let cards = [
            ("limiter.md","id: limiter\ngroup: Projects\ntopic: Order API\nmy_role: built\nstatus: active\nchecked: 2026-12-01\nsources: [\"[[Order API notes]]\"]\nkeywords: [rate limit, Redis]\ncovers: [decision, metric]",
             "# Why I chose a token bucket\n- Fact: I replaced a fixed window with a token bucket.\n- Number: p95 rose from 40 ms to 43 ms in a load test on my laptop.\n- Do not say: That it ran in production."),
            ("gateway.md","id: gateway\ngroup: Projects\ntopic: Order API\nmy_role: others\nstatus: active\nchecked: 2026-12-01\nsources: [\"[[Order API notes]]\"]\nkeywords: [gateway]",
             "# Who set up the API gateway\n- Fact: A teammate set up the gateway for 90 services."),
            ("running.md","id: running\ngroup: Life\ntopic: Health\nprivate: true\nstatus: active\nchecked: 2026-12-01\nsources: [\"[[Order API notes]]\"]\nkeywords: [knee injury]",
             "# Knee injury\n- Fact: I stopped running after a knee injury."),
            ("draft.md","id: draft\ngroup: Projects\ntopic: Order API\nmy_role: built\nstatus: draft","# Not checked yet\n- Fact: UNREVIEWED CLAIM."),
            ("contact.md","id: contact\ngroup: Life\ntopic: Contact\nstatus: active\nchecked: 2026-12-01\nsources: [x]","# Contact\n- Fact: Reach me at alex@example.com."),
        ]
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for (name,fields,body) in cards { try Data("---\n\(fields)\n---\n\(body)\n".utf8).write(to:folder.appendingPathComponent(name)) }
        try Data("# Index\nNot a card.\n".utf8).write(to:folder.appendingPathComponent("00 Index.md"))
    }
    // Cards from the folder to the answer: preview, snapshot, warm-up, citations and gaps.
    @MainActor static func testKnowledge(_ w:Workspace,folder:URL) async throws {
        try writeCards(to:folder)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode:String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:true,session:session) }
        func read() async throws -> KnowledgeUpdate {
            w.knowledgeUpdate = nil
            w.readKnowledge(from:folder)
            for _ in 0..<100 where w.readingKnowledge { try await Task.sleep(for:.milliseconds(20)) }
            return w.knowledgeUpdate!
        }
        let first = try await read()
        precondition(w.knowledge.facts.isEmpty,"reading alone changes nothing")
        precondition(first.added.count == 5 && first.applied(to:w.knowledge).enabled.count == 3 && first.blocked.map(\.id) == ["contact"] && first.found.skipped == ["00 Index.md"])
        precondition(w.apply(first) && w.knowledge.enabled.map(\.id) == ["running","gateway","limiter"])
        w.knowledgeUpdate = nil
        w.clearSession()
        w.cloud = try client("cited")
        w.ask("Tell me about a hard decision you made on the Order API.")
        try await settle(w)
        precondition(w.selected?.suggestion.text == "I chose a token bucket. The p95 went from 40 ms to 43 ms.","the citation line is never shown")
        precondition(w.selected?.suggestion.hits.map { $0.record.card?.id } == ["gateway"],"cited cards become the evidence, an unknown number is ignored")
        precondition(w.selected?.warning == "数字请核对","numbers from another card are flagged")
        w.ask("Tell me about a time you resolved an escalation.",independent:true)
        precondition(w.selected?.suggestion.label == "正在查知识卡" && w.generating,"no local match still asks the model")
        try await settle(w)
        w.cloud = try client("uncovered")
        w.ask("Tell me about a time you measured retention.",independent:true)
        try await settle(w)
        precondition(w.selected?.warning == "资料里没有，已记入待补" && w.selected?.notice == nil && w.knowledge.gaps.map(\.question) == ["Tell me about a time you measured retention."])
        w.ask("Tell me about a time you measured retention.",fresh:true,independent:true)
        try await settle(w)
        precondition(w.knowledge.gaps.count == 1,"one entry per question")
        w.cloud = try client("success")
        w.shorten(w.selected!.id)
        try await settle(w)
        precondition(w.selected?.brief == true && w.selected?.warning == "资料里没有，已记入待补","the warning survives 短")
        // No citation: local guesses are not shown as evidence.
        w.cloud = try client("success")
        w.ask("Tell me about a hard decision you made on the Order API.",fresh:true,independent:true)
        try await settle(w)
        precondition(w.selected?.suggestion.hits.contains { $0.record.card != nil } == false && w.selected?.warning == "模型没有说明依据，请核对",
                     "\(w.selected!.suggestion.hits.map(\.record.title)) \(w.selected!.warning ?? "-") \(w.selected!.suggestion.label) \(w.selected!.suggestion.text)")
        // A private card travels only with a question about it.
        ClaudeProtocol.sent = []
        w.cloud = try client("personal")
        w.ask("Tell me about your knee injury.",independent:true)
        try await settle(w)
        precondition(w.selected?.suggestion.hits.map { $0.record.card?.id } == ["running"] && ClaudeProtocol.sent.last!.contains("[3] Knee injury"))
        // Saving such an answer would send it with every request, so it starts switched off and says why.
        w.editTurn()
        precondition(w.editor?.active == false && w.editorWarning.contains("私人知识卡"))
        w.editor = nil
        precondition(w.editorWarning.isEmpty)
        w.ask("Tell me about a hard decision you made on the Order API.",fresh:true,independent:true)
        try await settle(w)
        w.editTurn()
        precondition(w.editor?.active == true && w.editorWarning.isEmpty)
        w.editor = nil
        precondition(!ClaudeProtocol.sent.last!.contains("stopped running"),"private card stays out of other requests")
        precondition(w.knowledgeTopics.map(\.title) == ["Order API"] && w.cards(ofTopic:w.knowledgeTopics[0].id).count == 2,"private cards never become drafts")
        let picked = Preparation.evidence(w.cards(ofTopic:w.knowledgeTopics[0].id),for:"Why did you choose a token bucket?",limit:1)
        precondition(picked.map { $0.record.card?.id } == ["limiter"] && picked[0].excerpt == picked[0].record.body,"drafts use whole cards")
        let preparedOnly = w.preparedOnly
        w.preparedOnly = true
        w.ask("Tell me about your knee injury.",independent:true)
        precondition(w.selected?.warning == "这题要用私人知识卡，需要模型来回答" && w.selected?.suggestion.text.contains("running") == false,"prepared answers only: say why there is no answer")
        w.preparedOnly = preparedOnly
        // Longer and shorter versions keep the private card and its limits, even if the model did not cite it.
        w.cloud = try client("success")
        w.ask("Tell me about your knee injury.",fresh:true,independent:true)
        try await settle(w)
        w.lengthen(w.selected!.id)
        try await settle(w)
        precondition(ClaudeProtocol.sent.last!.contains("stopped running after a knee injury"),"长 keeps the private card")
        // Nothing to cite: other providers, or no cards at all, never get a warning about sources.
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:false,session:session)
        w.ask("Tell me about a hard decision you made on the Order API.",fresh:true,independent:true)
        try await settle(w)
        precondition(w.selected?.warning == nil && w.selected?.suggestion.hits.contains { $0.record.card?.id == "limiter" } == true,"the sent cards stay listed without a warning")
        // Switching a group off also applies to answers already on screen.
        let openAI = w.history.first { $0.suggestion.hits.contains { $0.record.card?.id == "running" } }!
        w.setGroup("Life",on:false)
        w.cloud = try CloudClient(key:"personal",model:.opus,useLibrary:false,session:session)
        w.shorten(openAI.id)
        try await settle(w)
        precondition(!ClaudeProtocol.sent.last!.contains("My role") && !ClaudeProtocol.sent.last!.contains("Checked fact card"),"a hidden card is not sent by 短")
        w.setGroup("Life",on:true)
        w.cloud = try client("unrelated")
        w.ask("How does rate limiting work?",independent:true)
        try await settle(w)
        precondition(w.selected?.suggestion.text == "A token bucket allows short bursts." && w.knowledge.gaps.count == 1)
        // Hiding a group and pausing a card take them out of use at once.
        w.setGroup("Life",on:false)
        precondition(w.knowledge.enabled.map(\.id) == ["gateway","limiter"])
        let file = folder.appendingPathComponent("limiter.md")
        let text = try String(contentsOf:file,encoding:.utf8)
        try Data(text.replacingOccurrences(of:"status: active",with:"status: conflict").utf8).write(to:file)
        precondition(w.knowledge.enabled.count == 2,"an edited note changes nothing until I update")
        let second = try await read()
        precondition(second.paused.map(\.id) == ["limiter"] && second.added.isEmpty && second.changed.isEmpty && w.apply(second))
        precondition(w.knowledge.enabled.map(\.id) == ["gateway"] && w.knowledge.hiddenGroups == ["Life"] && w.knowledge.gaps.count == 1)
        w.knowledgeUpdate = nil
        try Data(text.utf8).write(to:file)
        let third = try await read()
        precondition(w.apply(third))
        w.knowledgeUpdate = nil
        w.setGroup("Life",on:true)
        // A prepared answer from the same folder appears at once, without a request, and joins what every request sends.
        let prepared = folder.appendingPathComponent("intro.md")
        try Data("---\nid: intro\ngroup: Prepared\ntopic: Introduction\nstatus: active\nchecked: 2026-12-01\nsources: [resume]\nasks:\n  - \"What drives you, and why?\"\n---\n# What do you care about at work?\nI like tools that tell the truth.\n".utf8).write(to:prepared)
        let fourth = try await read()
        precondition(fourth.applied(to:w.knowledge).answers.count == 1 && fourth.added.map(\.id) == ["intro"] && w.apply(fourth) && w.noteAnswers.map(\.title) == ["What do you care about at work?"])
        w.knowledgeUpdate = nil
        w.cloud = try client("success")
        ClaudeProtocol.sent = []
        w.ask("What drives you and why?",independent:true)
        try await settle(w)
        precondition(w.selected?.suggestion.text == "I like tools that tell the truth." && w.selected?.suggestion.label == "已准备 · 个人问答" && ClaudeProtocol.sent.isEmpty,"shown as written, without a request")
        w.editor = nil
        precondition(w.answer(to:InterviewQuestion(text:"What do you care about at work?"))?.card?.id == "intro","counts as prepared for an interview")
        w.ask("Tell me about a hard decision you made on the Order API.",fresh:true,independent:true)
        try await settle(w)
        precondition(ClaudeProtocol.sent.last!.contains("Prepared reference, not spoken") && ClaudeProtocol.sent.last!.contains("I like tools that tell the truth.") && !ClaudeProtocol.sent.last!.contains("[3] What do you care"),"sent as a prepared text, not as a numbered card")
        // The model may name a prepared answer instead of writing one. Then its text appears word for word.
        w.cloud = try client("reply")
        let id = w.libraryAnswers.first { $0.value.card?.id == "intro" }!.key, words = "I like tools that tell the truth."
        let rows = try JSONSerialization.jsonObject(with:Data(w.libraryText.components(separatedBy:"\n\n")[0].utf8)) as! [[String:String]], named = rows.filter { $0["id"] != nil }
        precondition(!named.isEmpty && named.count == w.libraryAnswers.count && named.allSatisfy { w.libraryAnswers[$0["id"]!]?.body == $0["body"] },"an id means the same answer in the library and on my screen")
        for (reply,shown,label) in [("[[\(id)]]\n@@cards: none@@",words,"已准备 · 模型选用"),("[[\(id)]] And I like tests.\n@@cards: general@@",words + "\n\nAnd I like tests.","请核对"),
                                    ("[[A99]] I would ask first.\n@@cards: general@@","I would ask first.","请核对"),
                                    // Nothing more can arrive after the last word, so an id without its last bracket is an id and a "[" is a part of the text.
                                    ("[[\(id)]",words,"已准备 · 模型选用"),("[\(id)",words,"已准备 · 模型选用"),
                                    ("It returns a list.\n```json\n[\n  {\"id\": 1}\n]\n```\nThat is all.\n@@cards: general@@","It returns a list.\n```json\n[\n  {\"id\": 1}\n]\n```\nThat is all.","代码未运行")] {
            ClaudeProtocol.reply = reply
            w.ask("If you think about your whole career so far, which kind of work do you really care about and why?",independent:true)
            try await settle(w)
            let found = w.selected!
            precondition(found.suggestion.text == shown && found.suggestion.label.hasSuffix(label) && found.warning == nil,"\(reply) → \(found.suggestion.label): \(found.suggestion.text) \(found.warning ?? "")")
            precondition((found.suggestion.hits.first?.record.card?.id == "intro") == shown.hasPrefix(words),"the named answer is what the talk is about now")
            precondition(ClaudeProtocol.sent.last!.contains("in double square brackets") && ClaudeProtocol.sent.last!.contains("\\\"id\\\":\\\"\(id)\\\""),"offered, and the id is in the library")
        }
        // Asked for another version, the prepared one is no answer.
        w.ask("What do you care about at work?",fresh:true,independent:true)
        try await settle(w)
        precondition(!ClaudeProtocol.sent.last!.contains("in double square brackets"),"not offered for another version")
        // Neither is it an answer to a change of the code on screen.
        w.cloud = try client("code")
        w.ask("Write a function that returns the last element of an array.",independent:true)
        try await settle(w)
        w.ask("Now do it without recursion.")
        try await settle(w)
        precondition(w.selected?.previousCode != nil && !ClaudeProtocol.sent.last!.contains("in double square brackets"),"not offered for a change of the code")
        // What people say around an interview gets its answer at once, without a request.
        ClaudeProtocol.sent = []
        w.ask("Hi, thanks for joining. Can you hear me okay?",independent:true)
        precondition(w.selected?.suggestion.text.hasPrefix("I can hear you.") == true && w.selected?.suggestion.generate == false && ClaudeProtocol.sent.isEmpty,"small talk: \(w.selected?.suggestion.text ?? "")")
        let mine = Record(type:.pair,title:"What drives you, and why?",body:"My own version.",kind:.behavioral)
        precondition(w.save(mine))
        w.ask("What drives you and why?",independent:true)
        precondition(w.selected?.suggestion.text == "My own version." && w.answerNotes["intro"]?.contains("个人问答") == true,"an answer saved in Relay wins, and the note says so")
        var draft = mine
        draft.needsReview = true
        precondition(w.save(draft) && w.answerNotes["intro"] == nil && w.answer(to:InterviewQuestion(text:"What drives you, and why?"))?.card?.id == "intro","a draft hides nothing")
        precondition(w.persist(w.records.filter { $0.id != mine.id }))
        w.setGroup("Prepared",on:false)
        precondition(w.noteAnswers.isEmpty,"a switched-off group takes its answers along")
        w.setGroup("Prepared",on:true)
        // Small talk and numbers in earlier lines do not get in the way of a question I prepared for.
        w.dialogue.append(Line(.other,"We have 30 minutes today, and I will ask what drives you."))
        w.ask("What drives you, and why?")
        try await settle(w)
        precondition(w.selected?.suggestion.text == "I like tools that tell the truth.","shown in the middle of a conversation: \(w.selected?.suggestion.text ?? "")")
        // Warm-up sends exactly the text that answers send, and only when it is large enough to matter.
        ClaudeProtocol.warmed = []
        w.warmLibrary()
        let long = Record(type:.story,title:"Long note",body:String(repeating:"Detail about the search project. ",count:140))
        precondition(w.save(long))
        w.warmLibrary()
        for _ in 0..<100 where ClaudeProtocol.warmed.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        precondition(ClaudeProtocol.warmed.count == 1 && ClaudeProtocol.warmed[0].contains("Why I chose a token bucket"))
        precondition(!ClaudeProtocol.warmed[0].contains("UNREVIEWED CLAIM") && !ClaudeProtocol.warmed[0].contains("Knee injury") && !ClaudeProtocol.warmed[0].contains("alex@example.com"))
        w.cloud = try client("denied")
        w.warmLibrary()
        for _ in 0..<100 where w.knowledgeIssue.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        precondition(w.knowledgeIssue.contains("API Key 无效") && !w.knowledgeIssue.contains("最相关的几篇"),"a bad key shows up before the first question: \(w.knowledgeIssue)")
        w.knowledgeIssue = ""
        precondition(w.persist(w.records.filter { $0.id != long.id }))
        // A second launch reads the same snapshot.
        let saved = try KnowledgeStore(beside:folder.deletingLastPathComponent().appendingPathComponent("library.json")).load()
        precondition(saved.enabled == w.knowledge.enabled && saved.gaps.map(\.id) == w.knowledge.gaps.map(\.id))
        w.cloud = nil
        w.clearSession()
        print("PASS knowledge cards: preview, snapshot, groups, citations, gaps, warm-up and restart")
    }
    /// They describe something new, or name another project, and then ask. The last project does not answer that.
    @MainActor static func testDescribed(_ w:Workspace,folder:URL) async throws {
        func answer(_ id:String,_ topic:String,_ title:String,_ body:String,covers:String = "") -> (String,String) {
            (id + ".md","---\nid: \(id)\ngroup: Talks\ntopic: \(topic)\nkind: behavioral\nstatus: active\nchecked: 2026-12-01\nsources: [\"[[Notes]]\"]\ncovers: [\(covers)]\nasks: [\"\(title)\"]\n---\n# \(title)\n\(body)\n")
        }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for (name,text) in [answer("pear","Pear counter","Tell me about Pear counter","It counts pears on a photo of the tree."),answer("pear-test","Pear counter","How did you test Pear counter?","I counted forty trees by hand.",covers:"metric"),
                            answer("kiln","Kiln timer","Tell me about Kiln timer","It switches the kiln off at the right moment."),answer("kiln-test","Kiln timer","How did you test Kiln timer?","I fired a tray of cups every night for a week.",covers:"metric")] {
            try Data(text.utf8).write(to:folder.appendingPathComponent(name))
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg), kept = w.knowledge.facts
        let auto = w.autoAnswer, include = w.includeMe, source = w.source, early = w.prepareEarly, silence = w.silence, setting = w.setting
        let found = try KnowledgeFolder.read(folder)
        precondition(w.apply(KnowledgeUpdate(from:kept,to:found,folder:"")) && w.knowledge.enabled.count == 4,"\(w.knowledge.enabled.map(\.id))")
        w.cloud = try CloudClient(key:"success",model:.opus,useLibrary:true,session:session)
        var clock = 60_000.0
        func reset() { w.clearSession(); w.source = .system; w.listening = true; w.includeMe = true; w.autoAnswer = true; w.prepareEarly = false; w.setting = .interview; clock += 5 }
        func say(_ text:String) async throws { clock += 5; w.heard(text,start:clock,final:true); try await settle(w) }
        let warm = "A board fails only when it is warm.", pear = "I counted forty trees by hand.", kiln = "I fired a tray of cups every night for a week."
        for (said,own) in [([warm,"How would you test it?"],""),([warm + " How would you test it?"],""),(["Right, okay.",warm,"How do you know it works?"],""),(["That is impressive.","How would you test it?"],pear),
                           (["That is impressive. How would you test it?"],pear),([warm,"How did you test it?"],pear),(["I also saw your Kiln timer.","How did you test it?"],kiln),(["I also saw your Kiln timer. How did you test it?"],kiln)] {
            reset()
            try await say("Tell me about Pear counter.")
            precondition(w.selected?.suggestion.text == "It counts pears on a photo of the tree." && w.selected?.about == "Pear counter","\(w.selected!.suggestion)")
            for line in said { try await say(line) }
            precondition(w.history.count == 2 && (own.isEmpty ? w.selected!.latency != nil && ![pear,kiln].contains(w.selected!.suggestion.text) && w.selected!.suggestion.label.contains("已准备") == false : w.selected!.suggestion.text == own),
                         "\(said) → \(w.history.count) \(w.selected!.suggestion.text)")
            // The next one stays with it, and what I did is the project again.
            guard own.isEmpty else { continue }
            try await say("And how would you test that?")
            precondition(w.selected!.question == "And how would you test that?" && w.selected!.suggestion.text != pear,"\(w.selected!.suggestion.text)")
            try await say("Okay. And how did you test your own project?")
            precondition(w.selected!.suggestion.text == pear,"\(w.selected!.suggestion.text)")
        }
        // Somebody asks again. A question that was heard wrong gets the answer to what was meant.
        func reply(_ text:String) async throws { clock += 5; w.heardMine(text,start:clock,final:true); try await settle(w) }
        let garbled = "How did you taste it?", tested = "How did you test it?"
        for (mine,theirs,question,own) in [
            ("Sorry, could you repeat that?",[tested],tested,pear),("Sorry, could you repeat that?",["Sure. How you tested it."],tested,pear),("Sorry?",["Of course.","I asked how you tested it."],tested,pear),
            ("Which part do you mean?",["The testing."],"Tell me about the testing.",pear),("I'm not sure I understand the question.",["No problem. How do you know that it works?"],"How do you know that it works?",pear),
            // I say it back, and they may say yes or no.
            ("So you're asking how I tested it?",[],tested,pear),("How I tested it?",["Yes, exactly."],tested,pear),("You mean how I tested Kiln timer?",[],"How did you test Kiln timer?",kiln),
            ("You mean how I'd make it taste better?",["No, how you tested it."],tested,pear)] {
            reset()
            try await say("Tell me about Pear counter.")
            try await say(garbled)
            let line = w.dialogue.lines.last!
            precondition(w.selected?.question == garbled && ![pear,kiln].contains(w.selected!.suggestion.text),"\(w.selected!.suggestion.text)")
            try await reply(mine)
            for said in theirs { try await say(said) }
            precondition(w.selected?.question == question && w.selected?.suggestion.text == own,"\(mine) \(theirs) → \(w.selected?.question ?? "nothing") \(w.selected?.suggestion.text ?? "")")
            guard mine == "So you're asking how I tested it?" || mine.hasPrefix("How I") else { continue }
            // It is one more answer to the same line, and both screens show what was meant below it.
            precondition(w.history.count == 3 && w.selected!.confirmed && w.selected!.lineID == line.id && w.timeline.contains { $0.turn?.id == w.selected!.id && $0.line?.id == line.id },"\(w.history.map(\.question))")
            w.leaveMac()
            precondition(w.phoneRows.contains { $0.text == tested } && w.phoneRows.last { $0.answer != nil }?.answer?.text == pear,"\(w.phoneRows.map(\.text))")
            w.clearSession(); w.listening = false; w.phoneLeft()
            precondition(w.seat == .mac)
        }
        // "I'd love to hear about it" asks as well, and is nothing about the call.
        for (first,theirs,own) in [("I'd love to hear about your pair of counters.","Your Pear counter.","It counts pears on a photo of the tree."),("I'd like to hear how you taste it.","How you tested it.",kiln)] {
            reset()
            try await say("Tell me about Kiln timer.")
            try await say(first)
            try await reply("Sorry, could you repeat that?")
            try await say(theirs)
            precondition(w.selected?.suggestion.text == own,"\(first) \(theirs) → \(w.selected?.question ?? "nothing") \(w.selected?.suggestion.text ?? "")")
        }
        // My answer stays where it is when they did not hear me, when I begin with their words, when I ask them something, and when there is nothing new.
        for (mine,theirs) in [("I counted forty trees by hand.",["Sorry, could you repeat that?"]),("I counted forty trees by hand.",["You broke up a bit there."]),("How did I test it? By hand, on forty trees.",[]),("How did I test it?",["Yes."]),
                              ("So you're asking how I tested it?",["Exactly."]),("Which tests do you run here?",[]),("Sorry, what was that?",["Never mind."]),("I counted forty trees by hand.",["Thanks, Mirela.","Mirela?"])] {
            reset()
            let hints = w.names
            w.names = "Mirela"
            try await say("Tell me about Pear counter.")
            try await say(tested)
            try await reply(mine)
            for said in theirs { try await say(said) }
            precondition(w.history.count == 2 && w.selected?.suggestion.text == pear,"\(mine) \(theirs) → \(w.history.map(\.question))")
            w.names = hints
        }
        // "Do you mean technically?" may be answered by their next question. It is about the same project, and so is one that they begin again.
        for (first,mine,next,count) in [("Tell me about Pear counter.","Do you mean technically?","How did you test it?",2),("How did you test Pear counter?","Sorry, could you say that again?","How did you test it?",1),
                                        ("How did you test Pear counter?","","So how did you test it?",1),("Tell me about Pear counter. We'll get to your Kiln timer after that.","","How did you test it, and then we'll move on to the next one.",2)] {
            reset()
            try await say("Tell me about Kiln timer.")
            try await say(first)
            if !mine.isEmpty { try await reply(mine) }
            try await say(next)
            precondition(w.history.count == count + 1 && w.selected?.suggestion.text == pear,"\(first) \(mine) \(next) → \(w.history.map(\.question)) \(w.selected?.suggestion.text ?? "")")
        }
        // They have named or described something else since. Then the same words ask about that.
        for (first,between,next,count) in [("How did you test Pear counter?","Thanks. So, back to your Kiln timer.","How did you test it?",2),("How would you test Pear counter?",warm,"How would you test it?",2),
                                           ("How did you test Pear counter?","Sorry, the line broke.","How did you test it?",1)] {
            reset()
            for line in [first,between,next] { try await say(line) }
            precondition(w.history.count == count && (w.selected?.suggestion.text == pear) == (count == 1),"\(first) \(between) \(next) → \(w.history.map(\.question)) \(w.selected?.suggestion.text ?? "")")
        }
        // What they said was no question, and neither is it the second time. With 自动回答 off nothing comes by itself.
        for (mine,theirs) in [("Sorry, what was that?","Our bench stands next to the window."),("Do you mean one for each product?","Yes, one for each.")] {
            reset()
            try await say("Our bench stands next to the window.")
            try await reply(mine); try await say(theirs)
            precondition(w.history.isEmpty,"\(mine) → \(w.history.map(\.question))")
        }
        reset()
        try await say("Tell me about Pear counter.")
        try await say(garbled)
        w.autoAnswer = false
        try await reply("So you're asking how I tested it?")
        precondition(w.history.count == 2 && w.selected?.question == garbled)
        // One microphone hears us both. Only I would say "you're asking how I tested it".
        for said in [["So you're asking how I tested it?"],["How did I test it?"],["Sorry, could you repeat that?","How you tested it."],["You mean how I tested it?","Yes."]] {
            reset(); w.source = .microphone
            try await say("Tell me about Pear counter.")
            try await say(garbled)
            for line in said { try await say(line) }
            precondition(w.selected?.question == tested && w.selected?.suggestion.text == pear,"one microphone \(said) → \(w.selected?.question ?? "nothing") \(w.selected?.suggestion.text ?? "")")
        }
        // When the answer to it stands there already, my saying it back changes nothing.
        reset(); w.source = .microphone
        try await say(tested.replacingOccurrences(of:"it",with:"Pear counter"))
        for line in ["So you want to know how I tested it.","You're asking what I tested it with, right?"] { try await say(line) }
        precondition(w.history.count == 1 && w.selected?.suggestion.text == pear,"\(w.history.map(\.question))")
        // A name that was heard wrong is the project all the same, in what they say and in what I say. So is my own name.
        reset()
        let hints = w.names
        w.names = "Mirela"
        try await say("Morella, how did you test Kylne timer?")
        precondition(w.selected?.suggestion.text == kiln && w.selected?.question == "Mirela, how did you test Kiln timer?","\(w.selected?.question ?? "nothing") → \(w.selected?.suggestion.text ?? "")")
        clock += 5
        w.heardMine("I built Kylne timer in a week.",start:clock,final:true)
        try await settle(w)
        let written = w.dialogue.lines.map(\.text)
        precondition(written.contains("I built Kiln timer in a week.") && !written.contains { $0.contains("Kylne") || $0.contains("Morella") },"\(written)")
        w.names = hints
        // An announcement can get a turn of its own and changes nothing. An imagined case is theirs as well.
        for (said,mine) in [("Before we move on, I want to understand one thing.",true),("I want to go back to the numbers.",true),("Imagine every tester reports at once.",false),
                            ("Let's say you have to check a thousand boards for one bad part.",false)] {
            reset()
            try await say("Tell me about Pear counter.")
            try await say(said)
            try await say("How would you test it?")
            precondition(w.selected!.question == "How would you test it?" && (w.selected!.suggestion.text == pear) == mine,"\(said) → \(w.selected!.suggestion.text)")
        }
        // "Let's talk about ..." asks for it, stays the subject, and gives way to a question in the same breath.
        let oven = "It switches the kiln off at the right moment."
        for (said,answers) in [(["Let's talk about your Kiln timer."],[oven]),(["Let's talk about Kiln timer. Take your time."],[oven]),(["Let's talk about Kiln timer.","How did you test it?"],[oven,kiln]),
                               (["Let's talk about Kiln timer. How did you test it?"],[kiln]),(["Thanks. Let's talk about Kiln timer. I saw it on your resume."],[oven]),(["Let's talk about our kiln."],[])] {
            reset()
            try await say("Tell me about Pear counter.")
            for line in said { try await say(line) }
            let given = w.history.reversed().dropFirst().map(\.suggestion.text)
            precondition(given == answers,"\(said) → \(given)")
        }
        // Two projects in one go get one answer, and the model hears about both.
        reset()
        try await say("Tell me about Pear counter.")
        try await say("I'd love to hear about your Kiln timer. And then tell me about Pear counter.")
        precondition(w.history.count == 2 && w.selected?.question.contains("Kiln timer") == true && w.selected?.question.contains("Pear counter") == true && w.selected?.completedMS != nil,"\(w.history.map(\.question))")
        reset()
        try await say("Let's talk about your Kiln timer.")
        precondition(w.history.map(\.suggestion.text) == [oven] && w.timeline.contains { $0.question },"the first thing they say")
        // Nobody went on after the description, so I have said something about it. That does not make it a part of my project.
        reset(); w.silence = 0.2
        try await say("Tell me about Pear counter.")
        clock += 5; w.heardMine("It counts pears on a photo of the tree, and it does that all by itself.",start:clock,final:true)
        try await say(warm + " It passes again once it has cooled down.")
        for _ in 0..<50 where w.history.count < 2 { try await Task.sleep(for:.milliseconds(20)) }
        try await settle(w)
        precondition(w.history.count == 2 && w.selected?.suggestion.angle == .remark,"\(w.history.map(\.question))")
        try await say("How would you test it?")
        precondition(w.history.count == 3 && w.selected!.suggestion.text != pear && w.selected!.latency != nil,"after a remark: \(w.selected!.suggestion.text)")
        w.listening = false; w.autoAnswer = auto; w.includeMe = include; w.source = source; w.prepareEarly = early; w.silence = silence; w.setting = setting
        w.apply(KnowledgeUpdate(from:w.knowledge.facts,to:KnowledgeFolder(facts:kept),folder:""))
        w.cloud = nil
        w.clearSession()
        print("PASS a question about something they have just described does not get the last project, and one said again gets the answer to what was meant")
    }
    @MainActor static func settle(_ w: Workspace) async throws {
        // A server that never answers is asked again after some seconds, and longer than that on a busy machine.
        let limit = Date().addingTimeInterval(40)
        while Date() < limit, w.hasOutputInProgress || !w.questions.isEmpty || w.glossing { try await Task.sleep(for:.milliseconds(50)) }
        let open = w.history.filter { w.isGenerating($0.id) }.map { "\($0.question) after \(Int(Date().timeIntervalSince($0.time))) s: \($0.suggestion.text.suffix(60))" }
        precondition(open.isEmpty,"still being written: \(open)")
    }
    // Length controls, the answer feed, turn-taking and the Chinese gloss, all against the mock API.
    // Leaves the session in place so the caller can render it.
    @MainActor static func testLiveFlow(_ w: Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        let reply = "I learned to measure cache hits."
        w.clearSession()
        w.cloud = try CloudClient(key:"valid",model:.opus,useLibrary:true,session:session)
        let intro = Record(type:.pair,title:"Tell me about yourself",tags:"Introduce yourself",body:"[Checked intro]")
        precondition(w.save(intro))
        w.ask("Could you introduce yourself?")
        precondition(w.selected?.suggestion.text == "[Checked intro]" && !w.generating,"prepared intro appears at once with the API on")
        w.clearSession()
        let area = Prompter.frameSize(for:NSSize(width:1512,height:945))
        precondition(area.width == 504 && area.height == 491,"prompt takes the middle third")
        w.ask("Which caching metric would you use?")
        try await settle(w)
        let first = w.selected!.id
        w.lengthen(first)
        try await settle(w)
        var turn = w.history.first { $0.id == first }!
        precondition(turn.suggestion.text == reply && turn.more == reply && turn.full == reply + "\n\n" + reply,"长 appends below")
        w.lengthen(first)
        try await settle(w)
        precondition(w.history.first { $0.id == first }!.more == reply + "\n\n" + reply,"长 twice keeps both")
        w.shorten(first)
        try await settle(w)
        turn = w.history.first { $0.id == first }!
        precondition(turn.brief && turn.more.isEmpty && turn.suggestion.text == reply && turn.suggestion.label.contains("短版"),"短 rewrites")
        w.restoreOriginal(first)
        precondition(w.selected?.more == reply + "\n\n" + reply && w.selected?.brief == false && !w.generating,"restore is instant and includes both expansions")
        precondition(w.selected?.suggestion.label.contains("已续写") == true,"restore recovers the original label")
        w.ask("How would you design a rate limiter?")
        precondition(w.feed.map(\.id) == [first,w.selected!.id],"the feed keeps the earlier answer above")
        print("PASS 短/长 and answer feed")

        w.source = .system
        w.includeMe = true
        w.autoAnswer = true
        w.listening = true
        w.heardMine("So the first thing I would do is",start:0,final:false)
        w.heard("Right.",start:0,final:true)
        // My own partial line may be stored just before or after it, so look for it anywhere.
        let ack = { w.dialogue.lines.contains { $0.text == "Right." } }
        for _ in 0..<30 where !ack() { try await Task.sleep(for:.milliseconds(100)) }
        precondition(ack() && w.history.count == 2 && w.held.isEmpty,"acknowledgment is heard but is not a turn: \(w.dialogue.lines.map(\.text)) \(w.history.count) \(w.held)")
        // It has nothing to do with the answer I am giving, so it can wait until I have finished my sentence.
        let asked = "What is a token bucket, and when would you choose something else?"
        w.heardMine("So the first thing I would do is check the bucket",start:0,final:false)
        w.heard(asked,start:1,final:true)
        precondition(w.speaking && w.held == asked && w.history.count == 2,"question waits while I talk")
        for _ in 0..<40 where !w.held.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        precondition(w.held.isEmpty && w.history.count == 3 && w.selected!.addressed && w.selected!.question == asked,"answered after my pause")
        precondition(w.timeline.last?.line?.id == w.selected?.lineID && w.timeline.last?.turn?.id == w.selected?.id)
        try await settle(w)
        w.heard("Go on.",start:3,final:true)
        try await settle(w)
        precondition(w.history.count == 3 && w.history.first!.more == "Sure, let me go a bit deeper. " + reply,"go on continues the last answer")
        let detail = "Assume each client sends at most 100 requests per second."
        w.heard(detail,start:5,final:true)
        for _ in 0..<30 where w.history.count < 4 { try await Task.sleep(for:.milliseconds(100)) }
        precondition(w.history.count == 4 && w.selected!.question == detail && w.selected!.addressed,"addendum gets its own entry")
        precondition(w.selected!.request?.hasPrefix("Earlier question: " + asked) == true && w.selected!.suggestion.kind == w.history[1].suggestion.kind,"addendum revises the earlier question")
        try await settle(w)
        print("PASS turn-taking: acknowledgment, hold while speaking, go on, added detail")

        w.cloud = try CloudClient(key:"gloss",model:.opus,useLibrary:true,session:session)
        w.toggleSide()
        try await settle(w)
        precondition(w.sideOpen && w.glossLine?.text == detail && w.translation == "假设每个客户端每秒最多 100 个请求。")
        let older = w.dialogue.lines.first { $0.text == asked }!
        w.cloud = try CloudClient(key:"older",model:.opus,useLibrary:true,session:session)
        w.translate(older)
        try await settle(w)
        precondition(w.pinnedTranslation == older.id && w.translation == "客户端重试会怎样？")
        w.autoAnswer = false
        w.cloud = try CloudClient(key:"denied",model:.opus,useLibrary:true,session:session)
        w.heard("And how would you test it?",start:7,final:true)
        try await Task.sleep(for:.milliseconds(320))
        precondition(w.glossLine?.id == older.id && w.translation == "客户端重试会怎样？")
        w.followTranslation()
        try await settle(w)
        precondition(!w.translationIssue.isEmpty && w.translation.isEmpty && w.glossLine?.text == "And how would you test it?")
        w.translate(older)
        precondition(w.translation == "客户端重试会怎样？" && w.translationIssue.isEmpty && !w.glossing)
        w.toggleSide()
        precondition(!w.sideOpen && w.pinnedTranslation == nil)
        w.cloud = try CloudClient(key:"slow",model:.opus,useLibrary:true,session:session)
        w.toggleSide()
        try await Task.sleep(for:.milliseconds(80))
        w.cloud = try CloudClient(key:"gloss",model:.opus,useLibrary:true,session:session)
        w.heard(detail,start:10,final:true)
        try await Task.sleep(for:.milliseconds(320))
        try await settle(w)
        precondition(w.glossLine?.id == w.lastIncoming?.id && w.translation == "假设每个客户端每秒最多 100 个请求。")
        w.toggleSide()
        w.autoAnswer = true
        w.cloud = try CloudClient(key:"valid",model:.opus,useLibrary:true,session:session)
        w.listening = false
        print("PASS translation side panel")
    }
    // 短/长 never loses the answer I may be reading, and spoken cues are never dropped.
    @MainActor static func testRevisionSafety(_ w: Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        func client(_ mode: String) throws -> CloudClient { try CloudClient(key:mode,model:.opus,useLibrary:true,session:session) }
        func wait(_ done: () -> Bool) async throws {
            for _ in 0..<60 where !done() { try await Task.sleep(for:.milliseconds(50)) }
        }
        w.listening = false
        w.clearSession()
        w.cloud = try client("valid")
        w.ask("Which caching metric would you use?")
        try await settle(w)
        let id = w.selected!.id
        w.lengthen(id)
        try await settle(w)
        let original = w.history.first { $0.id == id }!
        precondition(!original.more.isEmpty)
        func same(_ t: Turn) -> Bool { t.suggestion.text == original.suggestion.text && t.more == original.more && t.brief == original.brief }
        for mode in ["denied","blocked","short"] {
            w.cloud = try client(mode)
            for shorter in [true,false] {
                shorter ? w.shorten(id) : w.lengthen(id)
                try await settle(w)
                let t = w.history.first { $0.id == id }!
                precondition(same(t) && t.suggestion.label.contains("原文保留"),"\(mode) keeps the original: \(t.suggestion.label)")
            }
        }
        // Stopping 短 midway puts the full answer back.
        w.cloud = try client("slow")
        w.shorten(id)
        try await wait { w.history.first { $0.id == id }!.brief }
        precondition(w.history.first { $0.id == id }!.brief,"partial rewrite is on screen before the stop")
        w.selected = w.history.first { $0.id == id }
        w.stopGeneration()
        try await wait { w.history.first { $0.id == id }!.suggestion.label.contains("原文保留") }
        var t = w.history.first { $0.id == id }!
        precondition(same(t) && t.suggestion.label.contains("已中止"),"stop restores the answer: \(t.suggestion.label)")
        print("PASS 短/长 failure and stop keep the original")

        // A made-up number in a behavioral answer never reaches the screen.
        if let i = w.history.firstIndex(where:{ $0.id == id }) { w.history[i].suggestion.kind = .behavioral }
        var leaked = false
        let watch = w.$history.sink { h in if h.first(where:{ $0.id == id })?.more.contains("37") == true { leaked = true } }
        w.cloud = try client("number")
        w.lengthen(id)
        try await settle(w)
        watch.cancel()
        t = w.history.first { $0.id == id }!
        precondition(!leaked && t.more == original.more && t.suggestion.label.contains("原文保留"),"unsupported number held back: \(t.suggestion.label)")
        w.dialogue.append(Line(.mine,"We cut latency by 37 percent last spring."))
        w.lengthen(id)
        try await settle(w)
        precondition(w.history.first { $0.id == id }!.more.contains("37"),"a number I said myself is allowed")
        print("PASS behavioral numbers checked while streaming")

        // "Go on" while the answer is still being written continues it afterwards.
        w.source = .system
        w.includeMe = true
        w.autoAnswer = true
        w.listening = true
        w.cloud = try client("slow")
        w.ask("How do you warm a cache?")
        let warm = w.selected!.id
        precondition(w.isGenerating(warm))
        w.respond("Go on.")
        precondition(w.invited.contains(warm),"go on is remembered while generating")
        try await settle(w)
        precondition(!w.history.first { $0.id == warm }!.more.isEmpty && !w.invited.contains(warm),"continued once the answer was ready")
        // Two details in a row both refer back to the original question.
        w.cloud = try client("valid")
        w.respond("Assume the cache holds at most one million keys.")
        try await settle(w)
        w.respond("Also, each node can only use one gigabyte.")
        try await settle(w)
        let chain = w.history.first!
        precondition(chain.request?.hasPrefix("Earlier question: How do you warm a cache?") == true
                     && chain.request?.contains("Earlier detail: Assume the cache holds at most one million keys.") == true,
                     "detail chain: \(chain.request ?? "")")
        for remark in ["But that answer was really good.","Actually, let's move on to the next question."] {
            precondition(SpeechRules.cue(remark,prior:chain.thread) == .none,"remark after a detail: "+remark)
        }
        // A question still held when listening stops is answered, not dropped.
        let count = w.history.count
        w.heardMine("I would start by sizing the",start:0,final:false)
        w.heard("How would you measure the hit rate?",start:9,final:true)
        precondition(w.held == "How would you measure the hit rate?","held while I talk")
        w.stop()
        precondition(w.held.isEmpty && w.history.count == count + 1 && w.history.first!.question == "How would you measure the hit rate?",
                     "held question answered on stop")
        try await settle(w)
        print("PASS go on while generating, detail chain, held question on stop")
    }

    @MainActor static func testBeta(_ w: Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        defer { session.invalidateAndCancel() }
        let mock = try CloudClient(key:"code",model:.opus,useLibrary:true,session:session)
        let prose = try CloudClient(key:"valid",model:.opus,useLibrary:true,session:session)
        w.source = .system
        w.setting = .interview
        w.autoAnswer = true
        w.preparedOnly = false
        w.includeMe = true
        w.listening = true
        w.cloud = mock
        precondition(CodingCase.all.count == 8)
        for item in CodingCase.all {
            w.clearSession()
            let task = item.context[0].1
            w.heard(task,start:0,final:true)
            try await settle(w)
            precondition(w.history.first?.suggestion.kind == .coding,"\(item.id) initial prompt")
            for (voice,text) in item.context.dropFirst() { w.dialogue.append(Line(voice,text)) }
            w.heard(item.question,start:3,final:true)
            try await settle(w)
            guard let changed = w.history.first else { preconditionFailure(item.id) }
            precondition(w.history.count == 2 && changed.suggestion.kind == .coding && changed.addressed,"\(item.id) did not trigger")
            precondition(changed.previousCode?.question == task && changed.previousCode?.code.isEmpty == false,"\(item.id) lost the previous implementation")
            precondition(changed.completedMS != nil && changed.completedMS! >= changed.latency!,"latency order")
            precondition(w.dialogue.lines.allSatisfy { !$0.text.contains("def previous") },"never record a draft as speech")
        }
        print("PASS 8 paired code changes via the automatic transcript path (mock HTTP)")

        w.clearSession()
        w.ask("Write a function that reads the last element.",remember:.screen)
        try await settle(w)
        let initial = w.selected!
        precondition(initial.fromScreen && w.feed.first?.id == initial.id)
        w.cloud = prose
        w.shorten(initial.id)
        try await settle(w)
        precondition(w.selected!.brief && w.selected!.original?.text == initial.full)
        w.respond("What is the space complexity?")
        try await settle(w)
        precondition(w.selected?.previousCode?.code.contains("a[-1]") == true)
        w.respond("Update the function to handle empty inputs.")
        try await settle(w)
        precondition(w.selected?.previousCode?.question == initial.question,"change after explanation preserves the implementation")
        w.respond("Actually, the array must be sorted.")
        try await settle(w)
        let detail = w.selected!
        precondition(detail.request != nil && detail.previousCode != nil,"constraint belongs to this problem")
        w.ask(detail.question,forced:.coding,fresh:true)
        try await settle(w)
        precondition(w.selected?.request == detail.request && w.selected?.previousCode?.code == detail.previousCode?.code,"retry keeps the full task")
        w.respond("What did you learn from that?")
        try await settle(w)
        precondition(w.selected?.suggestion.kind == .behavioral && w.selected?.previousCode == nil,"personal follow-up does not get stale code")
        w.respond("Different topic. How would you design a notification service?")
        try await settle(w)
        let design = w.selected!
        w.replay(initial)
        w.respond("What about its complexity?")
        try await settle(w)
        precondition(w.selected?.previousCode == nil && w.selected?.suggestion.kind == design.suggestion.kind,"review does not redirect a live question")
        w.heardMine("I would check the throughput",start:5,final:false)
        w.heard("Could you elaborate on that?",start:6,final:true)
        precondition(!w.held.isEmpty && !w.generating)
        w.stop()
        try await settle(w)
        precondition(!w.selected!.more.isEmpty && w.held.isEmpty,"deferred elaboration continues the right answer")
        for _ in 0..<12 { w.practice(w.cards.first { $0.id == "two-sum" }!) }
        w.replay(initial)
        precondition(w.feed.count == w.history.count && w.feed.count > 10 && w.feed.first?.id == initial.id && w.feed.last?.id == w.history.first?.id,"scroll back through all retained turns without dropping the latest answer")
        w.restoreOriginal(initial.id)
        precondition(w.selected?.full == initial.full && !w.generating,"restore also works from history")
        w.clearSession()
        precondition(w.history.isEmpty && w.dialogue.lines.isEmpty && w.selected == nil)
        w.cloud = nil
        print("PASS screen, restore, multi-hop code, constraint retry, topic change, held clarification and review")
    }
}

extension Integration {
    @MainActor static func testQuick(_ w:Workspace, picture:QuestionPicture) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        defer { session.invalidateAndCancel() }
        let client = try CloudClient(key:"valid",model:.opus,session:session)
        for model in [LiveModel.opus,.terra] {
            let api = try CloudClient(key:"valid",model:model,session:session)
            let request = try api.request("my request",kind:.coding,instructions:"rules",jpeg:picture.jpeg)
            let body = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            let messages = body[model == .opus ? "messages" : "input"] as! [[String:Any]]
            let parts = messages.first!["content"] as! [[String:Any]]
            let source = parts.first!["source"] as? [String:String]
            precondition(messages.count == 1 && parts.count == 2)
            if model == .opus {
                precondition(source?["media_type"] == "image/jpeg" && source?["data"] == picture.jpeg.base64EncodedString())
                precondition(parts.last?["text"] as? String == "my request")
            } else {
                precondition(parts.last?["image_url"] as? String == "data:image/jpeg;base64," + picture.jpeg.base64EncodedString())
                precondition(parts.first?["text"] as? String == "my request")
            }
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(picture.jpeg,forType:NSPasteboard.PasteboardType("public.jpeg"))
        w.cloud = try CloudClient(key:"slow",model:.opus,session:session)
        w.dialogue.append(Line(.other,"We are discussing Redis at Northwind."))
        precondition(w.save(Record(type:.story,title:"Redis caching",body:"My team used a read-through cache.")))
        precondition(w.save(Record(type:.story,title:"Redis inactive",body:"PRIVATE",active:false)))
        precondition(w.questionSurface == nil && w.questionDraft.pasteImage(board))
        for _ in 0..<100 where w.questionDraft.loading { try await Task.sleep(for:.milliseconds(50)) }
        precondition(w.questionDraft.picture?.text.normalized.contains("rate limiter") == true)
        w.ask("How would you monitor a Redis deployment?",fresh:true)
        let first = w.selected!.id
        w.questionSurface = .floating
        w.questionDraft.text = "Compare this with the last answer."
        w.submitQuestion()
        w.questionDraft.text = "What is the trade-off?"
        w.submitQuestion()
        precondition(w.questions.count == 2 && w.selected?.id == first && w.history.count == 1)
        precondition(w.questionSurface == nil && w.questionDraft.picture == nil)
        precondition(w.questions[1].previous == w.questions[0].id && w.questions[1].picture == nil)
        let question = w.questions[0]
        precondition(question.prompt(previous:nil,onDevice:true).normalized.contains("rate limiter"))
        try await settle(w)
        precondition(w.history.count == 3 && w.questions.isEmpty && w.history[1].hadImage && !w.history[0].hadImage)
        precondition(w.history.allSatisfy { $0.completedMS != nil })
        precondition(w.history[1].time.timeIntervalSince(w.history[2].time) >= 0.9)
        precondition(w.history[1].suggestion.hits.count == 1 && w.history[1].suggestion.hits.first?.record.title == "Redis caching")
        precondition(question.prompt(previous:w.history[2],onDevice:false).contains("I learned to measure cache hits."))
        precondition(w.dialogue.count == 1 && w.history[0].contextLabel == "参考 1 段")
        w.ask("Why test Redis?",fresh:true)
        w.questionDraft.text = "Queued"
        w.submitQuestion()
        w.stopGeneration()
        try await settle(w)
        precondition(w.selected?.question == "Queued" && w.questions.isEmpty)
        w.ask("Why test Redis?",fresh:true)
        w.questionDraft.text = "Must not start"
        w.submitQuestion()
        w.clearSession()
        try await Task.sleep(for:.milliseconds(60))
        precondition(w.history.isEmpty && w.questions.isEmpty && !w.hasOutputInProgress)
        print("PASS JPEG and both providers, private pasteboard, OCR, FIFO behind live stream, background, stop and reset")

        w.cloud = client
        w.source = .system
        w.listening = true
        w.autoAnswer = true
        w.heard("We use Redis for search.",start:1,final:true)
        w.heard("The cache is shared across teams.",start:2,final:true)
        w.heard("It handles frequent reads.",start:3,final:true)
        w.heard("Moving on to the next release. We expect more traffic. How would you keep latency low while preserving document access controls?",start:4,final:true)
        try await settle(w)
        precondition(w.timeline.map(\.members.count) == [3,2,1],"Unexpected grouping: \(w.timeline.map { $0.line?.text ?? "-" })")
        precondition(w.timeline.last!.question && w.history.count == 1)
        let firstBlock = w.timeline[0]
        w.selectPassage(firstBlock)
        w.selectPassage(firstBlock)
        try await settle(w)
        precondition(w.history.count == 2 && w.selected?.joinedPassage == true)
        precondition(w.timeline[0].turn?.question == firstBlock.line?.text && w.timeline[0].members.count == 3)
        precondition(w.history[0].suggestion.hits.first?.record.title == "Redis caching")
        precondition(w.translationBatch.count == 3 && w.translationBatch.last?.text == firstBlock.line?.text)
        w.dialogue.append(Line(.mine,"I need more details."))
        w.dialogue.append(Line(.other,"The current limit is fifty."))
        precondition(w.translationBatch.count == 1)
        w.cloud = try CloudClient(key:"gloss",model:.opus,session:session)
        w.translate(firstBlock.line!)
        try await settle(w)
        precondition(w.glossLine?.text == firstBlock.line?.text)
        w.followTranslation()
        try await settle(w)
        precondition(!w.translated(firstBlock.id).isEmpty && w.glossLine?.text == "The current limit is fifty.")
        w.toggleSide()
        w.clearSession()
        w.cloud = try CloudClient(key:"access-say",model:.opus,session:session)
        w.heard("We use Redis for search. It stores recent queries. The cache is shared across teams.",start:8,final:true)
        w.heard("How would you keep latency low while preserving document access controls?",start:9,final:true)
        try await settle(w)
        w.cloud = try CloudClient(key:"team-say",model:.opus,session:session)
        w.selectPassage(w.timeline[0])
        try await settle(w)
        w.cloud = try CloudClient(key:"team-gloss",model:.opus,session:session)
        w.translate(w.timeline[0].line!)
        try await settle(w)
        w.cloud = try CloudClient(key:"access-gloss",model:.opus,session:session)
        w.followTranslation()
        try await settle(w)
        precondition(w.translated(w.timeline[0].id).contains("Redis") && w.translation.contains("权限"))
        precondition(w.timeline.count == 2 && w.timeline.first!.turn!.joinedPassage && w.timeline.last!.question)
        print("PASS consecutive ASR fragments, question split, selected group, turn boundary, translation batch & cache")
    }
}
