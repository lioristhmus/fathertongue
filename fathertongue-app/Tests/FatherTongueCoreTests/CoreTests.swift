import FatherTongueCore
import Foundation

@main
struct CoreTests {
    static func main() async throws {
        try testRingWrapAndOverflow()
        try testOnlyNewFinalPhrasesEnterThePipeline()
        try testDelaySamplesAreBounded()
        try testLiveTranscript()
        try testContinuousDub()
        try testDubPacing()
        try testLiveSpeechRate()
        try testJapaneseDubPronunciations()
        try await testLegacyAudioRemoval()
        try testFileProtocol()
        try testLiveProtocol()
        try await testLiveNotebook()
        try await testLegacyNotebooks()
        try testNativeLanguages()
        try await testSpokenLanguage()
        try testDubLanguageAndVoice()
        try testDocumentSegments()
        try testRouting()
        try testIndependentProfiles()
        try testPlaybackBoundaries()
        try testWritingCatalog()
        try await testHubCatalog()
        try await testVideoNotes()
        try await testVideoBookmarks()
        try testUsage()
        try testPlaybackUsage()
        try testModelLicenses()
        print("27 core tests passed")
        if CommandLine.arguments.contains("--laya") { try await exerciseRouting() }
    }

    static func testHubCatalog() async throws {
        for model in TranslationEngine.allCases {
            try expect(TranslationEngine(rawValue: model.rawValue), model)
        }
        for model in RecognitionModel.allCases {
            try expect(RecognitionModel(rawValue: model.rawValue), model)
        }
        try expect(RecognitionModel(rawValue: "../bad"), nil)
        try expect(TranslationEngine(rawValue: "hf-not-registered"), nil)
        for kind in [HubModel.Kind.recognition, .translation, .classification, .voice] {
            for invalid in ["https://huggingface.co@localhost/org/model",
                            "https://huggingface.co/x/../file.py",
                            "https://huggingface.co/org/model?token=x",
                            "https://huggingface.co/org/%2Fetc",
                            "https://huggingface.co/org/model/blob/main/install.py"] {
                do {
                    _ = try await HubModel.resolve(invalid, for: kind)
                    try expect(true, false)
                } catch is AudioFailure { continue }
            }
        }
    }

    static func testWritingCatalog() throws {
        let prefix = "https://huggingface.co/mlx-community/"
        try expect(WritingModel.repositoryName(prefix + "Qwen3.5-2B-MLX-4bit/"), "Qwen3.5-2B-MLX-4bit")
        for value in ["http://huggingface.co/mlx-community/A-4bit", prefix + "../A-4bit",
                      prefix + "A%2FB-4bit", prefix + "A-4bit?token=abc", prefix + "A-4bit/tree/main",
                      prefix + "A-8bit", "https://huggingface.co.example/mlx-community/A-4bit"] {
            try expect(WritingModel.repositoryName(value), nil)
        }
        try expect(WritingModel(rawValue: "qwen4"), .qwen4)
        try expect(WritingModel(rawValue: "qwen9"), .qwen9)
        try expect(WritingModel(rawValue: "../bad"), nil)
        try expect(WritingModel.apple.removableCache, nil)
        for model in [WritingModel.qwenSmall, .qwen2, .qwen4, .qwen9] {
            try expect(model.downloadArguments[1].count, 40)
            try expect(model.downloadArguments.last, "writing")
            try expect(model.downloadArguments[2].hasSuffix("/Writing Models/" + model.id), true)
        }
    }

    static func testPlaybackBoundaries() throws {
        let t = ContinuousClock.now
        var clock = VideoClock()
        func tick(_ time: Double, _ elapsed: Double, _ playing: Bool = true, _ revision: Int = 0) -> Range<Double>? {
            clock.sample(time: time, playing: playing, rate: 2, revision: revision, at: t.advanced(by: .seconds(elapsed)))
        }
        try expect(tick(2, 0), nil)
        try expect(tick(6, 2), 2..<6)
        try expect(tick(23, 2.1, true, 1), nil)
        try expect(tick(25, 3.1, false, 1), 23..<25)
        try expect(tick(26, 4, true, 1), nil)
        try expect(tick(2, 4.1, true, 2), nil)
        try expect(tick(12, 9, true, 2), nil)
        try expect(tick(27, 9.1, true, 2), nil)
    }

