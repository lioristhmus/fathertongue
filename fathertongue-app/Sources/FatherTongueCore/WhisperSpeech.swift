@preconcurrency import AVFoundation
import CryptoKit
import Darwin
import Foundation
import Speech

// Curated GGML weights only. Architecture compatibility does not make a
// language-tuned checkpoint a suitable multilingual detector.
public struct SpecializedWhisper: Hashable, Sendable {
    fileprivate let stem: String
    public let language: SpeechLanguage
    public let title: String
    public let repository: String
    public let filename: String
    package let revision: String
    package let bytes: Int
    package let sha256: String

    fileprivate static let catalog: [Self] = [
        .init(stem: "base.en-q5_1", language: .en, title: "Whisper Base (English) · Q5",
              repository: "ggerganov/whisper.cpp", filename: "ggml-base.en-q5_1.bin",
              revision: "5359861c739e955e79d9a303bcbc70fb988958b1", bytes: 59_721_011,
              sha256: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f"),
        .init(stem: "base-fr", language: .fr, title: "Whisper Base FR",
              repository: "wabisabisocial/whisper-base-french-ggml", filename: "ggml-base-fr.bin",
              revision: "ed0b376843e5c11a7bf70a8d71499776759cbc64", bytes: 147_951_465,
              sha256: "b6dfd837d6da8d777b5681c8aa89fa48eb5833d537401e57e628e79df1d02083"),
        .init(stem: "localai-small-it-q5", language: .it, title: "LocalAI Whisper Small IT · Q5",
              repository: "LocalAI-io/whisper-small-it-multi-ggml", filename: "ggml-model-q5_0.bin",
              revision: "b8beb1e10f9d9acbbd81c06da0e19b93cf248888", bytes: 175_209_680,
              sha256: "9293876b2190f2c67d90ec82b0738f3be2ef82ea67b8dc7644cca079d903e86d"),
        .init(stem: "kb-small-sv-q5", language: .sv, title: "KB-Whisper Small · Q5",
              repository: "KBLab/kb-whisper-small", filename: "ggml-model-q5_0.bin",
              revision: "3564d61a42fc210ceaa55a22a96dd64478959c78", bytes: 175_209_680,
              sha256: "6768836a51abc902e420c613153e6d418c90ea2774e913274d02ab23170225b7"),
        .init(stem: "pho-small-vi-q5", language: .vi, title: "PhoWhisper Small · Q5",
              repository: "nhgpv11/PhoWhisper-ggml", filename: "ggml-phowhisper-small-q5_0.bin",
              revision: "fad94929a735f5ffc4cea919fe658cb5b2893942", bytes: 175_209_680,
              sha256: "4ecf5391f52b62029284300ccbfdf9dd420c1af1b144acbb1be5d22e62e24496"),
        .init(stem: "turbo-de-q5", language: .de, title: "Whisper Turbo DE · Q5",
              repository: "cstr/whisper-large-v3-turbo-german-ggml", filename: "ggml-model-q5_0.bin",
              revision: "d9431a78952938533dc46e75395a9b0b7237fa69", bytes: 574_041_195,
              sha256: "15e92e3db0993c52fffa781513eec9253475331c1be808f8fb409285c9d9d030"),
        .init(stem: "buzz-ko-q5", language: .ko, title: "BuzzASR Korean · Q5",
              repository: "wavu/buzzasr-korean-ggml", filename: "ggml-buzzasr-korean-q5_0.bin",
              revision: "fa357cc2a65ffbc78170bcfefec0d09438d2e957", bytes: 1_081_160_367,
              sha256: "0ab37e4c56848ce35ac0afb868ca2de886a8ffae600fbb7a301e4568b61aa45e"),
        .init(stem: "belle-turbo-zh", language: .zh, title: "BELLE Whisper Turbo ZH",
              repository: "BELLE-2/Belle-whisper-large-v3-turbo-zh-ggml", filename: "ggml-model.bin",
              revision: "0a7f57392b773254eb60da8e49c7c683af369625", bytes: 1_624_555_275,
              sha256: "2a3bba5bfdb4d4da3d9949a83b405711727ca1941d4d5810895e077eb3cb4d99"),
        .init(stem: "turbo-es", language: .es, title: "Whisper Turbo ES",
              repository: "Sendery/whisper-large-v3-turbo-es-ggml", filename: "ggml-model.bin",
              revision: "5c2ba1a89259ddcd94c9d029938e08a7b04e84b3", bytes: 1_624_555_275,
              sha256: "1743dcfd621f764be6b895f73ee1f2932e78a5bdbe5da157bf690013ec5acbeb"),
    ]
}

public enum RecognitionModel: RawRepresentable, Hashable, CaseIterable, Identifiable, Sendable {
    case apple, largeV3Turbo, largeV3TurboQ5, largeV3, tiny, base, small, smallEnglish, medium
    case hub(HubModel)
    case specialist(SpecializedWhisper)
    private static let builtins: [Self] = [.apple, .largeV3Turbo, .largeV3TurboQ5, .largeV3, .tiny, .base, .small, .smallEnglish, .medium]
    public static var allCases: [Self] {
        let custom = HubModel.models(.recognition)
        // Keep existing user registrations and their saved model identifiers.
        let registered = Set(custom.map(\.digest))
        let specialists = SpecializedWhisper.catalog.filter { !registered.contains($0.sha256) }
        return builtins + specialists.map(Self.specialist) + custom.map(Self.hub)
    }
    public init?(rawValue: String) {
        guard let value = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = value
    }
    public var rawValue: String {
        switch self {
        case .apple: "apple"
        case .largeV3Turbo: "largeV3Turbo"
        case .largeV3TurboQ5: "largeV3TurboQ5"
        case .largeV3: "largeV3"
        case .tiny: "tiny"
        case .base: "base"
        case .small: "small"
        case .smallEnglish: "smallEnglish"
        case .medium: "medium"
        case .specialist(let model): "specialist." + model.stem
        case .hub(let model): model.id
        }
    }


