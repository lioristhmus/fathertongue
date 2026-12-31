@preconcurrency import AVFoundation
import Foundation
import Darwin
import NaturalLanguage
import Speech
import Synchronization
import Translation

public enum SpeechLanguage: String, CaseIterable, Identifiable, Sendable {
    case en, ja, es, fr, de, it, pt, ko, zh, hi
    case ar, bg, cs, da, el, et, fi, hr, hu, idn = "id"
    case lt, lv, nl, pl, ro, ru, sk, sl, sv, tr, uk, vi

    public static let listeningLanguages = Self.allCases

    public var id: Self { self }

    public var title: String {
        Locale(identifier: rawValue).localizedString(forLanguageCode: rawValue) ?? rawValue
    }

    package static func matching(_ identifier: String) -> Self? {
        guard let code = Locale(identifier: identifier).language.languageCode?.identifier else { return nil }
        return Self(rawValue: code)
    }

    public static var systemDefault: Self {
        Locale.preferredLanguages.first.flatMap(matching) ?? .en
    }

    // Translation and dictation follow this preference. InterfaceLanguage uses systemDefault independently.
    public static var nativeLanguage: Self {
        UserDefaults.standard.string(forKey: "nativeLanguage").flatMap(Self.init(rawValue:)) ?? systemDefault
    }

    public static var frequent: [Self] {
        (UserDefaults.standard.stringArray(forKey: "frequentLanguages") ?? []).compactMap(Self.init(rawValue:))
    }

    /// Keep the native language first and preserve the user's order of favorites.
    public static func ordered(native: Self, favorites: [Self], locale: Locale) -> [Self] {
        var first = [native]
        for language in favorites where !first.contains(language) { first.append(language) }
        let rest = allCases.filter { !first.contains($0) }.map {
            ($0, locale.localizedString(forLanguageCode: $0.rawValue) ?? $0.title)
        }.sorted { $0.1.compare($1.1, options: [.caseInsensitive], locale: locale) == .orderedAscending }
        return first + rest.map { $0.0 }
    }

    public func alternative(preferred: [Self] = frequent, system: [String] = Locale.preferredLanguages) -> Self {
        (preferred + system.compactMap(Self.matching) + [.en, .es]).first { $0 != self }!
    }

    public static func detect(in sample: String) -> Self? {
        NLLanguageRecognizer.dominantLanguage(for: sample).flatMap { matching($0.rawValue) }
    }

    var voiceLocale: String {
        switch self {
        case .en: "en-US"
        case .ja: "ja-JP"
        case .es: "es-ES"
        case .fr: "fr-FR"
        case .de: "de-DE"
        case .it: "it-IT"
        case .pt: "pt-BR"
        case .ko: "ko-KR"
        case .zh: "zh-CN"
        case .hi: "hi-IN"
        default: rawValue
        }
    }
}

public struct LanguagePair: Hashable, Sendable {
    public var source: SpeechLanguage
    public var target: SpeechLanguage

    public init(source: SpeechLanguage, target: SpeechLanguage) {
        self.source = source
        self.target = target
    }

    public static var systemDefault: Self {
        let target = SpeechLanguage.nativeLanguage
        return Self(source: target.alternative(), target: target)
    }

    public static let englishToJapanese = Self(source: .en, target: .ja)
    public static let japaneseToEnglish = Self(source: .ja, target: .en)
    package static let validationPairs = [englishToJapanese, japaneseToEnglish]
    public var title: String { "\(source.title) → \(target.title)" }
    public var sourceLocale: String { source.voiceLocale }
    public var voiceLocale: String { target.voiceLocale }
    public var translationSource: Locale.Language { Locale.Language(identifier: source.rawValue) }
    public var translationTarget: Locale.Language { Locale.Language(identifier: target.rawValue) }
}

