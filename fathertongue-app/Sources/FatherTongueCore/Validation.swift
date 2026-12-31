@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Speech

@MainActor
public enum PhaseValidation {
    public static func readiness() async throws {
        print("SpeechTranscriber: \(SpeechTranscriber.isAvailable)")
        for pair in LanguagePair.validationPairs {
            let transcriber = try await SpeechInput.module(for: pair)
            print("\(pair.title) 認識: \(await AssetInventory.status(forModules: [transcriber])) · 翻訳: \(await OnDeviceTranslation(pair: pair).ready()) · 音声: \(SpeechPCM.voices(for: pair).count)")
        }
        for output in try AudioInventory.outputs() {
            print("出力: \(output.name) [\(output.uid)]")
        }
    }

    public static func fixture() async throws {
        for pair in LanguagePair.validationPairs {
            let source = pair == .englishToJapanese
                ? "This is a test of local speech recognition. The meeting begins tomorrow at ten."
                : "これは音声認識の動作確認です。明日の会議は午前十時に始まります。"
            let sourceVoice: LanguagePair = pair == .englishToJapanese ? .japaneseToEnglish : .englishToJapanese
            let buffers = try await synthesize(source, pair: sourceVoice)
            let recognizer = try await SpeechInput(pair: pair)
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            let collect = Task {
                var finals: [String] = []
                var gate = SegmentGate()
                for try await result in recognizer.transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let end = CMTimeGetSeconds(CMTimeRangeGetEnd(result.range))
                    if gate.accept(end: end, text: text, isFinal: result.isFinal) { finals.append(text) }
                }
                return finals.joined(separator: " ")
            }
            let first = ContinuousClock.now
            do {
                try await recognizer.analyzer.start(inputSequence: stream)
                let converter = PCMConverter(output: recognizer.format)
                for buffer in buffers {
                    let pcm = try converter.convert(buffer)
                    if pcm.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: pcm)) }
                }
                continuation.finish()
                try await recognizer.analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                continuation.finish()
                await recognizer.analyzer.cancelAndFinishNow()
                collect.cancel()
                throw error
            }
            let sourceText = try await collect.value
            let recognized = ContinuousClock.now
            guard !sourceText.isEmpty else { throw AudioFailure("音声認識の確定結果が空でした。") }
            let translator = OnDeviceTranslation(pair: pair)
            guard await translator.ready() else { throw AudioFailure("翻訳モデルが未導入です。") }
            let translated = try await translator.translate(sourceText)
            let afterTranslation = ContinuousClock.now
            let output = try await synthesize(translated, pair: pair)
            let afterSynthesis = ContinuousClock.now
            let seconds = output.reduce(0.0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
            let sampleEnergy = output.reduce(0.0) { $0 + energy($1) }
            guard seconds > 0, sampleEnergy > 0 else { throw AudioFailure("読み上げPCMが無音でした。") }
            print("\(pair.title) 原文: \(sourceText)")
            print("\(pair.title) 訳文: \(translated)")
            print(String(format: "認識 %.2f秒 · 翻訳 %.2f秒 · PCM生成 %.2f秒 · PCM %.2f秒",
                         ListeningController.seconds(first.duration(to: recognized)),
                         ListeningController.seconds(recognized.duration(to: afterTranslation)),
                         ListeningController.seconds(afterTranslation.duration(to: afterSynthesis)), seconds))
        }
    }

    public static func tap(app: String, mute: Bool) async throws {
        let target = try target(for: app)
        let processes = try AudioInventory.processes(matching: target)
        let tap = try ProcessTap(target: target, mute: mute)
        try tap.start()
        defer { tap.stop() }
        print("\(target.name): \(processes.count) audio processes, \(tap.sampleRate) Hz, mute=\(mute)")
        var scratch = [Float](repeating: 0, count: 4096)
        var frames = 0
        var peak: Float = 0
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            let count = scratch.withUnsafeMutableBufferPointer { tap.pcm.read($0.baseAddress!, frames: $0.count) }
            frames += count
            for value in scratch.prefix(count) { peak = max(peak, abs(value)) }
            if count == 0 { try await Task.sleep(for: .milliseconds(10)) }
        }
        print("frames=\(frames) peak=\(peak) dropped=\(tap.pcm.dropped)")
        guard frames > 0, peak > 0.0001, tap.pcm.dropped == 0 else {
            throw AudioFailure("非無音のPCMを確認できませんでした。再生状態と収録権限を確認してください。")
        }
    }

    private static func target(for app: String) throws -> CaptureTarget {
        let selected: CaptureTarget? = if let pid = pid_t(app), pid > 1 {
            CaptureTarget(pid: pid, name: "PID \(pid)", bundleID: nil, bundlePath: nil)
        } else {
            AudioInventory.applications().first(where: { $0.name == app || $0.bundleID == app })
        }
        guard let target = selected else {
            throw AudioFailure("対象アプリを開いてから実行してください。")
        }
        return target
    }

    public static func listen(app: String, mute: Bool) async throws {
        let target = try target(for: app)
        let controller = ListeningController()
        controller.configurePlayback(rate: 1, volume: 0.17, automatic: true)
        controller.start(target: target, pair: .englishToJapanese, device: nil,
                         muteOriginal: mute, subtitlesOnly: false, voice: nil)
        defer { controller.stop() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        var inputPeak: Float = 0
        while ContinuousClock.now < deadline {
            if !controller.message.isEmpty { throw AudioFailure(controller.message) }
            inputPeak = max(inputPeak, controller.inputLevel)
            if controller.delay.count > 0 && controller.playedBuffers > 0 {
                guard inputPeak > 0, !controller.source.isEmpty, !controller.translated.isEmpty else {
                    throw AudioFailure("入力と訳文を確認できませんでした。")
                }
                print("原文: \(controller.source)")
                print("訳文: \(controller.translated)")
                print("inputPeak=\(inputPeak), playbackSegments=\(controller.delay.count), playedBuffers=\(controller.playedBuffers), estimatedMedian=\(controller.delay.percentile(0.5) ?? 0) s")
                controller.stop()
                print("停止確認: \(controller.status)")
                return
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        print("inputPeak=\(inputPeak), finalChars=\(controller.source.count), draftChars=\(controller.draft.count), translatedChars=\(controller.translated.count), playbackSegments=\(controller.delay.count), queued=\(controller.queueSeconds)")
        throw AudioFailure("時間内に入力から訳音声の再生完了まで確認できませんでした。")
    }

    public static func route(uid: String) async throws {
        guard let device = try AudioInventory.outputs().first(where: { $0.uid == uid }) else {
            throw AudioFailure("指定した出力先がありません。checkでUIDを確認してください。")
        }
        let output = try AudioPlayback(device: device.id, rate: 1, volume: 0.2)
        defer { output.stop() }
        let buffers = try await synthesize("This is a local audio routing test.", pair: .japaneseToEnglish)
        for pcm in buffers { try await output.enqueue(pcm) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while output.queued > 0.005 {
            guard output.isRunning, ContinuousClock.now < deadline else {
                throw AudioFailure("出力の再生完了を確認できませんでした。")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        print("\(device.name): 再生完了コールバックを確認")
    }

    public static func playbackBackpressure() async throws {
        let player = try AudioPlayback(device: nil, rate: 1, volume: 0)
        defer { player.stop() }
        guard let sample = AVAudioPCMBuffer(pcmFormat: player.format, frameCapacity: 4_800),
              let data = sample.floatChannelData?[0] else { throw AudioFailure("検証PCMを作成できません。") }
        sample.frameLength = sample.frameCapacity
        data.initialize(repeating: 0, count: Int(sample.frameLength))
        var maximum = 0.0
        for _ in 0..<206 {
            try await player.enqueue(sample)
            maximum = max(maximum, player.queued)
        }
        guard player.isRunning, player.playedBuffers > 0, maximum >= 19.9, maximum <= 20 else {
            throw AudioFailure("再生待ち上限での再開を確認できませんでした。")
        }
        print("20.6秒分を投入 · 再生待ち最大 \(maximum) 秒 · 再生済み \(player.playedBuffers) ブロック · 再生継続")
    }

    public static func writeFixture(at url: URL) async throws {
        let buffers = try await synthesize("This is a short test of online and offline speech translation. Tomorrow's meeting starts at ten. Please bring the printed agenda.", pair: .japaneseToEnglish)
        guard let sample = buffers.first else { throw AudioFailure("音声がありません。") }
        let file = try AVAudioFile(forWriting: url, settings: sample.format.settings)
        for buffer in buffers { try file.write(from: buffer) }
    }

    private static func synthesize(_ text: String, pair: LanguagePair) async throws -> [AVAudioPCMBuffer] {
        let synth = SpeechPCM()
        var buffers: [AVAudioPCMBuffer] = []
        var seconds = 0.0
        for try await pcm in try synth.audio(for: text, pair: pair) {
            seconds += Double(pcm.frameLength) / pcm.format.sampleRate
            guard seconds <= 30 else {
                synth.stop()
                throw AudioFailure("検証音声の上限を超えました。")
            }
            buffers.append(pcm)
        }
        return buffers
    }

    private static func energy(_ buffer: AVAudioPCMBuffer) -> Double {
        let frames = Int(buffer.frameLength)
        if let samples = buffer.floatChannelData?[0] {
            return UnsafeBufferPointer(start: samples, count: frames).reduce(0) { $0 + Double(abs($1)) }
        }
        if let samples = buffer.int16ChannelData?[0] {
            return UnsafeBufferPointer(start: samples, count: frames).reduce(0) { $0 + Double(abs(Int($1))) }
        }
        if let samples = buffer.int32ChannelData?[0] {
            return UnsafeBufferPointer(start: samples, count: frames).reduce(0) { $0 + Double(abs(Int($1))) }
        }
        return 0
    }
}
