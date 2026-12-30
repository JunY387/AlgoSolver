import SwiftUI

/// The same conversation as the prompt on the Mac. The answer being read stays put, and newer rows go below it.
struct PhoneFeed: View {
    @ObservedObject var link: PhoneClient
    let size: Double
    @State private var follow = FeedFollow()
    @State private var interacting = false
    @State private var position = ScrollPosition(edge:.bottom)
    @State private var place = ReadingPlace()
    /// The answer I have finished with. The feed follows the conversation until the next one.
    @State private var finished: UUID?
    /// The answer I am going back to. Its arrival must not look like opening an old one.
    @State private var returning: UUID?
    @State private var gliding: Date?
    /// Where the feed was last sent, to tell its own scrolling from mine.
    @State private var asked: [Double] = []

    var body: some View {
        let rows = link.rows
        let selected = link.state.reading
        let latest = rows.last?.id
        let latestAnswer = rows.last { $0.answer != nil }
        let index = rows.lastIndex { $0.answer != nil && $0.id == selected }
        let reading = index.map { rows[$0] }
        let newer = index.map { rows[($0+1)...].last { $0.answer == nil }?.text } ?? nil
        let holding = reading.map { $0.answer?.id != finished } ?? false
        let said = holding ? reading?.answer?.recital.share ?? 0 : 0
        let focus = follow.reviewing ? follow.anchor : (selected ?? latest)
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                VStack(alignment:.leading,spacing:16) {
                    ForEach(rows) { row in
                        PhoneRowView(row:row,size:size,live:link.stage == .connected,lit:row.id == focus || follow.reviewing,reading:row.id == reading?.id) { open(row,last:row.id == latestAnswer?.id) }
                            .id(row.id)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,16).padding(.top,8).padding(.bottom,10)
                    .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { place.content = $0 }
                Color.clear.frame(height:place.filler)
            }.coordinateSpace(name:ReadingProbe.space)
        }
        .scrollPosition($position)
        .onPreferenceChange(ReadingKey.self) { frame in
            MainActor.assumeIsolated {
                place.measured = frame.row != nil
                if let row = frame.row { place.row = row.minY }
                if let answer = frame.answer { place.answer = answer.minY; place.answerHeight = answer.height }
                place.spokenHeight = frame.spoken.map { Double($0.height) } ?? 0
            }
        }
        .onScrollPhaseChange { _,phase in
            interacting = phase == .tracking || phase == .interacting || phase == .decelerating
            if !interacting { settle() }
        }
        .onScrollGeometryChange(for:FeedViewport.self) { geometry in
            FeedViewport(top:geometry.visibleRect.minY,height:geometry.containerSize.height,content:geometry.contentSize.height)
        } action: { old,new in
            place.viewport = new.height
            let wasReviewing = follow.reviewing
            if interacting && !wasReviewing && new.atEnd && place.holding && place.hidden && new.top > old.top {
                finished = reading?.answer?.id
            }
            // My own scrolling is never mistaken for someone looking back.
            let mine = !follow.reviewing && !interacting && (asked.contains { abs(new.top - $0) <= 1 } || (gliding ?? .distantPast) > Date())
            if !mine { follow.moved(from:old,to:new,latest:selected ?? latest,interactive:interacting,start:reading == nil ? nil : place.start) }
            if wasReviewing && !follow.reviewing {
                finished = latestAnswer?.answer?.id
                if let latestAnswer, latestAnswer.id != selected { show(latestAnswer.id) }
            }
            if abs(new.top - place.offset) > 1 { settle() }
        }
        .onChange(of:place) { old,new in
            if old.offset != new.offset || old.filler != new.filler { settle(gently:old.said < new.said || (old.holding && !new.holding)) }
        }
        .onChange(of:holding,initial:true) { place.holding = holding }
        .onChange(of:reading?.answer?.aside ?? false,initial:true) { _,aside in place.aside = aside }
        .onChange(of:said) { _,value in place.said = value }
        .onChange(of:link.state.taken) { _,taken in if taken { finished = reading?.answer?.id } }
        .onChange(of:selected) { _,id in
            defer { returning = nil }
            guard let id else { follow.resume(); return }
            if id == returning { return }
            switch link.state.cause {
            case .heard: if follow.within { follow.resume() }
            case .asked: follow.resume()
            case .opened: if id != latest { review(id) }
            }
        }
        .overlay(alignment:.bottom) {
            if follow.reviewing {
                Button {
                    follow.resume()
                    finished = nil
                    if let latestAnswer, latestAnswer.id != selected { show(latestAnswer.id) }
                    settle()
                } label: {
                    Label("回到最新",systemImage:"arrow.down").font(.system(size:15,weight:.semibold)).foregroundStyle(Color.glass)
                        .padding(.horizontal,18).frame(height:44).background(Color.ice,in:Capsule())
                }.buttonStyle(.plain).padding(.bottom,8)
            } else if holding, place.hidden, let newer {
                Button { finished = reading?.answer?.id } label: {
                    HStack(spacing:8) {
                        Image(systemName:"arrow.down").font(.system(size:12,weight:.semibold)).foregroundStyle(Color.ice)
                        Text(verbatim:newer).lineLimit(1).truncationMode(.head)
                            .font(.system(size:max(14,size*0.76))).foregroundStyle(Color.script.opacity(0.88))
                    }.padding(.horizontal,16).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                        .background(Color.rail)
                }.buttonStyle(.plain).accessibilityHint("跟到对方刚说的话")
            }
        }
    }
    /// Goes to the answer of a passage at once. The Mac answers a passage that has none.
    private func open(_ row: PhoneRow,last: Bool) {
        if row.answer != nil {
            if last { follow.resume(); finished = nil; settle() } else { review(row.id) }
        }
        link.open(row.id)
    }
    private func show(_ id: UUID) {
        returning = id
        link.show(id)
    }
    private func review(_ id: UUID) {
        follow.pause(at:id)
        position.scrollTo(id:id,anchor:.top)
    }
    /// Puts the feed where it belongs, unless I am scrolling or looking back.
    private func settle(gently: Bool = false) {
        guard !follow.reviewing, !interacting, place.ready else { return }
        if let gliding, gliding > Date() { return }
        let target = place.offset
        asked = asked.suffix(3) + [target]
        guard gently else { position.scrollTo(y:target); return }
        gliding = Date().addingTimeInterval(0.5)
        withAnimation(.easeInOut(duration:0.45)) { position.scrollTo(y:target) }
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(520))
            settle()
        }
    }
}

