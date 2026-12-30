import AVFoundation
import Foundation

@main struct DuplexTest {
    @MainActor static func main() async throws {
        var a = ""
        var b = ""
        let other = SpeechFeed(receive: { value, _, final in if final { a += value } },failed:{ print($0) })
        let own = SpeechFeed(receive: { value, _, final in if final { b += value } },failed:{ print($0) })
        defer { other.stop(); own.stop() }
        let first = try await other.prepare { print($0) }
        let second = try await own.prepare { print($0) }
        let file = try AVAudioFile(forReading:URL(fileURLWithPath:"Resources/Practice.wav"))
        let block = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:1024)!
        while file.framePosition < file.length {
            try file.read(into:block)
            first.push(block)
            second.push(block)
        }
        try await other.finishTestInput()
        try await own.finishTestInput()
        print("System input simulation",a,"mic simulation",b)
        guard a.normalized.contains("rate limiter") && b.normalized.contains("rate limiter") else {
            throw AudioProblem("Both analyzers must transcribe the sample.")
        }
        print("PASS two local speech analyzers")
    }
}
