import Foundation
import Security

enum Provider: String, CaseIterable {
    case openAI = "OpenAI"
    case claude = "Claude"
    var service: String { self == .openAI ? "openai" : "anthropic" }
    var account: String { self == .openAI ? "personal-api-key" : "anthropic-api-key" }
    var keyURL: URL {
        URL(string:self == .openAI ? "https://platform.openai.com/api-keys" : "https://platform.claude.com/keys/api-keys")!
    }
    var modelOptions: [LiveModel] { LiveModel.allCases.filter { $0.provider == self } }
}

struct RelayKey {
    let provider: Provider
    var namespace = AppID.current
    private var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:namespace+"."+provider.service,
         kSecAttrAccount as String:provider.account]
    }
    func read() throws -> String {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(attributes as CFDictionary,&item)
        guard result == errSecSuccess, let data = item as? Data, let value = String(data:data,encoding:.utf8), !value.isEmpty else {
            throw AudioProblem("未能从钥匙串读取 Relay 的 API Key，请重新连接。")
        }
        return value
    }
    func save(_ key: String) throws {
        let value = [kSecValueData as String:Data(key.utf8)]
        let result = SecItemUpdate(query as CFDictionary,value as CFDictionary)
        if result == errSecItemNotFound {
            var attributes = query
            attributes[kSecAttrLabel as String] = "Relay · "+provider.rawValue+" API"
            attributes[kSecValueData as String] = Data(key.utf8)
            if SecItemAdd(attributes as CFDictionary,nil) == errSecSuccess { return }
        } else if result == errSecSuccess { return }
        throw AudioProblem("无法将密钥写入本机钥匙串。")
    }
    func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw AudioProblem("钥匙串删除操作失败。") }
    }
}

enum LiveModel: String, CaseIterable {
    case terra = "gpt-6.1-terra"
    case luna = "gpt-6-luna"
    case opus = "claude-opus-5-6"
    var provider: Provider { self == .opus ? .claude : .openAI }
    var title: String {
        switch self {
        case .terra: return "GPT-6.1 Terra"
        case .luna: return "GPT-6 Luna"
        case .opus: return "Claude Opus 5.6"
        }
    }
}

struct ResponseStream {
    private(set) var text = ""
    private(set) var complete = false
    mutating func read(_ line: String) throws -> Bool {
        guard !complete, line.hasPrefix("data:") else { return false }
        let body = String(line.dropFirst(5)).trimmed
        if body == "[DONE]" { return false }
        guard let event = try? JSONSerialization.jsonObject(with:Data(body.utf8)) as? [String:Any],
              let type = event["type"] as? String else { throw AudioProblem("API 数据格式异常") }
        switch type {
        case "response.output_text.delta":
            guard let delta = event["delta"] as? String else { throw AudioProblem("API 内容缺失") }
            text += delta
            return !delta.isEmpty
        case "response.completed":
            complete = true
        case "response.incomplete", "response.failed", "error", "response.refusal.delta", "response.cancelled":
            throw AudioProblem("API 未完成回答")
        default: break
        }
        return false
    }
    func finish() throws {
        guard complete, !text.trimmed.isEmpty else { throw AudioProblem("API 输出中断") }
    }
    static func interjection(_ text:String) -> Interjection {
        let lines = text.components(separatedBy:.newlines).map(\.trimmed).filter { !$0.isEmpty }
        return Interjection(say:lines.first ?? "",recap:lines.dropFirst().first ?? "",ask:lines.dropFirst(2).first ?? "")
    }
}

private final class DirectRequests: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

