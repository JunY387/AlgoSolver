# Architecture

```mermaid
flowchart LR
    A["App audio or microphone"] --> B["SpeechFeed: on-device transcription"]
    B --> C["Dialogue: passages and turns"]
    C --> D{"SpeechRules: question, addition or neither?"}
    C -.->|question still being asked| G["HeadStart: hidden early request"]
    G -.->|same question once finished| H
    D -->|question| E["Engine: saved answer or context"]
    E -->|saved answer| H["Workspace and floating prompt"]
    E -->|generate| F["LocalModel or CloudClient"]
    F --> H
    D -->|neither| H
    H <-->|encrypted, local network, one side at a time| P["iPhone: PhoneFeed"]
```

`Workspace` owns the app's state and connects these steps. The views read from it.

## Files

"Reusable" means the logic does not depend on Apple-only frameworks. A port would still translate it from
Swift or build it with Swift for Windows, which has not been tried.

| File in `Sources/Relay` | Role | Depends on | Reusable |
|---|---|---|---|
| `Engine.swift` | Records, question kinds, suggestions | Foundation | Yes |
| `Matching.swift` | Recognises a prepared question in other words | Foundation | Yes |
| `Angle.swift` | Short remarks about the answer on screen, and what to say at once | Foundation | Yes |
| `Dialogue.swift` | Transcript, turns, cues, translation parsing | Foundation | Yes |
| `Knowledge.swift` | Knowledge cards and prepared answers: parsing, checks, updates, citations | Foundation | Yes |
| `Reading.swift` | Opening sentence, reading position, what has been said | Foundation | Yes |
| `HeadStart.swift` | One hidden request made before the question ends, and the race between requests | Foundation | Yes |
| `ClaudeMessages.swift` | Claude request and stream format | Foundation | Yes |
| `Responses.swift` | OpenAI format, provider client, saved keys | Security (keychain) | Except key storage |
| `Contribution.swift` | Suggesting something to say | Foundation Models | Prompt only |
| `LocalModel.swift` | Prompts and the on-device model | Foundation Models | Prompts only |
| `Audio.swift` | Source list and speech recognition | AVFoundation, Speech | No |
| `MeetingAudio.swift` | Capturing one app's audio | Core Audio | No |
| `ScreenReader.swift` | Window capture and text recognition | ScreenCaptureKit, Vision | No |
| `Library.swift` | Loading, saving and importing records | AppKit, PDFKit | File format only |
| `Workspace.swift` | App state and flow | SwiftUI, AVFoundation | Rules only |
| `Archive.swift` | A kept conversation: paragraphs with times and answers, one file each | Foundation | Yes |
| `ArchiveView.swift` | When it is saved, and the page for looking back | SwiftUI, AppKit | No |
| `Interview.swift` | Likely questions and drafts for one interview, and its sheet | SwiftUI | Parsing and prompts only |
| `Preflight.swift` | The check before a meeting | AVFoundation, Core Audio | No |
| `HotKey.swift` | System-wide shortcuts | Carbon | No |
| `AppID.swift` | Build identifier for keys and logs | Foundation | No |
| `Relay.swift` | App entry point | SwiftUI | No |
| `GlassPrompt.swift` | Floating prompt and translation panel | SwiftUI, AppKit | No |
| `QuickQuestion.swift` | Question box with images | SwiftUI, AppKit | No |
| `Room.swift`, `Pages.swift`, `KnowledgeView.swift`, `Preparation.swift`, `CloudSettings.swift`, `Access.swift`, `ImportSheet.swift`, `Style.swift` | Main window screens | SwiftUI | No |

`Sources/Shared` is compiled into both apps:

| File | Role |
|---|---|
| `PhoneLink.swift` | Pairing key, encryption settings, messages, one connection |
| `PhoneClient.swift` | Finds the paired Mac, stays connected, holds what it sent |
| `Follow.swift` | Where the feed scrolls and when it follows |
| `PromptText.swift`, `CodeBlock.swift`, `Palette.swift`, `Text.swift` | Answer text, code, colors, string helpers |

`Sources/Relay/PhoneHost.swift` is the Mac's end of the link and `Sources/Phone` holds the iPhone's screens.

`Resources/Cards.json`, `Resources/Practice.html` and the voice clips work on any system.

## Choices worth knowing

- **Reasoning effort.** Live Claude answers use `low` and preparation uses `medium`. In our tests `low`
  passed the same hidden code tests as higher levels and started sooner. See [effort-bench](effort-bench/).
- **Personal answers.** Saved, reviewed answers appear without an API call. For behavioural questions a
  generated sentence with a number that is not in the user's records is left out.
- **Always something to say.** The model is told to give a general answer when the material has no fact for it, and never
  to invent one. After two seconds without a word from the model, the closest card or a general approach appears. A text
  that is only close to the question is marked as such. The answer takes its place, unless the user may have begun to read it
  aloud. Then it stays and the answer continues below. The question is also sent a second time after two seconds, or at once
  if the connection broke, and the first reply wins. After ten seconds, an error or a refusal, the on-device model answers. The reason is shown beside
  the answer, never instead of it.
