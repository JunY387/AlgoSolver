import AVFoundation
import Foundation

@main struct VoiceTest {
    @MainActor static func main() async throws {
        let url = URL(fileURLWithPath:CommandLine.arguments[1])
        let base = try await transcribe(url)
        guard SpeechRules.isQuestion(base), base.lowercased().contains("design") else { throw AudioProblem("Missing question") }
        print("PASS",base)
        let folder = url.deletingLastPathComponent().appendingPathComponent("PracticeClips")
        let prompts: [(String, SpeechRules.Cue, Kind?)] = [
            ("Limit",.addendum,nil), ("Race",.question,nil),
            ("Function",.question,.coding), ("Change",.question,.coding), ("Complexity",.question,.coding),
            ("Introduction",.question,.behavioral), ("Team",.question,.behavioral), ("Lesson",.question,.behavioral),
            ("Discuss",.none,nil), ("Invite",.question,nil)
        ]
        var failures = [String]()
        for (name,expected,kind) in prompts {
            let text = try await transcribe(folder.appendingPathComponent(name+".wav"))
            let cue = SpeechRules.cue(text,names:"Alex",prior:base)
            let prior: Kind? = ["Change","Complexity"].contains(name) ? .coding : nil
            let classified = SpeechRules.classify(Engine.canonical(text),raw:text,prior:prior)
            print(name, text, "→", cue, classified.rawValue)
            if text.isEmpty || cue != expected || (kind != nil && kind != classified) { failures.append(name) }
        }
        guard failures.isEmpty else { throw AudioProblem("Check prompts: " + failures.joined(separator:", ")) }
        print("PASS 11 local clips, speaker cues and question kinds")
    }
    @MainActor static func transcribe(_ url:URL) async throws -> String {
        var transcript = ""
        let feed = SpeechFeed(receive: { value, _, final in
            if final { transcript += " " + value }
        }, failed:{ print("failure",$0) })
        defer { feed.stop() }
        let sink = try await feed.prepare { print($0) }
        let file = try AVAudioFile(forReading:url)
        let block = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:2048)!
        while file.framePosition < file.length {
            try file.read(into:block)
            let tapped = AVAudioPCMBuffer(pcmFormat:block.format,bufferListNoCopy:block.audioBufferList)!
            precondition(tapped.frameLength == block.frameLength)
            sink.push(tapped)
        }
        try await feed.finishTestInput()
        return transcript.trimmed
    }
}
