import Foundation

/// Which prepared answer belongs to a question, and what stands in when none does. All of these answers are made up.
enum MatchingCases {
    static func fact(_ id: String,_ topic: String,_ title: String,_ body: String? = nil,asks: [String] = [],kind: String = "",covers: String = "",follow: String = "") -> Fact {
        let wordings = ([title] + asks).map { "\"\($0)\"" }.joined(separator:", ")
        return Fact.parse("---\nid: \(id)\ngroup: P\ntopic: \(topic)\nstatus: active\nchecked: 2026-12-01\nsources: [x]\ncovers: [\(covers)]\nfollow_ups: [\(follow)]\nasks: [\(wordings)]" +
                          (kind.isEmpty ? "" : "\nkind: \(kind)") + "\n---\n# \(title)\n\(body ?? "Answer \(id).")",file:"a.md")!
    }
    /// A knowledge card, which has no wording of its own.
    static func card(_ id: String,_ topic: String,_ title: String,_ keywords: String,_ body: String,role: String = "built") -> Fact {
        Fact.parse("---\nid: \(id)\ngroup: P\ntopic: \(topic)\nmy_role: \(role)\nkeywords: [\(keywords)]\nstatus: active\nchecked: 2026-12-01\nsources: [x]\n---\n# \(title)\n- Fact: \(body)",file:"a.md")!
    }

    static let alike = [
        fact("yield","Factory","What is first pass yield?",kind:"technical"),fact("yield-gap","Factory","Why is first pass yield lower than final yield?"),fact("docker","Skills","Have you used Docker?"),
        fact("power","Robot arm","What happens when the robot arm loses power?"),fact("people","Robot arm","How many people built the robot arm?"),fact("live","Robot arm","Is it in production?",covers:"status"),
        fact("clash","Me","Tell me about a time you disagreed with a teammate"),fact("load","Map app","Why does only 86 percent of the map load?"),fact("users","Map app","Who uses the map app?",covers:"status"),
        fact("leak","Skills","What is a memory leak on the heap?")]
    static let talks = [
        fact("robot","Robot arm","Tell me about the robot arm"),fact("robot-hard","Robot arm","What was the hardest part of the robot arm?",covers:"hardest"),
        fact("robot-test","Robot arm","How did you test the robot arm?",covers:"metric, status"),fact("robot-limits","Robot arm","What are the limits of the robot arm?",covers:"redo"),
        fact("robot-odd","Robot arm","Tell me about a result that surprised you"),
        fact("map","Map app","Tell me about the map app",covers:"team"),fact("map-hard","Map app","What was the hardest part of the map app?",covers:"hardest"),
        fact("map-limits","Map app","What are the limits of the map app?",covers:"redo"),fact("map-cache","Map app","How does the map app cache tiles?"),
        fact("paper","River paper","Tell me about your paper"),fact("paper-limits","River paper","What are the limits of your paper?",covers:"redo"),
        fact("paper-data","River paper","Where does the data in your paper come from?")]
    /// Answers of full length, to see which one is closest to a long spoken question.
    static let full = [
        fact("grip","Orion robot","How does the Orion gripper avoid crushing things?","A pressure sensor sits in every finger. The gripper closes until the pressure rises, then it stops and holds. I tuned the threshold on tomatoes and eggs.",covers:"how"),
        fact("motors","Orion robot","Which motors does Orion use?","Orion uses small stepper motors, because they hold a position without a brake.",covers:"role"),
        fact("orion-hard","Orion robot","What was the hardest part of Orion?","The hardest part was the wrist. It shook when the arm was stretched out, so I moved the heavy motor to the shoulder.",covers:"hardest"),
        fact("tiles","Harbor map","How does Harbor store map tiles?","Harbor keeps the tiles of the last ten places on the phone, so the map still works on a ferry without a signal.",covers:"how"),
        fact("harbor-hard","Harbor map","What was the hardest part of Harbor?","The tide tables were the hardest part, because every port publishes them in another format.",covers:"hardest"),
        fact("harbor-sync","Harbor map","How does Harbor sync changes?","Every change gets a number, and the server applies them in that order.",covers:"redo"),
        fact("index","Databases","What is a database index?","An index is a sorted copy of one column, so the database finds a row without reading the whole table."),
        fact("batch","Coding","Write a function that splits a list into batches","I take a slice of the list for every batch.\n```python\ndef batches(items, size):\n    return [items[i:i + size] for i in range(0, len(items), size)]\n```",kind:"coding"),
        fact("focus","Me","How do you stay focused?","I write down the one thing that has to be finished today, and I start with it."),
        card("orion-cost","Orion robot","What Orion cost","budget, sponsor, price","I bought the parts of Orion for 240 dollars, and a local bakery paid for them."),
        card("harbor-users","Harbor map","Who sails with Harbor","sailors, downloads, users","Forty sailors in the harbour club use the map every weekend."),
        card("club","Rowing club","The rowing club","rowing, coach","I row twice a week.",role:"others")]

    static func run(_ cards: [Card],_ check: (Bool,String) -> Void) {
        for fact in alike + talks + full { check(fact.usable,"made-up answer \(fact.id): \(fact.problem ?? "")") }
        sameQuestion(cards,check)
        anotherSide(cards,check)
        judgements(check)
        ordinaryWords(check)
        running(cards,check)
        described(cards,check)
        byName(cards,check)
        invitations(cards,check)
        closest(cards,check)
        misheard(cards,check)
        oneEach(cards,check)
        turnedToMe(cards,check)
        saidAgain(check)
        unmarked(check)
        spoken(check)
        choice(check)
        loudness(check)
        fields(cards,check)
        exercises(check)
        onTheJob(cards,check)
    }

    /// A question and the answer it gets, or "" when the model has to answer.
    private static func sameQuestion(_ cards: [Card],_ check: (Bool,String) -> Void) {
        let words = Engine(cards:[],records:alike.map(\.record)), bank = Engine(cards:cards,records:[])
        for (question,expected) in [
            // A condition, at the end or at the beginning.
            ("In a hospital, what is first pass yield?",""),("What is first pass yield on a phone?",""),("What is first pass yield at a hospital?",""),
            // The opposite, or no opposite at all.
            ("Why is first pass yield higher than final yield?",""),("Why is final yield lower than first pass yield?",""),("What happens when the robot arm gets power?",""),("What is not a memory leak on the heap?",""),("How many people did not build the robot arm?",""),
            // Another kind of answer about the same thing.
            ("Implement first pass yield.",""),("Have you ever had a memory leak on the heap?",""),("Tell me about a time you had a memory leak on the heap.",""),("How long does the robot arm take to build?",""),
            // Another thing, or only half of it.
            ("How many people broke the robot arm?",""),("What is a heap?",""),("What is a memory leak on the stack?",""),("Why does only 12 percent of the map load?",""),("Why does only half of the map load?",""),
            // The same question.
            ("What does first pass yield mean?","yield"),("So what exactly is a memory leak on the heap?","leak"),("What happens if the robot arm suddenly loses power?","power"),("Why does only eighty six percent of the map load?","load"),("Why does only sixty eight percent of the map load?",""),("Are you familiar with Docker?","docker")] {
            let found = words.suggest(question)
            check(expected.isEmpty ? found.generate : found.text == "Answer \(expected).","\(question) → \(found.text)")
        }
        // How well I know a thing, in the many short ways people ask it. How the thing works is another question.
        let sql = "How good is your SQL?", skills = Engine(cards:[],records:[fact("sql","Skills",sql).record,fact("tosql","Skills","Have you built LLM-to-SQL?").record,fact("docker","Skills","Have you used Docker?").record])
        for question in [sql,"How is your SQL?","How strong are you in SQL?","Do you know SQL?","Do you write SQL?","Ever used SQL?","Any experience with SQL?","So, have you worked with SQL?","Where did you use SQL?","How have you used SQL?",
                         "How much SQL have you written?","How much experience do you have with SQL?","Tell me about your SQL experience.","What have you done with SQL?","Are you comfortable with SQL?"] {
            check(skills.suggest(question).text == "Answer sql.","\(question) → \(skills.suggest(question).text)")
        }
        // The very same question needs no distance to the next one, unless that is the same question too.
        let kotlin = fact("kotlin","Skills","How good is your Kotlin?").record, nearly = Engine(cards:[],records:[kotlin,fact("now","Skills","How good is your Kotlin now?").record])
        for question in ["Do you know Kotlin?","Ever used Kotlin?"] { check(nearly.suggest(question).text == "Answer kotlin.","the next one is close: \(question) → \(nearly.suggest(question).text)") }
        check(Engine(cards:[],records:[kotlin,fact("work","Shop","Have you worked with Kotlin?").record]).suggest("Do you know Kotlin?").generate,"the same question twice")
        for question in ["What is SQL?","How does SQL work?","Why did you use SQL?","When do you use SQL?","How good is your NoSQL?"] { check(skills.suggest(question).generate,"not how good I am at SQL: \(question)") }
        for question in ["Tell me about your work experience.","Tell me about your internship experience.","Do you write down your ideas?","Do you know what a heap is?","How do you use a heap?","How do you use recursion to walk through a tree?"] { check(Phrasing(question).want != .skill,"no skill: \(question)") }
        for question in ["Write a function to sort a list in Python.","Write a Python function to flatten a list.","Write a function to reverse a linked list in Python.","Implement a Bloom filter.","Implement a rate limiter.",
                         "Is there a cache?","When does a database not use an index?","How would you reduce LLM training latency?","Have you ever had data leakage?"] {
            check(bank.suggest(question).generate,"the question bank has no answer to: \(question)")
        }
        // A word-for-word question of the bank is not taken by an answer of mine that only comes close.
        let close = Engine(cards:cards,records:[fact("deadlock","Skills","How do you avoid a deadlock in Postgres?").record])
        check(close.suggest("How do you avoid a deadlock?").label == "内置题库" && close.suggest("How do you avoid a deadlock in Postgres?").text == "Answer deadlock.","exactly this question")
        // The bank knows how a thing works, not how mine does and not everything about it.
        check(bank.suggest("How does binary search work?").label == "内置题库" && bank.suggest("How does your binary search work?").generate && bank.suggest("What was the difference between your precision and your recall?").generate,"about my own work")
        for question in ["How do you test a race condition?","How does a transformer use attention?"] { check(bank.suggest(question).generate,"more than a definition: \(question)") }
        // The same thing has an explanation, a design and a program. Only what they ask for is shown.
        for (question,kind) in [("How does a rate limiter work?",Kind.technical),("Can you design a rate limiter?",.design),("What is a binary search?",.technical),("Could you write binary search for me?",.coding),("Can you implement binary search?",.coding)] {
            let found = bank.suggest(question)
            check(found.label == "内置题库" && found.kind == kind,"\(question) → \(found.label), \(found.kind)")
        }
        for question in ["How does a URL shortener work?","What does merging intervals mean?"] { check(bank.suggest(question).generate,"no design and no code for: \(question)") }
        // Two questions need two answers.
        check(words.suggest("What is first pass yield? How would you raise it in a bakery?").generate && words.suggest("What is first pass yield? Is it any good?").generate,"the second question is not dropped")
        // How a thing works in general says nothing about what I did with it, and the other way round.
        let voices = Engine(cards:[],records:[fact("caching","Skills","How does caching work?").record,fact("debugging","Me","How do you debug a crash?").record,fact("fast","Skills","Why rules and not a model?").record])
        for (question,expected) in [("How did you do the caching?",""),("How does caching work exactly?","caching"),("How did you debug the crash?",""),("How would you debug a crash?","debugging"),
                                    ("Why a model and not rules?",""),("Why did you go for rules rather than a model?","")] {
            let found = voices.suggest(question)
            check(expected.isEmpty ? found.generate : found.text == "Answer \(expected).","about me or about the thing: \(question) → \(found.text)")
        }
        // The difference between two things is about both. The same goes for a name.
        let pairs = Engine(cards:[],records:[fact("tcp","Skills","What is the difference between TCP and UDP?").record,fact("orion","Orion robot","How do you charge the battery of Orion?").record])
        for (question,expected) in [("How does TCP differ from UDP?","tcp"),("What is the difference between TCP and HTTP?",""),("What is the difference between TCP and a phone call?",""),
                                    ("How would you charge the battery of Orion?","orion"),("How do you charge the battery of Harbor?","")] {
            let found = pairs.suggest(question)
            check(expected.isEmpty ? found.generate : found.text == "Answer \(expected).","both sides count: \(question) → \(found.text)")
        }
        // Two answers that fit equally well are a choice for the model.
        let twins = Engine(cards:[],records:[fact("one","A","How do you clean the blue engine filter?").record,fact("two","B","How do you clean the green engine filter?").record])
        check(twins.suggest("How do you clean the engine filter?").generate && twins.suggest("How do you clean the green engine filter?").text == "Answer two.","two answers that come equally close")
        // What a single prepared answer is shown for, and what only looks like it.
        for (prepared,kind,shown,not) in [
            ("How does a hash table work?","technical",["How do hash tables work?"],["Write a hash table.","Can you write me a hash table?"]),
            ("What is a collision in a hash table?","technical",["What does a collision in a hash table mean?"],["What is a hash table?"]),
            ("How do you build a heap?","technical",["How would you build a heap?"],["What is a heap?"]),("How do you deal with a memory leak?","technical",["How would you deal with a memory leak?"],["What is a memory leak?"]),
            ("What is accuracy?","technical",["What does accuracy mean?"],["What was your accuracy?"]),
            ("How did you get the accuracy of the model?","technical",["How did you get your model's accuracy?"],["How did you get the accuracy?"]),
            ("Tell me about a conflict","behavioral",["Can you tell me about a conflict?"],["What was the conflict?"]),
            ("Tell me about Orion","behavioral",["What is Orion?"],[]),("What do you want to learn next?","behavioral",[],["What do you want to do next?"]),
            ("How did you choose the scanner?","behavioral",["How did you pick the scanner?"],["How did you build the scanner?","How did you find the scanner?"]),
            ("How do you find duplicate orders with a SQL query?","technical",["How would you find duplicate orders with a SQL query?"],["Find the duplicate orders with a SQL query."]),
            ("What is a decision tree?","technical",["What does a decision tree mean?"],["What is a tree?"]),("What is a tree?","technical",["What does a tree mean?"],["What is a decision tree?"]),
            ("What is HTTPS?","technical",["What does HTTPS mean?"],["What is HTTP?"]),
            ("What is MTBF?","technical",["What is the mean time between failures?"],["What was the mistake?","What is a failure?"])] {
            let engine = Engine(cards:[],records:[fact("it","Orion",prepared,kind:kind).record])
            for question in shown { check(engine.suggest(question).text == "Answer it.","\(prepared) also answers \(question)") }
            for question in not { check(engine.suggest(question).generate,"\(prepared) does not answer \(question)") }
        }
        // Numbers as words, and the forms a word can have.
        check(Phrasing.figures("Two attempts, 86 percent and seventy people") == ["2","86","70"],"number words")
        check(Phrasing("How were you able to scale it?").nouns == Phrasing("How did you scale it?").nouns && Phrasing("What does a heap mean?").nouns == Phrasing("What is a heap?").nouns,"words without a subject")
    }

    /// Questions that share the subject with a prepared one and still want something else.
    /// What a question wants to hear about something, apart from what it is.
    private static func judgements(_ check: (Bool,String) -> Void) {
        let table: [(Phrasing.Judged?,[String])] = [
            (.mistakes,["What do most people get wrong about caching?","What usually goes wrong with caching?","Where does caching usually go wrong?","What is wrong with caching?","What are the main risks of caching?","What is the worst thing about caching?","Why is caching bad?"]),
            (.proof,["How do you know that the cache works?","How would you prove that the score is right?","How do you get caching right?","How is a cache tested?"]),
            (.effort,["Is caching hard?","How hard is caching?","Why is caching so hard?","What is so tricky about caching?","What is the hardest part of caching?"]),
            (.cost,["Is caching expensive?","How much does caching cost?","Why is caching slow?"]),
            (.worth,["Is caching worth it?","So is caching a good idea?","How useful is caching?","Why is caching so popular?","How do you feel about caching?","What would be better than caching?","What is the best thing about caching?"]),
            (nil,["What is caching?","How does caching work?","When do you use caching?","Is caching a kind of storage?","How do you know which cache was used?"])]
        for (want,questions) in table { for q in questions { check(Phrasing(q).judges == want,"\(q) is about \(Phrasing(q).judges.map { "\($0)" } ?? "nothing special")") } }
    }

    private static func anotherSide(_ cards: [Card],_ check: (Bool,String) -> Void) {
        for (prepared,kind,shown,not) in [
            // What a thing is does not say how to test it, what is wrong with it or whether there is one here.
            ("What is a hash table?","technical",["What does a hash table mean?","How would you explain a hash table?","Have you heard of a hash table?","What do you know about hash tables?"],
             ["How would you test a hash table?","How would you break a hash table?","What is wrong with a hash table?","What is so great about a hash table?","What do you like about hash tables?","Is there a hash table?","Which hash table?","What kind of hash table?","How fast is your hash table?","What makes a good hash table?","What does a good hash table look like?"]),
            // What makes a good one is not whether somebody wrote one.
            ("Did a customer report that bug?","technical",["Did the customer report the bug?"],["What makes a good bug report?","What does a bad bug report look like?"]),
            ("What makes a good bug report?","technical",["What is a good bug report?","What does a good bug report look like?"],["What is a bug report?"]),
            // Part of a name is another thing, and so is a name with one word more.
            ("What is chain of thought?","technical",["So what is chain of thought?"],["What is a chain?"]),("What is main memory?","technical",["What does main memory mean?"],["What is memory?"]),
            ("What is timing closure?","technical",["So what is timing closure?"],["What is closure?"]),("What is a timing diagram?","technical",["What does a timing diagram mean?"],["What is a diagram?"]),
            // When to use it does not say what it is. Whether it is hard to test does not say how to test it.
            ("When would you rebase?","technical",[],["What is a rebase?"]),("When would you use a factory?","technical",["When do you use a factory?"],["What is a factory?"]),
            ("Is a state machine hard to test?","technical",["So is a state machine hard to test?"],["How do you test a state machine?"]),("Have you used Docker?","behavioral",["How comfortable are you with Docker?","What have you done with Docker?"],[]),
            ("Do you use Docker?","behavioral",["How do you use Docker?"],[]),
            // The best way to reach me is about me.
            ("How do you reach a decision?","behavioral",["What is the best way to reach a decision?"],["What is the best way to reach you?"]),
            // "It" is missing, but they mean it.
            ("What do your checks look for?","behavioral",["So what do your checks look for?"],["Did you check?","So did you check?"]),
            ("How would you test a hash table?","technical",["How do you test a hash table?"],["What is a hash table?","How would you use a hash table?"]),
            ("How do you choose between vector search and keyword search?","technical",["How would you choose between vector search and keyword search?"],["How do you build vector search and keyword search?"]),
            ("How do you deal with a memory leak?","technical",["How would you handle a memory leak?"],["How would you find a memory leak?"]),
            ("What do you do every day?","behavioral",["So what do you do every day?"],["What do you like to do every day?"]),("Is the scanner new?","technical",["Was the scanner new?"],["What is a scanner?"]),
            // The question for one thing does not swallow the one after it.
            ("What is the difference between TCP and UDP?","technical",[],["What is the difference between TCP and UDP? Which one do you like?"]),
            // What my judge does is no answer to how judges work. What I do about a problem says what people do about it.
            ("How does the judge score a long essay on climate?","technical",["How does the judge score an essay?"],["How does a judge score an essay?"]),("What do you do about duplicate orders?","behavioral",["What do people do about duplicate orders?"],[]),
            // Nearly everything agrees, so how I did it once also says how I do it.
            ("How did you measure the accuracy of the search on handwritten notes?","behavioral",["How do you measure the accuracy of the search on notes?"],[]),("How do you plan a week?","behavioral",["What is your plan for next week?"],[]),
            ("How good is your React?","behavioral",["Have you used ReactJS?","Have you used React.js?"],["Have you used Node.js?"]),
            ("How good is your JavaScript?","behavioral",["How is your JS?"],[]),("Have you used Next.js?","behavioral",["How is your NextJS?"],["How is your JS?","Have you used Node.js?"]),
            // Good SQL code takes good SQL.
            ("How good is your SQL?","behavioral",["How good is your SQL code?"],["How good is your NoSQL code?","Write a SQL query."]),
            ("Is the store real?","behavioral",["Was the store real?"],["What is a store?","What is the store?"]),
            // What I did once does not say what I do in general, and what I do is not what happened.
            ("How did you measure the success of the shop?","behavioral",["How did you measure the shop's success?"],["How do you measure success?","What is success?"]),
            ("What did you read about hash tables at the shop?","behavioral",[],["What do you read?"]),
            // The words of the question itself, and not another word that often means the same.
            ("What is latency?","technical",["What does latency mean?"],["What is performance?","What is optimization?"]),("What is a metric?","technical",["What does a metric mean?"],["What is an evaluation?"]),
            ("What is a large language model?","technical",[],["What is AI?"]),
            // The same two things the other way round. A word that both sides share tells nothing.
            ("When would you choose vector search over keyword search?","technical",["When would you pick vector search over keyword search?"],["When would you choose keyword search over vector search?","When does keyword search beat vector search?"]),
            ("What is the difference between an inner join and a left join?","technical",["What is the difference between an inner join and a left outer join?"],["What is the difference between an inner join and a right join?","What is the difference between an inner join and a full join?"]),
            ("What is the difference between I2C, SPI and UART?","technical",["I2C, SPI and UART: what is the difference?"],["What is the difference between I2C, SPI and CAN?"]),
            ("What is a CAN bus?","technical",["What is CAN?"],["What is a bus?"]),
            ("Write a function that counts the failures per test.","coding",["Can you write a function that counts the failures per test?"],["Write a function that counts the passes per test.","Write a function that counts the passing tests."]),
            ("How many tests had one failure?","behavioral",["How many tests had just one failure?"],["How many tests had zero failures?"]),
            // What I did with two tools says how well I know each of them, but not what a third one is like.
            ("How did you use Glue and Athena?","behavioral",["Have you used Glue?","How good is your Athena?","Do you know Glue?","Are you comfortable with Athena?","Where did you use Glue?"],["Have you used Redshift?","What is Glue?","Why did you choose Glue?"]),
            ("How did you use tool-calling agents?","behavioral",["Tell me about your tool-calling agents experience.","How's your tool-calling agents?"],[]),
            ("What is a REST API?","technical",["What are REST APIs?"],["What is an API gateway?"]),
            // Whether we need one, which one, or what people get wrong about it is more than what it is.
            ("What is a message queue?","technical",["So what is a message queue?","What does a message queue do?"],
             ["Do we need a message queue?","Should we add a message queue?","Is a message queue hard to run?","What is better than a message queue?","What can go wrong with a message queue?","How do you feel about message queues?","Could you add a message queue?",
              "What do people get wrong about message queues?","How do you know that a message queue works?","How is a message queue tested?","Why are message queues so popular?","What is the best thing about message queues?"]),
            ("When do you need a message queue?","technical",["When would you need a message queue?"],["Which message queue do you need?","What message queue would you need?"]),
            // Said about everybody, so both ways to ask mean the same. A time when I did it is another matter.
            ("When would you use a linked list?","technical",["When do you use a linked list?","When do people use a linked list?","When should you choose a linked list?"],["When did you use a linked list?"]),
            ("What do people get wrong about message queues?","technical",["What do engineers often get wrong about message queues?"],["What is a message queue?"]),
            ("What is database replication?","technical",["What does database replication mean?","So what is a database replication?"],
             ["What could go wrong with database replication?","What usually goes wrong with database replication?","What is better than database replication?","What's hard about database replication?","Is database replication hard?","Is database replication worth it?",
              "What are the risks of database replication?","How much does database replication cost?"]),
            ("What can go wrong with database replication?","technical",["What could go wrong with database replication?","What goes wrong with database replication?"],["What is database replication?","Is database replication hard?"]),
            ("Why is database replication hard?","technical",["What's hard about database replication?","What's so difficult about database replication?"],["Is database replication expensive?","What is the best thing about database replication?"]),
            ("What is cosine similarity?","technical",["So what is cosine similarity?"],
             ["How hard is cosine similarity?","How good is cosine similarity?","What is the hardest thing about cosine similarity?"]),
            ("What is the best thing about cosine similarity?","technical",["What's the best thing about cosine similarity?"],["What is the hardest thing about cosine similarity?"]),
            ("How important is cosine similarity?","technical",["So how important is cosine similarity?"],["How hard is cosine similarity?"]),
            ("What is an F1 score?","technical",["What does an F1 score mean?"],["Is the F1 score hard?","How can I tell if an F1 score is right?"]),
            ("What problem does MCP solve?","technical",["Which problem does MCP solve?"],["What are the main problems with MCP?"]),
            ("What is a cost function?","technical",["So what is a cost function?"],["How much does function calling cost?"]),
            ("How do you set up database replication?","technical",["What's the best way to set up database replication?","What would be a good way to set up database replication?"],["How do you test database replication?"]),
            ("What is the difference between a list and a tuple in Python?","technical",["What is the difference between a list and a tuple?"],["What is Python?"]),
            // The same program over another span of time, or over something else.
            ("Write a SQL query that counts the orders per day.","coding",["Can you write a SQL query that counts the orders per day?"],["Write a SQL query that counts the orders per week.","Write a SQL query that counts the first orders per day."]),
            ("Write a function that finds the longest word in a text.","coding",["Could you write a function that finds the longest word in a text?"],["Write a function that finds the longest line in a text."]),
            // Somebody else's question is none of mine.
            ("Any questions?","behavioral",["Questions?"],["What was my question?","What was our question?"]),("Any questions for me?","conversation",["So any questions for me?"],["What was my question?"]),
            // The same tool for another job.
            ("How do you use a hash table to count words?","technical",["How would you use a hash table to count words?"],["How do you use a hash table to find duplicates?"])] {
            let engine = Engine(cards:[],records:[fact("it","Orion",prepared,kind:kind).record])
            for question in shown { check(engine.suggest(question).text == "Answer it.","\(prepared) also answers \(question)") }
            for question in not { check(engine.suggest(question).generate,"\(prepared) does not answer \(question)") }
        }
        // A program for one thing is no program for another, even when it mentions both.
        for (prepared,body,question) in [("Write a query that returns the failed tests per day.","Group by day. To see each station, group by station.","Write a query that returns the failed tests per day and station."),
                                         ("Write a function that finds the largest number in a list.","Keep the largest one so far and its position.","Write a function that finds the position of the largest number in a list."),
                                         ("Write a function that reverses a string.","Read the string from the end, or reverse the words.","Write a function that reverses the words in a string.")] {
            let engine = Engine(cards:[],records:[fact("it","Skills",prepared,body,kind:"coding").record])
            check(engine.suggest(prepared).text == body && engine.suggest(question).generate,"\(prepared) is no answer to \(question)")
        }
        // The answer has both words, and still it says how many of the others there were.
        for (prepared,body,other) in [("How many tests in the safety suite had one failure?","One test failed, and zero tests were skipped.","How many tests in the safety suite had zero failures?"),
                                      ("How many scanners are failing in the Toronto office every week?","Two are failing and forty are passing.","How many scanners are passing in the Toronto office every week?"),
                                      ("How many scanners in Toronto had failures at the airport last week?","Two failures and forty passes.","How many scanners in Toronto had passes at the airport last week?")] {
            let engine = Engine(cards:[],records:[fact("it","Shop",prepared,body).record])
            check(engine.suggest("So " + prepared).text == body && engine.suggest(other).generate,"the opposite: \(other) → \(engine.suggest(other).text)")
        }
        let table = Phrasing("How does a hash table find a key?")
        check(!Phrasing("Do you write SQL queries?").code && Phrasing("Write a SQL query that finds duplicates.").code,"what I can do and what I should do")
        check(table.shared(with:Phrasing("How do you grow a hash table?")) == 1 && table.shared(with:Phrasing("Which key does a hash table find first?")) == 2 && table.shared(with:Phrasing("Why do birds sing?")) == 0,"\"hash table\" is one thing")
        let bank = Engine(cards:cards,records:[])
        // "When do you use one?" is said about everybody here, just like "When would you use one?".
        for (id,questions) in [("array-linked-list",["When would you use a linked list?","When do you use a linked list?","When do people use a linked list?"]),("stack-queue",["When do you use a stack?"])] {
            for question in questions { check(bank.suggest(question).text == cards.first { $0.id == id }?.answer,"\(question) → \(bank.suggest(question).text)") }
        }
        // The bank does not take a question for the word that it knows.
        for question in ["How would you test a message queue?","What is wrong with REST?","How would you test a database migration?","Is there a race condition here?","How do you feel about fine-tuning?"] { check(bank.suggest(question).generate,"more than a definition: \(question)") }
        for question in ["?","...","!?","🙂"] {
            let found = bank.suggest(question)
            check(found.generate && found.near.isEmpty,"nothing was asked: \(question) → \(found.text)")
        }
        for card in cards { check(([card.question] + card.aliases).allSatisfy { !Engine.canonical($0).isEmpty },"a wording without words: \(card.question)") }
        check(Engine(cards:[Card(id:"blank",kind:.technical,question:"What is a lever?",aliases:[""," "],answer:"A bar on a pivot.",follow:"")],records:[]).suggest("?").generate,"an empty wording answers nothing")
    }

