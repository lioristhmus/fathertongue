import AppKit
import FatherTongueCore
import Observation
import SwiftUI

/// Shared across history, dictionary rows and the text translator.
struct InlineAction: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
        .help(title)
    }
}

struct CopyTextButton: View {
    let text: String
    let title: String
    let confirmation: String
    // Use the property wrapper on command-line SDKs without the State macro plug-in.
    private typealias CopyState = SwiftUI.State<UUID?>
    @CopyState private var copied: UUID? = nil

    var body: some View {
        InlineAction(title: copied == nil ? title : confirmation, symbol: copied == nil ? "doc.on.doc" : "checkmark") {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(text, forType: .string) { copied = UUID() }
        }
        .onChange(of: text) { copied = nil }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            copied = nil
        }
    }
}

/// Each pane owns its own request, timing, errors and translation worker.
@MainActor @Observable
final class TextResult {
    var cloud: PlanModel?
    private(set) var output = ""
    private(set) var routes: [String: TranslationEngine] = [:]
    private(set) var message = ""
    private(set) var missingLanguages: LanguagePair?
    private(set) var busy = false
    private(set) var seconds: Double?
    private(set) var revision = 0
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var session: OnDeviceTranslation?

    func clear(keeping engine: TranslationEngine? = nil) {
        revision += 1
        idle?.cancel()
        job?.cancel()
        job = nil
        if busy || engine != .laya {
            session?.stop()
            session = nil
        }
        busy = false
        output = ""
        routes = [:]
        seconds = nil
        message = ""
        missingLanguages = nil
    }

    // Cloud requests require an explicit action for this exact input. A paste,
    // service invocation, language change or keystroke only clears the old result.
    func send(_ document: TextTranslator) {
        clear()
        guard let model = cloud, document.input.contains(where: { !$0.isWhitespace }) else { return }
        let service = ExternalServices.shared
        guard let generation = service.generation, service.available.contains(model) else {
            message = service.unavailableKey
            return
        }
        guard let pair = document.detectPair() else {
            message = "言語を判別できません。原文の言語を選んでください。"
            return
        }
        guard pair.source != pair.target else {
            message = "原文と翻訳先が同じ言語です。翻訳先を変更してください。"
            return
        }
        let input = document.input
        let start = ContinuousClock.now
        busy = true
        job = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.busy = false
                    self.job = nil
                }
            }
            do {
                var translated = false
                for part in TextSegment.split(input) {
                    try Task.checkCancellation()
                    switch part {
                    case .literal(let text): self.output += text
                    case .translate(let text):
                        let result = try await service.generate(text, model: model, generation: generation,
                                                                source: pair.source, target: pair.target)
                        try Task.checkCancellation()
                        self.output += result
                        translated = true
                    }
                }
                let elapsed = start.duration(to: .now).components
                self.seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                if translated { UsageStatistics.shared.text(characters: input.count) }
            } catch {
                guard !Task.isCancelled else { return }
                self.output = ""
                self.message = AudioFailure.displayKey(error, fallback: "ChatGPTに接続できませんでした。通信環境を確認してもう一度お試しください。")
            }
        }
    }

    func start(_ document: TextTranslator, engine: TranslationEngine, debounce: Bool = false) {
        let input = document.input
        let hasText = input.contains { !$0.isWhitespace }
        clear(keeping: hasText && cloud == nil ? engine : nil)
        guard cloud == nil else { return }
        guard hasText else { return }
        busy = true
        job = Task { [weak self, weak document] in
            if debounce {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            guard let self, let document, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.busy = false
                    self.job = nil
                    if engine == .laya, self.session != nil {
                        self.idle = Task { [weak self] in
                            do { try await Task.sleep(for: .seconds(90)) } catch { return }
                            self?.session?.stop()
                            self?.session = nil
                        }
                    } else {
                        self.session?.stop()
                        self.session = nil
                    }
                }
            }
            guard let pair = document.detectPair() else {
                self.message = "言語を判別できません。原文の言語を選んでください。"
                return
            }
            guard pair.source != pair.target else {
                self.message = "原文と翻訳先が同じ言語です。翻訳先を変更してください。"
                return
            }
            let start = ContinuousClock.now
            if self.session?.pair != pair || self.session?.engine != engine {
                self.session?.stop()
                self.session = nil
            }
            let translator = self.session ?? OnDeviceTranslation(pair: pair, engine: engine)
            translator.refreshAvailability()
            self.session = translator
            do {
                try await translator.requireReady()
                try Task.checkCancellation()
                var translated = false
                for part in TextSegment.split(input) {
                    try Task.checkCancellation()
                    switch part {
                    case .literal(let text): self.output += text
                    case .translate(let text):
                        let result = try await translator.translate(text, document: true)
                        try Task.checkCancellation()
                        translated = translated || !result.isEmpty
                        if let selected = translator.selectedEngine {
                            self.routes[translator.lastTier?.label ?? "分類できませんでした"] = selected
                        }
                        self.output += result.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                let elapsed = start.duration(to: .now).components
                self.seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                if translated { UsageStatistics.shared.text(characters: input.count) }
            } catch {
                guard !Task.isCancelled else { return }
                self.output = ""
                self.routes = [:]
                self.message = AudioFailure.displayKey(error, fallback: "翻訳できませんでした。")
                if engine == .apple, await translator.availability() == .supported, !Task.isCancelled {
                    self.missingLanguages = pair
                }
            }
        }
    }
}

