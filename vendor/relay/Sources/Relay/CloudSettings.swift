import SwiftUI

extension Workspace {
    func restoreConnection(defaults:UserDefaults = .standard, keyStore:(Provider) -> RelayKey = { RelayKey(provider:$0) }) {
        guard cloud == nil, defaults.bool(forKey:"useCloud") else { return }
        let provider = Provider(rawValue:defaults.string(forKey:"liveProvider") ?? "") ?? .openAI
        let oldModel = LiveModel(rawValue:defaults.string(forKey:"liveModel") ?? "")
        let model: LiveModel = provider == .claude ? .opus : (oldModel == .luna ? .luna : .terra)
        do {
            cloud = try CloudClient(key:keyStore(provider).read(),model:model,
                                    useLibrary:defaults.bool(forKey:"claudeIncludeLibrary"))
        } catch { cloudIssue = "\(provider.rawValue) 密钥未读取，当前仅使用本机模型。" }
    }
    func activate(_ client:CloudClient, remember:Bool, defaults:UserDefaults = .standard) {
        cancelAll()
        defaults.set(remember,forKey:"useCloud")
        defaults.set(client.provider.rawValue,forKey:"liveProvider")
        if client.provider == .openAI { defaults.set(client.model.rawValue,forKey:"liveModel") }
        else { defaults.set(client.useLibrary,forKey:"claudeIncludeLibrary") }
        cloud = client
        cloudIssue = ""
        lastClaudeUsage = nil
    }
    func disconnect(defaults:UserDefaults = .standard) {
        cancelAll()
        defaults.set(false,forKey:"useCloud")
        cloud = nil
        cloudIssue = ""
        lastClaudeUsage = nil
    }

    static let testQuestion = "What is a cache hit? Answer in one short English sentence."
}