    public var id: Self { self }
    public var specializedLanguage: SpeechLanguage? {
        switch self {
        case .specialist(let model): model.language
        case .smallEnglish: .en
        case .hub(let model) where model.filename.contains(".en"): .en
        default: nil
        }
    }
    public func supports(_ language: SpeechLanguage) -> Bool {
        specializedLanguage == nil || specializedLanguage == language
    }
    public var supportsLanguageDetection: Bool { self != .apple && specializedLanguage == nil }
    public var hasWhisperModel: Bool { modelFile != nil }
    func matchesDigest(_ value: String) -> Bool { asset?.sha256 == value }
    public var title: String {
        switch self {
        case .specialist(let model): model.title
        case .hub(let model): model.title
        case .apple: "macOS標準"
        case .tiny: "Whisper Tiny"
        case .base: "Whisper Base"
        case .small: "Whisper Small"
        case .smallEnglish: "Whisper Small (English)"
        case .medium: "Whisper Medium"
        case .largeV3Turbo: "Whisper Large v3 Turbo"
        case .largeV3TurboQ5: "Whisper Large v3 Turbo (Q5)"
        case .largeV3: "Whisper Large v3"
        }
    }
    public var byteCount: Int { asset?.bytes ?? 0 }

    private var asset: (stem: String, bytes: Int, sha256: String)? {
        switch self {
        case .specialist(let model): (model.stem, model.bytes, model.sha256)
        case .hub(let model): (model.id, model.bytes, model.digest)
        case .apple: nil
        case .tiny: ("tiny", 77_691_713, "be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21")
        case .base: ("base", 147_951_465, "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe")
        case .small: ("small", 487_601_967, "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b")
        case .smallEnglish: ("small.en", 487_614_201, "c6138d6d58ecc8322097e0f987c32f1be8bb0a18532a3f88f734d1bbf9c41e5d")
        case .medium: ("medium", 1_533_763_059, "6c14d5adee5f86394037b4e4e8b59f1673b6cee10e3cf0b11bbdbee79c156208")
        case .largeV3Turbo: ("large-v3-turbo", 1_624_555_275, "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69")
        case .largeV3TurboQ5: ("large-v3-turbo-q5_0", 574_041_195, "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2")
        case .largeV3: ("large-v3", 3_095_033_483, "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2")
        }
    }

