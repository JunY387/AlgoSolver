import Foundation

/// The sentence shown while the model is still thinking. Once I may have begun to say it, the answer
/// continues after it instead of taking it off the screen.
enum Opening {
    /// Long enough to have started reading aloud.
    static let readingTime = 1.2
    /// A sentence I can say as it stands: no placeholders, no code, no Chinese status text.
    static func usable(_ text:String) -> Bool {
        let text = text.trimmed
        if Mandarin.openers.contains(text) { return true }
        return text.first?.isASCII == true && !text.contains("[") && !text.contains("```") && (1...2).contains(text.sentences.count)
    }
    static func kept(_ text:String,waited:Double,speaking:Bool) -> Bool {
        usable(text) && (speaking || waited >= readingTime)
    }
    static func joined(_ opening:String,_ answer:String) -> String {
        guard !opening.isEmpty else { return answer }
        let rest = remainder(of:answer,after:opening)
        guard !rest.isEmpty else { return opening }
        return opening + (rest.hasPrefix("```") ? "\n\n" : rest.hasPrefix("- ") ? "\n" : opening.glue) + rest
    }
    /// Models sometimes repeat the sentence they were asked to continue from. While the repeat is still arriving nothing is added.
    private static func remainder(of answer:String,after opening:String) -> String {
        if Mandarin.spoken(opening) { return chinese(answer,after:opening) }
        let said = opening.normalized, text = answer.normalized
        if said.hasPrefix(text) { return "" }
        guard text.hasPrefix(said + " ") else { return answer }
        let wanted = said.split(separator:" ").count
        var words = 0, inside = false
        for index in answer.indices {
            let part = answer[index].isLetter || answer[index].isNumber
            if part && !inside { words += 1 }
            // Only the punctuation that closes the repeat goes. A code fence after it stays.
            if !part && inside && words == wanted { return String(answer[index...].drop { $0.isWhitespace || ".,;:!?…—–\"'”’)".contains($0) }) }
            inside = part
        }
        return ""
    }
}

extension Opening {
    /// The same without spaces between the words: letter by letter, whatever marks stand between them.
    private static func chinese(_ answer:String,after opening:String) -> String {
        var said = opening.filter { $0.isLetter || $0.isNumber }[...]
        var index = answer.startIndex
        while index < answer.endIndex, let next = said.first {
            if answer[index].isLetter || answer[index].isNumber {
                guard next == answer[index] else { return answer }
                said = said.dropFirst()
            }
            index = answer.index(after:index)
        }
        // The repeat may still be arriving.
        guard said.isEmpty else { return answer.contains(where:\.isLetter) ? "" : answer }
        // Only the punctuation that closes the repeat goes. A code fence after it stays.
        return String(answer[index...].drop { $0.isWhitespace || "，。！？；：、.,;:!?…”’）)".contains($0) })
    }
}

extension String {
    /// Everything up to the last finished sentence, so a cut-off answer never ends in half a thought.
    var finishedSentences: String {
        let parts = sentences
        guard let last = parts.last, let end = last.last, !".!?”\"。！？」".contains(end) else { return trimmed }
        // Cut where the unfinished sentence begins, so bullets stay on lines of their own.
        guard parts.count > 1, let cut = range(of:last,options:.backwards) else { return "" }
        let rest = String(self[..<cut.lowerBound]).trimmed
        return rest.hasSuffix("\n-") ? String(rest.dropLast(2)).trimmed : rest
    }
    /// A few words that broke off. Nobody can say half a sentence, so they do not count as an answer.
    var stub: Bool { components(separatedBy:"```").count < 3 && finishedSentences.isEmpty }
    /// Broken off where it is of no use yet: a few words, or in the middle of a block of code.
    var brokenOff: Bool { stub || components(separatedBy:"```").count.isMultiple(of:2) }
    /// Leaves out the sentences that fail a check and keeps the rest, so one bad sentence costs only itself.
    func leavingOut(_ fails:(String) -> Bool) -> String {
        guard fails(self) else { return self }
        // Line by line, so bullets and paragraphs keep their places.
        var rows = [String]()
        for row in components(separatedBy:"\n") {
            if row.trimmed.isEmpty { if rows.last?.isEmpty == false { rows.append("") }; continue }
            let kept = row.sentences.filter { !fails($0) }
            if !kept.isEmpty, kept != ["-"] { rows.append(kept.joined(separator:kept[0].glue)) }
        }
        return rows.joined(separator:"\n").trimmed
    }
    /// While text is still arriving, "35" may show up as "3" first. The number waits until it is complete.
    var withoutOpenNumber: String {
        // Chinese has no spaces, so only the digits at the end can still grow.
        if Mandarin.spoken(self) { return replacingOccurrences(of:#"\d[\d,.]*$"#,with:"",options:.regularExpression) }
        guard let last = split(separator:" ",omittingEmptySubsequences:false).last, last.contains(where:\.isNumber), last.last?.isWhitespace == false else { return self }
        return String(dropLast(last.count)).trimmed
    }
}

enum Floor {
    /// The other side is clearly talking again, so I am no longer reading this answer aloud.
    /// A short remark such as "Right, makes sense" is not enough.
    static func taken(by remarks:[String]) -> Bool {
        remarks.filter { !SpeechRules.backchannel($0) }.reduce(0) { $0 + (Mandarin.spoken($1) ? Mandarin.length($1) : $1.normalized.split(separator:" ").count) } >= 20
    }
}

extension Coverage {
    /// The sentence to say next: the first one after everything said so far. Skipped sentences stay behind.
    static func next(after said:Set<Int>,of count:Int) -> Int? {
        guard let last = said.max(), last + 1 < count else { return nil }
        return last + 1
    }
    /// How much of the text comes before the sentence I am on.
    static func share(_ sentences:[String],said:Set<Int>) -> Double {
        let total = sentences.reduce(0) { $0 + $1.count }
        guard total > 0, let last = said.max() else { return 0 }
        return Double(sentences.prefix(last + 1).reduce(0) { $0 + $1.count }) / Double(total)
    }
}

