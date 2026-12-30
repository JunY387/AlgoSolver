import Foundation

/// An answer requested while the other side is still talking. Nothing is shown until the finished question
/// turns out to be the same one. Otherwise the request is dropped and the question is asked again.
@MainActor final class HeadStart {
    let question: String
    let kind: Kind
    let client: CloudClient
    let library: String
    let style: Setting
    let started = Date()
    private(set) var text = ""
    /// When the last words arrived.
    private var grew = Date()
    /// How it ended, once it has.
    private var outcome: Result<ClaudeUsage?,Error>?
    private(set) var failed = false
    private(set) var problem: Error?
    /// Told to wait by the provider, so asking a second time would only make it worse.
    private(set) var limited = false
    private var limitedUntil: Date?
    /// The provider won't take a request of this size right now.
    var tooMuch: Bool { limited || failed && (problem as? ClaudeProblem)?.isTooMuch == true }
    /// What it has cost, once it is complete.
    var usage: ClaudeUsage? { if case .success(let usage)? = outcome { usage } else { nil } }
    /// The same request would fail in the same way.
    var refused: Bool { problem != nil && !(problem is CancellationError) && !Self.retries(problem) }
    private var task: Task<Void,Never>?
    private var listener: ((String) async -> Void)?
    private var waiting: ((Int) async -> Void)?

    init(question:String,kind:Kind,client:CloudClient,library:String,style:Setting,prompt:String,instructions:String? = nil,memory:[String] = [],jpeg:Data? = nil,
         onWait:((Int) async -> Void)? = nil) {
        waiting = onWait
        self.question = question
        self.kind = kind
        self.client = client
        self.library = library
        self.style = style
        task = Task { [weak self] in
            do {
                let usage = try await client.stream(prompt,kind:kind,instructions:instructions ?? LocalModel.rules,library:library,memory:memory,jpeg:jpeg,onWait:{ seconds in
                    self?.limited = true
                    self?.limitedUntil = Date().addingTimeInterval(Double(seconds))
                    // Not worth waiting for a rate limit on a guess. The real question will ask again.
                    if let waiting = self?.waiting { await waiting(seconds) } else { self?.cancel() }
                },update:{ value in
                    guard let self, self.outcome == nil else { return }
                    if value != self.text { self.grew = Date() }
                    self.text = value
                    await self.listener?(value)
                })
                self?.end(.success(usage))
            } catch { self?.end(.failure(error)) }
        }
    }
    private func end(_ result:Result<ClaudeUsage?,Error>) {
        guard outcome == nil else { return }
        outcome = result
        if case .failure(let error) = result { failed = true; problem = error }
    }
    func cancel() { failed = true; listener = nil; task?.cancel() }
    /// Stops waiting for the rest. What has arrived stays.
    private func give(up problem:Error) { end(.failure(problem)); cancel() }
    /// Whether this answers the finished question under the same conditions.
    func fits(_ question:String,kind:Kind,client:CloudClient,library:String,style:Setting) -> Bool {
        !failed && Date().timeIntervalSince(started) < 25 && self.kind == kind && self.style == style && self.library == library
            && self.client.sameService(as:client) && SpeechRules.sameQuestion(self.question,question)
    }
    /// Hands over what has arrived so far, then the rest as it comes.
    private func hand(onWait:@escaping (Int) async -> Void,update:@escaping (String) async -> Void) async {
        waiting = onWait
        listener = update
        if !text.isEmpty { await update(text) }
    }
    /// Follows whichever request writes first. A second one goes out when the first stays silent for too long or breaks off
    /// before a word, because a single slow request is usually bad luck. Past the limit it gives up, so something else can answer.
    /// The same goes for an answer that stops after its first words: nothing for `stall` seconds counts as broken off,
    /// and if there is nothing I could say yet, the question is asked once more.
    /// `refused` belongs to a first request that is much larger than the next one. It is called when the provider won't take that much,
    /// and the smaller one goes on alone. Returns the request that wrote the answer.
    static func fastest(_ asked:HeadStart,after patience:Double,limit:Double,stall:Double,again:@escaping () -> HeadStart,refused:(() -> Void)? = nil,
                        onWait:@escaping (Int) async -> Void,update:@escaping (String) async -> Void) async throws -> HeadStart {
        var first = asked, second: HeadStart?, writing: HeadStart?
        var requests = 1, deadline = Date().addingTimeInterval(limit)
        /// What a broken answer has left on screen. The next one shows once it says as much.
        var left: Int?
        let more = { requests += 1; return again() }
        first.waiting = refused == nil ? onWait : { _ in }
        do {
            while true {
                if let current = writing {
                    if current.outcome == nil, Date().timeIntervalSince(current.grew) >= stall { current.give(up:URLError(.timedOut)) }
                    switch current.outcome {
                    case .success?:
                        if left != nil { await update(current.text) }
                        return current
                    case .failure(let problem)?:
                        guard requests < 3, current.text.brokenOff, retries(problem) else { throw problem }
                        left = current.text.stub ? 0 : current.text.count
                        writing = nil; second = nil; first = more()
                        deadline = max(deadline,Date().addingTimeInterval(patience * 2))
                    case nil: break
                    }
                } else if let ahead = [first,second].compactMap({ $0 }).first(where:{ !$0.text.isEmpty && !($0.failed && $0.text.brokenOff) }) {
                    if ahead === first { second?.cancel() } else { first.cancel() }
                    writing = ahead
                    let least = left ?? 0
                    await ahead.hand(onWait:onWait) { if $0.count >= least { await update($0) } }
                } else if let refused, first === asked, first.tooMuch {
                    refused()
                    first.cancel(); first = second ?? more(); second = nil
                } else {
                    if first.failed, second?.failed ?? (requests >= 3 || !retries(first.problem)) {
                        throw second?.problem ?? first.problem ?? ClaudeProblem.incomplete
                    }
                    if second == nil, requests < 3, first.failed || (!first.limited && Date().timeIntervalSince(first.started) >= patience) { second = more() }
                    // A wait that ends too late is not worth starting.
                    if second == nil, let until = first.limitedUntil, until > deadline { throw AudioProblem("请求受限") }
                    if Date() >= deadline { throw AudioProblem(first.limited || second?.limited == true ? "请求受限" : "模型太久没有回应") }
                }
                try await Task.sleep(for:.milliseconds(20))
            }
        } catch {
            first.cancel(); second?.cancel()
            throw error
        }
    }
    /// A bad key or a refusal stays the same the second time.
    private static func retries(_ problem:Error?) -> Bool {
        guard let problem = problem as? ClaudeProblem else { return problem is URLError }
        switch problem {
        case .overloaded, .incomplete, .stream: return true
        case .http(let status): return status >= 500
        default: return false
        }
    }
}