- **The whole conversation, every time.** A cloud model gets everything said so far and each answer shown, marked
  `[Draft]`, in the order it happened. Older parts are grouped into blocks that rarely change and are cached for an
  hour. The on-device model gets an excerpt, because its context is small. An hour of talk is about 12,000 tokens.
- **An hour of listening.** While listening, the system is asked not to slow Relay down or let the screen sleep. When
  recognition breaks off it starts again by itself, up to three times in two minutes, and the conversation stays.
- **Question detection is rule-based.** It is fast and works offline, but it misses some phrasings. The
  user can click a passage, or press 回答, to have it answered with everything said so far. The recognizer sometimes ends a question with a full stop, so the word
  order counts as well ("Is the paper online.", "Your role was what exactly."). What only begins like a question is told apart by
  `SpeechRules.tells`: "When I joined, we had no tests." and "What we do here is mostly review." want nothing.
- **One question, one answer.** What they tell before a question stays apart and gets no answer. From the question on, a second question
  and an explanation belong to the same line (`Workspace.finishPassage`). If they go on within 2.5 seconds, the line grows as well,
  and the whole of it is asked again once they pause. Until then the first answer stays. A remark such as "Take your time." is left out. With one
  microphone for both of us nothing is joined, because the next words may be my answer.
- **Short first, longer on request.** The first answer is about half of what could be said: the conclusion, then short bullets for a technical
  question, with the key terms in bold. 加长 adds half as much again, twice at most. Prepared answers appear word for word.
- **Names the recognizer does not know.** Apple's live model takes no word list, so a project called Lumeda comes out as "Lou Meda" and
  PyTorch as "pie torch". `Hearing` compares the sound of what was written with the names of the user's projects, their own name and a list of tools, and repairs
  it only where a name can stand. After an article it stays as it is, because "the remedy" is an ordinary word. "I'm here with Klove from the test team" is about
  a person, even when a project is called Clove, and "The cube needs a battery" has nothing to do with Kubernetes. Text that was recognised
  correctly must pass unchanged, and the tests hold it to that.
- **Around a question.** `Engine.bare` leaves out my name, "Finally," and "if I may ask" when it looks a question up. The screen keeps every
  word. "Two months" and "2 months" are the same question (`Engine.key`). "Tell me about yourself, and then we'll look at some code" asks for
  the first half (`SpeechRules.withoutAgenda`).
- **Asked once more.** When they repeat a question in other words, say what they meant, or answer my "Which part do you mean?", the later
  wording is the question (`SpeechRules.repeated`). When I say their question back and it was misheard, the right answer takes the place of the wrong one, and the
  confirmed question stands under the line as it was heard (`SpeechRules.check`, `Workspace.confirm`). When it was heard correctly, the answer on
  screen stays. If they did not hear me, it stays as well. It also stays when they ask the same in fewer words, as in "What was the hardest part?"
  after "What was the hardest part of your internship?", unless they have named or described something else since
  (`SpeechRules.shortens`, `Dialogue.staysWith`). After "Do you mean technically?" they may simply go on to another question. That one is new
  and belongs to the same project (`Workspace.misheard`). Saying it back needs my own voice, so it works with 也记我说的 switched on or with the
  microphone as the source.
- **Every card, every time.** With Claude, all enabled [knowledge cards](knowledge-cards.md) go with each request
  instead of a search result, so a missed match cannot hide a fact. Prompt caching keeps this affordable.
  Private cards are the exception: they are matched locally, by whole keyword phrases without synonyms, and sent only
  with a question about them and the one right after it. A missed match can leave one out.
- **When the cards are not there yet.** A large library is sent before the meeting and stored for an hour. Until it is, or when
  the account's limit refuses it, a question takes the closest 24 answers and 12 cards instead. The same small request goes out as
  the second one when the large one stays silent for 1.2 seconds. Coding questions always take it. Relay
  sends the library again after a pause that doubles each time, and gives up for the meeting if the provider does not keep it.
- **Text on screen stays put.** An answer that starts with a ready-made opening keeps it once there was time to read it, and
  the model continues from there. New content is added below. The prompt scrolls by itself only to follow what the user has read
  aloud, and never against a scroll made by hand. When a behavioral answer contains a number the material does not
  support, that sentence is left out and the rest stays.
- **Early answers.** With an API connected, a request may start while the question is still being asked. It stays
  hidden until the question ends, and is dropped if the meaning changed. At most three are made per passage. Questions
  that match a private card never start one. The early text may contain background before the question.
- **Other wordings.** A prepared answer also appears for the same question in other words. `Matcher` compares word roots
  and synonyms and gives rare words more weight. It counts a match as sure only when it is well ahead of the second one, or is the
  very same question, and nothing in the question is left unexplained: an extra condition, another number, the opposite, another project or another kind of
  question goes to the model instead. A wrong answer at once is worse than a right one two seconds later.
