import Foundation

/// The review covers exactly one upstream revision. A different revision or a
/// user-supplied repository has no implied grant from the application.
public struct ModelLicense: Sendable, Hashable, Identifiable {
    public enum Rule: String, Sendable {
        case mit = "MIT", apache = "Apache-2.0", bsd = "BSD-3-Clause"
        case plamo = "PLaMo Community License", gemma = "Gemma Terms of Use"
        case rail = "Open RAIL-M", unreviewed = "Hugging Face"
        // Bump this value if the terms or the confirmation text changes materially.
        var version: String? {
            switch self {
            case .mit, .apache, .bsd: nil
            case .plamo: "plamo-2026-11-17-v1"
            case .gemma: "gemma-2026-04-01-policy-2024-02-21-v1"
            case .rail: "openrail-m-0d944a9110fed9a9-v1"
            case .unreviewed: "external-review-v1"
            }
        }
    }

    public let repository: String
    public let revision: String
    public let rule: Rule
    public var id: String { repository + "@" + revision }
    public var needsAgreement: Bool { rule.version != nil }
    public var source: URL { URL(string: "https://huggingface.co/" + repository + "/tree/" + revision)! }
    public var terms: URL {
        let base = "https://huggingface.co/" + repository + "/blob/" + revision + "/"
        switch rule {
        case .gemma: return URL(string: "https://gemma.ai/resources/terms/")!
        case .plamo: return URL(string: base + "LICENSE/en")!
        case .rail, .bsd: return URL(string: base + "LICENSE")!
        case .apache: return URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!
        case .mit: return URL(string: base + "README.md")!
        case .unreviewed: return source
        }
    }

    // Also covered by the release inventory check. Keep this table independent
    // of the untrusted labels supplied by a custom model or its model card.
    static let reviewed: [String: (revision: String, rule: Rule)] = [
        "BELLE-2/Belle-whisper-large-v3-turbo-zh-ggml": ("0a7f57392b773254eb60da8e49c7c683af369625", .apache),
        "KBLab/kb-whisper-small": ("3564d61a42fc210ceaa55a22a96dd64478959c78", .apache),
        "LocalAI-io/whisper-small-it-multi-ggml": ("b8beb1e10f9d9acbbd81c06da0e19b93cf248888", .mit),
        "Sendery/whisper-large-v3-turbo-es-ggml": ("5c2ba1a89259ddcd94c9d029938e08a7b04e84b3", .mit),
        "Supertone/supertonic-3": ("3cadd1ee6394adea1bd021217a0e650ede09a323", .rail),
        "aac6fef/laya-multilingual-mlx": ("f2b4faf51023039425946074e2cf1361d2db11d5", .apache),
        "cstr/whisper-large-v3-turbo-german-ggml": ("d9431a78952938533dc46e75395a9b0b7237fa69", .apache),
        "ggerganov/whisper.cpp": ("5359861c739e955e79d9a303bcbc70fb988958b1", .mit),
        "mlx-community/Qwen3-4B-Instruct-2507-4bit": ("50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b", .apache),
        "mlx-community/Qwen3.5-0.8B-4bit": ("da28692b5f139cb0ec58a356b437486b7dac7462", .apache),
        "mlx-community/Qwen3.5-0.8B-MLX-4bit": ("5d894f8cc4ef3e6c88537bf3746ed262f549da6a", .apache),
        "mlx-community/Qwen3.5-2B-MLX-4bit": ("93760be4f1f69842a46bc13dbdc0f19e291392a3", .apache),
        "mlx-community/Qwen3.5-4B-MLX-4bit": ("32f3e8ecf65426fc3306969496342d504bfa13f3", .apache),
        "mlx-community/Qwen3.5-9B-MLX-4bit": ("938d8919941c6e7efd3c7150eff7fe9d12afa631", .apache),
        "mlx-community/translategemma-12b-it-4bit": ("f3dcfd54df14672fbcf0731086fb47a797a943ae", .gemma),
        "mlx-community/translategemma-4b-it-4bit": ("5788ec08c047f3f2e17808101b8d9566ac930d58", .gemma),
        "nhgpv11/PhoWhisper-ggml": ("fad94929a735f5ffc4cea919fe658cb5b2893942", .bsd),
        "pfnet/plamo-3-translate-0.8b-MLX-4bit": ("1e4243070fec9e40810240f894b60a86c792fc10", .plamo),
        "pfnet/plamo-3-translate-2b-MLX-4bit": ("b37bcfc26711a619f4e58abafc77262a8425483c", .plamo),
        "pfnet/plamo-3-translate-8b-MLX-4bit": ("79cbecfbceadb4b330b7e54a73f9a068cfa4e7ba", .plamo),
        "supertone-oss-archive/supertonic-3": ("aafc6e32416a594460b32413efc49d7fe4ce6d46", .rail),
        "third-intelligence/Haas-ja-v1.5-CoreML": ("d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061", .apache),
        "wabisabisocial/whisper-base-french-ggml": ("ed0b376843e5c11a7bf70a8d71499776759cbc64", .apache),
        "wavu/buzzasr-korean-ggml": ("fa357cc2a65ffbc78170bcfefec0d09438d2e957", .mit),
    ]