    /// A project may have the name of an ordinary word.
    private static func ordinaryWords(_ check: (Bool,String) -> Void) {
        let engine = Engine(cards:[],records:[
            fact("focus","Focus app","Tell me about Focus",asks:["What is Focus?","How does Focus work?"],kind:"behavioral"),fact("focus-hard","Focus app","What was the hardest part of Focus?",kind:"behavioral",covers:"hardest"),
            fact("focus-test","Focus app","How did you test Focus?",kind:"behavioral",covers:"metric"),
            fact("shell","Shell internship","What did you do at Shell?",asks:["Tell me about Shell"],kind:"behavioral"),fact("shell-hard","Shell internship","What was the hardest part at Shell?",kind:"behavioral",covers:"hardest"),
            fact("days","Me","How do you plan your days?",kind:"behavioral")].map(\.record))
        for (question,expected) in [("Tell me about Focus.","focus"),("How does Focus work?","focus"),("So what is Focus?","focus"),("How did you test Focus?","focus-test"),("Tell me about your time at Shell.","shell"),("What did you do at Shell?","shell"),
                                    ("What should we focus on?",""),("How do you focus?",""),("What is your main focus?",""),("What do you want to focus on here?",""),("How do you stay focused?",""),("What are you focusing on right now?",""),
                                    ("How comfortable are you with the shell?",""),("Do you know how a shell works?",""),("How does a shell work?",""),("What is a shell command?","")] {
            let found = engine.suggest(question)
            check(expected.isEmpty ? found.generate : found.text == "Answer \(expected).","an ordinary word or a name: \(question) → \(found.text)")
        }
        // Neither does the project stand in for such a question.
        for question in ["What should we focus on?","How do you focus?","What is your main focus?","How comfortable are you with the shell?"] {
            let said = engine.suggest(question).alone(for:question)
            check(!said.guess,"\(question) → \(said.text)")
        }
        for (question,expected) in [("What should we focus on first?",""),("What would you like to focus on?",""),("Is focusing on one thing hard?",""),("How focused is a good team?",""),("Do you ever work in the shell?",""),
                                    ("Do you write shell scripts?",""),("What did Focus cost?","Focus app"),("How long were you at Shell?","Shell internship"),("Was the Shell internship hard?","Shell internship")] {
            check(engine.work(in:question,near:[]) ?? "" == expected,"\(question) is about \(engine.work(in:question,near:[]) ?? "nothing")")
        }
        check(engine.suggest("What should we focus on?").near.isEmpty,"none of its answers is close")
        let scripts = Engine(cards:[],records:(talks + [fact("shell","Shell internship","Tell me about Shell",kind:"behavioral",covers:"hardest"),fact("bash","Skills","Have you written shell scripts?")]).map(\.record))
        check(scripts.suggest("Do you write bash scripts?").text == "Answer bash." && scripts.suggest("What was Shell?").text == "Answer shell.","a shell script and Shell: \(scripts.suggest("Do you write bash scripts?").text) \(scripts.suggest("What was Shell?").text)")
        // The general answer about shells explains a shell. It is no day at Shell, and not what I did there.
        let both = Engine(cards:[Card(id:"shell",kind:.technical,question:"What is a shell?",aliases:["How does a shell work?","What happens in a shell all day?"],answer:"It reads a command and runs it.",follow:"")],records:[])
        let named = Engine(cards:[Card(id:"shell",kind:.technical,question:"What is a shell?",aliases:["How does a shell work?","What happens in a shell all day?"],answer:"It reads a command and runs it.",follow:"")],records:talks.map(\.record) + [fact("shell","Shell internship","Tell me about Shell",kind:"behavioral").record])
        for engine in [both,named] { check(engine.suggest("How does a shell work?").text == "It reads a command and runs it." && engine.suggest("So what is a shell?").text == "It reads a command and runs it.","a shell: \(engine.suggest("How does a shell work?").text)") }
        check(named.suggest("What happens at Shell all day?").generate,"Shell: \(named.suggest("What happens at Shell all day?").text)")
        check(named.suggest("What is the shell?").text == "It reads a command and runs it.","the shell: \(named.suggest("What is the shell?").text)")
        // A lock file is a file, and a file lock is a lock. Node is a program, and a node is a part of a tree.
        let terms = Engine(cards:[("lock","What is a lock file?","It pins the versions."),("fit","What are bias and variance?","Two kinds of error."),("node","What is a node?","It is one item of a tree."),("js","What is Node.js?","It runs JavaScript on a server.")].map { Card(id:$0.0,kind:.technical,question:$0.1,aliases:[],answer:$0.2,follow:"") },records:[])
        for (question,answer) in [("What is a lock file?","It pins the versions."),("So what's a lock file?","It pins the versions."),("What is a file lock?",""),("How does a file lock work?",""),("What does a file lock do?",""),("When would you use a file lock?",""),("How does a lock file work?","It pins the versions."),("What is bias-variance?","Two kinds of error."),("What is Node?","It runs JavaScript on a server."),("What's Node?","It runs JavaScript on a server."),
                                  ("What is Node.js?","It runs JavaScript on a server."),("What is a node?","It is one item of a tree."),("What is the node?","It is one item of a tree.")] {
            let found = terms.suggest(question)
            check(answer.isEmpty ? found.generate : found.text == answer,"\(question) → \(found.text)")
        }
        for (one,other) in [("How does Node work?","How does Node.js work?"),("Why would you use Node?","Why would you use Node.js?"),("When would you use Node or Python?","When would you use Node.js or Python?")] {
            check(Engine.key(one) == Engine.key(other),"\(one) is \(other)")
        }
        let order = Engine(cards:[],records:[fact("order","Skills","Do you write the tests before or after the code?",kind:"technical").record])
        check(order.suggest("Show me a before and after").generate && order.suggest("Do you write your tests before or after the code?").text == "Answer order.","a before and after: \(order.suggest("Show me a before and after").text)")
        for question in ["How does a node work?","How do you delete a node?","Which node works?"] { check(!Engine.key(question).contains("js"),"a part of a tree: \(question) \(Engine.key(question))") }
        // An answer of mine may use the word in its ordinary sense. The project keeps its name.
        // "The camera loses focus" is about a camera, so a note about the Focus app does not stand in for the answer.
        let lens = Engine(cards:[Card(id:"lens",kind:.technical,question:"What does a lens do?",aliases:[],answer:"It brings light into focus.",follow:"")],
                          records:[fact("focus","Focus app","Tell me about Focus",kind:"behavioral",covers:"why").record,fact("focus-test","Focus app","How did you test Focus?",kind:"behavioral",covers:"metric").record,
                                   card("focus-cuts","Focus app","Test results","focus, test, cuts","We tested it on 48 cuts.").record,card("focus-parts","Focus app","Test parts","focus, test, parts","We tested the parts one by one.").record,
                                   fact("days","Me","How do you plan your days?",kind:"behavioral").record])
        for (question,mine) in [("The camera loses focus when it is cold. How would you test it?",false),("The camera can't focus in the dark. How would you test it?",false),("Which parts did you test for the Focus app?",true),("Did the test of the Focus project go well?",true)] {
            check((lens.suggest(question).card != nil) == mine,"a note that stands in: \(question) → \(lens.suggest(question).card?.title ?? "-")")
        }
        let first = Engine(cards:[],records:[fact("focus","Focus app","Tell me about Focus",asks:["What is Focus?"],kind:"behavioral",covers:"hardest"),fact("first","Me","What do you focus on first?",kind:"behavioral")].map(\.record))
        check(first.suggest("What should we focus on?").text != "Answer focus." && first.suggest("So what is Focus?").text == "Answer focus.","the word and the name: \(first.suggest("What should we focus on?").text)")
    }

    /// What a short question means depends on what we are talking about.
    private static func running(_ cards: [Card],_ check: (Bool,String) -> Void) {
        let talk = Engine(cards:cards,records:talks.map(\.record))
        func turn(_ question: String,_ prior: Turn? = nil,done: Bool = false) -> Turn {
            var turn = Turn(question:question,suggestion:talk.suggest(question,prior:prior,contextTerms:prior?.question ?? "",adapting:prior != nil))
            turn.place(after:prior,in:talk)
            if done { turn.completedMS = 1 }
            return turn
        }
        let robot = turn("Tell me about the robot arm"), map = turn("Tell me about the map app")
        for (question,prior,expected) in [
            // It says itself what it is about, so the project before it does not matter.
            ("What was the hardest part of the robot arm?",map,"robot-hard"),("What was the hardest part of the map app?",robot,"map-hard"),("What are the limits of the robot arm?",map,"robot-limits"),
            ("What are the limits of the map app?",robot,"map-limits"),("Tell me about a result that surprised you",map,"robot-odd"),("How did you test the robot arm?",map,"robot-test"),
            ("What are the limits of your paper?",robot,"paper-limits"),("What are the limits of your paper?",map,"paper-limits"),("Where does the data in your paper come from?",robot,"paper-data"),
            // The cache of the other project.
            ("How do you cache tiles?",robot,""),("How does the cache work?",robot,""),("Is there a cache?",robot,""),("What is the cache?",robot,""),
            // A remark about the answer on screen.
            ("What about the limits?",robot,""),("A map?",robot,"")] {
            let found = turn(question,prior).suggestion
            check(expected.isEmpty ? found.generate : found.text == "Answer \(expected).","\(question) after \(prior.question) → \(found.text)")
        }
        // A general answer of mine about caches says nothing about the cache of this arm, or whether it has one.
        let general = Engine(cards:cards,records:(talks + [fact("cache","Skills","What is a cache?",kind:"technical"),fact("model","Map app","Which model did you use?",asks:["Did you use a language model?"]),fact("asked","Shop","What was the question that you asked the customers?")]).map(\.record))
        func after(_ start: String,_ question: String) -> Suggestion {
            var prior = Turn(question:start,suggestion:general.suggest(start))
            prior.place(after:nil,in:general)
            return general.suggest(question,prior:prior,contextTerms:start,adapting:true)
        }
        for question in ["Is there a cache?","So is there a cache?","Which cache?","What kind of cache?","How big?","Which model?","What stack?","What is the stack?","What is the memory?","What was the question?"] {
            for start in ["Tell me about the robot arm","Tell me about the map app"] { check(after(start,question).generate,"about this project: \(question) after \(start) → \(after(start,question).text)") }
        }
        check(after("Tell me about the robot arm","What is a cache?").text == "Answer cache.","asked in the middle of it")
        // "Which model did you use?" means the project we are on, also for what stands in until the model answers.
        for question in ["Which model did you use?","Did you use a language model?"] {
            let robot = after("Tell me about the robot arm",question), said = robot.alone(for:question)
            check(after("Tell me about the map app",question).text == "Answer model." && general.suggest(question).text == "Answer model." && robot.generate && said.text != "Answer model.","\(question) after the robot arm → \(robot.text), then \(said.text)")
        }
        // The very same words were prepared for one project. After another one they mean that one. A thing that only one of them has may still stand in.
        let homes = Engine(cards:[],records:(talks + [fact("there","Map app","Is there a cache?"),fact("which","Map app","Which model do you use?"),fact("picked","River paper","How did you pick the questions?")]).map(\.record))
        for (question,home,id,stands) in [("Is there a cache?","Tell me about the map app","there",true),("Which model do you use?","Tell me about the map app","which",false),("How did you pick the questions?","Tell me about your paper","picked",false)] {
            for (start,here) in [(home,true),("Tell me about the robot arm",false)] {
                var prior = Turn(question:start,suggestion:homes.suggest(start))
                prior.place(after:nil,in:homes)
                let found = homes.suggest(question,prior:prior,contextTerms:start,adapting:true), said = found.alone(for:question)
                check(here ? found.text == "Answer \(id)." : found.generate && (said.text == "Answer \(id).") == stands,"\(question) after \(start) → \(found.text), then \(said.text)")
            }
        }
        // After a question about code, "How would you test it?" means the code and not a project that some card is about.
        let code = turn("Write a function that finds the k largest numbers in a list.",robot)
        check(code.suggestion.kind == .coding && turn("How would you test it?",code).suggestion.generate,"a test of the code on screen")
        // Said about the code on screen, these are no questions of their own.
        for own in [[],[fact("heap","Skills","What is a heap?",kind:"technical"),fact("recursion","Skills","What is recursion?",kind:"technical")]] {
            let engine = Engine(cards:cards,records:own.map(\.record)), task = "Write a function that finds the k largest numbers in a list."
            let list = Turn(question:task,suggestion:engine.suggest(task))
            for question in ["A heap?","Like a Bloom filter?","Can you use recursion?"] { check(engine.suggest(question,prior:list,contextTerms:task,adapting:true).generate,"about the code: \(question)") }
            for question in ["What is a heap?","What is recursion?"] {
                let found = engine.suggest(question,prior:list)
                check(found.label == (own.isEmpty ? "内置题库" : "已准备 · 个人问答"),"asked in the middle of it: \(question) → \(found.label)")
            }
        }
        // Cards found for an answer that is still being written are a guess. What the model has used is not.
        var open = Turn(question:"Why do birds sing?",suggestion:Suggestion(kind:.behavioral,text:"Let me think.",label:"",hits:[Hit(record:talks[5].record,excerpt:"",score:9)],generate:true,bridges:true))
        open.place(after:robot,in:talk)
        check(open.about == "Robot arm","a guess does not change the subject: \(open.about ?? "none")")
        open.completedMS = 1
        check(open.about == "Map app","the cards that were used do: \(open.about ?? "none")")
        // "Let's move on" leaves the old project behind, and the question may name the next one.
        let moved = turn("Okay, let's move on. What did the map app cost?",robot)
        check(moved.named == "Map app" && moved.inherited == nil && moved.about == "Map app","the next project: \(moved.about ?? "none")")
        check(turn("Okay, let's move on. Why do birds sing?",robot).about == nil && turn("Why do birds sing?",robot).about == "Robot arm","a new topic and a side question")
        check(turn("What was the hardest part?",moved).suggestion.text == "Answer map-hard.","a short question after that")
    }

