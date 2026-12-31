import AppKit
import FatherTongueCore
import SwiftUI
import Translation

private typealias Local<Value> = SwiftUI.State<Value>

extension LanguagePair {
    var appleConfiguration: TranslationSession.Configuration {
        if #available(macOS 26.4, *) {
            return .init(source: translationSource, target: translationTarget, preferredStrategy: .highFidelity)
        }
        return .init(source: translationSource, target: translationTarget)
    }
}

// Keep the system's consent sheet attached to the window that requested the
// download. Never prepare a language just because a picker was opened.
struct TranslationDownload: View {
    @ObservedObject var ui: PanelSettings
    let pair: LanguagePair
    let ready: @MainActor @Sendable () -> Void
    @Local private var request: TranslationSession.Configuration?
    @Local private var error = ""

    var body: some View {
        VStack(alignment: .trailing) {
            if !error.isEmpty { Text(ui.t(error)).font(.caption).foregroundStyle(.secondary) }
            if request == nil {
                Button(ui.t(error.isEmpty ? "ダウンロード…" : "再試行")) {
                    error = ""
                    request = pair.appleConfiguration
                }.disabled(ui.downloading)
            } else {
                ProgressView(ui.t("ダウンロード中…")).controlSize(.small)
            }
        }
        .translationTask(request) { @Sendable session in
            let message: String?
            do {
                try await session.prepareTranslation()
                message = ""
            } catch {
                let key = AudioFailure.displayKey(error, fallback: "翻訳用の言語データをダウンロードできませんでした。もう一度お試しください。")
                message = key.isEmpty ? nil : key
            }
            await MainActor.run {
                request = nil
                guard !Task.isCancelled, let message else { return }
                error = message
                if message.isEmpty { ready() }
            }
        }
    }
}

