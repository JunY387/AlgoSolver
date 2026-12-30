import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
    /// Saves a few seconds after something was said, so a crash loses little.
    func archiveSoon() {
        guard keptSince != nil, archiving == nil else { return }
        archiving = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(5)) } catch { return }
            self?.archive()
        }
    }
    /// The current meeting is on disk, so starting over loses nothing.
    var archived: Bool { keptSince != nil && archiveIssue.isEmpty && meetings.contains { $0.id == meetingID } }
    /// Starts over only once the last meeting is safely on disk.
    func nextMeeting() { if archive() { clearSession() } }
    /// After a long break this is another meeting, and words from the last one must not leak into it.
    func separateMeetings(at now:Date = Date()) {
        if keptSince != nil, let stoppedAt, now.timeIntervalSince(stoppedAt) > 30*60 { nextMeeting() }
    }
    /// False only when there was something to save and it could not be saved.
    @discardableResult func archive() -> Bool {
        archiving?.cancel(); archiving = nil
        guard let keptSince else { return true }
        let end = busy || restarting ? Date() : stoppedAt ?? Date()
        let entries = Meeting.entries(lines:dialogue.lines,turns:history,since:keptSince)
        guard !entries.isEmpty else { return true }
        let meeting = Meeting(id:meetingID,began:keptSince,seconds:max(0,Int(end.timeIntervalSince(keptSince))),
                              source:source?.displayName ?? "",entries:entries)
        guard meeting != meetings.first(where:{ $0.id == meetingID }) else { return true }
        do {
            try meetingStore.save(meeting)
            archiveIssue = ""
            if let index = meetings.firstIndex(where:{ $0.id == meeting.id }) { meetings[index] = meeting } else { meetings.insert(meeting,at:0) }
            return true
        } catch {
            archiveIssue = "这场没能存档：" + error.localizedDescription
            return false
        }
    }
    func loadMeetings() {
        do {
            let found = try meetingStore.load()
            meetings = found.meetings
            unreadableMeetings = found.unreadable
        } catch { shelfIssue = "存档读取失败：" + error.localizedDescription }
    }
    func discard(_ meeting:Meeting) {
        guard !((busy || restarting) && meeting.id == meetingID) else { return }
        do {
            try meetingStore.discard(meeting.id)
            shelfIssue = ""
            meetings.removeAll { $0.id == meeting.id }
            // Otherwise the next small change would save it again.
            if meeting.id == meetingID { clearSession(keeping:false) }
        } catch { shelfIssue = "没能删除：" + error.localizedDescription }
    }
    func export(_ meeting:Meeting,answers:Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"md") ?? .plainText]
        let name = DateFormatter()
        name.locale = Locale(identifier:"en_US_POSIX"); name.dateFormat = "yyyy-MM-dd HH-mm"
        panel.nameFieldStringValue = name.string(from:meeting.began) + " 面试记录.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(meeting.markdown(answers:answers).utf8).write(to:url,options:.atomic) }
        catch { self.error = error.localizedDescription }
    }
}

/// Past meetings on the left, one of them word for word on the right.
struct ArchiveView: View {
    @ObservedObject var w: Workspace
    @State private var picked: UUID?
    @State private var answers = true
    @State private var deleting: Meeting?
    @State private var copied = false
    private var meeting: Meeting? { w.meetings.first { $0.id == picked } ?? w.meetings.first }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if w.unreadableMeetings > 0 { Text("有 \(w.unreadableMeetings) 份存档读不出来，原文件保留").font(.system(size:13)).foregroundStyle(Color.signalInk) }
            if let meeting {
                HStack(alignment:.top,spacing:22) {
                    ScrollView {
                        LazyVStack(spacing:4) { ForEach(w.meetings) { row($0,on:$0.id == meeting.id) } }
                    }.frame(width:176)
                    detail(meeting)
                }
            } else { Text("还没有存档").foregroundStyle(Color.sub).frame(maxWidth:.infinity,maxHeight:.infinity) }
        }
        .alert("删除这场记录？",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { meeting in
            Button("取消",role:.cancel) {}
            Button("移到废纸篓",role:.destructive) { w.discard(meeting) }
        } message: { Text($0.began.formatted(date:.long,time:.shortened)) }
    }
    private func row(_ meeting:Meeting,on:Bool) -> some View {
        Button { picked = meeting.id } label: {
            VStack(alignment:.leading,spacing:3) {
                Text(meeting.began,format:.dateTime.month().day().hour().minute()).font(.system(size:14,weight:on ? .semibold : .regular))
                Text("\(meeting.minutes)　\(meeting.answered) 题").font(.system(size:12)).foregroundStyle(Color.sub)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,12).padding(.vertical,9)
                .background(on ? Color.accentWash : .clear,in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func detail(_ meeting:Meeting) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                Spacer()
                Mini(icon:answers ? "text.bubble.fill" : "text.bubble",tip:answers ? "隐藏 Relay 的回答" : "显示 Relay 的回答") { answers.toggle() }
                    .foregroundStyle(answers ? Color.accent : Color.sub)
                Mini(icon:copied ? "checkmark" : "doc.on.doc",tip:"复制全文") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(meeting.markdown(answers:answers),forType:.string)
                    copied = true
                    Task { try? await Task.sleep(for:.seconds(1.5)); copied = false }
                }
                Mini(icon:"square.and.arrow.up",tip:"导出") { w.export(meeting,answers:answers) }
                Mini(icon:"trash",tip:"删除") { deleting = meeting }.disabled((w.busy || w.restarting) && meeting.id == w.meetingID)
            }.foregroundStyle(Color.sub)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:15) {
                    ForEach(Array(meeting.entries.enumerated()),id:\.offset) { _,entry in line(entry) }
                }.padding(.trailing,8).padding(.bottom,12)
            }.id(meeting.id)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func line(_ entry:Meeting.Entry) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:14) {
            Text(entry.clock).font(.system(size:12.5,design:.monospaced)).foregroundStyle(Color.sub).frame(width:56,alignment:.trailing)
            Text(entry.who).font(.system(size:13,weight:.semibold)).foregroundStyle(entry.who == Voice.mine.rawValue ? Color.mintDark : Color.accent)
                .frame(width:32,alignment:.leading)
            VStack(alignment:.leading,spacing:8) {
                Text(entry.text).font(.system(size:15)).lineSpacing(3)
                if answers, let answer = entry.answer {
                    Text(answer).font(.system(size:14)).lineSpacing(3).foregroundStyle(Color.sub)
                        .padding(.leading,12).overlay(alignment:.leading) { Rectangle().fill(Color.line).frame(width:2) }
                }
            }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
