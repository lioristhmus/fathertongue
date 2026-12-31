@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Observation
import Speech

public struct SegmentGate: Sendable {
    private var lastEnd: Double = -.infinity
    public init() {}

    public mutating func accept(end: Double, text: String, isFinal: Bool) -> Bool {
        guard isFinal, end.isFinite, end > lastEnd,
              text.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        lastEnd = end
        return true
    }
}

public struct DelaySamples: Sendable {
    private var values: [Double] = []
    public init() {}

    public mutating func record(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        values.append(seconds)
        if values.count > 256 { values.removeFirst(values.count - 256) }
    }

    public var count: Int { values.count }

    public func percentile(_ fraction: Double) -> Double? {
        guard !values.isEmpty, (0...1).contains(fraction) else { return nil }
        let rank = max(0, Int(ceil(Double(values.count) * fraction)) - 1)
        return values.sorted()[rank]
    }
}

/// Only the currently visible passage. This never writes to watch history.
/// Translation is asynchronous: a new source line can arrive before the
/// preceding translation, and two consecutive phrases may have identical text.
public struct LiveTranscript: Sendable, Equatable {
    public struct Line: Sendable, Identifiable, Equatable {
        public let id: UUID
        public let source: String
        public let translation: String
    }

    public private(set) var lines: [Line] = []
    public private(set) var pending: Line?

    public init() {}

    package mutating func recognize(_ source: String, id: UUID) {
        pending = Line(id: id, source: source, translation: "")
    }

    package mutating func complete(_ source: String, translation: String, id: UUID = UUID()) {
        if pending?.id == id { pending = nil }
        if lines.count >= 2 { lines.removeFirst() }
        lines.append(Line(id: id, source: source, translation: translation))
    }
}

private struct Phrase: Sendable {
    let id = UUID()
    let text: String
    let audioEnd: ContinuousClock.Instant
}

@MainActor @Observable
public final class ListeningController {
    public static let maximumRate: Float = 1.6
    public private(set) var status = "停止中"
    public private(set) var running = false
    public private(set) var preparing = false
    public private(set) var message = ""
    public private(set) var source = ""
    public private(set) var draft = ""
    public private(set) var transcript = LiveTranscript()
    public private(set) var translated = ""
    public private(set) var inputLevel: Float = 0
    public private(set) var queueSeconds: Double = 0
    public private(set) var pendingSpeech = 0
    public private(set) var skippedSpeech = 0
    public private(set) var skippedTranslation = 0
    public private(set) var effectiveRate: Float = 1
    public private(set) var delay = DelaySamples()
    public private(set) var recognitionSeconds: Double?
    public private(set) var translationSeconds: Double?
    public private(set) var synthesisSeconds: Double?

    @ObservationIgnored private var generation: UUID?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var tap: ProcessTap?
    @ObservationIgnored private var recognition: SpeechInput?
    @ObservationIgnored private var recognizer: RecognitionModel = .apple
    @ObservationIgnored private var whisper: WhisperSpeech?
    @ObservationIgnored private var playback: AudioPlayback?
    @ObservationIgnored private var synthesizer: SpeechPCM?
    @ObservationIgnored private var supertonic: SupertonicSpeech?
    @ObservationIgnored private var rate: Float = 1
    @ObservationIgnored private var volume: Float = 0.8
    @ObservationIgnored private var automaticRate = true
    @ObservationIgnored private var originalVolume: Float?
    @ObservationIgnored private var translation: OnDeviceTranslation?

    public init() {}

    public func configurePlayback(rate: Float, volume: Float, automatic: Bool) {
        self.rate = max(1, min(rate, Self.maximumRate))
        self.volume = volume
        automaticRate = automatic
        updatePlayback()
    }

    public func setOriginalVolume(_ value: Float) {
        originalVolume = max(0, min(value, 1))
        playback?.setOriginalVolume(originalVolume ?? 0)
    }