struct CloudSettings: View {
    @ObservedObject var w: Workspace
    @State private var key = ""
    @State private var remember = true
    @State private var provider: Provider = .openAI
    @State private var openAIModel: LiveModel = .terra
    @State private var includeLibrary = true
    @State private var status = ""
    @State private var preview = ""
    @State private var failed = false
    @State private var test: Task<Void,Never>?
    @State private var forgetting = false
    @AppStorage("hasRelayKey") private var savedOpenAI = false
    @AppStorage("hasClaudeKey") private var savedClaude = false
    private var saved: Bool { provider == .claude ? savedClaude : savedOpenAI }
    private var model: LiveModel { provider == .claude ? .opus : openAIModel }
    private var current: Bool {
        w.cloud?.model == model && (provider == .openAI || w.cloud?.useLibrary == includeLibrary)
    }
    private var actionTitle: String {
        if current && key.trimmed.isEmpty { return "测试连接" }
        return "测试并启用 " + provider.rawValue
    }
    private var scope: String {
        if provider == .claude && includeLibrary {
            return "实时回答和接话会发送当前问题、相关对话和全部已启用资料，含个人问答和知识卡。标为私人的卡片只在问题直接问到时才发送。开始收音时会先发送一次资料。停用和待核实的条目不发送。"
        }
        return "回答时发送当前问题、相关对话和匹配的资料片段。"
    }

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("实时回答").font(.headline)
                Spacer()
                Tag(text:w.cloud.map { $0.model.title + " · 已启用" } ?? "本机模式",icon:w.cloud == nil ? "lock" : "bolt")
            }
            Group {
                HStack(spacing:14) {
                    Picker("提供方",selection:$provider) {
                        ForEach(Provider.allCases,id:\.self) { p in Text(p.rawValue).tag(p) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width:220)
                    if provider == .openAI {
                        Picker("模型",selection:$openAIModel) {
                            ForEach(Provider.openAI.modelOptions,id:\.self) { item in Text(item.title).tag(item) }
                        }.frame(width:202)
                    } else {
                        Text(model.title).fontWeight(.medium)
                    }
                    Spacer()
                    if saved { Tag(text:"已存入钥匙串",icon:"key",color:.mintDark) }
                }
                Text(provider == .claude ?
                     "实时回答全部用 low，提前备稿用 medium。拒答时允许 Anthropic 自动切换模型。" :
                     "实时对话 none · 代码、系统设计和提前备稿 low。")
                    .font(.system(size:13)).foregroundStyle(Color.sub)
                HStack {
                    SecureField(saved ? "留空可使用 \(provider.rawValue) 已存的密钥" : "粘贴 \(provider.rawValue) API Key",text:$key)
                        .id(provider).field().onSubmit { if test == nil { connect() } }
                    Link("获取 API Key",destination:provider.keyURL)
                }
                HStack(spacing:18) {
                    if !current || !key.trimmed.isEmpty { Toggle("存入本机钥匙串，下次自动连接",isOn:$remember) }
                    if provider == .claude {
                        Toggle("发送并缓存全部已启用资料",isOn:Binding(get:{includeLibrary},set:{ enabled in
                            includeLibrary = enabled
                            if w.cloud?.provider == .claude {
                                w.cancelAll()
                                w.cloud?.useLibrary = enabled
                                UserDefaults.standard.set(enabled,forKey:"claudeIncludeLibrary")
                            }
                        }))
                    }
                }.font(.system(size:13))
            }.disabled(test != nil)
            Text("测试只发送固定英文短题，成功后启用 \(provider.rawValue)。"+scope+"问答还会参考上一条回答。手动提交的读屏文字和问答中主动发送的图片会发给当前提供方。音频留在本机。API 另计费。")
                .font(.system(size:12)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
            HStack {
                if test != nil {
                    ProgressView().controlSize(.small)
                    Button("停止测试") { test?.cancel() }.buttonStyle(Action(compact:true))
                } else {
                    Button(actionTitle) { connect() }.buttonStyle(Action(kind:.primary,compact:true))
                    if w.cloud != nil {
                        Button("切回本机") { w.disconnect(); resetFeedback() }.buttonStyle(Action(compact:true))
                    }
                    if saved {
                        Button("移除 \(provider.rawValue) 密钥") { forgetting = true }.buttonStyle(Action(kind:.danger,compact:true))
                    }
                }
            }
            if !preview.isEmpty {
                Text(verbatim:preview).font(.system(size:14,weight:.medium)).textSelection(.enabled)
                    .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.accentWash,in:RoundedRectangle(cornerRadius:9))
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(failed ? Color.red : Color.sub).textSelection(.enabled) }
            if provider == .claude, let usage = w.lastClaudeUsage {
                Text("最近一次实时回答或连接测试  ·  " + usage.summary).font(.caption).foregroundStyle(Color.sub)
            }
            if !w.cloudIssue.isEmpty { Text(w.cloudIssue).font(.caption).foregroundStyle(Color.orange) }
        }.onAppear {
            let defaults = UserDefaults.standard
            provider = w.settingsProvider ?? w.cloud?.provider ?? Provider(rawValue:defaults.string(forKey:"liveProvider") ?? "") ?? .openAI
            w.settingsProvider = nil
            openAIModel = defaults.string(forKey:"liveModel") == LiveModel.luna.rawValue ? .luna : .terra
            includeLibrary = defaults.object(forKey:"claudeIncludeLibrary") as? Bool ?? true
        }
        .onChange(of:provider) { key = ""; resetFeedback() }
        .onChange(of:openAIModel) { resetFeedback() }
        .onChange(of:includeLibrary) { resetFeedback() }
        .onDisappear { test?.cancel(); key = "" }
        .alert("从钥匙串移除 \(provider.rawValue) 密钥？",isPresented:$forgetting) {
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) {
                resetFeedback()
                do {
                    try RelayKey(provider:provider).remove()
                    if w.cloud?.provider == provider { w.disconnect() }
                    markSaved(false)
                    key = ""
                    status = provider.rawValue + " 密钥已移除。"
                } catch { failed = true; status = error.localizedDescription }
            }
        }
    }
    private func markSaved(_ value:Bool) {
        if provider == .claude { savedClaude = value } else { savedOpenAI = value }
    }
    private func resetFeedback() { status = ""; preview = ""; failed = false }
    private func connect() {
        guard test == nil else { return }
        resetFeedback()
        let reuse = current && key.trimmed.isEmpty
        let store = RelayKey(provider:provider)
        let selected = model
        let supplied = key.trimmed
        key = ""
        if !reuse && !saved && supplied.isEmpty {
            failed = true; status = "API Key 无效，请先填写 \(provider.rawValue) 密钥。"; return
        }
        status = "正在测试 · " + Workspace.testQuestion
        test = Task { @MainActor in
            defer { test = nil }
            do {
                let client:CloudClient
                let secret:String
                if reuse, let old = w.cloud {
                    client = old
                    secret = ""
                } else {
                    secret = supplied.isEmpty ? try store.read() : supplied
                    client = try CloudClient(key:secret,model:selected,useLibrary:includeLibrary)
                }
                let start = Date()
                var first: Int?
                let usage = try await client.stream(Workspace.testQuestion,kind:.conversation,
                    instructions:"Answer the test question in a short English sentence.",
                    onWait:{ seconds in status = "请求受限，\(seconds) 秒后重试一次" }) { text in
                    guard !Task.isCancelled else { return }
                    if first == nil && !text.isEmpty { first = Int(Date().timeIntervalSince(start)*1000) }
                    preview = text
                }
                try Task.checkCancellation()
                if !reuse {
                    if remember && !supplied.isEmpty {
                        try store.save(secret)
                        markSaved(true)
                    }
                    w.activate(client,remember:remember)
                }
                w.cloudIssue = ""
                w.lastClaudeUsage = usage
                status = "\(selected.title) 连接成功 · 首段 \(first ?? 0) ms"
            } catch {
                if Task.isCancelled { resetFeedback(); return }
                failed = true
                if (error as? ClaudeProblem) != .truncated { preview = "" }
                status = error.localizedDescription
            }
        }
    }
}