    static func testContinuousDub() throws {
        let lines = ["前の文。", "続きの文。"]
        try expect(DubParagraphs.split(DubParagraphs.join(lines), count: 2), lines)
        for invalid in ["[00] x", "[00] x\n[00] y", "[01] x\n[00] y", "[00] \n[01] y", "[00] x [01] y\n[01] z"] {
            try expect(DubParagraphs.split(invalid, count: 2) == nil, true)
        }
        for speed in [1.0, 2.0] {
            func pace(_ point: Double) -> DubPacing {
                DubPacing(seconds: 3, point: point, end: 10, next: 11, duration: 60, requested: speed, continuousStart: 0)
            }
            try expect(pace(0).tempo, speed)
            try expect(pace(3).tempo > pace(0).tempo, true)
            try expect(pace(10).videoRate, speed)
            try expect(pace(10).tempo <= (speed == 1 ? 1.5 : 2.35), true)
        }
    }

    static func testLiveSpeechRate() throws {
        try expect(DubPacing.voiceSpeed(at: 0.5), DubPacing.normalVoice)
        try expect(DubPacing.voiceSpeed(at: 4), DubPacing.voiceSpeed(at: 2))
        // A live clip synthesized at 2x can be heard again at 1x after a
        // rewind. The two speed adjustments must not compound.
        for recorded in [1.0, 1.5, 2.0] {
            let speed = DubPacing.voiceSpeed(at: recorded)
            let ratio = speed / DubPacing.normalVoice
            for requested in [1.0, 1.5, 2.0] {
                let now = DubPacing(seconds: 2 / ratio, point: 0, end: 4, next: nil, duration: 60,
                                    requested: requested, continuousStart: 0, voiceSpeed: speed)
                let late = DubPacing(seconds: 2 / ratio, point: 5, end: 4, next: nil, duration: 60,
                                     requested: requested, continuousStart: 0, voiceSpeed: speed)
                try expect(abs(now.tempo * ratio - requested) < 0.0001, true)
                try expect(late.tempo > now.tempo && late.tempo * ratio <= 2.3501, true)
                try expect(late.videoRate, requested)
            }
        }
    }

    static func testDubPacing() throws {
        try expect(DubPacing.discontinuity(delta: 2, elapsed: 1, rate: 2), false)
        try expect(DubPacing.discontinuity(delta: 0, elapsed: 1, rate: 2), false)
        try expect(DubPacing.discontinuity(delta: 8, elapsed: 1, rate: 2), true)
        try expect(DubPacing.discontinuity(delta: -2, elapsed: 1, rate: 2), true)
        let gap = DubPacing(seconds: 2.5, point: 0, end: 1, next: 4, duration: 59, requested: 1)
        try expect(gap.tempo, 1)
        try expect(gap.videoRate, 1)
        for speed in [1.0, 2.0] {
            var time = 0.0
            for start in 0..<60 {
                let end = Double(start + 1)
                let p = DubPacing(seconds: 2.4, point: time, end: end, next: end, duration: 90, requested: speed)
                try expect(p.tempo <= (speed == 1 ? 1.32 : 2.1), true)
                try expect(p.videoRate <= speed, true)
                time += p.videoRate * (2.4 / p.tempo + 0.12)
                try expect(time <= end + DubPacing.grace, true)
            }
        }
        let last = DubPacing(seconds: 3, point: 57, end: 59, next: nil, duration: 59, requested: 1)
        try expect(last.videoRate * 3 / last.tempo < 2, true)
    }