enum TextSide { case source, top, bottom }

@MainActor @Observable
final class TextTranslator {
    let top = TextResult()
    let bottom = TextResult()
    let speaker = TextSpeechPlayer()
    private(set) var reading: TextSide?
    private(set) var detected: SpeechLanguage?
    private(set) var temporary: TranslationEngine?
    var busy: Bool { top.busy || bottom.busy }
    var input = "" { didSet { if input != oldValue { refresh(debounce: true) } } }
    var source: SpeechLanguage? { didSet { if source != oldValue { refresh() } } }
    var defaultTarget = SpeechLanguage.nativeLanguage {
        didSet { if targetOverride == nil && oldValue != defaultTarget { refresh() } }
    }
    var targetOverride = UserDefaults.standard.string(forKey: "textTarget").flatMap(SpeechLanguage.init(rawValue:)) {
        didSet {
            UserDefaults.standard.set(targetOverride?.rawValue, forKey: "textTarget")
            if target != (oldValue ?? defaultTarget) { refresh() }
        }
    }
    var target: SpeechLanguage {
        get { targetOverride ?? defaultTarget }
        set { targetOverride = newValue }
    }
    var engine = TranslationScope.text.engine() {
        didSet {
            if engine != oldValue {
                TranslationScope.text.save(engine)
                updateDefaults()
            }
        }
    }
    var comparing = UserDefaults.standard.bool(forKey: "textCompare") {
        didSet {
            guard comparing != oldValue else { return }
            UserDefaults.standard.set(comparing, forKey: "textCompare")
            let was = (oldValue ? upper : temporary) ?? engine
            // Preserve an explicit upper comparison without resending it.
            bottom.cloud = nil
            if comparing {
                // A model can have been removed while comparison was switched off.
                upper = Self.savedModel("textCompareUpper")
                lower = Self.savedModel("textCompareLower")
                if upper == nil, let temporary {
                    upper = temporary
                    UserDefaults.standard.set(temporary.rawValue, forKey: "textCompareUpper")
                }
                temporary = nil
            }
            if top.cloud == nil && was != effectiveEngine { retry(.top) }
            if comparing { retry(.bottom) }
            else {
                if reading == .bottom { stopReading() }
                bottom.clear()
            }
        }
    }
    private static func savedModel(_ key: String) -> TranslationEngine? {
        guard let model = TranslationEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? ""),
              model != .laya, model.runtimeInstalled else { return nil }
        return model
    }
    private(set) var upper = savedModel("textCompareUpper")
    private(set) var lower = savedModel("textCompareLower")
    var effectiveEngine: TranslationEngine { (comparing ? upper : temporary) ?? engine }
    var secondEngine: TranslationEngine {
        if let lower { return lower }
        return [.plamo08, .apple, .plamo2, .translateGemma, .plamo8, .translateGemma12]
            .first { $0 != effectiveEngine && $0.runtimeInstalled } ?? .apple
    }
    private var preferredVoice = SpeechVoiceEngine(rawValue: UserDefaults.standard.string(forKey: "textSpeechEngine") ?? "") ?? .system {
        didSet { stopReading(); UserDefaults.standard.set(preferredVoice.rawValue, forKey: "textSpeechEngine") }
    }
    var voice: SpeechVoiceEngine {
        get { preferredVoice.available(for: target) }
        set { preferredVoice = newValue }
    }
    private var voices = UserDefaults.standard.dictionary(forKey: "textSpeechVoices") as? [String: String] ?? [:] {
        didSet { stopReading(); UserDefaults.standard.set(voices, forKey: "textSpeechVoices") }
    }
    var voiceID: String? {
        get { voices["system." + target.rawValue] }
        set { voices["system." + target.rawValue] = newValue }
    }
    var supertonicVoice: SupertonicVoice {
        get { SupertonicVoice(rawValue: voices["supertonic." + target.rawValue] ?? "") ?? .defaultVoice }
        set { voices["supertonic." + target.rawValue] = newValue.rawValue }
    }

    var pair: LanguagePair {
        LanguagePair(source: source ?? detected ?? target.alternative(), target: target)
    }

    func detectPair() -> LanguagePair? {
        if source == nil && detected == nil { detected = SpeechLanguage.detect(in: String(input.prefix(2500))) }
        return source != nil || detected != nil ? pair : nil
    }

    func receive(_ text: String) {
        source = nil
        if input == text { refresh() } else { input = text }
    }

    func swap() {
        let previous = pair
        let translated = top.output
        source = previous.target
        target = previous.source
        input = translated
    }

    func close() {
        top.cloud = nil
        bottom.cloud = nil
        input = ""
        source = nil
        stopReading()
        top.clear()
        bottom.clear()
    }

    func updateDefaults() {
        temporary = nil
        if !comparing || upper == nil { top.cloud = nil; retry(.top) }
    }

    private func refresh(debounce: Bool = false) {
        stopReading()
        detected = nil
        temporary = nil
        top.start(self, engine: effectiveEngine, debounce: debounce)
        if comparing { startBottom(debounce: debounce) }
    }

    func selectCloud(_ model: PlanModel, side: TextSide) {
        guard side == .top || comparing else { return }
        let result = side == .top ? top : bottom
        result.cloud = model
        retry(side)
    }

    func resetCloud() {
        if top.cloud != nil { top.cloud = nil; retry(.top) }
        if bottom.cloud != nil { bottom.cloud = nil; if comparing { retry(.bottom) } }
    }

    func select(_ model: TranslationEngine?, side: TextSide) {
        (side == .top ? top : bottom).cloud = nil
        if side == .bottom {
            guard let model, comparing else { return }
            lower = model
            UserDefaults.standard.set(model.rawValue, forKey: "textCompareLower")
        } else if comparing {
            upper = model
            UserDefaults.standard.set(model?.rawValue, forKey: "textCompareUpper")
        } else { temporary = model }
        retry(side)
    }

    func retry(_ side: TextSide) {
        if side == reading { stopReading() }
        let result = side == .top ? top : bottom
        if result.cloud != nil { result.send(self) }
        else if side == .top { top.start(self, engine: effectiveEngine) }
        else if comparing { startBottom() }
    }

    private func startBottom(debounce: Bool = false) {
        if lower == nil {
            lower = secondEngine
            UserDefaults.standard.set(lower?.rawValue, forKey: "textCompareLower")
        }
        bottom.start(self, engine: secondEngine, debounce: debounce)
    }

    func stopReading() {
        speaker.stop()
        reading = nil
    }

    func read(_ side: TextSide, ui: PanelSettings) {
        let stop = reading == side && speaker.active
        stopReading()
        guard !stop else { return }
        ui.preview.stop()
        let text = side == .source ? input : (side == .top ? top.output : bottom.output)
        guard !text.isEmpty else { return }
        let language = side == .source ? pair.source : target
        reading = side
        let key = language.rawValue
        let style = SupertonicVoice(rawValue: voices["supertonic." + key] ?? "") ?? supertonicVoice
        speaker.play(text, language: language, voiceID: voices["system." + key],
                     supertonic: preferredVoice.available(for: language) == .supertonic ? style : nil,
                     device: ui.selectedOutput, volume: Float(ui.volume))
    }
}

