import Foundation

/// A conversation held in Chinese, written the way the recognizer writes it: often without a question mark.
enum MandarinCases {
    static let asked: [(String,Kind)] = [
        ("你先做个自我介绍吧。",.behavioral),("请简单介绍一下你自己",.behavioral),("来 ，先自我介绍一下",.behavioral),("你为什么想来我们公司 ？",.behavioral),
        ("能不能讲一个你做过的最难的项目",.behavioral),("那你当时是怎么解决这个问题的",.behavioral),("哈希表和二叉搜索树有什么区别",.technical),
        ("如果让你设计一个短链接系统 ，你会怎么做",.design),("写一个函数 ，把字符串反转过来 。",.coding),("你用过 React 和 Python 吗",.behavioral),
        ("好 ，那我们换一个话题 。你对机器学习了解多少",.ml),("你平时跟同事有分歧的时候 ，一般会怎么处理呢",.behavioral),("你有什么想问我的吗",.conversation),
        ("你最大的缺点是什么",.behavioral),("说说你的优点",.behavioral),("讲讲你在壳牌的实习",.behavioral),("聊聊你最近做的项目",.behavioral),
        ("我想了解一下你的项目经历",.behavioral),("我想听听你对这个岗位的理解",.behavioral),("你未来五年的职业规划是什么样的",.behavioral),("什么是死锁",.technical),
        ("解释一下 TCP 三次握手",.technical),("数据库索引的原理是什么",.technical),("你期望的薪资是多少",.behavioral),("我们为什么要录用你",.behavioral),
        ("你觉得自己适合这个岗位吗",.behavioral),("举个例子说明一下你的领导力",.behavioral),("你大学学的什么专业",.behavioral),("平时有什么爱好",.behavioral),
        ("什么是过拟合 ，怎么避免",.ml),("大模型为什么会有幻觉",.ml),("设计一个聊天系统",.design),("给定一个整数数组 ，找出两数之和等于目标值的下标",.coding),
        ("你能接受加班吗",.behavioral),("你什么时候可以入职",.behavioral),("遇到压力你怎么办",.behavioral),("进程和线程的区别",.technical),
        ("简历我看过了 ，讲讲你在多伦多大学的经历",.behavioral),("谢谢你的介绍 。那你为什么选择计算机这个专业",.behavioral),("嗯 ，好的 ，那你觉得这个项目最大的挑战是什么",.behavioral),
        ("你的论文讲的是什么",.behavioral),("用一句话介绍一下你的项目",.behavioral),("可以谈谈你的团队合作经验吗",.behavioral),("你失败过吗",.behavioral),
        ("你觉得你跟别人比优势在哪",.behavioral),("你想在加拿大发展还是回国",.behavioral),("给我讲讲什么是死锁",.technical),("把你的项目用一分钟讲清楚",.behavioral),
        ("怎么判断一个链表有没有环",.coding),("二分查找怎么写",.coding),("实现一个LRU缓存",.coding),("设计一下微信的朋友圈",.design),("你怎么保证你写的程序没有错",.behavioral),
        ("你什么时候可以开始？",.behavioral),("如果重构 ，你会从哪里开始",.behavioral),("这个项目是做什么的",.behavioral),("不管用什么语言 ，你觉得最重要的是什么",.behavioral),
        ("我们也不确定用哪个 ，你怎么看",.behavioral),("我们都不知道为什么 ，你觉得呢",.behavioral),("对比一下进程和线程",.technical),("如果网络断了怎么办",.technical),
        ("微服务的优缺点是什么",.technical),("React 的缺点是什么",.technical),("数据库压力很大怎么办",.technical),("设计一个天气预报系统",.design),("好奇你为什么学计算机",.behavioral),
        ("你先想一想 ，然后告诉我你的思路",.behavioral)
    ]
    static let notAsked = [
        "嗯 ，好的 ，明白了 。","我们团队主要做的是云计算方面的产品 ，用户大概有三百万 。","好的","挺好的","没什么问题","我先介绍一下我们公司","我们公司成立于2010年",
        "谢谢你的自我介绍","这就是为什么我们需要你这样的人","我也不知道为什么","怎么说呢 ，我们团队比较年轻","今天的面试大概四十分钟","我先把屏幕共享一下","稍等一下",
        "我们会在一周之内通知你结果","没关系 ，慢慢来","我看一下你的简历","你刚才讲得很清楚","这个不着急","行 ，那就这样","我想问你几个问题","我有几个问题要问你","我们开始吧","你先想一想","我给你一点时间","太好了 ，谢谢你的分享","这就是我们为什么在招人","聊天软件什么的","对 ，没错","不错不错","好 ，谢谢你"
    ]
    static func run(_ check: (Bool,String) -> Void) {
        for (text,kind) in asked {
            check(SpeechRules.addressed(text),"asks me: \(text)")
            check(SpeechRules.cue(text) == .question,"is a question: \(text)")
            let found = SpeechRules.classify(Engine.canonical(text),raw:text)
            check(found == kind,"\(text) is \(kind), not \(found)")
        }
        for text in notAsked { check(![.question,.more].contains(SpeechRules.cue(text,prior:"你的项目",kind:.behavioral)),"asks nothing: \(text)") }
        for text in ["嗯","好的 。","对对对","明白了","是的","哦 ，原来是这样","好的 ，明白了 ，谢谢"] { check(SpeechRules.backchannel(text),"only an acknowledgment: \(text)") }
        for text in ["能再说详细一点吗","然后呢","继续说","可以再具体一点吗","展开讲讲","你接着说"] { check(SpeechRules.cue(text,prior:"你的项目",kind:.behavioral) == .more,"wants more: \(text)") }
        for text in ["不好意思 ，没听清","你能再说一遍吗","刚才说什么","你的声音断断续续的"] { check(SpeechRules.unheard(text),"did not hear: \(text)") }
        check(!SpeechRules.unheard("能再介绍一遍你的项目吗"),"wants the project again")

        // After a piece of code or a design.
        for (text,prior,angle) in [("时间复杂度是多少",Kind.coding,Angle.cost),("如果数组是空的呢",.coding,.edge),("我没太听懂",.technical,.again),("你确定吗",.behavioral,.doubt),("这个数字是不是太高了",.behavioral,.doubt),
                                   ("你可以试试用哈希表",.coding,.hint),("为什么用队列",.design,.detail)] as [(String,Kind,Angle)] {
            check(SpeechRules.angle(text,after:prior) == angle,"\(text) is \(angle), not \(String(describing:SpeechRules.angle(text,after:prior)))")
        }
        check(SpeechRules.cue("你可以试试用哈希表",prior:"两数之和",kind:.coding) == .addendum,"a hint adds to the task")
        check(SpeechRules.cue("假设内存放不下所有数据",prior:"设计一个短链接系统",kind:.design) == .addendum,"a condition adds to the design")
        check(SpeechRules.classify("能优化一下吗",raw:"能优化一下吗",prior:.coding) == .coding && SpeechRules.codeChange("能优化一下吗"),"a change to the code stays code")
        check(SpeechRules.angle("你在公司里做过测试吗",after:.coding) == nil,"another subject is no remark about the code")

        check(SpeechRules.cue("这是为什么",prior:"两数之和",kind:.coding) == .question,"why is a question")
        check(!SpeechRules.unheard("如果网络断了怎么办"),"a broken network is a subject")
        for text in ["用 Python 写一个二分查找","写一个函数反转链表 ，并解释时间复杂度","给定一个字符串 ，找出最长的回文"] {
            check(!SpeechRules.continuesCode(text) && !SpeechRules.codeChange(text) && !SpeechRules.explainCode(text),"a new problem: \(text)")
        }
        for text in ["再写一个递归的版本","能不能不用额外的空间","能写一个更快的吗"] { check(SpeechRules.continuesCode(text),"the same problem: \(text)") }
        for text in ["同事不理解你的想法怎么办","你怎么跟不懂技术的同事沟通"] { check(SpeechRules.angle(text,after:.behavioral) == nil,"no word about my answer: \(text)") }
        // A long laugh is over at once.
        let started = Date()
        check(!SpeechRules.addressed(String(repeating:"哈",count:60) + "这个") && !SpeechRules.backchannel(String(repeating:"好吧",count:40) + "这个"),"laughing is no question")
        check(Date().timeIntervalSince(started) < 0.2,"and takes no time")

        // Text as it comes and goes.
        check(Mandarin.tidy("你好 ，听得 到我说话 吗 ？ 用过 React 吗") == "你好，听得到我说话吗？用过 React 吗","spaces between Chinese words go away")
        check(Mandarin.spoken("你用过 React 吗") && !Mandarin.spoken("What does 你好 mean in English?") && !Mandarin.spoken("Have you used React?"),"Chinese with English names is Chinese")
        check("你好，世界".normalized == "你好 ， 世界".normalized,"marks make no other sentence")
        var words = Utterances()
        _ = words.receive("你为什么 想来",start:0,final:false)
        check(words.receive("你为什么 想来我们公司 ？",start:0,final:true) == "你为什么想来我们公司？","the utterance is tidy")
        check(words.consume() == "你为什么想来我们公司？" && words.current.isEmpty,"and is used once")
        let answer = "我做过一个地图应用。它有 300 个用户。我负责后端。"
        check(answer.sentences.count == 3 && answer.shortVersion == "我做过一个地图应用。它有 300 个用户。","sentences are joined without a space")
        check("我负责后端。然后我".finishedSentences == "我负责后端。" && "它有 30".withoutOpenNumber.trimmed == "它有","half a sentence and half a number wait")
        check(Coverage.spoken(["我做过一个地图应用，帮助学生找教室。","后来我把它做成了手机版本。"],speech:"我做过一个地图应用 帮助学生找教师") == [0],"what I have read out is followed")
        check(Opening.joined("好的，我想一下怎么讲比较清楚。","好的，我想一下怎么讲比较清楚。我做过一个地图应用。") == "好的，我想一下怎么讲比较清楚。我做过一个地图应用。","a repeated opening stands once")
        check(Opening.joined("好的，我想一下怎么讲比较清楚。","我做过一个地图应用。") == "好的，我想一下怎么讲比较清楚。我做过一个地图应用。","an opening goes on without a space")

        let begin = Mandarin.opener(.coding)
        check(Opening.joined(begin,begin + "\n\n```python\ndef f(a):\n    return a\n```") == begin + "\n\n```python\ndef f(a):\n    return a\n```","code after a repeated opening keeps its fence")
        check(Opening.joined(begin,begin + "**思路**是用哈希表。") == begin + "**思路**是用哈希表。" && Opening.joined(begin,String(begin.prefix(5))) == begin,"nothing else goes, and half a repeat waits")
        let code = "思路是用哈希表。\n```python\nclass Cache:\n    def get(self, key):\n        return self.items.get(key, None)\n    def put(self, key, value):\n        self.items[key] = value\n```"
        check(!Mandarin.spoken(code) && Mandarin.spoken(Mandarin.prose(code)),"code in an answer does not make it English")

        // Numbers about me need support, and 一 is a word.
        let hit = Hit(record:Record(type:.story,title:"Map",body:"It has 300,000 users and took 3 weeks."),excerpt:"It has 300,000 users and took 3 weeks.",score:100)
        for text in ["它有 300,000 个用户，用了 3 周。","它有30万用户。","我一个人做了第一版，两周之后又改了一次。"] { check(!LocalModel.hasUnsupportedNumber(text,hits:[hit]),"supported: \(text)") }
        for text in ["它有50万用户。","它有五十万用户。","我把速度提高了百分之四十。","错误少了百分之五。"] { check(LocalModel.hasUnsupportedNumber(text,hits:[hit]),"not supported: \(text)") }
        for text in ["它有三十万用户。","万一出错，我千万不会只改一个地方。","这十分重要，一一检查很有必要。"] { check(!LocalModel.hasUnsupportedNumber(text,hits:[hit]),"supported: \(text)") }

        // Whatever happens there is something to say, in Chinese.
        for kind in Kind.allCases {
            for angle in [nil] + Angle.allCases.map(Optional.some) {
                let opener = Mandarin.opener(kind,angle), instead = Mandarin.fallback(kind,angle)
                check(Opening.usable(opener) && Mandarin.spoken(instead) && instead.count > 10,"something to say for \(kind) \(String(describing:angle))")
            }
        }
        var waiting = Suggestion(kind:.behavioral,text:Mandarin.opener(.behavioral),label:"开场提示",generate:true,bridges:true)
        waiting.tongue = .chinese
        // Two recognizers hear everything. What they wrote down here is what they made of real sound.
        func said(_ text:String,_ from:Double,_ to:Double,_ sure:Double) -> [Blend.Word] {
            let parts = text.contains(where:\.isHan) ? text.map(String.init) : text.split(separator:" ").enumerated().map { ($0.offset == 0 && !text.hasPrefix(" ") ? "" : " ") + $0.element }
            return parts.enumerated().map { .init(text:$1,start:from + (to - from) * Double($0) / Double(parts.count),end:from + (to - from) * Double($0 + 1) / Double(parts.count),sure:sure) }
        }
        func part(_ tongue:Tongue,_ text:String,_ end:Double) -> Blend.Piece { .init(tongue:tongue,text:text,end:end,final:false) }
        func whole(_ tongue:Tongue,_ words:[Blend.Word]) -> Blend.Piece { .init(tongue:tongue,text:words.map(\.text).joined(),words:words,end:words.last?.end ?? 0,final:true) }
        func finals(_ pieces:[Blend.Piece]) -> [String] { var blend = Blend(); return pieces.flatMap { blend.hear($0) }.filter(\.final).map(\.text) }
        check(finals([part(.chinese,"Can you tell me abouthe project",2),part(.english,"Can you tell me about a project",2),whole(.english,said("Can you tell me about a project?",0,2.8,0.97)),
                      part(.chinese,"Can you tell me abouthe project你能介绍一下",5),whole(.chinese,said("Can you tell me abouthe project",0,2.8,0.8) + said("你能介绍一下你做过的项目吗？",3.4,7,0.97)),
                      whole(.english,said("Ni nung shao ima.",3.4,7,0.3))]) == ["Can you tell me about a project?","你能介绍一下你做过的项目吗？"],"each sentence in its own language, once")
        check(finals([part(.english,"It's a project",2),part(.chinese,"你在这个 project里面",2),whole(.english,said("It's actually a project, Lee, me and Fuza.",0,3,0.26)),
                      whole(.chinese,said("你在这个",0,1,0.9) + [.init(text:" project",start:1,end:1.6,sure:0.9)] + said("里面负责哪一部分？",1.6,3,0.9))]) == ["你在这个 project里面负责哪一部分？"],"English words inside a Chinese sentence")
        check(finals([part(.chinese,"讲一下你的 machine learning是怎么 deploy的",4),whole(.english,said("Tiang yi need a machine learning people.",0,4,0.39)),part(.chinese,"讲一下你的 machine learning是怎么 deploy的 Howold you usate to help",5.2),
                      whole(.english,said("How would you use AI to help engineers?",4.3,7.1,0.9))]) == ["讲一下你的 machine learning是怎么 deploy的 How would you use AI to help engineers?"],"two languages in one breath")
        check(finals([part(.chinese,"How did 你 mese the latency",2),whole(.english,said("How did you measure the latency?",0,2.5,0.95)),whole(.chinese,said("How did",0,0.6,0.7) + said("你",0.6,0.9,0.5) + said(" mese the latency",0.9,2.5,0.7))]) == ["How did you measure the latency?"],"a stray sign in English")
        check(finals([whole(.english,said("Yeah.",0,0.4,0.5))]) == ["Yeah."] && finals([part(.chinese,"对",0.4),whole(.chinese,said("对对",0,0.4,0.9)),whole(.english,said("Dude.",0.1,0.9,0.4))]) == ["对对"],"a word alone")
        check(finals([part(.english,"How do you make sure that messages",3),part(.chinese,"How do you make surethat meages",3),part(.english,"How do you make sure that messages are not",5.4),
                      whole(.english,said("How do you make sure that messages are not processed twice?",0,6,0.95))]) == ["How do you make sure that messages are not processed twice?"],"a pause does not break an English question")
        check(finals([part(.chinese,"你怎么看 large language model agent",3),whole(.english,said("Nizam can large language model agent.",0,4,0.6)),
                      whole(.chinese,said("你怎么看",0,1,0.9) + said(" large language model agent evaluation？",1,4,0.9))]) == ["你怎么看 large language model agent evaluation？"],"many English words at the end")
        check(finals([part(.chinese,"你用 Docker Kubernetes Terraform和 GitHub Actions做 deployment吗",4),whole(.english,said("Neon Docker, terror form have action.",0,4,0.3)),
                      whole(.chinese,said("你用",0,0.5,0.9) + said(" Docker Kubernetes Terraform",0.5,2,0.9) + said("和",2,2.2,0.9) + said(" GitHub Actions",2.2,3,0.9) + said("做",3,3.2,0.9) + said(" deployment",3.2,3.8,0.9) + said("吗？",3.8,4,0.9))])
              == ["你用 Docker Kubernetes Terraform和 GitHub Actions做 deployment吗？"],"more English terms than Chinese words")
        check(finals([part(.chinese,"你的简历上写了 machine learning pipeline can you walk me thru it",5),whole(.english,said("Need a jelly shung xie.",0,1.5,0.2) + said(" Can you walk me through it?",3,5,0.95))])
              == ["你的简历上写了 machine learning pipeline Can you walk me through it?"],"the terms before an English sentence stay")
        var short = Blend()
        check(short.hear(part(.english,"How",0.5)).isEmpty && short.hear(part(.chinese,"好",0.5)).map(\.text) == ["好"],"one Chinese word")
        var blend = Blend()
        check(blend.hear(part(.english,"Ni project",2)).isEmpty,"what the English one makes of Chinese is not shown")
        check(blend.hear(part(.chinese,"你在这个 project里",2)).map(\.text) == ["你在这个 project里"],"it is shown in Chinese")
        check(blend.hear(part(.chinese,"你在这个 project里 How did you mese the",6)).map(\.final) == [true],"a long pause ends a passage")
        check(blend.hear(part(.english,"Ni project How did you measure the",6.1)).map(\.text) == ["How did you measure the"],"and the next one is English")
        check(Listening.spoken("OK") == nil && Listening.spoken("讲讲你用过的 React") == .chinese && Listening.spoken("Tell me about React") == .english && Listening.automatic.next.next.next == .automatic,"an OK does not change the language")
        check(Mandarin.spoken(waiting.alone(for:"你最大的缺点是什么").text),"what stands in is Chinese")
        check(!Opening.usable("正在回答…"),"a status text is no opening")
        check(Mandarin.smallAnswer("你好 ，听得到我说话吗 ？") == "听得到，很清楚。" && Mandarin.smallAnswer("你用过 React 吗") == nil,"small talk needs no model")
        check(Mandarin.smallAnswer("你最近怎么样") != nil && Mandarin.smallAnswer("你好吗") != nil && Mandarin.smallAnswer("那你准备好了吗") != nil && Mandarin.smallAnswer("我们先聊项目可以吗") != nil,"how I am, and a yes")
        for text in ["最后怎么样","然后怎么样","我觉得这样不太好吧","怎么样"] { check(Mandarin.smallAnswer(text) == nil,"no small talk: \(text)") }
        check(Mandarin.gloss("你在壳牌实习的时候用过 React 吗").contains("internship") && Mandarin.gloss("你在壳牌实习的时候用过 React 吗").contains("React"),"notes are searched in English")

        // The request says what language, and only then.
        let plan = Suggestion(kind:.behavioral,text:"",label:"")
        let chinese = LocalModel.prompt(question:"你为什么想来",suggestion:plan,context:"",tongue:.chinese), english = LocalModel.prompt(question:"Why us?",suggestion:plan,context:"")
        check(chinese.contains("Simplified Chinese") && !english.contains("Chinese"),"only a Chinese conversation asks for Chinese")
        check(Tongue.english.locale.identifier == "en-US" && Tongue.chinese.locale.identifier == "zh-CN","each language has its recognizer")
    }
}
