import Foundation
import FatherTongueCore
import HaasCoreML

// Exercise the same streaming entry point as a microphone. Never ask for TCC
// permissions. The test script gives this process its own, empty home.
@main struct PackagedRecognition {
    @MainActor static func main() async throws {
        let files = FileManager.default
        let support = URL.applicationSupportDirectory.resolvingSymlinksInPath()
        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"]!).resolvingSymlinksInPath()
        precondition(support.path.hasPrefix(home.path + "/") && files.fileExists(atPath: home.appending(path: ".test-home").path))
        precondition(!hasHaas(in: support))
        let samples = try loadAudio(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        let language: SpeechLanguage = .en
        let pair = LanguagePair(source: language, target: .ja)
        let testWhisper = CommandLine.arguments.contains("--whisper")
        let model: RecognitionModel = testWhisper ? .tiny : .apple
        if testWhisper {
            let before = await model.availability(for: pair)
            precondition(before == .missing)
            try await model.download(for: pair)
        }
        let status = await model.availability(for: pair)
        guard status == .ready else {
            print("Prepare the macOS English speech model first. Status: \(status)")
            exit(2)
        }
        var partials = 0
        let input = AsyncThrowingStream<[Float], Error>.makeStream()
        for start in stride(from: 0, to: samples.count, by: 512) {
            input.continuation.yield(Array(samples[start..<min(start + 512, samples.count)]))
        }
        input.continuation.finish()
        let transcript = try await model.dictate(input.stream, language: language) { _, _ in partials += 1 }
        precondition(partials > 0 && transcript.localizedCaseInsensitiveContains("library"))
        print("Recognized (\(model.rawValue)): \(transcript)")
        let translator = OnDeviceTranslation(pair: pair, engine: .apple)
        try await translator.requireReady()
        let translation = try await translator.translate(transcript)
        precondition(translation.contains("図書館"))
        print("Translated: \(translation)")
    }

    private static func hasHaas(in support: URL) -> Bool {
        FileManager.default.fileExists(atPath: support.appending(path: "fathertongue/Haas").path)
    }
}