- **Long spoken questions.** They share few words with the prepared ones, so nothing can be sure. `Shortlist` ranks all prepared
  answers and knowledge cards by the words and pairs of words they have in common with the question. The model gets the closest eight as a hint
  next to the whole library. It may name a prepared answer by its id instead of writing one, and Relay then shows that text
  word for word. If the model has said nothing after two seconds, the closest answer stands in, but only when it is clearly ahead.
  Otherwise a card about the same work does, or a general way to go about it. "Have you used Kafka?" gets a plain sentence that I have
  not worked with it much, if nothing of mine mentions Kafka.
- **What "it" means.** Every turn notes which project it is about: the one it names, the one its answer is about, or the one before.
  "Is it in production?" then means that project, and the prepared answer about another one is not shown. Only cards that say what I did
  (`my_role`) make their topic a project. A company is none, so "Can you move to Shanghai?" gets its answer whatever we were on.
- **A project by its name.** "Walk me through your Harbor project" asks for the same as "Tell me about Harbor", and "How did you test the Harbor
  app?" for the same as "How did you test it?" while we talk about Harbor. So one prepared wording and the follow-ups it covers are enough
  (`Engine.overview` and `Engine.side`). "The tests in Harbor" and "the robots in your paper" are about something else and go to the model, and
  so does "What is Harbor written in?", which asks for one thing about it. Interviewers rarely know what a project is called. "Your ferry app" and
  "the ferry app" name it as well when one of its prepared wordings does (`Engine.called`).
- **Asked without a question.** "Let's talk about your paper.", "I'd love to hear about a time you failed." and "Please go ahead." wait for an
  answer as well. `SpeechRules.invitation` finds the question behind such a sentence, and `Engine.invited` takes it only if it is about me, a piece of
  my work or something that is prepared. A question in the same breath wins, and in the middle of code or a design the task goes on.
  Most sentences with "you" or "your" ask for nothing: "Your recruiter will write to you." has a verb of its own, "We'll get to your projects
  tomorrow." says what comes, and "I like how you split the checks." is praise. "Let's go back to your project." means the one we are on.
- **A description before the question.** "A board fails only when it is warm. How would you check it?" is about the board and not
  about the last project. `Situation` reads what they have said since the last question that got an answer, up to eight lines and three
  minutes back. Words from my last answer, "your" and "that's" belong to that answer, and a word about the call belongs to nothing. Anything
  else counts as a description, and the question is then looked up together with it. It stays the subject (`Engine.theirs`), so none of my projects
  answers the next questions either, until they ask what I did or name one. "Tell me about a time you failed" is about me and gets its answer at
  once, whatever they told before it. A sentence that names another project moves to that one, unless it is for later ("We'll get to Harbor after that."). It may stand in front of the
  question: "Going back to Harbor, how did you test it?" and "And Harbor, how did you test it?" are read as two sentences, and "With ten times more ships at Harbor, what breaks?" as one
  (`Engine.turning`). A name that is also
  an everyday word counts only where a name can stand (`Naming`). When in doubt it is a description, because the model then answers a second later
  and nothing wrong is on screen.
- **Cutting in.** A short remark about the answer on screen, such as "what's the time complexity?" or "that sounds too
  good", is answered at once, even while I speak. A new subject waits until I have finished. Seven kinds of remark are told
  apart by rules, and each has a first sentence that is true whatever the details turn out to be. The answer it is about stays in view.
- **One seat for the conversation.** The Mac listens, decides and calls the API. The prompt is either on the Mac or on the
  iPhone, never on both. The iPhone shows the last 60 to 90 rows and sends back 加长, taps and the wish to move. A parked
  iPhone is sent heartbeats and no words. A parked Mac closes the prompt and shows the dial and the way back. An iPhone that is lost does not
  bring the prompt back to the Mac by itself, because nobody may be expecting it there. The iPhone empties its screen when it leaves the app or
  has not heard from the Mac for ten seconds. This moves the content only: the window, the Dock icon and the recording
  indicators of macOS stay as they are.
- **Pairing.** The Mac makes a random 100-bit code, shown as a QR code. Both sides derive a TLS 1.2 pre-shared key from it, with a
  fresh key exchange for every connection. The service name announced on the network is derived from the code
  too and does not say whose Mac it is. As with any Bonjour service, others on the network can still see the
  computer's host name. A `relayprompt://` link never pairs without a confirmation, because any page can open one. The direct Wi-Fi link shares the radio with the meeting, so it is only
  offered when the iPhone has not turned up over the normal network and no meeting is running. An iPhone that is already using it
  when a meeting starts keeps it.
- **One interview at a time.** Job descriptions and drafts are tied to one interview. While it is selected, those of
  other interviews are left out of matching and out of every request. Drafts are used only after the user reviews
  them, and one with an unfilled `[gap]` cannot be enabled. Deleting an interview switches its answers off. If two
  interviews have an answer to the same question and none is selected, neither is used, because the wrong one would
  name the wrong company.
- **Speech over drafts.** What the user actually said wins. A draft is sent along so answers stay consistent, but it
  proves nothing.