    static func testIndependentProfiles() throws {
        let key = "test.fathertongue." + UUID().uuidString
        let d = UserDefaults(suiteName: key)!
        defer { d.removePersistentDomain(forName: key) }
        d.set("plamo2", forKey: "textTranslationEngine")
        d.set("laya", forKey: "translationEngine")
        d.set("translateGemma", forKey: "laya.audio.specialist")
        let text = TranslationScope.text, audio = TranslationScope.audio, yt = TranslationScope.youtube
        try expect(TranslationScope.youtubeLinked(in: d), true)
        text.save(.laya, in: d)
        text.assign(.plamo08, to: .specialist, in: d)
        try expect(text.fixed(in: d), .plamo2)
        TranslationScope.linkYouTube(false, in: d)
        try expect(yt.engine(in: d), .laya)
        try expect(yt.assigned(.specialist, in: d), .translateGemma)
        yt.assign(.apple, to: .specialist, in: d)
        yt.save(.plamo8, in: d)
        TranslationScope.linkYouTube(true, in: d)
        audio.save(.plamo2, in: d)
        TranslationScope.linkYouTube(false, in: d)
        try expect(yt.engine(in: d), .plamo8)
        try expect(yt.assigned(.specialist, in: d), .apple)
        try expect(text.model(.specialist, available: [.apple], in: d), nil)
        try expect(text.assigned(.specialist, in: d), .plamo08)
        try expect(audio.assigned(.specialist, in: d), .translateGemma)
    }

    static func testRouting() throws {
        try expect(TranslationTier.everyday.order(document: true, preference: nil).first, .apple)
        try expect(TranslationTier.specialist.order(document: true, preference: nil).first, .plamo2)
        try expect(TranslationTier.specialist.order(document: false, preference: nil).first, .plamo2)
        try expect(TranslationTier.general.order(document: false, preference: .plamo8).first, .plamo8)
        try expect(TranslationTier.general.order(document: false, preference: .laya).contains(.laya), false)
        try expect(TranslationTier.general.key(document: false) == TranslationTier.general.key(document: true), false)
    }

    @MainActor static func exerciseRouting() async throws {
        let translator = OnDeviceTranslation(pair: .englishToJapanese, engine: .laya)
        defer { translator.stop(); OnDeviceTranslation.unloadClassifier() }
        try await translator.requireReady()
        let samples: [(String, TranslationTier, Bool)] = [
            ("Good morning! How are you today?", .everyday, true),
            ("This week the company announced that sales had risen by ten percent.", .general, true),
            ("We perform a blow-up along a smooth center to resolve the singularity.", .specialist, true),
            ("The kernel of this linear map is a vector subspace.", .specialist, false)]
        for (text, tier, document) in samples {
            let start = ContinuousClock.now
            let route = try await translator.resolve(text, document: document)
            print(tier.rawValue, translator.lastTier?.rawValue ?? "failed", route.engine.rawValue, start.duration(to: .now))
            try expect(translator.lastTier, tier)
            let answer = try await route.translate(text, document: document)
            print(answer, start.duration(to: .now))
            try expect(SpeechLanguage.detect(in: answer), .ja)
        }
    }

    static func expect<T: Equatable>(_ got: T, _ wanted: T, line: Int = #line) throws {
        if got != wanted { throw AudioFailure("CoreTests.swift:\(line): expected \(wanted), got \(got)") }
    }

    static func testDocumentSegments() throws {
        try expect(TextSegment.split("  Hello  \r\n\r\n\tWorld!\n"),
                   [.literal("  "), .translate("Hello"), .literal("  \r\n\r\n\t"), .translate("World!"), .literal("\n")])
        for input in ["", "   ", "1234\t\n", String(repeating: "A sentence.  ", count: 150),
                      String(repeating: "翻訳", count: 700), String(repeating: "a", count: 419) + "  b"] {
            var restored = ""
            for part in TextSegment.split(input) {
                switch part {
                case .translate(let value):
                    try expect((1...420).contains(value.count), true)
                    restored += value
                case .literal(let value): restored += value
                }
            }
            try expect(restored, input)
        }
    }