public enum TranslationEngine: RawRepresentable, Hashable, CaseIterable, Identifiable, Sendable {
    case apple, laya, translateGemma, translateGemma12, plamo08, plamo2, plamo8
    case hub(HubModel)
    private static let builtins: [Self] = [.apple, .laya, .translateGemma, .translateGemma12, .plamo08, .plamo2, .plamo8]
    public static var allCases: [Self] { builtins + HubModel.models(.translation).map(Self.hub) }
    public init?(rawValue: String) {
        guard let value = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = value
    }
    public var rawValue: String {
        switch self {
        case .apple: "apple"
        case .laya: "laya"
        case .translateGemma: "translateGemma"
        case .translateGemma12: "translateGemma12"
        case .plamo08: "plamo08"
        case .plamo2: "plamo2"
        case .plamo8: "plamo8"
        case .hub(let model): model.id
        }
    }

    public var id: Self { self }
    public var title: String {
        switch self {
        case .apple: "macOS標準"
        case .hub(let model): model.title
        case .laya: HubModel.selected(.classification).map { "自動（" + $0.title + "）" } ?? "自動（Laya）"
        case .translateGemma: "TranslateGemma 4B"
        case .translateGemma12: "TranslateGemma 12B"
        case .plamo08: "PLaMo 3 Translate 0.8B"
        case .plamo2: "PLaMo 3 Translate 2B"
        case .plamo8: "PLaMo 3 Translate 8B"
        }
    }

