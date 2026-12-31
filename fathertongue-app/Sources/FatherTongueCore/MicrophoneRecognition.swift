@preconcurrency import AVFoundation
import Speech
import NaturalLanguage

public enum DictationDetectionError: Error {
    case unsupportedModel, undetermined
}

// Never turn a strong vote for an unsupported language into a confident guess.
// Preferences only break close ties, and never exclude the other languages.
package enum SpokenLanguage {
    package static func best(_ scores: [SpeechLanguage: Float],
                             preferred: [SpeechLanguage], native: SpeechLanguage? = nil,
                             short: Bool = false) -> SpeechLanguage? {
        guard scores.values.reduce(0, +) >= 0.32,
              let top = SpeechLanguage.allCases.max(by: { scores[$0, default: 0] < scores[$1, default: 0] }),
              let peak = scores[top], peak >= 0.12 else { return nil }
        // A short phrase is less distinctive. Give the native language a
        // limited advantage only if it has substantial acoustic evidence.
        if let native, let score = scores[native], score >= 0.15,
           score >= peak * (short ? 0.60 : 0.75) { return native }
        return preferred.first { scores[$0, default: 0] >= peak * 0.8 } ?? top
    }

    // A short acoustic guess can be very confident but wrong. Use only a
    // strong, independent reading of a substantial first draft. No dictionary,
    // list of names, native-language preference or cloud call is involved.
    package static func transcriptLanguage(_ text: String) -> SpeechLanguage? {
        guard text.lazy.filter({ $0.isLetter }).prefix(8).count == 8 else { return nil }
        let detector = NLLanguageRecognizer()
        detector.processString(text)
        guard let (code, confidence) = detector.languageHypotheses(withMaximum: 2).max(by: { $0.value < $1.value }),
              confidence >= 0.98 else { return nil }
        return SpeechLanguage.matching(code.rawValue)
    }
}

// A caller can supply any installed recognizer for a chosen language.
// After the decision only the selected recognizer consumes the remaining stream.
@MainActor
public struct DictationPriority {
    public typealias Audio = AsyncThrowingStream<[Float], Error>
    public typealias Preview = @MainActor @Sendable (String, String) -> Void
    public let language: SpeechLanguage
    let ready: @MainActor () async -> Bool
    let run: @MainActor (Audio, @escaping Preview) async throws -> String

    public init(language: SpeechLanguage, ready: @escaping @MainActor () async -> Bool = { true },
                run: @escaping @MainActor (Audio, @escaping Preview) async throws -> String) {
        self.language = language
        self.ready = ready
        self.run = run
    }

    // Load an installed system recognizer before handing it any samples.
    // A reservation or preparation failure leaves the complete phrase with Whisper.
    public static func system(for pair: LanguagePair, onStart: @escaping @MainActor () -> Void) -> Self {
        var prepared: SpeechInput?
        return Self(language: pair.source, ready: {
            guard await RecognitionModel.apple.availability(for: pair) == .ready else { return false }
            prepared = try? await SpeechInput(pair: pair)
            return prepared != nil
        }) { stream, report in
            guard let input = prepared else { throw DictationDetectionError.unsupportedModel }
            defer { prepared = nil }
            onStart()
            return try await input.dictate(stream, update: report)
        }
    }

    // The detector consumed the opening. Replay that prefix exactly once,
    // followed by the as-yet unread microphone blocks, with bounded buffering.
    func recognize(prefix: [Float], rest: Audio, update: @escaping Preview) async throws -> String {
        let (stream, input) = Audio.makeStream(bufferingPolicy: .bufferingOldest(1_600))
        input.yield(prefix)
        let pump = Task { @MainActor in
            do {
                for try await samples in rest {
                    try Task.checkCancellation()
                    switch input.yield(samples) {
                    case .enqueued: continue
                    case .terminated: return
                    default: throw AudioFailure("文字起こしの入力が追いつきませんでした。原音を復旧しました。")
                    }
                }
                input.finish()
            } catch { input.finish(throwing: error) }
        }
        defer { pump.cancel(); input.finish() }
        return try await run(stream, update)
    }
}

// Microphone input is mono, 16 kHz. Keep the video pipeline's segmentation,
// timing and preferences independent from the dictation session.
extension RecognitionModel {
    @MainActor
    public func dictate(_ stream: AsyncThrowingStream<[Float], Error>, language: SpeechLanguage,
                        update: @escaping @MainActor (String, String) -> Void) async throws -> String {
        let result = try await dictate(stream, language: language) { committed, draft, _ in
            update(committed, draft)
        }
        return result?.text ?? ""
    }

