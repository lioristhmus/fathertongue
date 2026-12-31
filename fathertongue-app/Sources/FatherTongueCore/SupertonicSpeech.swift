@preconcurrency import AVFoundation
import Darwin
import Foundation
import Observation

public enum SpeechVoiceEngine: String, CaseIterable, Identifiable, Sendable {
    case system, supertonic

    /// A change of language must not overwrite the user's preferred engine.
    public func available(for language: SpeechLanguage) -> Self {
        self == .supertonic && !SupertonicVoice.supports(language) ? .system : self
    }

    public var id: Self { self }
    @MainActor public var managedDownload: URL? {
        guard self == .supertonic, FileManager.default.fileExists(atPath: SupertonicSpeech.builtinModel.path) else { return nil }
        return SupertonicSpeech.builtinModel
    }
    public var title: String {
        switch self {
        case .system: "macOS標準"
        case .supertonic: HubModel.selected(.voice)?.title ?? "Supertonic 3"
        }
    }
}

public enum SupertonicVoice: String, CaseIterable, Identifiable, Sendable {
    case m1 = "M1", m2 = "M2", m3 = "M3", m4 = "M4", m5 = "M5"
    case f1 = "F1", f2 = "F2", f3 = "F3", f4 = "F4", f5 = "F5"

    public var id: Self { self }
    public static let defaultVoice: Self = .m1

    @MainActor public static var isInstalled: Bool { SupertonicSpeech.installed }

    @MainActor public static var builtinInstalled: Bool { SupertonicSpeech.builtinInstalled }
    @MainActor public static var builtinFilesInstalled: Bool { SupertonicSpeech.builtinFilesInstalled }

    public static func supports(_ language: SpeechLanguage) -> Bool {
        language != .zh
    }
}

@MainActor
final class SupertonicSpeech {
    private struct Command: Encodable {
        let text: String
        let language: String
        let voice: String
        let liveSpeed: Double?
    }

    private struct Reply: Decodable, Sendable { let ready: Bool }

    private static let directory = URL.applicationSupportDirectory
        .appending(path: "fathertongue/Supertonic 3", directoryHint: .isDirectory)
    private static var python: URL { HubModel.selected(.voice)?.python ?? builtinPython }
    private static let builtinPython = directory.appending(path: "runtime/bin/python")
    private static var model: URL { HubModel.selected(.voice)?.directory ?? builtinModel }
    static let builtinModel = directory.appending(path: "model", directoryHint: .isDirectory)
    private static var worker: URL? { Bundle.main.url(forResource: "supertonic-worker", withExtension: "py") }