    private static let support = URL.applicationSupportDirectory
        .appending(path: "fathertongue", directoryHint: .isDirectory)
    private static let gemmaDirectory = support.appending(path: "TranslateGemma 4B")
    private static let plamoRuntime = support.appending(path: "PLaMo Runtime")
    private static let plamoTool = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".local/share/uv/tools/plamo-translate/bin/python")

    public var downloadSize: String? {
        switch self {
        case .hub(let model): model.size
        case .laya: "678 MB"
        case .apple: nil
        case .translateGemma: "2.2 GB"
        case .translateGemma12: "6.66 GB"
        case .plamo08: "0.99 GB"
        case .plamo2: "2.43 GB"
        case .plamo8: "6.08 GB"
        }
    }

    private var asset: (repository: String, revision: String, weights: [String])? {
        switch self {
        case .hub(let model): (model.repository, model.revision, ["model.safetensors"])
        case .apple, .laya: nil
        case .translateGemma: ("mlx-community/translategemma-4b-it-4bit", "5788ec08c047f3f2e17808101b8d9566ac930d58", ["model.safetensors"])
        case .translateGemma12:
            ("mlx-community/translategemma-12b-it-4bit", "f3dcfd54df14672fbcf0731086fb47a797a943ae",
             ["model-00001-of-00002.safetensors", "model-00002-of-00002.safetensors"])
        case .plamo08:
            ("pfnet/plamo-3-translate-0.8b-MLX-4bit",
             "1e4243070fec9e40810240f894b60a86c792fc10", ["model.safetensors"])
        case .plamo2:
            ("pfnet/plamo-3-translate-2b-MLX-4bit", "b37bcfc26711a619f4e58abafc77262a8425483c",
             (1...3).map { "model-0000\($0)-of-00003.safetensors" })
        case .plamo8:
            ("pfnet/plamo-3-translate-8b-MLX-4bit", "79cbecfbceadb4b330b7e54a73f9a068cfa4e7ba",
             (1...6).map { "model-0000\($0)-of-00006.safetensors" })
        }
    }

    private var isPlamo: Bool { self == .plamo08 || self == .plamo2 || self == .plamo8 }

    private var localDirectory: URL {
        if self == .laya { return Self.support.appending(path: "Laya Multilingual") }
        if self == .translateGemma { return Self.gemmaDirectory.appending(path: "model") }
        return Self.support.appending(path: "Translation Models").appending(path: rawValue)
    }

    private var sharedDirectory: URL? {
        guard isPlamo, let asset else { return nil }
        let revision = asset.revision
        let path = "models--" + asset.repository.replacingOccurrences(of: "/", with: "--")
        return FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".cache/huggingface/hub").appending(path: path)
            .appending(path: "snapshots").appending(path: revision)
    }

    public var managedDownload: URL? {
        guard self != .apple, FileManager.default.fileExists(atPath: localDirectory.path) else { return nil }
        return localDirectory
    }

    private func complete(_ directory: URL) -> Bool {
        guard let asset else { return false }
        let tokenizer = isPlamo
            ? ["tokenizer.jsonl", "tokenization_plamo.py", "modeling_plamo_mlx.py"]
            : ["tokenizer.json"]
        var required = asset.weights + tokenizer + ["config.json", "tokenizer_config.json", "chat_template.jinja"]
        if asset.weights.count > 1 { required.append("model.safetensors.index.json") }
        return required.allSatisfy {
            let url = directory.appending(path: $0)
            return FileManager.default.isReadableFile(atPath: url.path)
        }
    }

    private var localReady: Bool {
        let marker = self == .translateGemma ? Self.gemmaDirectory.appending(path: "ready")
                                             : localDirectory.appending(path: ".ready")
        guard let asset, let license, complete(localDirectory) else { return false }
        if isPlamo || self == .translateGemma || self == .translateGemma12 {
            return license.matchesSnapshot(marker: marker, directory: localDirectory, weights: asset.weights)
        }
        // A custom model's directory already contains its revision-specific identifier.
        return FileManager.default.isReadableFile(atPath: marker.path)
    }

    public var usesSharedDownload: Bool {
        guard !localReady, let sharedDirectory else { return false }
        return complete(sharedDirectory)
    }

    fileprivate var modelDirectory: URL {
        if self == .laya { return localDirectory.appending(path: "model") }
        if let sharedDirectory, usesSharedDownload { return sharedDirectory }
        return localDirectory
    }

    private var runtimeDirectory: URL {
        if self == .laya { return localDirectory.appending(path: "runtime") }
        let files = FileManager.default
        if isPlamo {
            if files.isExecutableFile(atPath: Self.plamoRuntime.appending(path: "bin/python").path) {
                return Self.plamoRuntime
            }
            if files.fileExists(atPath: Self.gemmaDirectory.appending(path: "plamo-ready").path),
               files.isExecutableFile(atPath: Self.gemmaDirectory.appending(path: "runtime/bin/python").path) {
                return Self.gemmaDirectory.appending(path: "runtime")
            }
            if files.isExecutableFile(atPath: Self.plamoTool.path) {
                return Self.plamoTool.deletingLastPathComponent().deletingLastPathComponent()
            }
            return Self.plamoRuntime
        }
        return Self.gemmaDirectory.appending(path: "runtime")
    }

    var python: URL { runtimeDirectory.appending(path: "bin/python") }

    public var runtimeInstalled: Bool {
        if self == .laya, let model = HubModel.selected(.classification) { return model.installed }
        return builtinRuntimeInstalled
    }

    public var license: ModelLicense? {
        if self == .laya { return .laya }
        guard let asset else { return nil }
        return ModelLicense(repository: asset.repository, revision: asset.revision)
    }

    public var builtinRuntimeInstalled: Bool {
        builtinFilesInstalled && license?.approved != false
    }

    public var builtinFilesInstalled: Bool {
        if self == .laya {
            return FileManager.default.isExecutableFile(atPath: python.path) &&
                [".ready", "model/model.safetensors", "model/tokenizer/tokenizer.json"].allSatisfy {
                    FileManager.default.isReadableFile(atPath: localDirectory.appending(path: $0).path)
                }
        }
        return self == .apple || (FileManager.default.isExecutableFile(atPath: python.path)
            && (localReady || usesSharedDownload))
    }

    public var downloadArguments: [String] {
        guard let asset else { return [] }
        let marker = self == .translateGemma ? Self.gemmaDirectory.appending(path: "ready").path
                                             : localDirectory.appending(path: ".ready").path
        // Never install packages into a shared or legacy Python environment.
        let destination = isPlamo ? Self.plamoRuntime : runtimeDirectory
        return [asset.repository, asset.revision, localDirectory.path, marker, destination.path,
                rawValue.hasPrefix("hf-") ? "writing" : isPlamo ? "plamo" : "gemma"]
    }

    fileprivate func supports(_ pair: LanguagePair) -> Bool {
        guard isPlamo else { return true }
        let unsupported: Set<SpeechLanguage> = [.da, .fi, .ro, .sv, .tr, .uk]
        return !unsupported.contains(pair.source) && !unsupported.contains(pair.target)
    }

}