    /// What the other side says right before a question can be what the question is about.
    private static func described(_ cards: [Card],_ check: (Bool,String) -> Void) {
        let shop = fact("shop","Focus app","Tell me about Focus","The phone listens to the lathe with its microphone and never uploads a recording. We tried it on 48 recorded cuts, and it got 41 right.",kind:"behavioral")
        let records = [shop,fact("focus-test","Focus app","How did you test Focus?",kind:"behavioral",covers:"metric"),fact("focus-hard","Focus app","What was the hardest part of Focus?",kind:"behavioral",covers:"hardest"),
                       fact("shell","Shell internship","Tell me about Shell",kind:"behavioral"),fact("shell-hard","Shell internship","What was the hardest part at Shell?",kind:"behavioral",covers:"hardest"),
                       fact("start","Me","Where would you start?",asks:["What would you do in your first week here?"],kind:"behavioral"),fact("join","Me","Why do you want to join us?",kind:"behavioral")].map(\.record)
        let engine = Engine(cards:cards,records:records)
        func turn(_ question:String,_ prior:Turn? = nil) -> Turn {
            var turn = Turn(question:question,suggestion:engine.suggest(question,prior:prior))
            turn.place(after:prior,in:engine)
            return turn
        }
        /// As in a talk: the lines before the question, and the question.
        func asked(_ said:[String],_ question:String,after prior:Turn?) -> (lead:LeadIn?,found:Suggestion) {
            let lead = engine.leadIn(to:question,said:said,after:prior)
            return (lead,lead.map { engine.suggest(after:$0) } ?? engine.suggest(question,prior:prior))
        }
        let focus = turn("Tell me about Focus")
        check(focus.about == "Focus app","the project we are on")
        let warm = "A board fails only when it is warm."
        for (said,question,expected) in [
            // Something new. The question is about that, in lines of its own or in one breath.
            ([warm],"How would you test it?",""),(["Right, okay.",warm],"What was the hardest part?","focus-hard"),(["Suppose two machines write to the same file."],"What breaks?",""),(["We have a tester that stops every night."],"How would you measure that?",""),
            (["You're on call and a station in Mexico goes down."],"How do you know it works?",""),(["Imagine every unit reports at once."],"How would you test it?",""),([warm,"It passes again once it has cooled down."],"How would you test it?",""),
            (["That's impressive.",warm],"How would you test it?",""),([warm,"That happens a lot."],"How would you test it?",""),
            // About my answer. Nothing changes.
            (["That's impressive."],"How would you test it?","focus-test"),(["Forty eight cuts is not a lot."],"How would you test it?","focus-test"),(["Your phone does all of that by itself."],"How would you test it?","focus-test"),
            (["I like that the recording never leaves the phone."],"How would you test it?","focus-test"),([warm,"But your microphone never uploads anything."],"How would you test it?","focus-test"),(["Let me write that down."],"How would you test it?","focus-test"),
            (["You talked about the microphone just now, not so much about the people."],"How would you test it?","focus-test"),(["We also had something like that."],"How would you test it?","focus-test"),([],"How would you test it?","focus-test"),
            // What I did is still my project.
            ([warm],"How did you test it?","focus-test"),
            // They name another piece of my work.
            (["I also saw Shell on your resume."],"What was the hardest part?","shell-hard"),(["Let's go back to Shell for a second."],"What was the hardest part?","shell-hard"),(["So, Focus."],"What was the hardest part?","focus-hard"),
            (["I also saw Shell on your resume.",warm],"How would you test it?",""),
            // A question that says itself what it is about needs no description. "Where would you start?" does.
            ([warm],"Why do you want to join us?","join"),([warm],"Tell me about Shell.","shell"),([warm],"Where would you start?",""),([],"Where would you start?","start"),(["That's impressive."],"Where would you start?","start")] {
            for (said,question) in said.isEmpty ? [(said,question)] : [(said,question),([],(said + [question]).joined(separator:" "))] {
                let found = asked(said,question,after:focus).found
                check(expected.isEmpty ? found.generate && !found.text.hasPrefix("Answer") : found.text == "Answer \(expected).","\(said) \(question) → \(found.text)")
            }
        }
        // What each sentence is to the answer on screen: something new, about that answer, or neither.
        let shown = "Tell me about Focus. " + shop.body
        for (kind,sentences) in [
            ("new",[warm,"We have a tester.","Another station stops.","The weather is terrible.","Imagine you had twenty stations in one hall.","Suppose your manager asks for a release tomorrow.","If a station goes down, who finds out.",
                    // Many new words, though some of it sounds familiar.
                    "The microphone picks up everything in a factory hall, including forklifts and radios.","You picked a cheap sensor instead of a camera.","You tested a hundred units and three of them failed.",
                    // Theirs, though all of it stands in my answer.
                    "Our lathe has a microphone.","The recordings of our phone are cut.","There is a leak.","Suppose your phone hears nothing.",
                    // It begins like a comment, or like talk about the interview.
                    "They glue the display by hand, and one in twenty comes loose.","These boards come back from the field with cracked corners.","This station reads the wrong voltage.","The fault shows up on this line first.","There is a connector that you must press twice.","Our boards must be a perfect fit.",
                    "We have two minutes to test each unit.","We have one question that nobody can answer about the coating.","Let's look at a board that fails in the cold.","We solved the same problem on our cooling pump last winter."]),
            ("back",["The microphone hears the lathe.","You picked a microphone.","Your approach relies on cheap hardware and luck.","You said something about forklifts and radios earlier.","You clearly spent many evenings on the wiring.","I was surprised by the part with the forklifts and radios.",
                     "If I understood you correctly, the forklift never comes near the scanner.","I didn't quite follow the thing with the forklift and the scanner.","So you built a scanner for forklifts.","Your tool reads barcodes from forklifts.","I have your paper here."]),
            ("neither",["Hello again, nice to meet you.","Understood, agreed.","Very true, indeed.","Let me share a diagram.","I'm just writing down a few notes.","That sounds like a lot of manual work.","For a student project, that's quite a lot of testing.","Nothing works.","Imagine that.",
                        // How the talk goes on, and the time that is left.
                        "We have about fifteen minutes left before the panel meets.","I have one more question about the scanner side.","There are two things I'd like to understand about forklifts.","One thing stood out to me on the second page.","Let's go a bit deeper on the forklift side.",
                        "I want to push a little on the scanner numbers.","I'll ask a colleague about forklifts later.","We can spend some time on scanners afterwards.","Before we move on, the scanner part is still open.","I'm a little short of time because of another panel.","That puts us halfway through the interview, with one panel to go.",
                        // Who they are, and how I should answer.
                        "I'm a hardware person, so keep the wording simple.","I come from the factory side of the company.","I once read a long article about attention and noise.","I don't know much about medicine or hospitals.","My wife is a nurse and complains about paperwork.","A friend of mine works on eye tracking.",
                        "My focus is hardware and test equipment.","Take your time and draw a diagram.","Keep it high level, no formulas needed.",
                        // What they think of it.
                        "Battery must be a nightmare.","Medical paperwork sounds painful.","We also had something like that.","I like the forklift idea with the scanner.","The scanner idea, that's a clever shortcut.","They fall out.","It breaks forklifts.","It looks simple on paper.","One of our teams is looking at forklifts too.","Here is what we do."])] {
            for sentence in sentences {
                let alone = Situation.start(in:[sentence],after:shown), later = Situation.start(in:[warm,sentence],after:shown)
                check((alone == 0 ? "new" : later == nil ? "back" : "neither") == kind,"\(sentence) is \(kind): \(alone.map(String.init) ?? "-"), \(later.map(String.init) ?? "-")")
            }
        }
        for (sentence,leads) in [("Imagine the lens is covered by a thumb.",true),("Let's focus on the edge cases.",true),("I want to go back to the numbers.",true),("Let's focus on the edge cases?",false),("The lens is covered by a thumb.",false)] {
            check(Situation.leads(sentence) == leads,"\(sentence) comes before a question: \(leads)")
        }
        check(Situation.opens("What if a board fails and nobody sees it.") && !Situation.opens("What if a board fails and nobody sees it?"),"a description, and a question")
        // Right after a description, a question that I have an answer to counts only if it says itself what it is about.
        let boards = Engine(cards:cards,records:records + [fact("board","Boards","How would you test a board?",kind:"technical").record])
        for (said,question,expected) in [("We have a new tester.","How would you test a board?","board"),("We have a new tester.","How would you test a board there?",""),("We have a new tester.","How would you test that board?",""),
                                         ("Write a function that checks a board.","How would you test a board?",""),
                                         ("One board in ten fails.","How would you test the board?","")] {
            let lead = boards.leadIn(to:question,said:[said],after:focus), found = lead.map { boards.suggest(after:$0) }
            check(lead?.whole != nil && (expected.isEmpty ? found?.generate == true && found?.text.hasPrefix("Answer") == false : found?.text == "Answer \(expected)."),"\(said) \(question) → \(found?.text ?? "-")")
        }
        // "It" is what they have just described, however much of the rest I have an answer to.
        let heat = Engine(cards:cards,records:records + [fact("heat","Boards","How would you keep a board from failing in the summer heat?",kind:"technical").record])
        check(heat.suggest("How would you keep it from failing in the summer heat?").text == "Answer heat." && heat.leadIn(to:"How would you keep it from failing in the summer heat?",said:["We have a new tester."],after:focus).map { heat.suggest(after:$0).generate } == true,"it: \(heat.suggest("How would you keep it from failing in the summer heat?").text)")
        // A description has no project of mine as its subject, though the closest answers are all about one.
        var close = Suggestion(kind:.technical,text:"One moment.",label:"",hits:[])
        close.near = Array(records.prefix(3)); close.generate = true
        for (said,naming,about) in [(warm,nil,nil),("I also saw Shell.","Shell internship","Focus app"),(nil,nil,"Focus app")] as [(String?,String?,String?)] {
            var turn = Turn(question:"What would you check?",suggestion:close)
            turn.place(after:said.map { Turn(said:$0,naming:naming,after:nil) },in:engine)
            check(turn.about == about && turn.theirs == (said == warm),"after \(said ?? "nothing"): \(turn.about ?? "nothing")")
        }
        // The model may use a card of mine for the answer. What we talk about is still theirs, until I am asked what I did.
        var cited = Turn(question:"What would you check?",suggestion:close)
        cited.place(after:Turn(said:warm,naming:nil,after:focus),in:engine)
        cited.suggestion.hits = [Hit(record:records[3],excerpt:"",score:9)]; cited.completedMS = 900
        check(cited.about == "Focus app" && cited.subject(for:"How would you test it?") == Engine.theirs && cited.subject(for:"How did you test it?") == "Focus app" && cited.subject(for:"What was the cause?") == Engine.theirs,"a card that was used: \(cited.about ?? "-")")
        check(engine.suggest("What would be the hardest part?",prior:cited).generate && engine.suggest("What was the hardest part?",prior:cited).text == "Answer focus-hard.","the next question: \(engine.suggest("What would be the hardest part?",prior:cited).text)")
        var story = Turn(question:"How did you test it?",suggestion:engine.suggest("How did you test Focus?"))
        story.place(after:cited,in:engine)
        check(!story.theirs && story.subject(for:"What would you change?") == "Focus app","my own story brings the talk back")
        var named = Turn(question:"What did the others at Shell think of that?",suggestion:close)
        named.place(after:Turn(said:warm,naming:nil,after:focus),in:engine)
        check(!named.theirs && named.about == "Shell internship" && Turn(said:warm,naming:nil,after:nil).subject(for:"How did you test it?") == Engine.theirs,"my work by name, and nothing of mine so far")
        // A question about me is about me, whatever they have told before it. Until the model answers, nothing about my work stands in for theirs.
        let life = Engine(cards:cards,records:records + [fact("fail","Shell internship","Tell me about a time you failed",kind:"behavioral"),fact("pressure","Shell internship","How do you handle pressure?",kind:"behavioral"),fact("proud","Shell internship","What are you most proud of?",kind:"behavioral"),
                                                         fact("here","Job","Why do you want to work here?",asks:["Can you move to Oslo?"],kind:"behavioral"),fact("miss","Focus app","What happens when the phone misses a cut?",covers:"failure")].map(\.record) + [card("job","Job","The town","Oslo","The office is in Oslo.",role:"").record])
        let cut = "Our phone misses a cut every night."
        for (question,expected) in [("Tell me about a time you failed.","fail"),("How do you handle pressure?","pressure"),("What are you most proud of?","proud"),("Can you move to Oslo?","here"),
                                    ("How would you handle it?",""),("Where would you start?",""),("Where would you begin?",""),("What would you do first?","")] {
            guard let lead = life.leadIn(to:question,said:[cut],after:focus) else { check(false,"\(cut) \(question)"); continue }
            let found = life.suggest(after:lead), instead = found.alone(for:question).text
            check(expected.isEmpty ? found.generate && !instead.hasPrefix("Answer") : found.text == "Answer \(expected).","\(cut) \(question) → \(found.text) / \(instead)")
            guard expected == "fail" else { continue }
            var told = Turn(question:question,suggestion:found)
            told.place(after:lead.turn,in:life)
            check(!told.theirs && life.suggest("What was the hardest part?",prior:told).text == "Answer shell-hard.","my story is what we talk about now: \(life.suggest("What was the hardest part?",prior:told).text)")
        }
        // After a description "your project" is the one we talked about before it, and so is its name.
        let onBench = engine.leadIn(to:"How would you test it?",said:[warm],after:focus)!
        var bench = Turn(question:"How would you test it?",suggestion:engine.suggest(after:onBench))
        bench.place(after:onBench.turn,in:engine)
        for (said,expected) in [("Let's go back to your project.","focus-hard"),("Okay, back to Focus.","focus-hard"),("I also saw Shell on your resume.","shell-hard")] {
            check(bench.theirs && asked([said],"What was the hardest part?",after:bench).found.text == "Answer \(expected).","after a description: \(said) → \(asked([said],"What was the hardest part?",after:bench).found.text)")
        }
        // Where I'd work is no project of mine, so questions about it are answered whatever we were on.
        for question in ["Why do you want to work here?","Can you move to Oslo?","Would you move to Oslo?"] { check(life.suggest(question,prior:focus).text == "Answer here.","after a project: \(question) → \(life.suggest(question,prior:focus).text)") }
        for (question,told) in [("What did you do?",true),("How was it tested?",true),("Were there any surprises?",true),("What was the problem?",false),("What was the root cause?",false),("What was going on?",false),("What would you do?",false),("How do you test it?",false),("What did they miss?",false),("Was that enough?",false),("Did it work?",false),("Did it happen again?",false),("Did it take long?",true),("How long did it take?",true)] {
            check(SpeechRules.asksWhatHappened(question) == told,"\(question) asks what happened: \(told)")
        }
        // "The checks" and "the agent" could be theirs, so what I have prepared about mine stays away. What is about me by name does not.
        let mine = Engine(cards:cards,records:records + [fact("focus-right","Focus app","How accurate are the checks?",covers:"result"),fact("learned","Me","What did you learn from your projects?",kind:"behavioral")].map(\.record))
        for (question,expected) in [("How accurate are the checks?",""),("How accurate is it?",""),("How accurate are the checks in Focus?","focus-right"),("What did you learn from your projects?","learned")] {
            let found = mine.leadIn(to:question,said:[warm],after:focus).map { mine.suggest(after:$0) }
            check(expected.isEmpty ? found?.generate == true && found?.text.hasPrefix("Answer") == false : found?.text == "Answer \(expected).","\(warm) \(question) → \(found?.text ?? "-")")
            check(!expected.isEmpty || mine.suggest(question,prior:focus).text == "Answer focus-right.","without a description: \(mine.suggest(question,prior:focus).text)")
        }
        // Two questions in one breath. The one about "the checks" stays theirs.
        check(mine.leadIn(to:"How accurate are the checks? And is that enough?",said:[warm],after:focus).map { mine.suggest(after:$0).text.hasPrefix("Answer") } == false,"both at once")
        // The same project once more changes nothing: what is on screen already is no answer to the next question.
        let tested = turn("How did you test Focus?",focus)
        check(engine.leadIn(to:"What was the hardest part?",said:["So, Focus."],after:tested)?.turn?.id == tested.id && engine.leadIn(to:"What was the hardest part?",said:["I also saw Shell on your resume."],after:tested)?.turn?.id != tested.id,"the same project, and another one")
        // "Suppose two processes write to the same file" sounds like a request, and the question comes after it.
        check(engine.leadIn(to:"Suppose two processes write to the same file. What breaks?",said:[],after:focus)?.question == "What breaks?","the question alone")
        // What goes on from there stays with the description, and "what did you do" goes back to the project.
        let (lead,found) = asked([warm],"How would you check it?",after:focus)
        check(lead?.whole == warm + " How would you check it?" && lead?.question == "How would you check it?","both are looked up together: \(lead?.whole ?? "-")")
        var board = Turn(question:"How would you check it?",suggestion:found)
        board.place(after:lead?.turn,in:engine)
        check(engine.suggest("And how would you test that?",prior:board).generate && engine.suggest("What was the hardest part?",prior:board).text == "Answer focus-hard.","after the description: \(engine.suggest("And how would you test that?",prior:board).text)")
        // Also when we were on nothing before. "I saw Shell on your resume" is a start as good as any.
        check(asked(["I saw Shell on your resume."],"What was the hardest part?",after:nil).found.text == "Answer shell-hard." && engine.leadIn(to:"How would you test it?",said:[],after:nil) == nil,"at the beginning")
        // A word that people use every day is a name only where a name can stand.
        let bank = cards + [Card(id:"lens",kind:.technical,question:"What does a lens do?",aliases:[],answer:"It brings light into focus. A shell protects it, and a thesis explains it.",follow:"")]
        let works = Engine(cards:bank,records:records + [fact("thesis","Compiler thesis","Why did you write the thesis?",kind:"behavioral",covers:"why").record,fact("orion","Orion robot","Why did you build Orion?",kind:"behavioral",covers:"why").record])
        for (topic,sentences) in [
            ("Focus app",["Let's go to Focus.","Okay, Focus then.","I have the Focus app open here.","Focus sounds interesting.","So you built the sensor for Focus.","Can we talk about Focus for a moment."]),
            ("Shell internship",["I also saw Shell on your resume.","You were at Shell last summer.","Then the Shell internship.","Let's come back to Shell."]),
            ("Compiler thesis",["I have your thesis here.","You wrote a thesis last year.","Let's talk about the thesis.","I saw a thesis on your resume.","Your compiler thesis, then."]),
            ("Orion robot",["We use an Orion too, a small one.","Orion fell over."]),
            (nil,["We focus on power at this company.","Where is your thesis form?","The camera loses focus after an hour.","It runs in a shell on the tester.","The shell of the phone cracks.","Let's focus on testing.","Somebody left a shell script on the station.","A student of ours wrote a thesis about solder.","The thesis is that boards fail when they are warm.",
                  "You were in a shell script the whole time.","I want to go to focus groups next week."])] as [(String?,[String])] {
            for sentence in sentences { check(works.named(in:sentence) == topic,"\(sentence) names \(topic ?? "nothing"): \(works.named(in:sentence) ?? "nothing")") }
        }
        let essay = Engine(cards:[],records:[fact("essay","Judge paper","Why did you write the paper?",asks:["Tell me about your paper","Tell me about your research","Tell me about your research paper"],kind:"behavioral",covers:"why").record])
        for (sentence,names) in [("It works on paper.",false),("You have a nice idea on paper.",false),("I have your paper here.",true),("The paper, then.",true),("Okay, so that long paper now.",true),("I read the judge.",false),
                                 ("We measure how fast the paper moves.",false),("The research paper was long.",true),("The research was long.",false)] {
            check((essay.named(in:sentence) != nil) == names,"\(sentence) names my paper: \(names)")
        }
        // Not in the middle of code or a design: what they add there belongs to it.
        let code = turn("Write a function that finds the k largest numbers in a list.",focus)
        check(engine.leadIn(to:"How would you test it?",said:["The list can be empty."],after:code) == nil && asked(["Let's go back to Shell."],"What was the hardest part?",after:code).found.text == "Answer shell-hard.","code, and away from it")
        for (start,expected) in [(code,false),(turn("Design a system that collects the logs of ten thousand testers."),false),(focus,true)] {
            for question in ["Where would you start?","Okay. So where would you start?","Where would you start now?","Where would you begin?"] {
                let found = engine.suggest(question,prior:start,contextTerms:start.question,adapting:true)
                check(expected ? question.contains("now") || found.text == "Answer start." : found.generate && found.near.isEmpty && !found.alone(for:question).text.hasPrefix("Answer"),"the first step of \(start.question): \(question) → \(found.alone(for:question).text)")
            }
        }
        check(engine.suggest("What would you do first?",prior:code).near.isEmpty && !engine.suggest("What would you do first?",prior:focus).near.isEmpty,"the first step of the code")
        check(!SpeechRules.switchesTopic("Before we move on, I want to understand one thing.") && SpeechRules.switchesTopic("Okay, let's move on."),"not yet, and now")
        // A task stays a task, whatever is prepared for its last sentence.
        check(asked(["You have two sorted arrays."],"Find the median of both.",after:focus).found.kind == .coding,"a task in two lines")
        for (question,open) in [("What would you check first?",true),("So where would you start?",true),("How would you proceed?",true),("What do you do?",true),("What do you do first?",true),("Who would you ask?",true),("Where do you begin?",true),
                                ("What would you bring?",false),("What would you like?",false),("Where do you live?",false),("What do you study?",false),("How would you test a board?",false),("When can you start?",false),("What would you do in your first week?",false)] {
            check(SpeechRules.openEnded(question) == open,"\(question) names nothing: \(open)")
        }
        // Lines before a question: since the last answered one, whatever I have said in between, and not from long ago.
        var talk = Dialogue()
        let now = Date(), answered = Line(.other,"Tell me about Focus.",time:now.addingTimeInterval(-40)), last = Line(.other,"How would you check it?",time:now)
        for line in [Line(.other,"Nice to meet you.",time:now.addingTimeInterval(-300)),answered,Line(.other,"A board fails.",time:now.addingTimeInterval(-9)),Line(.mine,"Okay, sure.",time:now.addingTimeInterval(-7)),
                     Line(.other,"Only when it is warm.",time:now.addingTimeInterval(-5)),last] { talk.append(line) }
        check(talk.said(before:last.id,answered:[answered.id]) == ["A board fails.","Only when it is warm."],"since the last answer: \(talk.said(before:last.id,answered:[answered.id]))")
        check(talk.said(before:nil,answered:[answered.id]).count == 3 && talk.said(before:last.id,answered:[]) == ["Tell me about Focus.","A board fails.","Only when it is warm."],"the end, and not from minutes ago")
        talk.append(Line(.mine,"Well, the phone listens to the lathe and then it decides.",time:now.addingTimeInterval(1)))
        talk.append(Line(.other,"I see.",time:now.addingTimeInterval(2)))
        check(talk.said(before:nil,answered:[answered.id,last.id]) == ["I see."] && talk.said(before:nil,answered:[answered.id]) == ["A board fails.","Only when it is warm.","How would you check it?","I see."],"my own words end nothing")
        for n in 1...9 { talk.append(Line(.other,"Part \(n).",time:now.addingTimeInterval(3))) }
        check(talk.said(before:nil,answered:[]) == (2...9).map { "Part \($0)." },"eight lines at most")
    }

