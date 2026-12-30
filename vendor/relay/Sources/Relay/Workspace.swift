import SwiftUI
import AVFoundation
import FoundationModels

enum Page: String, CaseIterable {
    case room = "对话助手", access = "权限与测试", library = "个人资料", deck = "预备题库", recent = "记录", settings = "偏好设置"
    var icon: String {
        switch self {
        case .room: "waveform"
        case .access: "checkmark.shield"
        case .library: "person.text.rectangle"
        case .deck: "rectangle.stack"
        case .recent: "clock.arrow.circlepath"
        case .settings: "slider.horizontal.3"
        }
    }
}

@MainActor final class Workspace: ObservableObject {
    @Published var page: Page = CommandLine.arguments.contains("--claude-settings") ? .settings :
        (CommandLine.arguments.contains("--test-inputs") ? .access : .room)
    var settingsProvider: Provider? = CommandLine.arguments.contains("--claude-settings") ? .claude : nil
    @Published var lastClaudeUsage: ClaudeUsage?
    private(set) var libraryText = ""
    /// My prepared answers by the ids they have in that text.
    private(set) var libraryAnswers = [String:Record]()
    /// Every number in the material a full-library request carries, so a correct one is never dropped.
    private(set) var libraryNumbers = Set<String>()
    private var entryNumbers = Set<String>()
    private let knowledgeStore: KnowledgeStore
    private let interviewStore: InterviewStore
    private var plansReady = true
    /// Likely questions for each interview, by the ID of its 岗位与公司 record.
    @Published private(set) var plans: [UUID:[InterviewQuestion]] = [:]
    /// The interview I am preparing for. None means every enabled entry takes part, as before.
    @Published private(set) var interview = UserDefaults.standard.string(forKey:"interview").flatMap(UUID.init)
    func setInterview(_ id:UUID?) {
        guard id != interview else { return }
        interview = id
        UserDefaults.standard.set(id?.uuidString,forKey:"interview")
        rebuildLibrary()
    }
    @discardableResult
    func setPlan(_ questions:[InterviewQuestion],for id:UUID) -> Bool {
        guard plansReady else { error = "interviews.json 无法读取，已暂停写入。请先检查这个文件。"; return false }
        var next = plans
        next[id] = questions
        do { try interviewStore.save(next) } catch { self.error = "问题清单没有保存。\(error.localizedDescription)"; return false }
        plans = next
        return true
    }
    private var knowledgeReady = true
    @Published private(set) var knowledge = KnowledgeBase()
    @Published var knowledgeUpdate: KnowledgeUpdate?
    @Published private(set) var readingKnowledge = false
    @Published var knowledgeIssue = ""
    private var factRecords = [Record]()
    /// Prepared answers from the notes folder. They work like my saved answers, but are edited in the notes.
    private(set) var noteAnswers = [Record]()
    private(set) var answersByTopic = [String:Record]()
    /// Why a usable prepared answer from the folder is not shown, or only in part.
    private(set) var answerNotes = [String:String]()
    private var warming: Task<Void,Never>?
    /// The library is on its way to the provider.
    private var sending = false
    /// What the provider has in store, and when it was last read. It keeps it for an hour.
    private var shelf: (client:CloudClient,text:String,at:Date)?
    /// How often in a row the provider has refused the library, and when it is worth another try.
    private var refused = (count:0,until:Date.distantPast)
    /// How many answers in a row have found nothing in store.
    private var missed = 0
    /// The pre-meeting check is open.
    @Published var checking = false
    /// The pre-meeting check closes first. Its sheet would hide the question.
    func askAfterCheck() {
        Task {
            try? await Task.sleep(for:.milliseconds(400))
            if !busy && source != nil { askToStart() }
        }
    }
    @Published var readerOpen = false { didSet { syncPromptVisibility() } }
    @Published var requestedScreen = false
    @Published var screenAllowed = false
    @Published var micAccess: AVAuthorizationStatus = .notDetermined
    @Published var level: Float = 0
    @Published var systemSignal = false
    @Published private(set) var inputSignal = false
    @Published private(set) var waitingForInput = false
    @Published private(set) var captureProblem:String?
    @Published private(set) var connectionNote = ""
    /// A microphone problem while the meeting audio keeps running. It must not block the prompt.
    @Published private(set) var microphoneNote = ""
    @Published private(set) var manualSource:SourceApp?
    @Published private(set) var sources = SourceCatalog(apps:[],activity:[:])
    private var scanning = false
    private var inputTimer: Task<Void,Never>?
    var listeningHint: String {
        let name = source == .microphone ? "麦克风" : (source?.displayName ?? "所选应用")
        if !preparing.isEmpty { return preparing }
        if !connectionNote.isEmpty { return connectionNote }
        if !microphoneNote.isEmpty { return microphoneNote }
        if inputSignal { return "已收到\(name)声音，等待\(listeningTo.name)字幕…" }
        if !waitingForInput { return "等待\(name)的声音…" }
        if source == .microphone { return "麦克风还没有声音。请检查输入设备和 Relay 的麦克风权限。" }
        let silent = "尚未收到\(name)的声音，等对方开口就会显示。" + (includeMe ? "" : "现在只听对方，你自己说的不会显示。")
        return silent + "对方说了话还是没有，再检查收音来源和 Relay 的系统录音权限。"
    }
    var lastScreenWindow: CGWindowID?
    @Published var shade = UserDefaults.standard.object(forKey:"shade") as? Double ?? 0.63 {
        didSet { UserDefaults.standard.set(shade,forKey:"shade") }
    }
    @Published var position = PromptPosition(rawValue:UserDefaults.standard.string(forKey:"placement") ?? "") ?? .middle {
        didSet { UserDefaults.standard.set(position.rawValue,forKey:"placement"); panel.align(position) }
    }
    @Published var size: Double = UserDefaults.standard.double(forKey:"fontSize") == 0 ? 18 : UserDefaults.standard.double(forKey:"fontSize") {
        didSet { UserDefaults.standard.set(size,forKey:"fontSize") }
    }
    // MARK: English or Chinese
    /// What is listened for and what I am given to say.
    @Published private(set) var listeningTo = Listening.stored
    /// The language I am given to say. By itself it is the one they have spoken last.
    @Published private(set) var tongue = Listening.stored == .chinese ? Tongue.chinese : .english
    private func adopt(_ text:String) {
        guard listeningTo == .automatic, let spoken = Listening.spoken(text), spoken != tongue else { return }
        dropHeadStart()
        tongue = spoken
    }
    func speak(_ next:Listening) {
        guard next != listeningTo else { return }
        let going = busy
        // The recognizers are chosen at the start, so listening begins again. The conversation and its answers stay.
        if going { stop(keepingPrompt:floating || promptLeft); captureProblem = nil }
        restarting = going || restarting
        dropHeadStart()
        listeningTo = next
        Listening.stored = next
        if next != .automatic { tongue = next.tongues[0] }
        if next == .chinese, sideOpen { toggleSide() }
        guard going else { return }
        resuming = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
            guard let self, self.restarting, !self.busy, !self.consent else { return }
            self.resume()
        }
    }
    @Published var autoAnswer = UserDefaults.standard.object(forKey:"automatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoAnswer,forKey:"automatic") }
    }
    // MARK: Meetings kept for looking back
    @Published var keepMeetings = UserDefaults.standard.object(forKey:"keepMeetings") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepMeetings,forKey:"keepMeetings")
            if !keepMeetings { archive(); keptSince = nil } else if busy { keepFromNow() }
        }
    }
    /// Where the saved record begins. What was said while saving was off, or during a sound check, is never written down later.
    private(set) var keptSince: Date?
    /// The start being confirmed is a sound check. The current listening was one.
    @Published var trying = false
    private var tested = false
    /// Everything in the record so far was me practicing with the microphone.
    private var practised = false
    private var hearing = false
    private func keepFromNow() {
        guard keptSince == nil, keepMeetings, !tested else { return }
        keptSince = Date(); meetingID = UUID(); practised = source == .microphone
    }
    func askToStart(testing:Bool = false) { trying = testing; consent = true }
    /// Sound is arriving. Words count from here, even while the microphone is still starting.
    func begin() {
        hearing = true
        // A pause belongs to the same interview, so the clock goes on.
        if startedAt == nil { startedAt = Date() }
        keepFromNow()
    }
    @Published var meetings = [Meeting]()
    /// Why the current meeting is not on disk. Trouble with older ones is kept apart, so neither hides the other.
    @Published var archiveIssue = ""
    @Published var shelfIssue = ""
    @Published var unreadableMeetings = 0
    let meetingStore: MeetingStore
    private(set) var meetingID = UUID()
    var archiving: Task<Void,Never>?
    /// Starts an answer before the question has ended. Costs a little more, because some guesses are dropped.
    @Published var prepareEarly = UserDefaults.standard.object(forKey:"prepareEarly") as? Bool ?? true {
        didSet { UserDefaults.standard.set(prepareEarly,forKey:"prepareEarly"); if !prepareEarly { dropHeadStart() } }
    }
    @Published private(set) var earlyAnswers = (started:0,used:0)
    private var headStart: HeadStart?
    private var earlyTimer: Task<Void,Never>?
    private var quiet: Task<Void,Never>?
    /// How long nobody speaks after a statement before it counts as my turn. Shorter in tests.
    var silence = 3.0
    private var guesses = 0
    @Published var preparedOnly = UserDefaults.standard.bool(forKey:"preparedOnly") {
        didSet { UserDefaults.standard.set(preparedOnly,forKey:"preparedOnly") }
    }
    @Published var delay = UserDefaults.standard.double(forKey:"delay") == 0 ? 0.85 : UserDefaults.standard.double(forKey:"delay") {
        didSet { UserDefaults.standard.set(delay,forKey:"delay") }
    }
    @Published var source: SourceApp?
    @Published var listening = false { didSet { syncAnswerKeys() } }
    @Published var preparing = "" { didSet { syncPromptVisibility() } }
    @Published var liveText = ""
    @Published var history: [Turn] = [] { didSet { cachedTimeline = nil; committed = nil } }
    @Published var selected: Turn?
    @Published var dialogue = Dialogue() { didSet { cachedTimeline = nil; committed = nil } }
    @Published var setting = Setting(rawValue:UserDefaults.standard.string(forKey:"setting") ?? "") ?? .interview {
        didSet { UserDefaults.standard.set(setting.rawValue,forKey:"setting") }
    }
    @Published var names = UserDefaults.standard.string(forKey:"nameHints") ?? "" {
        didSet { engine.called = names; cachedTimeline = nil; committed = nil; forMe = [:]; UserDefaults.standard.set(names,forKey:"nameHints") }
    }
    /// Remembered only when I switch it. A microphone failure turns it off for this meeting alone.
    @Published var includeMe = UserDefaults.standard.bool(forKey:"includeMe")
    func recordMe(_ on:Bool) {
        includeMe = on
        UserDefaults.standard.set(on,forKey:"includeMe")
    }
    private var microphoneFailed = false
    private func dropMicrophone() { includeMe = false; microphoneFailed = true }
    @Published var myLiveText = ""
    /// What the other side said while I was still talking. Answered once I pause.
    @Published private var waiting: [Waiting] = []
    private struct Waiting { var phrase:String; let lineID:UUID?; let cue:SpeechRules.Cue }
    var held: String { waiting.map(\.phrase).joined(separator:" ") }
    @Published var sideOpen = false
    @Published var sideEdge = SideEdge(rawValue:UserDefaults.standard.string(forKey:"sideEdge") ?? "") ?? .right {
        didSet { UserDefaults.standard.set(sideEdge.rawValue,forKey:"sideEdge"); panel.placeSide() }
    }
    @Published private(set) var liveLine:Line? { didSet { cachedTimeline = nil } }
    @Published private(set) var pinnedTranslation:UUID?
    @Published private(set) var glossLine:Line?
    @Published var translation = ""
    @Published private(set) var translationIssue = ""
    @Published var glossing = false
    /// Answers the other side asked me to continue while they were still generating or while only prepared material is allowed.
    @Published var invited: Set<UUID> = []
    /// 短 or 长 chosen while the answer was still being written.
    @Published private(set) var queued: [UUID:LocalModel.Revision] = [:]
    /// The rewrite that is running for an answer.
    private var rewriting: [UUID:LocalModel.Revision] = [:]
    /// Seconds without a word from the model until something else is on screen, until the question is sent a second time,
    /// and until the model on this Mac takes over. An answer that has begun counts as broken off after `stall` silent seconds.
    var patience = (standIn:2.0,again:2.0,limit:10.0,stall:4.0)
    private static let searching = "正在查知识卡"
    let glossLayout = GlossLayout()
    @Published private var glossCache: [UUID:(source:String,output:String)] = [:]
    private var lastMine: Date?
    private var loudness = Loudness()
    private var holdTask: Task<Void,Never>?
    private var glossTask: Task<Void,Never>?
    private var glossDebounce: Task<Void,Never>?
    @Published private var jobs: [UUID:Task<Void,Never>] = [:] {
        didSet {
            // A stream, revision, stop or interjection may have just finished.
            // Let that transition (including an invited extension) settle first.
            if jobs.isEmpty && !questions.isEmpty {
                Task { [weak self] in self?.runNextQuestion() }
            }
        }
    }
    let questionDraft = QuestionDraft()
    @Published var questionSurface: QuestionSurface? { didSet { panel.setEditing(questionSurface == .floating) } }
    @Published private(set) var questions: [QuickQuestion] = []
    var hasOutputInProgress: Bool { !jobs.isEmpty }
    /// Which job owns each entry in jobs, so a stopped job cannot clear a newer one.
    private var tokens: [UUID:UUID] = [:]
    private var autoTail: Task<Void,Never>?
    private var mySpeech: SpeechFeed?
    private var myAssembler = Utterances()
    private var mineDebounce: Task<Void,Never>?
    private var provisionalOther: UUID?
    private var provisionalMine: UUID?
    var generating: Bool { selected.map { jobs[$0.id] != nil } ?? false }
    func isGenerating(_ id: UUID) -> Bool { jobs[id] != nil }
    var captionLog: [String] { dialogue.lines.reversed().map(\.text) }
    @Published var input = ""
    @Published var floating = false { didSet { syncAnswerKeys() } }
    @Published var error: String? { didSet { syncPromptVisibility() } }
    @Published var editor: Record? { didSet { if editor == nil { editorWarning = "" }; syncPromptVisibility() } }
    private(set) var editorWarning = ""
    @Published var merging: LibraryMerge? { didSet { syncPromptVisibility() } }
    @Published var consent = false { didSet { syncPromptVisibility() } }
    @Published var records: [Record] = []
    @Published var hasModel = false
    @Published var cloud: CloudClient?
    @Published var cloudIssue = ""
    @Published var lastCopied = false
    private var storeReady = true
    private var speech: SpeechFeed?
    private var pendingStart: Task<Void,Never>?
    private var debounce: Task<Void,Never>?
    private var assembler = Utterances()
    private var lastSpoken: (String,Date)?
    private var warmer: LanguageModelSession?
    private let store: Library
    let cards: [Card]
    private var engine: Engine
    let panel = Prompter()
    let phone: PhoneHost
    // A floating NSPanel sits above the main window's consent and error sheets.
    // Keep the feed and its scroll position intact until every blocker clears.
    var promptBlocked: Bool {
        consent || error != nil || readerOpen || editor != nil || merging != nil || (!preparing.isEmpty && !restarting) || sheetDepth > 0
    }
    private var sheetDepth = 0
    func sheetChanged(open:Bool) {
        sheetDepth = max(0,sheetDepth + (open ? 1 : -1))
        syncPromptVisibility()
    }
    private func syncPromptVisibility() {
        guard floating else { return }
        if promptBlocked { panel.suspend() }
        else { panel.resume() }
    }
    var busy: Bool { listening || !preparing.isEmpty }

    init(store: Library = Library(), resource: URL? = Bundle.main.url(forResource:"Cards",withExtension:"json")) {
        self.store = store
        knowledgeStore = KnowledgeStore(beside:store.file)
        interviewStore = InterviewStore(beside:store.file)
        meetingStore = MeetingStore(beside:store.file)
        phone = PhoneHost(beside:store.file)
        var issue: String?
        do {
            guard let resource else { throw AudioProblem("找不到内置题库。") }
            let data = try Data(contentsOf:resource)
            cards = try JSONDecoder().decode([Card].self,from:data)
        } catch { cards = []; issue = error.localizedDescription }
        engine = Engine(cards:cards,records:[])
        do {
            records = try store.load()
        } catch {
            issue = "个人资料读取失败，已暂停写入，原文件保留。\n" + error.localizedDescription
            storeReady = false
        }
        do { plans = try interviewStore.load() } catch {
            issue = [issue,"面试问题清单读取失败，已暂停写入，原文件保留。\n" + error.localizedDescription].compactMap { $0 }.joined(separator:"\n")
            plansReady = false
        }
        do { knowledge = try knowledgeStore.load() } catch {
            issue = [issue,"知识卡读取失败，已暂停更新，原文件保留。\n" + error.localizedDescription].compactMap { $0 }.joined(separator:"\n")
            knowledgeReady = false
        }
        rebuildLibrary()
        error = issue
        sources = SourceCatalog(apps:SourceApp.running,activity:[:])
        hasModel = LocalModel.available
        loadMeetings()
    }
    func refreshApps() {
        guard !scanning, !busy, !consent else { return }
        scanning = true
        Task { [weak self] in
            let options = await Task.detached(priority:.utility) { MeetingAudio.discover() }.value
            guard let self else { return }
            self.scanning = false
            self.refreshApps(options)
        }
    }
    func refreshApps(_ options:SourceCatalog) {
        guard !busy, !consent else { return }
        if sources != options { sources = options }
        let next:SourceApp?
        if let manualSource {
            if manualSource == .system || manualSource == .microphone { next = manualSource }
            else { next = options.apps.first { $0.id == manualSource.id } }
        } else { next = options.recommended }
        if source != next { source = next }
    }
    func useAutomaticSource() {
        guard !busy, !consent else { return }
        manualSource = nil
        captureProblem = nil
        refreshApps(sources)
        refreshApps()
    }
    func selectSource(_ app:SourceApp) {
        guard !busy, !consent else { return }
        manualSource = app
        source = app
        captureProblem = nil
    }
    var sourceTitle:String {
        guard let source else {
            if let manualSource { return manualSource.displayName + " 已退出" }
            return sources.candidates.count > 1 ? "多个来源，请选择" : "选择会议应用"
        }
        if manualSource != nil || busy { return source.displayName }
        return "推荐 · " + source.displayName
    }
    var sourceHint:String {
        guard let source else {
            if let manualSource { return "请重新打开 \(manualSource.displayName)，或从菜单选择其他来源。" }
            if sources.candidates.count > 1 { return "多个应用正在使用音频，请选本次会议所在的应用。" }
            return "加入会议后可查看推荐，也可以手动选择应用。网页会议请选择打开会议的浏览器。"
        }
        if source == .system || source == .microphone { return source.displayName }
        if source.unsupported { return "\(source.displayName) 暂不支持，请用 Chrome 或会议应用打开会议。" }
        let activity = sources.state(source)
        if activity == .duplex { return "\(source.displayName) 正在使用音频输入和输出" }
        if activity == .output { return "\(source.displayName) 正在输出音频，请确认是会议声音" }
        return "已选择 \(source.displayName)"
    }
    var recordingNote: String {
        guard let source, !source.unsupported else { return sourceHint }
        let api = cloud.map { cloud in
            let provider = cloud.provider.rawValue
            let start = cloud.useLibrary && libraryText.utf8.count > Self.worthWarming ? "开始收音时会先把已启用的资料发给\(provider)。" : ""
            return start + "回答时会将相关文字和" + (cloud.useLibrary ? "全部已启用资料和知识卡" : "匹配的资料片段") + "发给\(provider)。打开翻译时，对方的发言也会发过去。"
        } ?? "仅在本机处理。"
        let keeps = keepMeetings && !trying ? "文字记录会存在这台电脑上，不保存音频。" : ""
        if source == .microphone { return "用麦克风识别你念出的\(listeningTo.name)题目。" + (keeps.isEmpty ? "不保存音频。" : keeps) + api }
        let scope = source == .system ? "收听全部系统声音，包括其他应用和通知。" :
            "收听「\(source.displayName)」的应用声音。" + (source.browser ? "同一浏览器的其他标签页也可能被收听。" : "同一应用的其他窗口也可能被收听。")
        return scope + (includeMe ? "同时转写麦克风作为上下文。" : "麦克风关闭。") + api + practiceOnly + "。" + keeps + "请先征得参与者同意。"
    }
    func persist(_ items: [Record]) -> Bool {
        guard storeReady else { error = "知识库无法读取。请先检查 library.json。"; return false }
        // Answers written for an interview I delete must not turn up in the others. They stay, switched off.
        let gone = Set(interviews.map(\.id)).subtracting(items.filter { $0.type == .target }.map(\.id))
        let items = gone.isEmpty ? items : items.map { row in
            guard let source = row.draftSource, gone.contains(source) else { return row }
            var row = row
            row.active = false
            return row
        }
        do {
            try store.save(items)
            records = items
            if !gone.isEmpty { forget(gone) }
            rebuildLibrary()
            return true
        } catch { self.error = "保存失败。\(error.localizedDescription)"; return false }
    }
    private func forget(_ gone:Set<UUID>) {
        if let interview, gone.contains(interview) {
            self.interview = nil
            UserDefaults.standard.removeObject(forKey:"interview")
        }
        let next = plans.filter { !gone.contains($0.key) }
        guard plansReady, next.count != plans.count else { return }
        // A list left behind belongs to nothing and is never shown.
        try? interviewStore.save(next)
        plans = next
    }
    private func rebuildLibrary() {
        let facts = knowledge.cards
        let prepared = knowledge.settled
        noteAnswers = prepared.answers.map(\.record)
        answerNotes = prepared.clashes.mapValues { "和 \($0) 有相同的问法，两份都没有启用。请关掉其中一个分组" }
        for (id,fact) in prepared.replaced { answerNotes[id] = "现在由「\(fact.group)」分组的同类定稿代替。关掉那个分组就会恢复" }
        // My own saved answer comes first, so it wins when both have the same question.
        let records = Self.unambiguous(recordsInPlay) + noteAnswers
        let own = Set(recordsInPlay.filter { $0.type == .pair && $0.active && $0.needsReview != true }.flatMap { LibraryMerge.topics($0) })
        for record in noteAnswers where !LibraryMerge.topics(record).isDisjoint(with:own) {
            if let id = record.card?.id { answerNotes[id] = "「个人问答」里存了同一道题，会显示那一份" }
        }
        // The interview page looks these up for every question each time it is drawn. A draft must not hide an answer that is already in use.
        answersByTopic = (recordsInPlay + noteAnswers).filter { $0.type == .pair }.reduce(into:[:]) { found, record in
            for topic in LibraryMerge.topics(record) {
                guard let earlier = found[topic] else { found[topic] = record; continue }
                if !(earlier.active && earlier.needsReview != true) && record.active && record.needsReview != true { found[topic] = record }
            }
        }
        factRecords = facts.map(\.record)
        libraryText = ClaudeMessages.library(records,facts:facts.filter { !$0.secret })
        libraryAnswers = ClaudeMessages.answers(records)
        let entries = records.filter { $0.active && $0.needsReview != true && $0.type != .target }.map { $0.title + " " + $0.body + " " + ($0.approved ?? "") }
        let shared = facts.filter { !$0.secret }.map { $0.title + " " + Fact.claims($0.evidence) }
        entryNumbers = Fact.numbers(entries.joined(separator:" "))
        libraryNumbers = entryNumbers.union(Fact.numbers(shared.joined(separator:" ")))
        engine = Engine(cards:cards,records:records + factRecords)
        engine.called = names
    }
    private func knows(_ record:Record) -> Bool { recordsInPlay.contains(record) || factRecords.contains(record) || noteAnswers.contains(record) }

    // MARK: Knowledge cards
    func readKnowledge(from folder:URL) {
        guard !readingKnowledge else { return }
        guard knowledgeReady else { knowledgeIssue = "knowledge.json 无法读取，已暂停更新。请先检查这个文件。"; return }
        readingKnowledge = true
        knowledgeIssue = ""
        let old = knowledge.facts
        Task { [weak self] in
            let result = await Task.detached(priority:.userInitiated) { Result { try KnowledgeFolder.read(folder) } }.value
            guard let self else { return }
            self.readingKnowledge = false
            switch result {
            case .success(let found): self.knowledgeUpdate = KnowledgeUpdate(from:old,to:found,folder:folder.path)
            case .failure(let error): self.knowledgeIssue = error.localizedDescription
            }
        }
    }
    @discardableResult
    func apply(_ update:KnowledgeUpdate) -> Bool {
        change { $0.replace(with:update.found.facts,folder:update.folder) }
    }
    func setGroup(_ name:String,on:Bool) {
        change { if on { $0.hiddenGroups.remove(name) } else { $0.hiddenGroups.insert(name) } }
    }
    /// One source per topic for preparing drafts. A saved draft is no longer private, so private cards stay out.
    var knowledgeTopics: [Record] {
        Set(topicCards.map { $0.card?.topic ?? "" }).sorted().map { Record(id:Self.topicID($0),type:.story,title:$0) }
    }
    func cards(ofTopic id:UUID) -> [Record] { topicCards.filter { Self.topicID($0.card?.topic ?? "") == id } }
    private var topicCards: [Record] { factRecords.filter { $0.card?.secret == false } }
    var sharedCards: [Record] { topicCards }
    private static func topicID(_ topic:String) -> UUID { Fact.stableID("topic/" + topic) }
    func closeGap(_ id:UUID) { change { $0.gaps.removeAll { $0.id == id } } }
    func openCard(_ id:String,file:String? = nil) {
        guard let fact = knowledge.facts.first(where:{ $0.id == id && (file == nil || $0.file == file) }) else { return }
        let url = URL(fileURLWithPath:knowledge.folder).appendingPathComponent(fact.file)
        if !NSWorkspace.shared.open(url) { knowledgeIssue = "打不开 \(fact.file)。文件可能已移动，请更新知识卡。" }
    }
    @discardableResult
    private func change(_ edit:(inout KnowledgeBase) -> Void) -> Bool {
        guard knowledgeReady else { knowledgeIssue = "knowledge.json 无法读取，已暂停更新。请先检查这个文件。"; return false }
        var next = knowledge
        edit(&next)
        do { try knowledgeStore.save(next) } catch { knowledgeIssue = "知识卡没有保存。\(error.localizedDescription)"; return false }
        let rebuild = next.enabled != knowledge.enabled
        knowledge = next
        if rebuild { rebuildLibrary() }
        return true
    }
    /// Sends the library ahead of the first question, so a large one does not slow that answer down.
    private static let worthWarming = 4000
    var needsWarming: Bool { cloud?.provider == .claude && cloud?.useLibrary == true && libraryText.utf8.count > Self.worthWarming }
    /// Whether an answer can rely on the whole library. A large one that is not in store yet takes longer to read than anybody waits.
    /// Until then the closest notes go along with the question.
    private var libraryStored: Bool {
        guard needsWarming, let cloud else { return cloud?.useLibrary == true }
        return shelf.map { $0.client.sameService(as:cloud) && $0.text == libraryText && Date().timeIntervalSince($0.at) < 3300 } == true
    }
    func warmNow() async throws {
        guard needsWarming, let remote = cloud else { return }
        let text = libraryText
        do {
            let usage = try await remote.warm(text)
            try Task.checkCancellation()
            lastClaudeUsage = usage
            shelf = (remote,text,Date()); refused = (0,.distantPast); missed = 0
        } catch {
            if !Task.isCancelled { libraryRefused() }
            throw error
        }
        if knowledgeIssue.hasPrefix(Self.warmingFailed) { knowledgeIssue = "" }
    }
    func warmLibrary() {
        guard needsWarming else { return }
        warming?.cancel()
        sending = true
        warming = Task { [weak self] in
            do { try await self?.warmNow() } catch {
                guard !Task.isCancelled, let self else { return }
                self.knowledgeIssue = Self.warmingFailed + (Self.answersAnyway(error) ? "先带最相关的几篇去问。" : "") + error.localizedDescription
            }
            if !Task.isCancelled { self?.sending = false }
        }
    }
    private static let warmingFailed = "整份资料还没送到。"
    /// Whether questions can still be answered with the closest notes. A bad key or an empty account stops those as well.
    static func answersAnyway(_ problem:Error?) -> Bool { ![.invalidKey,.credits,.unavailable].contains(problem as? ClaudeProblem) }
    /// Answers do without the whole library for now, and each new try waits longer.
    private func libraryRefused() {
        shelf = nil
        refused = (refused.count + 1,Date().addingTimeInterval(60 * pow(2,Double(min(refused.count,4)))))
    }
    /// Sends the library again when the provider has refused it or has not been asked for an hour.
    private func restoreLibrary() {
        guard needsWarming, !libraryStored, !sending, Date() >= refused.until else { return }
        warmLibrary()
    }
    func save(_ record: Record) -> Bool {
        var updated = records
        if let i = updated.firstIndex(where: { $0.id == record.id }) { updated[i] = record }
        else { updated.insert(record,at:0) }
        return persist(updated)
    }
    func editTurn() {
        guard let turn = selected else { return }
        if let entry = turn.suggestion.hits.first?.record, entry.type == .pair, turn.more.isEmpty, !turn.brief {
            if let card = entry.card { openCard(card.id) } else { editor = entry }
            return
        }
        // A saved answer goes to every request, unlike the private card it was written from.
        let personal = !turn.personal.isEmpty
        editorWarning = personal ? "这份回答用到了私人知识卡。启用后，它会随每次提问一起发送，也可能出现在别的问题里。" : ""
        editor = Record(type:.pair,title:turn.question,body:turn.full,kind:turn.suggestion.kind,active:!personal,draftSource:currentJob?.id)
    }
    func importRecord() {
        do {
            let found = try Library.readDocuments()
            if !found.records.isEmpty { merging = LibraryMerge(existing:self.records,incoming:found.records,plans:found.plans) }
        } catch { self.error = error.localizedDescription }
    }
    private var hotKey: HotKey?
    @Published var hotKeyReady = false
    @Published var shortcut = PromptShortcut(rawValue:UserDefaults.standard.string(forKey:"promptShortcut") ?? "") ?? .standard {
        didSet {
            guard shortcut != oldValue else { return }
            UserDefaults.standard.set(shortcut.rawValue,forKey:"promptShortcut")
            hotKey = nil
            installHotKey()
        }
    }
    @Published var answerKeysOn = UserDefaults.standard.object(forKey:"answerKeys") as? Bool ?? true {
        didSet { UserDefaults.standard.set(answerKeysOn,forKey:"answerKeys"); syncAnswerKeys() }
    }
    /// Another app holds these combinations, so they do nothing here.
    @Published private(set) var takenKeys:[AnswerKey] = []
    private var answerKeys:[AnswerKey:HotKey] = [:]
    /// Set by the running app. Tests never take keys from other apps.
    private var takesKeys = false
    /// Something is on a screen that the keys act on. On the phone they are also a way back, so they stay even before the first word.
    var keysMatter: Bool { listening || floating || seat == .phone }
    private func syncAnswerKeys() {
        let wanted = takesKeys && answerKeysOn && keysMatter
        guard wanted != !answerKeys.isEmpty || !takenKeys.isEmpty else { return }
        answerKeys = [:]
        takenKeys = []
        if wanted { registerAnswerKeys() }
    }
    private func registerAnswerKeys() {
        for key in AnswerKey.allCases {
            // One turn of the run loop later, because moving the prompt can give up the very key that was pressed.
            if let made = HotKey(key,action:{ [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.press(key) } } }) { answerKeys[key] = made }
            else { takenKeys.append(key) }
        }
    }
    /// Tries the shortcuts once without waiting for a meeting.
    func checkAnswerKeys() {
        guard answerKeysOn, answerKeys.isEmpty else { return }
        takenKeys = []
        registerAnswerKeys()
        if !(takesKeys && keysMatter) { answerKeys = [:] }
    }
    func press(_ key:AnswerKey) {
        switch key {
        case .answer, .missed: answerMissed()
        case .move: changePlaces()
        case .long: if let selected { pressLong(selected.id) }
        }
    }
    /// Pressed while the answer is still being written, it is remembered instead of ignored.
    func pressLong(_ id:UUID) {
        guard let turn = history.first(where:{ $0.id == id }), turn.contribution == nil, turn.added < Turn.extensions else { return }
        if isGenerating(id) { queued[id] = .longer } else { lengthen(id) }
    }
    /// Only an iPhone with an earlier version still has a button for this. The second press takes the first one back.
    func pressShort(_ id:UUID) {
        guard let turn = history.first(where:{ $0.id == id }), turn.contribution == nil else { return }
        if isGenerating(id) {
            if queued[id] == .shorter { queued[id] = nil }
            else if rewriting[id] == .shorter { interrupt(id) }
            else { queued[id] = .shorter }
        }
        else if turn.original != nil { restoreOriginal(id) }
        else { shorten(id) }
    }
    /// What they said since the last answer: the question if one was recognized, or else their last words that want an answer.
    /// With nothing left open, the last thing they said.
    func answerMissed() {
        let heard = timeline.filter { $0.line != nil && $0.time > Date().addingTimeInterval(-300) }
        let open: (PromptBlock) -> Bool = { row in row.turn.map { turn in turn.unfinished && !self.isGenerating(turn.id) || row.line.map { self.outgrown(turn,$0) } == true } ?? true }
        let since = heard[(heard.lastIndex { !open($0) }.map { $0 + 1 } ?? 0)...]
        guard let passage = since.last(where:\.question) ?? since.last(where:{ !SpeechRules.filler($0.line?.text ?? "") }) ?? heard.last else { return }
        selectPassage(passage,asQuestion:true)
    }
    func installHotKey() {
        takesKeys = true
        syncAnswerKeys()
        guard hotKey == nil else { return }
        hotKey = HotKey(shortcut) { [weak self] in
            MainActor.assumeIsolated { self?.togglePanel() }
        }
        hotKeyReady = hotKey != nil
    }
    func togglePanel() {
        // The prompt is hidden behind a message in the main window. Show that message instead of doing nothing.
        guard !promptBlocked else {
            // It shows nothing while the conversation is on the phone, so bring that back first.
            if away { moveToMac(opening:true) }
            if let main = NSApp?.windows.first(where:{ $0.canBecomeMain && !($0 is NSPanel) }) {
                main.makeKeyAndOrderFront(nil)
                NSApp.activate()
            }
            return
        }
        if floating {
            if sideOpen { toggleSide() }
            if questionSurface == .floating { questionSurface = nil }
            panel.hide(); floating = false
        }
        else if seat == .phone { moveToMac(opening:true) }
        else { refreshApps(); showPrompt() }
    }
    private func showPrompt() {
        guard !floating else { return }
        panel.show(workspace:self)
        floating = true
        syncPromptVisibility()
    }

    // MARK: One place for the conversation
    enum Seat { case mac, phone }
    /// The device that shows the conversation. It is never on both, and the other one has nothing to show.
    @Published private(set) var seat = Seat.mac { didSet { syncAnswerKeys() } }
    /// I have said where it belongs, so a phone that turns up does not take it.
    private var seatChosen = false
    /// The prompt window was open when the conversation left, so it opens again when it comes back.
    private var promptLeft = false
    /// There is a conversation, and it is on the phone.
    var away: Bool { seat == .phone && (busy || restarting || selected != nil || !history.isEmpty || !dialogue.lines.isEmpty) }
    /// Why the last try to move it did nothing.
    @Published private(set) var seatNote = ""
    func changePlaces() {
        if seat == .phone { moveToMac() }
        else if phone.connected { moveToPhone() }
        else {
            let note = "手机没有连接"
            seatNote = note
            Task { [weak self] in
                try? await Task.sleep(for:.seconds(4))
                if self?.seatNote == note { self?.seatNote = "" }
            }
        }
    }
    func moveToPhone() {
        guard phone.connected, seat == .mac else { return }
        seatChosen = true
        leaveMac()
    }
    /// The prompt window closes first, then the phone gets the conversation.
    func leaveMac() {
        promptLeft = floating
        seat = .phone
        if sideOpen { toggleSide() }
        questionSurface = nil
        readerOpen = false
        checking = false
        panel.closeQuestion()
        panel.hide(); floating = false
        phone.handOver()
    }
    func moveToMac(opening:Bool = false) {
        guard seat == .phone else { return }
        seatChosen = true
        seat = .mac
        phone.handOver()
        if opening || promptLeft || busy || restarting { refreshApps(); showPrompt() }
        promptLeft = false
    }
    /// The first phone to turn up takes the prompt. One that comes back finds things as I left them.
    func phoneArrived() {
        guard seat == .mac, !seatChosen else { return }
        leaveMac()
    }
    /// A new round begins here when no phone is there to take it.
    func claimSeat() { if !phone.connected { phoneLeft() } }
    /// Listening has begun. The prompt opens where the conversation is shown, and never on both.
    func openHere() { if seat == .mac { showPrompt() } }
    /// Nothing appears here by itself when the phone is gone. The conversation waits for the phone, or for me to ask for it.
    func phoneLeft() {
        guard seat == .phone, !away else { return }
        seat = .mac
        seatChosen = false
        promptLeft = false
    }
    func toggleSide() {
        sideOpen.toggle()
        if sideOpen {
            panel.showSide(workspace:self)
            refreshGloss()
        } else {
            glossTask?.cancel()
            glossDebounce?.cancel()
            glossing = false
            pinnedTranslation = nil
            panel.hideSide()
        }
    }
    func copyAnswer() {
        guard let value = selected?.full else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value,forType:.string)
        lastCopied = true
        Task { try? await Task.sleep(for:.seconds(1.3)); lastCopied = false }
    }
    private func update(_ turn: Turn) {
        archiveSoon()
        if selected?.id == turn.id { selected = turn }
        if let i = history.firstIndex(where: { $0.id == turn.id }) {
            // A streaming delta changes only the answer, never its paragraph.
            // Avoid reclassifying the entire meeting for every token.
            var rows = cachedTimeline, base = committed
            history[i] = turn
            base?.replace(turn)
            committed = base
            if let index = rows?.lastIndex(where:{ $0.turn?.id == turn.id }) {
                rows?[index].turn = turn
                cachedTimeline = rows
            }
        }
    }
    func stopGeneration() {
        if let id = selected?.id { interrupt(id) }
    }
    private func interrupt(_ id:UUID) {
        guard let job = jobs.removeValue(forKey:id) else { return }
        tokens[id] = nil
        queued[id] = nil; rewriting[id] = nil
        job.cancel()
        guard var turn = history.first(where:{ $0.id == id }) else { return }
        if turn.latency == nil && (turn.isQA || turn.joinedPassage) { turn.suggestion.text = "已停止生成" }
        turn.suggestion.label = "已中止 · 未完成"
        update(turn)
    }
    func cancelAll() {
        warming?.cancel(); sending = false
        dropHeadStart()
        questions.removeAll()
        glossDebounce?.cancel()
        glossTask?.cancel()
        glossing = false
        for id in Array(jobs.keys) { interrupt(id) }
        tokens.removeAll()
        autoTail = nil
    }
    private func present(_ turn: Turn) {
        // Earlier answers stay in the feed. A cloud reply may finish in the background;
        // the on-device model handles one request at a time.
        if selected?.automatic != true && selected?.isQA != true && selected?.joinedPassage != true && cloud == nil { stopGeneration() }
        history.insert(turn,at:0)
        archiveSoon()
        // An hour of quick questions stays well below this.
        if history.count > 400 { history.removeLast() }
        selected = turn
        if !turn.automatic || page == .room { page = .room }
    }
    var latestLine: String { liveText.trimmed.isEmpty ? dialogue.lines.last?.text ?? "" : liveText }
    var canJoin: Bool { !input.trimmed.isEmpty || !latestLine.isEmpty || !myLiveText.isEmpty }
    /// All that was said, plus the answers I was shown. Without my microphone they are the only trace of my side.
    private func memory(_ transcript:Dialogue,partials:[Line] = [],before:Date = .distantFuture,except id:UUID? = nil) -> Memory {
        guard let remote = cloud else { return .empty }
        let shown = history.reversed().filter { turn in
            guard turn.id != id, jobs[turn.id] == nil, !turn.isQA, turn.contribution == nil, turn.dialogueTime < before, turn.latency != nil else { return false }
            // Private cards never join a later request by this way, and neither does a card I have switched off.
            guard turn.personal.isEmpty, turn.suggestion.hits.map(\.record).allSatisfy({ knows($0) && $0.card?.secret != true }) else { return false }
            return remote.useLibrary || turn.completedMS != nil
        }
        return transcript.memory(partials:partials,drafts:shown.map { ($0.lineID ?? $0.passageIDs.last,$0.dialogueTime,$0.full) })
    }
    func joinDiscussion(useInput: Bool = true) {
        let typed = useInput ? input.trimmed : ""
        if !typed.isEmpty {
            dialogue.append(Line(.input,typed))
            input = ""
        }
        let pending = partials()
        let focus = pending.last?.text ?? dialogue.lines.last?.text ?? ""
        guard !focus.isEmpty else { return }
        let remote = cloud
        let context = dialogue.snapshot(query:focus,partials:pending,budget:3100)
        let memory = memory(dialogue,partials:pending)
        let style = setting
        let starter: String
        switch style {
        case .faculty: starter = "Could we walk through the evidence for that together?"
        case .coffee: starter = "I’d love to hear more about how that played out for you."
        case .group: starter = "Could we pin down the next step and what would make it a success?"
        default: starter = "Could I add a thought here?"
        }
        let tongue = tongue, first = tongue == .chinese ? Mandarin.joining(style) : starter
        let suggestion = Suggestion(kind:.conversation,text:first,label:"接话开场")
        var turn = Turn(question:focus,suggestion:suggestion,
                        contribution:Interjection(say:first),contextLabel:remote == nil ? context.label : memory.label)
        hasModel = LocalModel.available
        if !hasModel && remote == nil {
            turn.suggestion.label = "通用开场 · 模型不可用"
            turn.contribution?.recap = "Original: " + focus.clipped(200)
            present(turn)
            return
        }
        present(turn)
        let id = turn.id
        jobs[id] = Task { [weak self] in
            guard let self else { return }
            defer { jobs[id] = nil }
            var label = remote?.model.title ?? "接话建议"
            let accept: (Interjection) async -> Void = { value in
                guard !Task.isCancelled, !value.say.isEmpty else { return }
                turn.contribution = value
                turn.suggestion.text = value.say
                turn.suggestion.label = label + " · 接话中"
                if turn.latency == nil { turn.latency = Int(Date().timeIntervalSince(turn.time)*1000) }
                self.update(turn)
            }
            do {
                if let remote {
                    let full = self.libraryStored, large = full && self.needsWarming
                    let closest = self.needsWarming ? self.engine.closest(to:self.searched(focus)) : []
                    let notes = closest.isEmpty ? "" : "\n\nNotes:\n" + LocalModel.notes(suggestion,closest:closest)
                    self.restoreLibrary()
                    let wait: (Int) async -> Void = { seconds in
                        turn.suggestion.label = "请求受限，\(seconds) 秒后重试"
                        self.update(turn)
                    }
                    let send: (Bool) -> HeadStart = { full in
                        HeadStart(question:focus,kind:.conversation,client:remote,library:full ? self.libraryText : "",style:style,prompt:memory.tail + (full ? "" : notes),
                                  instructions:LocalModel.joining(style,in:tongue),memory:memory.blocks,onWait:wait) }
                    do {
                        let answer = try await HeadStart.fastest(send(full),after:self.patience.again * (large ? Self.sooner : 1),limit:self.patience.limit,stall:self.patience.stall,
                                                                 again:{ send(full && !large) },refused:large ? { self.libraryRefused() } : nil,onWait:wait) { await accept(ResponseStream.interjection($0)) }
                        try Task.checkCancellation()
                        let usage = self.finish(answer)
                        self.cloudIssue = ""
                        if usage?.fallback == true { label = "Claude · 已切换模型" }
                        if turn.contribution?.ask.isEmpty != false { throw AudioProblem("接话输出不完整") }
                    } catch {
                        try Task.checkCancellation()
                        self.cloudIssue = error.localizedDescription
                        // I may be saying these words already.
                        if turn.latency != nil, error as? ClaudeProblem != .refusal { throw error }
                        guard self.hasModel else { throw error }
                        turn.issue = Self.reason(error) + "，已用本机回答"
                        label = "API 失败，改用本机"
                        try await LocalModel.contribution(context:context,setting:style,tongue:tongue,update:accept)
                    }
                } else { try await LocalModel.contribution(context:context,setting:style,tongue:tongue,update:accept) }
                guard !Task.isCancelled else { return }
                let complete = turn.contribution?.ask.isEmpty == false
                if complete { turn.completedMS = Int(Date().timeIntervalSince(turn.time)*1000) }
                turn.suggestion.label = complete ? label + " · 请核对" : "接话提示 · 未完成"
            } catch {
                guard !Task.isCancelled else { return }
                turn.suggestion.label = "接话提示 · 生成中断"
                turn.issue = (turn.issue.map { $0 + "；" } ?? "") + Self.reason(error)
            }
            update(turn)
        }
    }
    func submitQuestion() {
        guard questionDraft.canSend(local:cloud == nil) else { return }
        let item = QuickQuestion(text:questionDraft.text.trimmed,picture:questionDraft.picture,
                                 model:cloud?.model,previous:questions.last?.id ?? selected?.id)
        questions.append(item)
        questionDraft.clear()
        questionSurface = nil
        runNextQuestion()
    }
    func cancelWaitingQuestions() { questions.removeAll() }
    private func runNextQuestion() {
        while jobs.isEmpty && !questions.isEmpty {
            let item = questions.removeFirst()
            guard item.model == cloud?.model else { continue }
            ask(item.title,fresh:true,qa:item)
        }
    }
    func ask(_ raw: String, forced: Kind? = nil, fresh: Bool = false, independent: Bool = false,
             automatic: Bool = false, remember: Voice? = nil, spoken: Bool = false, following: Turn? = nil, lineID:UUID? = nil,
             qa:QuickQuestion? = nil, passage:PromptBlock? = nil, early:Bool = false, remark:Bool = false, confirmed:SpeechRules.Check? = nil) {
        guard !raw.trimmed.isEmpty else { return }
        // Their line that this one says again, or that I have just said back to them.
        let same = !automatic || following != nil ? nil : confirmed == nil ? lineID.flatMap { misheard(before:$0,raw) } : lineID.flatMap(incoming)
        let question = automatic && !remark && confirmed == nil ? wording(raw.trimmed,again:same != nil) : raw.trimmed
        // Someone went on, so there is nothing left to say about the remark before.
        if !early { quiet?.cancel() }
        // A detail added to an earlier question revises that answer rather than starting a new topic.
        let joining = passage != nil && !spoken
        let retry = qa == nil && passage == nil && fresh && !independent && following == nil && selected?.question == question ? selected : nil
        let lineID = lineID ?? retry?.lineID
        let request = following.map { prior in
            (["Earlier question: \(prior.subject.keepingEnds(1000))"] + prior.details.map { "Earlier detail: \($0.keepingEnds(350))" }
             + ["New detail from the interviewer: \(question)","Update my answer to the earlier question for this detail."]).joined(separator:"\n")
        } ?? retry?.topic ?? question
        let forced = following?.suggestion.kind ?? forced
        let fresh = fresh || following != nil
        let start = Date()
        // Reviewing an old answer must not redirect the live conversation to that topic.
        let prior: Turn?
        let originLine = lineID.flatMap(incoming)
        if independent { prior = nil }
        else if let qa {
            prior = history.first { $0.id == qa.previous && ($0.suggestion.hits.map(\.record) + $0.personal).allSatisfy(knows) }
        }
        else if let line = originLine, !automatic {
            prior = subject(of:question,in:conversation().filter { $0.dialogueTime < line.time },since:.distantPast)
        }
        else if let following { prior = following }
        else if let retry, let index = history.firstIndex(where:{ $0.id == retry.id }) {
            prior = history.dropFirst(index + 1).first { !$0.isQA && !$0.joinedPassage && $0.contribution == nil }
        } else if automatic {
            // Said again, it means what it meant the first time.
            prior = subject(of:question,in:same.map(turns) ?? conversation().filter { lineID == nil || $0.lineID != lineID },since:recentCutoff)
        } else { prior = selected }
        let style: Setting = independent ? .interview : setting
        let remote = cloud
        var transcript = dialogue
        if let line = originLine { transcript.keepBefore(line.id) }
        else if automatic, transcript.lines.last?.text == question { transcript.dropLastLine() }
        let pending = (originLine != nil && !automatic) ? [] : partials(excludeOther:automatic)
        for line in pending where line.text.normalized != question.normalized { transcript.append(line) }
        let query = qa?.query ?? request
        let link = independent ? (terms:"",adapt:false) : transcript.link(query)
        let context = independent ? .empty : transcript.snapshot(query:query,
            budget:request.count > 1800 ? 1300 : 3100)
        // The model on this Mac reads an excerpt. A cloud model reads everything.
        let memory = independent ? .empty : memory(transcript,before:automatic && confirmed == nil ? .distantFuture : originLine?.time ?? .distantFuture,except:retry?.id)
        if let remember { dialogue.append(Line(remember,question)) }
        let relatedTerms = qa == nil && !joining ? link.terms :
            [prior?.thread ?? "",String(context.text.suffix(1300))].joined(separator:" ")
        let adapting = link.adapt && (remote != nil || !preparedOnly)
        // Spoken questions can be about what was said right before them and not about my last answer.
        let lead = qa == nil && !joining && !independent && following == nil ? (same?.id ?? lineID).flatMap { leadIn(to:remark ? "" : question,lineID:$0,after:prior,remark:remark ? question : nil) } : nil
        let basis = lead.map(\.turn) ?? (prior?.contribution == nil ? prior : nil)
        let tongue = tongue, chinese = tongue == .chinese
        // With prepared material alone, the closest thing I have is in English.
        let wording = chinese && preparedOnly ? Mandarin.english(question) : nil
        var result = lead.flatMap { remark || wording != nil ? nil : engine.suggest(after:$0,forced:forced,fresh:fresh,contextTerms:relatedTerms,adapting:adapting) }
            ?? engine.suggest(wording ?? query,prior:basis,forced:forced,fresh:fresh,contextTerms:relatedTerms,adapting:adapting)
        let hasAllCards = remote?.useLibrary == true && !topicCards.isEmpty
        result.tongue = tongue
        // What I have prepared is in English. In Chinese the model retells it, and nothing is read out word for word.
        if chinese, !preparedOnly, !result.generate {
            result.generate = true; result.bridges = true; result.follow = ""
            result.label = "开场提示"
        }
        // No local match, but the model still receives every card and can find the right one.
        if result.label == Engine.noStory, hasAllCards, !preparedOnly { result.label = Self.searching }
        if !independent, forced == nil && style != .interview {
            if result.kind == .technical && result.generate && result.hits.isEmpty {
                result.kind = .conversation
                result.text = "Let me think about that for a moment."
            }
        }
        if !chinese && qa == nil && result.kind == .behavioral && SpeechRules.personalIntro(question) && result.hits.isEmpty && !context.text.contains("[Me]") && (!hasAllCards || preparedOnly) {
            result = Suggestion(kind:.behavioral,
                text:"Hi, it’s great to meet you. I’m interested in software engineering and applied AI, especially how to turn a promising idea into something people can actually use.",
                label:"自我介绍示例 · 尚未添加个人背景")
        }
        if !fresh, result.generate, forced == nil, let answer = chinese ? Mandarin.smallAnswer(question) : SpeechRules.smallAnswer(question) {
            result = Suggestion(kind:.conversation,text:answer,label:"日常交流 · 按实际情况回答")
        }
        hasModel = LocalModel.available
        if qa != nil || joining {
            result.generate = true
            result.text = hasModel || remote != nil ? (joining ? "正在接话…" : "正在回答…") : "本机模型不可用，请在偏好设置中连接模型后重试。"
            result.label = joining ? "接话" : "问答"
        }
        if qa == nil, !joining, result.generate {
            // An added detail travels inside a longer request, so what it wants is read from the words themselves.
            if let following { result.angle = SpeechRules.angle(question,after:following.suggestion.kind) }
            if remark, result.angle == nil { result.angle = .remark; result.kind = .conversation }
            if let angle = result.angle {
                result.text = (angle == .cost ? prior.flatMap { Angle.cost(in:$0.full,for:question) } : nil) ?? angle.opener(result.kind)
                result.label = "开场提示"
                result.bridges = true
            } else if following != nil, result.kind != .coding, result.label == "开场提示" {
                result.text = "That changes a few things. Let me adjust my answer."
            }
        }
        if let confirmed, let same, !improves(result,confirmed,same) { return }
        // With one microphone "So you want to know what was hardest for me." is mine, and the answer I have prepared stays.
        if automatic, confirmed == nil, source == .microphone, let shown = recentTurn, result.generate ? !shown.suggestion.generate : shown.full.contains(result.text), SpeechRules.check(raw)?.mine == true { return }
        // A detail heard automatically still respects 仅用预备资料; one I submit myself does not.
        if preparedOnly && result.generate && (!fresh || (automatic && following != nil)) {
            result = result.alone(for:question)
            result.generate = false
        }
        var code: CodeReference?
        if result.kind == .coding, result.generate {
            if let retry { code = retry.previousCode }
            else if let prior, qa == nil && (following != nil || result.angle != nil || SpeechRules.continuesCode(question)) {
                code = prior.codeReference
            }
            if code?.sources.contains(where:{ !knows($0) || !$0.active || $0.needsReview == true }) == true {
                code = nil
            }
            if code != nil, result.angle == nil, result.label == "开场提示" {
                result.label = "代码追问 · 开场提示"
                result.text = following == nil && SpeechRules.explainCode(question)
                    ? "I’ll walk through the relevant part of the solution."
                    : "I’ll check which part of the previous solution needs to change and which assumptions still hold."
            }
        }
        // The first words in Chinese. What they say is the same for every question of that kind.
        if chinese, qa == nil, !joining, result.generate {
            let plain = result.angle == nil
            result.text = plain && code != nil && following == nil ? (SpeechRules.explainCode(question) ? Mandarin.walkThrough : Mandarin.checkChange)
                : plain && following != nil ? Mandarin.adjusting : Mandarin.opener(result.kind,result.angle,for:question)
            result.bridges = true
        }
        if !hasModel && remote == nil && result.generate {
            if qa == nil && !joining { result = result.alone(for:question) }
            result.generate = true
            result.label += " · 本机模型不可用"
        }
        var turn = Turn(lineID:lineID,question:question,suggestion:result,time:start,passageTime:originLine?.time,latency:result.generate ? nil : Int(Date().timeIntervalSince(start)*1000),
                        contextLabel:result.generate ? (remote == nil ? context.label : memory.label) : "",automatic:automatic,addressed:spoken || retry?.addressed == true,
                        fromScreen:remember == .screen || retry?.fromScreen == true,
                        request:following == nil ? retry?.request : request,origin:following?.subject ?? retry?.origin,
                        details:following.map { $0.details + [question] } ?? retry?.details ?? [],previousCode:code)
        turn.passageIDs = passage?.members ?? retry?.passageIDs ?? []
        turn.confirmed = confirmed != nil
        if qa == nil {
            turn.place(after:lead == nil ? prior : basis,in:engine)
            if following != nil { turn.leaned = true }
        }
        // Only below the answer it is about. Anywhere else it starts at the top like every other answer.
        turn.aside = result.angle?.brief == true && prior != nil && prior?.id == selected?.id
        turn.personal = result.hits.map(\.record).filter { $0.card?.secret == true }
        if result.hits.first?.record.card?.secret == true, !result.generate || (remote == nil && !hasModel) {
            turn.warning = "这题要用私人知识卡，需要模型来回答"
        }
        if preparedOnly, turn.warning == nil, !result.generate, result.label.hasPrefix("通用思路") { turn.warning = "预备资料里没有这题" }
        if let qa {
            turn.id = qa.id
            turn.isQA = true
            turn.hadImage = qa.picture != nil
        }
        let isClaude = remote?.provider == .claude, owns = remote?.useLibrary == true
        // The early request has shown already that the provider won't take the library now.
        if libraryStored, needsWarming, let headStart, headStart.tooMuch, headStart.library == libraryText { libraryRefused() }
        // Code needs none of my stories, and the first word of a small request comes sooner.
        let light = needsWarming && result.kind == .coding, full = owns && libraryStored && !light, large = full && needsWarming
        // Notes that change with each question must not stand before the stored conversation.
        let inSystem = isClaude && (full || !owns && memory.blocks.isEmpty)
        let library = full ? libraryText : (inSystem ? LocalModel.notes(result) : "")
        // Private cards wait for the finished question.
        if early && (!result.generate || remote == nil || !turn.personal.isEmpty) { return }
        let ready = !early && automatic && result.generate && following == nil && qa == nil && !joining && turn.personal.isEmpty
            ? takeHeadStart(question,kind:result.kind,library:library,style:style) ?? (large ? takeHeadStart(question,kind:result.kind,library:"",style:style) : nil) : nil
        if !early { present(turn) }
        guard result.generate, hasModel || remote != nil else { return }
        if !light || listening { restoreLibrary() }
        let taskText = joining ? """
            Respond to this specific passage from the other speaker. Offer one concrete observation or
            suggestion with a reason in one or two sentences I can say aloud. Draw on my relevant
            background only where supported. No recap, headings or follow-up list.
            Selected passage:
            \(question)
            """ : request
        // A short word about the answer on screen needs no long thought, and they may be waiting in the middle of my sentence.
        let quick = result.kind != .coding && result.kind != .design || result.angle?.brief == true
        let interrupted = automatic && (speaking || SpeechRules.interrupts(question))
        // What I may start saying before the answer arrives.
        let opening = qa == nil && !joining && Opening.usable(result.text) ? result.text : ""
        let localPrompt = LocalModel.prompt(question:qa?.prompt(previous:prior,onDevice:true,tongue:tongue) ?? taskText,
                                             suggestion:result,code:code,context:context.text,setting:style,onDevice:true,manual:qa != nil,opening:opening,interrupted:interrupted,tongue:tongue)
        // The numbering must match the text this request carries, even if I update the cards meanwhile.
        let shared = topicCards
        let personal = isClaude && owns ? turn.personal : []
        let sentCards = shared + personal
        let cites = full && !sentCards.isEmpty
        // A prepared answer may be exactly what this needs. When I ask for another version, or the talk is about the code on screen, it is not.
        let answers = !chinese && owns && qa == nil && !joining && following == nil && code == nil && (!fresh || passage != nil)
            && [nil,.doubt,.remark].contains(result.angle) ? libraryAnswers : [:]
        let ids = Dictionary(answers.map { ($0.value.id,$0.key) },uniquingKeysWith:{ id,_ in id })
        let near = result.near.compactMap { record in ids[record.id].map { (id:$0,title:record.title) } }
        let allowed = owns ? libraryNumbers : []
        let closest = owns && needsWarming ? engine.closest(to:searched(lead?.whole ?? query),near:result.near,after:basis) + [currentJob].compactMap { $0 } : []
        // An id that did not come along is a slip of the model.
        let sent = Set(closest.map(\.id)), known = full || ready?.library.isEmpty == false || !needsWarming ? answers : answers.filter { sent.contains($0.value.id) }
        // With the whole library the notes stand there. Without it, the closest ones come along here, and only what stands here can be named.
        let named = closest.contains { ids[$0.id] != nil }
        let remotePrompt: (Bool) -> String = { full in
            LocalModel.prompt(question:qa?.prompt(previous:prior,onDevice:false,tongue:tongue) ?? taskText,suggestion:result,code:code,context:memory.tail,setting:style,
                              includeNotes:owns ? !full : !inSystem,closest:closest,ids:ids,manual:qa != nil,opening:opening,continued:!memory.blocks.isEmpty,interrupted:interrupted,tongue:tongue)
                + (full ? KnowledgeBase.personal(personal,after:shared.count) : "") + (answers.isEmpty || !full && !named ? "" : Choice.request(near:near))
                + (full && cites ? Citation.request : "") + (qa == nil && quick ? "\nAnswer directly without deliberating." : "")
        }
        if early {
            if let remote { headStart = HeadStart(question:question,kind:result.kind,client:remote,library:library,style:style,prompt:remotePrompt(full),memory:memory.blocks) }
            earlyAnswers.started += 1
            return
        }
        let jpeg = qa?.picture?.jpeg
        let spoken = remote == nil ? context.text : memory.text
        let session = hasModel ? (warmer ?? LocalModel.session()) : nil
        warmer = nil
        let id = turn.id
        // Later questions get an immediate prompt. Finish each earlier automatic
        // answer in history instead of losing it or overwriting a newer reply.
        let previous = automatic && remote == nil ? autoTail : nil
        let token = UUID()
        let job = Task { [weak self] in
            guard let self else { return }
            defer { self.finished(id,token,cancelled:Task.isCancelled) }
            var received = "", generated = ""
            var lead = "", shown = ""
            // What went on screen because the model was slow, and whether the answer continues below it.
            var stood = "", stoodAt = Date(), stays = false, grew = Date()
            // The prepared answers that the model has named.
            var chosen = [Record]()
            let whole: (String) -> String = { text in
                guard !stood.isEmpty else { return Opening.joined(lead,text) }
                // It named the one that stands there already.
                let rest = chosen.reduce(text) { stood.contains($1.body) ? $0.replacingOccurrences(of:$1.body,with:"").trimmed : $0 }
                return rest.isEmpty ? stood : stood + "\n\n" + rest
            }
            // The answer takes its place, unless I may have begun to read it aloud.
            let giveWay = {
                guard !stood.isEmpty else { return }
                // The model has named the very answer that stands there, so it was the right one.
                if chosen.contains(where:{ stood.contains($0.body) }) { stays = true; turn.suggestion.guess = false }
                guard !stays else { return }
                if self.begun(since:stoodAt) { stays = true } else { stood = ""; turn.suggestion.guess = false }
            }
            let stand = {
                let instead = result.alone(for:question)
                stood = joining ? Self.spare(tongue) : Opening.joined(opening,instead.text); stoodAt = Date()
                turn.suggestion.text = stood
                turn.suggestion.guess = !joining && instead.guess
            }
            let standIn = Task {
                // A question I have typed myself waits for its own answer.
                guard qa == nil, result.bridges || joining else { return }
                do { try await Task.sleep(for:.seconds(max(0,self.patience.standIn - Date().timeIntervalSince(start)))) } catch { return }
                // A few words that have stopped growing help as little as none.
                while !shown.isEmpty {
                    guard shown.stub else { return }
                    if Date().timeIntervalSince(grew) >= min(1,self.patience.standIn) { break }
                    do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                stand()
                self.update(turn)
            }
            defer { standIn.cancel() }
            await previous?.value
            guard !Task.isCancelled else { return }
            var source = remote?.model.title ?? "本机"
            var fallback = false, reason = ""
            // A small request has no numbered cards, so it can't name the ones it used.
            var numbered = cites
            var citation = Citation.absent
            let unsupported: (String) -> Bool = { text in
                result.kind == .behavioral && LocalModel.hasUnsupportedNumber(text,hits:result.hits,spoken:spoken,allowed:fallback ? [] : allowed)
            }
            // Until the last word is there, the end may be half an id. After that it is a part of the answer.
            let read: (Bool) -> Void = { streaming in
                (generated,chosen) = Choice.fill(cites ? Citation.split(received,streaming:true).text : received,from:fallback ? [:] : known,streaming:streaming)
            }
            let accept: (String) async -> Void = { raw in
                guard !Task.isCancelled else { return }
                received = raw
                if cites { citation = Citation.split(raw).citation }
                read(true)
                var value = generated
                // A number about me that no note supports never appears, not even while the text is arriving. The rest does.
                if result.kind == .behavioral, !value.contains("```") { value = value.withoutOpenNumber.leavingOut(unsupported) }
                guard !value.isEmpty, value != shown else { return }
                if turn.latency == nil {
                    turn.latency = Int(Date().timeIntervalSince(start)*1000)
                    lead = Opening.kept(opening,waited:Date().timeIntervalSince(start),speaking:self.voiced(since:start)) ? opening : ""
                }
                shown = value; grew = Date()
                // Half a sentence never takes the place of something I can say.
                guard stood.isEmpty || stays || !value.stub else { return }
                giveWay()
                turn.suggestion.text = whole(value)
                turn.suggestion.label = source + " · 生成中"
                self.update(turn)
            }
            do {
                if let remote {
                    do {
                        let wait: (Int) async -> Void = { seconds in
                            turn.suggestion.label = "请求受限，\(seconds) 秒后重试"
                            self.update(turn)
                        }
                        let send: (Bool) -> HeadStart = { full in
                            HeadStart(question:question,kind:result.kind,client:remote,library:full || !owns ? library : "",style:style,
                                      prompt:remotePrompt(full),memory:memory.blocks,jpeg:jpeg,onWait:wait) }
                        let first = ready ?? send(full)
                        // Code and designs take longer to begin, and a picture is worth waiting for.
                        let answer = try await HeadStart.fastest(first,after:jpeg != nil ? 30 : self.patience.again * (quick ? 1 : 2) * (large ? Self.sooner : 1),
                                                                 limit:jpeg != nil ? 60 : self.patience.limit * (session == nil ? 2.5 : 1),
                                                                 stall:self.patience.stall * (jpeg != nil ? 3 : quick ? 1 : 1.5),again:{ send(full && !large) },
                                                                 refused:large && !first.library.isEmpty ? { self.libraryRefused() } : nil,onWait:wait,update:accept)
                        try Task.checkCancellation()
                        if large, answer.library.isEmpty { numbered = false }
                        let usage = self.finish(answer)
                        if usage?.fallback == true { source = "Claude · 已切换模型" }
                        self.cloudIssue = ""
                    } catch {
                        try Task.checkCancellation()
                        self.cloudIssue = error.localizedDescription
                        // Do not replace words I may be saying with a different answer. Only a refusal is withdrawn as a whole.
                        // A few words are nothing to go on with, so another answer takes their place.
                        if turn.latency != nil, !shown.stub, error as? ClaudeProblem != .refusal {
                            turn.suggestion.label = source + " · 输出中断 · 未完成"
                            turn.issue = "回答没有写完：" + Self.reason(error)
                            self.update(turn)
                            return
                        }
                        shown = ""
                        guard jpeg == nil, let session else { throw error }
                        fallback = true
                        reason = Self.reason(error)
                        turn.issue = reason + "，已用本机回答"
                        received = ""; generated = ""
                        let guess = turn.suggestion.guess
                        turn.suggestion = result
                        if !stood.isEmpty { turn.suggestion.text = stood; turn.suggestion.guess = guess }
                        // What was on screen has been withdrawn, and the wait begins again.
                        else if qa == nil, result.bridges || joining, Date().timeIntervalSince(start) >= self.patience.standIn { stand() }
                        source = "API 失败，改用本机"
                        turn.suggestion.label = source
                        turn.latency = nil
                        self.update(turn)
                        try await LocalModel.stream(localPrompt,kind:result.kind,using:session,update:accept)
                    }
                } else if let session {
                    try await LocalModel.stream(localPrompt,kind:result.kind,using:session,update:accept)
                }
                try Task.checkCancellation()
                read(false)
                let checked = result.kind == .behavioral && !generated.contains("```") ? generated.leavingOut(unsupported) : generated
                if checked.isEmpty {
                    turn.suggestion = result.alone(for:question)
                    if !stood.isEmpty { turn.suggestion.text = stood }
                    turn.issue = (reason.isEmpty ? "" : reason + "；") + (generated.isEmpty ? "模型没有写出内容" : "模型的回答带了资料里没有的数字") + "，已换成备用说法"
                    if turn.isQA { turn.suggestion.text = "模型没有写出内容，请重试。"; turn.suggestion.guess = false; turn.issue = reason.isEmpty ? nil : reason }
                    if joining { turn.suggestion.text = Self.spare(tongue); turn.suggestion.guess = false }
                } else {
                    giveWay()
                    turn.suggestion.text = whole(checked)
                    turn.completedMS = Int(Date().timeIntervalSince(start)*1000)
                    let hasCode = generated.contains("```") || (result.kind == .coding && result.angle?.brief != true && !SpeechRules.explainCode(question))
                    turn.suggestion.label = source + " · 草稿 · " + (hasCode ? "代码未运行" : "请核对")
                    if let first = chosen.first {
                        // My own checked words. What they are about is what the next short question means.
                        turn.suggestion.kind = first.kind
                        turn.suggestion.hits = chosen.map { Hit(record:$0,excerpt:$0.body,score:100) }
                        if checked == chosen.map(\.body).joined(separator:"\n\n") { turn.suggestion.label = "已准备 · 模型选用" }
                    }
                    else if numbered && !fallback { self.cite(citation,from:sentCards,spoken:spoken,in:&turn) }
                    if checked != generated { turn.warning = [Self.dropped,turn.warning].compactMap { $0 }.joined(separator:"；") }
                }
            } catch {
                guard !Task.isCancelled else { return }
                // I may be reading what is on screen, so it stays.
                if turn.latency != nil, !shown.stub {
                    turn.suggestion.label = source + " · 输出中断 · 未完成"
                    turn.issue = (reason.isEmpty ? "" : reason + "；") + "回答没有写完：" + Self.reason(error)
                    self.update(turn)
                    return
                }
                turn.suggestion = result.alone(for:question)
                if !stood.isEmpty { turn.suggestion.text = stood }
                turn.issue = !reason.isEmpty ? reason + "；本机也没有答出" : (jpeg == nil ? "生成失败：" : "看图失败，请重新附图：") + Self.reason(error)
                if turn.isQA { turn.suggestion.text = jpeg == nil ? "问答生成失败，请稍后重试。" : "看图请求失败，请重新附图。"; turn.suggestion.guess = false }
                if joining { turn.suggestion.text = Self.spare(tongue); turn.suggestion.guess = false }
                turn.suggestion.label += remote != nil && !fallback ? " · API 请求失败" : " · 生成失败，请重试"
            }
            update(turn)
        }
        jobs[id] = job
        tokens[id] = token
        if automatic || turn.isQA || joining { autoTail = job }
    }
    /// Notes what an answer has cost. Reading the library also keeps it in store for another hour.
    private func finish(_ answer:HeadStart) -> ClaudeUsage? {
        lastClaudeUsage = answer.usage
        guard needsWarming, answer.library == libraryText, let usage = answer.usage else { return answer.usage }
        // Paid in full although it was in store. That can happen once. Sending it with every question would cost that each time.
        missed = usage.cached == 0 && !usage.fallback ? missed + 1 : 0
        if missed > 1 { shelf = nil; refused.until = .distantFuture } else { shelf?.at = Date() }
        return usage
    }
    /// After a request with a large library the second one is much smaller, so it goes out earlier.
    private static let sooner = 0.6
    private static let unchanged = Turn.unchanged
    /// Something to say about whatever they said, when nothing better has arrived.
    private static func spare(_ tongue:Tongue) -> String {
        tongue == .chinese ? Mandarin.opener(.conversation,.remark) + Mandarin.fallback(.conversation,.remark)
            : Angle.remark.opener(.conversation) + " " + Angle.remark.fallback(.conversation)
    }
    /// My notes are in English, so a question in Chinese looks for them with the English words for it.
    private func searched(_ question:String) -> String { Mandarin.spoken(question) ? Mandarin.gloss(question) : question }
    /// "Tell me more" gets an answer at once as well, and a little more when the model is slow or fails.
    private static let deeper = "Sure, let me go a bit deeper."
    private static let deeperStill = "What I’d add first is why I’d do it that way, and what could go wrong with it. Is there a part you’d like me to go into?"
    private static let dropped = "有一句带了资料里没有的数字，已略去"
    private static func reason(_ error:Error) -> String { error is URLError ? "网络连接中断" : error.localizedDescription }
    // MARK: Preparing while the other side is still talking
    /// Asks early for a sentence that already reads as a question for me. At most three guesses per passage.
    private func prepare(_ text:String,lineID:UUID?) {
        guard prepareEarly, autoAnswer, !preparedOnly, cloud != nil, busy, SpeechRules.worthPreparing(text) else { return }
        // The recognizer goes on revising a sentence that has its answer already.
        if let earlier = history.first(where:{ $0.lineID == lineID && lineID != nil }), !earlier.grew(to:text) { return }
        if let last = lastSpoken, last.0 == text.normalized, Date().timeIntervalSince(last.1) < 5 { return }
        if let headStart, !headStart.failed, SpeechRules.sameQuestion(headStart.question,text) { return }
        // A bad key or a rate limit is the same for the next few words.
        if let headStart, headStart.failed, headStart.limited || headStart.refused, Date().timeIntervalSince(headStart.started) < 10 { return }
        guard guesses < 3 else { return }
        guesses += 1
        dropHeadStart()
        ask(text,automatic:true,spoken:true,lineID:lineID,early:true)
    }
    private func prepareLive(_ heard:String) {
        let before = carried ?? (provisionalOther == nil ? asked(justBefore:heard) : nil)
        let text = before.map { $0.text + $0.text.glue + heard } ?? heard
        let prior = recentTurn, topic = prior?.thread, kind = prior?.suggestion.kind
        let said = engine.bare(text), cue = SpeechRules.cue(said,names:names,prior:topic,kind:kind)
        // While I talk, only what cannot wait is worth asking early. The rest is prepared once it is held.
        guard !speaking || (waiting.isEmpty && SpeechRules.cannotWait(text,cue:cue,after:kind)) else { return }
        let asks = cue == .question
        // "How would you scale it? We have a million users." is two turns, so wait for the end.
        guard asks, let last = said.sentences.last, SpeechRules.cue(last,names:names,prior:topic,kind:kind) == .question else { return }
        prepare(text,lineID:before?.id ?? liveLine?.id)
    }
    private func takeHeadStart(_ question:String,kind:Kind,library:String,style:Setting) -> HeadStart? {
        guard let headStart, let cloud, headStart.fits(question,kind:kind,client:cloud,library:library,style:style) else { return nil }
        self.headStart = nil
        earlyAnswers.used += 1
        return headStart
    }
    private func dropHeadStart() {
        headStart?.cancel()
        headStart = nil
    }
    /// Shows which cards an answer used, and keeps the questions they could not answer.
    private func cite(_ citation:Citation,from sent:[Record],spoken:String,in turn:inout Turn) {
        // A local match is only a guess. Show a card as evidence when the model says it used it.
        let entries = turn.suggestion.hits.filter { $0.record.card == nil || $0.record.type == .pair }
        var used = [Record]()
        if case .cards(let numbers) = citation {
            for number in numbers where sent.indices.contains(number-1) && !used.contains(sent[number-1]) { used.append(sent[number-1]) }
        }
        turn.suggestion.hits = used.map { Hit(record:$0,excerpt:$0.body,score:100) } + entries
        if citation == .missing {
            turn.suggestion.hits = []
            let question = turn.origin ?? turn.question
            turn.warning = "资料里没有，" + (change { $0.miss(question) } ? "已记入待补" : "没能记入待补")
        } else if turn.suggestion.kind == .behavioral || (turn.suggestion.kind != .coding && !used.isEmpty), citation != .general,
                  LocalModel.hasUnsupportedNumber(turn.suggestion.text,hits:turn.suggestion.hits,spoken:spoken,allowed:entryNumbers) {
            turn.warning = "数字请核对"
        } else if turn.suggestion.kind == .behavioral, used.isEmpty, citation != .other, citation != .general {
            turn.warning = "模型没有说明依据，请核对"
        }
    }
    func shorten(_ id: UUID) { revise(id,.shorter) }
    /// Half as much again, at most twice.
    func lengthen(_ id: UUID) {
        guard let turn = history.first(where:{ $0.id == id }), turn.added < Turn.extensions else { return }
        revise(id,.longer)
    }
    /// They asked for more and are waiting for it.
    private func goOn(_ id: UUID) { revise(id,.longer,asked:true) }
    func restoreOriginal(_ id: UUID) {
        guard jobs[id] == nil, var turn = history.first(where:{ $0.id == id }), turn.original != nil else { return }
        turn.restore()
        update(turn)
    }
    // 加长 appends a paragraph and leaves what is already on screen, which I may be reading aloud, untouched.
    private func revise(_ id: UUID, _ mode: LocalModel.Revision, asked: Bool = false) {
        guard var turn = history.first(where:{ $0.id == id }), turn.contribution == nil, jobs[id] == nil else { return }
        let draft = turn.full
        guard !draft.trimmed.isEmpty else { return }
        invited.remove(id)
        if turn.issue?.hasSuffix(Self.unchanged) == true { turn.issue = nil }
        let before = turn
        let tag = mode == .shorter ? "短" : "加长"
        // Keep warnings that still apply to the original text.
        let warning = ["代码未运行"].filter(before.suggestion.label.contains).map { " · " + $0 }.joined()
        // It goes on in the language the answer is in.
        let tongue = Mandarin.spoken(Mandarin.prose(draft)) ? Tongue.chinese : .english, chinese = tongue == .chinese
        let deeper = chinese ? Mandarin.deeper : Self.deeper, deeperStill = chinese ? Mandarin.deeperStill : Self.deeperStill
        let bridge = !asked ? "" : before.more.contains(deeper) ? (chinese ? Mandarin.another : "There’s one more thing worth mentioning.") : deeper
        let kept: (String) -> Turn = { reason in
            var t = before
            if asked, reason != "已中止" {
                t.more = [before.more,bridge + bridge.glue + deeperStill].filter { !$0.isEmpty }.joined(separator:"\n\n")
                t.suggestion.label = reason + " · 备用说法" + warning
                t.issue = reason
                return t
            }
            t.suggestion.label = reason + " · 原文保留" + warning
            if reason != "已中止" { t.issue = reason + Self.unchanged }
            return t
        }
        let remote = cloud
        hasModel = LocalModel.available
        guard remote != nil || hasModel else {
            if mode == .shorter, let short = draft.shortVersion {
                turn.shorten(to:short)
                turn.suggestion.label = "短版 · 取前两句" + warning
                update(turn)
            } else {
                update(kept(mode == .shorter ? "没有可缩短的文字" : "续写需要连接 API 或本机模型"))
            }
            return
        }
        var transcript = dialogue
        for line in partials() { transcript.append(line) }
        let context = transcript.snapshot(query:turn.topic,budget:2400)
        let memory = memory(transcript,except:id)
        let spoken = remote == nil ? context.text : memory.text
        let isClaude = remote?.provider == .claude, owns = remote?.useLibrary == true
        // Making it shorter takes nothing but the answer itself, and code needs none of my stories.
        let light = needsWarming && (mode == .shorter || turn.suggestion.kind == .coding)
        let full = owns && libraryStored && !light, large = full && needsWarming
        let inSystem = isClaude && (full || !owns && memory.blocks.isEmpty)
        if !light || listening { restoreLibrary() }
        // A card may have been switched off since this answer was written.
        var sources = turn.suggestion
        sources.hits += turn.personal.filter { card in !sources.hits.contains { $0.record.id == card.id } }.map { Hit(record:$0,excerpt:$0.body,score:1) }
        sources.hits = sources.hits.filter { knows($0.record) }
        let personal = isClaude && owns ? sources.hits.map(\.record).filter { $0.card?.secret == true } : []
        let begun = asked ? "\nI have just said: “\(bridge)” Go on from there without repeating it." : ""
        let round = min(turn.added + 1,Turn.extensions), words = turn.half
        let localPrompt = LocalModel.revision(mode,question:turn.topic,draft:draft,kind:turn.suggestion.kind,
                                              context:context.text,setting:setting,notes:LocalModel.notes(sources),tongue:tongue,round:round,words:words) + begun
        let library = full ? libraryText : (inSystem ? LocalModel.notes(sources) : "")
        let notes = LocalModel.notes(sources,closest:needsWarming && mode == .longer ? engine.closest(to:searched(turn.topic),after:turn) : [])
        let asks = (topic:turn.topic,kind:turn.suggestion.kind,setting:setting,cards:topicCards.count)
        let prompt: (Bool) -> String = { full in
            LocalModel.revision(mode,question:asks.topic,draft:draft,kind:asks.kind,context:memory.tail,setting:asks.setting,
                                notes:(owns ? full : inSystem) ? "" : notes,continued:!memory.blocks.isEmpty,tongue:tongue,round:round,words:words) + begun
                + (full ? KnowledgeBase.personal(personal,after:asks.cards) : "")
        }
        let session = hasModel ? LocalModel.session() : nil
        let behavioral = turn.suggestion.kind == .behavioral
        let hits = sources.hits
        var allowed = owns ? libraryNumbers : []
        // Numbers already in the answer are known; only new ones need support.
        let unsupported: (String) -> Bool = { text in
            behavioral && LocalModel.hasUnsupportedNumber(text,hits:hits,spoken:spoken,known:draft,allowed:allowed)
        }
        turn.suggestion.label = tag + " · 生成中"
        if asked { turn.more = [before.more,bridge].filter { !$0.isEmpty }.joined(separator:"\n\n") }
        update(turn)
        let token = UUID(), style = setting
        tokens[id] = token
        rewriting[id] = mode
        jobs[id] = Task { [weak self] in
            guard let self else { return }
            var settled = false
            defer {
                // Stopping or cancelling never leaves half a rewrite in place of the answer.
                if !settled && (self.tokens[id] == token || self.tokens[id] == nil) { self.rewriting[id] = nil; self.update(kept("已中止")) }
                self.finished(id,token,cancelled:!settled)
            }
            let base = before.more
            var output = ""
            var prefix = "", reason = ""
            var stood = bridge
            let standIn = Task {
                guard asked else { return }
                do { try await Task.sleep(for:.seconds(self.patience.standIn)) } catch { return }
                guard output.isEmpty, !Task.isCancelled else { return }
                stood = bridge + bridge.glue + deeperStill
                turn.more = [base,stood].filter { !$0.isEmpty }.joined(separator:"\n\n")
                self.update(turn)
            }
            defer { standIn.cancel() }
            let show: (String) -> Void = { value in
                if mode == .shorter {
                    turn = before
                    turn.shorten(to:value)
                    turn.suggestion.label = prefix + tag + " · 生成中"
                } else { turn.more = [base,stood == bridge ? Opening.joined(stood,value) : stood + "\n\n" + value].filter { !$0.isEmpty }.joined(separator:"\n\n") }
                if !reason.isEmpty { turn.issue = reason + "，已用本机改写" }
            }
            let accept: (String) async -> Void = { value in
                guard !Task.isCancelled, !value.isEmpty else { return }
                output = value
                // A new number that no note supports never appears, not even while the text is arriving. The rest does.
                let value = behavioral ? value.withoutOpenNumber.leavingOut(unsupported) : value
                guard !value.isEmpty else { return }
                show(value)
                self.update(turn)
            }
            do {
                if let remote {
                    do {
                        let wait: (Int) async -> Void = { seconds in
                            turn.suggestion.label = "请求受限，\(seconds) 秒后重试"
                            self.update(turn)
                        }
                        let send: (Bool) -> HeadStart = { full in
                            HeadStart(question:before.topic,kind:.technical,client:remote,library:full || !owns ? library : "",style:style,prompt:prompt(full),memory:memory.blocks,onWait:wait) }
                        let answer = try await HeadStart.fastest(send(full),after:self.patience.again * (large ? Self.sooner : 1),limit:self.patience.limit,stall:self.patience.stall,
                                                                 again:{ send(full && !large) },refused:large ? { self.libraryRefused() } : nil,onWait:wait,update:accept)
                        try Task.checkCancellation()
                        _ = self.finish(answer)
                        self.cloudIssue = ""
                    } catch let issue as ClaudeProblem {
                        guard !Task.isCancelled else { return }
                        self.cloudIssue = issue.localizedDescription
                        settled = true
                        self.update(kept(issue.localizedDescription))
                        return
                    } catch {
                        try Task.checkCancellation()
                        self.cloudIssue = error.localizedDescription
                        guard let session else { throw error }
                        // Say plainly that the API failed and the on-device model is writing instead.
                        prefix = "API 失败，改用本机 · "; reason = Self.reason(error)
                        allowed = []
                        turn = before
                        turn.suggestion.label = prefix + tag + " · 生成中"
                        self.update(turn)
                        output = ""
                        try await LocalModel.stream(localPrompt,kind:.technical,using:session,update:accept)
                    }
                } else if let session {
                    try await LocalModel.stream(localPrompt,kind:.technical,using:session,update:accept)
                }
                try Task.checkCancellation()
                let written = output
                output = behavioral ? output.leavingOut(unsupported) : output
                if output.isEmpty {
                    turn = kept(prefix + "没有生成新内容")
                } else {
                    show(output)
                    if mode == .longer { turn.added = before.added + 1 }
                    if output != written { turn.warning = Self.dropped }
                    turn.suggestion.label = prefix + (mode == .shorter ? "短版" : "已续写") + " · 请核对" + warning
                }
            } catch {
                guard !Task.isCancelled else { return }
                turn = kept((reason.isEmpty ? "" : reason + "；") + tag + "失败：" + Self.reason(error))
            }
            settled = true
            self.update(turn)
        }
    }
    var feed: [Turn] {
        if history.isEmpty { return selected.map { [$0] } ?? [] }
        return history.reversed()
    }
    /// Draft sentences I have already said, judged from my own transcribed speech.
    func spoken(_ turn: Turn, sentences: [String]) -> Set<Int> {
        guard includeMe, source != .microphone else { return [] }
        var speech = dialogue.lines.filter { $0.voice == .mine && $0.time >= turn.time }.map(\.text)
        if history.first?.id == turn.id && !myLiveText.isEmpty { speech.append(myLiveText) }
        return Coverage.spoken(sentences,speech:speech.joined(separator:" "))
    }
    /// What the other side has said since an answer appeared and since I last spoke. Small remarks between my sentences do not add up.
    func remarks(since time:Date) -> [String] {
        let recent = dialogue.lines.reversed().prefix { $0.time > time && $0.voice != .mine }.filter(\.incoming).map(\.text)
        return recent.reversed() + (liveLine.flatMap { $0.time > time ? [$0.text] : nil } ?? [])
    }
    /// How far I am through an answer, from my own transcribed speech.
    func recital(_ turn:Turn) -> Recital {
        guard turn.contribution == nil, !turn.suggestion.text.contains("```") else { return Recital() }
        let sentences = SpokenPassage.lines(turn.suggestion.text)
        let said = spoken(turn,sentences:sentences)
        return Recital(said:said,next:Coverage.next(after:said,of:sentences.count),share:Coverage.share(sentences,said:said))
    }
    private var cachedTimeline:[PromptBlock]?
    private var committed:PromptBlock.Fold?
    /// Whether a finished line is a question for me. The rules are slow enough to notice over a long meeting.
    private var forMe:[String:Bool] = [:]
    private func isForMe(_ text:String) -> Bool {
        if let known = forMe[text] { return known }
        let value = addressed(text)
        forMe[text] = value
        return value
    }
    var timeline:[PromptBlock] {
        if let cachedTimeline, !history.isEmpty || selected == nil { return cachedTimeline }
        guard !history.isEmpty || selected == nil else {
            return PromptBlock.timeline(lines:dialogue.lines,partial:liveLine,turns:feed,addressed:addressed)
        }
        let base = committed ?? PromptBlock.Fold(lines:dialogue.lines,turns:history,addressed:isForMe)
        committed = base
        let rows:[PromptBlock]
        if let liveLine {
            if base.accepts(liveLine) {
                var live = base
                live.add(liveLine,addressed:addressed)
                rows = live.blocks
            } else {
                // Only the live text is new. Every finished line has been judged before.
                rows = PromptBlock.timeline(lines:dialogue.lines,partial:liveLine,turns:history) {
                    $0 == liveLine.text ? self.addressed($0) : self.isForMe($0)
                }
            }
        } else { rows = base.blocks }
        cachedTimeline = rows
        return rows
    }
    func selectPassage(_ block:PromptBlock, asQuestion:Bool = false) {
        guard let line = block.line, incoming(line.id) != nil else { return }
        if let existing = history.first(where:{ $0.lineID == line.id }), !outgrown(existing,line),
           !(existing.joinedPassage && (asQuestion || (existing.completedMS == nil && !isGenerating(existing.id)))) {
            reopen(existing)
            return
        }
        if block.members.count == 1, block.question || asQuestion { answerLine(line) }
        else if asQuestion { ask(line.text,spoken:true,lineID:line.id,passage:block) }
        else { ask(line.text,forced:.conversation,fresh:true,spoken:false,lineID:line.id,passage:block) }
    }
    /// The line says more by now than its answer covers.
    private func outgrown(_ turn:Turn,_ line:Line) -> Bool { turn.automatic && !turn.confirmed && !turn.joinedPassage && turn.grew(to:line.text) }
    /// Shows the answer to a line again. One that failed, broke off or was stopped is asked for once more.
    private func reopen(_ turn:Turn) {
        selected = turn
        if turn.unfinished, !isGenerating(turn.id) { ask(turn.question,fresh:true,spoken:turn.addressed) }
    }
    var lastIncoming:Line? { liveLine ?? dialogue.lines.last(where:\.incoming) }
    private func incoming(_ id:UUID) -> Line? {
        if liveLine?.id == id { return liveLine }
        return dialogue.lines.last { $0.id == id && $0.incoming }
    }
    /// One speaker's latest stretch, in paragraph units, newest first.
    /// Never include my microphone, typed questions, answers or picture data.
    var translationBatch:[Line] {
        let speech = timeline.compactMap(\.line)
        if let pinnedTranslation, let line = speech.first(where:{ $0.id == pinnedTranslation }) {
            return [line]
        }
        guard let latest = speech.last else { return [] }
        let boundary = dialogue.lines.last(where:{ $0.voice == .mine && $0.time < latest.time })?.time
        var size = 0, batch:[Line] = []
        for line in speech.reversed() {
            if let boundary, line.time <= boundary { break }
            if !batch.isEmpty && size + line.text.count > 1200 { break }
            batch.append(line)
            size += line.text.count
        }
        return batch
    }
    func translate(_ line:Line) {
        guard let target = timeline.first(where:{ $0.members.contains(line.id) })?.line else { return }
        pinnedTranslation = target.id
        if !sideOpen {
            sideOpen = true
            panel.showSide(workspace:self)
        }
        refreshGloss()
    }
    func followTranslation() {
        pinnedTranslation = nil
        refreshGloss()
    }
    func translated(_ id:UUID) -> String {
        if glossLine?.id == id {
            if !translationIssue.isEmpty { return translationIssue }
            if !translation.isEmpty { return translation }
        }
        return glossCache[id]?.output ?? ""
    }
    func refreshGloss(force: Bool = false) {
        guard sideOpen else { return }
        glossDebounce?.cancel()
        let batch = translationBatch
        guard let target = batch.first else {
            glossTask?.cancel()
            glossLine = nil; translation = ""; translationIssue = ""; glossing = false
            return
        }
        let same = glossLine?.id == target.id && glossLine?.text == target.text
        if same && glossing && !force { return }
        glossTask?.cancel()
        glossLine = target
        translationIssue = ""
        glossing = false
        if force { glossCache[target.id] = nil }
        translation = glossCache[target.id].flatMap { $0.source == target.text ? $0.output : nil } ?? ""
        let pending = batch.filter { glossCache[$0.id]?.source != $0.text }
        guard !pending.isEmpty else { return }
        let remote = cloud
        guard remote != nil || LocalModel.available else {
            translationIssue = "翻译需要连接 API 或本机模型。"
            return
        }
        glossing = true
        glossTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.glossing = false } }
            for paragraph in pending {
                var output = ""
                let show: (String) async -> Void = { text in
                    guard !Task.isCancelled, self.sideOpen else { return }
                    output = Translation.clean(text)
                    if paragraph.id == target.id { self.translation = output }
                }
                do {
                    if let remote {
                        _ = try await remote.stream(paragraph.text,kind:.conversation,instructions:Translation.instruction,update:show)
                    } else {
                        let session = LanguageModelSession(instructions:Translation.instruction)
                        try await LocalModel.stream(paragraph.text,kind:.technical,using:session,limit:1200,update:show)
                    }
                    guard !Task.isCancelled, self.sideOpen else { return }
                    guard !output.isEmpty else { throw AudioProblem("没有收到译文。") }
                    self.glossCache[paragraph.id] = (paragraph.text,output)
                } catch {
                    guard !Task.isCancelled else { return }
                    if paragraph.id == target.id { self.translationIssue = "翻译失败，点刷新重试。" }
                    return
                }
            }
        }
    }
    func sendInput() {
        guard !input.trimmed.isEmpty else { return }
        let q = input
        input = ""
        ask(q,remember:.input)
    }
    func replay(_ turn: Turn) {
        selected = history.first(where:{ $0.id == turn.id }) ?? turn
        page = .room
    }
    func practice(_ card: Card) {
        ask(card.question,forced:card.kind,independent:true)
    }
    /// Starts over. What was said so far is saved first, unless it is being deleted.
    func clearSession(keeping:Bool = true) {
        if keeping { archive() }
        archiving?.cancel(); archiving = nil
        meetingID = UUID()
        cancelAll()
        questionDraft.clear()
        questionSurface = nil
        debounce?.cancel()
        earlyTimer?.cancel(); quiet?.cancel(); guesses = 0
        mineDebounce?.cancel()
        startedAt = busy ? Date() : nil; stoppedAt = nil; keptSince = nil
        if busy { keepFromNow() } else { tested = false }
        history = []; dialogue = Dialogue(); liveText = ""; myLiveText = ""; selected = nil
        assembler = Utterances(); myAssembler = Utterances()
        // A sentence I was in the middle of must not carry its start time into the next meeting.
        lastSpoken = nil; provisionalOther = nil; provisionalMine = nil; myBegan = nil; carried = nil; lastTheirs = nil; grown = nil; growing?.cancel()
        holdTask?.cancel(); waiting = []; liveLine = nil; lastMine = nil; invited = []; queued = [:]; rewriting = [:]
        glossTask?.cancel(); glossDebounce?.cancel(); glossLine = nil; translation = ""; translationIssue = ""; glossing = false
        glossCache = [:]; pinnedTranslation = nil
    }
    var canReconnect:Bool { listening && source != nil && source != .microphone }
    var needsReconnect:Bool { canReconnect && ((!inputSignal && waitingForInput) || !connectionNote.isEmpty) }
    func reconnect() {
        guard canReconnect, let source else { return }
        speech?.reconnect(source)
    }
    /// Recognition can break off during a long meeting. It starts again by itself, and the conversation so far stays.
    func captureFailed(_ message:String) {
        captureLog.error("Audio stream interrupted")
        let now = Date()
        restarts = restarts.filter { now.timeIntervalSince($0) < 120 }
        let again = (listening || restarting) && restarts.count < 3 && canResume(source)
        stop(keepingPrompt:floating || promptLeft)
        captureProblem = message
        guard again else { return }
        restarts.append(now)
        restarting = true
        resuming = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(500)) } catch { return }
            guard let self, self.restarting, !self.busy, !self.consent else { return }
            self.resume()
        }
    }
    func forgetRestarts() { restarts = [] }
    /// A meeting app that has quit has nothing left to listen to.
    private func canResume(_ source:SourceApp?) -> Bool {
        guard let source else { return false }
        return source == .microphone || source == .system || !NSRunningApplication.runningApplications(withBundleIdentifier:source.id).isEmpty
    }
    /// Decides what the listening about to start belongs to.
    func openRecord() {
        separateMeetings()
        // A sound check or practice with the microphone is not the opening of the interview.
        // Its words stay in memory, but the clock and the record start again.
        if tested || (practised && source != .microphone && archive()) {
            startedAt = nil; stoppedAt = nil; keptSince = nil; practised = false
        }
        tested = trying && startedAt == nil
        trying = false
    }
    func start(resuming:Bool = false) {
        guard let source, !busy else { restarting = false; return }
        if !resuming {
            restarting = false
            openRecord()
            claimSeat()
        }
        let broke = resuming ? captureProblem : nil
        captureLog.notice("Capture requested")
        self.resuming?.cancel()
        // Without this the system may slow Relay down behind a full-screen meeting, or let the screen sleep.
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleDisplaySleepDisabled],reason:"Listening to a meeting") }
        if !resuming { forgetRestarts(); phone.meetingStarts() }
        captureProblem = nil
        connectionNote = ""
        microphoneNote = ""
        page = .room
        level = 0
        inputTimer?.cancel()
        inputSignal = false
        waitingForInput = false
        if source != .microphone { systemSignal = false }
        preparing = "准备\(listeningTo.name)听写…"
        if !resuming { stopGeneration(); selected = nil }
        assembler = Utterances(); myAssembler = Utterances()
        provisionalOther = nil; provisionalMine = nil; myBegan = nil; carried = nil; lastTheirs = nil; grown = nil; growing?.cancel()
        liveText = ""; myLiveText = ""; lastSpoken = nil
        holdTask?.cancel(); waiting = []; liveLine = nil; lastMine = nil; loudness = Loudness()
        if LocalModel.available {
            warmer = LocalModel.session()
            warmer?.prewarm()
        }
        warmLibrary()
        let feed = SpeechFeed(listeningTo,receive: { [weak self] in self?.heard($0,start:$1,final:$2) },
            failed: { [weak self] message in self?.captureFailed(message) },
            level: { [weak self] value in
                self?.level = value
                if let self, !self.inputSignal, value > 0.001 {
                    captureLog.notice("First non-silent buffer received")
                    self.inputSignal = true
                    self.inputTimer?.cancel()
                    if source != .microphone { self.systemSignal = true }
                }
            })
        feed.connectionChanged = { [weak self] in self?.connectionNote = $0 }
        speech = feed
        pendingStart = Task { [self] in
            do {
                try await feed.start(source:source) { if !Task.isCancelled { self.preparing = $0 } }
                try Task.checkCancellation()
                begin()
                if includeMe && source != .microphone {
                    let mic = SpeechFeed(listeningTo,receive:{ [weak self] value,start,final in
                        self?.heardMine(value,start:start,final:final)
                    },failed:{ [weak self] problem in
                        self?.mySpeech?.stop()
                        self?.mySpeech = nil
                        self?.dropMicrophone()
                        self?.microphoneNote = "你的麦克风转写已停止，会议收音仍在继续。"+problem
                    },level:{ [weak self] in self?.heardLevel($0) })
                    mySpeech = mic
                    do {
                        try await mic.start(source:.microphone) { if !Task.isCancelled { self.preparing = $0 } }
                    } catch {
                        mic.stop()
                        try Task.checkCancellation()
                        mySpeech = nil
                        dropMicrophone()
                        self.microphoneNote = "你的麦克风未启动，会议收音仍在继续。"+error.localizedDescription
                    }
                }
                try Task.checkCancellation()
                preparing = ""
                listening = true
                restarting = false
                if let note = broke.map({ "听写断过，已自动接上。" + $0 }) ?? (feed.onlyEnglish ? "中文语音包还在下载，这次先只听英文。" : nil) {
                    connectionNote = note
                    Task { [weak self] in
                        try? await Task.sleep(for:.seconds(15))
                        if self?.connectionNote == note { self?.connectionNote = "" }
                    }
                }
                if !inputSignal {
                    inputTimer = Task { [weak self] in
                        do { try await Task.sleep(for:.seconds(6)) } catch { return }
                        guard let self, self.listening, !self.inputSignal else { return }
                        self.waitingForInput = true
                    }
                }
                if !resuming { openHere() }
            } catch {
                feed.stop()
                guard !Task.isCancelled else { return }
                captureLog.error("Audio setup failed")
                // A device that is just being switched can need a second or third try.
                if resuming { captureFailed(error.localizedDescription); return }
                preparing = ""; speech = nil; restarting = false
                self.endActivity()
                self.captureProblem = error.localizedDescription
            }
        }
    }
    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
    func stop(keepingPrompt:Bool = false) {
        resuming?.cancel(); restarting = false
        endActivity()
        if listening || hearing { stoppedAt = Date() }
        hearing = false
        inputTimer?.cancel()
        inputTimer = nil
        connectionNote = ""
        microphoneNote = ""
        waitingForInput = false
        pendingStart?.cancel()
        pendingStart = nil
        debounce?.cancel()
        earlyTimer?.cancel()
        quiet?.cancel()
        mineDebounce?.cancel()
        commitRemainder()
        quiet?.cancel()
        holdTask?.cancel()
        // A question I was holding is still owed an answer when listening stops.
        release()
        mySpeech?.stop(); mySpeech = nil
        speech?.stop()
        speech = nil
        listening = false; preparing = ""; level = 0
        guesses = 0
        if microphoneFailed { microphoneFailed = false; includeMe = UserDefaults.standard.bool(forKey:"includeMe") }
        if sideOpen && !keepingPrompt { toggleSide() }
        if questionSurface == .floating && !keepingPrompt { questionSurface = nil }
        if !keepingPrompt { promptLeft = false }
        if floating && !keepingPrompt { panel.hide(); floating = false }
        warmer = nil
        archive()
    }
    private var otherVoice: Voice { source == .microphone ? .practice : .other }
    private func partials(excludeOther: Bool = false) -> [Line] {
        guard busy else { return [] }
        var lines = [Line]()
        if !myAssembler.current.isEmpty && provisionalMine == nil {
            lines.append(Line(.mine,myAssembler.current))
        }
        if !excludeOther && !assembler.current.isEmpty && provisionalOther == nil {
            lines.append(Line(otherVoice,assembler.current))
        }
        return lines
    }
    @discardableResult private func storeSpeech(_ value: String, mine: Bool) -> Line {
        var line = mine ? Line(.mine,value) : (liveLine ?? Line(otherVoice,value))
        if mine {
            line.began = provisionalMine.flatMap { id in dialogue.lines.last { $0.id == id }?.began } ?? myBegan
            myBegan = nil
        }
        if let old = mine ? provisionalMine : provisionalOther {
            dialogue.reviseLast(old,with:line)
        } else { dialogue.append(line) }
        archiveSoon()
        if mine { provisionalMine = myAssembler.hasVolatile ? line.id : nil }
        else {
            liveLine = nil
            provisionalOther = assembler.hasVolatile ? line.id : nil
            if sideOpen && (pinnedTranslation == nil || timeline.contains(where:{ $0.id == pinnedTranslation && $0.members.contains(line.id) })) {
                glossDebounce?.cancel()
                glossDebounce = Task { [weak self] in
                    do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
                    self?.refreshGloss()
                }
            }
        }
        return line
    }
    private func commitRemainder() {
        if let rest = myAssembler.consume() { storeSpeech(rest,mine:true) }
        askGrown()
        guard let rest = assembler.consume() else { return }
        let line = storeSpeech(rest,mine:false)
        // Listening can break off right after a question. That question still gets its answer.
        if autoAnswer { respond(line.text,lineID:line.id) }
    }
    private func addressed(_ text:String) -> Bool { SpeechRules.addressed(engine.bare(text),names:names) }
    private func asks(_ sentence:String) -> Bool { addressed(sentence) || engine.invited(engine.bare(sentence),after:recentTurn) != nil }
    /// Final speech can contain several sentences in one callback. Keep
    /// programming prompts intact, including signatures and constraints.
    private func finishPassage(_ text:String) {
        earlyTimer?.cancel()
        defer {
            guesses = 0
            // Held questions are answered once I pause, and may still use it.
            if waiting.isEmpty, grown == nil { dropHeadStart() }
        }
        // They went on right after their question, so it is still the same one and gets one answer for all of it.
        if carried == nil, provisionalOther == nil, let last = asked(justBefore:text) {
            carried = last
            provisionalOther = last.id
        }
        if let carried {
            liveLine = Line(otherVoice,carried.text + carried.text.glue + text,time:carried.time,id:carried.id)
            let line = storeSpeech(text,mine:false)
            guard autoAnswer else { return }
            // Asked again once they pause, not after every sentence of an explanation. Until then the first answer stays.
            grown = line
            growing?.cancel()
            growing = Task {
                do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                askGrown()
            }
            return
        }
        askGrown()
        // "We'll get to that later." and "Take your time." are no part of the question before them.
        var after = [String]()
        if let line = liveLine, provisionalOther == nil, !assembler.hasVolatile, !taken(line) {
            let parts = text.sentences
            if parts.count > 1, (parts.count > 2 || text.count > 300 || parts.contains(where:asks) ||
                parts.dropFirst().contains(where:PromptBlock.changesSubject)),
               SpeechRules.classify(text,raw:text) != .coding,
               !(recentTurn?.suggestion.kind == .coding && SpeechRules.codeChange(text)) {
                // What they tell me first stays apart. Their question keeps everything that comes after it, such as a second question
                // or what they meant by it, and gets one answer.
                let from = Self.question(in:parts,asks:asks) { index in
                    // "Let's talk about your paper. What's the main idea?" asks for the idea.
                    !SpeechRules.isQuestion(parts[index]) && engine.named(in:parts[index]) != nil
                        && parts[(index + 1)...].contains { SpeechRules.isQuestion($0) && engine.named(in:$0) == nil }
                }
                for part in parts[..<from] { dialogue.append(Line(otherVoice,part,time:line.time)) }
                // With one microphone what follows the last question may be my answer.
                let asked = parts[from...], end = asked.dropFirst().lastIndex { source == .microphone ? asks($0) : !SpeechRules.filler($0) && !SpeechRules.putsOff($0) } ?? from
                after = Array(parts[(end + 1)...])
                liveLine = Line(otherVoice,parts[from...end].joined(separator:parts[from].glue),id:line.id)
            }
        }
        let line = storeSpeech(text,mine:false)
        for part in after { dialogue.append(Line(otherVoice,part)) }
        if autoAnswer { respond(line.text,lineID:line.id) }
    }
    private var grown: Line?, growing: Task<Void,Never>?
    private func askGrown() {
        growing?.cancel()
        guard let line = grown else { return }
        grown = nil
        defer { if waiting.isEmpty { dropHeadStart() } }
        // Once I am reading the first answer aloud, nothing takes its place.
        guard autoAnswer, !(history.contains { $0.lineID == line.id } && lastTheirs.map(spoke(since:)) == true) else { return }
        respond(line.text,lineID:line.id)
    }
    /// Where their question begins in what they have just said. A greeting only counts when nothing else is asked.
    static func question(in parts:[String],asks:(String) -> Bool,leads:(Int) -> Bool) -> Int {
        let asking = parts.indices.filter { asks(parts[$0]) && !leads($0) }
        return asking.first { !SpeechRules.courtesy(parts[$0]) && SpeechRules.smallAnswer(parts[$0]) == nil } ?? asking.first ?? parts.count - 1
    }
    /// How long they may pause and still be going on with the same question. Zero in tests that feed whole sentences at once.
    var breath = 2.5
    /// When their words last changed, and how long it had been quiet when they began this passage.
    private var lastTheirs: Date?, pause = Double.infinity
    /// Their question as it stood before they went on with it.
    private var carried: Line?
    /// The question they are still on, if these words follow it without a real break and I have not begun to answer.
    /// One microphone hears my answer as well, and that must not become a part of the question.
    private func asked(justBefore text:String) -> Line? {
        guard source != .microphone, pause < breath, let last = dialogue.lines.last, last.incoming, last.text.count + text.count < 1200 else { return nil }
        // I have had these words answered by themselves already.
        if let line = liveLine, line.id != last.id, taken(line) { return nil }
        let turn = history.first { $0.lineID == last.id }
        // "Why?" and "In Python?" are too little to ask the whole thing again. They are questions of their own.
        guard turn.map({ $0.automatic && !$0.confirmed && !spoke(since:$0.time) && $0.grew(to:last.text + last.text.glue + text) }) ?? (waiting.contains { $0.lineID == last.id } || asks(last.text)) else { return nil }
        let said = engine.bare(text)
        // "Okay.", "Take your time." and "Go on." add nothing to it, and "Moving on" leaves it behind.
        guard !said.isEmpty, !SpeechRules.filler(said), !SpeechRules.putsOff(text), !SpeechRules.wantsMore(said), !SpeechRules.unheard(said), !PromptBlock.changesSubject(text) else { return nil }
        return last
    }
    /// Its translation is pinned or it has an answer, so it has to stay the line it is.
    private func taken(_ line:Line) -> Bool {
        pinnedTranslation == line.id || history.contains { $0.lineID == line.id || $0.passageIDs.contains(line.id) }
    }
    private var myBegan: Date?
    func heardMine(_ value: String, start: Double, final: Bool) {
        guard busy, includeMe, source != .microphone else { return }
        guard let text = myAssembler.receive(engine.heard(value),start:start,final:final) else {
            if final && myAssembler.current.isEmpty { provisionalMine = nil }
            return
        }
        quiet?.cancel()
        myLiveText = text
        if myBegan == nil { myBegan = Date() }
        lastMine = Date()
        mineDebounce?.cancel()
        // Commit final speech before a reply can be added from the other channel.
        if final, let phrase = myAssembler.consume() {
            confirm(storeSpeech(phrase,mine:true))
            return
        }
        mineDebounce = Task {
            do { try await Task.sleep(for:.seconds(delay)) } catch { return }
            guard busy, let phrase = myAssembler.consume() else { return }
            confirm(storeSpeech(phrase,mine:true))
        }
    }
    func heard(_ value: String, start: Double, final: Bool) {
        guard busy else { return }
        guard let text = assembler.receive(engine.heard(value),start:start,final:final) else {
            if final && assembler.current.isEmpty { provisionalOther = nil; liveLine = nil }
            return
        }
        quiet?.cancel()
        if liveText.isEmpty { captureLog.notice("First English caption received") }
        if liveLine == nil, provisionalOther == nil {
            pause = lastTheirs.map { Date().timeIntervalSince($0) } ?? .infinity
            carried = nil
        }
        if text.normalized != liveText.normalized { lastTheirs = Date() }
        liveText = text
        adopt(text)
        let current = liveLine ?? provisionalOther.flatMap(incoming)
        let whole = carried.map { $0.text + $0.text.glue + text } ?? text
        liveLine = Line(otherVoice,whole,time:current?.time ?? Date(),id:current?.id ?? UUID())
        debounce?.cancel()
        growing?.cancel()
        if final && (addressed(text) || text.last.map { ".!?。！？".contains($0) } == true),
           let completed = assembler.consume() {
            finishPassage(completed)
            return
        }
        earlyTimer?.cancel()
        let asked = text.hasSuffix("?") || text.hasSuffix("？")
        earlyTimer = Task {
            do { try await Task.sleep(for:.milliseconds(asked ? 180 : 400)) } catch { return }
            prepareLive(text)
        }
        // Partial Apple transcripts can arrive in bursts over a second apart.
        // Don't answer an unfinished fragment during a gap between bursts.
        // A finalized question still bypasses this timer above.
        let pause = final || asked ? delay : max(delay,1.55)
        debounce = Task {
            do { try await Task.sleep(for:.seconds(pause)) } catch { return }
            guard busy else { return }
            // The recognizer may only have repeated what is finished already. A question that has grown is still waiting.
            guard let phrase = assembler.consume() else { askGrown(); return }
            finishPassage(phrase)
        }
    }
    /// Whether my microphone picked up anything after this moment.
    private func spoke(since start:Date) -> Bool { includeMe && source != .microphone && (lastMine.map { $0 > start } ?? false) }
    /// The same a second earlier, before the first words of mine have arrived.
    private func voiced(since start:Date) -> Bool { spoke(since:start) || includeMe && source != .microphone && loudness.spoke(since:start) }
    func heardLevel(_ value:Float) { loudness.add(value) }
    /// Whether I may have begun to read aloud what appeared then. When nobody listens to my voice, a moment is enough to assume so.
    private func begun(since start:Date) -> Bool {
        busy && includeMe && source != .microphone ? voiced(since:start) : Date().timeIntervalSince(start) >= Opening.readingTime
    }
    /// I hold the floor while my own speech is still arriving or paused only briefly.
    var speaking: Bool {
        guard busy, includeMe, source != .microphone, let lastMine else { return false }
        return Date().timeIntervalSince(lastMine) < max(1.2,delay+0.35)
    }
    /// I may talk for several minutes before the next question, and it can still be about the same project.
    /// When this conversation began and when listening last stopped, for the dial.
    @Published var startedAt: Date?
    private(set) var stoppedAt: Date?
    private var restarts = [Date]()
    /// Listening broke off and is coming back by itself. The prompt stays as it is, and stop still means stop.
    @Published private(set) var restarting = false
    /// Replaced in tests, which have no audio.
    lazy var resume: () -> Void = { [weak self] in self?.start(resuming:true) }
    private var resuming: Task<Void,Never>?
    private var activity: NSObjectProtocol?
    private var recentCutoff: Date { Date().addingTimeInterval(-12*60) }
    private var recentTurn: Turn? { conversation().first { $0.dialogueTime >= recentCutoff } }
    /// Questions and answers from the conversation itself, newest first.
    private func conversation() -> [Turn] {
        history.filter { !$0.isQA && !$0.joinedPassage && $0.contribution == nil }.sorted { $0.dialogueTime > $1.dialogueTime }
    }
    /// What a new question refers to. Normally the last recent topic. A question about the code can come after
    /// a long stretch of coding, or after an aside such as "Can you see my screen?".
    private func subject(of question:String,in turns:[Turn],since cutoff:Date) -> Turn? {
        let recent = turns.first { $0.dialogueTime >= cutoff }
        guard recent?.suggestion.kind != .coding else { return recent }
        // "What's the complexity?" means the code, however long ago I wrote it.
        let edit = SpeechRules.codeChange(question) || SpeechRules.spokenChange(question)
        let change = edit || SpeechRules.angle(question,after:.coding) == .cost
        if turns.first?.suggestion.kind == .coding { return change || SpeechRules.explainCode(question) ? turns.first : recent }
        guard change else { return recent }
        for turn in turns {
            if turn.suggestion.kind == .coding { return turn }
            // After "How does an index work?", the cost of the index is meant, not the code from before. "Can you hear me?" changes nothing.
            if !edit, turn.suggestion.kind == .technical, !SpeechRules.aboutTheCall(turn.question) { break }
            if SpeechRules.switchesTopic(turn.question) || ![.technical,.conversation].contains(turn.suggestion.kind) { break }
        }
        return recent
    }
    /// What was said before a question, when it can change what the question means. A remark of theirs is itself what was said.
    private func leadIn(to question:String,lineID:UUID,after prior:Turn?,remark:String?) -> LeadIn? {
        // What I said to a remark was no new subject, and neither is what came on screen for the beginning of a description.
        // "Let's talk about your internship" got my internship on screen, so that is what we are on.
        func isSubject(_ turn:Turn) -> Bool {
            turn.suggestion.angle != .remark && ([.coding,.design].contains(turn.suggestion.kind) || !Situation.leads(turn.question) || engine.invited(turn.question,after:nil) != nil)
        }
        let turns = conversation(), earlier = prior.flatMap { last in isSubject(last) ? last : turns.first { $0.dialogueTime < last.dialogueTime && isSubject($0) } }
        let answered = Set(turns.filter(isSubject).flatMap { [$0.lineID].compactMap { $0 } + $0.passageIDs })
        return engine.leadIn(to:question,said:dialogue.said(before:lineID,answered:answered) + [remark].compactMap { $0 },after:earlier)
    }
    // Decide what the other side's finished phrase means for me before answering.
    func respond(_ phrase: String,lineID:UUID? = nil) {
        let earlier = lineID.flatMap { id in history.first { $0.lineID == id } }
        if let earlier, !earlier.joinedPassage && !earlier.grew(to:phrase) { return }
        // "Thanks, Mirela." and "Mirela?" want nothing.
        let prior = recentTurn, again = lineID.flatMap { misheard(before:$0,phrase) }
        let said = engine.bare(source == .microphone ? wording(phrase,again:false) : phrase)
        guard !said.isEmpty else { return }
        // They did not hear me. My answer is still on screen, so I can say it once more.
        if prior != nil, SpeechRules.unheard(said) { return }
        if SpeechRules.agrees(phrase), let mine = lineID.flatMap({ id in dialogue.lines.prefix { $0.id != id }.last }), !mine.incoming { confirm(mine,agreed:true); return }
        // A detail said right after a waiting question belongs to that question.
        let topic = waiting.last { $0.cue != .more }?.phrase ?? prior?.thread
        let kind = waiting.last { $0.cue != .more }.map { SpeechRules.classify(Engine.canonical($0.phrase),raw:$0.phrase,prior:prior?.suggestion.kind) } ?? prior?.suggestion.kind
        var cue = SpeechRules.cue(said,names:names,prior:topic,kind:kind)
        if cue == .none, engine.invited(said,after:prior) != nil { cue = .question }
        if cue == .none, SpeechRules.spokenChange(said),
           subject(of:said,in:conversation(),since:recentCutoff)?.suggestion.kind == .coding { cue = .question }
        // "Also, each node has one gigabyte." adds to the question, and only its first word says so.
        if cue == .none, SpeechRules.cue(phrase,names:names,prior:topic,kind:kind) == .addendum { cue = .addendum }
        if cue == .none, let prior, prior.automatic, let lineID, Date().timeIntervalSince(prior.time) < 8,
           dialogue.lines.last(where:{ $0.incoming && $0.id != lineID })?.id == prior.lineID,
           SpeechRules.continuation(said) { cue = .addendum }
        // After "Sorry, could you repeat that?" everything but "Sure." is the question. If it was none the first time, it has to name something, as in "The testing."
        if let again, cue != .question, let question = SpeechRules.repeated(said), asked(again) || !said.contains(question) { cue = .question }
        if earlier?.joinedPassage == true && cue != .question { return }
        switch cue {
        case .none: offer(phrase,lineID:lineID); return
        case .backchannel: return
        // A friendly "go on" while I'm speaking is encouragement. A direct
        // request to explain more should still be answered when I pause.
        case .more where speaking && ["go on","keep going","continue","继续","继续说","接着说"].contains(said.normalized): return
        default: break
        }
        // Someone who cuts in wants to hear about it now. Anything else waits until I have finished my sentence,
        // and so does a word about a question that is waiting already.
        if speaking, again == nil, !waiting.isEmpty || !SpeechRules.cannotWait(phrase,cue:cue,after:kind) { hold(phrase,lineID:lineID,cue:cue); return }
        act(cue,phrase,prior:prior,lineID:lineID)
    }
    /// The line of theirs that I asked about right before this one, as in "Sorry, could you repeat that?"
    /// "Do you mean technically?" can also be answered with the next question. Then the line before has its answer already.
    private func misheard(before id:UUID,_ said:String) -> Line? {
        dialogue.asked(before:id) { mine,line in
            SpeechRules.asksBack(mine,about:line.text,asked:asked(line)) &&
                (SpeechRules.wantsItAgain(mine) || SpeechRules.denies(said) || !SpeechRules.isQuestion(said) || !answered(line) || SpeechRules.alike(said,line.text))
        }
    }
    private func answered(_ line:Line) -> Bool { history.contains { $0.lineID == line.id && ($0.confirmed || !$0.suggestion.generate || $0.completedMS != nil) } }
    private func asked(_ line:Line) -> Bool { history.contains { $0.lineID == line.id && $0.suggestion.angle != .remark } || asks(line.text) }
    /// Questions and answers before a line.
    private func turns(before line:Line) -> [Turn] {
        let earlier = Set(dialogue.lines.prefix { $0.id != line.id }.map(\.id))
        return conversation().filter { $0.lineID.map(earlier.contains) ?? ($0.dialogueTime < line.time) }
    }
    /// "The testing." asks for something once I have asked back, and "So you're asking how I tested it?" is mine when one microphone hears us both.
    private func wording(_ said:String,again:Bool) -> String {
        if source == .microphone, let check = SpeechRules.check(said), check.mine, !SpeechRules.aboutTheCall(said) { return check.question }
        return again && (!asks(said) || said.sentences.filter { !SpeechRules.filler($0) }.count == 1) ? SpeechRules.repeated(engine.bare(said)) ?? said : said
    }
    /// I have said their question back, which tells what they meant when it was heard wrongly.
    private func confirm(_ mine:Line,agreed:Bool = false) {
        guard autoAnswer, var check = SpeechRules.check(mine.text),
              let line = dialogue.asked(before:mine.id,{ said,line in said.split(separator:" ").count <= 12 || SpeechRules.asksBack(said,about:line.text,asked:true) }), mine.time.timeIntervalSince(line.time) < 120 else { return }
        if agreed { check.echo = false }
        // "Do you mean one for each product?" is my question about what they have told me.
        guard check.echo ? SpeechRules.alike(check.question,line.text) : check.mine || asked(line) else { return }
        ask(check.question,automatic:true,spoken:true,lineID:line.id,confirmed:check)
    }
    /// Whether what I said back brings something better than what is on screen for their line. Asking the model takes a clear
    /// "So you're asking …" with a word that was not in what was heard.
    private func improves(_ found:Suggestion,_ check:SpeechRules.Check,_ line:Line) -> Bool {
        let shown = history.first { $0.lineID == line.id }, new = Phrasing.roots(Engine.plain(check.question)).subtracting(Phrasing.roots(Engine.plain(line.text)))
        // All my words were in their line, so it was heard well.
        if let shown, new.isEmpty || shown.question == check.question { return false }
        if found.generate {
            guard !check.echo, shown?.suggestion.generate != false, new.contains(where:Phrasing.telling) || SpeechRules.alike(check.question,line.text) else { return false }
        } else if (shown ?? recentTurn)?.full.contains(found.text) == true { return false }
        if let shown { interrupt(shown.id) }
        return true
    }
    /// A statement asks for nothing, and yet it can be my turn. When nobody goes on, there is something to say.
    private func offer(_ phrase:String,lineID:UUID?) {
        quiet?.cancel()
        guard autoAnswer, setting == .interview, includeMe, source != .microphone, SpeechRules.leavesFloor(engine.bare(phrase)) else { return }
        quiet = Task { [weak self,silence] in
            do { try await Task.sleep(for:.seconds(silence)) } catch { return }
            guard let self, self.busy, self.waiting.isEmpty, !self.occupied else { return }
            self.askHeard(phrase,lineID:lineID,remark:true)
        }
    }
    /// The answer on screen is still needed: I am working through code, or I have not begun to say it and nobody has gone on
    /// to something else. "While you think about that, I'll get some water" must not push it away.
    private var occupied: Bool {
        guard let turn = recentTurn else { return false }
        let age = Date().timeIntervalSince(turn.time)
        if turn.suggestion.kind == .coding, age < 300 { return true }
        return age < 60 && !spoke(since:turn.time) && !Floor.taken(by:remarks(since:turn.time))
    }
    private func act(_ cue: SpeechRules.Cue, _ phrase: String, prior: Turn?,lineID:UUID?) {
        switch cue {
        case .more:
            guard let prior else { return }
            // Never drop the request: mark 长 and continue once the answer is ready, or leave it to me.
            if preparedOnly || isGenerating(prior.id) { invited.insert(prior.id) } else { goOn(prior.id) }
        case .question: askHeard(phrase,lineID:lineID)
        case .addendum:
            // "Assume it doesn't fit in memory" after a word about the cost changes the solution, not that word.
            let brief: (Turn) -> Bool = { $0.suggestion.angle?.brief == true }
            let whole = prior.map { $0.suggestion.kind == .coding && brief($0) } == true
                ? conversation().first { $0.dialogueTime >= recentCutoff && $0.suggestion.kind == .coding && !brief($0) } : nil
            askHeard(phrase,after:whole ?? prior,lineID:lineID)
        case .none, .backchannel: break
        }
    }
    private func hold(_ phrase: String,lineID:UUID?,cue:SpeechRules.Cue) {
        let last = waiting.indices.last
        if let lineID, let same = waiting.firstIndex(where:{ $0.lineID == lineID }) { waiting[same].phrase = phrase }
        else if cue == .addendum, let last, waiting[last].cue == .question { waiting[last].phrase += waiting[last].phrase.glue + phrase }
        else { waiting.append(Waiting(phrase:phrase,lineID:lineID,cue:cue)) }
        // I am still talking, so there is time to have the answer ready when I pause.
        if waiting.count == 1, waiting[0].cue == .question { prepare(waiting[0].phrase,lineID:waiting[0].lineID) }
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.busy, self.speaking {
                do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
            }
            guard let self, !Task.isCancelled, self.busy else { return }
            self.release()
        }
    }
    /// Answer what was held while I spoke, in the order it was asked.
    private func release() {
        let items = waiting
        waiting = []
        for item in items { act(item.cue,item.phrase,prior:recentTurn,lineID:item.lineID) }
        dropHeadStart()
    }
    private func finished(_ id: UUID, _ token: UUID, cancelled: Bool) {
        guard tokens[id] == token else { return }
        tokens[id] = nil
        jobs[id] = nil
        rewriting[id] = nil
        let mode = queued.removeValue(forKey:id)
        // An answer that failed or was stopped has nothing to shorten or continue.
        guard !cancelled, history.first(where:{ $0.id == id })?.completedMS != nil else { return }
        if mode == .longer { lengthen(id) } else if let mode { revise(id,mode) } else if !preparedOnly && invited.contains(id) { goOn(id) }
    }
    func answerLine(_ line:Line,correction:String? = nil) {
        guard let original = incoming(line.id) else { return }
        let held = waiting.first { $0.lineID == line.id }?.phrase
        waiting.removeAll { $0.lineID == line.id }
        if waiting.isEmpty { holdTask?.cancel() }
        // Whatever was being prepared for it is either used below or no longer needed.
        defer { if held != nil && waiting.isEmpty { dropHeadStart() } }
        if let text = correction?.trimmed, !text.isEmpty, text != original.text {
            // Preserve the original subtitles for translation and keep the revised
            // request with the same passage, even when editing during dictation.
            if let existing = history.first(where:{ $0.lineID == line.id }), existing.question == text {
                selected = existing
                return
            }
            let block = timeline.first { $0.id == line.id && $0.members.count > 1 }
            ask(text,spoken:true,lineID:original.id,passage:block)
        } else { askHeard(held ?? original.text,manual:true,lineID:original.id) }
    }
    func answerLatest() {
        if let last = lastIncoming { answerLine(last) }
    }
    private func askHeard(_ phrase: String, manual: Bool = false, after prior: Turn? = nil,lineID:UUID? = nil,remark:Bool = false) {
        guard !phrase.isEmpty else { return }
        if let lineID, let existing = history.first(where: { $0.lineID == lineID }) {
            if manual, !(existing.automatic && !existing.confirmed && existing.grew(to:phrase)) { reopen(existing); return }
            guard existing.joinedPassage || existing.grew(to:phrase) else { return }
            interrupt(existing.id)
        }
        if !manual, let last = lastSpoken, last.0 == phrase.normalized, Date().timeIntervalSince(last.1) < 5 { return }
        lastSpoken = (phrase.normalized,Date())
        // Said again in fewer words, it is answered by what is on screen.
        if !manual, !remark, prior == nil, let shown = recentTurn, shown.lineID != lineID, dialogue.staysWith(shown.question,from:shown.lineID,to:lineID), shown.suggestion.angle == nil, !shown.unfinished,
           SpeechRules.shortens(engine.bare(phrase),shown.question) { return }
        ask(phrase,automatic:!manual,spoken:true,following:prior,lineID:lineID,remark:remark)
    }
}