public enum TranslationTier: String, CaseIterable, Sendable {
    case everyday, general, specialist
    public var label: String {
        switch self {
        case .everyday: "日常会話"
        case .general: "一般文"
        case .specialist: "専門文"
        }
    }

    public func key(document: Bool) -> String {
        "laya." + (document ? "text." : "audio.") + rawValue
    }

    public func order(document: Bool, preference: TranslationEngine?) -> [TranslationEngine] {
        let defaults: [TranslationEngine] = switch self {
        case .everyday: [.apple, .plamo08, .plamo2, .translateGemma]
        case .general: [.plamo08, .plamo2, .apple, .translateGemma]
        case .specialist: document ? [.plamo2, .translateGemma, .plamo08, .apple]
                                  : [.plamo2, .plamo08, .apple, .translateGemma]
        }
        guard let preference, preference != .laya else { return defaults }
        return [preference] + defaults.filter { $0 != preference }
    }

}

/// Persist independent profiles while reading the original 0.7 engine and tier keys.
public enum TranslationScope: String, CaseIterable, Sendable {
    case text, audio, youtube

    private var engineKey: String {
        switch self {
        case .text: "textTranslationEngine"
        case .audio: "translationEngine"
        case .youtube: "youtubeTranslationEngine"
        }
    }

    private func tierKey(_ tier: TranslationTier) -> String {
        self == .youtube ? "laya.youtube." + tier.rawValue : tier.key(document: self == .text)
    }

    public func engine(in defaults: UserDefaults = .standard) -> TranslationEngine {
        TranslationEngine(rawValue: defaults.string(forKey: engineKey) ?? "") ?? .apple
    }

    public func fixed(in defaults: UserDefaults = .standard) -> TranslationEngine {
        let current = engine(in: defaults)
        if current != .laya { return current }
        guard let saved = TranslationEngine(rawValue: defaults.string(forKey: engineKey + ".fixed") ?? ""),
              saved != .laya else { return .apple }
        return saved
    }

    public func save(_ model: TranslationEngine, in defaults: UserDefaults = .standard) {
        if model == .laya {
            defaults.set(fixed(in: defaults).rawValue, forKey: engineKey + ".fixed")
        }
        defaults.set(model.rawValue, forKey: engineKey)
    }

    public func assign(_ model: TranslationEngine, to tier: TranslationTier, in defaults: UserDefaults = .standard) {
        guard model != .laya else { return }
        defaults.set(model.rawValue, forKey: tierKey(tier))
    }

    public func assigned(_ tier: TranslationTier, in defaults: UserDefaults = .standard) -> TranslationEngine? {
        let value = TranslationEngine(rawValue: defaults.string(forKey: tierKey(tier)) ?? "")
        return value == .laya ? nil : value
    }

    public func model(_ tier: TranslationTier, available: Set<TranslationEngine>,
                      in defaults: UserDefaults = .standard) -> TranslationEngine? {
        if let explicit = assigned(tier, in: defaults) {
            return available.contains(explicit) ? explicit : nil
        }
        return tier.order(document: self == .text, preference: nil).first(where: available.contains)
    }