    private static let directory = URL.applicationSupportDirectory.appending(path: "fathertongue/Whisper Models")
    private static let voiceInk = URL.applicationSupportDirectory
        .appending(path: "com.prakashjoshipax.VoiceInk/WhisperModels")
    private var filename: String? { asset.map { "ggml-\($0.stem).bin" } }
    private var ownedFile: URL? { filename.map { Self.directory.appending(path: $0) } }
    public var managedDownload: URL? {
        guard let ownedFile, FileManager.default.fileExists(atPath: ownedFile.path) else { return nil }
        return ownedFile
    }
    static var worker: URL? { Bundle.main.url(forAuxiliaryExecutable: "fathertongue-whisper") }

    private func valid(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
        return values.isRegularFile == true && values.fileSize == byteCount
    }
    var voiceInkFile: URL? {
        guard let filename else { return nil }
        let url = Self.voiceInk.appending(path: filename)
        return valid(url) ? url : nil
    }
    public var license: ModelLicense? {
        switch self {
        case .apple: nil
        case .hub(let model): model.license
        case .specialist(let model): ModelLicense(repository: model.repository, revision: model.revision)
        default: .whisper
        }
    }
    var modelFile: URL? { license?.approved == false ? nil : filesOnDisk }
    public var filesOnDisk: URL? {
        if let ownedFile, valid(ownedFile) { return ownedFile }
        return voiceInkFile
    }
    public var usesVoiceInkFile: Bool { modelFile != nil && modelFile == voiceInkFile }

    public func availability(for pair: LanguagePair) async -> ModelAvailability {
        if self == .apple {
            guard let module = try? await SpeechInput.module(for: pair) else { return .unsupported }
            if await AssetInventory.status(forModules: [module]) == .installed { return .ready }
            // macOS can have the data installed for another app. A fresh app
            // may see .supported until it reserves the locale for actual use.
            // Browsing the list must not reserve all 32 languages.
            let installed = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
            return !module.selectedLocales.isEmpty && module.selectedLocales.allSatisfy {
                installed.contains($0.identifier)
            } ? .ready : .missing
        }
        guard supports(pair.source) else { return .unsupported }
        return whisperInstallation
    }

    // Catalog installation is independent of the current microphone/video language.
    public var whisperInstallation: ModelAvailability {
        guard self != .apple else { return .unsupported }
        guard Self.worker != nil else { return .runtimeMissing }
        return modelFile != nil ? .ready : .missing
    }

    public func download(for pair: LanguagePair) async throws {
        if self == .apple { try await SpeechInput.downloadModel(for: pair); return }
        guard license?.approved == true else { throw AudioFailure("モデルカタログで利用条件とダウンロード状況を確認してください。") }
        guard let filename, let asset else { return }
        if modelFile != nil { return }
        let path: String
        switch self {
        case .specialist(let model):
            path = model.repository + "/resolve/" + model.revision + "/" + model.filename
        case .hub(let model):
            guard model.kind == .recognition else { throw AudioFailure("このモデルには対応していません") }
            path = "ggerganov/whisper.cpp/resolve/" + model.revision + "/" + model.filename
        default:
            path = "ggerganov/whisper.cpp/resolve/" + ModelLicense.whisper.revision + "/" + filename
        }
        let url = URL(string: "https://huggingface.co/" + path + "?download=true")!
        let (temporary, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, valid(temporary) else {
            throw AudioFailure("モデルファイルを完全にダウンロードできませんでした。")
        }
        let input = try FileHandle(forReadingFrom: temporary)
        defer { try? input.close() }
        var hash = SHA256()
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == asset.sha256 else {
            throw AudioFailure("モデルファイルの整合性を確認できませんでした。")
        }
        let files = FileManager.default
        try files.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let destination = Self.directory.appending(path: filename)
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try files.moveItem(at: temporary, to: destination)
        }
    }
}

public enum ModelAvailability: String, Sendable {
    case checking = "確認中…"
    case ready = "ダウンロード済み"
    case missing = "未ダウンロード"
    case unsupported = "この言語には未対応"
    case runtimeMissing = "Whisperランタイムが必要"
}

@MainActor
final class WhisperSpeech {
    nonisolated static let sampleRate = 16_000
    struct Chunk: Sendable {
        let samples: [Float]
        let end: ContinuousClock.Instant
    }
    struct Segmenter {
        private var samples: [Float] = []
        private var voiced = 0
        private var quiet = 0

