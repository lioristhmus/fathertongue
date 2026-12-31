import Foundation
import FatherTongueCore

/// An offline index, not a second installer. Resolve the current snapshot at registration.
struct ModelSuggestion: Identifiable {
    let name: String
    let size: String
    let detail: String
    let path: String
    var id: String { path }
    var url: String { "https://huggingface.co/" + path }

    static func whisper(_ name: String, _ file: String, _ size: String, _ detail: String) -> Self {
        Self(name: "Whisper " + name, size: size, detail: detail,
             path: "ggerganov/whisper.cpp/blob/main/ggml-" + file + ".bin")
    }

    static func chat(_ name: String, _ repo: String, _ size: String, _ detail: String) -> Self {
        Self(name: name, size: size, detail: detail, path: "mlx-community/" + repo)
    }
}

extension CatalogSection {
    var suggestions: [ModelSuggestion] {
        switch self {
        case .recognition:
            [
                .whisper("Tiny · Q5", "tiny-q5_1", "32 MB", "多言語。小さなモデルで試したいときに。"),
                .whisper("Base · Q5", "base-q5_1", "60 MB", "多言語。短い音声やメモに。"),
                .whisper("Small · Q5", "small-q5_1", "190 MB", "多言語。容量を抑えて会話を文字起こし。"),
                .whisper("Medium · Q5", "medium-q5_0", "539 MB", "多言語。講演や長い会話に。"),
                .whisper("Large v3 Turbo · Q8", "large-v3-turbo-q8_0", "874 MB", "多言語。処理速度を重視するときに。"),
                .whisper("Large v3 · Q5", "large-v3-q5_0", "1.08 GB", "多言語。認識精度を重視するときに。")
            ]
        case .writing:
            [.chat("Qwen3.5 4B", "Qwen3.5-4B-MLX-4bit", "3.03 GB", "長めの音声入力を読みやすい文章に整える。")]
        case .translation:
            [
                .chat("Qwen3.5 0.8B", "Qwen3.5-0.8B-4bit", "625 MB", "短いフレーズを軽量モデルで翻訳。"),
                .chat("Qwen3.5 2B", "Qwen3.5-2B-MLX-4bit", "1.72 GB", "会話や短い段落の翻訳に。"),
                .chat("Qwen3 4B Instruct", "Qwen3-4B-Instruct-2507-4bit", "2.26 GB", "指示に沿って文章を翻訳。"),
                .chat("Qwen3.5 4B", "Qwen3.5-4B-MLX-4bit", "3.03 GB", "長めの文章を翻訳して比較したいときに。")
            ]
        case .classification:
            [
                .chat("Qwen3.5 0.8B", "Qwen3.5-0.8B-4bit", "625 MB", "軽量モデルで日常会話・一般・専門に分類。"),
                .chat("Qwen3.5 2B", "Qwen3.5-2B-MLX-4bit", "1.72 GB", "文章の分野を判定して翻訳モデルを振り分ける。")
            ]
        case .voice:
            [ModelSuggestion(name: "Supertonic 3 · Archive", size: "401 MB",
                             detail: "標準のSupertonic 3と同じ音声データの別配布版です。声の種類は増えません。",
                             path: "supertone-oss-archive/supertonic-3")]
        }
    }

    var guidance: String {
        switch self {
        case .recognition: "日本語の音声入力には一覧のHaas-ja-v1.5も使えます。追加できるのはWhisperです。"
        case .writing: "軽量なQwen3.5 0.8Bと2Bはモデル一覧から直接ダウンロードできます。"
        case .translation: "翻訳専用のTranslateGemmaとPLaMoはモデル一覧にあります。ここでは汎用モデルを追加できます。"
        case .classification: "自動選択で使う分類モデルです。実際に翻訳するモデルは用途ごとに選べます。"
        case .voice: "声を変えるには各設定の「読み上げの声」を選びます。追加モデルはすべての用途で共通です。"
        }
    }

    var registeredPaths: Set<String> {
        let kind: HubModel.Kind
        switch self {
        case .writing: return Set(WritingModel.allCases.filter { $0.isCustom }.map { "mlx-community/" + $0.title })
        case .recognition: kind = .recognition
        case .translation: kind = .translation
        case .classification: kind = .classification
        case .voice: kind = .voice
        }
        return Set(HubModel.models(kind).map { model in
            kind == .recognition ? model.repository + "/blob/main/" + model.title : model.repository
        })
    }
}
