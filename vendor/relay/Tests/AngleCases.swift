import Foundation

/// What people say in the middle of an answer, and what Relay should make of it.
/// Each line: the words, the cue, the kind of question, the angle. "-" means none, "*" means it does not matter.
enum AngleCases {
    static let code = "Given an array of integers and a target, return the two indices that add up to it."
    static let design = "How would you design a system that collects test logs from many stations?"
    static let number = "How did the query go from 380 to 1.8 milliseconds?"
    static let table: [(String,String?,Kind?,[(String,String,String,String)])] = [
     ("code",code,.coding,[
      ("What's the time complexity?","question","Coding","cost"),("What is the time complexity of that?","question","Coding","cost"),("time complexity?","question","Coding","cost"),
      ("And the space complexity?","question","Coding","cost"),("Sorry, what's the time complexity here?","question","Coding","cost"),("Wait, why a hash map?","question","Coding","detail"),
      ("Can you do better than n squared?","question","Coding","-"),("Is there a way to do it in one pass?","question","Coding","-"),("Can you use recursion?","question","Coding","-"),("What if the array is sorted?","question","Coding","edge"),
      ("What if there are duplicates?","question","Coding","edge"),("What happens with an empty array?","question","Coding","edge"),("How would you test it?","question","Coding","detail"),
      ("You could use a heap here.","addendum","Coding","hint"),("Hint, think about using two pointers.","addendum","Coding","hint"),("Try using two pointers.","addendum","Coding","hint"),
      ("Think about what happens when the list is empty.","addendum","Coding","hint"),("Can you do it in place?","question","Coding","-"),("Is that really constant time?","question","Coding","cost"),
      ("Are you sure that's correct?","question","Coding","doubt"),("Does that handle negative numbers?","question","Coding","edge"),("Why not just sort it first?","question","Coding","detail"),
      ("What's the worst case?","question","Coding","cost"),("How much memory does that use?","question","Coding","cost"),("Walk me through your code.","question","Coding","detail"),
      ("Assume the input doesn't fit in memory.","addendum","*","*"),("Hold on, what does line five do?","question","Coding","detail"),("What is that variable for?","question","Coding","detail"),
      ("Could you write a test for it?","question","Coding","-"),("So what's the big O?","question","Coding","cost"),("What's the runtime?","question","Coding","cost"),("Is it stable?","question","Coding","detail"),
      ("Not quite.","addendum","Coding","hint"),("There's a bug on line three.","addendum","Coding","hint"),("You forgot the empty case.","addendum","Coding","hint"),("That won't work if the list is empty.","addendum","Coding","hint"),
      ("Have you considered using a heap?","question","Coding","-"),("Could a heap help here?","question","Coding","-"),("Is there a better data structure for this?","question","Coding","-"),
      ("Why did you choose computer science?","question","*","-"),("What is a hash map?","question","Technical","-"),("How does a hash map work?","question","Technical","-"),
      ("Tell me about a time you disagreed with a teammate.","question","Behavioral","-"),("What was your role at Shell?","question","Behavioral","-"),("How big is the team?","question","*","-"),
      ("You can use any language you like.","none","*","-"),("Take your time.","none","*","-"),("You can take a minute to think about it.","none","*","-"),("Okay.","backchannel","*","-"),
      ("Now implement a rate limiter.","question","Coding","-"),("Next question, what is a deadlock?","question","Technical","-"),("Sorry, I didn't follow that.","question","Coding","again"),("Can you explain that again?","question","Coding","again"),
      ("Before you go on, what's the runtime of that?","question","Coding","cost"),("What does the inner loop do?","question","Coding","detail"),("Now do it without recursion.","*","Coding","-"),
      ("How did you get O of n?","question","Coding","cost"),("What would you change if the log had a million lines?","question","Coding","*"),("And what if two lines have the same time?","question","Coding","*")]),
     ("design",design,.design,[
      ("How would you store the logs?","question","System Design","detail"),("What happens if a station goes offline?","question","System Design","detail"),("How do you handle duplicates?","question","System Design","detail"),
      ("Why Postgres and not a queue?","question","System Design","detail"),("What would you do at a hundred times the load?","question","System Design","detail"),("How do you know it works?","question","*","*"),
      ("Go one level deeper on the ingestion part.","question","System Design","detail"),("What exactly do you store per test?","question","System Design","detail"),("Where does that break?","question","System Design","detail"),
      ("And how would you find the root cause?","question","System Design","detail"),("You could also put a queue in front of it.","addendum","System Design","hint"),("Can you write the code for the scheduler?","question","Coding","-"),
      ("What is a message queue?","question","Technical","-"),("Tell me about a conflict in your team.","question","Behavioral","-"),("That sounds expensive.","none","*","-"),
      ("I'd like to understand the retry logic.","question","System Design","*"),("What's your biggest weakness?","question","Behavioral","-"),("When can you start?","question","*","*")]),
     ("number",number,.technical,[
      ("That seems too good to be true.","question","*","doubt"),("That number doesn't sound right.","question","*","doubt"),("Is that realistic?","question","*","doubt"),
      ("380 milliseconds sounds slow for that.","question","*","doubt"),("How is that possible?","question","*","doubt"),("Are you sure about that number?","question","*","doubt"),
      ("That's a big jump.","question","*","doubt"),("I find that hard to believe.","question","*","doubt"),("Who measured that?","question","*","doubt"),("How did you measure it?","question","*","*"),
      ("Isn't 380 milliseconds fine already?","question","*","doubt"),("98 percent sounds very high.","question","*","doubt"),("Why is it so low at the start?","question","*","doubt"),("Only 40 notes?","question","*","doubt"),
      ("Isn't that a tiny sample?","question","*","doubt"),("Did you just overfit to your own test?","question","*","doubt"),("So you tested your own tool on your own data?","question","*","doubt"),
      ("Really?","question","*","doubt"),("That sounds good.","backchannel","*","-"),("That sounds good to me.","none","*","-"),("Sounds great, thanks.","backchannel","*","-"),("I'm not sure I believe that.","question","*","doubt"),
      ("That's a small team.","none","*","-"),("That looks great.","none","*","-"),("It looks like we have five minutes left.","none","*","-"),("What do you think about our product?","question","*","-"),
      ("I'm sure you did a great job.","none","*","-"),("How does a trigram index work?","question","*","*"),("I'm not sure how much time we have left.","none","*","-"),("I'm sorry, I'm a bit confused.","question","*","again")]),
     ("new",nil,nil,[
      ("Implement a notification service for ten million users.","question","System Design","-"),("How would you implement a chat application?","question","System Design","-"),("Implement an LRU cache.","question","Coding","-"),
      ("Implement a rate limiter.","question","Coding","-"),("Build a log ingestion pipeline.","question","System Design","-"),("Write a function that parses a log line.","question","Coding","-"),
      ("Write a program that counts failures per test.","question","Coding","-"),("Create a dashboard for test failures.","question","System Design","-"),("Implement a job scheduler that runs across many machines.","question","System Design","-"),
      ("Design an in-memory file system.","question","System Design","-"),("Implement an in-memory file system.","question","Coding","-"),("Create a function that merges two sorted lists.","question","Coding","-"),
      ("Implement a key value store with get and set.","question","Coding","-"),("Tell me about the monitoring platform you built.","question","Behavioral","-"),("Write a class for a parking lot.","question","Coding","-"),
      ("Write a SQL query that finds failed tests.","question","Coding","-"),("Did you build the dashboard yourself?","question","*","-"),("How did you build the data pipeline at Shell?","question","Behavioral","-"),
      ("Implement a search service in Python with a function search(query).","question","Coding","-"),("That seems too good to be true.","none","*","-"),("Not quite.","none","*","-"),("Let's talk about your time at Shell.","question","*","-")]),
    ]
    /// Said in the middle of an answer without wanting anything from me.
    static let said: [(Kind,[String])] = [
     (.coding,[
      "Just one more question.","Just one second.","Just a few more questions and then you can ask yours.","Only five minutes left.","Good luck with the rest of your interviews.","Good luck!",
      "Let me know if I'm going too fast.","Stop me if I'm going too fast.","Let me know if that doesn't make sense.","Feel free to ask if anything doesn't make sense.",
      "Sorry, my connection seems slow today.","I'm not sure if you can see my screen.","I'm not sure you can hear me.","There's a problem with my audio.",
      "I think there's an issue with your microphone.","Sorry, I didn't catch your name.","I don't see your screen yet.","I don't see your code yet.","Don't feel like you have to finish it.",
      "You don't need to worry about running the code.","Almost done, one more thing.","Feel free to come up with your own examples.","It's too bad we don't have more time.",
      "We don't want to spend too much time on this.","I'd like to get started with the next part.","That looks good to me.","You're close to the end of the hour.",
      "You can keep the array in memory, that's fine.","There's a typo in the prompt, ignore that.","We could spend the rest of the time on a database question.",
      "We can start with an array problem.","Keep going, you're doing great.","I'm surprised how fast you did that."]),
     (.behavioral,["I'm a little lost in my own notes, give me a second.",
      "Just one more question.","Just one more question about that.","Good luck with everything.","Best of luck.","I'm not sure what the next question should be.",
      "I'm not sure about the exact start date.","I'm not sure if they told you, but this is a hybrid role.","I'm not sure if HR mentioned it, the interview is forty five minutes.",
      "That's a huge improvement, nice work.","It looks a bit slow on my side, the video.","Your video looks a bit off.","I didn't get the chance to read your resume.",
      "I don't see that on your resume.","I didn't see your GitHub link.","I got lost trying to find the link, sorry.","I'm not sure I'm the right person to answer that.",
      "I'm not sure that's something I can share.","I'm sure you've been asked this already.","Our office is a bit small but the team is great.","The team is small, so it feels fast.",
      "It's a startup, so things feel very fast.","Shell is a big company and sometimes it feels slow."]),
    ]
    /// Asked in the middle of an answer, but about something else. None of these is a remark about the answer on screen.
    static let fresh: [(Kind,[String])] = [
     (.coding,[
      "Why are you interested in robotics?","Why are you interested in us?","So why are you interested in this field?","What makes you unique?",
      "How do you handle several deadlines at the same time?","How long do you plan to stay in Canada?","How long would it take you to get up to speed?","How much time do you need?",
      "How much time do you usually spend on testing?","Can you explain how garbage collection works in Python?","Explain the CAP theorem.","Can you explain the difference between TCP and UDP?",
      "Explain the difference between a process and a thread.","Walk me through what happens when you type a URL into a browser.","Talk me through how HTTPS works.",
      "How does the event loop work in JavaScript?","How does the GIL affect threading in Python?","What does REST stand for?","What does idempotent mean?","What is polymorphism used for?",
      "What does the volatile keyword do?","What do you do for fun?","What does your ideal day look like?","Is this your first interview?","Is that your real background?",
      "Is it okay if we switch to a design question?","Why is Python slower than C++?","What are you optimizing for in your next job?","Do you have any questions for me?","What is overfitting?",
      "How do you prevent overfitting?","Are you comfortable with SQL?","Are you confident in C++?","Could you walk me through a bug you fixed recently?","What was the last thing you learned?",
      "What's the last book you read?","What was the first thing you built?","When was the last time you were wrong about something?","What does good code mean to you?",
      "How do you test your code at Shell?","What is the hardest bug you ever fixed?","What would your friends say about you?","Is it possible to do it in constant time?",
      "Is it possible to do it in O(1)?","What if I gave you a stream instead of an array?","What is a race condition?","How would you debug a memory leak?",
      "What happens when two threads write to the same variable?","What's the difference between a list and a tuple?","Explain polymorphism.","What is the last step in your debugging process?",
      "Why should I pick you?","Why software engineering?","Why this role?","Is there anything you'd like to ask me?","What's your GPA?","Are you graduating this year?","How are you with SQL?",
      "Any questions for me?"]),
     (.design,[
      "Do you have any questions for me?","Do you have any questions for us?","What questions do you have for me?","Any questions for me?","How do you handle conflict?",
      "How do you handle pressure?","What motivates you?","How do you prioritize your work?","What do you do when you disagree with someone?","Are you authorized to work in Canada?",
      "Why are you interested in us?","Why should we hire you?","Why do you want to work here?","What do you know about us?","Where do you see yourself in five years?",
      "How do you learn a new technology?","What do you do outside of work?","Is there anything else you'd like to add?","How does garbage collection work in Java?",
      "What happens when you type a URL into a browser?","How do you reverse a linked list?","How would you find the first duplicate in an array?","How would you reverse a linked list?",
      "How would you check whether two strings are anagrams?","How would you detect a cycle in a linked list?","When did you last fail at something?","What did you learn from your internship?",
      "What did you do last summer?","What went wrong and what did you learn?","Can you introduce yourself?","How is your day going?","Are you still there?","Can you hear me okay?",
      "Can you see my screen?","Shall we move on?","Is that okay with you?","Can we take a short break?","Would you like some more time?","How would you design a chat system?",
      "How would you build a recommendation system?","Can you tell me about yourself?","What are your salary expectations?","What is overfitting?","How do you prevent overfitting?",
      "How would you evaluate a classifier?","How do you deal with feedback?","Who inspires you?","What are you most proud of?","What are you proud of?"]),
     (.behavioral,[
      "What is overfitting?","How do you prevent overfitting?","How do you know the model isn't overfitting?","Just one more thing, what was your role?","Are you confident with SQL?",
      "Are you sure you don't want to ask me anything?","We need someone in May. Is that possible?","Is that possible for you?","Is that a reasonable timeline for you?",
      "Is this accurate, that you graduate in 2027?","How did you build your own dataset?","Did you write your own tests?","How would you prove that it works?",
      "Tell me about a time something went too fast.","Tell me about a time a project was going too slow.","What do you do when a deadline seems unrealistic?",
      "What do you do when a requirement doesn't make sense?","What would you do if a requirement doesn't make sense?","Tell me about a time a requirement didn't make sense.",
      "How do you handle a deadline that seems unrealistic?","How do you deal with a task that feels too big?","Tell me about a goal that seemed too big at first.",
      "How do you handle feedback that feels wrong?","What if a teammate's estimate seems too low?","What do you do when a teammate's code looks wrong?","Only one internship?",
      "So only you worked on it?"]),
    ]
    /// Asked or said about the answer on screen, in the words people use when they are in a hurry.
    static let aimed: [(Kind,Angle,[String])] = [
     (.coding,.edge,["What about an empty array?","What about duplicates?","What about negative numbers?","How about an empty string?","What if two numbers are the same?","What if n is a billion?","Would this work with floats?"]),
     (.coding,.cost,["What about memory?","So this is n log n?","This is quadratic, right?","Is this n squared?","What's the space complexity if I don't count the output?"]),
     (.coding,.hint,["What about a heap?","What about using a heap instead?","I think you have an off by one error.","That fails on an empty list.","Hmm, I don't think that works.","I don't think that's right.",
      "I don't think you need the second loop.","You have a bug.","You might want to sort first.","Remember the numbers can be negative."]),
     (.coding,.detail,["What does i represent?","What does seen store?","What's seen for?","Why are you sorting it?","Why is the set necessary?","Explain the first loop.","Explain line three.","Can you explain?",
      "Walk me through it.","How do you know that is correct?","How do we know it terminates?","How does the window move?","When does the loop stop?","Do you need both loops?","Do we need the extra array?","Which data structure would you use?","Is that the best you can do?"]),
     (.design,.detail,["What about caching?","What about the database?","How would you scale it?","What if one server goes down?","What happens if the job fails?","Who would use this?","How long do you keep the logs?","How did you decide on that?",
      "Could a language model help there?","How would you keep the model from making things up?","What are the trade-offs?","Why do you need a queue at all?"]),
     (.design,.hint,["You could use a connection pool.","You could batch it once an hour.","You could put a cache in front of the database."]),
     (.technical,.hint,["That's not right.","That's not how it works.","Hmm, not exactly.","I don't think so."]),
     (.behavioral,.doubt,["That number seems high to me.","Who labelled the data?","I don't quite buy the 96 percent.","That's a very small sample.","Only 52 queries?","How do you know it isn't just luck?","Why should I believe that?","I'm skeptical.",
      "I don't think that's right.","That's impossible."]),
    ]
    static func run(_ check:(Bool,String) -> Void) {
        for (name,prior,kind,lines) in table {
            for (text,cue,expected,angle) in lines {
                let gotCue = String(describing:SpeechRules.cue(text,prior:prior,kind:kind))
                let gotKind = SpeechRules.classify(Engine.canonical(text),raw:text,prior:kind).rawValue
                let gotAngle = SpeechRules.angle(text,after:kind)?.rawValue ?? "-"
                check((cue == "*" || cue == gotCue) && (expected == "*" || expected == gotKind) && (angle == "*" || angle == gotAngle),
                      "after \(name), \"\(text)\": \(gotCue), \(gotKind), \(gotAngle)")
            }
        }
        for (kind,lines) in said { for text in lines {
            let cue = SpeechRules.cue(text,prior:code,kind:kind)
            check((cue == .none || cue == .backchannel) && !SpeechRules.cannotWait(text,cue:cue,after:kind),"after \(kind), \"\(text)\" wants nothing: \(cue)")
        } }
        for (kind,lines) in fresh { for text in lines {
            let cue = SpeechRules.cue(text,prior:code,kind:kind), angle = SpeechRules.angle(text,after:kind)
            check(cue == .question && angle == nil,"after \(kind), \"\(text)\" is a question of its own: \(cue), \(angle?.rawValue ?? "-")")
        } }
        for (kind,wanted,lines) in aimed { for text in lines {
            let cue = SpeechRules.cue(text,prior:code,kind:kind), angle = SpeechRules.angle(text,after:kind)
            check((cue == .question || cue == .addendum) && angle == wanted && SpeechRules.cannotWait(text,cue:cue,after:kind),"after \(kind), \"\(text)\" is \(wanted): \(cue), \(angle?.rawValue ?? "-")")
        } }
        // Said while I am still talking: what cannot wait, and what is held until I have finished.
        func waits(_ text:String,_ kind:Kind) -> Bool { !SpeechRules.cannotWait(text,cue:SpeechRules.cue(text,prior:code,kind:kind),after:kind) }
        for now in ["What's the time complexity?","Sorry, quick question, why a set?","Wait, what if it's empty?","Why?","You could use a heap here.","Let me stop you there. How would you test it?","Compared to what?","How many samples?","Can we do better?"] { check(!waits(now,.coding),"cannot wait: \(now)") }
        for later in ["Tell me about a time you had to deal with a difficult teammate and how it ended.","What do you know about our products?","Okay.","We have about ten minutes left."] { check(waits(later,.coding),"waits: \(later)") }
        check(SpeechRules.cannotWait("Is that realistic?",cue:.question,after:.behavioral) && !SpeechRules.cannotWait("Is that realistic?",cue:.question,after:nil),"a doubt cannot wait, but it needs an answer to be about")
        // A statement can leave the floor to me.
        for mine in ["Your background is mostly in software, not hardware.","We see a lot of candidates who have worked on similar things.","I noticed you switched projects quite often."] { check(SpeechRules.leavesFloor(mine),"my turn after: \(mine)") }
        for theirs in ["Let me pull up your resume for a second.","I'm just going to share my screen now.","Thanks, that makes sense.","Okay, great.","We have about five minutes left today.","I'll tell you a bit about the team first.","Bear with me for a moment please."] { check(!SpeechRules.leavesFloor(theirs),"still their turn: \(theirs)") }
        // The cost is read out from the answer on screen, word for word.
        let answer = "I keep each number in a dictionary.\n\n```python\n# O(1) lookup\nseen = {}\n```\n\nTime is O(n), because each number is looked up once.\nSpace is O(n) for the dictionary.\nTest: [2, 7], 9 gives [0, 1]."
        check(Angle.cost(in:answer,for:"What's the complexity?") == "Time is O(n), because each number is looked up once. Space is O(n) for the dictionary.","cost from the answer")
        check(Angle.cost(in:answer,for:"And the space complexity?") == "Space is O(n) for the dictionary.","only the space")
        check(Angle.cost(in:answer,for:"And the time complexity?") == "Time is O(n), because each number is looked up once. Space is O(n) for the dictionary.","time first")
        check(Angle.cost(in:"It reads the log once.\n\n```python\n# O(n)\n```",for:"What's the complexity?") == nil && Angle.cost(in:"",for:"What's the complexity?") == nil,"nothing to read out")
        for kind in Kind.allCases { for angle in Angle.allCases {
            check(Opening.usable(angle.opener(kind)) && (1...2).contains(angle.fallback(kind).sentences.count),"\(angle) after \(kind): one thing to say at once, and a little more to go on with")
        } }
    }
}
