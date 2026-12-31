import Foundation

public struct WritingModel: Identifiable, Hashable, Sendable, Codable {
    public let rawValue: String
    public let title: String
    public let size: String
    let repo: String
    let revision: String
    let weightBytes: Int?
    public var id: String { rawValue }

    private init(_ key: String, _ title: String, _ size: String, _ repo: String, _ revision: String, bytes: Int? = nil) {
        self.weightBytes = bytes
        self.rawValue = key
        self.title = title
        self.size = size
        self.repo = repo
        self.revision = revision
    }

    public static let apple = Self("apple", "Apple Intelligence", "", "", "")
    public static let qwen4 = Self("qwen4", "Qwen3 4B Instruct", "2.3 GB", "Qwen3-4B-Instruct-2507-4bit", "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b")
    public static let qwen9 = Self("qwen9", "Qwen3.5 9B", "6.0 GB", "Qwen3.5-9B-MLX-4bit", "938d8919941c6e7efd3c7150eff7fe9d12afa631")
    public static let qwenSmall = Self("qwenSmall", "Qwen3.5 0.8B", "625 MB", "Qwen3.5-0.8B-MLX-4bit", "5d894f8cc4ef3e6c88537bf3746ed262f549da6a")
    public static let qwen2 = Self("qwen2", "Qwen3.5 2B", "1.72 GB", "Qwen3.5-2B-MLX-4bit", "93760be4f1f69842a46bc13dbdc0f19e291392a3")
    private static let builtins = [apple, qwenSmall, qwen2, qwen4, qwen9]
    private static let registrations = "writing.huggingface.models.v1"
    public var isCustom: Bool { rawValue.hasPrefix("hf-") }
    private static var custom: [Self] {
        guard let data = UserDefaults.standard.data(forKey: registrations),
              let models = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return models.filter { $0.validRegistration }
    }
    public static var allCases: [Self] { builtins + custom }

    public init?(rawValue: String) {
        guard let match = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = match
    }

    private var validRegistration: Bool {
        rawValue == "hf-" + revision && revision.wholeMatch(of: /[a-f0-9]{40}/) != nil &&
            Self.validName(repo)
    }

    private static func validName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{1,95}/) != nil &&
            !name.contains("..") && name.lowercased().hasSuffix("-4bit")
    }

    public static func repositoryName(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "https://huggingface.co/mlx-community/"
        guard value.hasPrefix(prefix) else { return nil }
        var name = String(value.dropFirst(prefix.count))
        if name.hasSuffix("/") { name.removeLast() }
        return validName(name) ? name : nil
    }

    static func fetch(_ path: String) async throws -> Data {
        let base = "https://huggingface.co/"
        let invalid = AudioFailure("モデル情報を取得できませんでした。")
        let request = URLRequest(url: URL(string: base + path)!, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == "huggingface.co", data.count < 2_000_000 else { throw invalid }
        return data
    }

    // Resolve a public model once. The download always uses this exact commit.
    public static func resolve(_ input: String) async throws -> Self {
        struct Metadata: Decodable {
            struct File: Decodable { let rfilename: String; let size: Int64? }
            let id: String
            let sha: String
            let siblings: [File]
        }
        let invalid = AudioFailure("このモデルには対応していません")
        guard let name = repositoryName(input) else { throw invalid }
        let slug = "mlx-community/" + name
        let data = try await fetch("api/models/" + slug + "?blobs=true")
        let meta = try JSONDecoder().decode(Metadata.self, from: data)
        let files = Set(meta.siblings.map(\.rfilename))
        guard meta.id == slug, meta.sha.wholeMatch(of: /[a-f0-9]{40}/) != nil,
              Set(required).isSubset(of: files),
              files.filter({ $0.hasSuffix(".safetensors") }) == ["model.safetensors"],
              let bytes = meta.siblings.first(where: { $0.rfilename == "model.safetensors" })?.size,
              (1...8_000_000_000).contains(bytes) else { throw invalid }
        let config = try await fetch(slug + "/resolve/" + meta.sha + "/config.json")
        guard let json = try JSONSerialization.jsonObject(with: config) as? [String: Any],
              let type = json["model_type"] as? String,
              ["qwen3", "qwen3_5", "qwen2", "llama", "gemma3_text", "mistral"].contains(type),
              (json["quantization"] as? [String: Any])?["bits"] as? Int == 4, json["auto_map"] == nil else { throw invalid }
        return Self("hf-" + meta.sha, name, ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file), name, meta.sha, bytes: Int(bytes))
    }

    @MainActor public func register() throws {
        guard validRegistration, !Self.allCases.contains(where: { $0.repo == repo || $0.revision == revision }) else {
            throw AudioFailure("このモデルはすでに登録されています")
        }
        UserDefaults.standard.set(try JSONEncoder().encode(Self.custom + [self]), forKey: Self.registrations)
    }
    @MainActor public func unregister() throws {
        guard isCustom, managedDownload == nil else { return }
        UserDefaults.standard.set(try JSONEncoder().encode(Self.custom.filter { $0 != self }), forKey: Self.registrations)
    }

    private var directory: URL {
        URL.applicationSupportDirectory.appending(path: "fathertongue/Writing Models/" + rawValue)
    }
    private var sharedRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path:
            ".cache/huggingface/hub/models--mlx-community--" + repo)
    }
    private var shared: URL { sharedRoot.appending(path: "snapshots/" + revision) }
    static let required = ["model.safetensors", "config.json", "tokenizer.json", "tokenizer_config.json", "chat_template.jinja"]
    private func complete(_ url: URL) -> Bool {
        let files = self == .qwen9 ? ["model-00001-of-00002.safetensors", "model-00002-of-00002.safetensors",
            "model.safetensors.index.json"] + Self.required.dropFirst() : Self.required
        return files.allSatisfy { FileManager.default.isReadableFile(atPath: url.appending(path: $0).path) }
    }
    public var managedDownload: URL? {
        guard self != .apple, FileManager.default.fileExists(atPath: directory.path) else { return nil }
        return directory
    }
    public var usesShared: Bool { self != .apple && !complete(directory) && complete(shared) }
    public var removableCache: URL? {
        guard usesShared, sharedRoot.resolvingSymlinksInPath().path == sharedRoot.path,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: sharedRoot.appending(path: "snapshots").path),
              entries == [revision] else { return nil }
        return sharedRoot
    }
    var modelURL: URL { usesShared ? shared : directory }
    public var installed: Bool { filesInstalled && license?.approved != false }
    public var filesInstalled: Bool {
        self == .apple || (FileManager.default.isExecutableFile(atPath: TranslationEngine.translateGemma.python.path)
            && complete(modelURL) && (usesShared || !isCustom || FileManager.default.fileExists(atPath: directory.appending(path: ".ready").path)))
    }
    public var downloadArguments: [String] {
        ["mlx-community/" + repo, revision, directory.path, directory.appending(path: ".ready").path,
         TranslationEngine.translateGemma.python.deletingLastPathComponent().deletingLastPathComponent().path, "writing"]
    }
}
