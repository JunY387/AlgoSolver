import AppKit
import Network
import SwiftUI
import Vision

/// Both ends in one process, over a real encrypted connection on this Mac.
extension Integration {
    @MainActor static func until(_ what: String,_ seconds: Double = 8,_ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            precondition(Date() < end,"timed out: \(what)")
            try await Task.sleep(for:.milliseconds(20))
        }
    }
    @MainActor static func testPhone(_ w: Workspace) async throws {
        let wasOn = UserDefaults.standard.bool(forKey:"phonePrompt")
        defer { UserDefaults.standard.set(wasOn,forKey:"phonePrompt") }
        let cloud = w.cloud
        w.cloud = nil
        defer { w.cloud = cloud }
        w.clearSession()
        w.practice(w.cards.first { $0.id == "two-sum" }!)
        let other = Line(.other,"We store everything in one region today.",time:Date().addingTimeInterval(1))
        w.dialogue.append(other)
        w.listening = true
        if !w.floating { w.togglePanel() }

        w.phone.local = true
        w.phone.turnOn(w)
        let key = w.phone.key!
        precondition(PairKey(key.link) == key && PairKey(key.grouped.lowercased()) == key,"code survives the link and typing")
        // A phone with another code finds the Mac's port and still gets nothing.
        try await until("listening") { w.phone.status == .waiting && (w.phone.port ?? .any) != .any }
        var saved: PairKey?
        let phone = PhoneClient(key:nil) { saved = $0; return true }
        phone.address = .hostPort(host:"127.0.0.1",port:w.phone.port!)
        precondition(phone.stage == .unpaired && !phone.pair("not a code") && saved == nil)
        precondition(phone.pair(key.link) && saved == key)
        try await until("connected") { phone.stage == .connected && w.phone.connected }
        // The first phone to turn up takes the prompt.
        try await until("rows") { phone.rows.count == w.timeline.count && !phone.rows.isEmpty }
        precondition(!w.floating && w.away && w.seat == .phone)
        let turn = w.selected!
        precondition(phone.state.listening && phone.rows.last?.text == other.text)
        precondition(phone.rows.contains { $0.id == phone.state.reading && $0.answer?.text == turn.suggestion.text })

        precondition(w.phone.cipher == PhoneLink.cipher,"a new key for every connection")

        // Speech and a growing answer arrive as they change.
        let next = Line(.other,"How would you shard it?",time:Date().addingTimeInterval(2))
        w.dialogue.append(next)
        try await until("new passage") { phone.rows.last?.text == next.text }
        precondition(phone.rows.last?.mark == .question)
        w.history[0].more = "First addition."
        try await until("longer answer") { phone.rows.contains { $0.answer?.more == "First addition." } }

        // 短 on the phone shortens the answer on the Mac, and 还原 brings it back.
        let full = turn.suggestion.text
        phone.shorter(turn.id)
        try await until("shortened",30) { phone.rows.contains { $0.answer?.shortened == true && $0.answer?.writing == false } }
        phone.shorter(turn.id)
        try await until("restored") { phone.rows.contains { $0.answer?.id == turn.id && $0.answer?.text == full && $0.answer?.shortened == false } }

        try await testSwitch(w,phone)

        // Going back to an answer never asks for a new one.
        let count = w.history.count
        w.selected = nil
        phone.show(phone.rows.last { $0.answer != nil }!.id)
        try await until("shown") { w.selected?.id == turn.id && phone.state.cause == .opened }
        precondition(w.history.count == count)
        // Stopping leaves the conversation on the phone, and nothing pops up here.
        w.stop()
        precondition(!w.floating && w.away && !phone.rows.isEmpty)
        phone.stop()
        try await until("phone gone") { !w.phone.connected }
        precondition(!w.floating && w.away && phone.rows.isEmpty)
        // With nothing left to show, the next meeting is on the Mac again.
        w.clearSession()
        w.claimSeat(); w.openHere()
        precondition(w.seat == .mac && !w.away && w.floating,"the next round opens here")
        w.togglePanel()

        // A new code locks the old phone out.
        w.phone.renew()
        precondition(w.phone.key != key)
        try await until("listening again") { (w.phone.port ?? .any) != .any }
        let address = NWEndpoint.hostPort(host:"127.0.0.1",port:w.phone.port!)
        phone.address = address
        phone.start()
        try await Task.sleep(for:.seconds(2))
        precondition(phone.stage == .searching && !w.phone.connected)
        phone.stop()
        try await refuse(address)
        w.phone.turnOff()
        precondition(w.phone.status == .off)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relay-key-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file = folder.appendingPathComponent("phone.json")
        func host() -> PhoneHost { let host = PhoneHost(beside:folder.appendingPathComponent("library.json")); host.local = true; host.turnOn(w); return host }
        let first = host()
        let rights = try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? Int
        precondition(first.key != nil && first.notice == nil && rights == 0o600)
        first.turnOff()
        let again = host()
        precondition(again.key == first.key && again.notice == nil)
        again.turnOff()
        try Data("broken".utf8).write(to:file)
        let third = host()
        precondition(third.key != nil && third.key != first.key && third.notice != nil,"a lost pairing is not hidden")
        third.turnOff()
        w.clearSession()
        for i in 0..<200 { w.dialogue.append(Line(i % 2 == 0 ? .other : .practice,"Point number \(i) about the storage team.",time:Date().addingTimeInterval(Double(i)*30))) }
        precondition(w.phoneRows.isEmpty)
        w.phoneArrived()
        precondition(w.seat == .phone)
        let sent = w.phoneRows
        precondition(w.timeline.count > 90 && (60..<90).contains(sent.count) && sent.last?.id == w.timeline.last?.id,"a long meeting stays short on the phone")
        w.clearSession()
        w.phoneLeft()
        try await testParked(w)
        w.clearSession()
        print("PASS phone: pairing, live rows, 短 and 还原, one place at a time, new code, wrong key")
    }
    private static func panels() -> Int { NSApp.windows.filter { $0.isVisible && $0 is NSPanel }.count }
    /// Back and forth from both ends, with the phone lost and the sound broken in between.
    @MainActor private static func testSwitch(_ w: Workspace,_ phone: PhoneClient) async throws {
        func say(_ text: String) { w.dialogue.append(Line(.other,text,time:Date().addingTimeInterval(3))) }
        func has(_ text: String) -> Bool { phone.rows.contains { $0.text == text } }
        func onMac() -> Bool { w.seat == .mac && w.floating && panels() == 1 && !w.away }
        func onPhone() -> Bool { w.seat == .phone && !w.floating && panels() == 0 && w.away && !phone.rows.isEmpty && phone.state.here }
        let empty = PhoneState(here:false)
        try await until("starts on the phone") { onPhone() }

        // The button on the phone empties the phone before the Mac shows anything.
        var began = Date()
        phone.give()
        precondition(phone.rows.isEmpty && phone.state == empty && !w.floating)
        try await until("on the Mac") { onMac() }
        let back = Date().timeIntervalSince(began)
        // What is said now never reaches the phone.
        say("Only for the Mac.")
        w.history[0].more = "Second addition."
        try await Task.sleep(for:.milliseconds(400))
        precondition(phone.rows.isEmpty && phone.state == empty && phone.stage == .connected && w.phoneRows.isEmpty)

        // The other button brings it here, with everything said meanwhile.
        w.toggleSide()
        precondition(panels() == 2)
        began = Date()
        phone.take()
        try await until("on the phone") { onPhone() && has("Only for the Mac.") }
        let there = Date().timeIntervalSince(began)
        precondition(!w.sideOpen)

        // The shortcut does both.
        began = Date()
        w.press(.move)
        precondition(onMac())
        try await until("phone empty") { phone.rows.isEmpty && phone.state == empty }
        let clear = Date().timeIntervalSince(began)
        w.press(.move)
        precondition(!w.floating && panels() == 0 && w.away)
        try await until("phone again") { onPhone() }
        // Faster than the connection, and both ends at once, still ends in one place.
        for _ in 0..<7 { w.press(.move) }
        phone.give()
        try await until("settled on the Mac") { onMac() && phone.rows.isEmpty && phone.state == empty }
        try await Task.sleep(for:.milliseconds(300))
        precondition(onMac() && phone.rows.isEmpty)

        // A phone that comes back does not take what I moved here.
        phone.stop()
        try await until("gone") { !w.phone.connected }
        phone.start()
        try await until("back") { phone.stage == .connected && w.phone.showing }
        precondition(onMac() && phone.rows.isEmpty && phone.state == empty)
        // Without a phone the shortcut says why nothing happens.
        phone.stop()
        try await until("gone again") { !w.phone.connected }
        w.press(.move)
        precondition(onMac() && w.seatNote == "手机没有连接")
        phone.start()
        try await until("back again") { phone.stage == .connected && w.phone.showing }

        // A lost phone leaves both screens empty, and the Mac waits to be asked.
        w.press(.move)
        try await until("over there") { onPhone() }
        phone.stop()
        precondition(phone.rows.isEmpty && phone.state == PhoneState(),"nothing for the app switcher")
        try await until("lost") { !w.phone.connected }
        try await Task.sleep(for:.milliseconds(300))
        precondition(w.away && !w.floating && panels() == 0)
        phone.start()
        try await until("found") { onPhone() }
        phone.stop()
        try await until("lost again") { !w.phone.connected }
        w.togglePanel()
        precondition(onMac(),"⌥Space brings it back without the phone")
        phone.start()
        try await until("parked") { phone.stage == .connected && phone.state == empty && w.phone.showing }

        // Starting to listen opens the prompt where the conversation is, and the answer keys work either way.
        w.press(.move)
        try await until("ready") { onPhone() }
        w.claimSeat(); w.openHere()
        precondition(onPhone() && w.keysMatter,"nothing opens here while the phone has it")
        // ⌥Space brings it back even when a sheet stands in the way, and shows that sheet.
        w.editor = Record(type:.pair,title:"How would you shard it?",body:"By customer.")
        w.togglePanel()
        precondition(w.seat == .mac && w.floating && w.promptBlocked && !w.away)
        w.editor = nil
        w.press(.move)
        // Sent back at the very moment the connection drops. The Mac never hears it, so the phone says it again.
        try await until("before the drop") { onPhone() }
        phone.give(); w.phone.renewConnection()
        precondition(phone.rows.isEmpty && w.seat == .phone)
        try await until("dropped",3) { phone.stage != .connected }
        var leaked = false
        let watch = phone.$rows.sink { if !$0.isEmpty { leaked = true } }
        try await until("listening after the drop") { (w.phone.port ?? .any) != .any }
        phone.address = .hostPort(host:"127.0.0.1",port:w.phone.port!)
        try await until("heard the second time") { onMac() && phone.stage == .connected }
        watch.cancel()
        precondition(!leaked && phone.rows.isEmpty,"the phone shows nothing again after I sent it back")

        // When the sound breaks off the phone says so, and the Mac still shows nothing.
        w.press(.move)
        try await until("ready for the failure") { onPhone() }
        let resume = w.resume
        w.resume = {}
        defer { w.resume = resume }
        w.captureFailed("测试连接已断开")
        try await until("problem on the phone") { phone.state.caption == "测试连接已断开" }
        precondition(onPhone())
        w.listening = true

        // A connection that breaks without a word: the text stays for a moment, and goes if the Mac does not come back.
        defer { PhoneLink.keeps = 10 }
        func cut(comesBack: Bool) async throws {
            w.phone.renewConnection()
            try await until("cut",3) { phone.stage != .connected }
            try await until("listening") { (w.phone.port ?? .any) != .any }
            phone.address = .hostPort(host:"127.0.0.1",port:comesBack ? w.phone.port! : 1)
        }
        PhoneLink.keeps = 4
        try await cut(comesBack:true)
        precondition(!phone.rows.isEmpty)
        try await until("connected before it runs out",3) { phone.stage == .connected && onPhone() }
        PhoneLink.keeps = 0.5
        try await cut(comesBack:false)
        try await until("expired",3) { phone.rows.isEmpty && phone.state == PhoneState() }
        phone.stop()
        phone.address = .hostPort(host:"127.0.0.1",port:w.phone.port!)
        phone.start()
        try await until("home") { onPhone() }
        print(String(format:"PASS switch: phone to Mac %.0f ms, Mac to phone %.0f ms, phone empty after %.0f ms",back*1000,there*1000,clear*1000))
    }
    /// The small window for typing a question can hold words from the conversation, so it closes with the rest.
    /// A process of its own, which ends here: without a running app the run loop does not go on after such a window.
    @MainActor static func testQuestionWindow(_ w: Workspace) async throws {
        w.dialogue.append(Line(.other,"How would you shard it?"))
        w.listening = true
        w.togglePanel()
        // Opened as a click would open it, because it holds up whatever opened it.
        Timer.scheduledTimer(withTimeInterval:0.01,repeats:false) { _ in
            MainActor.assumeIsolated {
                w.enterQuestion(w.lastIncoming)
                precondition(w.history.isEmpty && !w.floating && panels() == 0 && w.away && NSApp.modalWindow == nil)
                print("PASS the typed question closes when the prompt moves")
                exit(0)
            }
        }
        try await until("asking") { NSApp.modalWindow != nil }
        try await Task.sleep(for:.milliseconds(200))
        precondition(w.history.isEmpty)
        w.leaveMac()
        try await Task.sleep(for:.seconds(3))
        fatalError("still open")
    }
    /// Listens in as a phone and keeps every word that is sent to it.
    @MainActor private static func testParked(_ w: Workspace) async throws {
        w.clearSession()
        w.phone.local = true
        w.phone.turnOn(w)
        defer { w.phone.turnOff(); w.stop() }
        try await until("listening") { w.phone.status == .waiting && (w.phone.port ?? .any) != .any }
        var heard: [MacMessage] = []
        let channel = PhoneChannel<MacMessage,PhoneMessage>(NWConnection(to:.hostPort(host:"127.0.0.1",port:w.phone.port!),using:PhoneLink.parameters(w.phone.key!,nearby:false)),limit:4_000_000)
        channel.opened = { channel.send(.hello(version:PhoneLink.version)) }
        channel.received = { heard.append($0) }
        channel.start()
        defer { channel.close() }
        func words() -> String { String(decoding:try! JSONEncoder().encode(heard),as:UTF8.self) }
        func updates() -> Int { heard.filter { if case .update = $0 { true } else { false } }.count }
        let beat = Task { while !Task.isCancelled { channel.send(.beat); try await Task.sleep(for:.seconds(1)) } }
        defer { beat.cancel() }
        w.listening = true
        w.dialogue.append(Line(.other,"How does a database index work?"))
        try await until("the phone has it") { words().contains("database index") }
        channel.send(.give)
        try await until("back on the Mac") { w.seat == .mac && w.floating }
        try await until("told so") { if case .update(let last)? = heard.last(where:{ if case .update = $0 { true } else { false } }) { !last.state.here && last.order == [] } else { false } }
        let before = updates()
        heard = []
        for i in 0..<8 {
            w.dialogue.append(Line(.other,"Secret number \(i)?"))
            w.liveText = "secret \(i)"
            w.ask("Secret question \(i)?",automatic:true,spoken:true)
            try await Task.sleep(for:.milliseconds(120))
        }
        try await Task.sleep(for:.seconds(1.7))
        precondition(before > 0 && updates() == 0 && heard.contains(.beat) && !words().lowercased().contains("secret"),"a parked phone hears nothing but the heartbeat")
        print("PASS a parked phone is sent nothing at all")
    }
    /// What the two screens show while the conversation is on the other one: the same picture whatever was said.
    @MainActor static func testNothingLeft(_ w: Workspace,save folder: URL?) async throws {
        let cloud = w.cloud
        w.cloud = nil
        defer { w.cloud = cloud }
        func picture<V: View>(_ view: V,_ size: NSSize,_ name: String = "") async throws -> NSBitmapImageRep {
            let host = NSHostingView(rootView:view.frame(width:size.width,height:size.height))
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(700))
            host.displayIfNeeded()
            let picture = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:picture)
            if let folder, !name.isEmpty { try picture.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name + ".png")) }
            return picture
        }
        func same(_ a: NSBitmapImageRep,_ b: NSBitmapImageRep) -> Bool {
            a.bytesPerPlane == b.bytesPerPlane && memcmp(a.bitmapData!,b.bitmapData!,a.bytesPerPlane) == 0
        }
        func read(_ picture: NSBitmapImageRep) throws -> [String] {
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans","en-US"]
            try VNImageRequestHandler(cgImage:picture.cgImage!).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        func talk(_ question: String,_ answer: String,_ said: String) {
            w.clearSession()
            w.practice(w.cards.first { $0.id == "two-sum" }!)
            w.history[0].question = question
            w.history[0].suggestion.text = answer
            w.selected = w.history[0]
            w.dialogue.append(Line(.other,said))
            w.listening = true
            w.liveText = said
            w.startedAt = nil
        }
        let main = NSSize(width:1100,height:760), hand = NSSize(width:402,height:780)
        let first = ("How would you shard it?","I would split the orders by customer first.","We run everything in one region today.")
        let second = ("What is a race condition?","Two threads touch the same value at once.","Tell me about the hardest bug you have fixed.")
        func screens(_ name: String = "") async throws -> [NSBitmapImageRep] {
            var all = [NSBitmapImageRep]()
            for page in [Page.room,.recent,.deck] { w.page = page; all.append(try await picture(Root(w:w),main,page == .room ? name : "")) }
            return all
        }
        // The check itself has to be able to see a conversation.
        talk(first.0,first.1,first.2)
        let open = try await screens("mac-open")
        talk(second.0,second.1,second.2)
        let other = try await screens()
        precondition(!same(open[0],other[0]) && !same(open[1],open[0]))
        let seen = try read(open[0]).joined(separator:" ")
        precondition(seen.contains("customer") && seen.contains("region"),"the reader works: \(seen)")
        let draft = Record(type:.pair,title:"How would you shard it?",body:"I would split the orders by customer first.")
        let sheet = try await picture(EditRecord(w:w,record:draft),NSSize(width:640,height:560),"sheet-open")
        let typed = try read(sheet)
        precondition(typed.contains { $0.contains("customer") })

        w.readerOpen = true; w.checking = true
        w.leaveMac()
        precondition(w.away && !w.readerOpen && !w.checking,"other windows close as well")
        talk(first.0,first.1,first.2)
        precondition(w.away)
        let hidden = try await screens("mac-away")
        talk(second.0,second.1,second.2)
        let again = try await screens()
        for shot in hidden + again { precondition(same(shot,hidden[0]),"the window is the same whatever was said and whichever page was open") }
        let left = try read(hidden[0])
        precondition(left.joined().filter { $0.isLetter && $0.isASCII }.isEmpty && left.contains { $0.contains("切回电脑") },"only the way back: \(left)")
        let covered = try await picture(EditRecord(w:w,record:draft),NSSize(width:640,height:560),"sheet-away")
        let under = try read(covered)
        precondition(under.joined().filter { $0.isLetter && $0.isASCII }.isEmpty && under.contains { $0.contains("切回电脑") },"the sheet shows only the way back: \(under)")
        precondition(w.panel.isVisible == false && panels() == 0)
        // Two problems at once are both named, and still nothing else is.
        let resume = w.resume
        w.resume = {}
        w.captureFailed("声音断了")
        let broken = try read(try await picture(Root(w:w),main)).joined()
        precondition(broken.contains("手机断开") && broken.filter { $0.isLetter && $0.isASCII }.isEmpty,"both problems: \(broken)")
        w.stop(); w.resume = resume

        // The phone, empty from the start and emptied by the switch, looks the same.
        w.phone.local = true
        w.phone.turnOn(w)
        defer { w.phone.turnOff(); w.stop(); w.clearSession(); w.phoneLeft() }
        try await until("listening") { w.phone.status == .waiting && (w.phone.port ?? .any) != .any }
        let link = PhoneClient(key:nil) { _ in true }
        defer { link.stop() }
        link.address = .hostPort(host:"127.0.0.1",port:w.phone.port!)
        link.pair(w.phone.key!.link)
        try await until("there") { !link.rows.isEmpty }
        let full = try read(try await picture(PhoneRoot(link:link),hand,"phone-open")).joined(separator:" ")
        precondition(full.contains("same value"),"the reader works on the phone: \(full)")
        link.give()
        let parked = try await picture(PhoneRoot(link:link),hand,"phone-parked")
        let words = try read(parked).joined()
        precondition(words.filter { $0.isLetter && $0.isASCII }.isEmpty && words.contains("切到手机"),"only the way back: \(words)")
        link.take()
        try await until("there again") { !link.rows.isEmpty }
        talk(first.0,first.1,first.2)
        try await until("the other talk") { link.rows.contains { $0.answer?.text.contains("customer") == true } }
        w.press(.move)
        try await until("empty") { link.rows.isEmpty && !link.state.here }
        let emptied = try await picture(PhoneRoot(link:link),hand)
        precondition(same(parked,emptied),"the phone is the same whatever was said")
        print("PASS nothing of the conversation is left on the screen it moved away from")
    }
    /// The right name with the wrong secret must fail in the handshake.
    @MainActor private static func refuse(_ endpoint: NWEndpoint) async throws {
        var ended = false, opened = false
        let channel = PhoneChannel<MacMessage,PhoneMessage>(NWConnection(to:endpoint,using:PhoneLink.parameters(.random(),nearby:false)),limit:64_000)
        channel.opened = { opened = true }
        channel.closed = { ended = true }
        channel.start()
        // Sooner than the silence limit, so it was the handshake that said no.
        try await until("refused",3) { ended }
        precondition(!opened,"a wrong key never gets a connection")
    }
    /// The phone's screens at the size of an iPhone, fed over the real connection. Drawn on the Mac, so system
    /// parts such as the status bar and the keyboard are missing.
    @MainActor static func renderPhone(_ w: Workspace,in folder: URL) async throws {
        let size = NSSize(width:402,height:780), wide = NSSize(width:780,height:360)
        let cloud = w.cloud, wasOn = UserDefaults.standard.bool(forKey:"phonePrompt")
        w.cloud = nil
        defer { w.cloud = cloud; UserDefaults.standard.set(wasOn,forKey:"phonePrompt") }
        w.clearSession()
        var windows: [NSWindow] = []
        func show(_ link: PhoneClient,_ size: NSSize) -> NSView {
            let compact = size.width > size.height
            let host = NSHostingView(rootView:PhoneRoot(link:link).environment(\.verticalSizeClass,compact ? .compact : .regular).frame(width:size.width,height:size.height))
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
            window.contentView = host
            window.isReleasedWhenClosed = false
            windows.append(window)
            return host
        }
        func save(_ view: NSView,_ name: String) async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(900))
            view.displayIfNeeded()
            let picture = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:picture)
            try picture.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("phone-\(name).png"))
        }
        defer { for window in windows { window.contentView = nil; window.close() } }
        let link = PhoneClient(key:nil) { _ in true }
        let tall = show(link,size)
        try await save(tall,"pairing")
        w.phone.local = true
        w.phone.turnOn(w)
        try await until("listening") { w.phone.status == .waiting && (w.phone.port ?? .any) != .any }
        let button = NSHostingView(rootView:PhonePairing(w:w,phone:w.phone,showCode:true))
        button.frame.size = button.fittingSize
        try await save(button,"mac-code")
        link.address = .hostPort(host:"127.0.0.1",port:w.phone.port!)
        link.pair(w.phone.key!.link)
        try await until("connected") { link.stage == .connected }
        link.take()
        try await until("here") { w.seat == .phone && link.state.here }
        try await save(tall,"waiting")
        w.listening = true
        let start = Date().addingTimeInterval(-60)
        w.dialogue.append(Line(.other,"Thanks for joining. I lead the storage team, and we look after a few hundred internal services.",time:start))
        w.dialogue.append(Line(.other,"Most of them started on PostgreSQL, and some have grown quite a lot since then.",time:start.addingTimeInterval(20)))
        let asked = Line(.other,"How does a database index work?",time:start.addingTimeInterval(40))
        w.dialogue.append(asked)
        w.answerLine(asked)
        try await until("answer") { link.rows.contains { $0.id == link.state.reading && $0.answer?.text.isEmpty == false } }
        try await save(tall,"reading")
        let side = show(link,wide)
        try await save(side,"wide")
        w.history[0].more = "One more thing. If most queries read the same few columns, I can put those columns in the index too. Then the database doesn't touch the table at all."
        w.invited = [w.history[0].id]
        for text in ["Right, that makes sense.","And you mentioned writes a moment ago, so I'm curious how you'd notice that an index is slowing them down."] {
            w.dialogue.append(Line(.other,text))
        }
        try await until("longer") { link.rows.last?.text.contains("curious") == true }
        try await save(tall,"longer")
        w.ask("Given an array of integers and a target, return the two indices that add up to it.",spoken:true)
        try await until("code") { link.rows.contains { $0.id == link.state.reading && $0.answer?.text.contains("```") == true } }
        try await save(tall,"code")
        link.give()
        try await save(tall,"parked")
        try await save(side,"parked-wide")
        link.take()
        try await until("content again") { !link.rows.isEmpty }
        w.phone.turnOff()
        try await until("cut off") { link.stage == .searching }
        try await save(tall,"cut-off")
        link.stop()
        w.stop()
        w.clearSession()
        w.phoneLeft()
        print("PASS phone screens")
    }
    /// Plays a short conversation to a real phone or the simulator: .build/TestUI --phone-demo
    @MainActor static func phoneDemo(_ w: Workspace) async throws {
        w.cloud = nil
        w.phone.local = !CommandLine.arguments.contains("--announce")
        w.phone.turnOn(w)
        try await until("listening") { (w.phone.port ?? .any) != .any }
        print("PAIR",w.phone.key!.link,"PORT",w.phone.port!)
        let script: [(Voice,String)] = [
            (.other,"Thanks for joining. I lead the storage team, and we look after a few hundred internal services."),
            (.other,"Most of them started on PostgreSQL, and some have grown quite a lot since then."),
            (.other,"How does a database index work?"),
            (.mine,"It's like the index at the back of a book. The database can jump to the right place."),
            (.other,"Right, that makes sense."),
            (.other,"What is the difference between precision and recall?"),
        ]
        var start = 0.0
        while true {
            w.clearSession()
            w.listening = true
            for (voice,text) in script {
                try await Task.sleep(for:.seconds(2.5))
                var said = ""
                start += 10
                for word in text.split(separator:" ") {
                    said += (said.isEmpty ? "" : " ") + word
                    if voice == .other { w.heard(said,start:start,final:false) } else { w.heardMine(said,start:start,final:false) }
                    try await Task.sleep(for:.milliseconds(120))
                }
                if voice == .other { w.heard(said,start:start,final:true) } else { w.heardMine(said,start:start,final:true) }
                print(voice.rawValue,text,"| phone",w.phone.connected,"| rows",w.phoneRows.count)
            }
            try await Task.sleep(for:.seconds(45))
        }
    }
}
