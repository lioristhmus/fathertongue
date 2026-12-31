import SwiftUI
import Combine
import AppKit
import FatherTongueCore

extension ModelItem {
    var license: ModelLicense? {
        switch self {
        case .haas: .haas
        case .recognition(let model, _): model.license
        case .translation(let engine, _): engine.license
        case .writing(let model): model.license
        case .variant(let model): model.license
        case .speech(.supertonic): .supertonic
        case .speech(.system): nil
        }
    }

    // An earlier installation is reusable after review. Don't download it twice.
    @MainActor var filesPresent: Bool {
        switch self {
        case .haas: JapaneseDictation.installed
        case .recognition(let model, _): model.filesOnDisk != nil
        case .translation(let engine, _): engine.builtinFilesInstalled
        case .writing(let model): model.filesInstalled
        case .variant(let model): model.filesInstalled
        case .speech(.supertonic): SupertonicVoice.builtinFilesInstalled
        case .speech(.system): true
        }
    }

    var systemTerms: URL {
        if case .writing = self {
            return URL(string: "https://developer.apple.com/support/terms/acceptable-use-requirements-for-the-foundation-models-framework/")!
        }
        return URL(string: "https://www.apple.com/legal/sla/")!
    }
}

final class ModelReview: ObservableObject, Identifiable {
    @Published var agrees = false
    @Published var error: String?
    init(item: ModelItem, license: ModelLicense, install: (() -> Void)?) {
        self.item = item
        self.license = license
        self.install = install
    }

    let item: ModelItem
    let license: ModelLicense
    let install: (() -> Void)?
    var id: String { license.id }
}

struct ModelLicensePanel: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var request: ModelReview
    @Environment(\.dismiss) private var dismiss
    private var license: ModelLicense { request.license }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ui.t(request.item.title)).font(.title2.bold()).textSelection(.enabled)
            if license.rule != .unreviewed { Text(license.rule.rawValue).font(.headline) }
            Link(license.repository + " · " + String(license.revision.prefix(8)), destination: license.source)
                .font(.callout).help(license.source.absoluteString)
            Divider()
            information
            if !license.approved {
                Toggle(ui.t(license.rule == .gemma
                    ? "配布元で必要な手続きを済ませ、利用条件と禁止事項に同意します。"
                    : "このモデルの利用条件に同意し、使用する権限があることを確認しました。"),
                    isOn: $request.agrees)
                .toggleStyle(.checkbox)
            }
            if let error = request.error { Text(ui.t(error)).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button(ui.t(license.approved ? "完了" : "キャンセル")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !license.approved {
                    Button(ui.t(request.install == nil ? "有効にする" : "ダウンロード…")) {
                        do {
                            try license.accept()
                            ui.catalogRevision += 1
                            ui.downloadNote = ""
                            dismiss()
                            if !request.item.filesPresent { request.install?() }
                        } catch { request.error = "利用条件への同意を保存できませんでした。もう一度お試しください。" }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!request.agrees || (request.install != nil && ui.downloading))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 500)
        .id(license.id)
    }

    @ViewBuilder private var information: some View {
        switch license.rule {
        case .plamo:
            Text("Built with PLaMo").font(.callout.weight(.medium))
            Text(ui.t("業務利用には事前登録や別契約が必要な場合があります。書籍や論文などの公表・学習利用にも条件があります。"))
            HStack {
                copyLink(ui.languageName(.ja), "PLaMo-ja")
                copyLink(ui.languageName(.en), "PLaMo-en")
                Link("Preferred Networks ↗", destination: URL(string: "https://plamo.preferredai.jp/info/plamo-community-license-ja")!)
            }
        case .gemma:
            Text(ui.t("Googleの配布ページで利用条件を確認し、必要な手続きを行ってください。ここでの確認はGoogleには送信されません。"))
            let size = license.repository.contains("12b") ? "12b" : "4b"
            Link("Google · Hugging Face ↗", destination: URL(string: "https://huggingface.co/google/translategemma-" + size + "-it")!)
            Link(ui.t("Gemmaの利用条件") + " ↗", destination: license.terms)
            Link(ui.t("Gemmaの禁止事項") + " ↗", destination: URL(string: "https://gemma.ai/resources/prohibited-use/")!)
        case .rail:
            Text(ui.t("AIによる合成音声です。共有時はその旨を明示してください。なりすましなどの禁止事項は付録Aにあります。"))
            HStack {
                copyLink(ui.t("Open RAIL-M · 付録A"), "Supertonic-3")
                Link("Hugging Face ↗", destination: license.terms)
            }
        case .unreviewed:
            Text(ui.t("この版のライセンスは未確認です。配布元と原版の利用条件を確認し、許可が不明な場合はキャンセルしてください。"))
        default:
            Link(license.rule.rawValue, destination: license.terms)
        }
    }

    @ViewBuilder private func copyLink(_ label: String, _ file: String) -> some View {
        if let url = Bundle.main.url(forResource: file, withExtension: "txt", subdirectory: "ModelTerms") {
            Button(label) { NSWorkspace.shared.open(url) }.buttonStyle(.link)
        } else {
            Link(label, destination: license.terms)
        }
    }
}
