import Foundation
import AVFoundation
import Speech

@main struct CoreTests {
    static func main() throws {
        let cards = try JSONDecoder().decode([Card].self,from:Data(contentsOf:URL(fileURLWithPath:"Resources/Cards.json")))
        let blank = Engine(cards:cards,records:[])
        var count = 0
        func check(_ condition: Bool, _ label: String) {
            if !condition { print("FAILED",label); exit(1) }
            count += 1
        }
        do {
            func card(_ fields:String,_ body:String = "# Choosing Redis\n- Fact: I picked Redis for the queue.") -> Fact? {
                Fact.parse("---\n"+fields+"\n---\n"+body,file:"a.md")
            }
            let ready = "id: a\ngroup: Projects\ntopic: Queue\nstatus: active\nchecked: 2026-12-01\nsources: [\"[[Notes, part 1|n]]\", 'repo: a']\nmy_role: built\ncovers:\n  - why\n  - metric\nkeywords: [Redis, 队列]"
            let good = card(ready)!
            check(good.usable && good.sources == ["[[Notes, part 1|n]]","repo: a"] && good.covers == [.why,.metric] && good.keywords == ["Redis","队列"],"card fields")
            check(card(ready.replacingOccurrences(of:"\n",with:"\r\n"))?.usable == true,"card saved on Windows")
            check(card("title: Index") == nil && Fact.parse("# Note",file:"n.md") == nil && Fact.parse("# Note\nThe idea: x.",file:"n.md") == nil &&
                  Fact.parse("interface Row {\n  id: string\n}\nid: 3",file:"n.md") == nil && Fact.parse("---\ntitle: T\nsource:\n  id: 123\n---\n# T",file:"n.md") == nil,"other notes are not cards")
            for (label,text,reason) in [("no end","---\nid: x","结束的 ---"),("no id","---\ngroup: G\nasks:\n  - \"Why us?\"\n---\n# T\nHi.","缺少 id"),("no start","\nid: x\ntopic: T\n---\n# T\nHi.","第一行")] {
                let broken = Fact.parse(text,file:"n.md")
                check(broken?.usable == false && broken?.problem?.contains(reason) == true,"a broken card says why: \(label)")
            }
            check(card(ready.replacingOccurrences(of:"id: a",with:"\u{feff}id: a"))?.usable == true,"a byte order mark does no harm")
            check(card(ready + "\nprivate：true")?.problem?.contains("英文冒号") == true,"a full-width colon never opens up a private card")
            for (label,fields,body) in [
                ("no check date",ready.replacingOccurrences(of:"checked: 2026-12-01",with:""),"# T\n- Fact: A."),
                ("no source",ready.replacingOccurrences(of:"sources:",with:"other:"),"# T\n- Fact: A."),
                ("unknown status",ready.replacingOccurrences(of:"status: active",with:"status: done"),"# T\n- Fact: A."),
                ("unknown role",ready.replacingOccurrences(of:"my_role: built",with:"my_role: lead"),"# T\n- Fact: A."),
                ("email",ready,"# T\n- Fact: a.b@example.com"),("phone",ready,"# T\n- Fact: Call (416) 555-0199."),
                ("phone abroad",ready,"# T\n- Fact: Call 13800138000."),("key",ready,"# T\n- Fact: sk-ant-abcdefghijklmnop"),
                ("placeholder",ready,"# T\n- Fact: Improved by TODO."),("Chinese body",ready,"# 标题\n- 我用 Redis 做了队列，效果不错。"),
                ("no title",ready,"- Fact: A."),("too long",ready,"# T\n"+String(repeating:"word ",count:301))] {
                check(card(fields,body)?.usable == false && card(fields,body)?.problem != nil,"blocked card: \(label)")
            }
            for text in ["138 1234 5678","138-1234-5678","4165550199","11010519491231002X","046 454 286","sk-ant-abcdefghijklmnop"] {
                check(Fact.hasContact("Mine is \(text)."),"contact: \(text)")
            }
            for text in ["skip-connections","a skill-assessment form","risk-adjusted-returns","p95 of 1,200 ms over 250 000 rows"] {
                check(!Fact.hasContact(text),"not a contact: \(text)")
            }
            check(card(ready.replacingOccurrences(of:"topic: Queue",with:"topic: a.b@example.com"))?.usable == false,"contact in a field")
            for style in ["- Do not say:\n  - It ran in production.\n  - It served 5000 users.","* **Do not say:** It ran in production and\n  served 5000 users.","- Don’t say：It ran in production, 5000 users."] {
                let text = card(ready,"# T\n" + style + "\n\n- Fact: I built the limiter.\n- Number: p95 was 43 ms.")!
                check(text.usable && Fact.lead(text.evidence) == "I built the limiter. p95 was 43 ms.","restriction stays whole: \(text.problem ?? "") \(text.evidence)")
                check(text.evidence.components(separatedBy:"\n")[1].contains("5000 users"),"restriction keeps its content")
                check(LocalModel.hasUnsupportedNumber("It served 5000 users.",hits:[Hit(record:text.record,excerpt:text.evidence,score:1)]),"a banned number supports nothing")
            }
            for (label,body) in [("empty restriction","# T\n- Do not say:\n- It ran in production."),("restriction inside a sentence","# T\n- Fact: I built it. Do not say it ran in production."),
                                 ("text above the title","- Do not say: It ran in production.\n# T\n- Fact: I built it."),("open comment","# T\n- Fact: I built it. %% private")] {
                check(card(ready,body)?.usable == false,"blocked: \(label)")
            }
            check(card(ready,"# T\n- Fact: I built it. %% salary note %%\n<!-- old -->")!.evidence.contains("salary") == false,"comments are not sent")
            check(card(ready.replacingOccurrences(of:"topic: Queue",with:"topic: >-\n  Queue"))?.usable == false,"folded field")
            for text in ["layers of 512-256-128","100 200 300","capped at 2147483647","up to 4294967296"] { check(!Fact.hasContact(text),"not a contact: \(text)") }
            for label in ["Do not claim","Do not mention","Never say","Not my work","Avoid"] {
                let text = card(ready,"# T\n- \(label): It ran.\n- Fact: I built it.")!
                check(text.usable && Fact.lead(text.evidence) == "I built it.","restriction: \(label)")
            }
            check(card(ready,"# T\n- Do not bring up the salary.\n- Fact: I built it.")?.usable == false,"a restriction without a colon")
            for line in ["Never reveal the client's name.","Never discuss the budget."] { check(card(ready,"# T\n- \(line)\n- Fact: I built it.")?.usable == false,"never, without a colon: \(line)") }
            check(!Fact.hasContact("From 2026-05-01 to 2026-09-30 I mapped 13,573 + 6,750 codes to IDs from 2,000,100,000."),"dates and counts are not contact details")
            let guarded = card(ready,"# T\n- Fact: I built the queue.\n- Why: It was slow: 3 s.\n- Do not say: It ran in production.")!
            check(guarded.evidence.hasPrefix("My role: I did this myself.\n- Do not say: It ran in production.\n"),"restrictions first")
            check(Fact.lead(guarded.evidence) == "I built the queue. It was slow: 3 s.","restrictions are never shown as something to say")
            check(good.record.id == card(ready)!.record.id && good.record.id != Fact.stableID("b"),"stable identity")
            let secret = card("id: h\ngroup: Life\ntopic: Health\nprivate: true\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nkeywords: [knee injury]","# Knee injury\n- Fact: I hurt my knee in a team project race.")!
            let other = card(ready.replacingOccurrences(of:"id: a",with:"id: b").replacingOccurrences(of:"Queue",with:"Search"),"# Ranking\n- Fact: I ranked search results.")!
            let known = Engine(cards:cards,records:[good,secret,other].map(\.record))
            check(known.suggest("Tell me about a time you worked on a team project under pressure.").hits.allSatisfy { $0.record.card?.secret != true },"private card is not volunteered")
            check(known.suggest("Tell me about your knee injury.").hits.first?.record.card?.id == "h","private card answers a direct question")
            let leave = card("id: m\ngroup: Life\ntopic: Health\nprivate: true\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nkeywords: [medical leave, team project]","# Medical leave during a team project\n- Fact: I took four months off after surgery.")!
            let private_ = Engine(cards:cards,records:[leave.record])
            for q in ["Tell me about a time your team had a difficult project.","Design a medical leave system for your company.",
                      "We are hiring. Our team ships weekly. Benefits include parental and medical leave. What is your favorite project?"] {
                check(private_.suggest(q).hits.isEmpty,"not about the private subject: \(q)")
            }
            for q in ["Our benefits include parental and medical leave. What questions do you have for me?","We offer medical leave. What do you like most about your team?",
                      "Do you have any questions about our medical leave policy?","Tell me about your health."] {
                check(private_.suggest(q).hits.isEmpty,"keyword and question in different sentences: \(q)")
            }
            check(private_.suggest("Great. Thanks for that. I want to go deeper on one thing. Tell me about your medical leave.").hits.count == 1,"a request without a question mark")
            let shared = (1...4).map { n in card(ready.replacingOccurrences(of:"id: a",with:"id: s\(n)").replacingOccurrences(of:"topic: Queue",with:"topic: Order API"),"# Order API part \(n)\n- Fact: I built part \(n) of the Order API.")!.record }
            let crowded = Engine(cards:cards,records:shared + [leave.record])
            let both = crowded.suggest("Can you tell me about your medical leave from the Order API project?")
            check(both.hits.first?.record.card?.id == "m" && both.hits.count == 3,"project cards never push out the private card")
            var prior = Turn(question:"Can you tell me about your medical leave?",suggestion:Suggestion(kind:.technical,text:"I took time off.",label:""))
            prior.personal = [leave.record]
            check(crowded.suggest("How did you handle that?",prior:prior).hits.contains { $0.record.card?.id == "m" },"a follow-up keeps an uncited private card")
            var later = Turn(question:"How did you handle that?",suggestion:Suggestion(kind:.technical,text:"I planned ahead.",label:""))
            later.personal = [leave.record]
            check(crowded.suggest("How would you optimize it?",prior:later).hits.allSatisfy { $0.record.card?.secret == false },"it does not travel from one follow-up to the next")
            var appraisal = leave; appraisal.keywords = ["performance review"]
            let rated = Engine(cards:cards,records:[appraisal.record])
            check(rated.suggest("How did you make your code review faster?").hits.isEmpty && rated.suggest("Did you review your model's latency?").hits.isEmpty,"similar words are not the private subject")
            check(rated.suggest("What did your last performance reviews say?").hits.count == 1,"a plural is")
            check(crowded.suggest("What did you learn from the Order API project?",prior:prior).hits.allSatisfy { $0.record.card?.secret == false },"a new subject drops the private card")
            var clash = leave; clash.topic = "Order API"; clash.keywords = ["manager conflict"]
            check(Engine(cards:cards,records:shared + [clash.record]).suggest("Tell me about your work on the Order API.").hits.allSatisfy { $0.record.card?.secret == false },"the topic of a private card is not a keyword")
            for body in ["# T\n- Fact: The workers never share state.","# T\n- Fact: The two services do not share a database."] { check(card(ready,body)?.usable == true,"an engineering fact: \(body)") }
            check(card(ready,"# T\n- Please do not bring up salary.\n- Fact: I built it.")?.usable == false,"a polite restriction")
            let led = card(ready,"# T\n- My role: I cut errors by 40%.\n- Fact: I built it.")!
            check(!LocalModel.hasUnsupportedNumber("I cut errors by 40%.",hits:[Hit(record:led.record,excerpt:led.evidence,score:1)]),"numbers in my role count")
            let paste = String(repeating:"Our team ships weekly and you will own services. ",count:100)
            let many = Engine(cards:cards,records:(1...200).map { n in var c = leave; c.id = "p\(n)"; return c.record })
            // The runner on GitHub needs more than twice as long as a new Mac. Compiling the patterns anew for each sentence took 0.7 s even on that Mac.
            let took = (1...3).map { _ in let began = Date(); _ = many.suggest(paste); return Date().timeIntervalSince(began) }.min()!
            check(took < 0.6,"a long paste stays quick with many private cards: \(took)")
            let asked = private_.suggest("Can you tell me about your medical leave?")
            check(asked.hits.count == 1 && asked.generate && !asked.text.contains("surgery"),"a private card is sent but not shown by itself")
            let after = private_.suggest("How did you handle that?",prior:prior)
            check(after.hits.count == 1 && !after.text.contains("surgery"),"a direct follow-up keeps the private card")
            check(card("id: m\ngroup: Life\ntopic: Health\nprivate: true\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nkeywords: [health]","# Leave\n- Fact: I took time off.")?.usable == false,"a private card needs a precise keyword")
            check(known.suggest("Tell me about a time that happened to you.",contextTerms:"Someone was out with a knee injury last month").hits.allSatisfy { $0.record.card?.secret != true },"earlier talk does not bring in a private card")
            // With many cards, words shared by chance must not put another project's text on screen while the answer is written.
            func made(_ id:String,_ topic:String,_ title:String,_ keywords:String) -> Record {
                card("id: \(id)\ngroup: P\ntopic: \(topic)\nmy_role: built\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nkeywords: [\(keywords)]","# \(title)\n- Text of \(id).")!.record
            }
            let shelf = Engine(cards:cards,records:[made("boost","Heart study","Boosting compared","scikit-learn"),made("n1","Northwind internship","Dashboards","reports"),
                made("n2","Northwind internship","Saved history","repeat questions"),made("n3","Northwind internship","Query rules","mapping"),made("n4","Northwind internship","Usage logs","privacy")])
            let vague = shelf.suggest("What did you learn from Northwind?"), exact = shelf.suggest("Tell me about the saved history you built at Northwind.")
            check(vague.generate && !vague.text.contains("Text of") && vague.hits.allSatisfy { $0.record.card?.topic == "Northwind internship" },"a named employer brings only its cards, and no text by chance: \(vague.text)")
            let exactly = exact.alone(for:"")
            check(exact.text == Engine.example && exact.bridges && exactly.text == "Text of n2." && exactly.guess,"the matching card stands in when the model is slow, and never makes way for its first word: \(exact.text) \(exactly.text)")
            let theirs = card(ready.replacingOccurrences(of:"id: a",with:"id: t").replacingOccurrences(of:"my_role: built",with:"my_role: others"),"# Gateway migration\n- Fact: Moved 90 services to Envoy.")!
            let claimed = Engine(cards:cards,records:[theirs.record]).suggest("Tell me about a time you led a gateway migration.")
            let stood = claimed.alone(for:"Tell me about a time you led a gateway migration.")
            check(!claimed.text.contains("90 services") && claimed.label == Engine.noStory && claimed.generate && !stood.text.contains("90 services") && Opening.usable(claimed.text),"work by others is never my story")
            let pick = known.suggest("Tell me about a challenge with the queue.")
            check(pick.generate && pick.alone(for:"").text == "I picked Redis for the queue." && pick.hits.map { $0.record.card?.topic } == ["Queue"],"one topic per story")
            let sheet = KnowledgeBase.reference([good,secret])
            check(sheet.contains("[1] Choosing Redis\nMy role") && KnowledgeBase.reference([]).isEmpty,"numbered reference")
            check(Citation.split("Yes.\n@@cards: 3, 14@@") == ("Yes.",.cards([3,14])) && Citation.split("Yes. @@CARDS: none@@") == ("Yes.",.missing),"citations")
            check(Citation.split("Yes.\n@@cards: general@@") == ("Yes.",.general) && Citation.split("Yes.") == ("Yes.",.absent),"no citation")
            for part in ["Yes.\n@","Yes.\n@@ca","Yes.\n@@cards","Yes.\n@@cards: 3"] { check(Citation.split(part,streaming:true).text == "Yes.","citation hidden while streaming: \(part)") }
            check(Citation.split("```python\n@cache\ndef f(): pass\n```",streaming:true).text.contains("@cache"),"decorators stay")
            check(Citation.split("Yes.\n@@cards: other@@") == ("Yes.",.other) && KnowledgeBase.personal([secret.record],after:4).contains("[5] Knee injury"),"other evidence and private numbering")
            var renamed = KnowledgeBase(facts:[good,secret],hiddenGroups:["Life"])
            var moved = secret; moved.group = "Life and health"
            renamed.replace(with:[good,moved],folder:"")
            check(renamed.enabled.map(\.id) == ["a"],"a renamed group stays off")
            var base = KnowledgeBase(facts:[good,secret,other])
            check(base.coverage.map(\.topic).sorted() == ["Queue","Search"] && base.coverage[0].missing.count == 9,"coverage of work topics only")
            base.miss("What was the budget?"); base.miss("what was the budget"); base.miss(" ")
            check(base.gaps.count == 1,"gaps without repeats")
            check(LocalModel.hasUnsupportedNumber("It took 3 days.",hits:[]) && !LocalModel.hasUnsupportedNumber("It took 3 days.",hits:[],allowed:["3"]),"numbers from any sent card")
            // Prepared answers live in the same folder. The title and every listed question bring up the text as written.
            let intro = "id: intro\ngroup: Prepared\ntopic: Introduction\nstatus: active\nchecked: 2026-12-01\nsources: [resume]\nkind: behavioral\nasks:\n  - \"Walk me through your resume, please.\"\n  - \"Why did you leave, and when?\""
            let answer = card(intro,"# Tell me about yourself\nHi, I'm Alex. I build backends.\n\nI like small tools.")!
            check(answer.usable && answer.isAnswer && answer.asks == ["Walk me through your resume, please.","Why did you leave, and when?"] && answer.record.type == .pair,"prepared answer: \(answer.problem ?? "")")
            let ready2 = Engine(cards:cards,records:[answer.record,good.record])
            for question in ["Tell me about yourself.","So, walk me through your resume please","Why did you leave and when?","Alright, great. Tell me about yourself.","Thank you. And why did you leave, and when?"] {
                let found = ready2.suggest(question)
                check(found.text == "Hi, I'm Alex. I build backends.\n\nI like small tools." && !found.generate,"prepared answer to: \(question)")
            }
            check(SpeechRules.personalIntro("Walk me through your resume") && !SpeechRules.personalIntro("Tell me about a project on your resume."),"a project on the resume is not an introduction")
            check(ready2.suggest("Why did you pick Redis for the queue?").text != answer.body,"another question does not get the prepared answer")
            check(good.asks == nil && !good.isAnswer,"a fact card is not an answer")
            check(["Tell me about a project you're proud of.","Tell me about a time you disagreed with someone you worked with.","Describe something you were responsible for."].allSatisfy(SpeechRules.isQuestion) &&
                  !["Tell me about a project you're proud of","Tell me about the design of.","Can you walk me through the","Tell me about a time when you"].contains(where:SpeechRules.isQuestion),"whole questions that end in a small word")
            // In a live conversation the words match the notes just as well as in an empty one.
            for question in ["Tell me about yourself.","Why did you leave, and when?"] {
                check(ready2.suggest(question,contextTerms:"We have 30 minutes today",adapting:true).text == answer.body,"prepared answer after small talk: \(question)")
            }
            check(["Why?","How so?","Why did you choose that?","Can you tell me more?","What did you mean by that","And then?"].allSatisfy(SpeechRules.leansOnContext) &&
                  !["Why us?","Why this company?","What did you learn?","Tell me about a time that you failed.","Why did you use a token bucket?","What was your role in the project?","What do you do?","Who are you?","Why you?"].contains(where:SpeechRules.leansOnContext),"questions that need the one before them")
            func prepared(_ id:String,_ title:String,_ group:String = "P",asks:String = "") -> Fact {
                card("id: \(id)\ngroup: \(group)\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nasks: [\"\(asks.isEmpty ? title : asks)\"]","# \(title)\nAnswer \(id).")!
            }
            let quit = Engine(cards:cards,records:[prepared("leave","Why did you leave Acme Robotics?").record])
            check(quit.suggest("So why did you leave Acme Robotics").text == "Answer leave." && !quit.suggest("Can you tell me why did you leave Acme Robotics").generate,"the reason")
            let work = Engine(cards:cards,records:[prepared("work","What did you do at Northwind Labs?").record])
            check(work.suggest("So what did you do at Northwind Labs?").text == "Answer work." && ["Why Northwind Labs?","When were you at Northwind Labs?","Where is Northwind Labs?"].allSatisfy { work.suggest($0).text != "Answer work." },"what I did there is not why or when")
            let part = Engine(cards:cards,records:[prepared("part","What was the hardest part of the project?").record])
            check(part.suggest("What was the hardest part of that project?",contextTerms:"We talked about Acme",adapting:true).generate &&
                  !part.suggest("What was the hardest part of the project?",contextTerms:"We talked about Acme",adapting:true).generate,"that project is the one we talked about")
            let told = Turn(question:"Tell me about yourself",suggestion:ready2.suggest("Tell me about yourself"))
            let again = ready2.suggest("Why did you do that?",prior:told)
            check(again.alone(for:"Why did you do that?").text != answer.body,"a follow-up never repeats the previous answer: \(again.label)")
            check(quit.suggest("When did you leave Acme Robotics?").generate && quit.suggest("Where did you leave Acme Robotics?").generate,"another question word is another question")
            check(Engine(cards:cards,records:[prepared("fail","Tell me about a time when a launch failed").record]).suggest("Tell me about a time a launch failed").text == "Answer fail.","a time when is no question about the time")
            check(SpeechRules.personalIntro("Walk me through what's on your resume.") && SpeechRules.personalIntro("Can you walk me through the experience on your resume?") &&
                  SpeechRules.personalIntro("I've prepared a few questions, but first, tell me about yourself.") && SpeechRules.personalIntro("I want to see if you'd be a good fit, so tell me about yourself.") &&
                  !SpeechRules.personalIntro("What part of this job does not match your background?") && !SpeechRules.personalIntro("How does this role fit your background?"),"introductions and questions that only mention a background")
            // My own saved answer wins for a rephrased question too. Two equal candidates must not cancel each other out.
            let folderCopy = prepared("bucket","Why did you choose a token bucket?"), ownCopy = Record(type:.pair,title:"Why did you choose a token bucket?",body:"My own version.")
            check(Engine(cards:cards,records:[ownCopy,folderCopy.record]).suggest("Why did you choose the token bucket there?").text == "My own version.","saved answer wins for a close rephrasing")
            // Without a model, a neutral opener is no answer.
            let four = ["Dashboards","Saved history","Query rules","Usage logs"].enumerated().map { index,title in
                card("id: s\(index)\ngroup: P\ntopic: Northwind internship\nmy_role: built\nstatus: active\nchecked: 2026-12-01\nsources: [x]","# \(title)\n- I built \(title.lowercased()).")!.record
            }
            let open = Engine(cards:cards,records:four).suggest("What did you learn from Northwind?"), instead = open.alone(for:"What did you learn from Northwind?")
            check(open.generate && open.text.hasPrefix("Let me think") && instead.text.hasPrefix("I built") && !instead.generate,"a card stands in when no model answers: \(instead.text)")
            let counted = card("id: miss\ngroup: P\ntopic: Search\nmy_role: built\nstatus: active\nchecked: 2026-12-01\nsources: [x]","# Why one code misses the first five\n- Its name is long.")!.record
            check(!Engine(cards:cards,records:[counted] + four).suggest("Where do you see yourself in five years?").text.contains("Its name"),"a number in common is no link")
            let scaled = Engine(cards:cards,records:[prepared("scale","How did you scale the search index for Acme customers?").record])
            check(["So how exactly did you scale the search index for the Acme customers?","How were you able to scale Acme's search index?"].allSatisfy { scaled.suggest($0).text == "Answer scale." },"the same question in other words")
            for question in ["How did you scale the search index for Acme customers in Europe last year?","Why did you scale the search index for Acme customers?"] {
                let similar = scaled.suggest(question)
                check(similar.generate && similar.alone(for:"").text == "Answer scale.","a similar prepared answer stands in as well: \(similar.label)")
            }
            // There is always something to say, and it never claims a fact about me or leaves a blank.
            for q in ["Tell me about a time you flew a plane.","Tell me about yourself.","Why do you want to be an astronaut?","What is a Merkle tree?","Write a function that prints a spiral matrix.",
                      "How would you design a ticket shop?","How would you evaluate a ranking model?","What do you think about remote work?","Kubernetes?","Hmm, so, the other thing"] {
                let bare = Engine(cards:[],records:[]).suggest(q), text = bare.alone(for:q).text
                check(bare.generate && text.sentences.count >= 2 && !text.contains("[") && !text.contains(where:\.isNumber) && text.first?.isASCII == true && !text.lowercased().contains("don’t know"),"always an answer: \(q) → \(text)")
            }
            for (label,fields,body) in [
                ("no questions",intro.replacingOccurrences(of:"asks:",with:"asks: []\nother:"),"# T\nHi."),
                ("empty list","id: b\ngroup: P\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nasks:","# T\nHi."),
                ("private",intro + "\nprivate: true\nkeywords: [knee injury]","# T\nHi."),("unknown kind",intro.replacingOccurrences(of:"kind: behavioral",with:"kind: chat"),"# T\nHi."),
                ("restriction",intro,"# T\nHi.\n- Do not say: My salary."),
                ("comment in a question",intro.replacingOccurrences(of:"and when?\"",with:"and when?\" # main"),"# T\nHi."),
                ("missing quote",intro.replacingOccurrences(of:"asks:\n",with:"asks: [\"Why us?, \"Why here?\"]\nother:\n"),"# T\nHi."),
                ("Chinese comma",intro.replacingOccurrences(of:"asks:\n",with:"asks: [\"Why us?\"，\"Why here?\"]\nother:\n"),"# T\nHi."),
                ("Chinese question",intro.replacingOccurrences(of:"Why did you leave, and when?",with:"为什么离开？"),"# T\nHi."),
                ("no space after the dash",intro.replacingOccurrences(of:"  - \"Why",with:"-\"Why"),"# T\nHi."),
                ("list after a value",intro.replacingOccurrences(of:"asks:\n  - ",with:"asks: "),"# T\nHi."),
                ("needs context",intro.replacingOccurrences(of:"Why did you leave, and when?",with:"Why?"),"# T\nHi."),
                ("wrong field name",intro.replacingOccurrences(of:"asks:",with:"questions:"),"# T\nHi."),
                ("full-width colon",intro.replacingOccurrences(of:"asks:",with:"asks："),"# T\nHi."),
                ("two questions",intro,"# T\nHi.\n\n# Why us?\nBecause."),("placeholder",intro,"# T\nI like [Company] a lot."),("too long",intro,"# T\n"+String(repeating:"word ",count:481))] {
                check(card(fields,body)?.usable == false,"blocked answer: \(label)")
            }
            check(card(intro,"# T\n"+String(repeating:"word ",count:470))?.usable == true,"an answer may be longer than a card")
            check(prepared("bar","Why us?",asks:"Why here? | Why this team?").asks == ["Why here?","Why this team?"],"a bar separates questions, as in Relay itself")
            // One group per company may hold the same question. Only one of them can be on.
            var companies = KnowledgeBase(facts:[prepared("acme","Why us?","Acme"),prepared("globex","Why us?","Globex"),answer])
            check(companies.answers.map(\.id) == ["intro"] && companies.clashes.keys.sorted() == ["acme","globex"],"two companies at once: neither is used")
            companies.hiddenGroups = ["Globex"]
            check(companies.answers.map(\.id) == ["acme","intro"] && companies.clashes.isEmpty,"switching one off frees the other")
            // A company's answer stands in for the general one, and takes its other questions along.
            func standing(_ id:String,_ title:String,_ group:String,for old:String) -> Fact {
                card("id: \(id)\ngroup: \(group)\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nreplaces: [\(old)]\nasks: [\"\(title)\"]","# \(title)\nAnswer \(id).")!
            }
            let mine = standing("acme-intro","Tell me about yourself","Acme",for:"intro")
            var stand = KnowledgeBase(facts:[answer,mine])
            check(stand.answers.map(\.id) == ["acme-intro"] && stand.clashes.isEmpty && stand.replaced["intro"]?.id == "acme-intro","a company's answer replaces the general one: \(stand.clashes)")
            let company = Engine(cards:cards,records:stand.answers.map(\.record))
            for question in ["Tell me about yourself.","So, walk me through your resume please","Why did you leave and when?"] {
                check(company.suggest(question).text == "Answer acme-intro.","the company's answer to: \(question)")
            }
            stand.hiddenGroups = ["Acme"]
            check(stand.answers.map(\.id) == ["intro"] && stand.replaced.isEmpty,"without the company's group the general answer is back")
            let twoGroups = KnowledgeBase(facts:[answer,mine,standing("globex-intro","Tell me about yourself","Globex",for:"intro")])
            let refused = twoGroups.clashes.keys.sorted(), left = twoGroups.answers.map(\.id)
            check(left == ["intro"] && refused == ["acme-intro","globex-intro"] && twoGroups.replaced.isEmpty,"two companies at once: the general answer is used")
            let chain = KnowledgeBase(facts:[prepared("c","Why Paris?"),standing("b","Why Rome?","B",for:"c"),standing("a","Why Oslo?","A",for:"b")])
            let kept = chain.answers.map(\.id), gone = chain.replaced.keys.sorted()
            check(kept == ["c","a"] && gone == ["b"],"an answer that is replaced replaces nothing")
            let loop = KnowledgeBase(facts:[standing("a","Why Oslo?","A",for:"b"),standing("b","Why Rome?","B",for:"a")])
            check(loop.answers.map(\.id) == ["a","b"] && loop.replaced.isEmpty,"two answers that name each other both stay")
            check(standing("self","Why Bern?","A",for:"self").problem?.contains("自己") == true && card(ready + "\nreplaces: [intro]","# T\n- Fact: A.")?.problem?.contains("定稿") == true,"only an answer can replace, and only another one")
            // Short follow-ups mean the subject we are on. Each answer says which angle of its topic it covers.
            func about(_ id:String,_ topic:String,_ title:String,covers:String = "",follow:String = "") -> Fact {
                card("id: \(id)\ngroup: P\ntopic: \(topic)\nstatus: active\nchecked: 2026-12-01\nsources: [x]\ncovers: [\(covers)]\nfollow_ups: [\(follow)]\nasks: [\"\(title)\"]","# \(title)\nAnswer \(id).")!
            }
            let talks = [about("robot","Robot arm","Tell me about the robot arm"),about("robot-hard","Robot arm","What was the hardest part of the robot arm?",covers:"hardest"),
                         about("robot-test","Robot arm","How did you test the robot arm?",covers:"metric, status"),about("robot-grip","Robot arm grip","How does the grip work?",covers:"hardest"),
                         about("map","Map app","Tell me about the map app",covers:"team"),about("map-hard","Map app","What was the hardest part of the map app?",covers:"hardest",follow:"\"Is the map data yours?\""),
                         about("map-one","Map app","Why is the map blue?",covers:"redo"),about("map-two","Map app","Why is the map round?",covers:"redo")]
            check(talks.allSatisfy(\.usable),"follow-up answers: \(talks.compactMap(\.problem))")
            let talk = Engine(cards:cards,records:talks.map(\.record))
            func turn(_ question:String,_ prior:Turn? = nil) -> Turn {
                var t = Turn(question:question,suggestion:talk.suggest(question,prior:prior))
                t.place(after:prior,in:talk)
                return t
            }
            let robot = turn("So tell me about the robot arm."), mapped = turn("Tell me about the map app",robot)
            for (question,prior,expected) in [
                ("What was the hardest part?",robot,"robot-hard"),("And what was the biggest challenge you faced in this project?",robot,"robot-hard"),("What was the hardest part of that?",mapped,"map-hard"),
                ("How do you know it works?",robot,"robot-test"),("How did you test it?",robot,"robot-test"),("Is it live?",robot,"robot-test"),
                ("Is the map data yours?",mapped,"map-hard"),("So is the map data yours, please?",turn("Did it work?",mapped),"map-hard"),("Is the map data yours?",robot,""),("What was the hardest part?",turn("How does the grip work?",robot),"robot-hard"),
                ("What would you do differently?",mapped,""),("What was the hardest part?",turn("What is an index?",robot),"robot-hard"),("How does it work?",turn("What is an index?",robot),""),
                ("Is it live?",turn("What is an index?",robot),"")] {
                let said = talk.suggest(question,prior:prior)
                check(expected.isEmpty ? said.generate || !said.text.hasPrefix("Answer") : said.text == "Answer \(expected).","\(question) after \(prior.question): \(said.text)")
            }
            // The quick facts everybody asks for next: the tools, the data, the model, how long it took.
            for (aspect,asked) in [
                (Aspect.stack,["What tech stack did you use?","Which tools did you use for it?","What languages do you use?","And what was the stack?","What is it written in?","What did you build that with?","What about the stack?"]),
                (.storage,["Which database did you use?","What kind of database is it?","What database is behind it?","Where do you store the data?","Where is the data stored?","And the database?","What does the database do?"]),
                (.data,["What data did you use?","What kind of data was it?","Which data set did you train it on?","Where did the data come from?","Where did you get the data?","How much data did you have?","How much data was there?","How big was the data set?","What did the data look like?","What about the data?"]),
                (.model,["Which model did you use?","What kind of model is it?","What language model does it run on?","Which LLM is behind it?","Which model?","And the model?"]),
                (.ai,["Did you use an LLM?","Does it use AI?","Is there a language model in it?","Where does the AI come in?","What does the model do?"]),
                (.time,["How long did it take?","How long did that take you to build?","How much time did it take?","How long did the whole thing take?","How long did you work on it?","How long have you been working on it?","How long were you there?","How long was the project?","How much time did you spend on it?","When was that?","When did you build it?","When did you start?"]),
                (.users,["Who is it for?","Who was that made for?","Who are the users?","Who used it?","How many people used it?","How many users does it have?","Did anyone actually use it?","What about users?"]),
                (.speed,["How fast is it?","How fast?","What is the latency?","How long does it take to run?","How long does one run take?","Is it fast enough?","What about latency?"]),
                (.cost,["How much does it cost?","How much did it cost you?","How much does one run cost?","What does it cost to run?","What does a single call cost?","How expensive is it?","Is it expensive to run?","What was the cost?","And the cost?"]),
                (.demo,["Can I see it?","Could I look at the code?","Is there a live demo?","Do you have a link?","Is it open source?","Is the code public?","Where can I find the code?","Can you show me?","Can you show me a demo?"]),
                (.learned,["What did you learn?","What did you learn from that?","Did you learn anything new?","What did you take away from it?","What was your biggest takeaway?","What was the main thing you learned?"]),
                (.scale,["Would it scale?","How does that scale?","How would you scale it?","What breaks first?","What about scalability?"]),
                (.code,["Did you write all the code yourself?","How much of it did AI write?","How much did AI write?","Did AI write the code?","Did AI write any of it?","Did you use AI to write it?","Who wrote the code?"]),
                (.ai,["Is a model used?","Was a language model involved?","Is there a language model in it?"]),(.stack,["What did you build it with?","What did you use to build it?"]),(.metric,["Which metric did you use?","What about accuracy?"]),(.team,["How many people were on the team?"]),(.status,["Is it live?","Who uses it?"]),(.role,["Did you write it yourself?","Who wrote the paper?"]),
                // The ones about the project itself, the way people say them.
                (.hardest,["What was the hardest part?","What was the hardest part of your own project?","And the hardest part?","What was the most challenging part of it?","What was the biggest challenge?","What challenges did you run into?","What kind of challenges did you face?","What were some of the challenges?","Were there any challenges?",
                           "What was hard about that?","What was difficult about it?","What gave you the most trouble?","Where did you get stuck?","What did you struggle with?","Which part was the most difficult?","What problems did you have?","What was the trickiest problem you had to solve?"]),
                (.limits,["What are the limitations?","What are its limits?","Does it have any limitations?","Are there any limitations?","What's the biggest weakness?","Where does it fail?","When does it break?","What does it get wrong?","What kind of mistakes does it make?","What doesn't it do well?","What can't it do?","What's missing?"]),
                (.next,["What would you do next?","What's the next step?","What would be the next step?","What's next for it?","What would you do with more time?","Where would you go from here?"]),
                (.redo,["What would you do differently?","What would you do differently now?","If you could start over, what would you do differently?","If you did it again, what would you change?","Looking back, what would you change?","Would you do anything differently?","Is there anything you would change?","How would you improve it?","What could be better?","Any regrets?","What would you improve?"]),
                (.result,["What was the result?","What were the results?","And the results?","How did it go?","How did it turn out?","How well does it work?","How well did it work?","Does it work?","Did it help?","What was the impact?","What impact did it have?","What did it achieve?","What kind of results did you get?","How good is it?","What came out of it?"]),
                (.metric,["How did you test it?","How did you evaluate it?","How did you measure that?","How do you know it works?","How do you know it's right?","How do you know that it's accurate?","How can you be sure it works?","How did you make sure it works?","How did you make sure that it was correct?","How did you check that it works?","How did you measure the accuracy?"]),
                (.role,["What was your role?","What was your part in it?","What was your contribution?","Which parts were yours?","Which part did you write?","What did you do exactly?","What exactly did you build?","What did you do yourself?","How much of it did you do yourself?","How much of that was you?","Did you build it on your own?","What were you responsible for?"]),
                (.team,["Did you work alone?","Were you alone on this?","How big was the team?","How many people worked on it?","Was it a team project?","Was this a group project?","How did you split the work?","How did you divide up the tasks?","Who did you work with?","Who else was on the team?","Who did what?"]),
                (.status,["Is it in production?","Is anyone using it?","Are people using it?","Is it still running?","Is it finished?","Did it ship?","Was it ever used?","Where is it now?","What's the current status?"]),
                (.why,["Why did you build it?","Why did you start it?","What made you start this?","What was the motivation?","How did you come up with the idea?","Where did the idea come from?"]),
                (.how,["How does it work?","How does that work exactly?","How did you do it?","How did you do that?","How did you build it?","How is it built?","How is it structured?","What's the architecture?","What does the architecture look like?","What happens behind the scenes?","Can you walk me through how it works?"]),
                (.failure,["What went wrong?","Did anything go wrong?","Did anything break?","What broke?","What didn't work?"])] {
                for question in asked { check(SpeechRules.aspect(question) == aspect,"\(question) asks for \(aspect), not \(SpeechRules.aspect(question).map(\.rawValue) ?? "nothing")") }
            }
            // Close to those, and about something else: me, their company, a course, or one step of the story.
            for question in ["Why did you build it yourself?","Why did you write it on your own?","What did you do next?","What did you do first?","What's next?","What are you doing now?","What do you struggle with?","What do you do differently from others?","What was the hardest course?","What was the hardest class you took?","What challenges do you see for AI?",
                             "What would you change about our product?","What would you do in your first week?","What would you do if it breaks?","How would you do it here?","How did the interview go?","How do you measure latency?","How do you know a good engineer?","How do you split a string?","What impact will AI have?","What is the result of two plus two?","What is the goal of a unit test?","Who did you report to?"] {
                check(SpeechRules.aspect(question) == nil,"\(question) is about something else: \(SpeechRules.aspect(question)?.rawValue ?? "")")
            }
            for question in ["What data structure did you use?","What data structures do you know?","What about the data structure?","Which language do you like best?","What tools do engineers need?","What model of car do you drive?",
                             "How long does it take to learn Swift?","How long did you live in Canada?","When did you start at Shell?","When can you start?","How fast can you learn?","What is the cost of a lookup?","How much would you like to earn?",
                             "How many people?","How many people work for Apple?","Who is your role model?","Who is it?","Can I ask you something?","Can you show me how a heap works?","What did you learn in your database course?","What did you use the heap for?",
                             "How do you scale a database?","Did AI change your field?","Does it use a heap?","Is there a race condition in it?","Is the data clean?","Which model would you use?","What is a database?","Which databases have you used?","What made the query slow?","How long would it take to build the tool?",
                             "What tools does it have?","What is tool use in a language model?","How much time do we have?","How long do we have today?",
                             // About me and the job, a repeat, or what the system does.
                             "Are you available?","Are you available in May?","Can I send you the link?","Is that what you see?","How did you get paid?","How much did they pay you?","Was it paid?","How long have you been here?","How many hours do you work?","How long will you be here?",
                             "How long would it take you?","How quickly did you get it done?","What did you learn about us?","What would you learn here?","Have you worked with customers?","Can you show me that again?","How long did it take to run?","What does it learn from?","Where does the model run?",
                             "Does the model actually work?","Did you build the model?","What data does it collect?","Where does the data go?","What did you do with the data?","What tools did you build?","What would you do with more data?","What would you do if you had more people?","How would you get more users?","What did you make?","What did you build it for?"] {
                check(SpeechRules.aspect(question) == nil,"\(question) is no quick fact: \(SpeechRules.aspect(question)?.rawValue ?? "")")
            }
            let quick = Engine(cards:cards,records:(talks + [about("robot-time","Robot arm","How long did the robot arm take?",covers:"time"),about("robot-data","Robot arm","Where do the moves of the robot arm come from?",covers:"data, model")]).map(\.record))
            func fact(_ question:String,after prior:Turn) -> String { quick.suggest(question,prior:prior,contextTerms:prior.question,adapting:true).text }
            check(fact("How long did it take?",after:robot) == "Answer robot-time." && fact("And what data did you use?",after:robot) == "Answer robot-data." && fact("Which model did you use?",after:robot) == "Answer robot-data.","quick facts about the arm")
            check(!fact("How long did it take?",after:mapped).hasPrefix("Answer") && !fact("What data did you use?",after:mapped).hasPrefix("Answer"),"and nothing about the map that belongs to the arm")
            check(!Aspect.core.contains(.stack) && Aspect.core.contains(.doubt),"a project without a card on its tools has no gap")
            // The result, the limits and the next step have answers of their own. Until they do, the closest one says it.
            check(SpeechRules.aspects(of:"What was the result?") == [.result,.metric] && SpeechRules.aspects(of:"What are the limitations?") == [.limits,.redo] && SpeechRules.aspects(of:"What would you do next?") == [.next,.redo] && SpeechRules.aspects(of:"What does it get wrong?") == [.limits,.failure] && SpeechRules.aspects(of:"How did you test it?") == [.metric],"what comes second")
            check(![Aspect.result,.limits,.next].contains(where:Aspect.core.contains),"and a project without them has no gap")
            check(talk.suggest("What was the result?",prior:robot).text == "Answer robot-test.","the test tells the result")
            let arm = Engine(cards:cards,records:(talks + [about("robot-result","Robot arm","What came out of the robot arm?",covers:"result"),about("robot-next","Robot arm","What comes next for the robot arm?",covers:"next"),about("robot-redo","Robot arm","What would you change about the robot arm?",covers:"redo"),about("robot-how","Robot arm","How does the robot arm move?",covers:"how"),about("robot-red","Robot arm","Why is the robot arm painted red?")]).map(\.record))
            func said(_ question:String,after prior:Turn) -> String { arm.suggest(question,prior:prior).text }
            func on(_ question:String,_ prior:Turn? = nil) -> Turn { var t = Turn(question:question,suggestion:arm.suggest(question,prior:prior)); t.place(after:prior,in:arm); return t }
            let start = on("Tell me about the robot arm.")
            for (question,id) in [("What was the result?","result"),("How did you test it?","test"),("What would you do next?","next"),("What would you do differently?","redo"),("What are the limitations?","redo"),("How did you do that?","how"),("How does it work?","how")] {
                check(said(question,after:start) == "Answer robot-\(id).","\(question) → \(said(question,after:start))")
            }
            // "How did you do that?" means the last thing I said. That is the whole project only right after "Tell me about it".
            let red = on("Why is the robot arm painted red?",start)
            check(red.suggestion.text == "Answer robot-red." && !said("How did you do that?",after:red).hasPrefix("Answer") && said("How does it work?",after:red) == "Answer robot-how.","that is the paint: \(said("How did you do that?",after:red))")
            for prior in [on("What was the hardest part?",start),on("Tell me about the robot arm. What was the hardest part?")] {
                check(prior.suggestion.text.hasSuffix("Answer robot-hard.") && !said("How did you do that?",after:prior).hasPrefix("Answer") && !said("And how did you implement that?",after:prior).hasPrefix("Answer"),"that is the hardest part: \(said("How did you do that?",after:prior))")
                check(said("How does it work?",after:prior) == "Answer robot-how." && said("How did you build it?",after:prior) == "Answer robot-how.","and it is the arm")
            }
            check(!said("Interesting. What was the hardest part? How did you do that?",after:start).contains("robot-how"),"also in one breath: \(said("What was the hardest part? How did you do that?",after:start))")
            // The same question in other words has the prepared answer too. One that only looks alike does not.
            let alike = [about("yield","Factory","What is first pass yield?"),about("yield-gap","Factory","Why is first pass yield lower than final yield?"),about("docker","Skills","Have you used Docker?"),
                         about("power","Robot arm","What happens when the robot arm loses power?"),about("people","Robot arm","How many people built the robot arm?"),about("live","Robot arm","Is it in production?",covers:"status"),
                         about("clash","Me","Tell me about a time you disagreed with a teammate"),about("load","Map app","Why does only 86 percent of the map load?"),about("users","Map app","Who uses the map app?",covers:"status"),
                         about("leak","Skills","What is a memory leak on the heap?")]
            check(alike.allSatisfy(\.usable),"answers to compare: \(alike.compactMap(\.problem))")
            let words = Engine(cards:cards,records:alike.map(\.record))
            for (question,expected) in [
                ("Could you explain what first-pass yield means?","yield"),("How come the first pass yield is so much lower than the final yield?","yield-gap"),("How comfortable are you with Docker?","docker"),("Do you know Docker?","docker"),
                ("And what if the robot arm suddenly loses power?","power"),("How large was the team that built the robot arm?","people"),("Did you ever have a conflict with a colleague?","clash"),("Only 86 percent of the map loads. Why is that?","load"),
                ("Why did you use Docker?",""),("When did you build the robot arm?",""),("How old is the robot arm?",""),("Where is the robot arm?",""),("Why does only 40 percent of the map load?",""),("What is first pass yield in a hospital?",""),
                ("How would you raise the first pass yield?",""),("Have you used Kubernetes?",""),("What happens when the map loses power?",""),("You have used Docker. How would you teach welding?","")] {
                let found = words.suggest(question)
                check(expected.isEmpty ? found.generate : found.text == "Answer \(expected).","\(question) → \(found.text)")
            }
            func next(_ question:String,_ prior:String,_ kind:Kind? = nil) -> Suggestion {
                words.suggest(question,prior:Turn(question:prior,suggestion:words.suggest(prior,forced:kind)),contextTerms:prior,adapting:true)
            }
            // The question bank as well, also in the middle of a conversation. A design or code may depend on what was said before.
            for (question,start) in [("What is precision and recall?","Precision asks"),("How do you avoid a deadlock?","It’s when two tasks"),("So what is a Bloom filter?","It’s a small, fast way"),("How would you reduce hallucinations?","I’d start by reading")] {
                let found = words.suggest(question,contextTerms:"We have 30 minutes today",adapting:true)
                check(found.text.hasPrefix(start) && !found.generate,"\(question) → \(found.text.prefix(60))")
            }
            for question in ["What’s the difference between concurrency and multithreading?","How would you evaluate a RAG system without labels?","Design a rate limiter.","What is a Merkle tree?"] {
                check(words.suggest(question,contextTerms:"We have 30 minutes today",adapting:true).generate,"\(question) goes to the model")
            }
            check(words.suggest("Is it in production?").text == "Answer live." && next("Is it in production?","Who uses the map app?").text != "Answer live.","\"it\" is the project we are on")
            check(next("What about a heap?","Write a function that finds the k largest numbers.",.coding).generate && !words.suggest("What is a leak on the heap?").generate,"a hint about my code is no question of its own")
            // "That sounds too good to be true" means the number I have just said.
            func number(_ id:String,_ title:String,_ body:String,covers:String) -> Fact {
                card("id: \(id)\ngroup: P\ntopic: Robot arm\nstatus: active\nchecked: 2026-12-01\nsources: [x]\ncovers: [\(covers)]\nasks: [\"\(title)\"]","# \(title)\n\(body)")!
            }
            let claims = [number("speed","How fast is the arm?","It moves in 12 milliseconds.",covers:"how"),number("speed-doubt","Is the arm really that fast?","I timed 40 moves, and the slowest took 12 milliseconds.",covers:"doubt"),
                          number("reach","How far does it reach?","It reaches 90 centimetres.",covers:"role"),number("reach-test","How did you check the reach?","I measured 90 centimetres with a tape.",covers:"metric")]
            check(claims.allSatisfy(\.usable),"doubted numbers: \(claims.compactMap(\.problem))")
            let claim = Engine(cards:cards,records:claims.map(\.record))
            func said(_ question:String) -> Turn { Turn(question:question,suggestion:claim.suggest(question)) }
            check(claim.suggest("That seems too good to be true.",prior:said("How fast is the arm?")).text.hasPrefix("I timed 40"),"the answer for a doubted number")
            check(claim.suggest("12 milliseconds sounds very fast.",prior:said("How fast is the arm?")).text.hasPrefix("I timed 40"),"named again")
            let reach = claim.suggest("That sounds very high.",prior:said("How far does it reach?"))
            check(reach.text == "I measured 90 centimetres with a tape.","another number of the same subject has its own answer: \(reach.text)")
            let unknown = claim.suggest("5 people sounds very low.",prior:said("How far does it reach?"))
            check(unknown.generate && unknown.angle == .doubt && unknown.kind == .behavioral && unknown.text == Angle.doubt.opener(.behavioral),"a number no answer is about goes to the model: \(unknown.text)")
            check(Fact.figures("From 380 to 1.8 ms on 300,000 rows, 5 times, 86%.") == ["380","1.8","300000","86"] && Fact.figures("5 people",digits:true) == ["5"] && Fact.figures("").isEmpty,"whole figures")
            check(unknown.alone(for:"").text == Angle.doubt.fallback(.behavioral),"and there is something to say without it")
            check(talk.suggest("What was the hardest part?").generate && talk.suggest("What was the hardest part?",prior:turn("What was the hardest part?",robot)).text != "Answer robot-hard.","no subject, or the same words twice in a row")
            // Everything asked in one breath.
            let two = talk.suggest("Great, thanks. Tell me about the robot arm. What was the hardest part?")
            check(two.text == "Answer robot.\n\nAnswer robot-hard." && two.hits.count == 2 && !two.generate,"two questions, two prepared answers: \(two.text)")
            check(talk.suggest("Tell me about the map app, and what was the hardest part?").text == "Answer map.\n\nAnswer map-hard.","a second question after \"and\"")
            check(talk.suggest("Hi Sam, thanks for joining us today. Tell me about the map app.").text == "Answer map.","a greeting changes nothing")
            check(talk.suggest("Tell me about the map app. How much did it cost?").generate,"a question without a prepared answer goes to the model")
            check(talk.suggest("We only have old phones here. Tell me about the map app.").generate,"a condition goes to the model")
            let doubt = Engine(cards:cards,records:[about("doubt","Me","You have never worked with robots").record])
            for question in ["You have never worked with robots. Is that a problem?","So you've never worked with robots. How would you handle that?","You have never worked with robots. What do you think?"] {
                check(doubt.suggest(question).text == "Answer doubt.","a statement and a question about it: \(question)")
            }
            check(doubt.suggest("You have never worked with robots. How would you learn to weld?").generate,"another question after a statement")
            for (one,other) in [("What's your role?","what is your role please"),("whats your role","What’s your role, and why?"),("You don't like it?","you do not like it"),("I can't go","i cannot go"),("You'd like to add?","you would like to add"),("Have you used Node.js?","have you used NodeJS")] {
                check(Engine.key(one) == Engine.key(other),"\(one) = \(other): \(Engine.key(one)), \(Engine.key(other))")
            }
            check(Engine.key("What is your role?") != Engine.key("What was your role?") && Engine.key("Can you?") != Engine.key("Can't you?") && Engine.key("Tell me why") != Engine.key("Tell me"),"different questions stay apart")
            check(card("id: f\ngroup: P\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nfollow_ups: [\"难吗？\"]\nasks: [\"Why?? Why Bern?\"]","# Why Bern?\nBecause.")?.problem?.contains("英文") == true &&
                  card(ready + "\nfollow_ups: [\"Why?\"]","# T\n- Fact: A.")?.problem?.contains("定稿") == true,"follow-ups are English and belong to an answer")
            let mixed = KnowledgeBase(facts:[answer,good])
            check(mixed.cards.map(\.id) == ["a"] && mixed.answers.map(\.id) == ["intro"] && mixed.enabled.count == 2 && mixed.coverage.map(\.topic) == ["Queue"],"answers are counted apart")
            let old = try JSONDecoder().decode(KnowledgeBase.self,from:Data(#"{"version":1,"folder":"","facts":[{"id":"a","group":"G","topic":"T","title":"T","body":"- A","status":"active","secret":false,"keywords":[],"covers":[],"sources":["x"],"checked":"2026-12-01","file":"a.md"}],"hiddenGroups":[],"gaps":[]}"#.utf8))
            check(old.cards.count == 1 && old.answers.isEmpty,"a snapshot from an earlier version still opens")
            let vault = FileManager.default.temporaryDirectory.appendingPathComponent("relay-vault-"+UUID().uuidString)
            defer { try? FileManager.default.removeItem(at:vault) }
            let folder = vault.appendingPathComponent("Cards")
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            // The card folder is a vault of its own inside the larger one, and the source notes are outside it.
            for place in [vault,folder] { try FileManager.default.createDirectory(at:place.appendingPathComponent(".obsidian"),withIntermediateDirectories:true) }
            func write(_ name:String,_ id:String,_ source:String) throws {
                try Data("---\nid: \(id)\ngroup: G\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [\"\(source)\"]\n---\n# \(id)\n- Fact: A.".utf8).write(to:folder.appendingPathComponent(name))
            }
            try write("one.md","one","[[sub/Old note#Part|x]]"); try write("two.md","two","[[Edited]]"); try write("three.md","three","[[Gone]]")
            try write("copy1.md","same","repo: a"); try write("copy2.md","same","repo: a")
            for (name,time) in [("Old note","2026-11-01"),("Edited","2026-12-05")] {
                let url = vault.appendingPathComponent(name+".md")
                try Data("x".utf8).write(to:url)
                try FileManager.default.setAttributes([.modificationDate:Fact.day(time)!],ofItemAtPath:url.path)
            }
            for (name,question) in [("a1","Why us?"),("a2","why us"),("a3","Why me?")] {
                try Data("---\nid: \(name)\ngroup: G\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nasks:\n  - \"\(question)\"\n---\n# Title \(name)\nBecause.".utf8).write(to:folder.appendingPathComponent(name+".md"))
            }
            for (name,question,old) in [("b1","Who are you?","a3"),("b2","What do you do?","a3"),("b3","Why now?","a9")] {
                try Data("---\nid: \(name)\ngroup: H\ntopic: T\nstatus: active\nchecked: 2026-12-01\nsources: [x]\nreplaces: \(old)\nasks:\n  - \"\(question)\"\n---\n# Title \(name)\nBecause.".utf8).write(to:folder.appendingPathComponent(name+".md"))
            }
            try Data([0xFF,0xFE,0xC3]).write(to:folder.appendingPathComponent("broken.md"))
            let found = try KnowledgeFolder.read(folder)
            func note(_ id:String) -> String { found.facts.first { $0.id == id }?.note ?? "" }
            check(note("one").isEmpty && note("two").contains("Edited") && note("three").contains("找不到") && found.unreadable == ["broken.md"],"source notes")
            check(found.facts.filter { $0.id == "same" }.allSatisfy { !$0.usable && $0.problem?.contains("重复") == true },"repeated id blocks both")
            let same = found.facts.filter(\.isAnswer)
            check(same.first { $0.id == "b1" }?.problem?.contains("b2.md") == true && same.first { $0.id == "b3" }?.usable == true && note("b3").contains("a9"),"two stand-ins for one answer block each other, an unknown one is only a note")
            check(same.filter { $0.usable && $0.group == "G" }.map(\.id) == ["a3"] && same.first { $0.id == "a1" }?.problem == "和 a2.md 有相同的问法，请改掉一处","two answers to one question block each other")
            check((try? KnowledgeFolder.read(vault.appendingPathComponent("none"))) == nil,"missing folder is an error")
        }
        for card in cards {
            for form in [card.question]+card.aliases {
                let r = blank.suggest(form)
                // A behavioral guide is a frame with blanks, so it never stands on screen as an answer.
                check(r.kind == card.kind && (card.isGuide ? r.generate && !r.text.contains("[") : !r.generate && r.text == card.answer),form)
            }
        }
        let saved = Record(type:.pair,title:"How do you evaluate a RAG pipeline?",tags:"Walk me through your RAG evaluation|Describe your eval strategy",body:"Reviewed draft",kind:.ml)
        let old = Record(type:.story,title:"Old",tags:"disagreement",body:"Outdated",active:false)
        let story = Record(type:.story,title:"Service ownership",tags:"conflict",body:"I disagreed with another engineer over a rollout.")
        let target = Record(type:.target,title:"ML Engineer",body:"Must know Kubernetes.")
        let engine = Engine(cards:cards,records:[target,old,saved,story])
        check(engine.suggest("Okay, so how do you evaluate a RAG pipeline?").text == saved.body,"prepared priority")
        check(engine.suggest("Describe your eval strategy.").text == saved.body,"aliases")
        check(engine.suggest("Describe your eval strategy in a multilingual setting.").text != saved.body,"preserve constraints")
        let answer = engine.suggest("Tell me about a time you had a disagreement.")
        check(answer.generate && answer.text == Engine.example && answer.alone(for:"").text == story.body,"grounded behavioral")
        let follow = engine.suggest("What would you do differently?",prior:Turn(question:"Tell me about a time you had a disagreement.",suggestion:answer))
        check(follow.hits.first?.record == story,"followup")
        let kube = engine.suggest("Tell me about a time you used Kubernetes.")
        check(kube.label == Engine.noStory && kube.generate && !kube.text.contains("[") && !kube.alone(for:"Tell me about a time you used Kubernetes.").text.contains("Kubernetes"),"job requirement is not experience")
        check(engine.suggest("How would you design a RAG system?").kind == .design,"combined design")
        check(engine.suggest("Write a function to rank documents by cosine similarity.").kind == .coding,"combined coding")
        check(engine.suggest("Write a Python function to test if a string is a palindrome.").kind == .coding,"language before function")
        check(engine.suggest("What is garbage collection in Java?").kind == .technical,"language concept")
        for q in ["Two changes. Ignore lines with a 5xx status. Show me the updated top_endpoints.",
                  "Now intervals that only touch should stay separate. Write insert(intervals, new) that returns the merged list.",
                  "Now the limit should come from the constructor. Can you write the full class?",
                  "Given a grid of ones and zeros, count the islands."] {
            check(SpeechRules.classify(q) == .coding,"coding without a language: \(q)")
        }
        check(engine.suggest("And instead of merging a list, write insert(intervals, new) that returns the merged list.").kind == .coding,"code name survives canonical form")
        check(engine.suggest("Change it so each character may appear twice. Call it longest_twice(s).").kind == .coding,"snake case name")
        check(SpeechRules.classify("Now handle the case where a client is new. Can you rewrite it?",prior:.coding) == .coding,"code change after coding")
        // Whole app path: canonical text plus the raw question, as Workspace.ask uses it.
        for q in ["Write insert(intervals, new) that returns the merged list. Try to achieve linear time.",
                  "Write count_islands(grid) yourself, without any library calls.",
                  "Can you write rank_docs(query, docs) so a coworker can call it from the search service?"] {
            check(engine.suggest(q).kind == .coding,"coding with a behavioral word: \(q)")
        }
        for (q,want) in [("Design a URL shortener where each short_code maps to a long URL.",Kind.design),
                         ("Design a key-value store with a write_ahead_log for durability.",.design),
                         ("How would you design the API? For example GET /users/{user_id} returns the profile.",.design),
                         ("How would you update the model(s) when the data drifts?",.ml),
                         ("How do you define the loss function L(y, y_hat) for imbalanced classes?",.ml)] {
            check(engine.suggest(q).kind == want,"field name is not a code request: \(q)")
        }
        check(engine.suggest("What does status_code 429 mean and how should a client back off?").kind != .coding,"status code question")
        check(engine.suggest("When you update the retriever, how do you keep top_k results stable?").kind != .coding,"top_k mention")
        let coded = Turn(question:"Two sum",suggestion:engine.suggest("Two sum"))
        for (q,want) in [("Let's move on. How would you design a key-value store that handles heavy write traffic?",Kind.design),
                         ("Okay, let's switch to system design. Design a news feed where users write posts and follow each other.",.design),
                         ("Different topic. How would you update the model when you see feature drift in production?",.ml)] {
            check(engine.suggest(q,prior:coded).kind == want,"new topic after coding: \(q)")
        }
        check(engine.suggest("Change it so each character may appear twice and return the substring.",prior:coded).kind == .coding,"spoken change after coding")
        check(SpeechRules.classify("What does a load balancer (like nginx) do?") == .technical,"aside in parentheses is not code")
        check(SpeechRules.classify("Tell me about a time you had to write a design doc.") == .behavioral,"writing story is not code")
        check(engine.suggest("def foo(x): return x").kind == .coding,"pasted snippet")
        check(engine.suggest("How should we measure retrieval performance?").kind == .ml,"ML")
        check(engine.suggest("What is the space complexity?",prior:Turn(question:"Two sum",suggestion:engine.suggest("Two sum"))).kind == .coding,"coding continuation")
        let codeText = "My idea.\n```python\ndef solve(a):\n" + String(repeating:"    # inner loop\n",count:90) + "    return a[-1]\n```\nO(n)."
        var implementation = Turn(question:"Write solve(a)",suggestion:Suggestion(kind:.coding,text:codeText,label:"代码未运行"),more:"Extra notes.")
        let original = implementation.full
        implementation.shorten(to:"Short explanation.")
        check(implementation.brief && implementation.more.isEmpty && implementation.codeReference?.code.contains("return a[-1]") == true,"shortening does not lose code")
        let explanation = LocalModel.prompt(question:"What is the space complexity?",suggestion:implementation.suggestion,code:implementation.codeReference,context:"[Me] I used a different loop.")
        check(explanation.contains("return a[-1]") && explanation.contains("Only include code if explicitly requested") && explanation.contains("[Me] I used a different loop."),"explain this code, prioritizing actual speech")
        let change = LocalModel.prompt(question:"Please update the function to handle duplicates.",suggestion:implementation.suggestion,code:implementation.codeReference,context:"",onDevice:true)
        check(change.contains("middle omitted") && change.contains("def solve(a)") && change.contains("return a[-1]") && change.contains("runnable"),"bounded code excerpt retains signature and return")
        implementation.restore()
        check(implementation.full == original && !implementation.brief && implementation.original == nil && implementation.suggestion.label == "代码未运行","restore original including continuation")
        let incomplete = Turn(question:"Modify it.",suggestion:Suggestion(kind:.coding,text:"```python\ndef half",label:""),previousCode:implementation.codeReference)
        check(incomplete.codeReference?.code.contains("return a[-1]") == true,"partial stream never supplants a complete draft")
        for q in ["Change it so repeated keys are allowed.", "Update the code to handle empty input.", "Rewrite the function without recursion."] {
            check(SpeechRules.addressed(q) && SpeechRules.continuesCode(q) && engine.suggest(q,prior:coded).kind == .coding,"spoken imperative: " + q)
            check(SpeechRules.cue("Mike, "+q,names:"Alex",prior:"Two sum") == .none,"handoff to named peer")
        }
        check(!SpeechRules.continuesCode("Next question. Write a function that reverses a list."),"new exercise")
        check(engine.suggest("What did you learn from that?",prior:coded).kind == .behavioral,"a lesson is not more code")
        check(engine.suggest("What about model evaluation?",prior:coded).kind == .ml,"specific model topic overrides vague follow-up")
        check(engine.suggest("Write reverse(s) in linear time.").kind == .coding,"s is a common string parameter")
        let pasted = "Find the shortest path. " + String(repeating:"x",count:4000) + "Return -1 for disconnected nodes."
        let longPrompt = LocalModel.prompt(question:pasted,suggestion:implementation.suggestion,context:"")
        check(pasted.keepingEnds(3600).count == 3600 && longPrompt.contains("Find the shortest path") && longPrompt.hasSuffix("Return -1 for disconnected nodes."),"preserve constraint at end of long screen task")
        check(engine.suggest("Why are you interested in this company?").kind == .behavioral,"motivation")
        for q in ["Ok, tell me about yourself","Given an array of integers find a pair","How would you evaluate retrieval", "Can you clarify?", "What about memory","Explain binary search","Why?"] {
            check(SpeechRules.isQuestion(q),q)
        }
        for q in ["Thanks.", "Sounds good.", "How would you", "Our team works on data.", "","You can use Python."] {
            check(!SpeechRules.isQuestion(q),q)
        }
        var speech = Utterances()
        _ = speech.receive("How would",start:0,final:false)
        _ = speech.receive("How would you",start:0,final:true)
        _ = speech.receive("design a rate limiter?",start:0.6,final:false)
        check(speech.consume() == "How would you design a rate limiter?", "joins fragments")
        check(speech.receive("design a rate limiter?",start:0.6,final:true) == nil,"duplicate suppression")
        _ = speech.receive("Why?",start:2.3,final:true)
        check(speech.consume() == "Why?", "fresh question")
        // Noise is written down as commas. It is no line of its own, and a question after it is whole.
        for noise in [", , , , , ,",","," ,  , "] { check(speech.receive(noise,start:3,final:true) == nil && speech.current.isEmpty,"no words in \(noise)") }
        check(speech.receive(", , , , Um, yeah, what's your hobby?",start:4,final:true) == "Um, yeah, what's your hobby?" && speech.consume() == "Um, yeah, what's your hobby?","words after noise")
        check(speech.receive("In 2024, 1,000 people, , , asked,",start:5,final:true) == "In 2024, 1,000 people, asked,","ordinary commas stay")
        _ = speech.consume()
        check(MeetingAudio.belongs("com.google.Chrome.helper",to:"com.google.Chrome"),"chrome helper")
        for helper in ["us.zoom.xos","us.zoom.caphost","us.zoom.CptHost","us.zoom.ZoomMeeting","us.zoom.ZoomHybridConf"] {
            check(MeetingAudio.belongs(helper,to:"us.zoom.xos"),"Zoom meeting process \(helper)")
        }
        for other in ["us.zoom.ZoomAgent","us.zoom.caphost.other","us.zoom.xos.fake","com.google.Chrome"] {
            check(!MeetingAudio.belongs(other,to:"us.zoom.xos"),"Exclude unrelated source \(other)")
        }
        // The check before a meeting only measures how loud it is. Handing that sound to the speech framework ended the app.
        for (rate,channels) in [(48_000.0,AVAudioChannelCount(2)),(48_000,1),(44_100,1),(16_000,1)] {
            let format = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:rate,channels:channels,interleaved:true)!
            let block = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:480)!
            block.frameLength = 480
            for i in 0..<480*Int(channels) { block.floatChannelData![0][i] = i == 100 ? 0.5 : 0 }
            var heard = [Float]()
            let sink = InputSink(meter:{ heard.append($0) })
            MeetingAudio.deliver(block.audioBufferList,format:format,sink:sink)
            check(heard == [0.5],"measure \(Int(rate)) Hz, \(channels) channels without speech")
        }
        // During a call in another app, the built-in microphone has three channels without a speaker position. They came out as silence.
        for (channels,loud) in [(1,[0]),(2,[0,1]),(3,[0,1,2]),(3,[1]),(8,[5])] {
            for interleaved in [true,false] {
                let format = channels > 2 ? AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48_000,interleaved:interleaved,channelLayout:AVAudioChannelLayout(layoutTag:kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels))!)
                    : AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48_000,channels:AVAudioChannelCount(channels),interleaved:interleaved)!
                let block = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4800)!
                block.frameLength = 4800
                for channel in 0..<channels {
                    for i in 0..<4800 {
                        let value = loud.contains(channel) ? Float(0.3 * sin(Double(i) / 25)) : 0
                        if interleaved { block.floatChannelData![0][i * channels + channel] = value } else { block.floatChannelData![channel][i] = value }
                    }
                }
                let (stream,feed) = AsyncStream<AnalyzerInput>.makeStream(), done = DispatchSemaphore(value:0)
                let sink = InputSink(AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16_000,channels:1,interleaved:true)!,feed,error:{ fatalError($0) })
                for _ in 0..<3 { sink.push(block) }
                feed.finish()
                nonisolated(unsafe) var peak = 0
                Task.detached {
                    for await input in stream {
                        let buffer = input.buffer
                        withExtendedLifetime(buffer) { for i in 0..<Int(buffer.frameLength) { peak = max(peak,abs(Int(buffer.int16ChannelData![0][i]))) } }
                    }
                    done.signal()
                }
                done.wait()
                check((9_000...10_500).contains(peak),"my voice in \(channels) channels, \(interleaved ? "one row" : "apart"): \(peak)")
            }
        }
        var watchdog = AudioWatchdog(now:0)
        for second in 1...10 {
            watchdog.received(now:Double(second))
            check(watchdog.check(now:Double(second)+0.2) == .none,"silence with live callbacks")
        }
        check(watchdog.check(now:12.9) == .none,"wait before reconnecting")
        check(watchdog.check(now:13) == .reconnect,"retry missing stream")
        check(watchdog.check(now:15) == .none,"wait for retry")
        check(watchdog.check(now:16) == .stalled,"avoid reconnect loop")
        watchdog.received(now:17)
        check(watchdog.check(now:18) == .none,"accept recovery")
        for second in 18...30 { watchdog.received(now:Double(second)) }
        check(watchdog.check(now:33) == .reconnect,"a connection that recovered gets another attempt")
        for q in ["Implement an LRU cache with get and put. If the key is missing it should return minus one.",
                  "Given the head of a linked list, reverse it.",
                  "Okay, now given an array of integers, write a function that moves zeros. The function should run in linear time.",
                  "Write a class for a parking lot. The class should support three sizes.","Write a function that tests whether a string is a palindrome.",
                  "Given the root of a binary tree, return its depth."] {
            check(SpeechRules.newProblem(q) && !SpeechRules.continuesCode(q),"new problem: \(q)")
        }
        for q in ["Given the array is already sorted, how would you optimize it?","Given the input can be huge, can you change the code to stream it?",
                  "Given the constraints, what is the time complexity of the function?","Could you write a couple of unit tests for it?",
                  "Write a second function that undoes it.","Write a few more unit tests.","Write a loop instead of recursion.","Write a unit test for the function.","Implement a version that uses less memory.","Can you change your code to return the index?"] {
            check(!SpeechRules.newProblem(q),"same problem: \(q)")
        }
        for q in ["Now change it to return the index instead.","Change the code to return the index.","Now do it without recursion.",
                  "Make it faster.","Now handle duplicates.","Now make it iterative.","Now do it with a heap.","Can you do that in one pass?",
                  "Make it work for negative numbers.","Now handle the empty input case.","Let's make it thread safe.","Do it in Python instead.","Now rewrite it using recursion."] {
            check(SpeechRules.spokenChange(q) && SpeechRules.classify(q,prior:.coding) == .coding,"spoken change: \(q)")
        }
        for q in ["The code looks good.","Do it whenever you're ready.","Make it quick, we are short on time.","Given an array, write a function that sorts it.",
                  "Let's do that in the last five minutes.","Let's make it a quick one.","Change of plans, the code review moved to Friday.","Handle it however you like.",
                  "Let's change it to Friday.","I can handle the questions.","Let's do that next.","Update the calendar invite please."] {
            check(!SpeechRules.spokenChange(q),"not a change: \(q)")
        }
        check(SpeechRules.classify("Can you explain why you used a hash map here instead of sorting the array first and scanning it?",prior:.coding) == .coding,"long question about the code")
        for q in ["that keeps strict ordering for every user","with at most two retries per message","For ten million users across three regions",
                  "without losing any messages, at most one per user","If each worker can only hold one lock","if we have ten million users"] {
            check(SpeechRules.continuation(q),"rest of a question: \(q)")
        }
        for q in ["That was a really good answer","that makes sense to me","If you want to take a minute","That's great, thank you","For example, we use Kafka here",
                  "While you think about that, I'll grab some water.","If anything is unclear, just let me know.","That leaves us about ten minutes.","With that, I'll let you go ahead.",
                  "For this role we work with three other teams and I lead one","That covers every topic on the list","With that in mind every answer counts","Which is what the team does every day",
                  "For context, there are five people on the team.","If there are no questions we can move forward.","With only one round left, we should be quick."] {
            check(!SpeechRules.continuation(q),"separate remark: \(q)")
        }
        let safari = SourceApp(id:"com.apple.Safari",name:"Safari")
        check(safari.unsupported && !safari.browser && SourceCatalog(apps:[safari],activity:[safari.id:.output]).recommended == nil,"do not recommend an app that cannot be heard")
        check(!MeetingAudio.belongs("com.google.ChromeCanary",to:"com.google.Chrome"),"separate app")
        check(!MeetingAudio.belongs("org.other",to:""),"no wildcard")
        let call = SourceApp(id:"test.meeting",name:"Unlisted")
        let zoom = SourceApp(id:MeetingAudio.zoomID,name:"Zoom")
        let browser = SourceApp(id:"com.google.Chrome",name:"Chrome")
        let teams = SourceApp(id:"com.microsoft.teams2",name:"Teams")
        let owner = MeetingAudio.Owner(id:call.id,pids:[10],roots:["/Applications/Call.app"])
        let processes = [
            MeetingAudio.AudioProcess(object:401,pid:10,bundle:"",executable:nil,activity:.input),
            MeetingAudio.AudioProcess(object:402,pid:11,bundle:"other.vendor.audio",executable:"/Applications/Call.app/Contents/Helpers/Audio",activity:.output),
            MeetingAudio.AudioProcess(object:403,pid:12,bundle:"test.meeting.Helper.Renderer",executable:nil,activity:.output),
            MeetingAudio.AudioProcess(object:404,pid:13,bundle:"test.meeting.helperFake",executable:"/Applications/Call.app.other/Contents/Helpers/Audio",activity:.duplex),
            MeetingAudio.AudioProcess(object:405,pid:14,bundle:"com.apple.WebKit.GPU",executable:nil,activity:.duplex)
        ]
        let active = MeetingAudio.activity(owners:[owner],processes:processes)
        check(active == [call.id:.duplex],"merge input and output of the selected app")
        check(processes.filter(owner.matches).map(\.object) == [401,402,403],"no unrelated helper, look-alike or shared WebKit process")
        let scoped = MeetingAudio.description(for:call,matching:processes.filter(owner.matches),stereo:true)
        check(!scoped.isExclusive && Set(scoped.processes) == [401,402,403],"tap includes only selected process IDs")
        check(Set(scoped.bundleIDs) == [call.id,"test.meeting.Helper.Renderer"],"path-only helper is not an app-wide permission")
        let waiting = MeetingAudio.description(for:teams,matching:[],stereo:false)
        check(!waiting.isExclusive && waiting.processes.isEmpty && waiting.bundleIDs == [teams.id],"delayed audio retains app-only scope")
        let choices = [call,zoom,teams,browser]
        func pick(_ flags:[String:AudioActivity]) -> SourceApp? {
            SourceCatalog(apps:choices,activity:flags).recommended
        }
        check(pick([:]) == nil,"idle Zoom gets no priority")
        check(pick(active) == call,"unlisted duplex app")
        check(pick([browser.id:.output]) == browser,"browser-only audio")
        check(pick([teams.id:.output]) == teams,"listen-only client")
        check(pick([browser.id:.output,teams.id:.duplex]) == teams,"call beats a background video")
        check(pick([browser.id:.duplex,call.id:.duplex]) == nil,"two calls require choice")
        check(pick([browser.id:.output,teams.id:.output]) == nil,"two playback candidates require choice")
        check(pick([call.id:.output]) == nil && pick([call.id:.input]) == nil,"do not guess unrelated media or a recorder")
        check(LocalModel.hasUnsupportedNumber("Improved by 80%",hits:answer.hits),"new statistic")
        var ready = story
        ready.approved = "Approved spoken version."
        let rehearsal = Engine(cards:cards,records:[ready])
        check(rehearsal.suggest("Tell me about a disagreement with a teammate").text == ready.approved,"approved speech")
        check(Engine.canonical("Implement in C") != Engine.canonical("Implement in C++"),"language constraints")
        for q in ["I would love to hear your thoughts on the deadline.", "Let's hear from you", "Any ideas", "I'm curious how you see it.", "The floor is yours.", "Can you hear me?", "How are you?", "Would love your input on this.", "Alex, what do you think?"] {
            check(SpeechRules.addressed(q,names:"Alex, Pat"),"direct request: "+q)
        }
        for statement in ["The numbers look promising.", "Thanks for your thoughts.", "Sarah, what do you think?", "He asked why we needed a deadline?", "I'm taking notes"] {
            check(!SpeechRules.addressed(statement,names:"Alex"),"statement: "+statement)
        }
        var log = Dialogue()
        log.append(Line(.other,"The agreed migration budget is $830, independent of compute."))
        for n in 0..<270 { log.append(Line(.other,"Topic \(n) about something else repeated along the way.")) }
        log.append(Line(.mine,"I can cover the evaluation."))
        log.append(Line(.other,"The latest constraint is a Friday deadline."))
        let snap = log.snapshot(query:"What is our migration budget?",partials:[Line(.other,"Tell us if Friday is realistic")],budget:1300)
        check(snap.total == 274 && snap.included < snap.total,"whole meeting retained")
        check(snap.text.contains("$830") && snap.text.contains("Friday deadline") && snap.text.contains("[Me] I can cover"),"old fact plus new turns")
        check(snap.text.hasSuffix("Friday is realistic") && snap.text.count <= 1300, "bounded ordered snapshot")
        let short = Dialogue().snapshot(query:"",partials:[Line(.mine,"I said A"),Line(.other,"We prefer B")])
        check(short.text == "[Me] I said A\n[Other] We prefer B","short session unabridged")
        let intro = Record(type:.profile,title:"My resume",body:"A resume",approved:"Hey, I’m Taylor.")
        let phrase = "Can you give me a brief introduction?"
        check(SpeechRules.classify(phrase) == .behavioral,"personal introduction is not technical")
        check(SpeechRules.classify("Can you give me a brief introduction to neural networks?") == .ml,"technical introduction")
        check(Engine(cards:cards,records:[intro]).suggest(phrase).text == intro.approved,"introduction uses approved bio")
        let readyIntro = Record(type:.pair,title:"Tell me about yourself",body:"My short bio.")
        check(Engine(cards:cards,records:[intro,readyIntro]).suggest(phrase).text == readyIntro.body,"aliases share prepared intro")
        let direct = engine.suggest("Can you describe how you evaluate a RAG pipeline?")
        check(direct.text == saved.body && direct.label.contains("原稿") && !direct.generate,"match equivalent questions")
        for modified in ["Describe your eval strategy in a multilingual setting.","How do you evaluate a RAG pipeline without labels?","How do you evaluate a RAG pipeline in 2 seconds?"] {
            let suggestion = engine.suggest(modified)
            check(suggestion.generate && suggestion.text != saved.body && suggestion.hits.first?.record.id == saved.id,"keep reference only for \(modified)")
        }
        var awaiting = saved
        awaiting.needsReview = true
        check(Engine(cards:cards,records:[awaiting]).suggest(awaiting.title).text != saved.body,"exclude unverified draft")
        var thread = Dialogue()
        thread.append(Line(.other,"Walk me through your search project."))
        thread.append(Line(.mine,"I used Redis caching."))
        thread.append(Line(.other,"How did you handle cache invalidation?"))
        thread.append(Line(.mine,"I initially said TTL, but actually we used versioned cache keys after writes."))
        let question = "What did you learn from that?"
        let link = thread.link(question)
        let cache = Record(type:.story,title:"Caching",tags:"Redis invalidation",body:"Versioned cache keys fixed stale search results.")
        let plan = Engine(cards:cards,records:[cache]).suggest(question,contextTerms:link.terms,adapting:link.adapt)
        let input = LocalModel.prompt(question:question,suggestion:plan,context:thread.snapshot(query:question).text)
        check(link.adapt && plan.generate && plan.hits.first?.record.id == cache.id,"follow-up retrieves most recent project")
        check(input.contains("[Me] I initially said TTL, but actually we used versioned cache keys") && input.hasSuffix(question),"second follow-up retains personal correction and current request")
        check(!thread.link("Can you give me a brief introduction?").adapt,"a new intro starts a topic")
        check(!thread.link("Different topic. What about Redis?").adapt,"an explicit pivot does not borrow the earlier draft")
        check(!LocalModel.hasUnsupportedNumber("I tuned 42 queries.",hits:[],spoken:"[Me] I tuned 42 queries."),"own metrics")
        check(LocalModel.hasUnsupportedNumber("I tuned 42 queries.",hits:[],spoken:"[Other] I tuned 42 queries."),"other speaker is not evidence")
        // The whole conversation goes along, however long it gets, and its older blocks never change.
        var hour = Dialogue(), said = [(line:UUID?,time:Date,text:String)](), before = [String]()
        let began = Date().addingTimeInterval(-3600)
        for i in 0..<600 {
            let line = Line(i % 3 == 0 ? .other : .mine,"Part \(i): we talked about shard number \(i * 7) and why it was slow on that day.",time:began.addingTimeInterval(Double(i*6)))
            hour.append(line)
            if i % 12 == 0 { said.append((line.id,line.time,"Answer for part \(i).\n\nMore detail.")) }
            let now = hour.memory(drafts:said).blocks
            check(now.starts(with:before),"a closed block stays the same: \(i)")
            before = now
        }
        let all = hour.memory(partials:[Line(.other,"One last thing")],drafts:said + [(nil,began.addingTimeInterval(61),"Typed answer."),(UUID(),began,"Lost line.")])
        check((0..<600).allSatisfy { all.text.contains("Part \($0): ") } && all.text.hasSuffix("[Other] One last thing") && all.total == 601 && all.blocks.count > 8 && all.tail.count < 4500,"nothing is left out: \(all.blocks.count) blocks")
        check(all.text.contains("on that day.\n[Draft] Answer for part 12.\n\nMore detail.\n[Me] Part 13") && all.text.contains("[Draft] Typed answer.\n[Me] Part 11: ") && !all.text.contains("Lost line"),"an answer follows its question")
        check(Memory.empty.text.isEmpty && Dialogue().memory().label.isEmpty && Memory(["a","b"],total:2).blocks.isEmpty,"a short conversation needs no blocks")
        // Default length follows the question type, and the prompt states it outright.
        check(input.contains("Length: " + plan.kind.length),"length line in prompt")
        check(Kind.behavioral.length.contains("at most 50 words") && Kind.technical.length.contains("at most 60 words") && Kind.design.length.contains("bullets") && Kind.coding.length.contains("Two short sentences"),"length per type")
        check(LocalModel.rules.contains("say what it is and then its name") && LocalModel.rules.contains("at most 18 words") && LocalModel.rules.contains("answer only the latest one") && LocalModel.rules.contains("answer it once") && LocalModel.rules.contains("Never announce the structure"),"what a thing is comes before its name")
        // A short word about the code gets a short answer, with the code at hand.
        let solution = CodeReference(question:"Two sum",code:"```python\nseen = {}\n```")
        func reply(_ angle:Angle,opening:String = "",interrupted:Bool = false) -> String {
            LocalModel.prompt(question:"What's the complexity?",suggestion:Suggestion(kind:.coding,text:"",label:"",angle:angle),code:solution,context:"",opening:opening,interrupted:interrupted)
        }
        for angle in Angle.allCases {
            let text = reply(angle)
            check(text.contains("Length: " + angle.length(.coding)) && text.contains(angle.instructions(.coding)) && text.contains("seen = {}") && !text.contains("Think aloud"),"\(angle) about the code")
        }
        check(reply(.cost,opening:"Time is O(n).").contains("already gives the cost") && !reply(.cost,opening:Angle.cost.opener(.coding)).contains("already gives the cost"),"a cost that is on screen is not asked for again")
        check(reply(.cost,interrupted:true).contains("They cut in") && !reply(.cost).contains("They cut in"),"an interruption is answered first")
        // Turn-taking cues.
        let rate = "How would you design a rate limiter?"
        for ack in ["Right.","Okay, got it.","Mm-hmm","That makes sense.","Thank you.","Yeah, I see."] {
            check(SpeechRules.cue(ack,prior:rate) == .backchannel,"backchannel: "+ack)
        }
        for more in ["Go on.","Tell me more.","Okay, tell me more about that.","Can you elaborate?","Keep going please"] {
            check(SpeechRules.cue(more,prior:rate) == .more,"more: "+more)
        }
        check(SpeechRules.cue("Go on.") != .more,"continue needs an earlier answer")
        check(SpeechRules.cue("What happens when a client retries?",prior:rate) == .question,"new question")
        for detail in ["Assume the limit is 100 requests per second per user.","Also, the limiter has to work across many servers.",
                       "But you can't use Redis.","Keep in mind the clients can be malicious."] {
            check(SpeechRules.cue(detail,prior:rate) == .addendum,"addendum: "+detail)
        }
        for chat in ["There are a lot of candidates today.","I joined the team two years ago.","The weather is nice.",
                     "Thanks, that was a solid answer on the limiter.","Right, the only thing I'd push on is the rate limiter part.",
                     "Note that we record these interviews.","In addition to me, Sarah will join the next round.",
                     "Let's assume you have a sorted array of integers.","Consider a system with a million users.",
                     "Okay let's assume that's fine.","Keep in mind we're recording this.","Note that you can ask me questions at the end."] {
            check(SpeechRules.cue(chat,prior:rate) == .none,"plain statement: "+chat)
        }
        for handoff in ["Mike, how would you handle the rate limit with only one server?","He asked how the limiter scales."] {
            check(SpeechRules.cue(handoff,names:"Alex",prior:rate) == .none,"not my question: "+handoff)
        }
        for more in ["And then?","Okay, and then?"] { check(SpeechRules.cue(more,prior:rate) == .more,"more: "+more) }
        check(SpeechRules.cue("Anything else?",prior:rate) == .question,"anything else is a new question")
        check("```python\nprint(1)\n```".shortVersion == nil && "One. Two. Three.".shortVersion == "One. Two.","short version keeps prose only")
        check(LocalModel.hasUnsupportedNumber("We hit 37%.",hits:[]) && !LocalModel.hasUnsupportedNumber("We hit 37%.",hits:[],known:"It was 37 percent."),"numbers already in the answer are known")
        // Tracking what I actually said against the draft.
        let draft = ["I'd use a token bucket per user stored in Redis.","Each request takes one token and the bucket refills at a fixed rate.","The trade-off is an extra network hop on every request."]
        let heardSoFar = "So I would use a token bucket for each user and keep it in Redis. Every request takes a token."
        check(Coverage.spoken(draft,speech:"So I would use a token bucket for each user and keep it in Redis.") == [0],"paraphrased first sentence counts as said")
        check(Coverage.spoken(draft,speech:heardSoFar) == [0,1],"second sentence follows once its gist is said")
        check(Coverage.spoken(draft,speech:"Honestly I'd start somewhere else entirely.").isEmpty,"deviation is not an error")
        // Revision prompts keep the draft separate from what I said.
        let longer = LocalModel.revision(.longer,question:rate,draft:draft.joined(separator:" "),kind:.design,context:"[Other] \(rate)\n[Me] I'd use a sliding window log.")
        check(longer.contains("Draft I was shown") && longer.contains("[Me] I'd use a sliding window log.") && longer.contains("about 30 words") && longer.contains("a little more detail"),"continue prompt")
        check(LocalModel.revision(.longer,question:rate,draft:"A.",kind:.design,context:"",round:2,words:45).contains("about 45 words. It adds what is still missing"),"the second time brings something new")
        // How an answer is laid out: bullets and paragraphs stay apart, and only the words themselves are read or compared.
        let laid = "It has **three steps**.\n- The model **drafts** a fix.\n- Code checks it. That is the **hard part**.\n-"
        check(SpokenPassage.parts(laid).map(\.bullet) == [false,true,true] && SpokenPassage.lines(laid) == ["It has three steps.","The model drafts a fix.","Code checks it.","That is the hard part."],"\(SpokenPassage.lines(laid))")
        check(SpokenPassage.lines("One. Two.") == ["One. Two."] && SpokenPassage.lines("One.\n\nTwo.") == ["One.","Two."],"a short answer is one piece, two paragraphs are not")
        check(SpokenPassage.unmarked("It is **O(2**n)** at worst, and 2**n is slow. Use **tokens**.") == "It is O(2**n) at worst, and 2**n is slow. Use tokens.","a power is no mark: \(SpokenPassage.unmarked("It is **O(2**n)** at worst, and 2**n is slow. Use **tokens**."))")
        check(Opening.joined("Let me think.","- First.\n- Second.") == "Let me think.\n- First.\n- Second.","a bullet keeps its own line")
        var open = false
        let bold = SpokenPassage.marked("Use a **token bucket** per user",open:&open)
        check(String(bold.characters) == "Use a token bucket per user" && !open && bold.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.count == 1,"bold")
        _ = SpokenPassage.marked("Use a **token",open:&open)
        check(open && SpokenPassage.plain("A **b**.\n```python\nx ** 2\n```") == "A b.\n```python\nx ** 2\n```","marks that are still open, and code that keeps its own")
        check("First.\n- It took 3 days. Fine.\n- 3 days.\n- Last.".leavingOut { $0.contains("3") } == "First.\n- Fine.\n- Last." || "First.\n- It took 3 days. Fine.\n- 3 days.\n- Last.".leavingOut { $0.contains("3") } == "First.\nFine.\n- Last.","a sentence that goes takes no line break with it: \("First.\n- It took 3 days. Fine.\n- 3 days.\n- Last.".leavingOut { $0.contains("3") })")
        check("One.\n- Two.\n- Thr".finishedSentences == "One.\n- Two.","an unfinished bullet goes as a whole: \("One.\n- Two.\n- Thr".finishedSentences)")
        let shorter = LocalModel.revision(.shorter,question:"Reverse a linked list.",draft:"Walk the list.\n```python\npass\n```",kind:.coding,context:"")
        check(shorter.contains("No code") && shorter.contains("(none)"),"short coding prompt")
        check(Translation.clean("要点：不显示\n译文：缓存命中。\n总结：不要总结") == "缓存命中。","translation only")
        check(Translation.clean("1. 召回\n2. 重排") == "1. 召回\n2. 重排","keep numbered source")
        for question in ["Well actually how did you test that", "Any tradeoffs here", "Help me understand the latency issue", "The index has changed what do you do next", "Does it scale", "I'd love to hear about your last project", "Thoughts", "I'm curious about your approach"] {
            check(SpeechRules.cue(question) == .question,question)
        }
        for shorthand in ["Complexity","Space complexity","Edge cases","Trade-offs"] {
            check(SpeechRules.cue(shorthand,prior:rate) == .question && SpeechRules.cue(shorthand) == .none,shorthand)
        }
        check("One. Two? Three!".sentences == ["One.","Two?","Three!"],"sentence split")
        // The opening stays once I may be saying it, and the answer continues after it.
        let lead = "I'd start with the main bottleneck."
        check(Opening.usable(lead) && !Opening.usable("[Name] is my focus.") && !Opening.usable("正在回答…") && !Opening.usable("") && !Opening.usable("One. Two. Three."),"openings I can say")
        check(Opening.kept(lead,waited:1.5,speaking:false) && Opening.kept(lead,waited:0.4,speaking:true) && !Opening.kept(lead,waited:0.4,speaking:false),"kept only if I had time to read it")
        check(Opening.joined("","Answer.") == "Answer." && Opening.joined(lead,"It's the disk.") == lead + " It's the disk.","joined as one paragraph")
        check(Opening.joined(lead,"I'd start with the main bottleneck. It's the disk.") == lead + " It's the disk.","a repeated opening is shown once")
        for part in ["I","I'd sta","I'd start with the main",lead] { check(Opening.joined(lead,part) == lead,"a repeat never flickers while it arrives: \(part)") }
        check(Opening.joined(lead,lead + "\n\n```python\npass\n```") == lead + "\n\n```python\npass\n```","a code fence after a repeat stays whole")
        check(Opening.joined(lead,"I'd start with the main bottlenecks.") == lead + " I'd start with the main bottlenecks.","only whole words count as a repeat")
        check("One. It took 3 days. Two.".leavingOut { $0.contains("3") } == "One. Two." && "A. 3.\n\nB.".leavingOut { $0.contains("3") } == "A.\n\nB." &&
              "All\ngood".leavingOut { $0.contains("3") } == "All\ngood" && "3 days.".leavingOut { $0.contains("3") } == "","one bad sentence costs only itself")
        check("It took 3".withoutOpenNumber == "It took" && "It took 35 days".withoutOpenNumber == "It took 35 days" && "It took 3 ".withoutOpenNumber == "It took 3 " && "Done.".withoutOpenNumber == "Done.","a number waits until it is complete")
        check(Opening.joined(lead,"```python\npass\n```").contains(".\n\n```python"),"code starts on its own line")
        check("One is done. Two is not".finishedSentences == "One is done." && "One. Two.".finishedSentences == "One. Two." && "Half".finishedSentences == "","finished sentences")
        var place = ReadingPlace(viewport:300,content:900,row:700,answer:730,answerHeight:80,measured:true,holding:true)
        check(place.offset == 692 && place.filler == 92 && !place.hidden,"a short answer sits at the top")
        place.content = 1200
        check(place.offset == 692 && place.filler == 0 && place.hidden,"new rows arrive below it")
        place.answerHeight = 470
        check(place.offset == 692,"a long answer starts at its beginning")
        place.said = 0.5
        check(place.offset == 730 + 235 - 114,"and moves as I read")
        place.spokenHeight = 370
        check(place.offset == 730 + 185 - 114,"what 长 adds below does not count as read")
        place.spokenHeight = 0
        place.said = 1
        check(place.offset == 900,"until all of it has been shown")
        place.holding = false
        check(place.offset == 900 && place.filler == 0,"then follows the conversation")
        check(ReadingPlace(viewport:300,content:900,row:500,answer:800,answerHeight:60,measured:true,holding:true).offset == 710,"a long question is cut from above")
        // A short word about the answer above leaves most of that answer in view.
        var aside = ReadingPlace(viewport:400,content:1010,row:900,answer:940,answerHeight:20,measured:true,holding:true,aside:true)
        check(aside.offset == 900 + 180 - 400 && aside.filler == 900 + 180 - 1010,"an aside starts in the lower part")
        aside.answerHeight = 200; aside.content = 1200
        check(aside.offset == 940 + 200 + 48 - 400,"and moves up only as it grows")
        aside.answerHeight = 700; aside.content = 1700
        check(aside.offset == 892,"never past its own question")
        check(ReadingPlace(viewport:400,content:150,row:60,answer:90,answerHeight:20,measured:true,holding:true,aside:true).offset == 0,"nothing to scroll in a short feed")
        AngleCases.run(check)
        MatchingCases.run(cards,check)
        MandarinCases.run(check)
        // Code keeps every character, whatever it is made of.
        let snippet = "def f(a, b):  # it's fine\n    \"\"\"Say \"hi\".\"\"\"\n    x = a // b\n    return 'don\\'t' if x else \"open\n-- note\n// note\nSELECT id FROM t"
        let parts = CodeStyle.parts(snippet)
        check(parts.map { String($0.1) }.joined() == snippet && String(CodeStyle.marked(snippet).characters) == snippet,"nothing is lost")
        func has(_ part:CodeStyle.Part,_ text:String) -> Bool { parts.contains { $0.0 == part && $0.1 == text } }
        check(has(.word,"def") && has(.note,"# it's fine") && has(.text,"\"\"\"Say \"hi\".\"\"\"") && has(.text,"'don\\'t'") && has(.note,"// note") && has(.note,"-- note") && has(.word,"SELECT") &&
              !parts.contains { $0.0 == .note && $0.1.contains("b") },"what stands apart")
        check(CodeStyle.split("python\nx = 1\n") == ("python","x = 1") && CodeStyle.split("\nx = 1\n") == ("","x = 1") && CodeStyle.split("x = 1") == ("","x = 1") &&
            CodeStyle.split("x = 1\ny = 2") == ("","x = 1\ny = 2") && CodeStyle.split("sql\r\nSELECT 1") == ("sql","SELECT 1"),"the first line names the language only when it is not code")
        check("I learned".stub && "I learned".brokenOff && !"I learned it.".stub && !"I learned it. And then".brokenOff && "One idea.\n```python\ndef f(".brokenOff && !"One idea.\n```python\ndef f(".stub &&
            !"```python\ndef f(): pass\n```".brokenOff && "".stub,"what is worth keeping when an answer breaks off")
        check(CodeStyle.parts("").isEmpty && CodeStyle.parts("'").map(\.0) == [.text] && CodeStyle.parts("\"a\\").map(\.0) == [.text] && CodeStyle.name("python") == "Python" && CodeStyle.name("") == "代码" && CodeStyle.name("rust") == "Rust","unfinished code and names")
        // A narrow screen breaks long lines between words. What is added is only line ends and spaces in front.
        let wide = "def find_pair(nums, target):\n    # Keep a map from each value to where it was seen first\n    indexed = sorted((value, position) for position, value in enumerate(nums))\n    return veryLongNameWithoutAnySpaceInItAtAll\n        # 中文注释也要能折行，不能超出去"
        for columns in [30,36,42,48] {
            let rows = String(CodeStyle.marked(wide,columns:columns).characters).split(separator:"\n",omittingEmptySubsequences:false)
            func cells(_ row:Substring) -> Int { row.trimmingCharacters(in:.whitespaces).reduce(row.prefix { $0 == " " }.count) { $0 + (($1.unicodeScalars.first?.value ?? 0) >= 0x2E80 ? 2 : 1) } }
            check(rows.allSatisfy { cells($0) <= columns },"no row is wider than \(columns): \(rows.first { cells($0) > columns } ?? "")")
            check(rows.joined().filter { !$0.isWhitespace } == wide.filter { !$0.isWhitespace },"no character is lost at \(columns)")
        }
        let broken = String(CodeStyle.marked("    # Keep a map from each value to its index",columns:24).characters)
        check(broken == "    # Keep a map from \n        each value to \n        its index","rows go on further in: \(broken)")
        check(String(CodeStyle.marked(wide,columns:200).characters) == wide && CodeStyle.breaks("",columns:20).isEmpty && CodeStyle.breaks("a b\nc d",columns:3).isEmpty,"short code stays as it is")
        check(!ReadingPlace(viewport:300,content:900,holding:true).ready && ReadingPlace(viewport:300,content:900).ready,"no position before layout")
        check(!Floor.taken(by:["Right.","Makes sense.","We tried that once."]) && Floor.taken(by:[String(repeating:"our team moved on ",count:6)]),"who has the floor")
        check(SpeechRules.sameQuestion("How would you design a cache","So, how would you design the cache?"),"fillers and articles do not matter")
        check(!SpeechRules.sameQuestion("How would you design a cache","How would you design a cache without Redis?"),"a condition does")
        check(!SpeechRules.sameQuestion("Can you use Redis here","Can't you use Redis here?") && !SpeechRules.sameQuestion("Why use 3 shards","Why use 4 shards?"),"so do negation and numbers")
        check(SpeechRules.sameQuestion("We run Postgres. How would you scale it","How would you scale it?") && !SpeechRules.sameQuestion("How would you scale it","We run Postgres. How would you scale it?"),"context before the question")
        check(!SpeechRules.sameQuestion("Have you used C before","Have you used C++ before?") && SpeechRules.sameQuestion("Have you used C++ before","So have you used C++ before?"),"C is not C++")
        check(!SpeechRules.sameQuestion("What is a mutex? How would you scale it","How would you scale it?"),"two questions in one breath get two answers")
        check(SpeechRules.worthPreparing("How would you scale it") && !SpeechRules.worthPreparing("How would you design a") && !SpeechRules.worthPreparing("Why Redis"),"long enough")
        check(Coverage.next(after:[],of:3) == nil && Coverage.next(after:[0],of:3) == 1 && Coverage.next(after:[2],of:3) == nil,"next sentence")
        check(Coverage.share(["12345","12345"],said:[0]) == 0.5 && Coverage.share([],said:[]) == 0,"share read")
        let key = PairKey("ABCDE-FGHJK-MNPQR-23456")!
        check(PairKey(key.link) == key && PairKey(" abcde fghjk mnpqr 23456 ") == key && PairKey("ABCDEFGHJKMNPQR23456") == key,"pairing code however it is typed")
        check(PairKey("OBCDE-FGHJK-MNPQR-2345I")?.code == "0BCDEFGHJKMNPQR23451","look-alike letters")
        check(PairKey("ABCDE") == nil && PairKey("https://example.com/ABCDE") == nil && PairKey("ABCDE-FGHJK-MNPQR-2345U") == nil,"not a pairing code")
        check(PairKey.random() != PairKey.random() && !key.service.contains("ABCDE") && key.service != PairKey.random().service,"codes and names differ")
        var diff = PhoneDiff()
        var rows = (0..<3).map { PhoneRow(id:UUID(),text:"line \($0)") }
        check(diff.update(PhoneState(),[])?.rows == [],"the first update always goes out")
        check(diff.update(PhoneState(),rows)?.rows.count == 3 && diff.update(PhoneState(),rows) == nil,"nothing new, nothing sent")
        rows[1].text = "changed"
        let update = diff.update(PhoneState(),rows)
        check(update?.rows == [rows[1]] && update?.order == nil,"only the row that changed")
        rows.removeFirst()
        check(diff.update(PhoneState(),rows)?.order == rows.map(\.id),"a removed row changes the order")
        do {
            // A meeting kept for looking back.
            let began = Date(timeIntervalSince1970:1_800_000_000)
            func say(_ voice:Voice,_ text:String,_ at:Double) -> Line { Line(voice,text,time:began.addingTimeInterval(at)) }
            let ask = say(.other,"How would you test it?",30), typed = say(.input,"What is a mutex?",90)
            let said = [say(.other,"Practice from before.",-60),say(.other,"Thanks for coming.",2),say(.other,"Let us start.",6),ask,say(.mine,"I would replay traffic.",41),
                        say(.mine,"Then I would compare.",47),say(.mine,"Much later.",80),typed,say(.mine,"After the end.",3700)]
            func reply(_ question:String,_ text:String,_ at:Double,_ line:UUID? = nil) -> Turn {
                Turn(lineID:line,question:question,suggestion:Suggestion(kind:.technical,text:text,label:""),time:began.addingTimeInterval(at))
            }
            let answers = [reply(typed.text,"A lock.",91),reply("A side question","Side answer.",60),reply(ask.text,"Newer.",35,ask.id),reply(ask.text,"Older.",31,ask.id),reply("Before","No.",-30)]
            let entries = Meeting.entries(lines:said,turns:answers,since:began)
            let texts = entries.map { $0.text }
            check(texts == ["Thanks for coming. Let us start.","How would you test it?","I would replay traffic. Then I would compare.","A side question","Much later.","What is a mutex?","After the end."],"paragraphs in order, without practice before: \(texts)")
            check(entries.compactMap { $0.answer } == ["Newer.","Side answer.","A lock."] && entries.dropLast().last?.who == "输入","each question keeps its newest answer")
            var whole = reply(ask.text,"Whole.",31,ask.id), broken = reply(ask.text,"Broken o",50,ask.id)
            whole.completedMS = 900; broken.suggestion.generate = true
            check(Meeting.entries(lines:[ask],turns:[broken,whole],since:began).first?.answer == "Whole.","an answer that broke off does not replace a whole one")
            var failed = reply(ask.text,"A general approach.",70,ask.id); failed.issue = "Timed out"
            check(Meeting.entries(lines:[ask],turns:[failed,whole],since:began).first?.answer == "Whole.","nor does a stand-in after a failure")
            let again = Meeting.entries(lines:[typed],turns:[reply(typed.text,"Again.",300),reply(typed.text,"A lock.",91)],since:began)
            check(again.count == 1 && again.first?.answer == "Again.","asking a typed question again keeps one row")
            var status = reply("Why is that?","已停止生成",95); status.isQA = true
            check(Meeting.entries(lines:[],turns:[status],since:began).first.map { $0.answer == nil } == true,"a status is not an answer")
            var over = say(.mine,"Yeah.",40); over.began = began.addingTimeInterval(33)
            check(Meeting.entries(lines:[over,ask],turns:[],since:began).map { $0.at } == [30,33],"whoever started first comes first")
            let meeting = Meeting(began:began,seconds:3600,source:"Zoom",entries:entries)
            check(meeting.answered == 3 && meeting.minutes == "60 分钟" && Meeting.clock(3725) == "1:02:05" && Meeting.clock(205) == "03:25","length and clock")
            check(meeting.markdown().contains("**00:41 我**　I would replay traffic.") && meeting.markdown().contains("> Relay：Newer.") && !meeting.markdown(answers:false).contains("Relay："),"export with and without answers")
            let spot = FileManager.default.temporaryDirectory.appendingPathComponent("relay-meetings-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at:spot) }
            let shelf = MeetingStore(beside:spot.appendingPathComponent("library.json"))
            let none = try shelf.load()
            check(none.meetings.isEmpty,"nothing kept yet")
            let older = Meeting(began:began.addingTimeInterval(-9000),seconds:60,source:"Zoom",entries:entries)
            try shelf.save(older); try shelf.save(meeting); try shelf.save(meeting)
            try Data("broken".utf8).write(to:shelf.folder.appendingPathComponent("broken.json"))
            let kept = try shelf.load()
            check(kept.meetings == [meeting,older] && kept.unreadable == 1,"newest first, saved once, a broken file is counted")
            let mode = try FileManager.default.attributesOfItem(atPath:shelf.folder.appendingPathComponent(meeting.id.uuidString + ".json").path)[.posixPermissions] as? Int
            check(mode == 0o600,"readable only by me")
        }
        let start = Date()
        for _ in 0..<500 { _ = engine.suggest("How would you evaluate a RAG system?") }
        print("PASS \(count) checks. Sample lookup average \(Date().timeIntervalSince(start)*2) ms")
    }
}