struct TextTranslationPanel: View {
    @ObservedObject var ui: PanelSettings
    @Bindable var model: TextTranslator
    let openSettings: () -> Void
    @FocusState private var editing: Bool

    private var compareButton: some View {
        Toggle(isOn: $model.comparing) {
            Label(ui.t("モデルを比較"), systemImage: "rectangle.split.1x2")
        }.toggleStyle(.button).accessibilityIdentifier("text.compare")
    }

    private var settingsButton: some View {
        Button(ui.t("テキスト翻訳の設定…"), systemImage: "gearshape", action: openSettings)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker(ui.t("翻訳元"), selection: $model.source) {
                    let detected = model.detected.map { " · " + ui.languageName($0) } ?? ""
                    Text(ui.t("自動判定") + detected).tag(nil as SpeechLanguage?)
                    Divider()
                    ForEach(ui.languages) { Text(ui.languageName($0)).tag($0 as SpeechLanguage?) }
                }
                .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                Button(ui.t("言語を入れ替える"), systemImage: "arrow.left.arrow.right") { model.swap() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help(ui.t("言語を入れ替える"))
                    .disabled(model.top.busy || model.top.output.isEmpty)
                HStack {
                    ui.targetPicker("翻訳先", selection: $model.targetOverride).labelsHidden()
                    Spacer()
                    ViewThatFits(in: .horizontal) {
                        compareButton.fixedSize()
                        compareButton.labelStyle(.iconOnly)
                    }
                    .help(ui.t("モデルを比較"))
                }.frame(maxWidth: .infinity)
            }
            .pickerStyle(.menu).padding(.horizontal, 18).padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                sourcePanel
                Divider()
                VStack(spacing: 0) {
                    resultPanel(model.top, side: .top)
                    if model.comparing {
                        Divider()
                        resultPanel(model.bottom, side: .bottom)
                    }
                }.frame(maxWidth: .infinity).background(.quaternary.opacity(0.25))
            }.background(Color(nsColor: .textBackgroundColor))
            Divider()
            if !model.speaker.message.isEmpty {
                Text(ui.t(model.speaker.message)).foregroundStyle(.orange).font(.callout)
                    .padding(.horizontal, 16).padding(.top, 6)
            }
            HStack(spacing: 10) {
                Picker(ui.t("読み上げエンジン"), selection: $model.voice) {
                    ForEach(SpeechVoiceEngine.allCases) { voice in
                        Text(ui.t(voice.title) + (voice == .supertonic ? " · " + ui.t("AI合成音声") : "")).tag(voice)
                            .disabled(voice == .supertonic && (!SupertonicVoice.isInstalled || !SupertonicVoice.supports(model.target)))
                    }
                }.frame(maxWidth: 280, alignment: .leading)
                if model.voice == .supertonic {
                    Picker(ui.t("読み上げの声"), selection: $model.supertonicVoice) {
                        ForEach(SupertonicVoice.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                Spacer()
                ViewThatFits(in: .horizontal) {
                    settingsButton.fixedSize()
                    settingsButton.labelStyle(.iconOnly)
                }
                .help(ui.t("テキスト翻訳の設定…"))
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onAppear { editing = true }
        .onChange(of: ui.services.generation) { model.resetCloud() }
        .environment(\.layoutDirection, ui.interfaceLanguage.direction)
    }

    // Use the selected language, including when the user compares two engines.
    // Supplying the example goes through the same detection and translation path as typing.
    private func showExample() {
        guard model.input.isEmpty else { return }
        let language = model.source ?? (model.target == .en ? model.target.alternative() : .en)
        model.input = InterfaceLanguage.language(language).text("街が目を覚ます前に、どんな音が聞こえるでしょうか。")
        editing = true
    }

    private var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.input)
                    .accessibilityIdentifier("text.source")
                    .lineSpacing(5)
                    .focused($editing)
                    .accessibilityLabel(ui.t("原文"))
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                if model.input.isEmpty {
                    Text(ui.t("テキストを入力またはペースト"))
                        .padding(.leading, 5).foregroundStyle(.tertiary).allowsHitTesting(false)
                }
            }.font(.system(size: 17))
            HStack {
                readButton(.source).disabled((model.source ?? model.detected) == nil || model.input.isEmpty)
                Text(ui.t("{count}文字", ["count": model.input.count.formatted(.number.locale(ui.interfaceLanguage.locale))]))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                InlineAction(title: ui.t("クリア"), symbol: "xmark.circle") {
                    model.input = ""
                    editing = true
                }.disabled(model.input.isEmpty)
            }.buttonStyle(.borderless)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func engineMenu(_ side: TextSide) -> some View {
        let selected = side == .top ? model.effectiveEngine : model.secondEngine
        let override = model.comparing ? model.upper : model.temporary
        let cloud = (side == .top ? model.top : model.bottom).cloud
        let title = cloud?.title ?? ui.t(selected == .laya ? "内容に応じて自動選択" : selected.title)
        return Menu {
            if side == .top {
                Button(ui.t("設定に戻す")) { model.select(nil, side: .top) }.disabled(override == nil && cloud == nil)
                Divider()
            }
            Section(ui.t("Mac内で翻訳")) {
                ForEach(TranslationEngine.allCases.filter { $0 != .laya && $0.runtimeInstalled }) { engine in
                    Button {
                        model.select(engine, side: side)
                    } label: {
                        if cloud == nil && selected == engine { Label(ui.t(engine.title), systemImage: "checkmark") }
                        else { Text(ui.t(engine.title)) }
                    }
                }
            }
            Section(ui.t("ChatGPT · 原文をOpenAIに送信")) {
                ForEach(ui.services.available) { item in
                    Button {
                        model.selectCloud(item, side: side)
                    } label: {
                        if item == cloud { Label(item.display_name, systemImage: "checkmark") }
                        else { Text(item.display_name) }
                    }
                }
                Button(ui.t("外部サービス…")) { ui.openSettings?(.services) }
            }
        } label: {
            Text((cloud == nil && !model.comparing && override != nil ? ui.t("今回のみ") + " · " : "") + title).lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 270, alignment: .leading)
        .accessibilityIdentifier(side == .top ? "text.upper" : "text.lower")
        .accessibilityLabel(ui.t(model.comparing ? (side == .top ? "上段の翻訳モデル" : "下段の翻訳モデル") : "翻訳モデル"))
        .accessibilityValue(title)
        .help(ui.t(model.comparing ? "比較用のモデルを選びます。通常の翻訳設定は変わりません。" : "この文章だけ別のモデルで再翻訳します。"))
    }

    private func resultPanel(_ result: TextResult, side: TextSide) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                engineMenu(side)
                Spacer()
                if result.cloud != nil {
                    Link(destination: ExternalServices.usage) { Image(systemName: "chart.bar") }
                        .accessibilityLabel(ui.t("ChatGPTの利用枠を確認"))
                        .help(ui.t("ChatGPTの利用枠を確認"))
                }
                if !result.busy && !model.input.isEmpty && (result.cloud == nil || !result.output.isEmpty || !result.message.isEmpty) {
                    Button(ui.t("再翻訳"), systemImage: "arrow.clockwise") { model.retry(side) }
                        .buttonStyle(.borderless).labelStyle(.iconOnly).help(ui.t("再翻訳"))
                }
            }
            if result.cloud != nil {
                Text(ui.t("ChatGPTプランを使用 · 原文をOpenAIに送信"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                if result.busy && result.output.isEmpty {
                    Color.clear
                } else if result.message.isEmpty {
                    Text(result.output)
                        .font(.system(size: 17)).lineSpacing(5)
                        .foregroundStyle(result.output.isEmpty ? .tertiary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ui.t(result.message)).foregroundStyle(.orange)
                        if let pair = result.missingLanguages {
                            TranslationDownload(ui: ui, pair: pair) {
                                if result.cloud == nil { model.retry(side) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .id(result.revision)
            .overlay(alignment: .center) {
                if model.input.isEmpty {
                    VStack(spacing: 12) {
                        Text(ui.t("訳文")).foregroundStyle(.secondary)
                        if side == .top {
                            Button(ui.t("例文を表示"), action: showExample)
                                .buttonStyle(.link).accessibilityIdentifier("text.example")
                        }
                    }
                } else if result.cloud != nil && !result.busy && result.output.isEmpty && result.message.isEmpty {
                    Button(ui.t("ChatGPTで翻訳")) { model.retry(side) }
                        .disabled(!model.input.contains(where: { !$0.isWhitespace }))
                } else if result.busy {
                    ProgressView()
                        .controlSize(.large)
                        .padding(10)
                        .background {
                            if !result.output.isEmpty { Circle().fill(.regularMaterial) }
                        }
                        .allowsHitTesting(false)
                        .accessibilityLabel(ui.t("翻訳中"))
                }
            }
            if !result.routes.isEmpty {
                let detail = result.routes.keys.sorted().compactMap { tier in
                    result.routes[tier].map { ui.t(tier) + " → " + ui.t($0.title) }
                }.joined(separator: "  ·  ")
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(detail)
            }
            HStack(spacing: 12) {
                if let seconds = result.seconds {
                    Label(ui.t("{seconds} 秒", ["seconds": ui.number(seconds, places: seconds < 0.1 ? 3 : 2)]),
                          systemImage: "clock")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .help(ui.t("モデルの準備から翻訳完了までの時間です。"))
                }
                Spacer()
                readButton(side)
                CopyTextButton(text: result.output, title: ui.t("訳文をコピー"), confirmation: ui.t("コピーしました"))
            }.buttonStyle(.borderless).disabled(result.output.isEmpty || result.busy)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func readButton(_ side: TextSide) -> some View {
        let active = model.reading == side && model.speaker.active
        let title = ui.t(active ? "読み上げを停止" : (side == .source ? "原文を読み上げる" : "訳文を読み上げる"))
        return InlineAction(title: title, symbol: active ? "stop.fill" : "speaker.wave.2") {
            model.read(side, ui: ui)
        }
    }
}