    static func testRingWrapAndOverflow() throws {
        let ring = try PCMQueue(capacity: 4)
        try expect([Float(1), 2, 3].withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: 3) }, 3)
        var output = [Float](repeating: 0, count: 4)
        try expect(output.withUnsafeMutableBufferPointer { ring.read($0.baseAddress!, frames: 2) }, 2)
        try expect(Array(output.prefix(2)), [1, 2])
        try expect([Float(4), 5, 6, 7].withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: 4) }, 3)
        try expect(ring.dropped, 1)
        try expect(output.withUnsafeMutableBufferPointer { ring.read($0.baseAddress!, frames: 4) }, 4)
        try expect(output, [3, 4, 5, 6])
    }

    static func testOnlyNewFinalPhrasesEnterThePipeline() throws {
        var gate = SegmentGate()
        try expect(gate.accept(end: 1.1, text: "Draft", isFinal: false), false)
        try expect(gate.accept(end: 0.8, text: " ", isFinal: true), false)
        try expect(gate.accept(end: 1.0, text: ".", isFinal: true), false)
        try expect(gate.accept(end: 1.2, text: "First.", isFinal: true), true)
        try expect(gate.accept(end: 1.2, text: "First.", isFinal: true), false)
        try expect(gate.accept(end: 2.8, text: "First.", isFinal: true), true)
    }

    static func testLiveTranscript() throws {
        var transcript = LiveTranscript()
        let first = UUID(), second = UUID()
        transcript.recognize("Hello", id: first)
        transcript.recognize("Hello", id: second)
        transcript.complete("Hello", translation: "こんにちは", id: first)
        try expect(transcript.pending?.id, second)
        try expect(transcript.lines.first?.translation, "こんにちは")
        transcript.complete("Hello", translation: "もしもし", id: second)
        try expect(transcript.pending, nil)
        try expect(transcript.lines.map(\.id), [first, second])
        transcript.complete("Goodbye", translation: "またね")
        try expect(transcript.lines.map(\.source), ["Hello", "Goodbye"])
        try expect(transcript.lines.map(\.translation), ["もしもし", "またね"])
        transcript = LiveTranscript()
        try expect(transcript.lines.isEmpty, true)
        try expect(transcript.pending, nil)
    }

    static func testDelaySamplesAreBounded() throws {
        var values = DelaySamples()
        for n in 0..<300 { values.record(Double(n)) }
        try expect(values.count, 256)
        try expect(values.percentile(0.5), 171)
        try expect(values.percentile(0.95), 287)
    }
    static func testJapaneseDubPronunciations() throws {
        try expect(JapaneseDubText.spoken("視聴者に、um Open AIのＧＰＴとClaudeを紹介します。"),
                   "視聴者に、ええと オープンエーアイのジーピーティーとクロードを紹介します。")
        try expect(JapaneseDubText.spoken("Mina Satoの講演です。"), "ミナ サトの講演です。")
        try expect(JapaneseDubText.spoken("正解率は９％です。"), "正解率は九パーセントです。")
    }
    static func testSpokenLanguage() async throws {
        try expect(SpokenLanguage.best([:], preferred: [.en]), nil)
        let uncertain: [SpeechLanguage: Float] = [.ja: 0.30, .en: 0.46]
        try expect(SpokenLanguage.best(uncertain, preferred: [.en], native: .ja, short: true), .ja)
        try expect(SpokenLanguage.best(uncertain, preferred: [.en], native: .ja, short: false), .en)
        try expect(SpokenLanguage.best([.fr: 0.29, .es: 0.40], preferred: [], native: .fr, short: true), .fr)
        try expect(SpokenLanguage.best([.fr: 0.04, .es: 0.95], preferred: [.fr], native: .fr, short: true), .es)
        try expect(SpokenLanguage.best([.de: 0.10], preferred: [.de], native: .de, short: true), nil)
        try expect(SpokenLanguage.best([.uk: 0.03, .bg: 0.01], preferred: [.uk]), nil)
        try expect(SpokenLanguage.best([.es: 0.46, .pt: 0.49], preferred: [.ko, .es]), .es)
        try expect(SpokenLanguage.best([.es: 0.46, .pt: 0.49], preferred: []), .pt)
        try expect(SpokenLanguage.best([.es: 0.06, .pt: 0.91], preferred: [.es]), .pt)
        for lang in SpeechLanguage.allCases {
            try expect(lang.rawValue.utf8.count, 2)
            try expect(SpokenLanguage.best([lang: 0.94], preferred: [.ko, .hi]), lang)
        }
        try expect(SpokenLanguage.transcriptLanguage("東京駅から新幹線で京都に行きます"), .ja)
        try expect(SpokenLanguage.transcriptLanguage("あしたの午後、図書館で新しい本を探しましょう。"), .ja)
        try expect(SpokenLanguage.transcriptLanguage("내일 오후에 도서관에 가서 새로운 책을 찾아 봅시다"), .ko)
        try expect(SpokenLanguage.transcriptLanguage("明天下午我们去图书馆找一本新书吧。"), .zh)
        try expect(SpokenLanguage.transcriptLanguage("Tomorrow we are going to the library to find a new book."), .en)
        for short in ["", "Tokyo", "GitHub", "東京", "123456789.0123"] {
            try expect(SpokenLanguage.transcriptLanguage(short), nil)
        }
        let models = RecognitionModel.allCases
        try expect(Set(models.map(\.rawValue)).count, models.count)
        try expect(Set(models.compactMap(\.specializedLanguage)).isSuperset(of: [.en, .ko, .fr, .zh, .vi, .es, .sv, .de, .it]), true)
        for model in models {
            try expect(RecognitionModel(rawValue: model.rawValue), model)
            if case .specialist(let asset) = model {
                try expect(asset.revision.count, 40)
                try expect(asset.sha256.count, 64)
                try expect(asset.sha256.allSatisfy(\.isHexDigit), true)
                try expect(asset.bytes > 0 && asset.filename.hasSuffix(".bin"), true)
            }
            if let code = model.specializedLanguage {
                try expect(model.supportsLanguageDetection, false)
                try expect(SpeechLanguage.allCases.filter(model.supports), [code])
                let other = code == .ja ? SpeechLanguage.en : .ja
                let pair = LanguagePair(source: other, target: code)
                try expect(await model.availability(for: pair), .unsupported)
            }
        }
        try expect(RecognitionModel.largeV3TurboQ5.supportsLanguageDetection, true)
        for model in models where !model.supportsLanguageDetection {
            try expect(model.supportsLanguageDetection, false)
            let input = AsyncThrowingStream<[Float], Error>.makeStream()
            input.continuation.finish()
            do {
                _ = try await model.dictate(input.stream, language: nil) { _, _, _ in }
                try expect(false, true)
            } catch DictationDetectionError.unsupportedModel {}
        }
    }

    static func testNativeLanguages() throws {
        try expect(SpeechLanguage.fr.alternative(preferred: [.fr, .ko], system: ["de-DE"]), .ko)
        try expect(SpeechLanguage.fr.alternative(preferred: [], system: ["fr-CA", "sv-SE"]), .sv)
        try expect(SpeechLanguage.en.alternative(preferred: [], system: ["en-US"]), .es)
        try expect(SpeechLanguage.uk.alternative(preferred: [.uk], system: ["xx"]), .en)
        for native in SpeechLanguage.allCases {
            let options = SpeechLanguage.ordered(native: native, favorites: [native, .fr, .fr, .ar],
                                                 locale: Locale(identifier: native.rawValue))
            try expect(options.first, native)
            try expect(options.count, SpeechLanguage.allCases.count)
            try expect(Set(options), Set(SpeechLanguage.allCases))
            try expect(native.alternative(preferred: [native], system: []) != native, true)
            if native != .fr && native != .ar { try expect(Array(options.prefix(3)), [native, .fr, .ar]) }
        }
    }

    static func testDubLanguageAndVoice() throws {
        try expect(SpeechLanguage.matching("zh-Hant-TW"), .zh)
        try expect(SpeechLanguage.matching("ko-KR"), .ko)
        try expect(SpeechLanguage.matching("nl-NL"), .nl)
        try expect(SpeechLanguage.matching("id-ID"), .idn)
        try expect(SpeechLanguage.matching("he-IL"), nil)
        try expect(SpeechLanguage.allCases.filter(SupertonicVoice.supports).count, 31)
        try expect(SupertonicVoice.supports(.zh), false)
        try expect(SpeechVoiceEngine.supertonic.available(for: .zh), .system)
        try expect(SpeechVoiceEngine.supertonic.available(for: .fr), .supertonic)
        try expect(SpeechVoiceEngine.system.available(for: .ko), .system)
        try expect(YouTubeVoiceEngine.allCases, [.system, .supertonic])
        let spanish = "La reunión empieza mañana a las diez. Cada persona puede enviar sus preguntas al equipo de coordinación."
        try expect(SpeechLanguage.detect(in: spanish), .es)
        try expect(SpeechLanguage.detect(in: "Les cours auront lieu à partir du mois prochain. Il est important de respecter les horaires."), .fr)

    }

    static func testLegacyAudioRemoval() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: directory) }
        let cache = YouTubeDubCache(directory: directory)
        try expect(try await cache.byteCount(), 0)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let clip = directory.appending(path: String(repeating: "a", count: 64) + ".pcm")
        let unrelated = directory.appending(path: "other.pcm")
        let alias = directory.appending(path: String(repeating: "b", count: 64) + ".pcm")
        let folder = directory.appending(path: String(repeating: "c", count: 64) + ".pcm")
        for file in [clip, unrelated] { try Data([4, 3, 2, 1]).write(to: file) }
        try fm.createSymbolicLink(at: alias, withDestinationURL: unrelated)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try expect(try await cache.byteCount(), 4)
        try expect(fm.fileExists(atPath: clip.path), true)
        try await cache.clear()
        try expect(try await cache.byteCount(), 0)
        try expect(fm.fileExists(atPath: clip.path), false)
        for file in [unrelated, alias, folder] { try expect(fm.fileExists(atPath: file.path), true) }
    }

    static func testLiveProtocol() throws {
        let cue: [String: Any] = ["text": "Hello", "start": 2, "end": 4]
        let live: [String: Any] = [
            "action": "visibleCaption", "service": "youtube", "session": UUID().uuidString, "time": 2,
            "duration": 10, "rate": 2, "playing": true, "revision": 0, "saveNotes": false, "cues": [cue]
        ]
        func parse(_ changes: [String: Any]) throws -> DubRequest? {
            DubRequest.parse(try JSONSerialization.data(withJSONObject: live.merging(changes) { _, b in b }))
        }
        try expect(try parse([:]) != nil, true)
        try expect(try parse([:])?.video, nil)
        try expect(try parse(["playing": false, "cues": []]) != nil, true)
        try expect(try parse(["saveNotes": true, "videoId": "FTdemo_0001"])?.video?.id, "live:yt:FTdemo_0001")
        try expect(try parse(["saveNotes": true, "service": "x", "videoId": "123", "mediaIndex": 2])?.video?.id,
                   "live:x:123:2")
        let invalid: [[String: Any]] = [
            ["saveNotes": true], ["videoId": "FTdemo_0001"], ["noteName": "test"], ["service": "other"],
            ["saveNotes": true, "videoId": "123", "service": "x"], ["authorized": true],
            ["saveNotes": true, "videoId": "123", "service": "x", "mediaIndex": 2, "noteName": "test"],
            ["cues": [cue, cue]], ["time": 4], ["time": 1.9], ["playing": false], ["url": "https://example.org"],
            ["cues": [cue, ["text": "Later", "start": 5, "end": 7]]], ["fileKey": String(repeating: "a", count: 64)]
        ]
        for bad in invalid { try expect(try parse(bad) == nil, true) }
    }

    static func testFileProtocol() throws {
        let base: [String: Any] = [
            "action": "localFile", "session": UUID().uuidString, "time": 0, "duration": 10, "rate": 2,
            "playing": true, "revision": 0, "authorized": true, "saveNotes": false,
            "cues": [["text": "Hello", "start": 0, "end": 1]]
        ]
        func parse(_ changes: [String: Any]) throws -> DubRequest? {
            DubRequest.parse(try JSONSerialization.data(withJSONObject: base.merging(changes) { _, b in b }))
        }
        let key = String(repeating: "a", count: 64)
        try expect(try parse([:]) != nil, true)
        try expect(try parse([:])?.video, nil)
        try expect(try parse(["fileKey": key, "saveNotes": true])?.video?.id, "file:" + key)
        let invalid: [[String: Any]] = [
            ["action": "sample"], ["action": "audioStart"], ["action": "audioPing"], ["authorized": false],
            ["postId": "1200"], ["videoId": "FTdemo_0001"], ["fileKey": key], ["noteName": "hidden"],
            ["saveNotes": true], ["saveNotes": NSNull()], ["saveNotes": true, "fileKey": "/path"],
            ["saveNotes": true, "fileKey": key, "noteName": "/file"], ["rate": 6], ["duration": 0],
            ["cues": [["text": "early", "start": 0, "end": 1, "url": "https://example.org"]]]
        ]
        for change in invalid { try expect(try parse(change) == nil, true) }
    }
}