    public static func youtubeLinked(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "youtubeFollowsAudio") as? Bool ?? true
    }

    public static func linkYouTube(_ linked: Bool, in defaults: UserDefaults = .standard) {
        if !linked && defaults.object(forKey: youtube.engineKey) == nil {
            youtube.save(audio.fixed(in: defaults), in: defaults)
            youtube.save(audio.engine(in: defaults), in: defaults)
            for tier in TranslationTier.allCases {
                if let model = audio.assigned(tier, in: defaults) {
                    youtube.assign(model, to: tier, in: defaults)
                }
            }
        }
        defaults.set(linked, forKey: "youtubeFollowsAudio")
    }
}

@MainActor
private enum Laya {
    static var worker: LocalLanguageWorker?
    static var idle: Task<Void, Never>?
    static var pending = 0

    static func release() {
        idle?.cancel()
        worker?.stop()
        worker = nil
    }

    static func classify(_ text: String, pair: LanguagePair) async throws -> TranslationTier {
        idle?.cancel()
        pending += 1
        defer {
            pending -= 1
            if pending == 0 {
                idle = Task {
                    do { try await Task.sleep(for: .seconds(180)) } catch { return }
                    release()
                }
            }
        }
        let current = try worker ?? LocalLanguageWorker(engine: .laya)
        worker = current
        do {
            let label = try await current.translate(String(text.prefix(600)), pair: pair, document: false)
            guard let tier = TranslationTier(rawValue: label) else { throw AudioFailure("翻訳できませんでした。") }
            return tier
        } catch {
            if !Task.isCancelled && worker === current { release() }
            throw error
        }
    }
}

@MainActor
public final class OnDeviceTranslation {
    public let pair: LanguagePair
    public let engine: TranslationEngine
    private let scope: TranslationScope
    private var localWorker: LocalLanguageWorker?
    private var routes: [TranslationEngine: OnDeviceTranslation] = [:]
    private var available: Set<TranslationEngine>?
    public private(set) var lastTier: TranslationTier?
    public private(set) var selectedEngine: TranslationEngine?
    public private(set) var classifierFailed = false
    public func refreshAvailability() { available = nil }
    public static func unloadClassifier() { Laya.release() }

    private func choices() async -> Set<TranslationEngine> {
        if let available { return available }
        var found = Set(TranslationEngine.allCases.filter {
            $0 != .apple && $0 != .laya && $0.runtimeInstalled && $0.supports(pair)
        })
        if await OnDeviceTranslation(pair: pair).ready() { found.insert(.apple) }
        available = found
        return found
    }

    public func resolve(_ sample: String, document: Bool = false) async throws -> OnDeviceTranslation {
        guard engine == .laya, pair.source != pair.target else { return self }
        try Task.checkCancellation()
        let options = await choices()
        let tier: TranslationTier
        do {
            let started = ContinuousClock.now
            tier = try await Laya.classify(sample, pair: pair)
            UsageStatistics.shared.model(.classification, HubModel.selected(.classification)?.title ?? "Laya Multilingual", since: started)
            classifierFailed = false
        } catch {
            try Task.checkCancellation()
            classifierFailed = true
            tier = .general
        }
        try Task.checkCancellation()
        let profile: TranslationScope = document ? .text : scope
        guard let chosen = profile.model(tier, available: options) else {
            throw AudioFailure("割り当てたモデルを利用できません。設定で翻訳モデルを変更してください。")
        }
        lastTier = classifierFailed ? nil : tier
        selectedEngine = chosen
        if let existing = routes[chosen] { return existing }
        // Keep at most two MLX translators resident for alternating passages.
        let loaded = routes.keys.filter { $0 != .apple }.sorted { $0.rawValue < $1.rawValue }
        if chosen != .apple, loaded.count >= 2, let victim = loaded.first {
            routes.removeValue(forKey: victim)?.stop()
        }
        let route = OnDeviceTranslation(pair: pair, engine: chosen)
        routes[chosen] = route
        return route
    }

    public init(pair: LanguagePair, engine: TranslationEngine = .apple, scope: TranslationScope = .audio) {
        self.scope = scope
        self.pair = pair
        self.engine = engine
    }

