import Foundation

/// Two recognizers hear the same speech, one for English and one for Chinese. This puts together what was really said.
///
/// The Chinese one writes Chinese words and also the English words between them. When somebody speaks only English it
/// writes Latin letters, badly spelled, and that tells the languages apart. The English one is sure of itself only when
/// it hears English. Words have times once a result is final, not before.
struct Blend {
    struct Word { var text: String, start: Double, end: Double, sure: Double }
    struct Piece { var tongue: Tongue, text: String, words: [Word] = [], end: Double, final: Bool }
    struct Heard: Equatable { var text: String, start: Double, final: Bool }

    private var chinese = "", english = ""
    /// How much of the unfinished results has been passed on already: letters in Chinese, words in English.
    private var usedChinese = 0, usedEnglish = 0
    /// Everything before this moment has been passed on.
    private var done = -Double.infinity
    private var doneChinese = false
    /// The English recognizer has finished something that was Chinese, and the Chinese result is not final yet.
    private var owed = false
    private var serial = 0.0, live = "", changed = 0.0

    mutating func hear(_ piece:Piece) -> [Heard] {
        var result = [Heard]()
        if !piece.final {
            // A long pause without a final result. What came before it is a passage of its own.
            if Mandarin.han(live) > 0, piece.end - changed > 1.6, piece.text.count > (piece.tongue == .chinese ? chinese : english).count {
                let text = live, end = changed, wasChinese = Mandarin.han(text) > 0
                usedChinese = chinese.count; usedEnglish = Self.count(english)
                result += finish(text,end:end,chinese:wasChinese)
            }
            if piece.tongue == .chinese { chinese = piece.text } else { english = piece.text }
            let text = compose()
            guard !text.isEmpty, text != live else { return result }
            live = text; changed = piece.end
            return result + [Heard(text:text,start:serial,final:false)]
        }
        let words = piece.words.filter { ($0.start + $0.end) / 2 > done }
        if piece.tongue == .english {
            let open = openChinese, letters = Mandarin.han(open)
            // After Chinese has been passed on, the English recognizer can still deliver what it made of that.
            let stray = doneChinese && open.isEmpty
            let kept = Self.sentences(words).filter { sentence in
                let sure = sentence.reduce(0) { $0 + $1.sure } / Double(sentence.count)
                return sure >= 0.7 || letters == 0 && !stray
            }
            english = ""; usedEnglish = 0
            if letters > 0, kept.count < Self.sentences(words).count { owed = true }
            guard let last = kept.last?.last else { return result }
            let said = kept.joined().map(\.text).joined().trimmed
            let (before,tail) = Self.split(open)
            // Chinese right before it that is still unfinished. A stray sign or two in English speech is a mistake.
            // "你的简历上写了 machine learning pipeline, can you ...": the first of those words belong to the Chinese.
            let behind = tail.split(separator:" ").dropLast(Self.count(said)).map { $0 + " " }.joined()
            let lead = owed && Mandarin.spoken(before) && Mandarin.han(before) > 1 ? before.trimmed + " " + behind : ""
            // The Chinese result goes on after these English words when somebody has changed the language.
            usedChinese = Self.latinEnd(chinese,from:usedChinese + before.count)
            result += finish(lead + said,end:last.end,chinese:false)
        } else {
            chinese = ""; usedChinese = 0
            let all = words.map(\.text).joined()
            let whole = owed && english.isEmpty, (head,_) = whole ? (all,"") : Self.split(all)
            guard Mandarin.han(head) > 0, Self.chinese(head) else { return result }
            var length = 0, end = done
            for word in words where length < head.count { length += word.text.count; end = word.end }
            usedEnglish = owed ? 0 : Self.split(all).1.isEmpty ? Self.count(english) : max(0,Self.count(english) - Self.count(Self.split(all).1))
            result += finish(head.trimmed,end:end,chinese:true)
        }
        return result
    }

    private mutating func finish(_ text:String,end:Double,chinese:Bool) -> [Heard] {
        done = max(done,end); doneChinese = chinese; owed = false; live = ""
        defer { serial += 1 }
        return [Heard(text:text,start:serial,final:true)]
    }
    private var openChinese: String { String(chinese.dropFirst(usedChinese)).trimmed }
    private var openEnglish: String { english.split(separator:" ").dropFirst(usedEnglish).joined(separator:" ") }
    private func compose() -> String {
        let open = openChinese
        guard !open.isEmpty else { return "" }
        if Mandarin.han(open) > 0, !open.contains(where:{ $0.isASCII && $0.isLetter }) { return open }
        let (head,tail) = Self.split(open)
        guard Mandarin.han(head) > 1, Self.chinese(head) else { return openEnglish }
        guard !tail.isEmpty else { return open }
        let ending = owed ? english.trimmed : ""
        return head.trimmed + " " + (ending.isEmpty ? tail.trimmed : ending)
    }

    // MARK: Where one language ends
    /// Chinese can have more English terms in it than Chinese words: "你用 Docker, Kubernetes, Terraform 做 deployment 吗？"
    static func chinese(_ text:String) -> Bool {
        let han = Mandarin.han(text)
        return Mandarin.spoken(text) || han > 1 && han * 3 >= text.split(whereSeparator:{ !($0.isASCII && $0.isLetter) }).count
    }
    private static func count(_ text:String) -> Int { text.split(separator:" ").count }
    /// Chinese with the English words in it, and the English sentence behind it. Up to three words are only a name or a term.
    static func split(_ text:String) -> (String,String) {
        guard let last = text.lastIndex(where:{ $0.isHan }) else { return ("",text) }
        let next = text.index(after:last), tail = String(text[next...])
        guard tail.split(whereSeparator:{ !($0.isASCII && ($0.isLetter || $0 == "'")) }).count > 3 else { return (text,"") }
        return (String(text[..<next]),tail)
    }
    private static func latinEnd(_ text:String,from start:Int) -> Int {
        var end = min(start,text.count)
        for sign in text.dropFirst(end) { if sign.isHan { break }; end += 1 }
        return end
    }
    private static func sentences(_ words:[Word]) -> [[Word]] {
        var result = [[Word]](), open = [Word]()
        for word in words {
            open.append(word)
            if let sign = word.text.trimmed.last, ".?!".contains(sign) { result.append(open); open = [] }
        }
        return open.isEmpty ? result : result + [open]
    }
}

/// What to listen for. By itself it hears both languages and answers in the one they speak.
enum Listening: String, CaseIterable {
    case automatic = "自动", english = "英文", chinese = "中文"
    var tongues: [Tongue] { self == .automatic ? [.english,.chinese] : [self == .english ? .english : .chinese] }
    var name: String { self == .automatic ? "中英文" : rawValue }
    var help: String { self == .automatic ? "中文英文都听，对方说哪种就用哪种回答" : "只听\(rawValue)，用\(rawValue)回答" }
    var next: Listening { self == .automatic ? .english : self == .english ? .chinese : .automatic }
    static var stored: Listening {
        get { Listening(rawValue:UserDefaults.standard.string(forKey:"listening") ?? "") ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue,forKey:"listening") }
    }
    /// The language somebody has just spoken. An "OK" between Chinese sentences changes nothing.
    static func spoken(_ text:String) -> Tongue? {
        if Mandarin.han(text) > 1, Blend.chinese(text) { return .chinese }
        return Mandarin.han(text) == 0 && text.split(separator:" ").count > 2 ? .english : nil
    }
}
