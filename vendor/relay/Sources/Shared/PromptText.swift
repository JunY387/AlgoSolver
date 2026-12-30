import SwiftUI

/// The typeface for everything read aloud in the prompt, chosen in the prompt's hover tools.
enum ScriptFont: String, CaseIterable, Identifiable {
    case system, rounded, avenir, helvetica, verdana
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "SF Pro"
        case .rounded: "SF Pro Rounded"
        case .avenir: "Avenir Next"
        case .helvetica: "Helvetica Neue"
        case .verdana: "Verdana"
        }
    }
    func font(_ size: Double, _ weight: Font.Weight = .regular) -> Font {
        switch self {
        case .system: .system(size:size,weight:weight)
        case .rounded: .system(size:size,weight:weight,design:.rounded)
        case .avenir: .custom("Avenir Next",size:size).weight(weight)
        case .helvetica: .custom("Helvetica Neue",size:size).weight(weight)
        case .verdana: .custom("Verdana",size:size).weight(weight)
        }
    }
}

struct SpokenPassage: View {
    let text: String
    let size: Double
    var said: Set<Int> = []
    /// The sentence to say next. Later ones are slightly dimmer. Only the color changes, so no word moves.
    var next: Int?
    var weight: Font.Weight = .regular
    var family: ScriptFont?
    @AppStorage("scriptFont") private var stored: ScriptFont = .system
    /// A paragraph or one bullet, with the marks for bold still in it.
    struct Part { let bullet: Bool; let sentences: [String] }
    static func parts(_ text:String) -> [Part] {
        let rows = text.components(separatedBy:"\n").map(\.trimmed).filter { !$0.isEmpty && $0 != "-" }
        let parts = rows.map { row in
            let bullet = ["- ","* ","• "].contains(where:row.hasPrefix)
            return Part(bullet:bullet,sentences:(bullet ? String(row.dropFirst(2)).trimmed : row).sentences)
        }
        // One or two sentences are read in one go.
        return parts.count == 1 && !parts[0].bullet && parts[0].sentences.count < 3 ? [Part(bullet:false,sentences:[rows[0]])] : parts
    }
    /// The sentences in the order I say them, as they sound.
    static func lines(_ text:String) -> [String] { parts(text).flatMap(\.sentences).map(unmarked) }
    static func unmarked(_ text:String) -> String { var open = false; return pieces(text,open:&open).map(\.text).joined() }
    /// Splits text at the marks for bold. In "O(2**n)" they are no marks but a power, because something touches them on both sides.
    static func pieces(_ text:String,open:inout Bool) -> [(text:String,bold:Bool)] {
        let parts = text.components(separatedBy:"**")
        var pieces = [(text:parts[0],bold:open)]
        for part in parts.dropFirst() {
            if let before = pieces[pieces.count - 1].text.last, let after = part.first, before.isLetter || before.isNumber || ")]".contains(before),
               after.isLetter || after.isNumber || after == "(", !(open && before.isLetter && after.isLetter) {
                pieces[pieces.count - 1].text += "**" + part
            } else {
                open.toggle()
                pieces.append((part,open))
            }
        }
        return pieces
    }
    /// For an iPhone with an earlier version, which shows every character as it comes.
    static func plain(_ text:String) -> String {
        text.components(separatedBy:"```").enumerated().map { $0.offset.isMultiple(of:2) ? unmarked($0.element) : $0.element }.joined(separator:"```")
    }
    private static let emphasis = try? NSRegularExpression(
        pattern:#"\b(?:(?:RAG|API|SQL|LLM|AI|P\d{2})\b|[0-9][0-9,.]*%?|O\([^)]{1,20}\)|[A-Za-z][A-Za-z -]{1,25}(?=:))"#)
    static func highlighted(_ text: String) -> AttributedString {
        var display = AttributedString(text)
        var count = 0
        for match in emphasis?.matches(in:text,range:NSRange(text.startIndex...,in:text)) ?? [] {
            guard let r = Range(match.range,in:text),let range = Range(r,in:display) else { continue }
            display[range].foregroundColor = Color.ice
            display[range].inlinePresentationIntent = .stronglyEmphasized
            count += 1
            if count == 3 { break }
        }
        return display
    }
    /// Turns the marks around a term into bold. While the text is still arriving, the closing marks may be missing.
    static func marked(_ text:String,open:inout Bool,ink:Color = .ice) -> AttributedString {
        var display = AttributedString()
        for piece in pieces(text,open:&open) {
            var run = AttributedString(piece.text)
            if piece.bold { run.foregroundColor = ink; run.inlinePresentationIntent = .stronglyEmphasized }
            display += run
        }
        return display
    }
    /// The same for text that is shown as a whole, such as the words around a piece of code.
    static func styled(_ text:String,ink:Color = .ice) -> AttributedString {
        var open = false
        let rows = text.components(separatedBy:"\n").map { ["- ","* "].contains(where:$0.trimmed.hasPrefix) ? "•  " + $0.trimmed.dropFirst(2) : $0 }
        return marked(rows.joined(separator:"\n"),open:&open,ink:ink)
    }
    // Read like speech, one paragraph or bullet below the other. Sentences I have already said fade in place.
    var body: some View {
        let parts = Self.parts(text), bold = Self.unmarked(text) != text
        VStack(alignment:.leading,spacing:size*0.5) {
            ForEach(Array(parts.enumerated()),id:\.offset) { at,part in
                let before = parts[..<at].reduce(0) { $0 + $1.sentences.count }
                if part.bullet {
                    HStack(alignment:.firstTextBaseline,spacing:size*0.55) {
                        Text(verbatim:"•").foregroundStyle(Color.ice).accessibilityHidden(true)
                        row(part,from:before,bold:bold)
                    }
                } else { row(part,from:before,bold:bold) }
            }
        }
            .font((family ?? stored).font(size,weight))
            .foregroundStyle(Color.script)
            .animation(.easeOut(duration:0.35),value:said)
            .animation(.easeOut(duration:0.35),value:next)
            .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
    }
    private func row(_ part:Part,from first:Int,bold:Bool) -> some View {
        var paragraph = AttributedString(), open = false
        for (i,sentence) in part.sentences.enumerated() {
            var piece = bold ? Self.marked(sentence,open:&open) : Self.highlighted(sentence)
            if said.contains(first + i) { piece.foregroundColor = Color.script.opacity(0.36) }
            else if let next, first + i != next { piece.foregroundColor = Color.script.opacity(0.7) }
            if i > 0 { paragraph += AttributedString(Self.unmarked(part.sentences[i-1]).glue) }
            paragraph += piece
        }
        return Text(paragraph).lineSpacing(size*0.32).fixedSize(horizontal:false,vertical:true)
            .frame(maxWidth:.infinity,alignment:.leading)
    }
}

/// Draw a separate marker stroke under each rendered line. The last stroke
/// stops at the last glyph, even when the paragraph wraps or changes size.
struct MarkerPen:TextRenderer {
    let color:Color?
    func draw(layout:Text.Layout,in context:inout GraphicsContext) {
        for (index,line) in layout.enumerated() {
            let rect = line.typographicBounds.rect
            if let color, rect.width > 0 {
                let h = rect.height
                let y = rect.midY + h * 0.055
                let slope = (index.isMultiple(of:2) ? -1 : 1) * min(0.9,h * 0.04)
                var path = Path()
                path.move(to:CGPoint(x:rect.minX + h*0.12,y:y - slope))
                path.addQuadCurve(to:CGPoint(x:rect.maxX - h*0.12,y:y + slope),
                                  control:CGPoint(x:rect.midX,y:y + h*0.04))
                context.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:h*0.89,lineCap:.round))
            }
            context.draw(line)
        }
    }
    static let red = Color(hex:0xFF7378)
    static let yellow = Color(hex:0xFFE457)
}