struct SetupPanel: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    let listening: ListeningController
    let dub: YouTubeDub
    let finish: (MainPage?) -> Void

    // Do not force returning users through onboarding or reset saved models.
    static func isFirstLaunch(_ defaults: UserDefaults = .standard) -> Bool {
        let keys = ["setupSeen", "mainPage", "windowFrame.main", "windowFrame.settings", "settingsPane",
                    "nativeLanguage", "rightOptionDictation", "dictationOptions", "translationEngine", "textTranslationEngine"]
        return !keys.contains { defaults.object(forKey: $0) != nil }
    }

    @Local private var speechStatus = ModelAvailability.checking
    @Local private var speechError = ""
    @Local private var trial = ""
    @Local private var translationSource: SpeechLanguage?
    @Local private var translationStatus = AssetStatus.checking
    @Local private var refresh = 0

    private var pair: LanguagePair {
        let target = ui.text.target
        let source = translationSource.flatMap { $0 == target ? nil : $0 } ?? ui.text.pair.source
        return .init(source: source == target ? target.alternative() : source, target: target)
    }

    private var microphonePair: LanguagePair {
        .init(source: dictation.language, target: dictation.language.alternative())
    }

    private var inUse: Bool { dictation.busy || listening.running || listening.preparing || dub.active }
    private var readyToDictate: Bool {
        dictation.enabled && dictation.microphoneAllowed && dictation.accessibilityAllowed && speechStatus == .ready
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "fathertongue").font(.title.bold())
                    Text(ui.t("音声入力と翻訳はこのMacで処理します。")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }.padding(.horizontal, 20).padding(.top, 14)
            Form {
                Section {
                    ui.nativePicker.disabled(inUse || ui.downloading)
                }
                Section(ui.t("音声入力")) {
                    if !dictation.enabled {
                        Toggle(ui.t("音声入力を有効にする"), isOn: $dictation.enabled)
                    }
                    ui.permissionRow("マイク", allowed: dictation.microphoneAllowed, action: dictation.setupMicrophone)
                    ui.permissionRow("アクセシビリティ", allowed: dictation.accessibilityAllowed, action: dictation.setupAccessibility)
                    if let error = dictation.settingsError { Text(ui.t(error)).foregroundStyle(.orange) }
                    LabeledContent(ui.t("音声認識") + " · " + dictation.languageLabel) {
                        speechControl
                    }
                    if !speechError.isEmpty { Text(ui.t(speechError)).font(.caption).foregroundStyle(.orange) }
                    if readyToDictate {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField(ui.t("ここで音声入力を試す"), text: $trial)
                                .textFieldStyle(.roundedBorder).accessibilityIdentifier("setup.trial")
                            Text(ui.t(dictation.key.label) + " · " + ui.t("長押しで話し、離すと入力します。短押しなら、もう一度押すまで録音します。Escで取り消せます。"))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    } else if !dictation.accessibilityAllowed {
                        Text(ui.t("ほかのアプリに文字を入力するには、システム設定の「アクセシビリティ」でfathertongueをオンにしてください。"))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section(ui.t("テキスト翻訳")) {
                    Picker(ui.t("翻訳元"), selection: Binding(get: { pair.source }, set: { translationSource = $0 })) {
                        ForEach(ui.languages.filter { $0 != pair.target }) { Text(ui.languageName($0)).tag($0) }
                    }
                    LabeledContent(ui.t("翻訳先") + " · " + ui.languageName(pair.target)) {
                        translationControl
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button(ui.t("モデルカタログ…")) { finish(.models) }
                Spacer()
                Button(ui.t("閉じる")) { finish(nil) }.keyboardShortcut(.cancelAction)
                Button(ui.t("テキスト翻訳を開く")) {
                    if let translationSource, translationSource != pair.target, ui.text.input.isEmpty {
                        ui.text.source = translationSource
                    }
                    finish(.text)
                }.keyboardShortcut(.defaultAction)
            }.padding(16)
        }
        .environment(\.layoutDirection, ui.interfaceLanguage.direction)
        .environment(\.locale, ui.interfaceLanguage.locale)
        .onAppear { dictation.refreshPermissions() }
        .onChange(of: dictation.language) { speechError = ""; speechStatus = .checking }
        .onChange(of: pair) { translationStatus = .checking }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            dictation.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
        .task(id: [dictation.language.rawValue, dictation.recognition?.rawValue ?? "haas",
                   String(ui.downloading), String(refresh)]) {
            let status = await dictation.recognition?.availability(for: microphonePair)
            guard !Task.isCancelled else { return }
            speechStatus = status ?? (JapaneseDictation.installed ? .ready : .missing)
        }
        .task(id: [pair.source.rawValue, pair.target.rawValue, ui.text.engine.rawValue, String(ui.downloading), String(refresh)]) {
            let status = await OnDeviceTranslation(pair: pair, engine: ui.text.engine, scope: .text).availability()
            guard !Task.isCancelled else { return }
            switch status {
            case .installed: translationStatus = .ready
            case .supported: translationStatus = .missing
            default: translationStatus = .unsupported
            }
        }
    }

    @ViewBuilder private var speechControl: some View {
        if ui.downloadingModel == .recognition(.apple, source: dictation.language) {
            ProgressView(ui.t("ダウンロード中…")).controlSize(.small)
        } else if speechStatus == .ready {
            Label(dictation.modelName, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        } else if speechStatus == .checking {
            ProgressView().controlSize(.small)
        } else if dictation.recognition == .apple && speechStatus == .missing {
            Button(ui.t(speechError.isEmpty ? "ダウンロード…" : "再試行")) {
                let language = microphonePair
                ui.downloadingModel = .recognition(.apple, source: language.source)
                speechError = ""
                Task {
                    defer { ui.downloadingModel = nil }
                    do { try await RecognitionModel.apple.download(for: language) }
                    catch { speechError = AudioFailure.displayKey(error, fallback: "音声認識データをダウンロードできませんでした。もう一度お試しください。") }
                }
            }.disabled(ui.downloading || dictation.busy)
        } else {
            catalog(.recognition, status: speechStatus.rawValue)
        }
    }

    @ViewBuilder private var translationControl: some View {
        switch translationStatus {
        case .checking: ProgressView().controlSize(.small)
        case .ready: Label(ui.t(ui.text.engine == .laya ? "内容に応じて自動選択" : ui.text.engine.title), systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        case .missing where ui.text.engine == .apple:
            TranslationDownload(ui: ui, pair: pair) { refresh += 1 }.id(pair)
        case .missing, .unsupported: catalog(.translation, status: translationStatus.rawValue)
        }
    }

    private func catalog(_ category: CatalogSection, status: String) -> some View {
        HStack {
            Text(ui.t(status)).foregroundStyle(.secondary)
            Button(ui.t("モデルを管理…")) {
                ui.catalogOrigin = category == .recognition ? .dictation : .text
                ui.catalogSection = category
                finish(.models)
            }
        }
    }
}
