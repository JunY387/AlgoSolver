import Foundation

/// One conversation as it is kept for looking back: who said what, how far in, and what Relay suggested.
struct Meeting: Codable, Identifiable, Equatable {
    struct Entry: Codable, Equatable {
        /// Seconds since listening began.
        var at: Int
        var who: String
        var text: String
        var answer: String?
        var clock: String { Meeting.clock(at) }
    }
    var id = UUID()
    var began: Date
    var seconds: Int
    var source: String
    var entries: [Entry]

    var answered: Int { entries.filter { $0.answer != nil }.count }
    var minutes: String { seconds < 60 ? "\(seconds) 秒" : "\(Int((Double(seconds)/60).rounded())) 分钟" }
    static func clock(_ seconds:Int) -> String {
        let s = max(0,seconds)
        return s < 3600 ? String(format:"%02d:%02d",s/60,s%60) : String(format:"%d:%02d:%02d",s/3600,s/60%60,s%60)
    }

    /// Short pieces of one person's speech become a paragraph. An answer always ends one, so it stays under its question.
    static func entries(lines:[Line],turns:[Turn],since began:Date) -> [Entry] {
        // Practice from before the meeting is not part of it. What I ask after it is, because starting over clears that too.
        let from = began.addingTimeInterval(-1)
        func start(_ line:Line) -> Date { line.began ?? line.time }
        // When two people talk at once, the one who started first comes first.
        let lines = lines.filter { start($0) >= from }.enumerated()
            .sorted { (start($0.element),$0.offset) < (start($1.element),$1.offset) }.map(\.element), known = Set(lines.map(\.id))
        var attached = [UUID:Turn](), alone = [Turn]()
        for turn in turns where turn.time >= from {
            // A question I typed is also a line, without a link to its answer.
            let typed = turn.lineID == nil && !turn.isQA ? lines.last {
                ($0.voice == .input || $0.voice == .screen) && $0.text == turn.question.trimmed && $0.time <= turn.time.addingTimeInterval(1)
            }?.id : nil
            if let key = turn.lineID ?? turn.passageIDs.last ?? typed, known.contains(key) {
                if attached[key].map({ better(turn,than:$0) }) ?? true { attached[key] = turn }
            } else { alone.append(turn) }
        }
        alone.sort { $0.time < $1.time }
        var rows = [Entry](), last: Line?
        func at(_ time:Date) -> Int { max(0,Int(time.timeIntervalSince(began))) }
        func addAlone(before time:Date) {
            while let turn = alone.first, turn.time < time {
                alone.removeFirst()
                rows.append(Entry(at:at(turn.time),who:turn.isQA ? "问答" : turn.contribution != nil ? "接话" : "输入",text:turn.question,answer:shown(turn)))
                last = nil
            }
        }
        for line in lines {
            addAlone(before:start(line))
            let answer = attached[line.id].flatMap(shown)
            if let previous = last, previous.voice == line.voice, start(line).timeIntervalSince(start(previous)) < 15,
               let row = rows.last, row.answer == nil, row.text.count + line.text.count < 600 {
                rows[rows.count-1].text += rows[rows.count-1].text.glue + line.text
                rows[rows.count-1].answer = answer
            } else { rows.append(Entry(at:at(start(line)),who:line.voice.rawValue,text:line.text,answer:answer)) }
            last = line
        }
        addAlone(before:.distantFuture)
        return rows
    }
    /// The newest answer counts, unless it broke off and an earlier one is whole.
    private static func better(_ turn:Turn,than other:Turn) -> Bool {
        // A prepared answer is whole from the start, a stand-in after a failure is not.
        func whole(_ turn:Turn) -> Bool { turn.completedMS != nil || (!turn.suggestion.generate && turn.issue == nil) }
        return whole(turn) == whole(other) ? turn.time > other.time : whole(turn)
    }
    private static func shown(_ turn:Turn) -> String? {
        // Until the first word arrives these hold a status, not an answer.
        if turn.latency == nil && (turn.isQA || turn.joinedPassage) { return nil }
        let text = turn.contribution.map { [$0.say,$0.ask].filter { !$0.isEmpty }.joined(separator:"\n") } ?? turn.full
        return text.trimmed.isEmpty ? nil : text.trimmed
    }

    /// Plain Markdown, readable in any notes app.
    func markdown(answers:Bool = true) -> String {
        let day = began.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier:"zh_CN")))
        let body = entries.map { row in
            let said = "**\(row.clock) \(row.who)**　\(row.text)"
            guard answers, let answer = row.answer else { return said }
            return said + "\n\n" + ("Relay：" + answer).components(separatedBy:"\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator:"\n")
        }
        return "# \(day) · \(minutes)\n\n" + body.joined(separator:"\n\n") + "\n"
    }
}

/// One file per meeting beside library.json, readable only by me.
struct MeetingStore {
    let folder: URL
    init(beside library:URL) { folder = library.deletingLastPathComponent().appendingPathComponent("meetings") }
    private func file(_ id:UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
    /// Newest first. A file that cannot be read is counted and left alone, so it never hides the others.
    func load() throws -> (meetings:[Meeting],unreadable:Int) {
        guard FileManager.default.fileExists(atPath:folder.path) else { return ([],0) }
        let files = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter { $0.pathExtension == "json" }
        let found = files.compactMap { try? JSONDecoder().decode(Meeting.self,from:Data(contentsOf:$0)) }
        return (found.sorted { $0.began > $1.began },files.count - found.count)
    }
    func save(_ meeting:Meeting) throws {
        let manager = FileManager.default
        try manager.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(meeting).write(to:file(meeting.id),options:.atomic)
        try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:file(meeting.id).path)
    }
    /// To the Trash, where it can still be put back.
    func discard(_ id:UUID) throws {
        guard FileManager.default.fileExists(atPath:file(id).path) else { return }
        try FileManager.default.trashItem(at:file(id),resultingItemURL:nil)
    }
}