struct QuestionLine: View {
    let text: String
    let addressed: Bool
    var addendum = false
    var size = 21.0
    var lines: Int? = 3
    var light = false
    var family: ScriptFont?
    var joined = false
    @AppStorage("scriptFont") private var stored: ScriptFont = .system
    var body: some View {
        let pen:Color? = addressed ? MarkerPen.red : joined ? MarkerPen.yellow : nil
        VStack(alignment:.leading,spacing:4) {
            if addendum {
                Text("补充").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(light ? Color.signalInk : Color.signal)
            }
            Text(verbatim:text)
                .font((family ?? stored).font(size,pen == nil ? .regular : .medium))
                .foregroundStyle(light || pen != nil ? Color.ink : Color.script.opacity(0.82))
                .lineSpacing(size*0.25)
                .lineLimit(lines).truncationMode(.head)
                .textRenderer(MarkerPen(color:pen))
                .frame(maxWidth:.infinity,alignment:.leading)
        }
        .padding(.horizontal,8).padding(.vertical,4)
        .fixedSize(horizontal:false,vertical:true)
    }
}

struct AnswerText: View {
    let text: String
    var size = 19.0
    var dark = false
    @AppStorage("scriptFont") private var stored: ScriptFont = .system
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            ForEach(Array(text.components(separatedBy:"```").enumerated()),id:\.offset) { idx, section in
                if !section.trimmed.isEmpty {
                    if !idx.isMultiple(of:2) {
                        let block = CodeStyle.split(section)
                        CodeBlock(language:block.language,code:block.code,size:max(13,size-3))
                    } else {
                        Text(SpokenPassage.styled(section.trimmed,ink:dark ? .ice : .accent))
                            .font(dark ? stored.font(size) : .system(size:size)).lineSpacing(size*0.29)
                            .foregroundStyle(dark ? Color.script : Color.ink)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
    }
}

struct ContributionText: View {
    let parts: Interjection
    var size = 20.0
    var dark = false
    @AppStorage("scriptFont") private var stored: ScriptFont = .system
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            Text(verbatim:parts.say)
                .font(dark ? stored.font(size,.medium) : .system(size:size,weight:.medium)).lineSpacing(5)
                .foregroundStyle(dark ? Color.script : Color.ink)
            if !parts.recap.isEmpty || !parts.ask.isEmpty {
                Divider().overlay(dark ? Color.white.opacity(0.14) : Color.line)
            }
            if !parts.recap.isEmpty { detail("小结",parts.recap) }
            if !parts.ask.isEmpty { detail("追问",parts.ask) }
        }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
    }
    func detail(_ title: String,_ body: String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            Text(title).foregroundStyle(dark ? Color.ice : .accent)
                .font(.system(size:12,weight:.semibold)).fixedSize()
            Text(verbatim:body).font(dark ? stored.font(max(15,size-3)) : .system(size:max(15,size-3))).lineSpacing(3)
                .foregroundStyle(dark ? Color.white.opacity(0.83) : Color(hex:0x3A4C5D))
        }
    }
}
