import SwiftUI

/// Where the prompt is scrolled. The answer I am reading stays put and anything newer goes below it.
/// All values are heights in the feed, measured from its top.
struct ReadingPlace: Equatable {
    /// Visible height.
    var viewport = 0.0
    /// Height of every row, without the empty space added below them.
    var content = 0.0
    /// Top of the row I am reading, which starts with the question.
    var row = 0.0
    var answer = 0.0
    var answerHeight = 0.0
    /// Height of the words I am saying, without what 长 adds below them. Zero when it is not measured.
    var spokenHeight = 0.0
    /// The row has been laid out, so its position is known.
    var measured = false
    /// False once I am done with the answer and the feed follows the conversation again.
    var holding = false
    /// Share of the answer I have already said.
    var said = 0.0
    /// A short word about the answer above, which I go back to right after. So that one stays in view.
    var aside = false

    /// Everything needed for a position has been laid out at least once.
    var ready: Bool { viewport > 0 && content > 0 && (measured || !holding) }
    /// A long question is cut from above, so the answer never starts off screen.
    var start: Double {
        guard measured else { return 0 }
        let top = max(0,row - 8,answer - viewport * 0.3)
        // An aside gets the lower part of the window, and more only as it grows.
        return aside ? max(0,min(top,row + max(viewport * 0.45,answer + answerHeight + 48 - row) - viewport)) : top
    }
    /// Empty space below the last row, so a short answer can sit at the top as well.
    var filler: Double { max(0,start + viewport - content) }
    var offset: Double {
        guard holding, measured else { return max(start,content - viewport) }
        // Only an answer taller than the window moves, and only as far as I have read.
        let end = max(start,min(content,answer + answerHeight + 48) - viewport)
        return min(end,max(start,answer + (spokenHeight > 0 ? spokenHeight : answerHeight) * said - viewport * 0.38))
    }
    /// New rows have arrived below the visible part.
    var hidden: Bool { content - offset - viewport > 24 }
}

/// Which sentences of an answer I have said, which one comes next, and how much of the text that is.
struct Recital: Equatable, Codable {
    var said = Set<Int>()
    var next: Int?
    var share = 0.0
}

struct FeedViewport: Equatable {
    let top: CGFloat
    let height: CGFloat
    let content: CGFloat
    var atEnd: Bool { content - top - height <= 3 }
}

/// A resize or stream update alone should never cancel someone's reading position.
struct FeedFollow {
    private(set) var reviewing = false
    private(set) var anchor: UUID?
    /// Stopped by hand somewhere inside the answer I am reading. That is reading, not looking back,
    /// so the answer to the next question still comes up by itself.
    private(set) var within = false
    mutating func pause(at id: UUID?) {
        reviewing = true
        anchor = id
        within = false
    }
    mutating func resume() { self = FeedFollow() }
    /// `start` is where the answer I am reading begins. Above it I am looking back.
    mutating func moved(from old:FeedViewport, to new:FeedViewport, latest:UUID?, interactive:Bool, start:Double? = nil) {
        guard interactive || (old.height == new.height && old.content == new.content) else { return }
        let inside = start.map { new.top >= $0 - 24 } ?? (new.top > old.top)
        // Up means looking back. Down, by hand, means reading ahead in a long answer.
        if !reviewing && (new.top < old.top || (interactive && new.top > old.top)) && !new.atEnd {
            pause(at:latest)
            within = inside
        } else if reviewing && new.top > old.top && new.atEnd {
            resume()
        } else if within { within = inside }
    }
}

/// Publishes where the current answer sits in the feed.
struct ReadingFrame: Equatable {
    var row: CGRect?
    var answer: CGRect?
    /// The answer without what 长 adds below it.
    var spoken: CGRect?
}
struct ReadingKey: PreferenceKey {
    static let defaultValue = ReadingFrame()
    static func reduce(value:inout ReadingFrame,nextValue:() -> ReadingFrame) {
        let next = nextValue()
        value.row = next.row ?? value.row
        value.answer = next.answer ?? value.answer
        value.spoken = next.spoken ?? value.spoken
    }
}
struct ReadingProbe: View {
    enum Part { case row, answer, spoken }
    let part: Part
    static let space = "feed"
    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in:.named(Self.space))
            Color.clear.preference(key:ReadingKey.self,value:part == .row ? ReadingFrame(row:frame) : part == .answer ? ReadingFrame(answer:frame) : ReadingFrame(spoken:frame))
        }
    }
}