    public func start(target: CaptureTarget, pair: LanguagePair, device: AudioDeviceID?,
                      muteOriginal: Bool, subtitlesOnly: Bool, voice: String?,
                      supertonicVoice: SupertonicVoice? = nil, originalMix: Float? = nil,
                      translationEngine: TranslationEngine = .apple, recognitionModel: RecognitionModel = .apple) {
        guard generation == nil else { return }
        let id = UUID()
        generation = id
        originalVolume = originalMix
        preparing = true
        status = "モデルを準備中"
        message = ""
        source = ""
        draft = ""
        translated = ""
        transcript = LiveTranscript()
        pendingSpeech = 0
        skippedSpeech = 0
        skippedTranslation = 0
        effectiveRate = rate
        delay = DelaySamples()
        recognitionSeconds = nil
        translationSeconds = nil
        synthesisSeconds = nil
        tasks.append(Task { [weak self] in
            guard let self else { return }
            do {
                try await self.begin(id: id, target: target, pair: pair, device: device,
                                     muteOriginal: muteOriginal, subtitlesOnly: subtitlesOnly, voice: voice,
                                     supertonicVoice: supertonicVoice, translationEngine: translationEngine,
                                     recognitionModel: recognitionModel)
            } catch {
                self.fail(error, id: id)
            }
        })
    }

    public func stop() {
        generation = nil
        tap?.stop()
        tap = nil
        playback?.stop()
        playback = nil
        synthesizer?.stop()
        synthesizer = nil
        supertonic?.stop()
        supertonic = nil
        translation?.stop()
        translation = nil
        let analyzer = recognition?.analyzer
        recognition = nil
        whisper?.stop()
        whisper = nil
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        running = false
        preparing = false
        status = "停止中"
        inputLevel = 0
        queueSeconds = 0
        pendingSpeech = 0
        draft = ""
        transcript = LiveTranscript()
    }

    private func fail(_ error: Error, id: UUID) {
        guard generation == id else { return }
        stop()
        message = AudioFailure.displayKey(error, fallback: "音声翻訳を続けられませんでした。再生元を確認してもう一度お試しください。")
    }