    // nil requests fresh detection for this recording. A provisional language may
    // change while the first phrase is still a draft, never after it commits.
    @MainActor
    public func dictate(_ stream: AsyncThrowingStream<[Float], Error>, language: SpeechLanguage?,
                        priorities: [DictationPriority] = [],
                        update: @escaping @MainActor (String, String, SpeechLanguage) -> Void) async throws
                        -> (text: String, language: SpeechLanguage)? {
        guard language != nil || supportsLanguageDetection else { throw DictationDetectionError.unsupportedModel }
        if self == .apple, let language {
            let pair = LanguagePair(source: language, target: language.alternative())
            let input = try await SpeechInput(pair: pair)
            let text = try await input.dictate(stream) { committed, draft in update(committed, draft, language) }
            return text.isEmpty ? nil : (text, language)
        }
        let worker = try WhisperSpeech(model: self, language: language)
        defer { worker.stop() }
        try await worker.prepare()
        let native = SpeechLanguage.nativeLanguage
        let preferred = [native] + SpeechLanguage.frequent
        var confirmed = language
        var draftLanguage: (value: SpeechLanguage, voiced: Int, strength: Float)?
        var result = ""
        var phrase = [Float]()
        var silence = 0, voiced = 0, previewAt = 24_000

        func identify(final: Bool) async throws -> SpeechLanguage? {
            if let confirmed { return confirmed }
            // Keep the detector off the hot path after a clear first estimate.
            // Recheck short openings when more speech arrives.
            if let last = draftLanguage, last.strength >= 0.90,
               last.voiced >= 32_000 || voiced - last.voiced < 12_000 { return last.value }
            var scores = try await worker.languageScores(phrase)
            if final, voiced < 32_000, (scores.values.max() ?? 0) < 0.80 {
                // Repeat only the classifier input. Never duplicate audio in the transcript.
                let speech = phrase.dropLast(silence)
                if speech.count <= 64_000 {
                    let repeated = Array(speech) + [Float](repeating: 0, count: 1600) + speech
                    let second = try await worker.languageScores(Array(repeated))
                    for code in SpeechLanguage.allCases {
                        scores[code] = (scores[code, default: 0] + second[code, default: 0]) / 2
                    }
                }
            }
            guard let value = SpokenLanguage.best(scores, preferred: preferred, native: native, short: voiced < 32_000) else {
                if final { throw DictationDetectionError.undetermined }
                return nil
            }
            draftLanguage = (value, voiced, scores[value, default: 0])
            return value
        }

        // Return true only when the preferred recognizer consumed the rest of
        // the stream. Do not lock a weak provisional guess on the first preview.
        func transcribe(final: Bool) async throws -> Bool {
            guard voiced >= 2400, var source = try await identify(final: final) else { return false }
            var priority = confirmed == nil ? priorities.first(where: { $0.language == source }) : nil
            let confidence = draftLanguage?.strength ?? 0
            if priority != nil && !final && confidence < 0.90 && (voiced < 40_000 || confidence < 0.65) { return false }
            let chunk = WhisperSpeech.Chunk(samples: phrase, end: .now)
            var draft: String?
            // Reuse the general model's preview before committing the language.
            // Never restart a committed phrase or switch on an unconfigured name.
            if confirmed == nil, priorities.contains(where: { $0.language != source }) {
                let text = try await worker.transcribe(chunk, as: source)
                draft = text
                if let code = SpokenLanguage.transcriptLanguage(text), code != source,
                   let alternate = priorities.first(where: { $0.language == code }) {
                    source = code
                    priority = alternate
                }
            }
            if let priority, await priority.ready() {
                try Task.checkCancellation()
                worker.stop()
                let text = try await priority.recognize(prefix: phrase, rest: stream) { committed, draft in
                    update(committed, draft, source)
                }
                try Task.checkCancellation()
                result = text
                phrase.removeAll()
                voiced = 0
                confirmed = source
                if !text.isEmpty { update(text, "", source) }
                return true
            }
            let text: String
            if let draft { text = draft }
            else { text = try await worker.transcribe(chunk, as: language == nil ? source : nil) }
            let separator = [SpeechLanguage.ja, .zh].contains(source) ? "" : " "
            let part = (result.isEmpty || text.isEmpty ? "" : separator) + text
            if final, !text.isEmpty { confirmed = source; result += part }
            update(result, final ? "" : part, source)
            return false
        }
        for try await block in stream {
            try Task.checkCancellation()
            guard !block.isEmpty else { continue }
            let speaking = block.reduce(Float(0)) { $0 + $1 * $1 } > 0.000016 * Float(block.count)
            if speaking { voiced += block.count; silence = 0 }
            else if phrase.isEmpty { continue }
            else { silence += block.count }
            phrase += block
            // A little more context after a short opening like a name or "OK".
            let pause = confirmed == nil && voiced < 32_000 ? 16_000 : 8_000
            if silence >= pause || phrase.count >= 128_000 {
                if try await transcribe(final: true) { break }
                phrase.removeAll(keepingCapacity: true)
                draftLanguage = nil
                voiced = 0; silence = 0; previewAt = 24_000
            } else if phrase.count >= previewAt {
                let started = ContinuousClock.now
                if try await transcribe(final: false) { break }
                previewAt = phrase.count + max(24_000, Int(started.duration(to: .now) / .seconds(1) * 32_000))
            }
        }
        try Task.checkCancellation()
        if confirmed == nil || phrase.count > 0 { _ = try await transcribe(final: true) }
        guard !result.isEmpty, let confirmed else { return nil }
        return (result, confirmed)
    }
}

extension SpeechInput {
    fileprivate func dictate(_ stream: AsyncThrowingStream<[Float], Error>,
                             update: @escaping @MainActor (String, String) -> Void) async throws -> String {
        let source = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let converter = PCMConverter(output: format)
        let (audio, sink) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(500))
        try await analyzer.start(inputSequence: audio)
        let results = Task { @MainActor in
            var committed = ""
            for try await event in transcriber.results {
                try Task.checkCancellation()
                let text = String(event.text.characters)
                if event.isFinal { committed += text }
                update(committed, event.isFinal ? "" : text)
            }
            return committed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            for try await samples in stream {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(samples.count)
                guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: count),
                      let channel = buffer.floatChannelData?[0] else { continue }
                buffer.frameLength = count
                channel.update(from: samples, count: samples.count)
                let pcm = try converter.convert(buffer)
                if pcm.frameLength == 0 { continue }
                guard case .enqueued = sink.yield(AnalyzerInput(buffer: pcm)) else {
                    throw AudioFailure("音声認識に失敗しました")
                }
            }
            try Task.checkCancellation()
            sink.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await results.value
        } catch {
            sink.finish()
            results.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}