    static var installed: Bool { HubModel.selected(.voice)?.installed ?? builtinInstalled }
    static var builtinInstalled: Bool { builtinFilesInstalled && ModelLicense.supertonic.approved }
    static var builtinFilesInstalled: Bool {
        let files = FileManager.default
        return worker != nil && files.isExecutableFile(atPath: builtinPython.path)
            && ["duration_predictor.onnx", "text_encoder.onnx", "tts.json", "unicode_indexer.json",
                "vector_estimator.onnx", "vocoder.onnx"].allSatisfy {
                files.isReadableFile(atPath: builtinModel.appending(path: "onnx/\($0)").path)
            }
            && SupertonicVoice.allCases.allSatisfy {
                files.isReadableFile(atPath: builtinModel.appending(path: "voice_styles/\($0.rawValue).json").path)
            }
    }

    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let scratch = URL.temporaryDirectory.appending(path: "ft-supertonic-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var stopped = false

    private var clip: URL { scratch.appending(path: "clip.wav") }

    init() throws {
        guard Self.installed else { throw AudioFailure("モデルカタログで利用条件とダウンロード状況を確認してください。") }
        guard let worker = Self.worker else { throw AudioFailure("Supertonic 3の実行ファイルがありません。") }
        let request = Pipe()
        let reply = Pipe()
        input = request.fileHandleForWriting
        output = reply.fileHandleForReading
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", "(version 1) (allow default) (deny network*)", Self.python.path,
                             "-I", "-B", "-u", worker.path, Self.model.path, clip.path]
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1",
             "OPENBLAS_NUM_THREADS": "1", "OMP_NUM_THREADS": "1"],
            uniquingKeysWith: { _, local in local })
        process.standardInput = request
        process.standardOutput = reply
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: scratch)
            throw error
        }
    }

    isolated deinit { stop() }

    func audio(for text: String, language: SpeechLanguage, voice: SupertonicVoice,
               liveSpeed: Double? = nil) async throws -> AVAudioPCMBuffer {
        try Task.checkCancellation()
        guard !stopped, process.isRunning else { throw AudioFailure("Supertonic 3を起動できません。") }
        let message = try JSONEncoder().encode(Command(text: text, language: language.rawValue,
                                                       voice: voice.rawValue, liveSpeed: liveSpeed)) + Data([10])
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(18))
            if !Task.isCancelled { self?.stop() }
        }
        defer { timeout.cancel() }
        let reader = output
        let writer = input
        let response = try await Task.detached(priority: .userInitiated) {
            try writer.write(contentsOf: message)
            // Stdout stays open between requests, so read only through the newline.
            var bytes = Data()
            while bytes.count < 128, let data = try reader.read(upToCount: 1), let byte = data.first {
                if byte == 10 { return try JSONDecoder().decode(Reply.self, from: bytes) }
                bytes.append(byte)
            }
            throw AudioFailure("Supertonic 3から応答がありません。")
        }.value
        // Even a superseded request must finish consuming its response and
        // remove its own scratch file before the next request starts.
        defer { try? FileManager.default.removeItem(at: clip) }
        try Task.checkCancellation()
        guard response.ready, !stopped else { throw AudioFailure("Supertonic 3の音声を生成できませんでした。") }
        let file = try AVAudioFile(forReading: clip, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == 44_100,
              file.length > 0, file.length <= 44_100 * 30,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw AudioFailure("Supertonic 3の音声形式が一致しません。") }
        try file.read(into: buffer)
        return buffer
    }

    static func chunks(_ text: String, limit: Int = 145) -> [String] {
        var remaining = text[...]
        var chunks: [String] = []
        while !remaining.isEmpty {
            let window = remaining.prefix(limit)
            let boundary: String.Index
            if window.endIndex != remaining.endIndex,
               let separator = window.suffix(min(75, (limit + 5) / 2)).lastIndex(where: {
                   $0.isWhitespace || "。！？.!?、，,;；".contains($0)
               }) {
                boundary = remaining.index(after: separator)
            } else {
                boundary = window.endIndex
            }
            let chunk = remaining[..<boundary].trimmingCharacters(in: .whitespacesAndNewlines)
            if chunk.contains(where: { $0.isLetter || $0.isNumber }) { chunks.append(chunk) }
            remaining = remaining[boundary...]
        }
        return chunks
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: scratch)
    }
}


@MainActor
@Observable
public final class TextSpeechPlayer {
    public private(set) var active = false
    public private(set) var message = ""

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var worker: SupertonicSpeech?
    @ObservationIgnored private var system: SpeechPCM?
    @ObservationIgnored private var playback: AudioPlayback?
    @ObservationIgnored private var run: UUID?

    public init() {}

    public func toggle(language: SpeechLanguage, voiceID: String?, supertonic: SupertonicVoice?,
                       device: AudioDeviceID?, volume: Float) {
        if active { stop(); return }
        play(Self.samples[language] ?? "This is a preview of the selected voice.", language: language,
             voiceID: voiceID, supertonic: supertonic, device: device, volume: volume, preview: true)
    }

