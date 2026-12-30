import SwiftUI

/// One fenced block. It names its language and sets comments and keywords apart, so it reads as code at a glance.
struct CodeBlock: View {
    let language: String
    let code: String
    let size: Double
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Label(CodeStyle.name(language),systemImage:"chevron.left.forwardslash.chevron.right")
                .labelStyle(.titleAndIcon).font(.system(size:max(11,size*0.68),weight:.semibold)).foregroundStyle(Color.dusk)
                .padding(.horizontal,14).padding(.top,9)
            // Nobody can scroll sideways while talking. A narrow screen gets smaller type first, then broken lines.
            ViewThatFits(in:.horizontal) {
                text(size)
                text(size*0.88)
                text(size*0.78)
                text(size*0.78,columns:48)
                text(size*0.78,columns:42)
                text(size*0.78,columns:36)
                text(size*0.78,columns:30)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).background(Color.rail,in:RoundedRectangle(cornerRadius:10))
    }
    private func text(_ size:Double,columns:Int? = nil) -> some View {
        Text(CodeStyle.marked(code.replacingOccurrences(of:"\t",with:"    "),columns:columns))
            .font(.system(size:size,design:.monospaced)).lineSpacing(4)
            .padding(.horizontal,14).padding(.top,7).padding(.bottom,13).fixedSize()
    }
}

enum CodeStyle {
    enum Part: Equatable { case plain, word, text, note }
    /// What stands between two fences. The first line names the language, unless it is code itself.
    static func split(_ section: String) -> (language: String,code: String) {
        let lines = section.components(separatedBy:"\n"), label = lines.first?.trimmed ?? ""
        guard lines.count > 1, !label.contains(" ") else { return ("",section.trimmingCharacters(in:.newlines)) }
        return (label,lines.dropFirst().joined(separator:"\n").trimmingCharacters(in:.newlines))
    }
    static func name(_ language: String) -> String {
        let known = ["py":"Python","python":"Python","python3":"Python","sql":"SQL","js":"JavaScript","javascript":"JavaScript","ts":"TypeScript","typescript":"TypeScript",
                     "cpp":"C++","c++":"C++","cs":"C#","csharp":"C#","go":"Go","golang":"Go","sh":"Shell","bash":"Shell","html":"HTML","css":"CSS","json":"JSON","yaml":"YAML"]
        return language.isEmpty ? "代码" : known[language.lowercased()] ?? language.capitalized
    }
    private static let words = Set("""
        def class return if elif else for while in not and or is None True False import from as with try except finally raise yield lambda pass break continue async await global nonlocal del assert
        func let var guard switch case default struct enum extension protocol public private static self nil true false init throws throw do catch where
        function const new this typeof undefined null extends implements interface type package go defer chan map range int float double bool boolean char void string long short unsigned final
        select insert update delete into values set join left right inner outer on group by order having limit distinct create table index primary key references count sum avg min max using between like union all exists
        SELECT INSERT UPDATE DELETE INTO VALUES SET JOIN LEFT RIGHT INNER OUTER ON FROM WHERE GROUP BY ORDER HAVING LIMIT DISTINCT AS AND OR NOT NULL IS IN CREATE TABLE INDEX PRIMARY KEY REFERENCES COUNT SUM AVG MIN MAX USING BETWEEN LIKE UNION ALL EXISTS WITH CASE WHEN THEN ELSE END ASC DESC
        """.split(whereSeparator:\.isWhitespace).map(String.init))
    /// Splits code into keywords, strings, comments and the rest. Nothing is dropped, so the parts always add up to the code.
    static func parts(_ code: String) -> [(Part,Substring)] {
        var result: [(Part,Substring)] = []
        func add(_ part: Part,_ range: Range<String.Index>) {
            guard !range.isEmpty else { return }
            if let last = result.last, last.0 == part, last.1.endIndex == range.lowerBound { result[result.count-1].1 = code[last.1.startIndex..<range.upperBound] }
            else { result.append((part,code[range])) }
        }
        var i = code.startIndex
        while i < code.endIndex {
            let c = code[i], rest = code[i...]
            if c == "#" || rest.hasPrefix("//") || rest.hasPrefix("-- ") {
                // "a // b" is a division in Python.
                let end = rest.firstIndex(of:"\n") ?? code.endIndex
                if rest.hasPrefix("//"), let before = code[..<i].last(where:{ $0 != " " }), before.isLetter || before.isNumber || before == ")" || before == "]" {
                    let after = code.index(i,offsetBy:2)
                    add(.plain,i..<after); i = after
                    continue
                }
                add(.note,i..<end); i = end
            } else if c == "\"" || c == "'" {
                let fence = rest.hasPrefix(String(repeating:c,count:3)) ? 3 : 1
                var j = code.index(i,offsetBy:fence)
                let close = String(repeating:c,count:fence)
                while j < code.endIndex, !code[j...].hasPrefix(close), fence == 3 || code[j] != "\n" {
                    j = code.index(after:j)
                    if code[code.index(before:j)] == "\\", j < code.endIndex { j = code.index(after:j) }
                }
                if j < code.endIndex, code[j...].hasPrefix(close) { j = code.index(j,offsetBy:fence) }
                add(.text,i..<j); i = j
            } else if c.isLetter || c == "_" {
                let end = rest.firstIndex { !$0.isLetter && !$0.isNumber && $0 != "_" } ?? code.endIndex
                add(words.contains(String(code[i..<end])) ? .word : .plain,i..<end); i = end
            } else {
                let next = code.index(after:i)
                add(.plain,i..<next); i = next
            }
        }
        return result
    }
    /// Where lines that are too long go on in the next row, and how far in. The code itself stays as it is.
    static func breaks(_ code: String,columns: Int) -> [(at:String.Index,indent:Int)] {
        func width(_ c: Character) -> Int { (c.unicodeScalars.first?.value ?? 0) >= 0x2E80 ? 2 : 1 }
        var found = [(at:String.Index,indent:Int)]()
        for line in code.split(separator:"\n",omittingEmptySubsequences:false) {
            let own = line.prefix { $0 == " " }.count, indent = min(own + 4,columns/2)
            var from = line.startIndex, used = 0, i = line.startIndex, seam: String.Index?
            while i < line.endIndex {
                let next = line.index(after:i)
                used += width(line[i])
                if used > columns, i > from {
                    // What moves down is measured again, because the next row starts further in.
                    i = seam ?? i
                    found.append((i,indent))
                    from = i; used = indent; seam = nil
                    continue
                }
                // Between words if there are any, else after a bracket or a comma.
                if next < line.endIndex, line[from..<next].contains(where:{ $0 != " " }), " ,([{".contains(line[i]), line[next] != " " { seam = next }
                i = next
            }
        }
        return found
    }
    static func marked(_ code: String,columns: Int? = nil) -> AttributedString {
        var rest = (columns.map { breaks(code,columns:$0) } ?? [])[...]
        return parts(code).reduce(into:AttributedString()) { all,piece in
            var words = "", from = piece.1.startIndex
            while let next = rest.first, next.at < piece.1.endIndex {
                words += code[from..<next.at] + "\n" + String(repeating:" ",count:next.indent)
                from = next.at; rest.removeFirst()
            }
            var text = AttributedString(words + code[from..<piece.1.endIndex])
            text.foregroundColor = switch piece.0 {
            case .plain: Color(hex:0xD0E6F3)
            case .word: Color.ice
            case .text: Color.live
            case .note: Color.dusk
            }
            if piece.0 == .word { text.inlinePresentationIntent = .stronglyEmphasized }
            all += text
        }
    }
}