    package init(repository: String, revision: String) {
        self.repository = repository
        self.revision = revision
        if let record = Self.reviewed[repository], record.revision == revision {
            rule = record.rule
        } else {
            rule = .unreviewed
        }
    }
    private static func builtin(_ repo: String) -> Self {
        Self(repository: repo, revision: reviewed[repo]!.revision)
    }
    public static let haas = builtin("third-intelligence/Haas-ja-v1.5-CoreML")
    public static let supertonic = builtin("Supertone/supertonic-3")
    public static let laya = builtin("aac6fef/laya-multilingual-mlx")
    public static let whisper = builtin("ggerganov/whisper.cpp")

    // Only a revision and a version of the terms, never text, identity or a
    // timestamp. The embedded page translator reads the same local PLaMo receipt.
    static let approvals = URL.applicationSupportDirectory
        .appending(path: "fathertongue/Model Agreements", directoryHint: .isDirectory)
    private func receipt(in directory: URL) -> URL? {
        guard repository.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}\/[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}/) != nil,
              !repository.contains(".."), !repository.contains("--"), revision.wholeMatch(of: /[0-9a-f]{40}/) != nil else { return nil }
        return directory.appending(path: id.replacingOccurrences(of: "/", with: "--") + ".txt")
    }
    package func approved(in directory: URL) -> Bool {
        guard let version = rule.version else { return true }
        guard let url = receipt(in: directory), let value = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return value == version
    }
    // Old installers touched an empty file. Recover the snapshot from the
    // Hub metadata in that case, especially for the formerly unpinned 4B model.
    package func matchesSnapshot(marker: URL, directory: URL, weights: [String]) -> Bool {
        guard let value = try? String(contentsOf: marker, encoding: .utf8) else { return false }
        if !value.isEmpty { return value == revision }
        return !weights.isEmpty && weights.allSatisfy { weight in
            let url = directory.appending(path: ".cache/huggingface/download/" + weight + ".metadata")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
            return text.components(separatedBy: .newlines).first == revision
        }
    }

    public var approved: Bool { approved(in: Self.approvals) }

    @MainActor public func accept() throws { try accept(in: Self.approvals) }
    package func accept(in directory: URL) throws {
        guard let version = rule.version, let url = receipt(in: directory) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try version.write(to: url, atomically: true, encoding: .utf8)
    }
}

extension WritingModel {
    public var license: ModelLicense? {
        self == .apple ? nil : ModelLicense(repository: "mlx-community/" + repo, revision: revision)
    }
}

extension HubModel {
    public var license: ModelLicense { ModelLicense(repository: repository, revision: revision) }
}