    /// A long spoken question shares few words with the prepared one.
    /// People call a project by its name, "the Harbor project" or "your robot project", and ask for it in many ways.
    private static func byName(_ cards: [Card],_ check: (Bool,String) -> Void) {
        let records = [fact("harbor","Harbor app","Tell me about Harbor",kind:"behavioral"),fact("harbor-test","Harbor app","How did you test Harbor?",kind:"behavioral",covers:"metric"),fact("harbor-mine","Harbor app","What was your part in Harbor?",kind:"behavioral",covers:"role, team"),
                       fact("orion","Orion robot","Tell me about Orion",asks:["Tell me about your robot project","Tell me about your welding agent project","Tell me about your most recent role"],kind:"behavioral"),
                       fact("orion-hard","Orion robot","What was the hardest part of Orion?",kind:"behavioral",covers:"hardest"),fact("orion-ai","Orion robot","Which model runs in Orion?",covers:"ai"),
                       fact("shell","Shell internship","Tell me about your internship at Shell",kind:"behavioral"),fact("shell-learned","Shell internship","What did you learn at Shell?",kind:"behavioral",covers:"learned"),
                       fact("judge","AI judge paper","Tell me about your paper",asks:["Tell me about your research"],kind:"behavioral"),fact("judge-why","AI judge paper","Why did you write the paper?",kind:"behavioral",covers:"why"),
                       fact("agent","Notes","What is an agent?",kind:"technical")].map(\.record)
        let bank = cards + [Card(id:"shell",kind:.technical,question:"What does a shell do?",aliases:[],answer:"It runs a script on paper.",follow:"")]
        let engine = Engine(cards:bank,records:records)
        for (expected,questions) in [
            ("harbor",["Tell me about your Harbor project.","Can you walk me through the Harbor app?","Give me a quick overview of Harbor.","Could you talk about Harbor?","Please describe your Harbor project.","What is Harbor about?","What was the Harbor project about?","What does Harbor do?",
                       "I'd love to hear about the Harbor project.","Let's talk about your Harbor app."]),
            ("orion",["Can you describe the robot project?","Give me an overview of your robot project.","What was your welding agent project about?","Tell me a bit about the Orion robot."]),
            ("shell",["Tell me about the Shell internship.","Walk me through your time at Shell.","What was your internship at Shell like?","Can you describe your work at Shell?"]),
            ("judge",["Walk me through your paper.","Give me an overview of the paper you wrote.","What is your paper about?","Explain your research."]),
            // One side of it.
            ("harbor-test",["Tell me about the tests in Harbor.","How did you test the Harbor project?","How did you test your Harbor app?","How do you know Harbor works?","I'd like to understand how you tested Harbor."]),
            ("harbor-mine",["What was your role in the Harbor project?","How many people worked on Harbor?","Were you alone on the Harbor project?"]),
            ("orion-hard",["What was the hardest part of your robot project?","What was the biggest challenge in Orion?"]),("orion-ai",["Did you use AI for Orion?"]),
            ("shell-learned",["What did you learn from your internship at Shell?","What did you learn in the Shell internship?"]),("judge-why",["Why did you write your paper?"]),
            // An ordinary word stays one, and so does a question about more than the project as a whole.
            ("agent",["What is an agent?","Tell me about agents."]),
            ("",["What is a harbor?","Explain the shell.","Tell me about the project.","Tell me about the robots in your paper.","What was your role in your paper?","What is a robot project?","How did you test the search in Harbor?","What was your main shell?",
                 "How good is shell?","What was the hardest part of a shell?","What are the problems with AI judges?","Why did you build the judge?"])] {
            for question in questions {
                let found = engine.suggest(question)
                check(expected.isEmpty ? !found.text.hasPrefix("Answer") : found.text == "Answer \(expected).","\(question) → \(found.text)")
            }
        }
        // What is on screen already is no answer to the next question, and another project is.
        let harbor = Turn(question:"Tell me about Harbor.",suggestion:engine.suggest("Tell me about Harbor."))
        for (question,expected) in [("Can you tell me more about the Harbor project?",""),("What was the hardest part of Orion?","orion-hard"),("Walk me through your robot project.","orion"),("How did you test the Harbor app?","harbor-test")] {
            let found = engine.suggest(question,prior:harbor)
            check(expected.isEmpty ? !found.text.hasPrefix("Answer") : found.text == "Answer \(expected).","after Harbor: \(question) → \(found.text)")
        }
        for (part,question) in [("how you tested it","how did you test it"),("what you learned from it","what did you learn from it"),("why you built it","why did you build it"),("why you want to work here","why do you want to work here"),("how you did it","how did you do it"),("the tests you wrote","the tests you wrote")] {
            check(SpeechRules.direct(part) == question,"\(part) asks: \(SpeechRules.direct(part))")
        }
    }
    /// "I'd love to hear about your thesis" asks for it as much as "Tell me about your thesis" does.
    private static func invitations(_ cards: [Card],_ check: (Bool,String) -> Void) {
        for (asked,sentences) in [
            ("introduce yourself",["Please go ahead and introduce yourself.","Let's start with a quick introduction.","First, a short introduction from you.","Maybe a quick intro first.","I'd like you to start with a brief introduction.","You can start by introducing yourself.",
                                   "I'll let you introduce yourself.","Let's do a quick round of introductions.","It would be great if you could introduce yourself.","Let me start by asking you to introduce yourself."]),
            ("introduce yourself",["So maybe we start with a short introduction.","I'd like you to start by introducing yourself.","How about you start with an introduction.","Why don't you start with a quick introduction."]),
            ("tell me about yourself",["I'd love to hear a bit about you.","I'd like to get to know you a little.","Let's start with you.","Go ahead and tell us who you are.","We'd like to learn more about you."]),
            ("tell me about your background",["I'd like to start with your background.","Let's begin with your background, please.","You could start with your background."]),
            ("tell me about your thesis",["I'd love to hear about your thesis.","Let's talk about your thesis.","Can we talk about your thesis?","Next up is your thesis.","Next, your thesis.","I'm really curious about your thesis.","Let's spend a few minutes on your thesis.","Now let's move on to your thesis.",
                                          "I have a few questions about your thesis.","That brings me to your thesis.","I'd be interested in hearing more about your thesis."]),
            ("why did you choose it",["I'd like to know why did you choose it."]),
            ("why do you want to work here",["I'd like to know why you want to work here.","I'm curious why you want to work here.","We'd love to understand why you want to work here."]),
            ("how did you test it",["I'd like to understand how you tested it.","I'm interested in how you tested it.","Let's talk about how you tested it."]),
            ("tell me about a time you failed",["I'd love to hear about a time you failed.","I want to hear about a time you failed."]),
            ("tell me about a project that did not work",["I'd like to hear about a project that did not work."]),
            ("tell me about a project you are proud of",["Pick a project and tell me about it.","Choose any project you like.","Let's talk about a project you're proud of."]),
            ("do you have any questions for me",["I'd like to leave some time for your questions.","Now it's your turn to ask me questions.","Let's take your questions now.","I'm happy to take any questions you have."])] {
            for sentence in sentences { check(SpeechRules.invitation(sentence) == asked && SpeechRules.addressed(sentence),"\(sentence) asks: \(SpeechRules.invitation(sentence) ?? "nothing")") }
        }
        // About them, about how the talk goes on, about how to answer, or not yet.
        for sentence in ["Let's talk about our product.","I'd like to tell you about the team.","Let me tell you about our team first.","We can talk about your thesis in a minute.","Let's not talk about your thesis.","We'll have time for your questions at the end.",
                         "Thanks for your questions.","Feel free to talk me through your thinking.","Feel free to share your screen.","You can explain it in your own words.","You could pick a recent one.","I'd like to go back to the numbers.","Let's start with something easy.",
                         "We'll leave some time for your questions.","We'll get to your thesis after that.","We'll start with introductions, then a coding exercise, and we'll leave time for your questions.","I'll have some time for your questions, too.",
                         "I'd like to hear about a project that we canceled.","Let's have a look at that.","I'd like to talk about your","Let me check your video.","I'd like to see what you said.","Let's do that later."] {
            check(SpeechRules.invitation(sentence) == nil && !SpeechRules.addressed(sentence),"\(sentence) asks for nothing: \(SpeechRules.invitation(sentence) ?? "nothing")")
        }
        // To talk to me, about the call or the hiring process, for another day, and with a verb of its own: ordinary talk that has "you" or "your" in it.
        for sentence in ["I'm excited to talk to you today.","I'd like to talk with you about the role.","Let me get back to you on that.","I'd love to hear from you next week.","I'd like to go through the code with you.","I'd like to hear back from you by Friday.","Let me come back to you with an answer.",
                         "And your recruiter will send you the details tomorrow.","Now your screen should show a link.","And your English is great, by the way.","And your code works, that's what counts.","Now your part is done.","And your background fits the team well.","Next your recruiter calls you.",
                         "There's your answer.","And your work at Shell sounds fun.","Next is your interview with Dana.","That brings me to your colleague Sam.","Let's start with your calendar for next week.","Let's talk about your offer.","Let's go with your first idea.","Let's get you some water.","Let's move you to the next round.",
                         "Let me start your timer.","Let me look at your resume.","Let me know if you need a break.","We can start whenever you're ready.","We should talk about your start date with the recruiter.","We'll get to your projects at the end.","We can talk about your thesis next week.","We'll talk about your thesis after this.",
                         "Let's discuss your start date once we've decided.","Then we'll talk about your projects.","First we'll talk about your thesis and then do some coding.","Let's talk about your thesis some other time.","I want you to be comfortable.","I would love for you to meet the team.","Tell me when you have to go.","Tell me to stop if I'm too fast.",
                         "How about we take a short break.","Let's talk about the agenda I sent you.","Let's talk about the team you would join."] {
            check(SpeechRules.invitation(sentence) == nil && !SpeechRules.addressed(sentence),"\(sentence) asks for nothing: \(SpeechRules.invitation(sentence) ?? "nothing")")
        }
        for (sentence,asked) in [("I'd like to talk to you about your thesis.","tell me about your thesis"),("I'd love to hear from you how you tested it.","how did you test it"),("I want to go through your resume with you.","tell me about your resume"),("Let's start with you.","tell me about yourself"),
                                 ("And your internship at Harbor.","tell me about your internship at harbor"),("And your biggest weakness.","tell me about your biggest weakness"),("Now your experience with databases.","tell me about your experience with databases"),("And then your thesis.","tell me about your thesis"),
                                 ("Next is your internship.","tell me about your internship"),("Let's talk about the work you did at Harbor.","tell me about the work you did at harbor"),("Let's talk about your calendar app.","tell me about your calendar app"),("I'd like to get to know you better.","tell me about yourself"),
                                 ("Maybe we can start with you telling me about yourself.","tell me about yourself"),("Let's start with your questions.","do you have any questions for me"),("Fire away with any questions.","do you have any questions for me"),
                                 // Time words belong to what I did as well.
                                 ("I'm curious what you would do differently next time.","what would you do differently next time"),("I'd love to hear how it turned out at the end.","how did it turn out at the end"),("I'd like to know how you found the bug and then fixed it.","how did you find the bug and then fixed it")] {
            check(SpeechRules.invitation(sentence) == asked && SpeechRules.addressed(sentence),"\(sentence) asks: \(SpeechRules.invitation(sentence) ?? "nothing")")
        }
        // They want to hear from me, or they only mention what I think or that somebody may have questions.
        for sentence in ["Your thoughts.","Any thoughts.","Any questions for me.","Any questions so far.","Over to you.","The floor is yours.","You're up next.","Anything to add.","I'd like your opinion on this design.","Give me your thoughts on AI tools.","Share your thoughts on code review.","I'd love to hear your thoughts on that.",
                         "I'd love to hear from you on that.","That's great, and I'm curious how you tested it.","That's impressive, your thoughts on the cost.","We'd value your input on this.","Would love your input on this.","Let's hear from you."] { check(SpeechRules.addressed(sentence),"\(sentence) is for me") }
        for sentence in ["We really value your opinion here.","Your perspective on that is refreshing.","Your thoughts on this were clear.","Your input matters a lot in a small team.","If there are any questions, just stop me.","Stop me if you have any questions.","I don't have any questions on that.","There weren't any suggestions from the vendor.",
                         "You're up early today.","You're up against a few strong candidates.","We'll hear from you soon, I hope.","I like your take on testing.","Love your idea about the rack.","Thanks, that was your take on it.","I would share your opinion on that.","We hand it over to you on day one.","I'm not curious how you sort things, I'm curious about people."] {
            check(!SpeechRules.addressed(sentence),"\(sentence) asks for nothing")
        }
        // It ends with "you" or "for" and is whole.
        for (phrase,open) in [("I want to know what motivates you.",false),("Tell me what you're looking for.",false),("Tell me a bit more about you.",false),("Can you tell me about your",true),("I'd like to hear about your",true),("So this is for",true)] {
            check(SpeechRules.unfinished(phrase) == open,"\(phrase) breaks off: \(open)")
        }
        // To hand over is to ask for my introduction, but only before anything else was asked.
        for sentence in ["Over to you.","Please go ahead.","The floor is yours.","Your turn.","I'll hand it over to you."] { check(SpeechRules.handsOver(sentence),sentence) }
        for sentence in ["Please go ahead and share your screen.","I'll hand it over to my colleague.","Let's go ahead with the next question."] { check(!SpeechRules.handsOver(sentence),sentence) }
        let records = [fact("intro","Me","Introduce yourself",asks:["Tell me about yourself"],kind:"behavioral"),fact("orion","Orion robot","Tell me about Orion",asks:["Tell me about your robot project","Tell me about your internship"],kind:"behavioral"),
                       fact("orion-hard","Orion robot","What was the hardest part of Orion?",kind:"behavioral",covers:"hardest"),fact("harbor","Harbor","Tell me about Harbor",asks:["Tell me about your internship at Harbor"],kind:"behavioral"),
                       fact("harbor-hard","Harbor","What was the hardest part at Harbor?",kind:"behavioral",covers:"hardest"),fact("join","Me","Why do you want to work here?",kind:"behavioral")].map(\.record)
        let engine = Engine(cards:cards,records:records)
        func turn(_ question:String,_ prior:Turn? = nil) -> Turn {
            var turn = Turn(question:question,suggestion:engine.suggest(question,prior:prior))
            turn.place(after:prior,in:engine)
            return turn
        }
        for (said,expected) in [("Over to you.","intro"),("Let's start with a quick introduction.","intro"),("I'd love to hear a bit about you.","intro"),("Let's talk about Harbor.","harbor"),("I'd like to hear about your robot project.","orion"),
                                ("I'd like to know why you want to work here.","join"),("Let's talk about Harbor. Take your time.","harbor"),("Can we talk about Orion?","orion")] {
            check(engine.suggest(said).text == "Answer \(expected).","\(said) → \(engine.suggest(said).text)")
        }
        let orion = turn("Tell me about Orion"), code = turn("Write a function that finds the k largest numbers in a list.",orion)
        for (said,prior,asked) in [("Over to you.",orion,nil),("Let's talk about our product.",nil,nil),("Let's talk about our harbor.",orion,nil),("Let's talk about Harbor. What was the hardest part?",orion,nil),("I'd like to understand your approach.",code,nil),
                                   ("I'd like to understand your approach.",orion,"tell me about your approach"),("Let's talk about Harbor.",code,"tell me about harbor"),("Let's take your questions now.",code,"do you have any questions for me"),
                                   ("Let's go back to your project.",orion,nil),("I'd love to hear more about your work.",orion,nil),("I'd love to hear more about Harbor.",orion,"tell me about harbor")] as [(String,Turn?,String?)] {
            check(engine.invited(said,after:prior) == asked,"\(said) after \(prior?.question ?? "nothing"): \(engine.invited(said,after:prior) ?? "nothing")")
        }
        // "Your robot project" is the work that I tell when somebody asks about it. "Your internship" is the one we are on.
        let harbor = turn("Tell me about Harbor",orion)
        for (said,prior,expected) in [("I saw your robot project on your resume.",harbor,"orion-hard"),("Your internship sounds interesting.",harbor,"harbor-hard"),("Your internship sounds interesting.",orion,"orion-hard"),("I like your project.",harbor,"harbor-hard"),
                                      ("I saw Harbor on your resume.",orion,"harbor-hard")] {
            let found = engine.leadIn(to:"What was the hardest part?",said:[said],after:prior).map { engine.suggest(after:$0) } ?? engine.suggest("What was the hardest part?",prior:prior)
            check(found.text == "Answer \(expected).","\(said) after \(prior.about ?? "nothing") → \(found.text)")
        }
        // Two of my answers in one go, even when the second one was on screen before. An invitation keeps its meaning when something follows it.
        for (said,prior,expected) in [("I'd love to hear about your robot project. And then tell me about Harbor.",harbor,"Answer orion.\n\nAnswer harbor."),("Tell me about Orion. And what was the hardest part?",harbor,"Answer orion.\n\nAnswer orion-hard."),
                                      ("Please go ahead. We have about thirty minutes.",nil,"Answer intro.")] as [(String,Turn?,String)] {
            check(engine.suggest(said,prior:prior).text == expected,"\(said) → \(engine.suggest(said,prior:prior).text)")
        }
        for (question,expected) in [("Tell me about your experience with Docker.","docker"),("Tell us a bit about your experience using Docker.","docker"),("Tell me about your experience with the Docker team.",nil)] as [(String,String?)] {
            let skilled = Engine(cards:cards,records:records + [fact("docker","Me","Have you used Docker?",kind:"behavioral").record])
            check(expected.map { skilled.suggest(question).text == "Answer \($0)." } ?? !skilled.suggest(question).text.hasPrefix("Answer"),"\(question) → \(skilled.suggest(question).text)")
        }
    }
    private static func closest(_ cards: [Card],_ check: (Bool,String) -> Void) {
        // The words of a set come in another order at every start, and the sum of their weights has to stay the same.
        let weights = (1...300).map { (1 / Double($0)).stepped }
        check(weights.reduce(0,+) == weights.reversed().reduce(0,+),"the same sum in any order")
        let engine = Engine(cards:cards,records:full.map(\.record))
        func id(_ record: Record?) -> String { full.first { $0.record.id == record?.id }?.id ?? "-" }
        let tomato = "Say it has to pick up a tomato. How does the gripper know when to stop squeezing, so that it doesn't end up crushing it?"
        for (question,first,label) in [
            (tomato,"grip","相近原稿 · 请核对条件"),("If the ferry is out at sea without any signal, what happens to the map tiles?","tiles","相近原稿 · 请核对条件"),
            ("Who was the sponsor, and how much did the parts of Orion cost you?","","知识卡原文"),("How do you keep bread fresh for a week?","","通用思路 · 请核对"),("What would you like to have for lunch tomorrow?","","通用思路 · 请核对")] {
            let found = engine.suggest(question), said = found.alone(for:question)
            check(found.generate && said.label == label && !said.generate && !said.text.isEmpty,"\(question) → \(said.label): \(said.text)")
            if !first.isEmpty { check(id(found.near.first) == first && found.clear && said.text == found.near[0].body && said.near.count == found.near.count,"\(question) → \(id(found.near.first))") }
        }
        let paid = engine.suggest("Who was the sponsor, and how much did the parts of Orion cost you?")
        check(id(paid.card) == "orion-cost" && paid.alone(for:"").text.contains("240 dollars") && paid.alone(for:"").hits.first?.record.id == paid.card?.id,"a knowledge card about exactly that: \(id(paid.card))")
        check(engine.suggest("How often do you go rowing with the rowing coach?").card == nil,"background is no work of mine")
        // The list is a guess, the closest one first, and never longer than the model needs.
        let many = Engine(cards:[],records:(1...20).map { fact("n\($0)","Garden","How do you water plant number \($0)?").record })
        check(many.suggest("Which plant in the garden gets the most water in a dry summer?").near.count == 8,"the eight closest ones")
        // What the question names goes before what it only has in common.
        check(id(engine.suggest("When you look back at Harbor, which part of the work was the hardest for you, and why?").near.first) == "harbor-hard" &&
              id(engine.suggest("When you look back at Orion, which part of the work was the hardest for you, and why?").near.first) == "orion-hard","the project that was named")
        // "It" is the project we are on.
        for (start,expected) in [("Which motors does Orion use?","orion-hard"),("How does Harbor store map tiles?","harbor-hard")] {
            var prior = Turn(question:start,suggestion:engine.suggest(start))
            prior.place(after:nil,in:engine)
            let found = engine.suggest("Which part of it gave you the most trouble, I mean what was hardest to get right?",prior:prior,contextTerms:start,adapting:true)
            check(id(found.near.first) == expected,"\"it\" after \(start) → \(id(found.near.first))")
        }
        // After an answer about one project, a short remark does not mean another one, unless it names it or says enough by itself.
        for (start,question,expected) in [
            ("How does Harbor store map tiles?","What about the cost?","-"),("How does Harbor store map tiles?","What did that cost, and who was the sponsor?","-"),("Which motors does Orion use?","What about the cost?","orion-cost"),
            ("How does Harbor store map tiles?","Who was the sponsor of Orion?","orion-cost"),("How does Harbor store map tiles?","What did the parts cost, and who was the sponsor?","orion-cost")] {
            var prior = Turn(question:start,suggestion:engine.suggest(start))
            prior.place(after:nil,in:engine)
            let found = engine.suggest(question,prior:prior,contextTerms:start,adapting:true)
            check(id(found.card) == expected && found.alone(for:question).label == (expected == "-" ? "通用思路 · 请核对" : "知识卡原文"),"\(question) after \(start) → \(id(found.card))")
        }
        // "Hardest" alone says little, and "which model" means the model of the project we are on.
        let modelled = Engine(cards:cards,records:(full + [card("harbor-model","Harbor map","The model in Harbor","model, weather","A small weather model runs on the phone.")]).map(\.record))
        for (start,question,clear,note) in [("How does Harbor store map tiles?","Why was that the hardest part?",false,"-"),("Which motors does Orion use?","Which model did you use?",false,"-"),("How does Harbor store map tiles?","Which model did you use?",false,"The model in Harbor")] {
            var prior = Turn(question:start,suggestion:modelled.suggest(start))
            prior.place(after:nil,in:modelled)
            let found = modelled.suggest(question,prior:prior,contextTerms:start,adapting:true)
            check(found.clear == clear && found.card?.title ?? "-" == note,"\(question) after \(start) → \(found.clear), \(found.card?.title ?? "-")")
        }
        // I have to look at whatever is only close before I say it. A general approach needs no such mark, and neither does my own answer.
        check([tomato,"Who was the sponsor, and how much did the parts of Orion cost you?"].allSatisfy { engine.suggest($0).alone(for:$0).guess } && !engine.suggest("How do you keep bread fresh for a week?").alone(for:"").guess &&
              !engine.suggest("What was the hardest part of Orion?").alone(for:"").guess,"marked as a guess")
        // The opposite of what they ask never stands in, and a small word in common is not enough.
        let me = Engine(cards:[],records:[fact("proud","Orion robot","Tell me about a project you are proud of",kind:"behavioral"),fact("hire","Me","Why should we hire you?",kind:"behavioral"),fact("old","Harbor map","What did you do with the old maps?",kind:"behavioral"),
                                          card("oldmaps","Harbor map","The old maps","old, paper","I kept the old maps in a box.")].map(\.record))
        for question in ["Tell me about a project you're not proud of.","Why should we not hire you?","Why shouldn't we hire you?","How old are you?","How old is it?"] {
            let found = me.suggest(question), said = found.alone(for:question)
            check(found.generate && !said.guess && said.label == "通用思路 · 请核对","\(question) → \(said.label): \(said.text)")
        }
        check(me.suggest("How old are you?").alone(for:"How old are you?").text.hasPrefix("I’d rather keep that private") && me.suggest("Why should we hire you?").text == "Answer hire.","what is nobody's business")
        // In a long question a "not" may belong to anything.
        let careful = "Say you are not allowed to touch the tomato twice. How does the gripper know when to stop squeezing it?"
        check(engine.suggest(careful).alone(for:careful).text == engine.suggest(tomato).alone(for:tomato).text,"a \"not\" somewhere before the question")
        // Of two questions in one breath, the answer to one of them may stand in. Code does not, unless they want code.
        let bankOnly = Engine(cards:cards,records:[]), rest = cards.first { $0.question == "What is a REST API?" }!
        for (question,used,text) in [
            ("What is a REST API, and how would you explain it to your grandmother?",bankOnly,rest.answer),("How does Orion shake hands, and which motors does Orion use?",engine,"Orion uses small stepper motors"),
            ("Which motors does Orion use, and how often did you replace one of them?",engine,"Orion uses small stepper motors")] {
            let found = used.suggest(question), said = found.alone(for:question)
            check(found.generate && said.guess && said.text.hasPrefix(text),"\(question) → \(said.label): \(said.text)")
        }
        // The last one that I have an answer to goes first. A part that is only close, that needs what was said before or that has no real answer does not count.
        let soup = "What is your favourite soup?", asks = Engine(cards:cards,records:full.map(\.record) + [fact("search","Shop","How does the search work?").record])
        for (question,said) in [
            ("Which motors does Orion use? \(soup) How does Harbor sync changes?","Every change gets a number"),("How does Harbor sync changes? \(soup) Which motors does Orion use?","Orion uses small stepper motors"),
            ("Which motors does Orion use in space? \(soup)",""),("We run a large shop with many customers. How does the search work? \(soup)",""),("Tell me about a time you disagreed with a teammate. \(soup)",""),
            ("What is a database index? Write a function that merges two dictionaries, and keep the larger value.",""),("What is a hash table? Write a function that merges two dictionaries, and keep the larger value.",""),
            ("Write a function that splits a list into batches. \(soup)","I take a slice of the list")] {
            let part = asks.suggest(question).part?.text
            check(said.isEmpty ? part == nil : part?.hasPrefix(said) == true,"\(question) → \(part ?? "nothing")")
        }
        let packed = "Write a function that splits a list into batches, and which motors does Orion use?"
        check(engine.suggest(packed).kind != .coding || engine.suggest(packed).alone(for:packed).text.contains("```"),"code for a question about code: \(engine.suggest(packed).alone(for:packed).text)")
        // What stands in while the model writes: a prepared answer, a knowledge card, or neither of them.
        let close = "相近原稿 · 请核对条件", note = "知识卡原文", none = "通用思路 · 请核对"
        for (question,label,said) in [
            // Two answers about Harbor come equally close, and nothing else does.
            ("What does the phone do with the map when there is a change on the server and no signal?",close,"applies them in that order"),
            // Only a little ahead, but the question says "robot".
            ("What was hardest about the motor and the wrist in that robot arm of yours?",close,"The hardest part was the wrist"),
            // The card says more about money than the answer about motors.
            ("What budget did you have, and what was the price of the motors?",note,"240 dollars"),
            // Hardly ahead of the other card, but the closest answers are about the same robot.
            ("Who paid for the parts?",note,"240 dollars"),
            // They want code and not how my app does it.
            ("Write a function that stores map tiles on the phone, so the map still works on a ferry without a signal.",none,"")] {
            let found = engine.suggest(question).alone(for:question)
            check(found.label == label && (said.isEmpty || found.text.contains(said)),"\(question) → \(found.label): \(found.text)")
        }
        // A small word in common is not enough, and neither is a small lead.
        let shopping = Engine(cards:[],records:[fact("how","Shop","How do you test the scanner?"),fact("why","Shop","Why do you test the scanner?")].map(\.record)), visit = "Somebody brings a scanner to the shop. How would you go about the test?"
        check(!shopping.suggest(visit).clear,"two answers about the same test: \(shopping.suggest(visit).alone(for:visit).text)")
        let costs = Engine(cards:[],records:[fact("cost","Shop","What does the scanner cost?"),fact("lens","Shop","How do you clean the lens of a scanner in the shop?"),fact("in","Shop","What is in the shop?"),fact("runs","Shop","Who runs the shop?")].map(\.record))
        check(!costs.suggest("What does the lens of a scanner in the shop cost?").ownDraft,"a little of both: \(costs.suggest("What does the lens of a scanner in the shop cost?").hits.map(\.record.title))")
        // One more word changes little, but I should look at it first. Without any lead, there is the draft.
        let day = Engine(cards:[],records:[fact("day","Me","How do you start your day?").record]), usual = "How do you start your day usually?"
        check(!day.suggest(usual).clear && day.suggest(usual).ownDraft && day.suggest(usual).alone(for:usual).guess && day.suggest(usual).alone(for:usual).text == "Answer day.","a draft that may stand in")
        check(Engine(cards:[],records:[fact("docker","Skills","Have you used Docker?").record]).suggest("What about your Docker?").ownDraft,"nearly how good I am at it")
        // A question about something private is answered from its own card, and nothing else stands in for it.
        let secret = Fact.parse("---\nid: knee\ngroup: P\ntopic: Health\nprivate: true\nmy_role: built\nkeywords: [knee surgery]\nstatus: active\nchecked: 2026-12-01\nsources: [x]\n---\n# The knee\n- Fact: It healed.",file:"a.md")!
        let bend = fact("bend","Orion robot","How does the knee of Orion bend?").record, quiet = Engine(cards:[],records:[secret.record,bend]), knee = "How did your knee surgery go?"
        check(quiet.suggest(knee).hits.first?.record.card?.secret == true && quiet.suggest(knee).near.isEmpty && !Engine(cards:[],records:[bend]).suggest(knee).near.isEmpty,"nothing beside the private card: \(quiet.suggest(knee).near.map(\.title))")
        // The model is told what the private card is for, also when it stands among the other notes.
        let beside = LocalModel.notes(quiet.suggest(knee))
        check(beside.contains(KnowledgeBase.privately + " | The knee") && !beside.contains("Checked fact card | The knee") && LocalModel.notes(Suggestion(kind:.technical,text:"",label:"",hits:[Hit(record:card("c","Garden","Plant","water","It gets water.").record,excerpt:"",score:1)])).hasPrefix("Checked fact card | Plant"),"a private note: \(beside.prefix(200))")
        // A request without the whole library takes the closest answers and cards, those that are named first, none twice and nothing private.
        let plants = (1...60).flatMap { [fact("p\($0)","Garden","How do you water plant number \($0)?").record,card("c\($0)","Garden","Plant number \($0)","water","Plant \($0) gets water on Mondays.").record] }
        let garden = Engine(cards:[],records:plants + [secret.record] + full.map(\.record)), named = [plants[100],plants[102]]
        let notes = garden.closest(to:"Which plant in the garden needs the most water, now that your knee surgery is over?",near:named)
        check(Array(notes.prefix(2)) == named && Set(notes.map(\.id)).count == notes.count && (24...26).contains(notes.filter { $0.type == .pair }.count) && notes.filter { $0.type != .pair }.count == 12,"the closest notes: \(notes.count)")
        check(!notes.contains { $0.card?.secret == true },"no private card among the closest")
        // "And is it safe?" shares no word with any of them, so what the last answer was about comes along.
        var motors = Turn(question:"Which motors does Orion use?",suggestion:garden.suggest("Which motors does Orion use?"))
        motors.place(after:nil,in:garden)
        check(garden.closest(to:"And is it safe?",after:motors).contains { $0.card?.id == "orion-cost" } && !garden.closest(to:"And is it safe?").contains { $0.card?.id == "orion-cost" },"the cards of the last answer")
        // The gripper is Orion's, and they ask about Harbor.
        let two = Engine(cards:[],records:[fact("grip","Orion robot","How does the Orion gripper work?").record,fact("tiles","Harbor map","How does Harbor store map tiles?").record]), other = "How does the gripper of Harbor work?"
        check(two.suggest(other).alone(for:other).label == none,"the gripper of the other project: \(two.suggest(other).alone(for:other).text)")
        // Three answers have more to do with the name of a boat than the only one that is asked in nearly the same words.
        let boats = (1...3).map { fact("boat\($0)","Boat","Who painted the name on blue boat \($0)?",asks:["Which colour has the name on the wooden side of boat \($0)?","How large are the letters of the name on the back of boat \($0)?"]).record }
        check(!Engine(cards:[],records:[fact("cat","Me","What is the name of your cat?").record] + boats).suggest("What was the name?").ownDraft && Engine(cards:[],records:[fact("cat","Me","What is the name of your cat?").record]).suggest("What was the name?").ownDraft,"a draft among the closest three")
        // One word that several cards share points at none of them.
        let crowd = Engine(cards:[],records:(1...3).map { card("c\($0)","Harbor map","Part \($0) of Harbor","users","Forty sailors use part \($0).").record })
        check(crowd.suggest("Tell me about a time when a user was unhappy with your work.").text == Engine.example,"no story for a single word")
        // Two cards that are about equally close say nothing. One that only has a word of the question in its title does not either.
        let oven = card("oven","Bakery","The oven","mistake, bread","I baked bread for a school party.").record, worst = "Tell me about the worst mistake you made at work."
        let lamps = Engine(cards:[],records:[oven,card("lamp","Theatre","The stage lamp","light, stage","The worst lamp, the worst light.").record])
        check(!lamps.suggest(worst).alone(for:worst).text.contains("baked bread") && Engine(cards:[],records:[oven]).suggest(worst).alone(for:worst).text.contains("baked bread"),"a story that is not the closest card: \(lamps.suggest(worst).alone(for:worst).text)")
        // A story in my own words does the same, and it is marked as well.
        let party = Record(type:.story,title:"The worst mistake at work",body:"I baked bread for a school party and forgot the salt."), told = Engine(cards:[],records:[party]).suggest(worst)
        check(told.text == Engine.example && told.generate && told.alone(for:worst).text.contains("forgot the salt") && told.alone(for:worst).guess && told.alone(for:worst).label == "个人资料原文","my own story stands in: \(told.text) \(told.alone(for:worst).text)")
        // They want code, so the prepared code goes before the answer that has the same words.
        let words = Engine(cards:[],records:[fact("count","Coding","Write a function that counts words","```python\nlen(text.split())\n```",kind:"coding").record,fact("text","Text","How do you count the words of a text?").record])
        check(words.suggest("Implement the count of words.").near.map(\.kind).first == .coding,"code first: \(words.suggest("Implement the count of words.").near.map(\.title))")
        // The answer with the number they name goes first. "It" is no scanner when we talk about something else.
        let counts = Engine(cards:[],records:[fact("belt","Shop","How did you count the boxes on the belt?","I counted 12 of them by hand.").record,fact("shelf","Shop","How did you count the boxes on the shelf?","I counted 30 of them by hand.").record])
        check(["12","30"].allSatisfy { counts.suggest("How did you count the \($0) boxes?").alone(for:"").text.contains($0) },"the number they name")
        let shelf = Engine(cards:[],records:[fact("clean","Shop","How do you clean the scanner?").record,fact("read","Shop","How does the scanner read labels?").record,fact("move","Orion robot","How does Orion move?").record])
        for (start,expected) in [("How does the scanner read labels?",true),("How does Orion move?",false)] {
            var prior = Turn(question:start,suggestion:shelf.suggest(start))
            prior.place(after:nil,in:shelf)
            check((shelf.suggest("How do you clean it?",prior:prior,contextTerms:start,adapting:true).alone(for:"").text == "Answer clean.") == expected,"\"it\" after \(start)")
        }
        // A remark about the code on screen is about that code.
        let task = "Write a function that finds the k largest numbers in a list.", list = Turn(question:task,suggestion:engine.suggest(task))
        for question in ["What about a batch?","What about an index?"] {
            let found = engine.suggest(question,prior:list,contextTerms:task,adapting:true)
            check(found.near.isEmpty && found.alone(for:question).label == none,"\(question) after code → \(found.alone(for:question).text)")
        }
        // The text on screen is no answer to the next question, and code only answers a question about code.
        let shop = Engine(cards:[],records:full.map(\.record) + [fact("crates","Shop","How do you pack a list of parts for the shop?").record])
        let shown = Turn(question:"How does the Orion gripper avoid crushing things?",suggestion:engine.suggest("How does the Orion gripper avoid crushing things?"))
        check(!engine.suggest(tomato,prior:shown).near.contains { id($0) == "grip" },"not the same text twice")
        check(id(engine.suggest("Can you write a small function which takes a list and gives it back in batches of ten?").near.first) == "batch" &&
              shop.suggest("How big should the batches be when you split a list of parts for the shop?").near.first?.title == "How do you pack a list of parts for the shop?","code for a question about code")
        // In the last sentence stands the question. What comes before only leads up to it.
        check(id(engine.suggest("I read that Harbor keeps map tiles on the phone. How does it sync changes with the server?").near.first) == "harbor-sync","the last sentence")
        // The model gets the closest one, also when it cannot see the whole library.
        check(LocalModel.notes(engine.suggest(tomato)).contains("A pressure sensor sits in every finger") && !LocalModel.notes(engine.suggest("How do you keep bread fresh for a week?")).contains("pressure sensor"),"notes for the model")
        // Asked for code, a story is no help.
        check(engine.suggest("Write a function that adds up what the parts of Orion cost.").alone(for:"").label == "通用思路 · 请核对","no knowledge card in place of code")
        // With a handful of cards and no prepared answers, the topic itself is the name.
        let few = Engine(cards:cards,records:full.filter { !$0.isAnswer }.map(\.record))
        check(few.suggest("What did you learn from Orion?").alone(for:"").text.contains("240 dollars") && few.suggest("What did you learn at the bakery school?").alone(for:"").label == "通用思路 · 请核对","cards alone")
        // A tool that no answer and no card mentions. Whatever is not a name may still be something I know.
        for (question,named) in [("Have you used Kafka?","Kafka"),("So Alex, how good is your C++?","C++"),("Any experience with Google Cloud?","Google Cloud"),("Do you know Harbor or Kubernetes?","Kubernetes"),("Have you ever worked with Node.js, Alex?","Node.js"),
                                 ("Have you used Harbor?",""),("Are you comfortable with ambiguity?",""),("Would you move Harbor to Kafka?",""),("Alex, do you know how to solder?","")] {
            let found = engine.suggest(question)
            check(found.unfamiliar ?? "" == named,"\(question) names \(found.unfamiliar ?? "nothing new")")
            // What I know about the other one says more.
            if !named.isEmpty, !question.contains("Harbor") { check(found.alone(for:question).text.hasPrefix("I haven’t worked with \(named) much"),"\(question) → \(found.alone(for:question).text)") }
        }
        // Any answer or card of mine that mentions it is enough.
        let tools = Engine(cards:[],records:[fact("draw","Map app","How does the map app draw tiles?","The app is written in Kotlin.").record,card("wires","Orion robot","The wiring of Orion","wires","An Arduino reads the sensor.").record])
        for (question,named) in [("Have you used Kotlin?",""),("Have you used Arduino?",""),("Have you used Rust?","Rust")] { check(tools.suggest(question).unfamiliar ?? "" == named,"\(question) names \(tools.suggest(question).unfamiliar ?? "nothing new")") }
        check(engine.suggest("Are you comfortable with ambiguity?").alone(for:"Are you comfortable with ambiguity?").text.hasPrefix("I’d rather give you an honest picture") && Engine.approach(.coding,"Do you know a faster way?").hasPrefix("I’d start with"),"neither yes nor no")
        // Which project a question is about.
        for (question,expected) in [("What did Orion cost?","Orion robot"),("What did Harbor and Orion have in common?",""),("Why do birds sing?",""),("How does the gripper know when to stop squeezing a tomato, and which motors close it?","")] {
            check(engine.work(in:question,near:[]) ?? "" == expected,"\(question) is about \(engine.work(in:question,near:[]) ?? "nothing")")
        }
        let orion = full.prefix(3).map(\.record), mixed = [full[0],full[1],full[3]].map(\.record)
        check(engine.work(in:"How does the gripper close?",near:orion) == "Orion robot" && engine.work(in:"How does the gripper close?",near:mixed) == nil &&
              engine.work(in:"How does the gripper close?",near:Array(orion.prefix(2))) == nil && engine.work(in:"What is that?",near:[full[6],full[6],full[6]].map(\.record)) == nil,"the closest three agree on a project")
    }