    public func play(_ text: String, language: SpeechLanguage, voiceID: String?, supertonic: SupertonicVoice?,
                     device: AudioDeviceID?, volume: Float, preview: Bool = false) {
        stop()
        if supertonic != nil {
            guard SupertonicVoice.supports(language) else {
                message = "Supertonic 3は中国語の読み上げに対応していません。"
                return
            }
            guard SupertonicVoice.isInstalled else {
                message = "モデルカタログで利用条件とダウンロード状況を確認してください。"
                return
            }
        }
        let id = UUID()
        run = id
        active = true
        task = Task { [weak self] in
            guard let self else { return }
            defer { if self.run == id { self.finish() } }
            do {
                try Task.checkCancellation()
                let output = try AudioPlayback(device: device, rate: 1, volume: volume)
                self.playback = output
                // Bound each clip and the playback queue even for long documents.
                let chunks = SupertonicSpeech.chunks(text, limit: [.ja, .zh, .ko].contains(language) ? 68 : 145)
                guard !chunks.isEmpty else { throw AudioFailure("読み上げる文章がありません。") }
                if let supertonic {
                    let synth = try SupertonicSpeech()
                    self.worker = synth
                    for chunk in chunks {
                        try Task.checkCancellation()
                        let start = ContinuousClock.now
                        let buffer = try await synth.audio(for: chunk, language: language, voice: supertonic)
                        if !preview { UsageStatistics.shared.model(.speech, SpeechVoiceEngine.supertonic.title, since: start) }
                        try await output.enqueue(buffer)
                    }
                } else {
                    let synth = SpeechPCM()
                    self.system = synth
                    let pair = LanguagePair(source: .en, target: language)
                    for chunk in chunks {
                        try Task.checkCancellation()
                        var first = !preview
                        let start = ContinuousClock.now
                        for try await buffer in try synth.audio(for: chunk, pair: pair, voiceID: voiceID) {
                            if first {
                                UsageStatistics.shared.model(.speech, SpeechVoiceEngine.system.title, since: start)
                                first = false
                            }
                            try await output.enqueue(buffer)
                        }
                    }
                }
                try await output.waitUntilQueued(atMost: 0)
            } catch {
                if self.run == id, !Task.isCancelled { self.message = AudioFailure.displayKey(error, fallback: "読み上げに失敗しました。声と出力先を確認してください。") }
            }
        }
    }

    public func stop() {
        message = ""
        finish()
    }

    private func finish() {
        run = nil
        task?.cancel()
        task = nil
        worker?.stop()
        worker = nil
        system?.stop()
        system = nil
        playback?.stop()
        playback = nil
        active = false
    }

    private static let samples: [SpeechLanguage: String] = [
        .en: "This is a preview of the selected voice.", .ja: "これは、選択した声の試聴です。",
        .es: "Esta es una muestra de la voz seleccionada.", .fr: "Voici un aperçu de la voix sélectionnée.",
        .de: "So klingt die ausgewählte Stimme.", .it: "Ecco un esempio della voce selezionata.",
        .pt: "Esta é uma amostra da voz selecionada.", .ko: "선택한 목소리의 미리 듣기입니다.",
        .zh: "这是所选语音的试听。", .hi: "यह चुनी हुई आवाज़ का एक नमूना है।",
        .ar: "هذه عينة من الصوت المحدد.", .bg: "Това е пример за избрания глас.",
        .cs: "Toto je ukázka vybraného hlasu.", .da: "Her er en prøve på den valgte stemme.",
        .el: "Αυτό είναι ένα δείγμα της επιλεγμένης φωνής.", .et: "See on valitud hääle näidis.",
        .fi: "Tässä on näyte valitusta äänestä.", .hr: "Ovo je primjer odabranog glasa.",
        .hu: "Ez a kiválasztott hang mintája.", .idn: "Ini adalah contoh suara yang dipilih.",
        .lt: "Tai pasirinkto balso pavyzdys.", .lv: "Šis ir izvēlētās balss paraugs.",
        .nl: "Dit is een voorbeeld van de gekozen stem.", .pl: "To próbka wybranego głosu.",
        .ro: "Iată o mostră a vocii alese.", .ru: "Это пример выбранного голоса.",
        .sk: "Toto je ukážka vybraného hlasu.", .sl: "To je primer izbranega glasu.",
        .sv: "Det här är ett prov på den valda rösten.", .tr: "Bu, seçilen sesin bir örneği.",
        .uk: "Це зразок вибраного голосу.", .vi: "Đây là mẫu của giọng đã chọn.",
    ]
}
