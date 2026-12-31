import Foundation
import CryptoKit

/// A public, pinned snapshot. Never accept a URL as a local path or download executable code.
public struct HubModel: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case recognition, translation, voice, classification }
    public let kind: Kind
    public let repository: String
    let revision: String
    let filename: String
    let digest: String
    let bytes: Int
    public var title: String { filename.isEmpty ? repository : filename }
    public var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    public var id: String {
        let key = [kind.rawValue, repository, revision, filename].joined(separator: "/")
        return "hf-" + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public var chat: Bool { repository.hasPrefix("mlx-community/") && (kind == .translation || kind == .classification) }
    private static let key = "catalog.hub.v1"
    private static let whisper = "ggerganov/whisper.cpp"
    private static let invalid = AudioFailure("この形式には対応していません。選んだ用途とURLを確認してください。")
    private static let voiceFiles = ["config.json", "onnx/duration_predictor.onnx", "onnx/text_encoder.onnx",
        "onnx/tts.json", "onnx/unicode_indexer.json", "onnx/vector_estimator.onnx", "onnx/vocoder.onnx"]
        + SupertonicVoice.allCases.map { "voice_styles/\($0.rawValue).json" }
    private static let layaFiles = ["model.safetensors", "encoder/config.json", "mlx_config.json",
        "rl_agent_config.json", "tokenizer/tokenizer.json", "tokenizer/tokenizer_config.json", "manifest.json"]
    private var required: [String] {
        chat ? WritingModel.required : kind == .voice ? Self.voiceFiles : Self.layaFiles
    }

    private static func validRepository(_ slug: String) -> Bool {
        slug.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}\/[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}/) != nil &&
            !slug.contains("..") && !slug.contains("--")
    }
    private var valid: Bool {
        guard Self.validRepository(repository), revision.wholeMatch(of: /[a-f0-9]{40}/) != nil,
              (1...8_000_000_000).contains(bytes) else { return false }
        if kind == .recognition {
            return repository == Self.whisper && digest.wholeMatch(of: /[a-f0-9]{64}/) != nil &&
                filename.wholeMatch(of: /ggml-(tiny|base|small|medium|large-v[123])(\.en|-turbo)?(-q[58]_[01])?\.bin/) != nil
        }
        return filename.isEmpty && (kind != .translation || chat)
    }
    private static var registered: [Self] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return list.filter(\.valid)
    }
    public static func models(_ kind: Kind) -> [Self] { registered.filter { $0.kind == kind } }

    @MainActor public func register() throws {
        guard valid else { throw Self.invalid }
        let items = Self.registered
        guard !items.contains(where: { $0.kind == kind && $0.repository == repository && $0.filename == filename }),
              !(kind == .recognition && RecognitionModel.allCases.contains(where: { $0.matchesDigest(digest) })),
              !(kind == .voice && repository == "Supertone/supertonic-3"),
              !(kind == .classification && repository == "aac6fef/laya-multilingual-mlx") else {
            throw AudioFailure("このモデルはすでに登録されています")
        }
        UserDefaults.standard.set(try JSONEncoder().encode(items + [self]), forKey: Self.key)
    }
    @MainActor public func unregister() throws {
        guard Self.selected(kind) != self, managedDownload == nil else { return }
        UserDefaults.standard.set(try JSONEncoder().encode(Self.registered.filter { $0 != self }), forKey: Self.key)
    }

    private struct Metadata: Decodable {
        struct File: Decodable {
            struct LFS: Decodable { let sha256: String }
            let rfilename: String
            let size: Int?
            let lfs: LFS?
        }
        let id: String
        let sha: String
        let siblings: [File]
    }
    public static func resolve(_ input: String, for kind: Kind) async throws -> Self {
        let url = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = "https://huggingface.co/"
        guard url.hasPrefix(base) else { throw invalid }
        if kind == .translation || (kind == .classification && url.hasPrefix(base + "mlx-community/")) {
            let chat = try await WritingModel.resolve(url)
            return Self(kind: kind, repository: "mlx-community/" + chat.repo, revision: chat.revision,
                        filename: "", digest: "", bytes: chat.weightBytes ?? 0)
        }
        var path = String(url.dropFirst(base.count))
        if path.hasSuffix("?download=true") { path.removeLast("?download=true".count) }
        if path.hasSuffix("/") { path.removeLast() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let slug = parts.prefix(2).joined(separator: "/")
        guard validRepository(slug) else { throw invalid }
        var name = ""
        if kind == .recognition {
            guard slug == whisper, parts.count == 5, ["blob","resolve"].contains(parts[2]), parts[3] == "main" else {
                throw AudioFailure("whisper.cppのモデルファイル（ggml-…bin）のURLを指定してください。")
            }
            name = String(parts[4])
        } else if parts.count != 2 { throw invalid }
        let raw = try await WritingModel.fetch("api/models/" + slug + "?blobs=true")
        let meta = try JSONDecoder().decode(Metadata.self, from: raw)
        guard meta.id.caseInsensitiveCompare(slug) == .orderedSame, validRepository(meta.id),
              meta.sha.wholeMatch(of: /[a-f0-9]{40}/) != nil else { throw invalid }
        let required = kind == .recognition ? [name] : kind == .voice ? voiceFiles : layaFiles
        var total = 0
        for file in required {
            guard let size = meta.siblings.first(where: { $0.rfilename == file })?.size,
                  (1...4_000_000_000).contains(size) else { throw invalid }
            total += size
        }
        let hash = meta.siblings.first(where: { $0.rfilename == name })?.lfs?.sha256 ?? ""
        let model = Self(kind: kind, repository: meta.id, revision: meta.sha, filename: name, digest: hash, bytes: total)
        guard model.valid else { throw invalid }
        if kind != .recognition {
            let config = try await WritingModel.fetch(meta.id + "/resolve/" + meta.sha +
                (kind == .voice ? "/config.json" : "/manifest.json"))
            guard let json = try JSONSerialization.jsonObject(with: config) as? [String: Any],
                  kind == .voice ? (json["model_name"] as? String == "Supertonic 3" && json["model_type"] as? String == "onnx")
                                 : json["format"] as? String == "laya-mlx" else { throw invalid }
        }
        return model
    }

    // Supertonic and automatic routing each share one set of weights across the app.
    public static func selected(_ kind: Kind) -> Self? {
        guard let id = UserDefaults.standard.string(forKey: key + "." + kind.rawValue) else { return nil }
        return models(kind).first { $0.id == id }
    }
    @MainActor public static func select(_ model: Self?, for kind: Kind) {
        guard kind == .classification || kind == .voice else { return }
        if let model { guard model.kind == kind, model.installed else { return } }
        UserDefaults.standard.set(model?.id, forKey: key + "." + kind.rawValue)
    }
    private var root: URL { URL.applicationSupportDirectory.appending(path: "fathertongue/Hub Models/" + id) }
    var directory: URL { root.appending(path: "model") }
    var python: URL { chat ? TranslationEngine.translateGemma.python : root.appending(path: "runtime/bin/python") }
    public var managedDownload: URL? {
        if kind == .recognition { return RecognitionModel.hub(self).managedDownload }
        if kind == .translation { return TranslationEngine.hub(self).managedDownload }
        return FileManager.default.fileExists(atPath: root.path) ? root : nil
    }
    public var installed: Bool { filesInstalled && license.approved }
    public var filesInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: python.path) && (required + [".ready"]).allSatisfy {
            FileManager.default.isReadableFile(atPath: directory.appending(path: $0).path)
        }
    }
    public var downloadArguments: [String] {
        [repository, revision, directory.path, directory.appending(path: ".ready").path,
         python.deletingLastPathComponent().deletingLastPathComponent().path, chat ? "writing" : kind.rawValue] + (chat ? [] : required)
    }
}