    /// What people say around a question.
    /// "What is overfitting in machine learning?" asks for overfitting, as long as the answer is about machine learning.
    private static func fields(_ cards: [Card],_ check: (Bool,String) -> Void) {
        for (question,bare,words) in [("What is a join in SQL?","What is a join?","table"),("In Python, what is a decorator?","what is a decorator?","python"),("Okay, in a relational database, what is an index?","what is an index?","table"),
                                      ("What does a gate do in digital circuits?","What does a gate do?","voltage"),("What is a loop when it comes to C?","What is a loop?","pointer"),("What is a hash table in computer science?","What is a hash table?",""),
                                      ("What is recall in the context of machine-learning","What is recall?","model")] {
            let found = Field.split(question)
            check(found?.question == bare && (words.isEmpty ? found?.words.isEmpty == true : found?.words.contains(Phrasing.root(words)!) == true),"\(question) → \(found?.question ?? "no field")")
        }
        for question in ["What did you do in school?","What is a class in high school?","How do you find a bug in a large system?","In your paper, what is a judge?"] {
            check(Field.split(question).map { Phrasing($0.question).words.isEmpty } ?? true,"no field: \(question) → \(Field.split(question)?.question ?? "")")
        }
        let engine = Engine(cards:[],records:[
            fact("join","Skills","What is a join?","A join puts the rows of two tables next to each other.",kind:"technical"),fact("token","Skills","What is a token?","A token is a piece of a word that a language model reads.",kind:"technical"),
            fact("hook","Skills","What is a hook?","A hook lets a React component keep state.",kind:"technical"),fact("stack","Skills","What is a stack?","The last thing in is the first one out.",kind:"technical"),
            fact("sql","Skills","How good is your SQL?",kind:"behavioral"),fact("lately","Me","What did you do last summer?",kind:"behavioral"),fact("python-list","Skills","What is a list in Python?","A list keeps its order, and it can grow.",kind:"technical"),
            fact("list","Skills","What is a list?","A list is a row of things.",kind:"technical")].map(\.record))
        for (question,expected) in [("What is a join in SQL?","A join"),("In SQL, what is a join?","A join"),("What is a token in a language model?","A token"),("What is a hook in React?","A hook"),("What is a stack in computer science?","The last"),
                                    ("What is a list in Python?","A list keeps"),
                                    // The same word means something else there.
                                    ("What is a token in security?",""),("What is a hook in Git?",""),("What is a join in woodworking?",""),("What is a stack in machine learning?",""),
                                    // Not a question about a word.
                                    ("What did you do last summer in SQL?",""),("How would you test a join in SQL?",""),("How did you use joins in SQL?","")] {
            let found = engine.suggest(question)
            check(expected.isEmpty ? found.generate : found.text.hasPrefix(expected),"\(question) → \(found.text)")
        }
        // An answer about Python itself comes before the general one that mentions it.
        let both = Engine(cards:[],records:[fact("errors","Skills","How do you handle errors in Python?","With try and except.",kind:"technical"),fact("any","Skills","How do you handle errors?","I check inputs, and in Python I catch the exception.",kind:"technical")].map(\.record))
        for question in ["How would you handle errors in Python?","In Python, how would you handle errors?"] { check(both.suggest(question).text == "With try and except.","\(question) → \(both.suggest(question).text)") }
        // "What did you do last summer in SQL?" asks for one part of what I did, even when my answer mentions a table.
        let mine = Engine(cards:[],records:[fact("bug","Shop","What was your hardest bug?","One table had every order twice.",kind:"behavioral")].map(\.record))
        check(mine.suggest("What was your hardest bug?").text.hasPrefix("One table") && mine.suggest("What was your hardest bug in SQL?").generate,"my bug in SQL → \(mine.suggest("What was your hardest bug in SQL?").text)")
        // The bank knows it as well, and its exact words still come first.
        let bank = Engine(cards:cards,records:[])
        for question in ["What is a race condition in an operating system?","In networking, what is TCP?","What is overfitting in machine learning?"] where bank.suggest(question.components(separatedBy:" in ")[0] + "?").label == "内置题库" {
            check(bank.suggest(question).label == "内置题库","the bank: \(question) → \(bank.suggest(question).label)")
        }
    }

    /// Spoken programming exercises often come without "code" or "function". They want the steps and a program, not a story.
    private static func exercises(_ check: (Bool,String) -> Void) {
        for task in ["Find the two numbers in an array that add up to a target.","Reverse a linked list.","Merge overlapping intervals.","Check whether a string is a palindrome.","How would you find duplicates in a list?","How do you detect a cycle in a linked list?",
                     "Let's say you have an array of integers. Find the two that add up to a target.","I have a sorted array, and I want you to find the position of a number in it.","Suppose you have a string with brackets. Check whether they are balanced.",
                     "Imagine a log file with a million lines. Count how often each error appears.","You have a list of numbers and you need the largest sum of a contiguous part.","Here's a problem. Two sorted lists, merge them into one.",
                     "Given a list of temperatures, return how many days you have to wait for a warmer one.","Take a list of numbers and move all the zeros to the end.","Do FizzBuzz.","Can you do two sum?","Can you sketch quicksort?","What would the code look like?",
                     "Can you show me the code for that?","What query would give me the last result for each unit?","Could you write that as a one-liner?","Can you write that in Python?","Get the top three products per category in SQL.","How would you do that in SQL?",
                     "Can you find the first duplicate in a list?","Count the islands in a grid.","Print the numbers from one to a hundred.","Your task is to find all pairs that sum to ten."] {
            check(SpeechRules.classify(task) == .coding && SpeechRules.isQuestion(task),"a programming task: \(task) → \(SpeechRules.classify(task)), asked: \(SpeechRules.isQuestion(task))")
        }
        for task in ["Write a query that returns the failed tests per day.","Can you write a query for the failed tests per day?","Write a query for that.","How would you write that query?","How would you write a query to find the second highest salary?","Can you show me the query?",
                     "Write a select statement that returns all customers without an order.","Write a script to parse this log.","Can you write a script that checks whether a service is up?","Write a regex for phone numbers.","Write a method that returns the average.","Write a small program that reads a CSV file.",
                     "Write a unit test for this.","Write a loop that prints the even numbers.","Write the join for these two tables.","Write a React component that shows a list.","Write an LRU cache.","Write pseudocode for that.","I'd like you to write a query for the ten slowest tests.","Okay, write me a short script that reads the log.",
                     "Let's do a SQL question. You have a table of tests with a station and a result. Which station fails most often?","You have a table of orders and a table of customers. Find the customers who never ordered.","Suppose there's a table with a unit, a time and a result. How do you get the last result per unit?",
                     "Given a table of parts with a price and a supplier, find the cheapest part of each supplier.","We have a table called tests with columns unit, station and result. Count the failures per station.","Group the results by station and give me the failure rate of each.","How would you do that in SQL?","What's the SQL for that?"] {
            check(SpeechRules.classify(task) == .coding && SpeechRules.isQuestion(task),"write it: \(task) → \(SpeechRules.classify(task)), asked: \(SpeechRules.isQuestion(task))")
        }
        // Whatever comes before "write a function", it is a task. "I had to write a function" is not.
        for task in ["First task: write a function that adds two numbers.","So for this one, please write a function that merges two lists.","For the first question, write a function that merges two lists.","Why don't you write a function for that?",
                     "I'd like to see you write a function that reverses a string.","Take a few minutes and write a function that counts words.","The task is to write a program that reads a file.","I'm going to ask you to write a function that finds the largest number."] {
            check(SpeechRules.classify(task) == .coding && SpeechRules.isQuestion(task),"a task after an introduction: \(task) → \(SpeechRules.classify(task)), asked: \(SpeechRules.isQuestion(task))")
        }
        for question in ["Did you ever write a function that failed?","When would you write a function for that?","Have you had to write a script that deletes data?","How often do you write a script?","Do you usually write a test first?",
                         // Talk about my numbers, and a fault in hardware.
                         "Can you give me some numbers?","Give me a number.","Could you give me a rough number?","Tell me if the numbers are real.","That's a lot of numbers. Can you sum it up for me?","You have a log file from a failed unit. How would you find the root cause?",
                         "You have a table of test results. How would you find the bad station?","You have a stream of sensor data. How would you detect a fault?","There is a test matrix with forty conditions. How would you split it?",
                         "How would you find out why a string is empty?","How would you find out which board in the list failed first?","How would you sort a test matrix by priority?","How would you split the test matrices?",
                         "Given two suppliers with the same price, which one would you pick?","Given two offers, how would you choose?","Given two engineers who disagree, what would you do?"] {
            check(SpeechRules.classify(question) != .coding,"nothing to program here: \(question)")
        }
        check(SpeechRules.classify("Given two sorted arrays, which numbers are in both?") == .coding,"two of a kind that only programs have")
        for words in ["Those are good numbers. Let's move on.","Thanks for the numbers. Let's move on to the behavioral part.","Let's return to the numbers for a second."] { check(!SpeechRules.isQuestion(words),"nothing asked: \(words)") }
        for question in ["Do you write queries by hand?","Who wrote the query?","How do you write a good query?","How do you write a test plan?","How would you write a test report?","Can you write a test plan for a power board?","How do you write a design document?","Would you write a script or do it by hand?",
                         "When would you write a script for that?","Can you write a plan for the program?","Could you write a short report about the script?","How do you write a prompt?","Can a model write a safe query?","Would you let a model write SQL?","Can you write SQL?","Can you write clean code?","Write a class diagram for me.","Write down a time that works for you.","Tell me about a script you wrote.",
                         "There's a table in your resume. Can you explain it?","You have a table of results in your paper. What does it show?","We have a table with ten test stations. How would you find out why one fails more?","How would you find out which table is wrong?","Can you find out what went wrong?",
                         // A list or some numbers do not make it a program.
                         "How would you get everyone to agree on a list?","Give me three words that describe you.","Give me a number between one and ten for your Python skills.","How would you check whether the numbers in a report are right?","How would you find the elements of a good test plan?","How would you detect duplicates in customer data?"] {
            check(SpeechRules.classify(question) != .coding,"nothing to write: \(question)")
        }
        for question in ["Find a time that works for you next week.","How do you find bugs in a large code base?","How would you find the root cause of a failure?","How do you merge a pull request?","How did you remove duplicates in the shop?","How would you find a short on a board?",
                         "How do you check if a net is floating?","How would you detect a drifting sensor?","Calculate the voltage at the middle of two equal resistors.","Suppose you have two engineers who disagree. What do you do?","You have a list of twenty issues before a build. Which one do you fix first?",
                         "We have a log of every test that ran last year. What would you do with it?","Imagine there is a string of failures on one station. What would you do?","Print shops use this a lot. What would you build for them?","How do you sort bugs by severity?","Can you explain the numbers in the table?",
                         "How would you validate the numbers that a model gives you?","Given the numbers in your paper, how would you convince a skeptic?","What does a parts list look like?","How would you check if a parts list is complete?","Give me the short version.","How would you find the fault in a power tree?",
                         "Tell me if you have any questions.","You're given two boards, one works and one doesn't. How do you find the difference?","How did you merge the lists from the two searches?","How do you sort out a conflict with a teammate?"] {
            check(SpeechRules.classify(question) != .coding,"no programming task: \(question)")
        }
        // A long paste is read at both ends, and quickly.
        let filler = String(repeating:"The board has many parts and every part has a name. ",count:2000)
        for paste in ["You have a list of numbers. Return the largest one. " + filler,filler + "You have a list of numbers. Return the largest one."] {
            let started = Date.now
            check(Exercise.isOne(paste) && Date.now.timeIntervalSince(started) < 0.2,"the task in a long paste, after \(Date.now.timeIntervalSince(started)) s")
        }
        check(!Exercise.isOne(filler) && !Exercise.isOne("") && !Exercise.isOne("?"),"nothing to program")
        check(!Exercise.isOne(filler + "You have a list of numbers. Return the largest one. " + filler),"a line in the middle of a long paste belongs to the text")
    }

    /// While we talk about a piece of work, "the server" is a part of it and "why Docker?" asks for my reason. The hackathon is not the internship.
    private static func onTheJob(_ cards: [Card],_ check: (Bool,String) -> Void) {
        let lamp = [fact("lamp","Lamp","Tell me about the lamp"),card("lamp-parts","Lamp","How the lamp is built","lamp, socket","The lamp has a socket and a server.")]
        let known = [fact("server","Skills","What does a server do?",kind:"technical"),fact("docker","Skills","Why do people use Docker?",kind:"technical"),fact("robot","Robot arm","Tell me about the robot arm"),
                     fact("robot-hard","Robot arm","What was the hardest part of the robot arm?",covers:"hardest"),fact("spread","Skills","What is the difference between mean and median?",kind:"technical")]
        let engine = Engine(cards:[],records:(lamp + known).map(\.record))
        func after(_ start: String?,_ question: String,in engine: Engine) -> Suggestion {
            guard let start else { return engine.suggest(question) }
            var prior = Turn(question:start,suggestion:engine.suggest(start))
            prior.place(after:nil,in:engine)
            return engine.suggest(question,prior:prior,contextTerms:start,adapting:true)
        }
        // The lamp has no answers to short follow-ups, but cards about what I did.
        for start in ["Tell me about the lamp","Tell me about the robot arm","How would you design a chat service for a school?"] {
            for question in ["What does the server do?","What does the main server do?","Why Docker?"] { check(after(start,question,in:engine).generate,"\(question) after \(start) → \(after(start,question,in:engine).text)") }
            check(after(start,"What does a server do?",in:engine).text == "Answer server." && after(start,"What is the difference between the mean and the median?",in:engine).text == "Answer spread.","in general, after \(start)")
        }
        check(after("Tell me about the lamp","What is the difference between mean and median?",in:engine).text == "Answer spread.","the same difference with fewer words")
        for question in ["What does a server do?","What does the server do?"] { check(after(nil,question,in:engine).text == "Answer server.","with nothing before it: \(question)") }
        // The bank knows what a primary key is, but not which one my project has. Without a project, "the stack" may still be the one I built with.
        let withBank = Engine(cards:cards,records:lamp.map(\.record))
        check(after(nil,"What is a primary key?",in:withBank).label == "内置题库" && after("Tell me about the lamp","What is a primary key?",in:withBank).label == "内置题库","the bank knows a primary key")
        for (start,question) in [("Write a function that finds the first unique character in a string.","What is the algorithm?"),("Tell me about the lamp","What is the primary key?"),("Tell me about the lamp","What does the load balancer do?"),(nil,"What was the stack?"),(nil,"So what is the stack?"),(nil,"What was the throughput?")] as [(String?,String)] {
            check(after(start,question,in:withBank).generate,"\(question) after \(start ?? "nothing") → \(after(start,question,in:withBank).text.prefix(60))")
        }
        // What they add to the task on screen is about that task, however well another answer of mine fits.
        let task = "Write a function that finds the k largest numbers in a list."
        let habits = Engine(cards:[],records:[fact("cost","Lamp","What is the time complexity of your search?",kind:"technical"),fact("recursion","Skills","What is recursion?",kind:"technical")].map(\.record))
        for question in ["What is the time complexity?","Can you use recursion?"] {
            let found = after(task,question,in:habits)
            check(found.generate && found.hits.isEmpty,"\(question) after a task → \(found.hits.first?.record.title ?? found.text)")
        }
        check(after(nil,"Why Docker?",in:engine).text == "Answer docker.","with nothing before it: why Docker")
        // "The hardest part of your internship" is not the one of the robot arm.
        let shop = fact("shop","Shop","What did you do in your internship at the shop?"), shopHard = fact("shop-hard","Shop","What was hard at the shop?",covers:"hardest")
        let cafe = fact("cafe","Cafe","What did you do in your internship at the cafe?"), cafeHard = fact("cafe-hard","Cafe","What was hard at the cafe?",covers:"hardest")
        let question = "What was the hardest part of your internship?"
        for (more,start,expected) in [([],"Tell me about the robot arm",""),([shop,shopHard],"Tell me about the robot arm","Answer shop-hard."),([shop,shopHard,cafe,cafeHard],"Tell me about the robot arm",""),
                                      ([shop,shopHard,cafe,cafeHard],"What did you do in your internship at the cafe?","Answer cafe-hard.")] {
            let several = Engine(cards:[],records:(known + more).map(\.record)), found = after(start,question,in:several)
            check(expected.isEmpty ? found.generate : found.text == expected,"\(more.count / 2) internships, after \(start) → \(found.text)")
            check(after("Tell me about the robot arm","What was the hardest part?",in:several).text == "Answer robot-hard.","the one we are on")
        }
        // What it is does not say that I have written one, not even next to a question about my skills.
        let report = Engine(cards:[],records:[fact("report","Skills","What is an 8D report?",asks:["Do you know 8D reports?"],kind:"technical"),fact("etch","Skills","How do you etch a board?",asks:["Do you know etching?"],kind:"technical")].map(\.record))
        check(report.suggest("Do you know 8D reports?").text == "Answer report." && report.suggest("Have you ever written an 8D report?").generate,"known and written: \(report.suggest("Have you ever written an 8D report?").text)")
        // Which shell I use says nothing about Shell.
        let shell = Engine(cards:[],records:[fact("shell","Shell internship","What did you do at Shell?",kind:"behavioral"),fact("shell-hard","Shell internship","What was the hardest part at Shell?",kind:"behavioral",covers:"hardest")].map(\.record))
        for question in ["Which shell do you use?","What shell?"] { check(shell.suggest(question).generate && shell.work(in:question,near:[]) == nil,"a shell: \(question) → \(shell.suggest(question).text)") }
    }