    private func begin(id: UUID, target: CaptureTarget, pair: LanguagePair, device: AudioDeviceID?,
                       muteOriginal: Bool, subtitlesOnly: Bool, voice: String?,
                       supertonicVoice: SupertonicVoice?, translationEngine: TranslationEngine,
                       recognitionModel: RecognitionModel) async throws {
        if !subtitlesOnly, supertonicVoice != nil {
            guard SupertonicVoice.supports(pair.target) else {
                throw AudioFailure("Supertonic 3は中国語の読み上げに対応していません。")
            }
            guard SupertonicVoice.isInstalled else {
                throw AudioFailure("モデルカタログで利用条件とダウンロード状況を確認してください。")
            }
        }
        let translator = OnDeviceTranslation(pair: pair, engine: translationEngine)
        try await translator.requireReady()
        guard generation == id else { return }
        translation = translator
        let recognition: SpeechInput? = recognitionModel == .apple ? try await SpeechInput(pair: pair) : nil
        guard generation == id else { return }
        self.recognition = recognition
        self.recognizer = recognitionModel
        if recognition == nil {
            let worker = try WhisperSpeech(model: recognitionModel, language: pair.source)
            whisper = worker
            try await worker.prepare()
            guard generation == id else { return }
        }
        let monitor = originalVolume != nil && !subtitlesOnly
        let tap = try ProcessTap(target: target, mute: (muteOriginal || monitor) && !subtitlesOnly,
                                 monitorOriginal: monitor)
        self.tap = tap
        if !subtitlesOnly {
            playback = try AudioPlayback(device: device, rate: rate, volume: volume,
                                         originalTap: monitor ? tap : nil, originalVolume: originalVolume ?? 0)
            if supertonicVoice != nil { supertonic = try SupertonicSpeech() }
            else { synthesizer = SpeechPCM() }
        }

        let (phrases, phraseIn) = AsyncStream<Phrase>.makeStream(bufferingPolicy: .bufferingNewest(128))
        let (spoken, spokenIn) = AsyncStream<Phrase>.makeStream(bufferingPolicy: .bufferingNewest(128))
        status = "収録開始を待っています"
        if let recognition {
            try await startAppleRecognition(recognition, tap: tap, phrases: phraseIn, id: id)
        } else if let whisper {
            try startWhisperRecognition(whisper, tap: tap, phrases: phraseIn, id: id)
        }
        guard generation == id else { return }
        running = true
        preparing = false
        status = "翻訳中"

        tasks.append(Task { [weak self] in
            defer { spokenIn.finish() }
            do {
                for await phrase in phrases {
                    guard let self, self.generation == id else { return }
                    let began = ContinuousClock.now
                    let text = try await translator.translate(phrase.text)
                    guard self.generation == id else { return }
                    self.translationSeconds = Self.seconds(began.duration(to: .now))
                    if !text.isEmpty { UsageStatistics.shared.audioPhrase(reused: false) }
                    self.translated = Self.recent(self.translated, appending: text)
                    self.transcript.complete(phrase.text, translation: text, id: phrase.id)
                    if !subtitlesOnly && text.contains(where: { $0.isLetter || $0.isNumber }) {
                        switch spokenIn.yield(Phrase(text: text, audioEnd: phrase.audioEnd)) {
                        case .enqueued: self.pendingSpeech += 1
                        case .dropped: self.skippedSpeech += 1
                        case .terminated: return
                        @unknown default: break
                        }
                    }
                }
            } catch { self?.fail(error, id: id) }
        })
        if let player = playback {
            tasks.append(Task { [weak self] in
                do {
                    for await phrase in spoken {
                        guard let self, self.generation == id else { return }
                        // Keep headroom for one utterance while the text pipeline stays live.
                        try await player.waitUntilQueued(atMost: 8)
                        guard self.generation == id else { return }
                        self.pendingSpeech = max(0, self.pendingSpeech - 1)
                        try await self.speak(phrase, player: player, pair: pair, voice: voice,
                                             supertonicVoice: supertonicVoice, id: id)
                    }
                } catch { self?.fail(error, id: id) }
            })
        }
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.generation == id else { return }
                if let playback = self.playback, !playback.isRunning || playback.output.map({ !AudioInventory.isAlive($0) }) == true {
                    self.fail(AudioFailure("再生先との接続が切れました。"), id: id)
                    return
                }
                if kill(target.pid, 0) == -1 && errno == ESRCH {
                    self.fail(AudioFailure("対象アプリが終了しました。"), id: id)
                    return
                }
                self.updatePlayback()
            }
        })
    }

    private func startAppleRecognition(_ recognition: SpeechInput, tap: ProcessTap,
                                       phrases: AsyncStream<Phrase>.Continuation, id: UUID) async throws {
        let (audio, audioIn) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(24))
        try await recognition.analyzer.start(inputSequence: audio)
        guard generation == id else { await recognition.analyzer.cancelAndFinishNow(); return }
        try tap.start()
        let origin = ContinuousClock.now
        tasks.append(Task { [weak self] in
            defer { audioIn.finish() }
            do {
                guard let self else { return }
                try await self.pump(tap, format: recognition.format, analyzer: recognition.analyzer, id: id) {
                    if case .dropped = audioIn.yield(AnalyzerInput(buffer: $0)) {
                        throw AudioFailure("文字起こしの入力が追いつきませんでした。原音を復旧しました。")
                    }
                }
            } catch { self?.fail(error, id: id) }
        })
        tasks.append(Task { [weak self] in
            defer { phrases.finish() }
            var gate = SegmentGate()
            do {
                for try await event in recognition.transcriber.results {
                    guard let self, self.generation == id else { return }
                    let text = String(event.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !event.isFinal { self.draft = text; continue }
                    let end = CMTimeGetSeconds(CMTimeRangeGetEnd(event.range))
                    guard gate.accept(end: end, text: text, isFinal: true) else { continue }
                    self.publishPhrase(text, end: origin.advanced(by: .seconds(end)), into: phrases)
                }
                throw AudioFailure("音声認識が停止しました。")
            } catch { self?.fail(error, id: id) }
        })
    }

    private func startWhisperRecognition(_ worker: WhisperSpeech, tap: ProcessTap,
                                         phrases: AsyncStream<Phrase>.Continuation, id: UUID) throws {
        let (chunks, chunkInput) = AsyncStream<WhisperSpeech.Chunk>.makeStream(bufferingPolicy: .bufferingOldest(3))
        try tap.start()
        tasks.append(Task { [weak self] in
            defer { chunkInput.finish() }
            do {
                guard let self else { return }
                var segmenter = WhisperSpeech.Segmenter()
                try await self.pump(tap, format: worker.format, analyzer: nil, id: id) {
                    guard let chunk = segmenter.append($0) else { return }
                    if case .dropped = chunkInput.yield(chunk) {
                        throw AudioFailure("文字起こしの入力が追いつきませんでした。原音を復旧しました。")
                    }
                }
            } catch { self?.fail(error, id: id) }
        })
        tasks.append(Task { [weak self] in
            defer { phrases.finish() }
            do {
                for await chunk in chunks {
                    guard let self, self.generation == id else { return }
                    let text = try await worker.transcribe(chunk)
                    guard self.generation == id else { return }
                    if text.contains(where: { $0.isLetter || $0.isNumber }) {
                        self.publishPhrase(text, end: chunk.end, into: phrases)
                    }
                }
            } catch { self?.fail(error, id: id) }
        })
    }

    private func publishPhrase(_ text: String, end: ContinuousClock.Instant,
                               into phrases: AsyncStream<Phrase>.Continuation) {
        source = Self.recent(source, appending: text)
        draft = ""
        recognitionSeconds = max(0, Self.seconds(end.duration(to: .now)))
        UsageStatistics.shared.model(.recognition, recognizer.title, since: end)
        let phrase = Phrase(text: text, audioEnd: end)
        transcript.recognize(text, id: phrase.id)
        if case .dropped = phrases.yield(phrase) {
            skippedTranslation += 1
        }
    }

    private func speak(_ phrase: Phrase, player: AudioPlayback, pair: LanguagePair, voice: String?,
                       supertonicVoice: SupertonicVoice?, id: UUID) async throws {
        let began = ContinuousClock.now
        var first = true
        func enqueue(_ sample: AVAudioPCMBuffer) async throws {
            guard generation == id else { throw CancellationError() }
            let pending = try await player.enqueue(sample)
            guard generation == id else { throw CancellationError() }
            if first {
                synthesisSeconds = Self.seconds(began.duration(to: .now))
                let elapsed = max(0, Self.seconds(phrase.audioEnd.duration(to: .now)))
                updatePlayback()
                delay.record(elapsed + pending / Double(effectiveRate))
                first = false
            } else {
                updatePlayback()
            }
        }

        if let supertonic, let supertonicVoice {
            let text = pair.target == .ja ? JapaneseDubText.spoken(phrase.text) : phrase.text
            for sentence in SupertonicSpeech.chunks(text) {
                let sample = try await supertonic.audio(for: sentence, language: pair.target, voice: supertonicVoice)
                try await enqueueChunks(sample)
            }
        } else if let synthesizer {
            do {
                for try await sample in try synthesizer.audio(for: phrase.text, pair: pair, voiceID: voice) {
                    try await enqueue(sample)
                }
            } catch is SpeechChunkOverflow {
                if generation == id {
                    synthesizer.stop()
                    skippedSpeech += 1
                }
                return
            }
        }
        if first { throw AudioFailure("読み上げ音声が生成されませんでした。") }
        if !first {
            let engine: SpeechVoiceEngine = supertonic != nil && supertonicVoice != nil ? .supertonic : .system
            UsageStatistics.shared.model(.speech, engine.title, since: began)
        }

        func enqueueChunks(_ sample: AVAudioPCMBuffer) async throws {
            // Keep space in the playback queue even when a clip lasts several seconds.
            let chunkFrames = Int(sample.format.sampleRate * 8)
            let frames = Int(sample.frameLength)
            if frames <= chunkFrames {
                try await enqueue(sample)
            } else {
                guard let samples = sample.floatChannelData?[0] else { throw AudioFailure("音声形式が一致しません。") }
                for offset in stride(from: 0, to: frames, by: chunkFrames) {
                    let count = AVAudioFrameCount(min(chunkFrames, frames - offset))
                    guard let chunk = AVAudioPCMBuffer(pcmFormat: sample.format, frameCapacity: count),
                          let destination = chunk.floatChannelData?[0]
                    else { throw AudioFailure("読み上げ音声が生成されませんでした。") }
                    chunk.frameLength = count
                    destination.update(from: samples.advanced(by: offset), count: Int(count))
                    try await enqueue(chunk)
                }
            }
        }
    }

    private func pump(_ tap: ProcessTap, format outputFormat: AVAudioFormat, analyzer: SpeechAnalyzer?, id: UUID,
                      consume: (AVAudioPCMBuffer) throws -> Void) async throws {
        guard let native = AVAudioFormat(standardFormatWithSampleRate: tap.sampleRate, channels: 1),
              let block = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: 4_096),
              let channel = block.floatChannelData?[0] else { throw AudioFailure("認識用PCMを確保できません。") }
        let converter = PCMConverter(output: outputFormat)
        var lastInput = ContinuousClock.now
        var hasSpeech = false
        var quietFrames = 0
        var finalizer: Task<Void, Never>?
        defer { finalizer?.cancel() }
        while !Task.isCancelled && generation == id {
            guard tap.pcm.dropped == 0 else { throw AudioFailure("キャプチャが追いつきませんでした。原音を復旧しました。") }
            let frames = tap.pcm.read(channel, frames: Int(block.frameCapacity))
            if frames > 0 {
                lastInput = .now
                block.frameLength = AVAudioFrameCount(frames)
                let squared = UnsafeBufferPointer(start: channel, count: frames).reduce(Float(0)) { $0 + $1 * $1 }
                let rms = (squared / Float(frames)).squareRoot()
                inputLevel = min(1, rms * 4)
                if analyzer != nil && rms > 0.004 {
                    hasSpeech = true
                    quietFrames = 0
                } else if let analyzer, hasSpeech {
                    quietFrames += frames
                    if Double(quietFrames) / tap.sampleRate >= 0.65 {
                        hasSpeech = false
                        finalizer?.cancel()
                        finalizer = Task { [weak self] in
                            do { try await analyzer.finalize(through: nil) }
                            catch {
                                if !Task.isCancelled { self?.fail(error, id: id) }
                            }
                        }
                    }
                }
                let converted = try converter.convert(block)
                guard converted.frameLength > 0 else { continue }
                if converted === block {
                    guard let copy = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: block.frameLength),
                          let destination = copy.floatChannelData?[0] else { throw AudioFailure("認識用PCMを確保できません。") }
                    copy.frameLength = block.frameLength
                    destination.update(from: channel, count: frames)
                    try consume(copy)
                } else {
                    try consume(converted)
                }
            } else {
                if lastInput.duration(to: .now) > .seconds(8) {
                    throw AudioFailure("音声データを受け取れません。対象アプリの再生とシステムオーディオの収録権限を確認してください。")
                }
                try await Task.sleep(for: .milliseconds(15))
            }
        }
    }

    var playedBuffers: Int { playback?.playedBuffers ?? 0 }

    private func updatePlayback() {
        guard let playback else { return }
        queueSeconds = playback.queued
        let pressure = queueSeconds + Double(min(pendingSpeech, 8)) * 2
        let corrected = max(rate, min(Self.maximumRate, 1 + Float(max(0, pressure - 2)) * 0.05))
        effectiveRate = automaticRate ? corrected : rate
        playback.configure(rate: effectiveRate, volume: volume)
    }

    private static func recent(_ existing: String, appending text: String) -> String {
        String((existing.isEmpty ? text : existing + "\n" + text).suffix(2_000))
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