    public func ready() async -> Bool { await availability() == .installed }

    public func requireReady() async throws {
        switch await availability() {
        case .installed: return
        case .unsupported: throw AudioFailure("この翻訳エンジンは選んだ言語の組み合わせに対応していません。")
        default:
            let message = "翻訳用の言語データをダウンロードしてください。"
            throw AudioFailure(message)
        }
    }

    public func availability() async -> LanguageAvailability.Status {
        if pair.source == pair.target { return .installed }
        if engine == .laya {
            guard engine.runtimeInstalled else { return .supported }
            return await choices().isEmpty ? .unsupported : .installed
        }
        if engine != .apple {
            guard engine.supports(pair) else { return .unsupported }
            return engine.runtimeInstalled ? .installed : .supported
        }
        let availability: LanguageAvailability
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(preferredStrategy: .highFidelity)
        } else {
            availability = LanguageAvailability()
        }
        return await availability.status(from: pair.translationSource, to: pair.translationTarget)
    }

    public func translate(_ text: String, document: Bool = false) async throws -> String {
        try Task.checkCancellation()
        if pair.source == pair.target { return text }
        if engine == .laya {
            let translator = try await resolve(text, document: document)
            return try await translator.translate(text, document: document)
        }
        let began = ContinuousClock.now
        let result = try await translateDirectly(text, document: document)
        if !result.isEmpty { UsageStatistics.shared.model(.translation, engine.title, since: began) }
        return result
    }

    private func translateDirectly(_ text: String, document: Bool) async throws -> String {
        if engine != .apple {
            let worker = try localWorker ?? LocalLanguageWorker(engine: engine)
            localWorker = worker
            do { return try await worker.translate(text, pair: pair, document: document) }
            catch {
                if localWorker === worker {
                    worker.stop()
                    localWorker = nil
                }
                throw error
            }
        }
        let session: TranslationSession
        if #available(macOS 26.4, *) {
            session = TranslationSession(installedSource: pair.translationSource, target: pair.translationTarget, preferredStrategy: .highFidelity)
        } else {
            session = TranslationSession(installedSource: pair.translationSource, target: pair.translationTarget)
        }
        let response = try await session.translate(text)
        try Task.checkCancellation()
        return response.targetText
    }

    public func stop() {
        for route in routes.values { route.stop() }
        routes.removeAll()
        localWorker?.stop()
        localWorker = nil
    }
}

@MainActor
public final class LocalLanguageWorker {
    private struct Command: Encodable { let text: String; let source: String; let target: String; let document: Bool }
    private let useLanguageNames: Bool
    private struct Reply: Decodable, Sendable { let text: String? }

    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let io = DispatchQueue(label: "local.fathertongue.translation")

    convenience init(engine: TranslationEngine) throws {
        guard engine.runtimeInstalled else { throw AudioFailure("モデルカタログで利用条件とダウンロード状況を確認してください。") }
        if engine == .laya, let selected = HubModel.selected(.classification) {
            try self.init(script: selected.chat ? "translategemma-worker" : "laya-worker",
                          python: selected.python, model: selected.directory, id: "hf-classify")
            return
        }
        try self.init(script: engine == .laya ? "laya-worker" : "translategemma-worker",
                      python: engine.python, model: engine.modelDirectory, id: engine.rawValue)
    }

    public convenience init(editor: WritingModel) throws {
        guard editor != .apple, editor.installed else { throw AudioFailure("文章整形モデルが見つかりません") }
        try self.init(script: "writing-worker", python: TranslationEngine.translateGemma.python,
                      model: editor.modelURL, id: editor.rawValue)
    }