    /// They say my name or a few words first, and ask the same question.
    private static func turnedToMe(_ cards: [Card],_ check: (Bool,String) -> Void) {
        func engine(_ intro:String) -> Engine {
            Engine(cards:cards,records:[fact("intro","Me","Introduce yourself",intro,asks:["Tell me about yourself"],kind:"behavioral"),fact("harbor","Harbor","Tell me about Harbor","Harbor sorts parcels.",kind:"behavioral"),
                                        fact("harbor-test","Harbor","How did you test Harbor?","I ran Harbor on a hundred parcels.",kind:"behavioral",follow:"How did you test it?")].map(\.record))
        }
        // My introduction says what they call me, and the recognizer spells it in its own way.
        for intro in ["Thank you for having me. I'm Mirela, a student in Toronto.","I’m Mirela.","Hello, I am Mirela and I build robots.","My name is Mirela Voss.","Good morning, my name is Mirela.","Call me Mirela.","Please call me Mirela."] {
            check(engine(intro).heard("Morella, how did you test Harbor?") == "Mirela, how did you test Harbor?" && engine(intro).bare("Mirela, go on.") == "Go on.","my name from: \(intro)")
        }
        let mine = engine("I'm Mirela, a student in Toronto."), asked = "How did you test it?"
        check(engine("I am happy to be here.").bare("Happy, how did you test it?") == "Happy, how did you test it?" && engine("Mirela is my name.").bare("Mirela, go on.") == "Mirela, go on.","no name in the introduction")
        for lead in ["So","Ok","Okay","And","Now","Well","Right","Alright","All right","Great","Good","Perfect","Cool","Nice","Awesome","Excellent","Wonderful","Thanks","Thank you","Hi","Hey","Hello","Yes","Yeah","Sure","Sorry","Actually","Also",
                     "Then","But","Um","Uh","Oh","Wow","Hmm","Interesting","Again","Got it","I see","Makes sense","Fair enough","First","Second","Third","Next","Last","Lastly","Finally","Honestly","By the way","Before I forget","Before we finish",
                     "Before we start","Before we end","Before we wrap up","Before we move on","First of all","To start","To begin with","To finish off","To wrap up","Curious","Just curious","Out of curiosity","Just out of curiosity","One question",
                     "A quick question","My last question","The next question","Another one","One more question","One final question","Just one other question","Quick follow-up question","Follow up question","If I may ask","If you don't mind",
                     "If you don’t mind me asking","If you don't mind my asking","So, by the way","Great, one last question"] {
            check(mine.bare(lead + ", how did you test it?") == asked && mine.bare(lead + ", Mirela, how did you test it?") == asked && mine.bare(lead + " Mirela.").isEmpty,"nothing asked by \(lead)")
        }
        for (said,left) in [
            ("Mirela, how did you test it?",asked),("Mirela how did you test it?",asked),("So Mirela, how did you test it?",asked),("How did you test it, Mirela?",asked),("How did you test it Mirela?",asked),("Tell me about it, Mirela.","Tell me about it."),
            ("How did you test it, if I may ask?",asked),("How did you test it, if you don't mind me asking?",asked),("How did you test it, by the way?",asked),("Thanks, Mirela.  How did you test it?",asked),
            // What comes later is no part of it.
            ("How did you test it, and then we'll move on to the next one.","How did you test it."),("Tell me about it, and then I'd like to see some code.","Tell me about it."),("What was the hardest part, before we move on to the next topic?","What was the hardest part?"),
            ("Please introduce yourself, and then we'll talk about your projects.","Please introduce yourself."),("Introduce yourself first and then we can get into the technical part.","Introduce yourself first."),("Walk me through it, and we'll go deeper from there.","Walk me through it."),
            ("Let's start with introductions and then move on to the technical part.","Let's start with introductions."),("What did you build there? Then I'd like to hear about your thesis.","What did you build there?"),
            ("Then I'd like to hear about your thesis.","Then I'd like to hear about your thesis."),("What would you check before we start the line?","What would you check before we start the line?"),("How would you test it before we go to production?","How would you test it before we go to production?"),
            ("What happens when it is full, and then we restart it?","What happens when it is full, and then we restart it?"),("How do you build the image and then move it to the server?","How do you build the image and then move it to the server?"),
            ("Got it. Next, how did you test it?","Got it. How did you test it?"),("Okay, next, your thesis.","Next your thesis."),("Well, your thesis.","Your thesis."),("How did you test it?  Mirela?",asked),("Mirela?",""),("Mirela.",""),("",""),
            // These words belong to the question.
            ("Redis, how does it work?","Redis, how does it work?"),("Mirela built it.","Mirela built it."),("Mirela's robot, is it yours?","Mirela's robot, is it yours?"),("What did Mirela do?","What did Mirela do?"),
            ("First steps, how did you take them?","First steps, how did you take them?"),("What comes first, the test or the code?","What comes first, the test or the code?"),("What do you do if you don't mind?","What do you do if you don't mind?"),
            ("Mirela, what does this print?\nprint(1)","Mirela, what does this print?\nprint(1)")] {
            check(mine.bare(said) == left,"left of \(said): \(mine.bare(said))")
        }
        let harbor = { () -> Turn in var turn = Turn(question:"Tell me about Harbor",suggestion:mine.suggest("Tell me about Harbor")); turn.place(after:nil,in:mine); return turn }()
        for said in ["Morella, how did you test it?","Second, how did you test it?","How did you test it, if I may ask?"] {
            check(mine.suggest(mine.heard(said),prior:harbor).text == "I ran Harbor on a hundred parcels.","same answer for \(said)")
        }
        // How long to talk changes nothing about the answer I have prepared. What to talk about does.
        for extra in ["Just a brief one.","Take about a minute.","In your own words."] {
            check(mine.suggest("How did you test it? " + extra,prior:harbor).text == "I ran Harbor on a hundred parcels.","still my own answer after \(extra)")
        }
        check(mine.suggest("How did you test it? I mean the part with the camera specifically.",prior:harbor).generate,"an explanation changes what they ask")
        // "Thanks, Mirela." describes nothing, and a name alone keeps its place on the screen.
        check(mine.leadIn(to:"Second, how did you test it?",said:["Thanks, Mirela."],after:harbor) == nil,"thanks before a question")
        check(mine.suggest("Mirela?",prior:harbor).generate,"only my name")
    }
    /// "Sorry, could you repeat that?", "So you're asking how I tested it?" and what they say to it.
    private static func saidAgain(_ check: (Bool,String) -> Void) {
        // The words of a statement put as a question, by somebody who learned English later or after "I asked".
        for (said,meant) in [
            ("how you tested it","how did you test it"),("How you would test it?","how would you test it"),("How you test it?","how do you test it"),("why you want to work here","why do you want to work here"),("which part you built","which part did you build"),
            ("which part of it you built","which part of it did you build"),("how many people you worked with","how many people did you work with"),("what you'd change","what would you change"),("who you worked with","who did you work with"),
            ("whether you have shipped anything","have you shipped anything"),("if you were alone","were you alone"),("what your role was","what was your role"),("what the hardest part was in the second week","what was the hardest part in the second week"),
            ("how big the team was","how big was the team"),("why the others are slower","why are the others slower"),("what the difference is between a list and a set","what is the difference between a list and a set"),
            ("how long it took","how long did it take"),("how it works","how does it work"),("where it goes","where does it go"),("what it does when the queue is full","what does it do when the queue is full"),("why it failed","why did it fail"),
            ("why that is","why is that"),("how it was tested","how was it tested"),("how much it costs a month","how much does it cost a month"),("how they are stored","how are they stored"),("What you did when the queue was full.","what did you do when the queue was full")] {
            check(SpeechRules.direct(said) == meant,"asked by \(said): \(SpeechRules.direct(said))")
        }
        for said in ["How did you test it?","Tell me about the tests.","When you test something, what do you look for?","What makes you different?","What motivates you most?","What about you as a person?","Why you?","How does a browser know that a website is real?","How would the reader know what the code is for?","Which is the part that was hard?","If you could change one thing about it, what would it be?","If you had to pick one thing you do well what is it?","When your robot is on its way, how does it know where to stop?","When you say parcels, I picture a big hall.","How come the first number was so low?",
                     "What happens after you ship it?","Which of your projects is closest to this job?","Who uses what you build?","How a queue works and what it is good for","When it fails, we start it again.","If you'd like to see it, it is online.","When you get stuck, it says the word.","What you did there is great.","What it does well is search.",
                     "What the team does is ask.","What we need is time.","What that means is more work.","Where you work now, how do you test it?"] {
            check(SpeechRules.direct(said) == said,"already asked or no question: \(said): \(SpeechRules.direct(said))")
        }
        let titled = Engine(cards:[],records:[fact("made","Harbor","How the map is made","From the charts of the harbour office.",kind:"behavioral"),fact("test","Harbor","How did you test Harbor?","With forty sailors.",kind:"behavioral")].map(\.record))
        check(titled.suggest("How the map is made?").text == "From the charts of the harbour office." && titled.suggest("How you tested Harbor?").text == "With forty sailors.","an answer whose title is no question")
        let both = Engine(cards:[],records:[fact("made","Harbor","How the map is made",kind:"behavioral"),fact("asked","Egg timer","How is the map made?",kind:"behavioral")].map(\.record))
        check(both.suggest("How the map is made?").text == "Answer made." && both.suggest("How is the map made?").text == "Answer asked.","the words as they are prepared")
        for (said,wanted) in [
            ("I asked how you tested it.","how did you test it"),("I said, walk me through your thesis.","walk me through your thesis"),("I mean, how did you test it?","how did you test it"),("I mean what you did there.","what did you do there"),
            ("I meant why you chose it.","why did you choose it"),("I was asking about your role.","tell me about your role"),("My question was, how you tested it.","how did you test it"),("The question was how you tested it.","how did you test it"),
            ("What I meant was why you chose it.","why did you choose it"),("What I was asking is how you tested it.","how did you test it"),("Just wondering how you tested it.","how did you test it"),("I'm just wondering whether you have shipped anything.","have you shipped anything"),
            ("What I'd like is for you to describe your thesis.","describe your thesis"),("What I want is you to describe your thesis.","describe your thesis")] {
            check(SpeechRules.invitation(said) == wanted,"wanted by \(said): \(SpeechRules.invitation(said) ?? "nothing")")
        }
        for said in ["I mean, what you did there is great.","I mean, we've all been there.","I asked a few people, and they all liked it.","The question is whether it pays off.","I asked what a race condition is.","I asked about the","I'd rather not talk about your thesis."] {
            check(SpeechRules.invitation(said) == nil,"nothing wanted by \(said): \(SpeechRules.invitation(said) ?? "")")
        }
        for (said,wanted) in [("I'd love to hear how it started.","how did it start"),("I'd like to know why that was hard.","why was that hard"),("I would love to hear who used it.","who used it"),("I'd love to know what happened next.","what happened next")] {
            check(SpeechRules.invitation(said) == wanted,"the story behind \(said): \(SpeechRules.invitation(said) ?? "nothing")")
        }
        for said in ["I'd love to hear how it goes.","Let me see what it was.","I'd love to hear what we missed."] { check(SpeechRules.invitation(said) == nil,"no story wanted by \(said): \(SpeechRules.invitation(said) ?? "")") }
        check(SpeechRules.invitation("The question was what a race condition is.",isKnown:{ $0 == "what is a race condition" }) == "what is a race condition","a report of something I know")

        // Asking for the same words once more.
        for said in ["Sorry?","Pardon?","Pardon me?","Excuse me?","What?","Come again?","Once more, please.","One more time?","Sorry, what was that?","What did you say?","What did you just ask?","What was the question?","What was your question again?","Could you repeat that?",
                     "Can you please repeat the question?","Would you mind repeating that?","Could you maybe repeat the last part of it?","Repeat that, please.","Can you say that again?","Could you say it once more, a bit slower?","Could you ask that one more time, if you don't mind?",
                     "Could you repeat what you just said?","Sorry, I didn't catch that.","I couldn't hear you.","I didn't quite catch the last part.","I can't hear you very well.","I missed that.","I think I missed the end.","I lost you for a second.","I'm sorry, I just missed the question.",
                     "You broke up.","You're breaking up a bit.","Your audio cut out there.","The sound froze for a moment.","The connection dropped.","Sorry, you cut out. What was the question?","Oh, sorry, I didn't hear you clearly. Could you say that again?"] {
            check(SpeechRules.unheard(said),"not heard: \(said)")
        }
        for said in ["Can you repeat that test for every release?","Could you repeat the experiment with fewer parcels?","Sorry about the noise.","I didn't catch your name.","What did you say to your manager?","I missed the deadline once.","The connection between them is a queue.",
                     "Sorry, could you repeat that? And how did you test it?","How did you test it?","We lost you as a customer.","Say it is slow. What would you do?","What was that like?"] {
            check(!SpeechRules.unheard(said),"heard: \(said)")
        }
        // Asking what they mean, which makes their next words the question.
        for said in ["Which one do you mean?","Which part?","Which project would you like to hear about?","What do you mean by that?","What exactly did you mean?","Could you clarify?","Can you rephrase that?","Could you be a bit more specific?","Could you explain what you mean?","Can you give me some more context?",
                     "I'm not sure I understand the question.","I'm not quite sure what you mean.","I don't understand.","I don't quite follow.","Sorry, I didn't get the question.","Do you mean the thesis, or the job?","Would you like the short version or the long one?","Are you asking about the design or the tests?"] {
            check(SpeechRules.asksBack(said,about:"How did you taste it?",asked:true),"asked back by \(said)")
            check(!SpeechRules.asksBack(said,about:"We test it.",asked:false),"asked back after no question by \(said)")
        }
        check(SpeechRules.asksBack("How did I test it?",about:"How did you taste it?",asked:true) && !SpeechRules.asksBack("How did I test it?",about:"Why did you leave?",asked:true),"their question in my words")
        for said in ["Which part of a review takes the most time?","Is it safe, or not?","Is it design review or failure analysis?","I don't see it as one test.","I don't get paid for that.","Which test fails most often?","I understand the question.","It depends on what you mean by fast."] {
            check(!SpeechRules.asksBack(said,about:"How did you taste it?",asked:true),"not asked back by \(said)")
        }
        check(!SpeechRules.asksBack("We ran it on a hundred parcels first and then on ten thousand, and it kept up with both of them until the third week, when we lost some. Which part do you mean?",about:"How did you test it?",asked:true),"a question at the end of a long answer")
        // Their reply names what they want, says it again, or says nothing yet.
        for (said,wanted) in [
            ("The testing.","Tell me about the testing."),("The testing side, please.","Tell me about the testing side."),("I meant the testing.","Tell me about the testing."),("It's about the testing.","Tell me about the testing."),("Not the design, the testing.","Tell me about the testing."),
            ("About the testing.","Tell me about the testing."),("Your role in it, I guess.","Tell me about your role in it."),("Testing.","Tell me about testing."),("A time you were wrong.","Tell me about a time you were wrong."),("The time when your model was wrong.","Tell me about the time when your model was wrong."),
            ("Something you automated.","Tell me about something you automated."),("Sure. How you tested it.","How did you test it?"),("How you tested Harbor, mostly.","How did you test Harbor?"),("I asked how you tested it.","How did you test it?"),("How long it took.","How long did it take?"),
            ("Let me ask it differently. How do you know that it works?","How do you know that it works?"),("Our team is small.","Our team is small."),("The testing we do here is manual.","The testing we do here is manual."),("How did you test it? Take your time.","How did you test it?")] {
            check(SpeechRules.repeated(said) == wanted,"wanted by \(said): \(SpeechRules.repeated(said) ?? "nothing")")
        }
        for said in ["Sure, no problem.","No worries.","No rush.","Of course.","Take your time.","Yes, that's what I meant.","That's right.","That's not quite it.","That was the question.","You got it.","You're right.","Yes please.","Please do.","Go ahead.","Nope.","Not quite.","Not really.","Sorry about that.",
                     "Let me rephrase that.","I'll say it again.","I can repeat it.","Either one.","Whichever you like.","Any project you like.","It's up to you.","My bad.","My mistake.","My question was","I was asking","What I meant was","Never mind.","Just forget about it.","It doesn't matter.","It's not that important.","Let's move on.","Let's skip that."] {
            check(SpeechRules.repeated(said) == nil,"nothing yet in \(said): \(SpeechRules.repeated(said) ?? "")")
        }
        for said in ["Yes.","Yes, exactly.","Yeah, that's it.","Yep. Precisely.","Right.","Correct.","Sure.","Absolutely.","Yes please.","That's the question.","That's the one.","Exactly, that's what I meant.","That's what I was asking.","You got it.","You've got it."] { check(SpeechRules.agrees(said),"agreed by \(said)") }
        for said in ["No.","Not quite.","Right, so what did you do?","Yes, and also the cost.","That's interesting.","That's what I like.",""] { check(!SpeechRules.agrees(said),"not agreed by \(said)") }

        for said in ["Can you hear me?","I can't hear you very well.","Did you hear that?","Could you hear what I said?","My connection is bad.","Can you turn on your camera?","Is the sound okay?"] { check(SpeechRules.aboutTheCall(said),"about the call: \(said)") }
        for said in ["I'd love to hear about your thesis.","I'd like to hear a bit more about it.","I'd like to hear how you tested it.","I'd love to hear what you built.","How would you test a camera?","What does a connection pool do?","Our camera sees scratches."] { check(!SpeechRules.aboutTheCall(said),"not about the call: \(said)") }

        // I say it back to be sure.
        for (said,meant) in [
            ("So you're asking how I tested it?","How did you test it?"),("You're asking me why I left.","Why did you leave?"),("Are you asking whether I have shipped anything?","Have you shipped anything?"),("You mean what I'd change?","What would you change?"),("Do you mean my part in it?","Tell me about your part in it."),
            ("Did you say why I chose Harbor?","Why did you choose Harbor?"),("So you want to know if I can start in May.","Can you start in May?"),("You'd like to hear about a time I failed?","Tell me about a time you failed."),("Okay, so the question is what I'd do differently.","What would you do differently?"),
            ("Is your question how it works?","How does it work?"),("Sorry, was that how I'd test a kettle?","How would you test a kettle?"),("So it's about a time I was wrong?","Tell me about a time you were wrong."),("You want me to describe my thesis, right?","Describe your thesis."),
            ("So you'd like me to reverse a string.","Reverse a string."),("Do you want me to compare the two?","Compare the two."),("I think you're asking how I knew that it worked. Is that it?","How did you know that it worked?"),("Let me repeat that back. How I'd roll it back.","How would you roll it back?"),
            ("Just to make sure I understand, you're asking how I tested it.","How did you test it?"),("What I know about your product, is that the question?","What do you know about our product?"),("How I tested it. Is that what you're asking?","How did you test it?"),("You're referring to my thesis?","Tell me about your thesis."),
            ("The thing I'm most proud of, you mean?","Tell me about the thing you're most proud of."),("Questions I have for you, you mean?","Tell me about questions you have for me."),("You mean, like, which tools I've used?","Which tools have you used?"),
            ("You're asking what a race condition is.","What is a race condition?"),("You're asking what I was doing?","What were you doing?"),("You mean what was I doing?","What were you doing?"),("Let me repeat the question. How does a queue work.","How does a queue work?"),("My biggest weakness. Is that it?","Tell me about your biggest weakness."),("How I tested it. Right?","How did you test it?"),("How I tested it. Did I get that right?","How did you test it?")] {
            let found = SpeechRules.check(said)
            check(found?.question == meant && found?.echo == false,"said back by \(said): \(found?.question ?? "nothing")")
        }
        for (said,meant) in [
            ("How did I test it?","How did you test it?"),("How did I test it.","How did you test it?"),("How I tested it?","How did you test it?"),("My biggest weakness?","Tell me about your biggest weakness."),("The hardest part?","Tell me about the hardest part."),("A time I failed?","Tell me about a time you failed."),
            ("Something I automated?","Tell me about something you automated."),("Whether I have ever led a team?","Have you ever led a team?"),("What a race condition is, right?","What is a race condition?"),("Hmm, what was I proud of?","What were you proud of?"),("Did I test it? Yes.","Did you test it?"),("Was I alone?","Were you alone?")] {
            let found = SpeechRules.check(said)
            check(found?.question == meant && found?.echo == true,"echoed by \(said): \(found?.question ?? "nothing")")
        }
        check(SpeechRules.check("So you're asking how I tested it?")?.mine == true && SpeechRules.check("So you're asking how it works?")?.mine == false && SpeechRules.check("You want me to describe my thesis?")?.mine == true &&
              SpeechRules.check("Do you want me to describe your thesis?")?.mine == false && SpeechRules.check("What is a race condition?")?.mine == false,"whose words they are")
        // An answer can begin like that, a question of my own is no check, and an offer checks nothing.
        for said in ["I built it alone, you mean?","It was slow, you mean.","How did I test it? Well, with a script.","How did I test it? With real parcels, and with a second person.","What I did was write a script.","When I started, I didn't know SQL.","What I know about it comes from courses.","How I tested it.","My biggest weakness.","The hardest part.",
                     "Which one do you mean?","Do you mean the thesis, or the job?","What do you think?","How do you test it here?","Do you want me to go into more detail?","Would you like me to share my screen?","Do you want me to continue?","It's about twenty thousand parcels.","You're looking for people who can help with testing.",
                     "The second question is whether the numbers are right.","None of that proves that an answer is right.","So you're asking how","Yes.","Sorry, could you repeat that?","I tested it with a script, a hundred parcels and a second person who checked every one of them by hand, right?",""] {
            check(SpeechRules.check(said) == nil,"nothing said back by \(said): \(SpeechRules.check(said)?.question ?? "")")
        }
        for (mine,theirs) in [("How did you test it?","How did you taste it?"),("Why did you choose Python?","Why did you choose pie thon?"),("What is a race condition?","What is a raise condition?"),("Can you explain the retry logic in the queue?","Can you explain the retry lock in the queue?"),("What is it?","What is it?")] {
            check(SpeechRules.alike(mine,theirs),"one misheard for the other: \(mine) \(theirs)")
        }
        for (mine,theirs) in [("How did you test it?","How did you deal with the data?"),("What is a race condition?","What is a rice?"),("What is it?","Where was that?"),("Can you explain the retry logic in the queue?","Can you explain the weekend?"),("How did you test it?",""),("","")] {
            check(!SpeechRules.alike(mine,theirs),"nothing alike: \(mine) \(theirs)")
        }
        check(SpeechRules.denies("No, how you tested it.") && SpeechRules.denies("Oh no, the paper.") && !SpeechRules.denies("Now, how did you test it?") && !SpeechRules.denies("Yes, no problem."),"they put it right")
        // The line that is meant when somebody asks again.
        func asked(_ said:[(Voice,String)]) -> String? {
            var talk = Dialogue()
            for (voice,text) in said { talk.append(Line(voice,text)) }
            return talk.asked(before:talk.lines.last!.id) { mine,line in SpeechRules.asksBack(mine,about:line.text,asked:true) }?.text
        }
        let question = "How did you taste it?"
        for (said,expected) in [
            ([(Voice.other,question),(.mine,"Sorry?"),(.other,"How did you test it?")],question),([(.other,question),(.mine,"Sorry?"),(.other,"Sure."),(.other,"How did you test it?")],question),
            ([(.other,question),(.other,"Take your time."),(.mine,"Sorry, what was that?"),(.other,"How did you test it?")],question),([(.other,question),(.mine,"Hm."),(.mine,"Which part do you mean?"),(.other,"The testing.")],question),
            ([(.other,"Tell me about it."),(.mine,"I built it."),(.other,question),(.mine,"Sorry?"),(.other,"How did you test it?")],question),
            ([(.practice,question),(.practice,"Sorry, could you repeat that?"),(.practice,"How did you test it?")],question),([(.practice,question),(.practice,"You mean how I tested it?"),(.practice,"Yes.")],question),
            ([(.other,"Tell me about it."),(.other,"I'd love to hear about your thesis."),(.mine,"Sorry?"),(.other,"Your thesis.")],"I'd love to hear about your thesis."),
            ([(.other,question),(.mine,"With a script."),(.other,"Why?")],nil),([(.other,question),(.other,"Why?")],nil),([(.mine,"Sorry?"),(.other,"Why?")],nil),([(.other,"Why?")],nil),([(.practice,question),(.practice,"With a script."),(.practice,"Why?")],nil)] as [([(Voice,String)],String?)] {
            check(asked(said) == expected,"asked before \(said.map { $0.1 }): \(asked(said) ?? "nothing")")
        }
        var talk = Dialogue(); talk.append(Line(.other,question)); talk.append(Line(.mine,"How I tested it?"))
        check(talk.asked(before:talk.lines[1].id) { said,line in said.isEmpty && line.text == question }?.id == talk.lines[0].id,"the line before mine")
        // The answer stays when they only say the question once more, in fewer words as well.
        for (said,stays) in [("What was the hardest part?",true),("What was the hardest bug?",false)] {
            var talk = Dialogue()
            for (voice,text) in [(Voice.other,"What was the hardest part of your internship?"),(.mine,"Sorry?"),(.other,said),(.mine,"The hardest?")] { talk.append(Line(voice,text)) }
            check(talk.staysWith(talk.lines[0].text,from:talk.lines[0].id,to:talk.lines[3].id) == stays,"still on it after \(said)")
        }
    }
    /// The recognizer does not know the names of my projects, and many tools neither.
    private static func misheard(_ cards: [Card],_ check: (Bool,String) -> Void) {
        let engine = Engine(cards:cards,records:[
            fact("work","Lumeda","What did you do at Lumeda?","At Lumeda I looked after the search.",asks:["Tell me about Lumeda"],kind:"behavioral"),fact("work-hard","Lumeda","What was the hardest part of Lumeda?","The old data at Lumeda.",covers:"hardest"),
            fact("cargo","CargoTrace","Tell me about CargoTrace","I built CargoTrace. It finds lost parcels. Every cargo has a crate, and a car brings the crates home.",asks:["What is CargoTrace?"],kind:"behavioral"),fact("cargo-test","CargoTrace","How did you test CargoTrace?","I sent CargoTrace a hundred parcels.",covers:"metric"),
            fact("clove","Clove","Tell me about Clove","I built Clove in a week. A glove warms up while you wait.",kind:"behavioral"),fact("clove-test","Clove","How did you test Clove?","Four people wore Clove.",covers:"metric"),
            fact("ohm","Ohm","Tell me about Ohm","I built Ohm.",kind:"behavioral"),fact("ramona","Ramona","Tell me about Ramona","I built Ramona. I trim the log every night.",kind:"behavioral"),
            fact("arbol","Arbol","Tell me about Arbol","I built Arbol.",kind:"behavioral")].map(\.record))
        for (said,meant) in [
            ("What did you do at Lumida?","What did you do at Lumeda?"),("Tell me about your work at Lou Meda.","Tell me about your work at Lumeda."),("Is (Lumita's) data public?","Is (Lumeda's) data public?"),("What is Lumita’s goal?","What is Lumeda’s goal?"),
            ("How was it at Lumera?","How was it at Lumeda?"),("What was the hardest part of Tlumida?","What was the hardest part of Lumeda?"),("Tell me about Cargo Trays.","Tell me about CargoTrace."),("tell me about cargo trees","tell me about CargoTrace"),
            ("What did you learn from Cardo Trace?","What did you learn from CargoTrace?"),("How did you test cargo 3s?","How did you test CargoTrace?"),("Have you tested CargoTraze?","Have you tested CargoTrace?"),("What does Cardo Drake do?","What does CargoTrace do?"),
            ("How did you test Cloaf?","How did you test Clove?"),("Tell me about glove.","Tell me about Clove."),("How big is the Klove project?","How big is the Clove project?"),("How did you build cargotrace?","How did you build cargotrace?"),
            ("How did you test Lumeda and Cargo Trace?","How did you test Lumeda and CargoTrace?"),("Did the Lumida company work with doctors?","Did the Lumeda company work with doctors?"),
            ("What did you do a Lou Meda?","What did you do a Lumeda?"),("What did you do a Tramona?","What did you do a Ramona?"),("Tell me about glove, please.","Tell me about Clove, please."),("It is - Klove - again.","It is - Clove - again."),
            // None of these is a name.
            ("Do you wear a glove?","Do you wear a glove?"),("Is a glove warm?","Is a glove warm?"),("Which glove is yours?","Which glove is yours?"),("What about glove number two?","What about glove number two?"),("Would it work with limited memory?","Would it work with limited memory?"),
            ("Could you spell a Klove for me?","Could you spell a Klove for me?"),("We load a cargo, trace it and send it on.","We load a cargo, trace it and send it on."),("Lumera was good.","Lumera was good."),("Have you been to Lima?","Have you been to Lima?"),
            ("They aren't on the list, and they aren't lost.","They aren't on the list, and they aren't lost."),("How do you test a home?","How do you test a home?"),("How did you test home?","How did you test home?"),("Tell me about cargo planes.","Tell me about cargo planes."),
            ("What is in the Remote Trade paper?","What is in the Remote Trade paper?"),("Could you trim in a loop?","Could you trim in a loop?"),("Did you send a tarball?","Did you send a tarball?"),("Is that your glove?","Is that your glove?"),
            ("Tell me about cargo tree.","Tell me about cargo tree."),("Tell me about Arbon.","Tell me about Arbon."),("Tell me about Lou Marta.","Tell me about Lou Marta."),("Do you like the tomita?","Do you like the tomita?"),("Tell me about Lamar.","Tell me about Lamar."),
            ("Tell me about cargo crates.","Tell me about cargo crates."),("Cardo Drake is here.","Cardo Drake is here."),("Which is the car that'd race here?","Which is the car that'd race here?"),("Which is the car that’d race here?","Which is the car that’d race here?"),("",""),
            // Somebody is called that.
            ("Hi Klove, nice to meet you.","Hi Klove, nice to meet you."),("I'm Klove.","I'm Klove."),("My name is Klove.","My name is Klove."),("I'm here with Klove from the test team.","I'm here with Klove from the test team."),("Klove, do you want to go first?","Klove, do you want to go first?"),
            ("Klove will take over.","Klove will take over."),("Thank you. Klove has one more question.","Thank you. Klove has one more question."),("So Klove will take over.","So Klove will take over."),("What did you learn from Klove?","What did you learn from Clove?"),("How Klove works is my question.","How Clove works is my question.")] {
            check(engine.heard(said) == meant,"heard \(said) → \(engine.heard(said))")
        }
        var typed = engine
        typed.called = "Mirela, Alexander"
        check(typed.heard("Morella, how did you test it?") == "Mirela, how did you test it?" && typed.heard("Thanks, Alixander. Go ahead.") == "Thanks, Alexander. Go ahead." && typed.heard("Hi Morella, nice to meet you.") == "Hi Mirela, nice to meet you." && engine.heard("Morella, how did you test it?") == "Morella, how did you test it?","my own name")
        check(engine.suggest(engine.heard("What did you do at Lumida?")).text.hasPrefix("At Lumeda") && engine.suggest("What did you do at Lumida?").generate,"the answer to a name that was heard wrong")
        check(Hearing.sound(["Lumeda"]) == Hearing.sound(["Lou","mitta"]) && Hearing.sound(["keep","her"]) == Hearing.sound(["keeper"]) && Hearing.sound(["shock"]) != Hearing.sound(["sock"]) && Hearing.sound(["quick"]) == Hearing.sound(["kick"]) && Hearing.sound(["tracey"]) != Hearing.sound(["trace"]) &&
              Hearing.sound(["tax"]) == Hearing.sound(["tacks"]) && Hearing.sound(["phone"]) == Hearing.sound(["vone"]) && Hearing.sound(["nice"]) == Hearing.sound(["nize"]) && Hearing.sound(["match"]) != Hearing.sound(["mat"]) && Hearing.sound(["night"]) == Hearing.sound(["nite"]) &&
              Hearing.sound(["thin"]) == Hearing.sound(["tin"]) && Hearing.sound(["city"]) == Hearing.sound(["sitty"]) && Hearing.sound(["icy"]) == Hearing.sound(["izy"]) && Hearing.sound(["what"]) == Hearing.sound(["watt"]) &&
              Hearing.sound(["bad"]) == Hearing.sound(["pit"]) && Hearing.sound(["vag"]) == Hearing.sound(["fak"]) && Hearing.sound(["zap"]) == Hearing.sound(["sip"]) && Hearing.sound(["iraq"]) == Hearing.sound(["irok"]) && Hearing.sound(["cup"]) == Hearing.sound(["kip"]) &&
              Hearing.sound(["chair"]) != Hearing.sound(["hair"]) && Hearing.sound(["back"]) == Hearing.sound(["bak"]) && Hearing.sound(["patch"]) == Hearing.sound(["pach"]),"what sounds alike")
        let none = Hearing()
        for (said,meant) in [
            ("Have you used pie torch?","Have you used PyTorch?"),("Why did you use fast api?","Why did you use FastAPI?"),("Is that a fast API?","Is that a fast API?"),("What is next chase?","What is Next.js?"),("Do you know no js?","Do you know Node.js?"),
            ("Is it pard antig?","Is it Pydantic?"),("Have you used pedantic?","Have you used Pydantic?"),("Are you pedantic?","Are you pedantic?"),("You said pedantic checks the fields.","You said Pydantic checks the fields."),("Why a synth pg?","Why asyncpg?"),("What is post-gus QL?","What is PostgreSQL?"),("Have you used post, giz?","Have you used Postgres?"),
            ("Did you use posters?","Did you use Postgres?"),("Two posters hang there.","Two posters hang there."),("What is pg Victor?","What is pgvector?"),("Do you know SQL Alchemy?","Do you know SQLAlchemy?"),("What is a limbic?","What is Alembic?"),("Have you used Olympic?","Have you used Alembic?"),
            ("Is Olympic sport hard?","Is Olympic sport hard?"),("What is oz lambda?","What is AWS lambda?"),("What is a slamda?","What is AWS Lambda?"),("What is a thema?","What is Athena?"),("Have you used doctor?","Have you used Docker?"),("My doctor said so.","My doctor said so."),
            ("Have you used good?","Have you used Git?"),("Is it good?","Is it good?"),("Do you use pie test?","Do you use pytest?"),("What is Lang chain?","What is LangChain?"),("What is land graph?","What is LangGraph?"),("Is llama index slow?","Is LlamaIndex slow?"),
            ("Have you used face?","Have you used FAISS?"),("What is hogging face?","What is Hugging Face?"),("What is drag?","What is RAG?"),("Does it drag?","Does it drag?"),("What is Cuban eats?","What is Kubernetes?"),("Have you used pine comb?","Have you used Pinecone?"),
            ("What is numb pie?","What is NumPy?"),("Have you used sicket learn?","Have you used scikit-learn?"),("Do you know C plus plus?","Do you know C++?"),("What is J S O N?","What is JSON?"),("Open package.json.","Open package.json."),("What is J.T.A.G?","What is JTAG?"),
            ("How does eye squared C work?","How does I2C work?"),("Have you used your aunt?","Have you used UART?"),("Is your aunt well?","Is your aunt well?"),("What is acic?","What is ASIC?"),("Have you used all GM?","Have you used Altium?"),("Have you used very log?","Have you used Verilog?"),
            ("What is very long?","What is Verilog?"),("Was it very long?","Was it very long?"),("Do you know mad lab?","Do you know MATLAB?"),("What is a brown out?","What is a brownout?"),("What is graph QL?","What is GraphQL?"),("Do you know swift movie?","Do you know SwiftUI?"),("Is X code slow?","Is Xcode slow?"),
            ("What is a bee tree?","What is a B-tree?"),("What is CI CD?","What is CI/CD?"),("What is BM 25?","What is BM25?"),("Why web RDC?","Why WebRTC?"),("What is ICD 10?","What is ICD-10?"),("What is in Haynes?","What is NHANES?"),("What is snow med?","What is SNOMED?"),("What is hick picks?","What is HCPCS?"),
            ("How does dig extras algorithm work?","How does Dijkstra's algorithm work?"),("What is a fennec tree?","What is a Fenwick tree?"),("What is levenstein distance?","What is Levenshtein distance?"),("What is a cocks model?","What is a Cox model?"),("Are the cocks awake?","Are the cocks awake?"),
            ("How do wed hooks work?","How do webhooks work?"),("What is a web hook?","What is a webhook?"),("Why a web socket?","Why a WebSocket?"),("Are web sockets slow?","Are WebSockets slow?"),("What is HTDP?","What is HTTP?"),("What is cores?","What is CORS?"),("How many cores?","How many cores?"),
            ("What is o auth?","What is OAuth?"),("Is it on get hub?","Is it on GitHub?"),("What is radis?","What is Redis?"),("Have you used gravena?","Have you used Grafana?"),("What is low ra?","What is LoRA?"),("Do you know java script?","Do you know JavaScript?"),("Why type script?","Why TypeScript?"),
            ("What is an oath?","What is OAuth?"),("Have you used cube needs?","Have you used Kubernetes?"),("What is cooper netties?","What is Kubernetes?"),("Do you use my torch?","Do you use PyTorch?"),
            // Everyday words that sound like a tool.
            ("What do you do if your reviewer is pedantic?","What do you do if your reviewer is pedantic?"),("Have you worked with hooks in React?","Have you worked with hooks in React?"),("The cube needs a new battery.","The cube needs a new battery."),("A Raspberry Pi tests every unit.","A Raspberry Pi tests every unit."),
            ("I left my torch in the car.","I left my torch in the car."),("The label is printed on posters.","The label is printed on posters."),("Dan Haynes runs the lab.","Dan Haynes runs the lab."),("We get hub errors all day.","We get hub errors all day."),("All GM plants have one.","All GM plants have one."),("You take an oath.","You take an oath.")] {
            check(none.read(said) == meant,"heard \(said) → \(none.read(said))")
        }
        for (one,other) in [("Where do you see yourself in 5 years?","Where do you see yourself in five years?"),("Why thirty cases?","Why 30 cases?"),("Why twenty-five?","Why 25?"),("Why ninety one?","Why 91?"),("Is 86% enough?","Is eighty six percent enough?")] {
            check(Engine.key(one) == Engine.key(other),"\(one) = \(other): \(Engine.key(one)), \(Engine.key(other))")
        }
        check(Engine.key("Why one of them?") == "why one of them" && Engine.key("Why two one-page notes?") == "why 2 one page notes" && Engine.key("Why twenty ten times?") == "why 20 10 times","a number and no sum: \(Engine.key("Why two one-page notes?")) \(Engine.key("Why twenty ten times?"))")
        let years = Engine(cards:[],records:[fact("years","Me","Where do you see yourself in five years?",kind:"behavioral"),fact("two","Me","Can you stay for two months?",kind:"behavioral")].map(\.record))
        check(years.suggest("Where do you see yourself in 5 years?").text == "Answer years." && years.suggest("So could you stay for 2 months?").text == "Answer two.","numbers in digits: \(years.suggest("So could you stay for 2 months?").text)")
    }