private struct PhoneRowView: View {
    let row: PhoneRow
    let size: Double
    let live: Bool
    let lit: Bool
    let reading: Bool
    let open: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if let note = row.note { Text(note).font(.system(size:13,weight:.medium)).foregroundStyle(Color.ice) }
            if !row.text.isEmpty {
                let pen: Color? = row.mark == .question ? MarkerPen.red : row.mark == .joined ? MarkerPen.yellow : nil
                Button(action:open) {
                    Text(verbatim:row.text)
                        .font(.system(size:max(15,size*0.84),weight:pen == nil ? .regular : .medium))
                        .foregroundStyle(pen == nil ? Color(hex:0xCAD6DF) : Color(hex:0x201A19))
                        .lineSpacing(size*0.27).textRenderer(MarkerPen(color:pen))
                        .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,4).padding(.vertical,3)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint(row.answer == nil ? "回答这一段" : "查看回答")
            }
            if let answer = row.answer {
                self.answer(answer).background { if reading { ReadingProbe(part:.answer) } }.opacity(lit ? 1 : 0.7)
            }
        }.background { if reading { ReadingProbe(part:.row) } }
    }
    private func answer(_ answer: PhoneRow.Answer) -> some View {
        VStack(alignment:.leading,spacing:10) {
            if answer.close { Text(onlyClose).font(.system(size:14,weight:.medium)).foregroundStyle(Color.ice) }
            if let talk = answer.talk { ContributionText(parts:talk,size:size,dark:true) }
            else if answer.text.contains("```") { AnswerText(text:answer.marked ?? answer.text,size:size,dark:true) }
            else {
                SpokenPassage(text:answer.marked ?? answer.text,size:size,said:answer.recital.said,next:answer.recital.next)
                    .background { if reading { ReadingProbe(part:.spoken) } }
            }
            if !answer.more.isEmpty {
                HStack(alignment:.top,spacing:12) {
                    Rectangle().fill(Color.ice.opacity(0.5)).frame(width:1)
                    if answer.more.contains("```") { AnswerText(text:answer.markedMore ?? answer.more,size:size,dark:true) }
                    else { SpokenPassage(text:answer.markedMore ?? answer.more,size:size) }
                }.fixedSize(horizontal:false,vertical:true)
            }
            if (answer.writing && live) || answer.notice != nil {
                HStack(spacing:8) {
                    if answer.writing && live { ProgressView().controlSize(.small).tint(Color.ice) }
                    if let notice = answer.notice { Text(notice).font(.system(size:14)).foregroundStyle(Color.ice) }
                }
            }
        }.padding(.horizontal,4)
    }
}
