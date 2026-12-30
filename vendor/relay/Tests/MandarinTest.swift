import SwiftUI

extension Integration {
    /// The same conversation in Chinese: what is heard, what stands on screen at once, what is sent, and a change of language in the middle.
    @MainActor static func testMandarin(_ w:Workspace) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ClaudeProtocol.self]
        let session = URLSession(configuration:cfg)
        let auto = w.autoAnswer, include = w.includeMe, source = w.source, early = w.prepareEarly, patience = w.patience, resume = w.resume, setting = w.setting
        var clock = 40_000.0, resumed = 0
        w.resume = { resumed += 1 }
        defer {
            w.stop(); w.speak(.english); w.resume = resume; w.patience = patience; w.setting = setting
            w.autoAnswer = auto; w.includeMe = include; w.source = source; w.prepareEarly = early; w.cloud = nil; w.clearSession()
        }
        func reset(_ mode:String = "reply",_ reply:String = "",library:Bool = false) throws {
            w.clearSession(); w.cloud = try CloudClient(key:mode,model:.opus,useLibrary:library,session:session)
            w.source = .system; w.listening = true; w.includeMe = false; w.autoAnswer = true; w.prepareEarly = false; w.setting = .interview
            ClaudeProtocol.sent = []; ClaudeProtocol.reply = reply; clock += 5
        }
        func say(_ text:String) { clock += 5; w.heard(text,start:clock,final:true) }
        w.speak(.chinese)
        precondition(w.tongue == .chinese && Listening.stored == .chinese && resumed == 0 && !w.restarting,"nothing was listening, so nothing begins again")

        // No question mark, spaces in between, and an acknowledgment that wants nothing.
        let answer = "我最大的缺点是一开始容易想得太多。现在我会先定一个小目标，做完再改。"
        try reset("late",answer)
        say("嗯 ，好的 ，明白了 。")
        precondition(w.history.isEmpty,"an acknowledgment gets no answer")
        say("你最大的 缺点是什么")
        precondition(w.history.count == 1 && w.selected?.question == "你最大的缺点是什么" && w.selected?.suggestion.text == Mandarin.opener(.behavioral),"at once: \(w.selected?.suggestion.text ?? "nothing")")
        try await settle(w)
        precondition(w.selected?.suggestion.text.hasSuffix(answer) == true && w.selected?.suggestion.kind == .behavioral && w.selected?.issue == nil,w.selected?.suggestion.text ?? "")
        precondition(ClaudeProtocol.sent.last!.contains("Simplified Chinese") && ClaudeProtocol.sent.last!.contains("你最大的缺点是什么") && !ClaudeProtocol.sent.last!.contains("double square brackets"))
        // More of it goes on in Chinese, below what I have been reading.
        ClaudeProtocol.reply = "比如上个学期的项目，我先做了一个能用的版本。"
        say("能再说详细一点吗")
        try await settle(w)
        precondition(w.history.count == 1 && w.selected?.more == Mandarin.deeper + ClaudeProtocol.reply && ClaudeProtocol.sent.last!.contains("Simplified Chinese"),w.selected?.more ?? "")

        // An answer of mine that is prepared in English is not read out in a Chinese conversation.
        try reset("reply","我最喜欢的项目是一个地图应用。")
        w.ask("What is your favorite project?")
        try await settle(w)
        precondition(w.selected?.suggestion.text.contains("地图应用") == true && w.selected?.suggestion.text.contains("Checked answer") == false,w.selected?.suggestion.text ?? "")
        // With prepared material alone it is the closest I have, and nothing is sent.
        let prepared = w.preparedOnly
        w.preparedOnly = true
        try reset()
        say("你最骄傲的是哪个项目")
        precondition(!w.hasOutputInProgress && ClaudeProtocol.sent.isEmpty && w.selected?.suggestion.generate == false && !w.selected!.suggestion.text.isEmpty,"prepared only: \(w.selected?.suggestion.text ?? "")")
        w.preparedOnly = prepared
        // Small talk needs no model, and a slow model leaves me with something to say.
        try reset("silent")
        say("你好 ，听得到我说话吗 ？")
        precondition(w.selected?.suggestion.text == "听得到，很清楚。" && ClaudeProtocol.sent.isEmpty)
        w.patience.standIn = 0.2
        say("你平时跟同事有分歧的时候 ，一般会怎么处理呢")
        try await Task.sleep(for:.milliseconds(700))
        precondition(w.selected?.suggestion.text == Mandarin.opener(.behavioral) + Mandarin.fallback(.behavioral,for:"你平时跟同事有分歧的时候"),w.selected?.suggestion.text ?? "")
        w.patience = patience
        w.stopGeneration()
        // A remark to join in on.
        try reset("reply","我觉得可以先做一个小版本。\n他们在讨论上线时间。\n您觉得哪一部分最重要？")
        say("我们打算下个月上线这个功能 。")
        w.joinDiscussion(useInput:false)
        precondition(Mandarin.spoken(w.selected?.contribution?.say ?? ""),"the first words to join in are Chinese")
        try await settle(w)
        precondition(w.selected?.contribution?.ask == "您觉得哪一部分最重要？" && ClaudeProtocol.sent.last!.contains("three nonempty Chinese lines"))

        // In the middle of a conversation the other language begins at once, and what was said stays.
        try reset("reply",answer)
        say("你最大的缺点是什么")
        try await settle(w)
        w.speak(.english)
        precondition(w.restarting && !w.listening && w.history.count == 1 && w.selected != nil && w.captureProblem == nil,"the answer stays while listening begins again")
        try await Task.sleep(for:.milliseconds(500))
        precondition(resumed == 1,"listening begins again once: \(resumed)")
        w.listening = true
        ClaudeProtocol.reply = "I plan too much at first."; ClaudeProtocol.sent = []
        say("What do you find hard about working in a team?")
        try await settle(w)
        precondition(w.history.count == 2 && !ClaudeProtocol.sent.last!.contains("This conversation is in Chinese") && !Mandarin.spoken(w.selected!.suggestion.text),"English again: \(w.selected!.suggestion.text)")
        // By itself it follows the language of each question.
        w.listening = false; w.speak(.automatic); try reset("reply",answer)
        precondition(w.listeningTo == .automatic && Listening.stored == .automatic)
        say("你在这个 project 里面负责哪一部分")
        try await settle(w)
        precondition(w.tongue == .chinese && ClaudeProtocol.sent.last!.contains("This conversation is in Chinese"),"a question with English words in it is answered in Chinese")
        say("OK")
        precondition(w.tongue == .chinese,"an OK changes nothing")
        ClaudeProtocol.reply = "I plan too much at first."; ClaudeProtocol.sent = []
        say("What do you find hard about working in a team?")
        try await settle(w)
        precondition(w.tongue == .english && resumed == 1,"the language changes without a new start: \(w.tongue) \(resumed)")
        precondition(!ClaudeProtocol.sent.last!.contains("This conversation is in Chinese"),"the next one in English is answered in English")
        w.speak(.english); resumed = 1
        // Stopping while it changes wins.
        w.speak(.chinese); w.stop()
        try await Task.sleep(for:.milliseconds(400))
        precondition(resumed == 1 && !w.restarting)
        print("PASS Chinese: questions without marks, instant and spare words, English notes, joining in and a change of language")
    }
    /// The home page and the prompt in a Chinese conversation.
    @MainActor static func renderMandarin(_ w:Workspace,render:(AnyView,String) async throws -> Void) async throws {
        w.clearSession(); w.listening = false; w.speak(.automatic)
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-automatic")
        w.speak(.chinese)
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-chinese")
        w.source = .system; w.autoAnswer = false; w.includeMe = true; w.listening = true
        w.heard("谢谢你的介绍 ，讲得很清楚 。",start:101,final:true)
        w.heard("你做过的最难的项目是什么",start:108,final:true)
        var turn = Turn(lineID:w.lastIncoming!.id,question:w.lastIncoming!.text,suggestion:Suggestion(kind:.behavioral,text:"",label:"Claude Opus 5.6"),automatic:true,addressed:true)
        turn.suggestion.text = "好的，我想一下怎么讲比较清楚。最难的是一个校园地图应用。一开始地图要 4 秒才能打开，很多同学等不及就关掉了。我先量了每一步花的时间，发现大部分都花在加载图片上。后来我改成先显示轮廓，再慢慢补细节，打开时间降到了 1 秒以内。"
        w.history = [turn]; w.selected = turn
        w.dialogue.append(Line(.mine,"好的，我想一下怎么讲比较清楚。最难的是一个校园地图应用。"))
        try await render(AnyView(FloatingPrompt(w:w)),"feed-chinese")
        try await render(AnyView(Root(w:w).frame(width:1000,height:700)),"home-chinese-live")
        w.listening = false; w.clearSession(); w.speak(.english)
    }
}
