import Foundation

// The test protocol intercepts all requests in this session. No live credentials or
// network calls are used, including during simulated quota and disconnect errors.
final class RelayTestProtocol: URLProtocol {
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status = request.value(forHTTPHeaderField:"Authorization") == "Bearer test-denied" ? 401 : 200
        guard request.url?.absoluteString == "https://api.openai.com/v1/responses" else { fatalError("unexpected destination") }
        let response = HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/event-stream"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        let events = [
            #"event: response.created"#,
            #"data: {"type":"response.created"}"#,
            #"data: {"type":"response.output_text.delta","delta":"I learned "}"#,
            #"data: {"type":"response.output_text.delta","delta":"to check for stale keys."}"#,
            #"data: {"type":"response.completed"}"#
        ].joined(separator:"\r\n\r\n")+"\r\n\r\n"
        let data = Data(events.utf8)
        client?.urlProtocol(self,didLoad:Data(data.prefix(31)))
        client?.urlProtocol(self,didLoad:Data(data.dropFirst(31)))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension Integration {
    @MainActor static func testAPI(_ w:Workspace) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RelayTestProtocol.self]
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        let api = try CloudClient(key:"test-success",model:.terra,session:session)
        for kind in Kind.allCases {
            let req = try api.request("test",kind:kind,instructions:"system")
            let json = try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
            precondition(req.httpMethod == "POST" && json["input"] as? String == "test")
            precondition(json["stream"] as? Bool == true && json["store"] as? Bool == false)
            precondition(json["model"] as? String == "gpt-6.1-terra")
            let reasoning = json["reasoning"] as! [String:String]
            precondition(reasoning["effort"] == (kind == .coding || kind == .design ? "low" : "none"))
        }
        var deltas = [String]()
        try await api.stream("mock",kind:.conversation) { deltas.append($0) }
        precondition(deltas == ["I learned","I learned to check for stale keys."])
        var incomplete = ResponseStream()
        _ = try incomplete.read(#"data: {"type":"response.output_text.delta","delta":"started"}"#)
        do { try incomplete.finish(); fatalError("truncated stream accepted") } catch {}
        do { _ = try incomplete.read(#"data: {"type":"response.incomplete"}"#); fatalError("failure ignored") } catch {}
        do {
            let denied = try CloudClient(key:"test-denied",model:.luna,session:session)
            try await denied.stream("test",kind:.conversation) { _ in fatalError("incorrect status handling") }
            fatalError("failed request accepted")
        } catch { precondition(error.localizedDescription.contains("API Key")) }
        let join = ResponseStream.interjection("Could we test this?\nWe saw lag.\nWhat changed?")
        precondition(join.say == "Could we test this?" && join.recap == "We saw lag." && join.ask == "What changed?")
        w.cloud = api
        w.clearSession()
        w.dialogue.append(Line(.other,"Tell us about your service."))
        w.dialogue.append(Line(.mine,"I cached objects in Redis."))
        w.dialogue.append(Line(.other,"What did you do for invalidation?"))
        w.dialogue.append(Line(.mine,"I used versioned keys."))
        w.ask("What did you learn from that?",remember:.input)
        try await wait(w)
        precondition(w.selected?.suggestion.text == deltas.last && w.selected!.suggestion.label.contains("Terra"))
        w.ask("What is your favorite project?")
        precondition(w.selected?.suggestion.text == "[Checked answer]" && !w.generating)
        w.cloud = nil
        w.clearSession()
        print("PASS mock API, split SSE, effort, interrupted stream, invalid key, second follow-up and original priority")
    }
}