    /// Each of these is right because of one rule that no other sentence here needs.
    private static func oneEach(_ cards: [Card],_ check: (Bool,String) -> Void) {
        // Requests.
        for (said,asked) in [
            ("I'll hand it over to you for a short introduction.","introduce yourself"),("You could start by walking me through your thesis.","walk me through your thesis"),("If you could walk me through it.","walk me through it"),
            ("I'm curious whether you have used Docker.","have you used docker"),("My question was about the cost.","tell me about the cost"),("I noted down your questions.",nil),("I'd like to go back to what you said.",nil),
            ("I'd love to hear about your thesis, but I don't have much time.",nil),("I'd like to hear how our demo went.",nil),("I'd like to hear how our demo was.",nil),("I'd like to start by diving into your thesis.","tell me about your thesis"),("I like how you split the checks from the model.",nil),("It's impressive how you did that alone.",nil),("I love how it speaks up only once.",nil),
            ("I'd like to know how you split the checks from the model.","how did you split the checks from the model")] as [(String,String?)] {
            check(SpeechRules.invitation(said) == asked,"\(said) asks: \(SpeechRules.invitation(said) ?? "nothing")")
        }
        // Questions without their mark, and sentences that only tell something.
        for words in ["Start with the basics and then walk me through the tests.","Pick the oddest bug and take me through it.","What happened there was it the fan.","What happened, was it the fan.","What made it slow, in the first few weeks.","What if the sensor needs a new part and the line is down.","Any language you like.","Which topics is your team excited about."] {
            check(SpeechRules.isQuestion(words) == !words.hasPrefix("Any"),"\(words) asks: \(SpeechRules.isQuestion(words))")
        }
        for words in ["How many use it depends on the season.","How I see it.","What we do here.","There is a second room, where the noise is.","My colleague Ben, who used to do this.","By which time the line had stopped.","Pick any day you like."] {
            check(!SpeechRules.isQuestion(words),"no question: \(words)")
        }
        check(!SpeechRules.unfinished("Which topics is your team excited about.") && !SpeechRules.unfinished("Tell me about something you're passionate about.") && SpeechRules.aspect("Tell me about a challenge you faced.") == .hardest && SpeechRules.aspect("What was the main result?") == .result && SpeechRules.aspect("What are the key findings?") == .result && SpeechRules.aspect("What is the main takeaway?") == .result,"a whole question, and what it is about")
        // Asking again, and saying it back.
        check(!SpeechRules.unheard("Can I ask a question?") && !SpeechRules.unheard("Could you say that in the meeting?") && !SpeechRules.unheard("Can you run it?"),"nothing to repeat")
        check(SpeechRules.wantsItAgain("What do you mean by that?") && !SpeechRules.wantsItAgain("Do you mean the thesis, or the job?"),"once more in other words, or one of two that I name")
        check(SpeechRules.shortens("What was the hardest part?","What was the hardest part of your internship?") && !SpeechRules.shortens("What was the hardest bug?","What was the hardest part of your internship?"),"the same in fewer words")
        check(SpeechRules.addressed("I'd love to hear about your thesis. It looks great.",names:""),"a request before the last sentence")
        for (said,mine) in [("What I know about your product?",true),("What I did there was the hard part?",nil),("How did I test it when the whole team was away and nobody could tell me what any of the numbers meant?",nil),("You want to know about my thesis?",true)] as [(String,Bool?)] {
            check(SpeechRules.check(said)?.mine == mine,"said back by \(said): \(SpeechRules.check(said)?.question ?? "nothing")")
        }
        check(SpeechRules.check("You want to know about my thesis?")?.question == "Tell me about your thesis." && SpeechRules.repeated("Sorry, my connection dropped for a moment.") == nil &&
              SpeechRules.check("You mean how I tested the") == nil && SpeechRules.repeated("I'd like to hear about your robot's arm.") == "Tell me about your robot's arm.","the question in it")
        check(SpeechRules.alike("Did the payment launch in the warehouse slip in spring?","Did the orange launch in the warehouse slip in spring?") && !SpeechRules.alike("Did the payment launch slip?","Did the orange launch slip?"),"one word of four may be another")
        check(SpeechRules.direct("why the app that worked was slow") == "why the app that worked was slow" && SpeechRules.direct("what it that worked") == "what it that worked" && SpeechRules.direct("What does it cost?") == "What does it cost?","no verb after it")
        // Names by their sound.
        check(Hearing(names:["Lumena","Lumeda"]).read("Tell me about Lumina.") == "Tell me about Lumena." && Hearing(names:["Lumeda","Lumena"]).read("Tell me about Lumina.") == "Tell me about Lumena.","the closest name")
        for (name,known,said) in [("Ohm",[],"Tell me about home."),("CargoTrace",["cargo","trades"],"Tell me about cargo trades.")] as [(String,[String],String)] {
            let words = Set(known.compactMap { Phrasing.root($0) })
            check(Hearing(names:[name],words:words).read(said) == said,"too short, or words that are known: \(Hearing(names:[name],words:words).read(said))")
        }
        check(Hearing.sound(["unique"]) == Hearing.sound(["uneek"]) && Hearing.sound(["lymeda"]) == Hearing.sound(["limeda"]),"what sounds alike")
        // Where an ordinary word is a name.
        for (topic,own,said,named) in [("Shell data internship","data","Tell me about your data.",false),("AI judge paper","paper","Your idea works on paper.",false),("AI judge paper","paper","Your judge paper, please.",true),("Focus app","focus","The camera comes into focus.",false),
                                       ("Focus app","focus","Keep the label in focus.",false),("Focus app","focus","You have to keep the label in focus.",false),("Focus app","focus","Let's get into Focus.",true),("AI judge paper","paper","The feeder goes through the paper.",false),("AI judge paper","paper","Take me through the paper.",true)] {
            check(Naming.names(topic,[own],in:Phrasing.plain(said)) == named,"\(said) names \(topic): \(!named)")
        }

        let records = [fact("orion","Orion robot","Tell me about Orion",asks:["Tell me about your welding agent project","Tell me about your most recent role","Tell me about your painting arm"],kind:"behavioral"),fact("orion-arms","Orion robot","Tell me about arms",kind:"behavioral"),
                       fact("orion-hard","Orion robot","What was the hardest part of Orion?",kind:"behavioral",covers:"hardest"),fact("orion-test","Orion robot","How did you test Orion?",kind:"behavioral",covers:"metric"),fact("orion-failed","Orion robot","Tell me about a time something you built failed",kind:"behavioral"),
                       fact("orion-redo","Orion robot","What would you do differently on Orion?",kind:"behavioral",covers:"redo"),fact("orion-ros","Orion robot","Do you use ROS?",kind:"behavioral"),
                       fact("harbor","Harbor","Tell me about your internship at Harbor",asks:["Tell me about Harbor","Tell me about the ferry app","Tell me about the regatta"],kind:"behavioral"),fact("harbor-hard","Harbor","What was the hardest thing at Harbor?",kind:"behavioral",covers:"hardest"),fact("harbor-test","Harbor","How did you test Harbor?",kind:"behavioral",covers:"metric"),fact("harbor-boats","Harbor","How many boats does the ferry app track?",kind:"behavioral"),
                       fact("judge","AI judge paper","Tell me about your paper",asks:["Tell me about your research"],kind:"behavioral"),fact("judge-result","AI judge paper","What did your paper find?",kind:"behavioral",covers:"result"),
                       fact("mentoring","Me","Tell me about mentoring",kind:"behavioral"),fact("timer","Egg timer","Tell me about Egg timer",kind:"behavioral",covers:"why"),fact("join","Me","Why do you want to work here?",kind:"behavioral"),fact("start","Me","Where would you start?",kind:"behavioral"),fact("grow","Me","What would you like to improve?",kind:"behavioral")].map(\.record)
        let engine = Engine(cards:cards,records:records)
        func turn(_ question:String,_ prior:Turn? = nil,said:[String] = []) -> Turn {
            let lead = engine.leadIn(to:question,said:said,after:prior)
            var turn = Turn(question:question,suggestion:lead.map { engine.suggest(after:$0) } ?? engine.suggest(question,prior:prior))
            turn.place(after:lead?.turn ?? prior,in:engine)
            return turn
        }
        let orion = turn("Tell me about Orion"), harbor = turn("Tell me about Harbor"), code = turn("Write a function that finds the k largest numbers in a list.",orion)
        for (said,prior,asked) in [("I'd like to hear about your paint work at Harbor.",code,"tell me about your paint work at harbor"),("I'd like to know why you want to work here.",code,"why do you want to work here"),("Let's talk about the paint job at Harbor.",nil,"tell me about the paint job at harbor"),
                                   ("Let's talk about mentoring.",orion,"tell me about mentoring"),("Let's talk about parking.",orion,nil),("Let's talk about your egg timer.",orion,"tell me about your egg timer"),("Let's talk about your screen.",nil,nil),("Now your project Harbor.",nil,"tell me about your project harbor")] as [(String,Turn?,String?)] {
            check(engine.invited(said,after:prior) == asked,"\(said) after \(prior?.question ?? "nothing"): \(engine.invited(said,after:prior) ?? "nothing")")
        }
        for (said,topic) in [("I looked at your most recent role.",nil),("We talked about AI before.",nil),("Did you use AI for that?",nil),("I saw your welding agent project.","Orion robot"),("I saw the welding agent project.","Orion robot"),("I tried the ferry app.","Harbor"),("The ferry was late.",nil),("Did you win the regatta?",nil),("The welding was bad.",nil)] as [(String,String?)] {
            check(engine.named(in:said) == topic,"\(said) names \(engine.named(in:said) ?? "nothing")")
        }
        for (question,expected) in [("What is the painting arm about?","orion"),("Can you describe the welding project?","orion"),("What is Orion about?","orion"),("What is research?",""),("What is welding work?",""),("Explain the welding.",""),("Can you describe the arm project?",""),
                                    ("What was the hardest part of your time at Harbor?","harbor-hard"),("What was the hardest part of the Harbor internship?","harbor-hard"),("What was the hardest part at Harbor?","harbor-hard")] {
            let found = engine.suggest(question)
            check(expected.isEmpty ? !found.text.hasPrefix("Answer") : found.text == "Answer \(expected).","\(question) → \(found.text)")
        }
        check(engine.suggest("Where would you begin?",prior:code).generate && engine.suggest("What would you improve?",prior:code).generate,"in the middle of code it means the code")
        for said in ["Pick one and we'll go from there.","What would you do when the fan stops and we can only reach it at night?"] { check(engine.bare(said) == said,"no word about what comes later: \(engine.bare(said))") }
        check(!turn("I want to understand your welding agent project.",orion).suggestion.text.hasPrefix("Answer"),"more than what I have just said")
        // They name my work before the question, in the same sentence.
        for (question,expected) in [
            ("Going back to Harbor, how did you test it?","harbor-test"),("Going back to your internship at Harbor, what was the hardest part?","harbor-hard"),("Back to Harbor for a second, how did you test it?","harbor-test"),("At Harbor, what was the hardest part?","harbor-hard"),
            ("You mentioned Harbor, how did you test it?","harbor-test"),("So for the Harbor project, how did you test it?","harbor-test"),("Speaking of the ferry app, how did you test it?","harbor-test"),("Going back to your paper, what was the main result?","judge-result"),("Coming back to your work at Harbor, how did you test it?","harbor-test"),
            // The first half says when, where or with what, and belongs to the question.
            ("With ten times more ships at Harbor, what breaks?",""),("If Harbor had closed, what would you have done?",""),("In a small team, how do you decide who does what?",""),("Before Harbor, how did you test it?",""),("For the ships at Harbor, how did you test it?",""),("Besides Harbor, what was the hardest part?",""),("And your ferry app, what was the hardest part?","harbor-hard"),("For a new colleague, what is hard in the first week?","")] {
            let found = turn(question,orion).suggestion
            check(expected.isEmpty ? !found.text.hasPrefix("Answer") : found.text == "Answer \(expected).","\(question) → \(found.text)")
        }
        // What they say between two questions.
        let warm = "A board fails only when it is warm."
        for (said,question,expected) in [
            (["Suppose it fails."],"How would you test it?",""),(["Suppose you had two days for it."],"How would you test it?",""),([warm],"Tell me about a time when something you built failed.","orion-failed"),([warm],"How would you test it?",""),
            (["I like that you kept a person in the loop."],"What was the hardest part?","orion-hard"),(["It's great that you test every weld."],"What was the hardest part?","orion-hard"),(["I like how it stops when somebody comes close."],"How would you test it?","orion-test"),(["I like that you kept a person in the loop."],"What would you improve?","orion-redo"),
            (["I like that you kept a person in the loop, because our line has nobody at night."],"How would you test it?",""),(["We'll get to Harbor after that."],"How did you test it?","orion-test"),(["Then we'll look at Harbor."],"How did you test it?","harbor-test"),
            (["I looked at Harbor after that."],"How did you test it?","harbor-test")] {
            let found = turn(question,orion,said:said).suggestion
            check(expected.isEmpty ? !found.text.hasPrefix("Answer") : found.text == "Answer \(expected).","\(said) \(question) → \(found.text)")
        }
        let described = turn("How would you test it?",orion,said:[warm]), compared = turn("How does Orion compare with that board?",described)
        for (said,question,expected) in [(["Okay, back to Orion."],"How would you test it?","orion-test"),(["Okay, back to your project."],"How do you know it works?","orion-test"),([],"What was the hardest part of your ferry app?","harbor-hard"),([],"How many boats can the ferry app track?","harbor-boats"),([],"Do you know ROS?","orion-ros")] {
            check(turn(question,described,said:said).suggestion.text == "Answer \(expected).","\(said) \(question) after a description → \(turn(question,described,said:said).suggestion.text)")
        }
        check(turn("What was hard about the ferry app?",orion).suggestion.text == "Answer harbor-hard." && turn("Tell me about the hardest thing at Harbor.",orion).suggestion.text == "Answer harbor-hard.","another piece of work by another name")
        check(described.theirs && !compared.theirs && compared.about == "Orion robot" && harbor.about == "Harbor","a question that names my work is about my work")
    }
    /// The recognizer may write a full stop after a question.
    private static func unmarked(_ check: (Bool,String) -> Void) {
        for words in [
            "Is the paper online.","So is Harbor online.","Did you test it.","Did 3 people test it.","Was there a leak.","Won't that be slow.","Isn't it slow.","Do people use it.","Have you tried it.","Had they tried it.","Can't you cache it.","The deadline is Friday, is that okay.",
            "At what point.","For how long.","From whom.","In which order.","Any limits.","Okay, any limits.","Anything else.","Anything you'd change.","Ever used it at work.","Heard of Harbor.","Got anything newer.","Redis versus Postgres.","Threads vs. processes.",
            "Can people edit it.","Will it scale.","Name one weakness.","For this one, name a weakness.","Please estimate the cost.","List all your tools.","Walk through it, and then tell me how it ends.","Check whether the list is empty.","Check if the list is sorted.",
            // These begin like something they only tell.
            "What if the disk is full.","What about the tests.","How come.","Why Python, a language that is slow.","Which part of it do you enjoy, day to day at work.","What work is left.","What works best for you.","What changed after that.","Who says it is slow.",
            "Between a list and a set, which is faster.","We can take Redis or Postgres, which is faster.","In your group, who was deciding the priorities.","I type a word, which code wins.","If a bad board ships, who answers for it.","It failed twice, so who fixed it.",
            "What I want to know is who built it.","What I'm curious about is the testing.","What I don't understand is why you left.","When a board fails, what do you check first.","When I look at your resume, I wonder what you like most.","What made those 90,000 rows hard.",
            "Which costs more, a false alarm or a missed defect.","How we could make it faster.","How we can reach you.","What tells you the answer is right.","Which part of it at work was hard.","Who decides whether it is good enough.","Who am I talking to.","When it makes sense to use an index.",
            // Or in the order of a statement.
            "Your role was what exactly.","And you used which database.","You tested it how often.","It took how many weeks.","You built it alone, right.","You have some experience with C, I guess."] {
            check(SpeechRules.isQuestion(words),"a question without its mark: \(words)")
        }
        for words in [
            "Will do.","Was a pleasure.","Is a bit late here.","Does the trick.","Was the same for me.","Isn't that great.","Should the line drop, just call back.","Were it Friday, we would wait.","Can I just say that I liked it.","Can everybody see the screen.","Could everybody hear me.",
            "The server runs on it, and so does the app.","And so is the app.","First I write down what I know, list the causes, and test them.","It means deciding what the model sees, and in which form.","Check the link.","List comprehensions are short.","Name tags are over there.",
            "Any of these.","Any day works.","Any time.","Any help counts.","Anything works.","Ever since we met.","At what I do.","In which case we wait.","The red one versus the other one in the box over there.","Then we show the guests around.",
            // What they tell about themselves, the team or the work.
            "When I joined, we had no tests at all.","When a board fails, the whole team looks at it.","When it breaks, we know.","Why that is, nobody knows.","Where I sit, it is quiet.","How I see it, tests come first.","When people join they get a week to read.",
            "What we do here is mostly review.","What my team needs is somebody who asks.","How the boards get tested is my job.","Which team you join is decided later.","How fast you learn matters more to us.","Who gets the ticket depends on the day.","What happened was that the fan had stopped.",
            "What is great is that people speak up.","What was hard was the timing.","It's a small team, which is nice.","My manager, who used to run the lab, is on holiday.","In the lab, which is downstairs, we keep the old boards.","There is a second lab, where we keep the older boards.",
            "If it closes from the sides, the edges come late, which is called jitter.","We moved the queue, which took a week.","What a day.","How time flies.","Who knows.","Who knows what comes next.","Build times are our biggest headache.","Give me a second to find my notes.","Find me on the third floor.","Tell me when you can't hear me.",
            "That was when.","They told us how much.","You know how long.","It doesn't matter how many.","The system controls who may do what.","You'll be fine, no worries."] {
            check(!SpeechRules.isQuestion(words),"no question: \(words)")
        }
        for (words,open) in [
            ("Can you tell me about your",true),("What is the difference with",true),("What is the reason for",true),("What did you",true),("Tell me about a",true),("What are you trying to",true),("Why did you.",true),("What is a good thing about.",true),
            ("Tell me about a project you're proud of.",false),("Why should we hire you.",false),("What did you build it with.",false),("How big was the data set you worked with.",false),("How do you deal with.",true),("Who did you make it for.",false),("What was it about.",false),("Who did you talk to.",false),("What are you looking for.",false),
            ("What are you passionate about.",false),("Tell me about somebody you disagreed with.",false),("What did you contribute to.",false),("Tell me about a project you're proud of",true),("Tell me about something you contributed to.",false),("What is the difference with.",true),("What is the reason for.",true),("What are you trying to.",true)] {
            check(SpeechRules.unfinished(words) == open,"\(words) breaks off: \(open)")
        }
    }