        mutating func append(_ buffer: AVAudioPCMBuffer) -> Chunk? {
            guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
            let count = Int(buffer.frameLength)
            let block = UnsafeBufferPointer(start: channel, count: count)
            let energy = block.reduce(Float(0)) { $0 + $1 * $1 } / Float(count)
            let audible = energy > 0.000016
            if !audible && samples.isEmpty { return nil }
            samples.append(contentsOf: block)
            if audible { voiced += count; quiet = 0 }
            else { quiet += count }
            guard samples.count >= 7 * sampleRate || quiet >= sampleRate / 2 else { return nil }
            defer { samples = []; voiced = 0; quiet = 0 }
            guard voiced >= sampleRate / 4 else { return nil }
            return Chunk(samples: samples, end: .now.advanced(by: .seconds(-Double(quiet) / Double(sampleRate))))
        }
    }

    let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1)!
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let queue = DispatchQueue(label: "local.fathertongue.whisper")

    private let automatic: Bool

    init(model: RecognitionModel, language: SpeechLanguage?) throws {
        automatic = language == nil
        guard language.map(model.supports) ?? model.supportsLanguageDetection else {
            throw AudioFailure("この言語には未対応")
        }
        guard let executable = RecognitionModel.worker else { throw AudioFailure("Whisperランタイムが必要") }
        guard let file = model.modelFile else { throw AudioFailure("音声認識データをダウンロードしてください。") }
        let requests = Pipe(), replies = Pipe()
        input = requests.fileHandleForWriting
        output = replies.fileHandleForReading
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = executable
        process.arguments = [file.path, language?.rawValue ?? "auto"]
        process.standardInput = requests
        process.standardOutput = replies
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    isolated deinit { stop() }

    func prepare() async throws { _ = try await exchange(nil) }

    func transcribe(_ chunk: Chunk, as language: SpeechLanguage? = nil) async throws -> String {
        try await request(chunk.samples, code: language?.rawValue)
    }

    func languageScores(_ samples: [Float]) async throws -> [SpeechLanguage: Float] {
        let reply = try await request(samples, code: "--")
        var scores: [SpeechLanguage: Float] = [:]
        for line in reply.split(separator: "\n") {
            let item = line.split(separator: " ")
            guard item.count == 2, let language = SpeechLanguage(rawValue: String(item[0])),
                  let probability = Float(item[1]), (0...1).contains(probability) else { continue }
            scores[language] = probability
        }
        return scores
    }

    private func request(_ samples: [Float], code: String?) async throws -> String {
        guard (1...Self.sampleRate * 9).contains(samples.count), automatic == (code != nil),
              code == nil || code?.utf8.count == 2 else { throw AudioFailure("音声認識に失敗しました") }
        var count = UInt32(samples.count).littleEndian
        var packet = withUnsafeBytes(of: &count) { Data($0) }
        if let code { packet.append(contentsOf: code.utf8) }
        samples.withUnsafeBytes { packet.append(contentsOf: $0) }
        let reply = try await exchange(packet)
        return String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func exchange(_ request: Data?) async throws -> Data {
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { self?.stop() }
        }
        defer { timeout.cancel() }
        let reader = output, writer = input
        let response: Data = try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    if let request { try writer.write(contentsOf: request) }
                    let header = try Self.readExactly(4, from: reader)
                    let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
                    guard length <= 16_384 else { throw AudioFailure("Whisperから応答がありません。") }
                    continuation.resume(returning: try Self.readExactly(length, from: reader))
                } catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
        return response
    }

    private nonisolated static func readExactly(_ count: Int, from file: FileHandle) throws -> Data {
        var data = Data(capacity: count)
        while data.count < count {
            guard let part = try file.read(upToCount: count - data.count), !part.isEmpty else {
                throw AudioFailure("Whisperから応答がありません。")
            }
            data.append(part)
        }
        return data
    }

    func stop() { if process.isRunning { process.terminate() } }
}