struct CloudClient {
    let model: LiveModel
    var useLibrary: Bool
    var provider: Provider { model.provider }
    private let key: String
    private let session: URLSession
    private static let shared: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 120
        return URLSession(configuration:config,delegate:DirectRequests(),delegateQueue:nil)
    }()
    init(key:String,model:LiveModel,useLibrary:Bool = false,session:URLSession? = nil) throws {
        let secret = key.trimmed
        guard !secret.isEmpty, secret.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              !(model.provider == .openAI && secret.hasPrefix("sk-ant-")),
              !(model.provider == .claude && secret.hasPrefix("sk-") && !secret.hasPrefix("sk-ant-"))
        else { throw AudioProblem("API Key 无效") }
        self.useLibrary = model.provider == .claude && useLibrary
        self.key = secret
        self.model = model
        self.session = session ?? Self.shared
    }
    /// Same account, model and material, so an answer from one is an answer from the other.
    func sameService(as other:CloudClient) -> Bool { key == other.key && model == other.model && useLibrary == other.useLibrary }
    func request(_ prompt:String,kind:Kind,instructions:String,preparing:Bool = false,library:String = "",memory:[String] = [],jpeg:Data? = nil) throws -> URLRequest {
        if provider == .claude {
            return try ClaudeMessages.request(key:key,model:model,input:prompt,instructions:instructions,
                                               library:library,memory:memory,kind:kind,preparing:preparing,jpeg:jpeg)
        }
        let prompt = (memory.isEmpty ? [] : [ClaudeMessages.memoryTitle] + memory + [""]).joined(separator:"\n") + prompt
        var req = URLRequest(url:URL(string:"https://api.openai.com/v1/responses")!)
        req.httpMethod = "POST"
        req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.setValue("text/event-stream",forHTTPHeaderField:"Accept")
        let needsReasoning = kind == .coding || kind == .design || preparing || jpeg != nil
        var input: Any = prompt
        if let jpeg {
            let parts = [["type":"input_text","text":prompt],
                         ["type":"input_image","image_url":"data:image/jpeg;base64," + jpeg.base64EncodedString()]]
            input = [["role":"user","content":parts] as [String:Any]]
        }
        let body: [String:Any] = [
            "model":model.rawValue, "stream":true, "store":false,
            "instructions":instructions, "input":input,
            "reasoning":["effort":needsReasoning ? "low" : "none"],
            "max_output_tokens":kind == .coding ? 2500 : (needsReasoning ? 1400 : 530)
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        return req
    }
    func warm(_ library:String) async throws -> ClaudeUsage? {
        guard provider == .claude, useLibrary else { return nil }
        return try await ClaudeMessages.warm(key:key,model:model,library:library,session:session)
    }
    static func error(_ status:Int) -> AudioProblem {
        switch status {
        case 401: return AudioProblem("API Key 无效")
        case 403,404: return AudioProblem("此项目无权使用所选模型")
        case 429: return AudioProblem("API 限流或额度不足")
        case 400: return AudioProblem("API 拒绝了请求参数，请检查模型")
        default: return AudioProblem("API 连接失败（\(status)）")
        }
    }
    @discardableResult
    func stream(_ input:String,kind:Kind,instructions:String = LocalModel.rules,preparing:Bool = false,
                library:String = "", memory:[String] = [], jpeg:Data? = nil, onWait:(Int) async -> Void = { _ in },
                update:(String) async -> Void) async throws -> ClaudeUsage? {
        try Task.checkCancellation()
        let req = try request(input,kind:kind,instructions:instructions,preparing:preparing,library:library,memory:memory,jpeg:jpeg)
        if provider == .claude {
            return try await ClaudeMessages.stream(request:req,session:session,onWait:onWait,update:update)
        }
        let (bytes,response) = try await session.bytes(for:req)
        guard let http = response as? HTTPURLResponse else { throw AudioProblem("API 响应异常") }
        defer { bytes.task.cancel() }
        guard http.statusCode == 200 else { throw Self.error(http.statusCode) }
        var state = ResponseStream()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if try state.read(line) { await update(state.text.trimmed) }
            if state.complete { break }
        }
        try Task.checkCancellation()
        try state.finish()
        return nil
    }
}