    private static func spoken(_ check: (Bool,String) -> Void) {
        for (words,answer) in [
            ("Hi, thanks for joining. Can you hear me okay?","I can hear you."),("Can you hear me?","I can hear you."),("Hello! Is my audio okay?","I can hear you."),("Hi Alex, how are you?","Thanks for asking!"),
            ("Good morning. How's it going today?","Thanks for asking!"),("How are you doing?","Thanks for asking!"),("Great, and how has your week been so far?","It’s going well"),
            ("Hi! How have you been?","I’ve been well"),("Great. Are you ready to start?","Yes, I’m ready"),("Okay, shall we get started?","Yes, I’m ready"),("Is this still a good time for you?","Yes, I’m ready"),
            ("Could you speak up a little, please?","Sure. Is this better?"),("Sorry, can you talk a bit louder?","Sure. Is this better?"),("Would you mind speaking more slowly?","Of course, I’ll slow down."),("Can you slow down a bit?","Of course"),
            ("Okay, could you share your screen for us?","Sure, give me a second."),("Can you turn your camera on?","Sure, give me a second."),
            ("Could you share your screen and walk me through the code?",""),("Can you see my screen?",""),("Would you speak up when a colleague is wrong?",""),("How would you slow down the arm?",""),
            ("Are you ready to lead a team?",""),("Is this a good time complexity?",""),("Shall we use a queue?",""),("How are things stored on disk?",""),
            ("How are you going to test it?",""),("Can you hear the difference between the two codecs?",""),("How are you? Tell me about yourself.",""),("How was your internship?",""),("Hi, what is a heap?",""),("Is the audio stream compressed?","")] {
            let said = SpeechRules.smallAnswer(words)
            check(answer.isEmpty ? said == nil : said?.hasPrefix(answer) == true,"\(words) → \(said ?? "no small talk")")
        }
        // The clock on this Mac knows what time it is here.
        let zone = TimeZone(identifier:"America/New_York")!, evening = Date(timeIntervalSince1970:1_767_056_100)
        for (words,later,answer) in [
            ("What time is it there?",0,"It’s about 8 in the evening here."),("Hi! So what time is it for you right now?",3600,"It’s about 9 at night here."),("What time is it in New York?",16 * 3600,"It’s about 12 in the afternoon here."),
            ("Is it late over there?",13 * 3600,"It’s about 9 in the morning here."),("What time is it in London?",0,""),("What time is it?",0,""),("How long is it for you?",0,"")] {
            let said = SpeechRules.smallAnswer(words,at:evening.addingTimeInterval(TimeInterval(later)),in:zone)
            check(said ?? "" == answer,"\(words) → \(said ?? "no small talk")")
        }
        for (question,kind) in [
            ("Okay let's do a bit of coding. Can you write something that gives me the yield per station?",Kind.coding),("Could you quickly write a small script for that?",.coding),("Let's try some coding.",.coding),
            ("Did you write the code in these projects yourself?",.behavioral),("Who wrote the code?",.behavioral),("Have you ever written the tests first?",.behavioral),
            ("Can you write down your plan for the first month?",.technical),("How would you write an email to a supplier?",.technical),
            // The name of a language makes a task of a request, and of nothing else.
            ("Give me a Python function that reverses a string.",.coding),("Could you do that in Python, with a function that takes a list?",.coding),("So how would you code that in Java?",.coding),("Solve it. You can use Python.",.coding),
            ("What I'd like you to do is solve this in Python.",.coding),("How does a Python function return two values?",.technical),("What is a window function in SQL?",.technical),("Can you explain how a Python program starts?",.technical),
            ("How would you speed up a slow Python script?",.technical),("I need to read fifty instruments at once from one Python program. Threads, processes or asyncio?",.technical),
            ("Let's say you have a Java program that runs out of memory. What do you do?",.technical),("How much Python code have you written?",.behavioral),("When did you last write any Java?",.behavioral)] {
            check(SpeechRules.classify(Engine.canonical(question),raw:question) == kind,"\(question) is \(SpeechRules.classify(Engine.canonical(question),raw:question))")
        }
        for words in ["Tell me about yourself and what you've been working on.","Great. So let's start with a quick introduction. Tell me a bit about yourself and what you've been working on.","Could you introduce yourself and maybe also your background?","Tell me about yourself and where you are now.",
                      "Introduce yourself in one or two minutes, please.","Could you please take two minutes to introduce yourself?","Could you give us a one minute introduction of yourself?","Tell us who you are and what you do.","Can you introduce yourself in a few sentences?"] {
            check(SpeechRules.personalIntro(Engine.canonical(words)),"an introduction: \(words)")
        }
        for words in ["Tell me about yourself and why you left Acme.","Tell me about yourself and the robot arm."] { check(!SpeechRules.personalIntro(Engine.canonical(words)),"more than an introduction: \(words)") }
        check(SpeechRules.partOfIntro("and maybe what you're studying") && !SpeechRules.partOfIntro("what you would change"),"what every introduction covers")
        check(SpeechRules.direct("why you want to work here") == "why do you want to work here" && SpeechRules.direct("what you are proud of") == "what are you proud of" && SpeechRules.direct("Why do birds sing?") == "Why do birds sing?","a question inside a sentence")
        // The same question in fewer words, and another one that has some of its words.
        for (said,question,same) in [("So what was the hardest part?","What was the hardest part of your internship?",true),("How accurate was it?","How accurate was the scanner at Harbor?",true),("What was the hardest part of your internship?","What was the hardest part of your Harbor internship?",true),
                                     ("How did you test it?","How did you test it?",true),("What is a deadlock?","What is a deadlock and how do you avoid it?",true),("How would you test it?","How would you test a login page?",true),
                                     ("What is Harbor?","What is the hardest bug in Harbor?",false),("What did you learn?","What was the hardest part?",false),("How did you build Harbor?","How did you test Harbor?",false),("How did you test Orion?","How did you test Harbor?",false),
                                     ("Why?","Why did you build Harbor?",false),("What is a process?","What is the difference between a process and a thread?",false),("How did you test it at night?","How did you test it?",false),("And how would you test that?","How would you test it?",false),("What was the hardest part of that?","What was the hardest part of Harbor?",true)] {
            check(SpeechRules.shortens(said,question) == same,"\(said) \(same ? "is" : "is not") \(question)")
        }
        // Only while they have named and described nothing else since.
        for (between,same) in [([],true),([(.other,"Sure.")],true),([(.other,"Sorry, the line broke.")],true),([(.other,"How did you test?")],true),([(.other,"How did you taste Harbor?")],true),([(.mine,"By hand, on forty ships.")],true),([(.practice,"So you're asking how I tested it?")],true),
                               ([(.other,"So, back at Orion.")],false),([(.other,"Our line has forty stations.")],false),([(.other,"Our camera sees scratches that are none.")],false),([(.other,"My camera is off, sorry.")],true),([(.other,"Sure."),(.other,"Our line has forty stations.")],false)] as [([(Voice,String)],Bool)] {
            let first = Line(.other,"How did you test Harbor?"), last = Line(.other,"How did you test it?")
            var talk = Dialogue()
            for line in [first] + between.map({ Line($0.0,$0.1) }) + [last] { talk.append(line) }
            check(talk.staysWith(first.text,from:first.id,to:last.id) == same,"\(between.map { $0.1 }) \(same ? "changes nothing" : "is about something else")")
        }
        for (said,cue) in [("One more thing.",SpeechRules.Cue.none),("Okay, one more thing.",.none),("One more thing, the list can be empty.",.addendum),("One constraint.",.none),("One constraint, it has to run offline.",.addendum)] {
            check(SpeechRules.cue(said,prior:"Tell me about Harbor",kind:.behavioral) == cue,"\(said) is \(cue)")
        }
        // One side of it, and the whole of it.
        for (question,thing) in [("What is Harbor written in?",nil),("What was Harbor built with?",nil),("What is Harbor?","harbor"),("Can you describe your work at Harbor?","your work at harbor"),("Tell me what you worked on.",nil)] as [(String,String?)] {
            check(thing == nil && question.hasPrefix("Tell") || SpeechRules.overview(question) == thing,"\(question) wants \(SpeechRules.overview(question) ?? "no overview")")
        }
        for words in ["What about a heap?","How about the cost?","Or a queue?","A heap?","Like Redis?"] { check(SpeechRules.aside(words),"about the answer on screen: \(words)") }
        for words in ["What is a heap?","Why Redis?","Tell me about yourself","The robot arm can lift three kilos, right?"] { check(!SpeechRules.aside(words),"a question of its own: \(words)") }
        // An introduction and another question in one breath.
        let both = Engine(cards:[],records:[fact("intro","Me","Tell me about yourself",kind:"behavioral"),fact("here","Me","Why do you want to work here?",kind:"behavioral")].map(\.record))
        check(both.suggest("Tell me about yourself and why you want to work here.").text == "Answer intro.\n\nAnswer here." && both.suggest("Tell me about yourself and what you've been working on.").text == "Answer intro." &&
              both.suggest("Tell me about yourself and why you left Acme.").generate,"one answer or two")
        // A long wording may end in "it", because it says before what it means.
        let long = "When the gripper picks up a tomato, how does it know when to stop squeezing it?"
        check(fact("long","Robot","How does the gripper stop?",asks:[long]).usable && !fact("short","Robot","How does the gripper stop?",asks:["How does the gripper stop it?"]).usable,"a wording that ends in \"it\"")
    }

    /// My voice is known from its loudness, before the first word has been recognized.
    private static func loudness(_ check: (Bool,String) -> Void) {
        let start = Date(timeIntervalSince1970:1000)
        func hears(_ levels:[Float],since:Double = 0) -> Bool {
            var mine = Loudness()
            for (i,level) in levels.enumerated() { mine.add(level,at:start + Double(i + 1) / 10) }
            return mine.spoke(since:start + since)
        }
        let room = [Float](repeating:0.004,count:20)
        for (levels,since,expected,label) in [
            (room,0.0,false,"a quiet room"),(room + [0.2,0.005,0.15,0.1],0.0,true,"a few words"),(room + [0.4,0.004,0.004],0.0,false,"a click"),([Float](repeating:0.08,count:40),0.0,false,"a fan next to me"),
            ([Float](repeating:0.03,count:20) + [0.3,0.25,0.3],0.0,true,"words next to a fan"),(room + [0.2,0.2,0.2] + room,2.35,false,"words from before"),(room + [0.018,0.018,0.018,0.018],0.0,false,"rustling"),([],0.0,false,"nothing yet"),
            (room + (0..<60).map { $0 % 4 == 0 ? 0.006 : 0.2 },6.0,true,"still talking after six seconds"),
            // Keys are clicks, one after the other. A word is loud for longer.
            (room + (0..<60).map { $0 % 20 == 0 ? 0.3 : 0.004 },0.0,false,"three keys"),(room + (0..<30).map { $0 % 3 == 0 ? 0.3 : 0.004 },0.0,false,"fast typing"),(room + [0.2,0.005,0.004,0.004,0.2,0.2,0.2],0.0,true,"a click and then a word")] {
            check(hears(levels,since:since) == expected,"\(label): \(!expected)")
        }
    }

    /// The model may name a prepared answer instead of writing one.
    private static func choice(_ check: (Bool,String) -> Void) {
        let one = fact("one","T","What is one?","The first answer.").record, two = fact("two","T","What is two?","The second answer.").record, three = fact("three","T","What is three?","The third answer.").record
        let known = ["A1":one,"A12":two,"A3":three]
        for (text,streaming,expected,used) in [
            ("[[A1]]",false,"The first answer.",1),("[[ A12 ]]",false,"The second answer.",1),("[[A1]] [[A12]]",false,"The first answer.\n\nThe second answer.",2),("[[A1]][[A12]][[A3]]",false,"The first answer.\n\nThe second answer.",2),
            ("[[A1]] [[A1]]",false,"The first answer.",1),("[[A1]]\nAnd it still runs.",false,"The first answer.\n\nAnd it still runs.",1),("[[A99]]",false,"",0),("[[A99]] I would check it.",false,"I would check it.",0),
            // Half an id never shows while it arrives.
            ("[",true,"",0),("[[",true,"",0),("[[A",true,"",0),("[[A1",true,"",0),("[[A1]",true,"",0),("[[A1]] And [[A1",true,"The first answer.\n\nAnd",1),("I take items[0",true,"I take items[0",0),("I take items[0]",false,"I take items[0]",0),
            // Other ways to write an id, each on a line of its own.
            ("[[A1, A12]]",false,"The first answer.\n\nThe second answer.",2),("[A1]",false,"The first answer.",1),("[[A1]",false,"The first answer.",1),("[[A1: What is one?]]",false,"The first answer.",1),
            ("[[A1 “What is one?”]]",false,"The first answer.",1),("[[A1] and [A12]]",false,"The first answer.\n\nThe second answer.",2),("[A1][A12]",false,"The first answer.\n\nThe second answer.",2),("Sure.\n[A12]\nThat is all.",false,"Sure.\n\nThe second answer.\n\nThat is all.",1),("[[A1 and A12]]",false,"The first answer.\n\nThe second answer.",2),
            ("[[A99, A1]]",false,"The first answer.",1),("[A1",true,"",0),("[[A1, A1",true,"",0),("[[A1: What is",true,"",0),("[A",true,"",0),
            ("[A12]\nThen [[A1]]",false,"The second answer.\n\nThen\n\nThe first answer.",2),("[[A1]] is what I'd say.",false,"The first answer.\n\nis what I'd say.",1),("[[A1, A12]] And more.",false,"The first answer.\n\nThe second answer.\n\nAnd more.",2),
            // A bracket that never closes. It counts once nothing more can arrive.
            ("[A1]",true,"",0),("[A1]\nIt",true,"The first answer.\n\nIt",1),("[[A1: What is one?",false,"The first answer.",1),("[A1",false,"The first answer.",1),("[[A1.",false,"The first answer.",1),("I would check it.\n[[A",false,"I would check it.",0),("[[",false,"",0),
            // A label, a list or a formula that only looks like an id.
            ("[A1] All data fits in memory.",false,"[A1] All data fits in memory.",0),("[A1] All data",true,"[A1] All data",0),("[A1] + [B1] gives the sum.",false,"[A1] + [B1] gives the sum.",0),("[a1, a2] is split first.",false,"[a1, a2] is split first.",0),
            ("[[a1, a12], [a3, a12]]",false,"[[a1, a12], [a3, a12]]",0),("[A1, A12, A3]",false,"[A1, A12, A3]",0),
            // More than two in one bracket. The first two are enough.
            ("[[A1, A12, A3]]",false,"The first answer.\n\nThe second answer.",2),("[[A3, A99, A1, A12]]",false,"The third answer.\n\nThe first answer.",2),("[A1] first.\n[A12]",false,"[A1] first.\n\nThe second answer.",1),
            // A list with its bracket on a line of its own, in a block of code or not.
            ("It returns a list.\n```json\n[\n  {\"id\": 1}\n]\n```\nThat is all.",true,"It returns a list.\n```json\n[\n  {\"id\": 1}\n]\n```\nThat is all.",0),("```python\nx = [",true,"```python\nx = [",0),("```python\nmerge(\n[\n",true,"```python\nmerge(\n[",0),
            ("Take\n[\n1, 2\n]\nand stop.",true,"Take\n[\n1, 2\n]\nand stop.",0),("Take\n[",true,"Take",0),("Take\n[",false,"Take\n[",0),("```\n[[A1]]\n```\n[[A12]]",false,"```\n[[A1]]\n```\n\nThe second answer.",1),
            // The same letters in a sentence or in a program are something else.
            ("Look at [a1] in the matrix.",false,"Look at [a1] in the matrix.",0),("The matrix is [[a11, a12], [a21, a22]].",false,"The matrix is [[a11, a12], [a21, a22]].",0),
            ("```python\n[a1]\n[[a11, a12], [a21, a22]]\n```",false,"```python\n[a1]\n[[a11, a12], [a21, a22]]\n```",0),("[Alex] said so.",false,"[Alex] said so.",0),("[A note]",true,"[A note]",0),
            ("x = [[1, 2], [3]]",false,"x = [[1, 2], [3]]",0),("Plain text.",true,"Plain text.",0)] {
            let filled = Choice.fill(text,from:known,streaming:streaming)
            check(filled.text == expected && filled.used.count == used,"\(text) → \(filled.text), \(filled.used.count) used")
        }
        // Without a library nothing has a number, so one that the model writes all the same means nothing.
        for (text,left) in [("[[A1]]",""),("It was hard. [[A10]]","It was hard."),("Row [A1] is empty.","Row [A1] is empty."),("```python\nx = [[A1]]\n```","```python\nx = [[A1]]\n```"),("A list [1, 2] stays.","A list [1, 2] stays.")] {
            check(Choice.fill(text,from:[:]).text == left && Choice.fill(text,from:[:]).used.isEmpty,"without a library: \(text) → \(Choice.fill(text,from:[:]).text)")
        }
        let asked = Choice.request(near:[("A12","What is two?")])
        check(asked.contains("[[A0]]") && asked.contains("A12 “What is two?”") && !Choice.request(near:[]).contains("Closest"),"what the model is told")
    }
}
