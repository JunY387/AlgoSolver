import AppKit
import PDFKit
import UniformTypeIdentifiers

struct Library {
    let file: URL
    init(at file: URL? = nil) {
        self.file = file ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("RelayInterview/library.json")
    }
    func load() throws -> [Record] {
        guard FileManager.default.fileExists(atPath:file.path) else { return [] }
        return try JSONDecoder().decode([Record].self,from:Data(contentsOf:file))
    }
    func save(_ items: [Record]) throws {
        let manager = FileManager.default
        try manager.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(items).write(to:file,options:.atomic)
        try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    @MainActor static func readDocuments() throws -> (records:[Record],plans:[UUID:[InterviewQuestion]]) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText,.pdf,.json,UTType(filenameExtension:"md")!,UTType(filenameExtension:"docx")!]
        panel.allowsMultipleSelection = true
        panel.prompt = "导入并预览"
        guard panel.runModal() == .OK else { return ([],[:]) }
        var plans = [UUID:[InterviewQuestion]]()
        let records = try panel.urls.flatMap { url -> [Record] in
            if url.pathExtension.lowercased() == "json" {
                let data = try Data(contentsOf:url)
                plans.merge(self.plans(in:data)) { old,_ in old }
                return try unpack(data)
            }
            let title = url.deletingPathExtension().lastPathComponent
            let hint = title.lowercased()
            let type:RecordType = ["岗位","job description","职位","jd-"].contains(where:hint.contains) ? .target :
                (["简历","resume","profile","背景","cv"].contains(where:hint.contains) ? .profile : .story)
            return [try read(url,type:type)]
        }
        return (records,plans)
    }
    static func read(_ url:URL,type:RecordType) throws -> Record {
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) <= 20_000_000 else {
            throw AudioProblem("文件较大，请分成 20 MB 以内的文档。")
        }
        let body: String
        switch url.pathExtension.lowercased() {
        case "pdf": body = PDFDocument(url:url)?.string ?? ""
        case "docx": body = try NSAttributedString(url:url,options:[.documentType:NSAttributedString.DocumentType.officeOpenXML],documentAttributes:nil).string
        default: body = try String(contentsOf:url,encoding:.utf8)
        }
        guard !body.trimmed.isEmpty else { throw AudioProblem("没有可提取的文字。扫描件请先转为文本。") }
        return Record(type:type,title:url.deletingPathExtension().lastPathComponent,body:body.trimmed)
    }
    private struct Package: Codable {
        var version: Int
        var records: [Record]
        /// Question lists by interview. Packages from before 0.7 have none.
        var plans: [UUID:[InterviewQuestion]]?
    }
    static func pack(_ records:[Record],plans:[UUID:[InterviewQuestion]] = [:]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return try encoder.encode(Package(version:1,records:records,plans:plans.isEmpty ? nil : plans))
    }
    static func plans(in data:Data) -> [UUID:[InterviewQuestion]] { (try? JSONDecoder().decode(Package.self,from:data))?.plans ?? [:] }
    static func unpack(_ data:Data) throws -> [Record] {
        let decoder = JSONDecoder()
        let records:[Record]
        if let package = try? decoder.decode(Package.self,from:data), package.version == 1 { records = package.records }
        else if let legacy = try? decoder.decode([Record].self,from:data) { records = legacy }
        else { throw AudioProblem("无法读取该资料包。请选择 Relay 导出的 JSON 或版本 1 资料包。") }
        guard !records.isEmpty, records.allSatisfy({ !$0.title.trimmed.isEmpty && !$0.body.trimmed.isEmpty }) else {
            throw AudioProblem("资料包中没有有效条目，或有标题和正文为空的记录。")
        }
        return records
    }
    @MainActor static func export(_ items:[Record],plans:[UUID:[InterviewQuestion]]) throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Relay-个人资料库.json"
        panel.message = "包含个人资料、问答、待核实稿和面试问题清单。文件未加密，不含 API Key 或会议记录。"
        if panel.runModal() == .OK, let url = panel.url {
            try pack(items,plans:plans).write(to:url,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        }
    }
}

struct LibraryMerge: Identifiable {
    let id = UUID()
    var added = [Record]()
    var duplicates = 0
    var conflicts = [String]()
    var plans = [UUID:[InterviewQuestion]]()
    /// Two interviews may each have their own answer to the same question.
    static func topics(_ record:Record,in interviews:Set<UUID> = []) -> Set<String> {
        let questions = record.type == .pair ? [record.title] + record.tags.components(separatedBy:CharacterSet(charactersIn:"|\n")) : [record.title]
        return Set(questions.map(Engine.canonical).filter { !$0.isEmpty }.map { record.type.rawValue+"|"+$0+owner(record,in:interviews) })
    }
    private static func owner(_ record:Record,in interviews:Set<UUID>) -> String {
        record.draftSource.flatMap { interviews.contains($0) ? "|" + $0.uuidString : nil } ?? ""
    }
    init(existing:[Record],incoming:[Record],plans:[UUID:[InterviewQuestion]] = [:]) {
        self.plans = plans
        let interviews = Set((existing + incoming).filter { $0.type == .target }.map(\.id))
        func content(_ item:Record) -> String {
            item.type.rawValue+"\n"+item.title.normalized+"\n"+item.body.trimmed+"\n"+item.tags+"\n"+(item.approved ?? "")+Self.owner(item,in:interviews)
        }
        var ids = Set(existing.map(\.id))
        var seen = Set(existing.flatMap { Self.topics($0,in:interviews) })
        var contents = Set(existing.map(content))
        for var item in incoming {
            let body = content(item)
            let keys = Self.topics(item,in:interviews)
            if contents.contains(body) { duplicates += 1; continue }
            if ids.contains(item.id) || !keys.isDisjoint(with:seen) {
                conflicts.append(item.title); continue
            }
            if item.needsReview == true { item.active = false }
            ids.insert(item.id); seen.formUnion(keys); contents.insert(body)
            added.append(item)
        }
    }
}