    private init(script name: String, python: URL, model: URL, id: String) throws {
        useLanguageNames = name == "translategemma-worker" && id.hasPrefix("hf-")
        guard let script = Bundle.main.url(forResource: name, withExtension: "py")
        else { throw AudioFailure("翻訳エンジンの実行ファイルが見つかりません。") }
        let requests = Pipe(), replies = Pipe()
        input = requests.fileHandleForWriting
        output = replies.fileHandleForReading
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", "(version 1) (allow default) (deny network*)", python.path,
                             "-I", "-B", "-u", script.path, model.path, id]
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1"],
            uniquingKeysWith: { _, local in local })
        process.standardInput = requests
        process.standardOutput = replies
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    isolated deinit { stop() }

    func translate(_ text: String, pair: LanguagePair, document: Bool) async throws -> String {
        func identifier(_ language: SpeechLanguage) -> String {
            let code = language.rawValue
            return useLanguageNames ? Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code : code
        }
        let command = Command(text: text, source: identifier(pair.source), target: identifier(pair.target), document: document)
        return try await request(JSONEncoder().encode(command), document: document)
    }

    public func edit(_ prompt: String, instructions: String) async throws -> String {
        let payload = try JSONEncoder().encode(["text": prompt, "instructions": instructions])
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await request(payload, document: true)
        } onCancel: { [weak self] in
            Task { @MainActor in self?.stop() }
        }
    }

    private func request(_ payload: Data, document: Bool) async throws -> String {
        let bytes = payload + Data([10])
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(document ? 90 : 25))
            if !Task.isCancelled { self?.stop() }
        }
        defer { timeout.cancel() }
        let reader = output
        let writer = input
        let reply: Reply = try await withCheckedThrowingContinuation { continuation in
            io.async {
                do {
                    try writer.write(contentsOf: bytes)
                    var response = Data()
                    while response.count < 65_536, let data = try reader.read(upToCount: 1), let byte = data.first {
                        if byte == 10 {
                            continuation.resume(returning: try JSONDecoder().decode(Reply.self, from: response))
                            return
                        }
                        response.append(byte)
                    }
                    throw AudioFailure("翻訳エンジンから応答がありません。")
                } catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
        guard let translation = reply.text, !translation.isEmpty
        else { throw AudioFailure("翻訳できませんでした。") }
        return translation
    }

    public func stop() {
        if process.isRunning { process.terminate() }
    }
}

@MainActor
public final class SpeechInput {
    public let transcriber: SpeechTranscriber
    public let analyzer: SpeechAnalyzer
    public let format: AVAudioFormat

    public static func module(for pair: LanguagePair) async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: pair.sourceLocale)) else {
            throw AudioFailure("このMacでは選んだ言語の音声認識を利用できません。")
        }
        return SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
    }

    public static func downloadModel(for pair: LanguagePair) async throws {
        let transcriber = try await module(for: pair)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw AudioFailure("音声認識モデルの準備を確認できませんでした。")
        }
    }

    public init(pair: LanguagePair) async throws {
        transcriber = try await Self.module(for: pair)
        for locale in transcriber.selectedLocales { try await AssetInventory.reserve(locale: locale) }
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw AudioFailure("音声認識データをダウンロードしてください。")
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AudioFailure("音声認識の入力形式を取得できません。")
        }
        self.format = format
        analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
    }
}

final class PCMConverter {
    let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(output: AVAudioFormat) { self.output = output }

    func convert(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if input.format == output { return input }
        if converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: output)
        }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * output.sampleRate / input.format.sampleRate)) + 256
        guard let converter, let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
            throw AudioFailure("PCMを変換できません。")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: buffer, error: &error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true
            state.pointee = .haveData
            return input
        }
        if status == .error { throw error ?? AudioFailure("PCMの変換中にエラーが発生しました。") }
        return buffer
    }
}

struct SpeechChunkOverflow: Error {}

private struct SpeechChunks {
    var ended = false
    var pending: AVAudioPCMBuffer?

