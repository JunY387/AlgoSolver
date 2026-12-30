import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalized: String {
        lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
            // The recognizer adds and drops marks between Chinese words. That does not make it another sentence.
            .replacingOccurrences(of:#"(?<=\p{Han}) (?=\p{Han})"#,with:"",options:.regularExpression)
    }
    /// What stands between two sentences: nothing in Chinese, a space elsewhere.
    var glue: String { last.map { $0.isHan || "，。！？；：、」”）".contains($0) } == true ? "" : " " }
    func clipped(_ limit: Int) -> String { count > limit ? String(prefix(limit)) + "…" : self }
    // Preserve the last correction or test case when a pasted problem exceeds the prompt budget.
    func keepingEnds(_ limit: Int) -> String {
        let marker = "\n… [middle omitted] …\n"
        guard count > limit, limit > marker.count else { return self }
        let available = limit - marker.count
        return String(prefix(available / 2)) + marker + String(suffix(available - available / 2))
    }
    var sentences: [String] {
        var parts = [String]()
        enumerateSubstrings(in:startIndex..<endIndex,options:.bySentences) { sub,_,_,_ in
            if let s = sub?.trimmed, !s.isEmpty { parts.append(s) }
        }
        return parts
    }
    /// The first two sentences of the prose before any code, or nil when there is no prose.
    var shortVersion: String? {
        let parts = (components(separatedBy:"```").first ?? self).trimmed.sentences
        return parts.isEmpty ? nil : parts.prefix(2).joined(separator:parts[0].glue)
    }
}

extension Character {
    var isHan: Bool { unicodeScalars.contains { (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) } }
}

/// Something to say in a discussion, a recap for me and a question to ask next.
struct Interjection: Equatable, Codable {
    var say: String
    var recap = ""
    var ask = ""
}

/// Shown in both apps and in the documents.
let practiceOnly = "仅供模拟面试，不用于真实面试"
/// Stands above words that were written for a question that only comes close to this one, so I see it before I begin to read.
let onlyClose = "相近的一篇，看一眼再说"
