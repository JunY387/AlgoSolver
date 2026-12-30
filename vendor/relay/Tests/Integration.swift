import SwiftUI
import AppKit
import Foundation
import AVFoundation

@main struct Integration {
    // Produce a synthetic meeting callback with speech on the right channel.
    // Use the production input converter, Apple transcriber, turn logic and feed.
    // No device tap, microphone or cloud request is needed.
    @MainActor static func testMeetingSignal(_ w: Workspace, root:URL) async throws {
        let file = try AVAudioFile(forReading:root.appendingPathComponent("Resources/Practice.wav"))
        let sample = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
        try file.read(into:sample)
        let format = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48000,channels:2,interleaved:true)!
        let block = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:480)!
        block.frameLength = 480
        let ratio = sample.format.sampleRate / format.sampleRate
        var peak:Float = 0
        var failure = ""
        let meeting = SourceApp(id:"test.nonzoom",name:"Practice Meeting")
        w.refreshApps(SourceCatalog(apps:[meeting],activity:[meeting.id:.duplex]))
        precondition(w.source == meeting)
        w.listening = true
        precondition(w.cloud == nil && w.history.isEmpty)
        let feed = SpeechFeed(receive:{ w.heard($0,start:$1,final:$2) },failed:{ failure = $0 },level:{ peak = max(peak,$0) })
        defer { feed.stop(); w.stop() }
        let sink = try await feed.prepare { _ in }
        let samples = block.floatChannelData![0]
        for n in 0..<430 {
            for i in 0..<480 {
                let pos = Int(Double(n*480+i)*ratio)
                samples[i*2] = 0
                samples[i*2+1] = pos < Int(sample.frameLength) ? sample.floatChannelData![0][pos] : 0
            }
            MeetingAudio.deliver(block.audioBufferList,format:format,sink:sink)
            try await Task.sleep(for:.milliseconds(10))
        }
        for _ in 0..<20 where w.history.isEmpty { try await Task.sleep(for:.milliseconds(100)) }
        print("Meeting test",peak,w.liveText,w.delay,w.history.map(\.question),failure)
        precondition(failure.isEmpty && peak > 0.001)
        precondition(w.history.count == 1 && w.captionLog.count == 1, "Partial transcriptions must not cause extra answers")
        precondition(w.timeline.count == 1 && w.timeline.first?.line?.id == w.history[0].lineID)
        precondition(w.liveText.normalized.contains("rate limiter") && w.feed.last?.question.normalized.contains("rate limiter") == true)
        precondition(!w.feed.last!.suggestion.text.isEmpty)
        print("PASS 48 kHz meeting audio to live subtitle and automatic answer before closing the stream")
    }

    /// Invented job and answers, to look at the sheet.
    @MainActor static func renderInterview(in temp:URL,cards:URL,render:(AnyView,String) async throws -> Void) async throws {
        let w = Workspace(store:Library(at:temp.appendingPathComponent("stage/library.json")),resource:cards)
        w.breath = 0
        let kept = w.interview
        w.setInterview(nil)
        try await render(AnyView(InterviewSheet(w:w)),"interview-empty")
        let job = Record(type:.target,title:"Northwind · Backend Intern",tags:"45 分钟技术面",body:"You will help run the order platform.\n\nRequirements\n- Python or Go\n- Postgres, Redis\n- Comfortable on call\n- Clear written updates")
        precondition(w.save(job))
        w.setInterview(job.id)
        let asked = [("Why do you want to work on Northwind's order platform?",false),("What would you want to learn about its users first?",true),
                     ("How did you choose the rate limit on your Order API?",false),("How did you test that rate limit before release?",true),
                     ("How would you roll out a Postgres schema change safely?",false),("How would you roll back that schema change?",true)]
        let plan = asked.map { InterviewQuestion(text:$0.0,followUp:$0.1) }
        precondition(w.setPlan(plan,for:job.id))
        func draft(_ i:Int,_ body:String,live:Bool = false) -> Bool {
            w.save(Record(type:.pair,title:plan[i].text,body:body,active:live,draftSource:job.id,needsReview:live ? nil : true))
        }
        precondition(draft(0,"I like systems where a small mistake is visible to a customer right away. Your order platform has that, and it runs on Postgres and Redis, which I used on my Order API.",live:true))
        precondition(draft(2,"I started from what one client needed at its busiest, which was [peak requests per minute], and set the limit a little above that. Then I watched rejected requests for a week."))
        precondition(draft(3,"I replayed a day of recorded traffic against a test server and checked that normal clients were never rejected."))
        try await render(AnyView(InterviewSheet(w:w)),"interview")
        // Half the checks fail on purpose, to see every state.
        var probes = Preflight.Probes()
        probes.peak = { app,_,_ in app == .system ? 0.4 : 0 }
        probes.speech = { _ in }
        probes.microphone = { .authorized }
        w.source = SourceApp(id:MeetingAudio.zoomID,name:"zoom.us")
        let check = Preflight(probes:probes)
        await check.run(w)
        try await render(AnyView(PreflightSheet(w:w,check:check,automatic:false)),"preflight")
        w.setInterview(kept)
    }
    /// A meeting in progress with an invented answer, half read aloud.
    @MainActor static func renderReading(in temp:URL,cards:URL,render:(AnyView,String) async throws -> Void) async throws {
        let w = Workspace(store:Library(at:temp.appendingPathComponent("reading/library.json")),resource:cards)
        w.breath = 0
        let include = w.includeMe, auto = w.autoAnswer
        w.source = .system; w.autoAnswer = false; w.includeMe = true; w.listening = true
        w.heard("Thanks for the walkthrough of your order service. That was clear.",start:1,final:true)
        w.heard("How would you roll out a schema change without downtime?",start:8,final:true)
        var turn = Turn(lineID:w.lastIncoming!.id,question:w.lastIncoming!.text,suggestion:Suggestion(kind:.technical,text:"",label:"Claude Opus 5.6"),automatic:true,addressed:true)
        turn.suggestion.text = "I'd make every change work with both the old and the new code. First I add the new column as nullable, so running servers don't notice it. Then I deploy code that writes to both columns and backfill old rows in small batches. Once the counts match, I switch reads over and drop the old column a release later."
        w.history = [turn]; w.selected = turn
        w.dialogue.append(Line(.mine,"I would make every change work with both the old and the new code."))
        w.heard("Mm-hm, okay.",start:20,final:true)
        try await render(AnyView(FloatingPrompt(w:w)),"feed-reading")
        // The same answer the way a model lays it out now, made longer twice.
        turn.suggestion.text = "It takes **four steps**, and old and new code can run side by side all the time.\n- Add the new column as **nullable**.\n- Deploy code that writes to both columns.\n- Run the **backfill** in small batches. Each batch is its own transaction, so a lock never lasts long.\n- Switch the reads and drop the old column a release later."
        turn.more = "The backfill is the hard part, because writes keep coming in while it runs.\n\nWhat I give up is speed. The change takes two releases instead of one."
        turn.added = 2
        w.history = [turn]; w.selected = turn; w.includeMe = false
        try await render(AnyView(FloatingPrompt(w:w)),"feed-bullets")
        w.includeMe = true
        w.startedAt = Date().addingTimeInterval(-1427); w.level = 0.3
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-live")
        // Stopped, with a long question, a warning, code and the text field open, in the smallest window.
        w.listening = false
        w.selected = Turn(question:"Given an array of integers and a target, return the indices of the two numbers that add up to the target, and then tell me how you would change it if the array were already sorted and very large.",
                          suggestion:Suggestion(kind:.coding,text:"I'd keep a map from each value to its index and look for the missing part as I go.\n\n```python\ndef two_sum(nums, target):\n    seen = {}\n    for i, x in enumerate(nums):\n        if target - x in seen:\n            return [seen[target - x], i]\n        seen[x] = i\n```\n\nIt takes O(n) time and O(n) space.",label:"本机"),addressed:true)
        w.selected?.issue = "模型太久没有回应，已用本机回答"; w.history = [w.selected!]; w.questionSurface = nil
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-code")
        w.clearSession()
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home")
        let cloud = w.cloud, credit = Spending.shared.credit
        w.cloud = try CloudClient(key:"test",model:.opus,useLibrary:false)
        Spending.shared.set(37.2)
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-credit")
        try await render(AnyView(SpendingSheet(spending:.shared)),"spending")
        Spending.shared.set(credit); w.cloud = cloud
        w.meetings = [Meeting(began:Date(timeIntervalSince1970:1_798_000_000),seconds:2890,source:"Zoom",entries:[
            .init(at:4,who:"对方",text:"Hi, thanks for making the time. Let's start with you. Tell me about yourself.",answer:"I'm a computer science student who likes building tools other people rely on. Last year I worked on an order service, and I owned its rate limiter."),
            .init(at:31,who:"我",text:"Sure. I'm a computer science student, and I like building tools that other people rely on."),
            .init(at:205,who:"对方",text:"How did you test that rate limit before release?",answer:"I replayed a day of recorded traffic against a test server and checked that normal clients were never rejected."),
            .init(at:221,who:"我",text:"I replayed one day of traffic on a test server, and I looked at which clients were rejected."),
            .init(at:3725,who:"对方",text:"Great, that's all from my side.")]),
            Meeting(began:Date(timeIntervalSince1970:1_797_900_000),seconds:1805,source:"Zoom",entries:[.init(at:1,who:"对方",text:"Hello.")])]
        w.page = .recent
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-archive")
        w.page = .room; w.meetings = []
        try await renderMandarin(w,render:render)
        w.listening = false; w.includeMe = include; w.autoAnswer = auto
    }

    @MainActor static func testGrips(_ w:Workspace) async throws {
        let area = NSScreen.main!.visibleFrame
        let frame = NSRect(x:area.midX-240,y:area.midY-150,width:480,height:300)
        let panel = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel,.fullSizeContentView],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView:FloatingPrompt(w:w))
        host.sizingOptions = []
        panel.contentView = host
        defer { panel.contentView = nil; panel.close() }
        panel.setFrame(frame,display:true)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(200))
        func descendants(_ v:NSView) -> [NSView] { [v] + v.subviews.flatMap { descendants($0) } }
        let all = descendants(host).compactMap { $0 as? PromptGripView }
        let grips = all.filter { !$0.behind }
        precondition(all.count == 5 && grips.count == 3)
        for edge in [PromptDrag.move,.bottom,.top] {
            let grip = grips.first { $0.edge == edge }!
            precondition(grip.bounds.width >= 60 && grip.bounds.height >= 12)
            let start = panel.frame
            let origin = grip.convert(NSPoint(x:grip.bounds.midX,y:grip.bounds.midY),to:nil)
            precondition(host.hitTest(origin) === grip,"Prompt grip must receive pointer events")
            func mouse(_ type:NSEvent.EventType,_ location:NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            }
            grip.mouseDown(with:mouse(.leftMouseDown,origin))
            grip.mouseDragged(with:mouse(.leftMouseDragged,NSPoint(x:origin.x+10,y:origin.y+20)))
            precondition(panel.frame == edge.frame(from:start,by:NSPoint(x:10,y:20),in:area))
            grip.workspace = nil // never persist the test window's frame
            grip.mouseUp(with:mouse(.leftMouseUp,origin))
        }
        // The blank parts of the top and bottom rows move the window too, through the window's own event path.
        // A hidden window takes no events, so it stands unseen behind the others.
        panel.setFrame(frame,display:true)
        panel.alphaValue = 0; panel.orderBack(nil)
        for surface in [QuestionSurface?.none,.floating] {
            w.questionSurface = surface
            w.changePlaces() // no phone here, so a note stands above the question bar for a while
            precondition(!w.seatNote.isEmpty)
            try await Task.sleep(for:.milliseconds(250))
            host.layoutSubtreeIfNeeded()
            let behind = descendants(host).compactMap { $0 as? PromptGripView }.filter { $0.behind }
            precondition(behind.count == 2)
            for grip in behind { grip.workspace = nil }
            let low = behind.min { $0.convert($0.bounds,to:nil).minY < $1.convert($1.bounds,to:nil).minY }!
            let high = behind.first { $0 !== low }!
            let strip = low.convert(low.bounds,to:nil)
            var blanks = [(NSPoint(x:frame.width-30,y:7),low),(NSPoint(x:30,y:7),low),
                          (NSPoint(x:frame.width-60,y:strip.maxY-14),low),(NSPoint(x:60,y:strip.maxY-14),low),
                          (NSPoint(x:frame.width-60,y:frame.height-7),high),(NSPoint(x:6,y:frame.height-30),high)]
            if surface == nil { blanks += [(NSPoint(x:frame.width-30,y:28),low),(NSPoint(x:frame.width/2,y:28),low)] }
            for (point,grip) in blanks {
                precondition(host.hitTest(point) === grip,"\(point) in \(strip) is blank and must move the window")
                func send(_ type:NSEvent.EventType,_ location:NSPoint) {
                    panel.sendEvent(NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!)
                }
                send(.leftMouseDown,point)
                send(.leftMouseDragged,NSPoint(x:point.x-40,y:point.y+25))
                precondition(panel.frame == frame.offsetBy(dx:-40,dy:25),"\(point) moves the window without resizing it")
                send(.leftMouseUp,point)
                panel.setFrame(frame,display:true)
            }
            let button = NSPoint(x:45,y:surface == nil ? 28 : strip.maxY-50)
            precondition(!(host.hitTest(button) is PromptGripView),"the question button still takes the click")
        }
        w.questionSurface = nil
        panel.orderOut(nil); panel.alphaValue = 1
        print("PASS prompt movement, edge resizing, bounds and scroll follow state")
        var sample = Turn(question:"How would you limit requests?",suggestion:Suggestion(kind:.design,text:"",label:"内置题库"))
        // Short enough to fit, so the newest answer at the top also means the end of the feed.
        sample.suggestion.text = "I'd keep one token bucket per user in Redis."
        defer { w.history = []; w.selected = nil }
        w.history = (1...14).map { Turn(question:"Question \($0)",suggestion:sample.suggestion) }
        w.selected = w.history.first
        try await Task.sleep(for:.milliseconds(420))
        guard let scroll = descendants(host).compactMap({ $0 as? NSScrollView }).first, let doc = scroll.documentView else {
            print("No AppKit scroll view in this SwiftUI runtime")
            return
        }
        let clip = scroll.contentView
        func gap() -> CGFloat { doc.bounds.height - clip.bounds.maxY }
        precondition(abs(gap()) < 4,"\(gap()) \(clip.bounds) \(doc.bounds)")
        func scrollTo(_ y:CGFloat) {
            clip.scroll(to:NSPoint(x:0,y:y))
            scroll.reflectScrolledClipView(clip)
        }
        scrollTo(clip.bounds.minY - 380)
        try await Task.sleep(for:.milliseconds(280))
        let held = clip.bounds.minY
        w.history.insert(Turn(question:"New question",suggestion:sample.suggestion,automatic:true),at:0)
        w.selected = w.history.first
        try await Task.sleep(for:.milliseconds(400))
        precondition(abs(clip.bounds.minY-held) < 4 && gap() > 380)
        scrollTo(doc.bounds.height - clip.bounds.height)
        try await Task.sleep(for:.milliseconds(300))
        w.history.insert(Turn(question:"Another question",suggestion:sample.suggestion,automatic:true),at:0)
        w.selected = w.history.first
        try await Task.sleep(for:.milliseconds(400))
        precondition(abs(gap()) < 4)
        // One I asked for myself, such as with ⌥3, comes into view even while I am looking back.
        scrollTo(clip.bounds.minY - 380)
        try await Task.sleep(for:.milliseconds(280))
        w.history.insert(Turn(question:"The one I missed",suggestion:sample.suggestion),at:0)
        w.selected = w.history.first
        try await Task.sleep(for:.milliseconds(400))
        precondition(abs(gap()) < 4,"an answer I asked for is on screen")
        print("PASS scroll up, hold while answers arrive and resume at bottom")
        try await testReading(w,scroll:scroll,sample:sample)
    }
    /// The answer I am reading aloud keeps its place on screen, whatever arrives after it.
    @MainActor static func testReading(_ w:Workspace,scroll:NSScrollView,sample:Turn) async throws {
        let clip = scroll.contentView, listening = w.listening, include = w.includeMe, auto = w.autoAnswer, source = w.source
        func pause(_ ms:Int = 350) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        w.clearSession()
        w.source = .system; w.listening = true; w.autoAnswer = false; w.includeMe = true
        for i in 0..<12 { w.heard("Our team moved service number \(i) to the new cluster last quarter.",start:Double(i)*5,final:true) }
        try await pause()
        precondition(clip.bounds.minY > 40,"the feed follows the conversation while there is no answer")
        func answer(_ text:String,_ sentences:Int) -> Turn {
            w.heard(text,start:Double(w.dialogue.count)*5,final:true)
            var turn = Turn(lineID:w.lastIncoming!.id,question:text,suggestion:sample.suggestion,automatic:true,addressed:true)
            turn.suggestion.kind = .technical
            turn.suggestion.text = (0..<sentences).map { "Sentence \($0) covers replica placement across region \($0)." }.joined(separator:" ")
            w.history.insert(turn,at:0); w.selected = turn
            return turn
        }
        var turn = answer("How would you place the replicas?",1)
        try await pause()
        let place = clip.bounds.minY
        precondition(place > 40)
        func grow(_ count:Int) { turn.suggestion.text = (0..<count).map { "Sentence \($0) covers replica placement across region \($0)." }.joined(separator:" "); w.history[0] = turn; w.selected = turn }
        for count in 2...3 { grow(count); try await pause(120) }
        precondition(abs(clip.bounds.minY - place) < 1,"text streams in below the line I am reading: \(place) \(clip.bounds.minY)")
        w.heard("Right, makes sense.",start:900,final:true)
        w.heard("We tried that once.",start:905,final:true)
        try await pause()
        precondition(abs(clip.bounds.minY - place) < 1,"a short remark does not move the answer: \(place) \(clip.bounds.minY)")
        // A tall answer moves only as far as I have read.
        grow(12)
        try await pause()
        precondition(abs(clip.bounds.minY - place) < 1,"a long answer starts at its beginning")
        let script = ["Replicas live in three separate regions.","Each write waits for two acknowledgements.","Leaders are elected with a Raft group per shard.",
                      "Readers accept slightly stale values from the nearest follower.","Snapshots ship to object storage every night.","A checksum job compares copies and repairs drift.",
                      "Clients retry with jitter when a leader moves.","Schema changes roll out one zone at a time.","Dashboards track replication lag and quorum loss.",
                      "Finally, I'd rehearse a full regional failover every quarter.","That drill usually finds expired certificates first.","Everything else is ordinary capacity planning."]
        turn.suggestion.text = script.joined(separator:" ")
        w.history[0] = turn; w.selected = turn
        try await pause()
        precondition(abs(clip.bounds.minY - place) < 1 && w.recital(turn) == Recital(),"nothing said yet")
        w.dialogue.append(Line(.mine,script[0]))
        try await pause(700)
        precondition(abs(clip.bounds.minY - place) < 1 && w.recital(turn).next == 1,"the start of the answer needs no scrolling: \(clip.bounds.minY) \(place) \(w.recital(turn))")
        w.dialogue.append(Line(.mine,script[1..<8].joined(separator:" ")))
        try await pause(1200)
        precondition(w.recital(turn).said == Set(0..<8) && clip.bounds.minY > place + 20,"follows my voice down a long answer")
        let read = clip.bounds.minY
        // 长 adds text below. Nothing I am reading moves.
        turn.more = script.reversed().joined(separator:" ")
        w.history[0] = turn; w.selected = turn
        try await pause(900)
        precondition(abs(clip.bounds.minY - read) < 1,"长 keeps my place: \(read) \(clip.bounds.minY)")
        turn.more = ""
        w.history[0] = turn; w.selected = turn
        try await pause(600)
        // Remarks between my own sentences do not add up to a turn.
        for i in 0..<4 {
            w.heard("Right, that is a really nice way to put it.",start:906 + Double(i),final:true)
            w.dialogue.append(Line(.mine,"Exactly."))
        }
        try await pause(700)
        precondition(abs(clip.bounds.minY - read) < 1,"small remarks leave the answer alone: \(read) \(clip.bounds.minY)")
        w.heard("Great. So let me tell you a little more about how our own platform team handled the same problem over the last two years.",start:910,final:true)
        try await pause(1200)
        precondition(clip.bounds.minY > read,"follows the conversation once the other side has the floor")
        let next = answer("What would you monitor?",2)
        try await pause()
        precondition(w.selected?.id == next.id && clip.bounds.minY > read)
        // A long meeting: streaming into the newest answer must stay cheap with many rows on screen.
        for i in 0..<90 {
            var old = Turn(question:"What about topic number \(i)?",suggestion:turn.suggestion)
            old.suggestion.text = script.prefix(6).joined(separator:" ")
            w.history.insert(old,at:0)
        }
        w.selected = w.history[0]
        try await pause(600)
        turn = w.history[0]
        let began = clock()
        for count in 1...40 { grow(count % 9 + 1); try await pause(16) }
        let cost = Double(clock() - began) / Double(CLOCKS_PER_SEC) / 40 * 1000
        print("Feed update with \(w.timeline.count) rows: \(String(format:"%.1f",cost)) ms of CPU")
        precondition(cost < 50,"updates must not pile up during a long meeting")
        // A cleared window starts from the top again instead of staying scrolled past its end.
        w.clearSession()
        for i in 0..<2 { w.heard("The new topic starts here, part \(i).",start:2000 + Double(i)*5,final:true) }
        try await pause(700)
        precondition(clip.bounds.minY < 5,"new words are on screen after clearing: \(clip.bounds.minY)")
        w.clearSession()
        w.listening = listening; w.includeMe = include; w.autoAnswer = auto; w.source = source
        print("PASS the answer I am reading stays in place, follows my voice and lets go when the talk moves on")
    }
    @MainActor static func testAligned(_ w:Workspace) async throws {
        func makePanel<V:View>(_ view:V,width:CGFloat) -> PromptPanel {
            let panel = PromptPanel(contentRect:NSRect(x:0,y:0,width:width,height:285),
                                    styleMask:[.borderless,.nonactivatingPanel,.fullSizeContentView],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed = false
            let host = NSHostingView(rootView:view)
            host.sizingOptions = []
            panel.contentView = host
            host.layoutSubtreeIfNeeded()
            return panel
        }
        func find<T:NSView>(_ view:NSView,_ type:T.Type) -> T? {
            if let result = view as? T { return result }
            for child in view.subviews {
                if let result = find(child,type) { return result }
            }
            return nil
        }
        let panel = makePanel(FloatingPrompt(w:w),width:430)
        let side = makePanel(SideGloss(w:w),width:320)
        defer {
            panel.contentView = nil; panel.close()
            side.contentView = nil; side.close()
        }
        try await Task.sleep(for:.milliseconds(550))
        let scroll = find(panel.contentView!,NSScrollView.self)!
        let clip = scroll.contentView
        let before = w.glossLayout.frames
        let start = clip.bounds.minY
        precondition(before.viewport.height > 80 && start > 45)
        guard let row = before.rows.first(where:{ $0.value.intersects(before.viewport) }) else {
            preconditionFailure("No visible translated row")
        }
        clip.scroll(to:NSPoint(x:0,y:start-40))
        scroll.reflectScrolledClipView(clip)
        try await Task.sleep(for:.milliseconds(380))
        let after = w.glossLayout.frames
        precondition(abs(after.rows[row.key]!.minY - row.value.minY - 40) < 1,"Gloss paragraph did not follow scroll")
        precondition(!w.translated(row.key).isEmpty)
        precondition(!panel.canBecomeKey,"clicking an answer leaves the keyboard with the meeting")
        w.questionSurface = .floating
        try await Task.sleep(for:.milliseconds(280))
        let editor = find(panel.contentView!,QuestionEditor.self)!
        precondition(panel.canBecomeKey && panel.makeFirstResponder(editor))
        editor.insertText("Why is that?",replacementRange:NSRange(location:0,length:0))
        precondition(w.questionDraft.text == "Why is that?" && editor.bounds.width > 100)
        w.questionSurface = nil
        try await Task.sleep(for:.milliseconds(120))
        precondition(!panel.canBecomeKey)
        w.questionDraft.clear()
        print("PASS two separate panels track the same 40 pt scroll and the floating editor accepts keyboard input")
    }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        UserDefaults.standard.removeObject(forKey:"setting")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("relay-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        print("Test output",temp.path)
        let store = Library(at:temp.appendingPathComponent("library.json"))
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        // Many tests ask a model something that the question bank does not know. The bank grows, so they keep its first 31 answers.
        let all = try JSONDecoder().decode([Card].self,from:Data(contentsOf:root.appendingPathComponent("Resources/Cards.json")))
        let bank = temp.appendingPathComponent("Cards.json")
        try JSONEncoder().encode(Array(all.prefix(31))).write(to:bank)
        let w = Workspace(store:store,resource:bank)
        w.breath = 0
        // The standalone test runner has persistent defaults of its own. An
        // interrupted offline test must not disable generation on the next run.
        w.preparedOnly = false
        w.autoAnswer = true
        precondition(all.count > 250 && w.cards.count == 31 && w.error == nil)
        if CommandLine.arguments.contains("--meeting-signal") {
            try await testMeetingSignal(w,root:root)
            return
        }
        if CommandLine.arguments.contains("--isolated-keychain") {
            try testKeyIsolation(w)
            return
        }
        if CommandLine.arguments.contains("--phone-only") {
            try await testPhone(w)
            try await testNothingLeft(w,save:temp)
            try await renderPhone(w,in:temp)
            return
        }
        if CommandLine.arguments.contains("--hour") {
            try await testHour(w)
            return
        }
        if CommandLine.arguments.contains("--question-only") {
            try await testQuestionWindow(w)
            return
        }
        if CommandLine.arguments.contains("--cut-in") {
            try await testCutIn(w)
            return
        }
        if CommandLine.arguments.contains("--knowledge") {
            try await testDescribed(w,folder:temp.appendingPathComponent("talks"))
            try await testKnowledge(w,folder:temp.appendingPathComponent("cards"))
            return
        }
        if CommandLine.arguments.contains("--chinese") {
            try await testMandarin(w)
            return
        }
        if CommandLine.arguments.contains("--shelf") {
            try await testShelf(w)
            return
        }
        if CommandLine.arguments.contains("--phone-demo") {
            try await phoneDemo(w)
            return
        }
        if CommandLine.arguments.contains("--providers-only") {
            try await testClaude(w)
            try await testLiveFlow(w)
            try await testRevisionSafety(w)
            try await testBeta(w)
            try await testReview(w)
            try await testCutIn(w)
            try await testShelf(w)
            return
        }
        if CommandLine.arguments.contains("--answers-only") {
            try await testHour(w)
            try await testEarly(w)
            try await testOneGo(w)
            try await testKeys(w)
            try await testInterview(w,store:store)
            try await testPreflight(w)
            return
        }
        if CommandLine.arguments.contains("--one-go") {
            try await testOneGo(w)
            return
        }
        if CommandLine.arguments.contains("--talks-only") {
            try await testDescribed(w,folder:temp.appendingPathComponent("talks"))
            try await testKnowledge(w,folder:temp.appendingPathComponent("cards"))
            try await testMandarin(w)
            return
        }
        func render<V: View>(_ view: V, _ name: String, width: CGFloat = 1090, height: CGFloat = 760) async throws {
            let hosting = NSHostingView(rootView:view.frame(width:width,height:height))
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:.borderless,backing:.buffered,defer:false)
            window.contentView = hosting
            window.isReleasedWhenClosed = false
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(220))
            hosting.displayIfNeeded()
            let rep = hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds)!
            hosting.cacheDisplay(in:hosting.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:temp.appendingPathComponent(name+".png"))
            window.contentView = nil
            window.close()
        }
        try await renderInterview(in:temp,cards:bank) { try await render($0,$1,width:940,height:650) }
        try await renderReading(in:temp,cards:bank) { try await render($0,$1,width:$1.hasPrefix("home") ? 1000 : 504,height:$1.hasPrefix("home") ? 700 : 491) }
        if CommandLine.arguments.contains("--scenes-only") { return }
        let testScreen = NSRect(x:0,y:0,width:1736,height:1133)
        let testSize = NSSize(width:940,height:380)
        let visible = NSRect(x:0,y:110,width:1736,height:978)
        let middle = PromptPosition.middle.origin(size:testSize,screen:testScreen,available:visible)
        let upper = PromptPosition.upper.origin(size:testSize,screen:testScreen,available:visible)
        precondition(abs(middle.y+testSize.height/2-testScreen.midY)<=0.5 && upper.y>middle.y)
        let frame = NSRect(origin:middle,size:testSize)
        let shift = NSPoint(x:30,y:60)
        precondition(PromptDrag.move.frame(from:frame,by:shift,in:visible) == frame.offsetBy(dx:30,dy:60))
        let top = PromptDrag.top.frame(from:frame,by:shift,in:visible)
        let bottom = PromptDrag.bottom.frame(from:frame,by:shift,in:visible)
        precondition(top.minY == frame.minY && top.height == frame.height+60)
        precondition(bottom.maxY == frame.maxY && bottom.height == frame.height-60)
        let far = NSPoint(x:-5000,y:5000)
        let clamped = PromptDrag.move.frame(from:frame,by:far,in:visible)
        precondition(clamped.maxY == visible.maxY && clamped.minX == visible.minX)
        precondition(PromptDrag.bottom.frame(from:frame,by:far,in:visible).height == PromptDrag.minimumHeight)
        precondition(PromptDrag.top.frame(from:frame,by:far,in:visible).maxY == visible.maxY)
        var follow = FeedFollow()
        let id = UUID()
        let end = FeedViewport(top:600,height:300,content:900)
        let above = FeedViewport(top:420,height:300,content:900)
        let streamed = FeedViewport(top:420,height:300,content:1200)
        follow.moved(from:end,to:above,latest:id,interactive:true)
        precondition(follow.reviewing && follow.anchor == id)
        follow.moved(from:above,to:streamed,latest:UUID(),interactive:false)
        precondition(follow.reviewing && follow.anchor == id)
        follow.moved(from:streamed,to:FeedViewport(top:900,height:300,content:1200),latest:UUID(),interactive:true)
        precondition(!follow.reviewing && follow.anchor == nil)
        follow.moved(from:end,to:FeedViewport(top:500,height:400,content:940),latest:id,interactive:false)
        precondition(!follow.reviewing)
        // Moving about inside the answer I am reading is not looking back. Above it, or in an old answer, it is.
        let reading = FeedViewport(top:700,height:300,content:1500)
        follow.moved(from:reading,to:FeedViewport(top:820,height:300,content:1500),latest:id,interactive:true,start:700)
        precondition(follow.reviewing && follow.within)
        follow.moved(from:reading,to:FeedViewport(top:690,height:300,content:1500),latest:id,interactive:true,start:700)
        precondition(follow.within)
        follow.moved(from:reading,to:FeedViewport(top:500,height:300,content:1500),latest:id,interactive:true,start:700)
        precondition(follow.reviewing && !follow.within)
        follow.pause(at:id); follow.moved(from:above,to:reading,latest:id,interactive:true,start:700)
        precondition(follow.reviewing && !follow.within,"an old answer I opened stays"); follow.resume()
        precondition(!w.promptBlocked)
        // The same call as the round button. It once called itself forever and the question never came.
        w.askToStart()
        precondition(w.consent && !w.trying,"the start button must ask right away")
        w.togglePanel()
        precondition(w.promptBlocked && !w.floating)
        w.panel.show(workspace:w)
        precondition(!w.panel.isVisible)
        w.panel.hide()
        w.sheetChanged(open:true)
        w.consent = false
        precondition(w.promptBlocked)
        w.preparing = "等待系统音频授权…"
        w.sheetChanged(open:false)
        precondition(w.promptBlocked && w.listeningHint == w.preparing)
        w.error = "Test audio error"
        w.preparing = ""
        precondition(w.promptBlocked)
        w.error = nil
        precondition(!w.promptBlocked)
        let originalSource = w.source
        let zoom = SourceApp(id:"us.zoom.xos",name:"Zoom")
        let chrome = SourceApp(id:"com.google.Chrome",name:"Google Chrome")
        let teams = SourceApp(id:"com.microsoft.teams2",name:"Microsoft Teams")
        let clients = [zoom,chrome,teams]
        let zoomCall = SourceCatalog(apps:clients,activity:[zoom.id:.duplex])
        let browserCall = SourceCatalog(apps:clients,activity:[chrome.id:.duplex,zoom.id:.output])
        w.refreshApps(zoomCall)
        precondition(w.source == zoom && w.feed.isEmpty && !w.busy)
        precondition(w.listeningHint.contains("Zoom"))
        try await render(FloatingPrompt(w:w),"zoom-start",width:579,height:778)
        w.refreshApps(browserCall)
        precondition(w.source == chrome && w.sourceTitle.contains("推荐") && w.recordingNote.contains("标签页"))
        try await render(FloatingPrompt(w:w),"web-call",width:465,height:440)
        w.consent = true
        w.refreshApps(zoomCall)
        precondition(w.source == chrome)
        w.consent = false
        w.askAfterCheck()
        precondition(!w.consent)
        try await until("the question after the pre-meeting check") { w.consent }
        w.consent = false
        w.listening = true
        w.refreshApps(zoomCall)
        w.selectSource(.system)
        precondition(w.source == chrome,"never switch during a call")
        w.listening = false
        w.refreshApps(SourceCatalog(apps:clients,activity:[chrome.id:.duplex,teams.id:.duplex]))
        precondition(w.source == nil && w.sourceTitle.contains("多个"))
        w.selectSource(teams)
        w.refreshApps(browserCall)
        precondition(w.source == teams && !w.sourceTitle.contains("推荐"))
        w.refreshApps(SourceCatalog(apps:[chrome],activity:[chrome.id:.duplex]))
        precondition(w.source == nil && w.sourceHint.contains("Teams"),"no global fallback if manual target exits")
        w.refreshApps(zoomCall)
        precondition(w.source == teams)
        w.useAutomaticSource()
        precondition(w.manualSource == nil && w.source == zoom)
        print("PASS cross-app discovery, browser scope, ambiguous calls, consent, capture lock, manual pin and relaunch")
        w.selectSource(.microphone)
        w.refreshApps(zoomCall)
        precondition(w.source == .microphone)
        w.selectSource(zoom)
        w.listening = true
        w.captureFailed("测试连接已断开，请重新开始收音。")
        precondition(!w.busy && w.captureProblem != nil && w.feed.isEmpty)
        w.refreshApps(SourceCatalog(apps:clients,activity:[chrome.id:.duplex]))
        w.refreshApps(zoomCall)
        precondition(w.captureProblem != nil,"the reason stays until I act on it")
        try await render(FloatingPrompt(w:w),"zoom-failed",width:420,height:220)
        w.selectSource(zoom)
        precondition(w.captureProblem == nil)
        w.source = originalSource
        print("PASS floating panel stays behind consent, preparation and errors")
        try await testGrips(w)
        let stream = Workspace(store:store,resource:bank)
        stream.breath = 0
        stream.source = zoom
        stream.listening = true
        stream.autoAnswer = true
        let wasPrepared = stream.preparedOnly
        stream.preparedOnly = true
        stream.heard("We've been working on search relevance.",start:0,final:true)
        stream.heardMine("My own voice",start:0,final:true)
        stream.dialogue.append(Line(.mine,"My reply belongs in context only."))
        stream.heard("We saw a spike in",start:3,final:false)
        let rowID = stream.liveLine!.id
        stream.heard("We saw a spike in traffic last Friday.",start:3,final:true)
        precondition(stream.timeline.count == 2 && stream.timeline.last?.id == rowID && stream.history.isEmpty)
        stream.heard("How would you design a rate limiter?",start:6,final:true)
        let question = stream.lastIncoming!
        precondition(stream.timeline.count == 3 && stream.history.count == 1 && stream.timeline.last?.turn?.lineID == question.id)
        precondition(stream.timeline.last?.turn?.notice == nil)
        stream.heard("The retry policy is still up for discussion.",start:9,final:true)
        precondition(stream.timeline.count == 4 && stream.timeline[2].turn != nil && stream.timeline[3].turn == nil)
        try await render(FloatingPrompt(w:stream),"conversation",width:576,height:698)
        try await render(Root(w:stream),"conversation-room",width:958,height:680)
        let old = stream.timeline[1].line!
        stream.answerLine(old)
        stream.answerLine(old)
        precondition(stream.history.count == 2 && stream.timeline.count == 4 && stream.timeline[1].turn?.question == old.text)
        stream.heard("Assume a global limit of 100 requests per second.",start:11,final:true)
        precondition(stream.selected?.origin == question.text,"manual review must not redirect a new constraint")
        stream.heard("Explain binary search",start:12,final:false)
        let partial = stream.liveLine!
        stream.answerLine(partial)
        stream.heard("Explain binary search.",start:12,final:true)
        precondition(stream.history.count == 4 && stream.timeline.count == 6 && stream.timeline.last?.id == partial.id)
        stream.heard("Our first prototype relied on batch jobs. What would you change?",start:15,final:true)
        precondition(stream.timeline.count == 8 && stream.timeline[6].line?.text == "Our first prototype relied on batch jobs.")
        precondition(stream.timeline[6].turn == nil && stream.timeline[7].turn?.question == "What would you change?")
        stream.heard("You handled that rollout",start:18,final:false)
        let delayedID = stream.liveLine!.id
        try await Task.sleep(for:.seconds(max(stream.delay,1.55)+0.2))
        precondition(stream.timeline.count == 9 && stream.timeline.last?.turn == nil)
        stream.heard("You handled that rollout?",start:18,final:true)
        precondition(stream.timeline.count == 9 && stream.timeline.last?.id == delayedID)
        precondition(stream.timeline.last?.turn?.question == "You handled that rollout?")
        stream.answerLine(old,correction:"What is a hash map?")
        precondition(stream.timeline.count == 9 && stream.timeline[1].line?.text == old.text && stream.timeline[1].turn?.question == "What is a hash map?")
        stream.clearSession()
        precondition(stream.timeline.isEmpty && stream.translation.isEmpty && stream.pinnedTranslation == nil)
        stream.preparedOnly = wasPrepared
        print("PASS continuous speech, revisions, one inline answer per question, manual recovery and reset")
        if CommandLine.arguments.contains("--prompt-only") { return }
        let strong = SpokenPassage.highlighted("RAG requires a 15% improvement.")
        precondition(strong.runs.contains(where:{ $0.foregroundColor != nil }))
        try await render(Root(w:w),"room")
        try await render(FloatingPrompt(w:w),"glass",width:948,height:410)
        w.page = .settings
        try await render(Root(w:w),"preferences")
        w.settingsProvider = .claude
        try await render(Root(w:w),"claude",width:950,height:675)
        w.page = .access
        try await render(Root(w:w),"access",width:950,height:675)
        let testCard = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1200,pixelsHigh:420,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:testCard)
        NSColor.white.setFill()
        NSRect(x:0,y:0,width:1200,height:420).fill()
        let attributes: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:47),.foregroundColor:NSColor.black]
        let prompt = "How would you design a rate limiter?"
        (prompt as NSString).draw(at:CGPoint(x:60,y:300),withAttributes:attributes)
        ("Ignore other text" as NSString).draw(at:CGPoint(x:60,y:70),withAttributes:attributes)
        NSGraphicsContext.restoreGraphicsState()
        let area = ScreenText.drag(CGPoint(x:1220,y:180),CGPoint(x:0,y:-10),in:CGSize(width:1200,height:420))!
        let detected = try ScreenText.extract(testCard.cgImage!,selection:area)
        print("Screen OCR:",detected)
        precondition(detected.normalized == prompt.normalized)
        w.ask(detected,independent:true)
        precondition(w.selected!.suggestion.label == "内置题库")
        w.clearSession()
        print("PASS window crop, OCR, question matching")
        let cropped = ScreenText.crop(testCard.cgImage!,selection:area)!
        let picture = try QuestionPicture.prepare(.frame(cropped))
        precondition(!picture.text.contains("Ignore") && picture.text.normalized == prompt.normalized)
        let demo = Workspace(store:Library(at:temp.appendingPathComponent("demo.json")),resource:bank)
        demo.breath = 0
        try await testQuick(demo,picture:picture)
        try await Task.sleep(for:.milliseconds(350))
        try await render(HStack(spacing:12) {
            FloatingPrompt(w:demo).frame(width:495)
            SideGloss(w:demo).frame(width:335)
        },"aligned",width:842,height:550)
        try await testAligned(demo)
        demo.questionSurface = .floating
        demo.questionDraft.attach(.bytes(picture.jpeg))
        for _ in 0..<100 where demo.questionDraft.loading { try await Task.sleep(for:.milliseconds(50)) }
        try await render(FloatingPrompt(w:demo),"qa",width:420,height:360)
        demo.questionSurface = .room
        try await render(Root(w:demo),"qa-room",width:950,height:675)
        demo.clearSession()
        if CommandLine.arguments.contains("--qa-only") { return }
        w.page = .library
        try await render(Root(w:w),"library",width:950,height:675)
        try await render(EditRecord(w:w,record:Record()),"editor",width:605,height:570)
        try await testKnowledge(w,folder:temp.appendingPathComponent("cards"))
        UserDefaults.standard.set(true,forKey:"showKnowledgeCards")
        w.page = .library
        try await render(Root(w:w),"knowledge",width:950,height:675)
        try await render(UpdateSheet(w:w,update:KnowledgeUpdate(from:[],to:try KnowledgeFolder.read(temp.appendingPathComponent("cards")),folder:"/Users/alex/Notes/Cards")),"knowledge-update",width:675,height:545)
        UserDefaults.standard.set(false,forKey:"showKnowledgeCards")
        w.apply(KnowledgeUpdate(from:w.knowledge.facts,to:KnowledgeFolder(),folder:""))
        w.page = .deck
        try await render(Root(w:w),"deck")
        w.practice(w.cards.first(where:{$0.id=="two-sum"})!)
        precondition(w.selected?.suggestion.kind == .coding)
        try await render(Root(w:w),"coding",width:950,height:675)
        try await render(FloatingPrompt(w:w),"panel",width:720,height:340)
        let personal = Record(type:.pair,title:"What is your favorite project?",tags:"Tell me about your favorite project",body:"[Checked answer]")
        precondition(w.save(personal))
        let story = Record(type:.story,title:"Search relevance",tags:"disagreement conflict",body:"I disagreed with a teammate on the search ranking change. I proposed comparing relevance on 75 labeled queries. We chose the simpler ranker because the two tied on relevance and it ran faster.")
        precondition(w.save(story))
        let saved = try store.load()
        precondition(saved == [story,personal])
        let packageData = try Library.pack(saved)
        let decoded = try Library.unpack(packageData)
        precondition(decoded == saved)
        var conflict = personal
        conflict.id = UUID()
        conflict.body = "Conflicting notes."
        let plan = LibraryMerge(existing:[personal],incoming:[personal,conflict,story])
        precondition(plan.added == [story] && plan.duplicates == 1 && plan.conflicts == [personal.title])
        try await render(ImportSheet(w:w,merge:plan),"merge",width:675,height:545)
        try await render(PreparationSheet(w:w,sourceID:story.id),"prep",width:705,height:595)
        precondition(Preparation.questions(story).count == 16 && Preparation.questions(story).allSatisfy({$0.contains(story.title)}))
        print("PASS local pack and prep sheet")
        w.ask("Tell me about your favorite project.")
        precondition(w.selected?.suggestion.text == personal.body && !w.generating)
        w.autoAnswer = true
        w.listening = true
        w.heard("How would you design",start:0,final:false)
        w.heard("How would you design a rate limiter?",start:0,final:false)
        w.heard("How would you design a rate limiter?",start:0,final:true)
        try await Task.sleep(for:.milliseconds(350))
        precondition(w.selected?.suggestion.label == "内置题库")
        precondition(w.history.count == 3 && w.captionLog.count == 1)
        w.listening = false
        if w.hasModel {
            w.ask("Tell me about a time you disagreed with a teammate.")
            // The story is only close, so it waits as a stand-in. An opener comes first.
            precondition(w.generating && w.selected!.suggestion.text == Engine.example,"\(w.selected!.suggestion)")
            w.ask("Tell me about a time you disagreed with a teammate.",fresh:true)
            try await wait(w)
            print("Behavioral",w.selected!.suggestion.label,w.selected!.suggestion.text)
            precondition(w.selected!.suggestion.hits.first?.record.id == story.id)
            w.preparedOnly = true
            w.ask("Explain the role of a write-ahead log.",independent:true)
            precondition(!w.generating && w.selected!.suggestion.label.contains("通用思路") && w.selected!.suggestion.text.sentences.count >= 2)
            w.preparedOnly = false
            w.ask("Explain the role of a write-ahead log.",independent:true)
            try await wait(w)
            print("Technical",w.selected!.suggestion.label,w.selected!.suggestion.text)
            precondition(w.selected!.latency != nil)
            w.ask("Write a Python function to test if a string is a palindrome.",independent:true)
            try await wait(w)
            print("Coding",w.selected!.suggestion.label,w.selected!.suggestion.text)
            precondition(w.selected!.suggestion.kind == .coding && w.selected!.suggestion.label.contains("未运行"))
            w.ask("How can we measure retrieval quality?",independent:true)
            w.ask("What is your favorite project?")
            try await Task.sleep(for:.milliseconds(600))
            precondition(w.selected?.suggestion.text == personal.body)
        }
        w.clearSession()
        precondition(w.history.isEmpty && w.captionLog.isEmpty && w.records.count == 2)
        w.source = .system
        w.listening = true
        w.heard("Can you give me a brief introduction?",start:0,final:true)
        precondition(w.selected?.suggestion.kind == .behavioral && !w.generating && w.selected!.suggestion.text.contains("software engineering"))
        print("PASS live introduction:", w.selected!.suggestion.text)
        w.stop()
        w.clearSession()
        w.includeMe = true
        w.setting = .group
        w.listening = true
        w.heardMine("What about dropping the search box?",start:0,final:true)
        w.heard("The pilot needs to ship on Friday. Search is useful but the index is still failing.",start:0,final:true)
        try await Task.sleep(for:.seconds(w.delay+0.2))
        precondition(w.history.isEmpty && w.dialogue.count == 2)
        precondition(w.dialogue.lines.first?.voice == .mine)
        w.joinDiscussion()
        try await wait(w)
        let parts = w.selected!.contribution!
        print("Group:",parts)
        if w.hasModel { precondition(!parts.say.isEmpty && !parts.recap.isEmpty && !parts.ask.isEmpty) }
        precondition(w.dialogue.count == 2)
        try await render(Root(w:w),"discussion",width:950,height:675)
        try await render(FloatingPrompt(w:w),"suggestion",width:720,height:340)
        w.heard("I’d love to hear your thoughts on this.",start:5.0,final:true)
        try await Task.sleep(for:.milliseconds(300))
        precondition(w.selected!.automatic && w.history.count == 2)
        let first = w.selected!.id
        w.heard("What would you cut from the pilot?",start:8,final:true)
        try await Task.sleep(for:.milliseconds(310))
        precondition(w.history.count == 3)
        try await wait(w)
        print("Auto reply:",w.selected!.suggestion.text)
        if w.hasModel {
            precondition(w.history.first(where:{$0.id==first})?.latency != nil)
            precondition(w.selected!.latency != nil)
        }
        w.stop()
        precondition(w.dialogue.count == 4)
        w.clearSession()
        w.setting = .coffee
        w.input = "I switched from applied research to an infrastructure role because I wanted to see my work used in production."
        w.joinDiscussion()
        try await wait(w)
        print("Coffee:",w.selected!.contribution!)
        precondition(w.input.isEmpty && w.dialogue.count == 1)
        w.clearSession()
        w.setting = .faculty
        w.input = "The current results look promising, but our dataset only covers English and there is a lot of annotation noise."
        w.joinDiscussion()
        try await wait(w)
        print("Professor:",w.selected!.contribution!)
        precondition(w.dialogue.count == 1)
        try await testAPI(w)
        try await testClaude(w)
        try await testLiveFlow(w)
        w.selected = w.history[1]
        try await render(FloatingPrompt(w:w),"feed",width:504,height:491)
        w.listening = true
        w.liveText = "And how would you test it?"
        w.selected = w.history.first
        try await render(FloatingPrompt(w:w),"feed-live",width:504,height:491)
        w.translation = "假设每个客户端每秒最多发送 100 个请求。"
        try await render(SideGloss(w:w),"side",width:340,height:491)
        try await render(Root(w:w),"room-live",width:1090,height:760)
        var sample = w.history[0]
        sample.suggestion.text = "I’d use a token bucket per client, stored in Redis so every server sees the same count. Each request takes one token, and the bucket refills at a fixed rate, which allows short bursts. A retry is just another request, so it spends a token too. If the bucket is empty, we return 429 with a Retry-After header. The trade-off is one extra network hop per request."
        sample.more = ""
        w.history[0] = sample
        w.selected = sample
        w.dialogue.append(Line(.mine,"So I would use a token bucket for each client and keep it in Redis so all servers share the count."))
        precondition(w.spoken(sample,sentences:SpokenPassage.lines(sample.suggestion.text)) == [0],"said sentence tracked")
        try await render(FloatingPrompt(w:w),"feed-narrow",width:420,height:470)
        try await render(FloatingPrompt(w:w),"feed-wide",width:640,height:560)
        try await testRevisionSafety(w)
        try await testBeta(w)
        try await testReview(w)
        try await testEarly(w)
        try await testKeys(w)
        try await testInterview(w,store:store)
        try await testPreflight(w)
        try await testPhone(w)
        try await testNothingLeft(w,save:temp)
        try await renderPhone(w,in:temp)
        w.practice(w.cards.first { $0.id == "two-sum" }!)
        try await render(FloatingPrompt(w:w),"beta-code",width:504,height:491)
        w.listening = false
        w.cloud = nil
        w.clearSession()
        if w.hasModel {
            let draft = try await Preparation.draft(Preparation.questions(story)[1],source:story,background:nil,cloud:nil)
            precondition(!draft.active && draft.needsReview == true && draft.draftSource == story.id && !draft.body.trimmed.isEmpty)
            print("PASS local prep",draft.body.clipped(150))
        }
        print("PASS integration")
    }
    @MainActor static func wait(_ w: Workspace) async throws {
        for _ in 0..<200 where w.generating { try await Task.sleep(for:.milliseconds(100)) }
        precondition(!w.generating)
    }
}
