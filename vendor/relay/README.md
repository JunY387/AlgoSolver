# Relay

Relay is a native macOS app for practising English interviews and meetings. It transcribes the
other person on this Mac, detects questions, and shows an answer in a floating prompt while the
conversation continues.

**Relay is for mock interviews only. Do not use it in a real interview.**

**中文使用说明：[docs/guide/user-guide.zh-CN.md](docs/guide/user-guide.zh-CN.md)**

Current version: 0.6.7 beta. The app's interface is in Chinese; transcripts and answers are in English.

## What it does

- Transcribes one chosen app, all system audio, or the microphone, using Apple's on-device speech recognition
- Highlights questions and answers them; click any other passage to get something to say about it
- Answers a remark that cuts in, such as "what's the time complexity?", and keeps the answer it is about in view
- Keeps context across follow-ups, including changes to code it has already written
- Starts preparing an answer while the question is still being asked, and keeps the text you are reading in place
- Answers from your own reviewed Q&A first, also when the question comes in other words, then the built-in deck, then a model
- Reads a folder of checked fact cards from your notes and shows which ones an answer used ([format](docs/knowledge-cards.md))
- Prepares for one interview at a time: paste the job description, review the drafted answers, use them instantly
- Checks sound, microphone, API, material and shortcuts before the meeting starts
- Shows the prompt on the Mac or on an iPhone, one at a time, and moves it with one key while the meeting stays on the Mac ([setup](docs/guide/iphone.zh-CN.md))
- Shows a Chinese translation beside the transcript and takes typed questions or screenshots
- Runs on the local Apple model by default. Claude and OpenAI are optional and need your own API key

In any other call, check that it is allowed and tell the other people
that you are using it. The prompt is an ordinary window: it can appear when you share your whole screen.

## Platform

| | Run the app | Build it | Edit code and open pull requests |
|---|---|---|---|
| Apple silicon Mac, macOS 26+ | Yes | Yes, with Xcode 27 | Yes |
| Windows or Linux | No | No | Yes, CI builds and tests code changes on a Mac |

There is no Windows version. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) lists which parts depend on
Apple frameworks and which could be reused in a port.

## Build and run

No third-party packages are needed. Install Xcode 27, open it once, then:

```sh
git clone https://github.com/UTSGJohnsonSong/relay-mac-beta.git
cd relay-mac-beta
./Scripts/build.sh
open dist/Relay.app
```

macOS asks for microphone and system audio recording permission when you first use those features.
The build is signed locally, so macOS may ask again after a rebuild. To keep your build's saved keys
separate from other copies, copy `Scripts/local.env.example` to `Scripts/local.env` and set your own
bundle identifier.

### iPhone app

Open `RelayPhone.xcodeproj` in Xcode, choose your own team under Signing & Capabilities and run it on an iPhone with
iOS 18 or later. A free Apple account works, but the app stops opening after 7 days until you run it again from Xcode.
Copy `Scripts/phone.local.xcconfig.example` to `Scripts/phone.local.xcconfig` and set your own identifier first, because
two free accounts cannot use the same one.

## Test

| Command | What it checks | Needs |
|---|---|---|
| `./Scripts/test.sh` | Question detection, matching, dialogue rules, built-in code samples | Mac |
| `./Scripts/check-ui.sh` | Full app flow with mock APIs, windows, screenshots, local model | Mac with Apple Intelligence on |
| `./Scripts/check-ui.sh --providers-only` | Claude requests and the prompt, with mock responses | Mac |
| `./Scripts/check-ui.sh --answers-only` | A one-hour conversation, early answers, shortcuts and knowledge cards, with mock responses | Mac |
| `./Scripts/check-ui.sh --scenes-only` | Only renders the interview, pre-meeting and reading screens to images | Mac |
| `./Scripts/check-ui.sh --phone-only` | Pairing and live updates over a real encrypted connection on this Mac, and the iPhone screens as images | Mac |
| `./Scripts/check-phone.sh` | That the iPhone app compiles | Mac |
| `./Scripts/check-voice.sh` | Transcription of 11 synthetic clips | Mac; may download speech assets |
| `python3 Tests/DeckTest.py` | Built-in code samples only | Any system; `python` on Windows |

None of these spend API credit. `./Scripts/effort-bench.sh` does: it calls the paid Claude API.
Add `--dry-run` to see the requests without sending them.

## Repository

```text
Sources/Relay/   the Mac app
Sources/Phone/   the iPhone app
Sources/Shared/  text, colors, scrolling and the link between the two
Resources/       built-in deck, practice page, voice clips, Info.plist
Scripts/         build, test and benchmark scripts
Tests/           test programs and mock servers
docs/            architecture, user guide, benchmark results
```

To contribute, read [CONTRIBUTING.md](CONTRIBUTING.md) first.

## Install the packaged beta

To try the app without building it, download [Relay-0.6.7-Mac-Share.zip](Relay-0.6.7-Mac-Share.zip),
unzip it and move Relay.app to Applications. It is not notarized by Apple, so macOS may block the
first launch; allow it in System Settings, Privacy & Security. Verify the download with
`shasum -a 256 -c SHA256SUMS`.

## Privacy

Audio is never saved or uploaded. API keys are kept in the macOS keychain. The personal library, the
knowledge card snapshot and a written record of each conversation are unencrypted JSON files on your Mac.
The records can be deleted one by one or switched off in Preferences. Tell the other person that you
keep one. If you turn on Claude or OpenAI, the current question, related conversation, the enabled library entries and knowledge cards, and any image you
attach are sent to that provider. With the full Claude library on, the library is also sent once when
listening starts. An answer may be requested before a question ends, so a few extra requests are made; this can be
turned off in Preferences. Preparing an interview sends its job description. Private cards are sent only with a question that matches them. The translation panel
sends the other speaker's words.

The iPhone gets the conversation and the answers straight from the Mac, encrypted, over the local network or a direct
Wi-Fi link. Nothing goes through a server, and the library and API keys stay on the Mac, although an answer can quote saved
material. The iPhone keeps only the pairing key. On the Mac that key is a file only your user account can read.
