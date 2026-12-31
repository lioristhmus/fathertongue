import FatherTongueCore
import SwiftUI

private typealias Local<Value> = SwiftUI.State<Value>

struct DictationPriorityButton: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    @Local private var showing = false

    var body: some View {
        let language = ui.nativeLanguage
        let key = dictation.priorities[language]
        let model = key.flatMap { RecognitionModel(rawValue: $0) }
        let name = key == "haas" ? JapaneseDictation.name : ui.t(model?.title ?? "汎用モデル")
        LabeledContent(ui.t("母国語（{language}）", ["language": ui.languageName(language)])) {
            HStack {
                Text(name).lineLimit(1).help(name)
                Button(ui.t("言語別のモデル…")) { showing = true }
                    .accessibilityIdentifier("dictation.priority")
            }
        }
        .sheet(isPresented: $showing) {
            PrioritySheet(ui: ui, dictation: dictation)
        }
    }
}

private struct PrioritySheet: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    @Environment(\.dismiss) private var dismiss
    @Local private var system: [SpeechLanguage: ModelAvailability] = [:]
    @Local private var local: [RecognitionModel] = []

    var body: some View {
        let frequent = ui.frequent.filter { $0 != ui.nativeLanguage }
        let others = ui.languages.filter { $0 != ui.nativeLanguage && !frequent.contains($0) }
        VStack(alignment: .leading, spacing: 12) {
            Text(ui.t("言語別のモデル")).font(.title2.bold())
            if let general = dictation.recognition {
                Text(ui.t("汎用モデル") + " · " + ui.t(general.title)).foregroundStyle(.secondary)
            }
            Form {
                Section(ui.t("母国語")) { row(ui.nativeLanguage) }
                if !frequent.isEmpty {
                    Section(ui.t("よく使う言語")) { ForEach(frequent) { row($0) } }
                }
                if !others.isEmpty {
                    Section(ui.t("その他の言語")) { ForEach(others) { row($0) } }
                }
            }
            .formStyle(.grouped)
            .disabled(dictation.busy)
            HStack {
                Spacer()
                Button(ui.t("完了")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560, height: 500)
        .task {
            local = RecognitionModel.allCases.filter { $0 != .apple && $0.hasWhisperModel }
            for code in ui.languages {
                if Task.isCancelled { return }
                system[code] = await RecognitionModel.apple.availability(for: .init(source: code, target: code.alternative()))
            }
        }
    }

    private func row(_ language: SpeechLanguage) -> some View {
        let current = dictation.priorities[language] ?? ""
        let choices = local.filter { $0.supports(language) }
        let hasHaas = language == .ja && JapaneseDictation.installed
        let hasApple = system[language] == .ready
        return Picker(ui.languageName(language), selection: Binding(get: { current }, set: {
            dictation.choosePriority($0, for: language)
        })) {
            Text(ui.t("汎用モデル")).tag("")
            Divider()
            if hasHaas { Text(JapaneseDictation.name).tag("haas") }
            if hasApple { Text(ui.t("macOS標準")).tag("apple") }
            ForEach(choices) { model in
                Text(ui.t(model.title)).tag(model.rawValue)
            }
            if !current.isEmpty && !choices.contains(where: { $0.rawValue == current })
                && !(hasApple && current == "apple") && !(hasHaas && current == "haas") {
                let title = current == "haas" ? JapaneseDictation.name : ui.t(RecognitionModel(rawValue: current)?.title ?? current)
                let flag = current == "apple" ? (system[language] ?? .checking) : .missing
                Text(title + " · " + ui.t(flag.rawValue)).tag(current).disabled(true)
            }
        }
        .accessibilityIdentifier("dictation.priority." + language.rawValue)
    }
}