    mutating func append(_ source: AVAudioPCMBuffer, to output: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation) throws {
        let framesPerChunk = AVAudioFrameCount(ceil(source.format.sampleRate / 10))
        let bytesPerFrame = Int(source.format.streamDescription.pointee.mBytesPerFrame)
        guard framesPerChunk > 0, bytesPerFrame > 0 else { throw AudioFailure("読み上げ音声の形式に対応していません。") }
        let from = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        var offset: AVAudioFrameCount = 0
        while offset < source.frameLength {
            if pending == nil {
                pending = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: framesPerChunk)
                pending?.frameLength = 0
            }
            guard let chunk = pending else { throw AudioFailure("読み上げ音声を確保できません。") }
            guard chunk.format == source.format else { throw AudioFailure("読み上げ中に音声形式が変わりました。") }
            let destinationOffset = chunk.frameLength
            let frames = min(source.frameLength - offset, chunk.frameCapacity - destinationOffset)
            chunk.frameLength += frames
            let to = UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList)
            guard from.count == to.count else { throw AudioFailure("読み上げ音声のチャンネルを取得できません。") }
            let inputOffset = Int(offset) * bytesPerFrame
            let outputOffset = Int(destinationOffset) * bytesPerFrame
            let byteCount = Int(frames) * bytesPerFrame
            for (input, destination) in zip(from, to) {
                guard let inputData = input.mData, let destinationData = destination.mData,
                      inputOffset + byteCount <= Int(input.mDataByteSize),
                      outputOffset + byteCount <= Int(destination.mDataByteSize) else {
                    throw AudioFailure("読み上げ音声のデータを取得できません。")
                }
                memcpy(destinationData.advanced(by: outputOffset), inputData.advanced(by: inputOffset), byteCount)
            }
            offset += frames
            if chunk.frameLength == chunk.frameCapacity { try flush(to: output) }
        }
    }

    mutating func flush(to output: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation) throws {
        guard let chunk = pending else { return }
        pending = nil
        if case .dropped = output.yield(chunk) {
            throw SpeechChunkOverflow()
        }
    }
}

@MainActor
public final class SpeechPCM {
    private let synthesizer = AVSpeechSynthesizer()

    public init() {}

    public static func voices(for pair: LanguagePair) -> [AVSpeechSynthesisVoice] {
        let language = pair.voiceLocale.split(separator: "-")[0]
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.split(separator: "-").first == language }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func audio(for text: String, pair: LanguagePair, voiceID: String? = nil) throws -> AsyncThrowingStream<AVAudioPCMBuffer, Error> {
        let available = Self.voices(for: pair)
        let requested = voiceID.flatMap { id in available.first { $0.identifier == id } }
        let preferred = AVSpeechSynthesisVoice(language: pair.voiceLocale).flatMap { voice in
            SpeechLanguage.matching(voice.language) == pair.target ? voice : nil
        }
        guard let voice = requested ?? preferred ?? available.first else {
            throw AudioFailure("この言語の読み上げ音声をMacで利用できません。")
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        // Bound queued audio by duration rather than the synthesizer's callback size.
        let (stream, output) = AsyncThrowingStream<AVAudioPCMBuffer, Error>.makeStream(bufferingPolicy: .bufferingOldest(220))
        let chunks = Mutex(SpeechChunks())
        synthesizer.write(utterance) { @Sendable audio in
            chunks.withLock { state in
                guard !state.ended else { return }
                do {
                    guard let buffer = audio as? AVAudioPCMBuffer else {
                        throw AudioFailure("読み上げ音声の形式を取得できません。")
                    }
                    // Some macOS voices (including compact Kyoko) signal the
                    // end with a single frame and never send an empty buffer.
                    if buffer.frameLength > 1 {
                        try state.append(buffer, to: output)
                    } else {
                        try state.flush(to: output)
                        state.ended = true
                        output.finish()
                    }
                } catch {
                    state.ended = true
                    state.pending = nil
                    output.finish(throwing: error)
                }
            }
        }
        return stream
    }

    public func stop() { synthesizer.stopSpeaking(at: .immediate) }
}
