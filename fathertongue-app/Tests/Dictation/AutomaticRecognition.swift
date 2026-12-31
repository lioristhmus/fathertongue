import Foundation
import FatherTongueCore
import HaasCoreML

// File input only. No microphone, clipboard, history or network access.
@main struct AutomaticRecognitionTest {
    static func stream(_ samples: [Float]) -> AsyncThrowingStream<[Float], Error> {
        let input = AsyncThrowingStream<[Float], Error>.makeStream()
        for start in stride(from: 0, to: samples.count, by: 342) {
            input.continuation.yield(Array(samples[start..<min(start + 342, samples.count)]))
        }
        input.continuation.finish()
        return input.stream
    }

    @MainActor static func main() async throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let model = RecognitionModel.largeV3TurboQ5
        precondition(model.hasWhisperModel, "Install the multilingual Whisper Large v3 Turbo (Q5) first")
        let cases = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)
            .split(separator: "\n").map { String($0.prefix { $0 != "\t" }) }
        precondition(Set(cases.filter { $0.count == 2 }) == Set(SpeechLanguage.allCases.map(\.rawValue)))
        let quiet = Array(repeating: Float(0), count: 19_200)
        let silent = try await model.dictate(stream(quiet), language: nil) { _, _, _ in
            preconditionFailure("A silent recording cannot have a preview")
        }
        precondition(silent == nil)
        var passed = 0
        for key in cases {
            let samples = try loadAudio(url: base.appending(path: key + ".aiff"))
            let expected = String(key.suffix(2))
            var previews = [String]()
            do {
                let result = try await model.dictate(stream(samples + quiet.prefix(5520)), language: nil) { _, draft, language in
                    previews.append(language.rawValue + (draft.isEmpty ? "!" : "?"))
                }
                let correct = result?.language.rawValue == expected && result?.text.isEmpty == false && previews.last == expected + "!"
                print(key, correct ? "PASS" : "FAIL", previews.joined(separator: ","))
                if correct { passed += 1 }
            } catch { print(key, "FAIL", error) }
        }
        // Subsequent phrases in one recording must keep the first committed language.
        let french = try loadAudio(url: base.appending(path: "fr.aiff"))
        var commits = 0
        let joined = try await model.dictate(stream(french + quiet + french), language: nil) { _, draft, language in
            if draft.isEmpty {
                precondition(language == .fr)
                commits += 1
            }
        }
        precondition(joined?.language == .fr && commits >= 2)
        let fixed = try await model.dictate(stream(french), language: .fr) { _, _ in }
        precondition(!fixed.isEmpty)
        // Each route receives the opening exactly once, followed by all
        // further blocks, including an entire second phrase after a pause.
        for key in ["ja", "fr", "shortes", "ko"] {
            let code = SpeechLanguage(rawValue: String(key.suffix(2)))!
            let sample = try loadAudio(url: base.appending(path: key + ".aiff"))
            let input = key == "fr" ? sample + quiet + sample : sample
            var routed = [Float]()
            let other = DictationPriority(language: .de) { _, _ in preconditionFailure("wrong route") }
            let route = DictationPriority(language: code) { blocks, report in
                for try await block in blocks { routed += block }
                report("", "preview")
                return "correct"
            }
            let result = try await model.dictate(stream(input), language: nil, priorities: [other, route]) { _, _, _ in }
            precondition(result?.language == code && result?.text == "correct", key)
            precondition(!routed.isEmpty && input.suffix(routed.count).elementsEqual(routed), "Duplicated audio")
            precondition(input.dropLast(routed.count).allSatisfy { abs($0) < 0.075 }, "Dropped speech")
            print("Priority", key, "PASS", routed.count, "/", input.count)
        }
        let unavailable = DictationPriority(language: .fr, ready: { false }) { _, _ in
            preconditionFailure("unavailable route")
        }
        let general = try await model.dictate(stream(french), language: nil, priorities: [unavailable]) { _, _, _ in }
        precondition(general?.language == .fr && general?.text.isEmpty == false)
        print("Automatic detection", passed, "/", cases.count, "· silence, two phrases and fixed French passed")
        if passed != cases.count { exit(1) }
    }
}
