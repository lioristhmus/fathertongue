import AppKit
import Combine
import FatherTongueCore
import SwiftUI

typealias WorkspaceState<Value> = SwiftUI.State<Value>

enum AppAppearance: String, CaseIterable {
    case system = "システム設定に従う", light = "ライト", dark = "ダーク"

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

struct WorkspaceHelp: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    let close: () -> Void

    private var pane: SettingsPane {
        switch ui.mainPage {
        case .audio: .playback
        case .text: .text
        case .history, .dictionary, .snippets, .dictation: .dictation
        case .videos, .bookmarks: .youtube
        default: .general
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ui.t(ui.mainPage.title)).font(.title3.bold())
            Group {
                switch ui.mainPage {
                case .text:
                    Text(ui.t("原文を入力するか、ほかのアプリで文章を選んで右クリックし、「サービス」から「fathertongueで翻訳」を選びます。"))
                    Label(ui.t("モデルを比較"), systemImage: "rectangle.split.1x2")
                    Text(ui.t("上段の翻訳モデル") + " · " + ui.t("下段の翻訳モデル")).foregroundStyle(.secondary)
                case .audio:
                    Text(ui.t("音を再生しているアプリと言語を選び、「音声翻訳を開始」を押します。"))
                    Text(ui.t(TranslationInput.youtube.explanation))
                case .dictation:
                    Text(ui.t(dictation.key.label))
                    Text(ui.t("長押しで話し、離すと入力します。短押しなら、もう一度押すまで録音します。Escで取り消せます。"))
                case .history:
                    Text(ui.t("音声入力の履歴をこのMacに保存"))
                    Text(ui.t("アプリを終了するまで、直前の文章をメニューバーからコピー・再挿入できます。"))
                case .videos, .bookmarks:
                    Text(ui.t("履歴と対訳の保存は、再生前に拡張機能で選択します。"))
                    Text(ui.t("「視聴履歴」で発言の横の星をクリックすると、ここに表示されます。"))
                case .snippets:
                    Text(ui.t("合図だけを話すと、登録した文章をそのまま入力します。"))
                case .dictionary:
                    Text(ui.t("「文章整形」で「音声入力辞書を使う」をオンにしてください。"))
                case .models:
                    Text(ui.t("モデルカタログで利用条件とダウンロード状況を確認してください。"))
                case .statistics:
                    Text(ui.t("集計設定") + " → " + ui.t("利用統計を記録"))
                }
            }.lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(ui.t("設定…")) {
                    let section = pane
                    if section == .dictation { dictation.page = ui.mainPage == .dictionary ? .writing : .basic }
                    close()
                    ui.openSettings?(section)
                }.buttonStyle(.link)
                Spacer()
                Button(ui.t("閉じる"), action: close).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 365)
    }
}

struct ListeningPanel: View {
    let listening: ListeningController
    let dub: YouTubeDub
    @ObservedObject var ui: PanelSettings
    let showCaptions: () -> Void
    @AppStorage("liveTranscriptDisplay") private var display = VideoNoteDisplay.both
    @WorkspaceState private var showBrowserHelp = false
    private var busy: Bool { listening.running || listening.preparing }
    private var active: Bool { busy || dub.active }
    private var captionsOnly: Bool { !dub.active && ui.subtitlesOnly }
    private var transcript: LiveTranscript { dub.active ? dub.transcript : listening.transcript }
    private var voice: SpeechVoiceEngine { dub.active ? ui.youtubeVoice : ui.listeningVoice }
    private var speaker: SupertonicVoice { dub.active ? ui.youtubeSupertonicVoice : ui.listeningSupertonicVoice }
    private var target: SpeechLanguage { dub.active ? ui.youtubeTargetLanguage : ui.pair.target }
    private var service: String {
        switch dub.liveService {
        case "youtube": "YouTube"
        case "x": "X"
        default: ui.t("動画ファイル")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                inputs
                status
                messages
            }.padding(.top, 16).padding(.bottom, 17)
            Divider()
            if active {
                live
            } else {
                placeholder
            }
            HStack {
                if !captionsOnly { previewButton }
                Spacer()
                Button(ui.t(ui.captionsVisible ? "字幕を隠す" : "字幕を表示"),
                       systemImage: "pip", action: showCaptions)
                    .accessibilityIdentifier("audio.captions")
            }.padding(.vertical, 15)
            Divider()
            mix.padding(.vertical, 16)
        }
        .padding(.horizontal, 28)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .onAppear { ui.reloadAudioDevices() }
        .onDisappear { ui.preview.stop() }
        .onChange(of: ui.pair.target) { _, _ in ui.preview.stop(); ui.reloadVoices() }
        .onChange(of: dub.active) { _, _ in ui.preview.stop() }
        .onChange(of: ui.subtitlesOnly) { _, value in if value { ui.preview.stop() } }
    }

    private func field(_ title: String, _ value: String, symbol: String? = nil, id: String,
                       @ViewBuilder content: () -> some View) -> some View {
        let label = HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
            Text(value).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if !active { Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 11).frame(height: 36)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        return VStack(alignment: .leading, spacing: 6) {
            Text(ui.t(title)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if active {
                label.accessibilityIdentifier(id)
            } else {
                Menu(content: content, label: { label })
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .accessibilityLabel(ui.t(title)).accessibilityValue(value)
                    .accessibilityIdentifier(id)
            }
        }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private var inputs: some View {
        let application = ui.applications.first { $0.pid == ui.selectedApp }?.name ?? ui.t("アプリを選択")
        let source = dub.active ? (ui.youtubeSource ?? dub.detectedSource) : ui.pair.source
        return HStack(alignment: .bottom, spacing: 12) {
            field(dub.active ? "入力元" : "翻訳するアプリ", dub.active ? service : application,
                  symbol: dub.active ? "play.rectangle" : "macwindow", id: "audio.app") {
                Button(ui.t("アプリ一覧を更新"), systemImage: "arrow.clockwise") { ui.reloadAudioDevices() }
                Divider()
                Picker(ui.t("翻訳するアプリ"), selection: $ui.selectedApp) {
                    Text(ui.t("アプリを選択")).tag(nil as pid_t?)
                    ForEach(ui.applications) { Text($0.name).tag($0.pid as pid_t?) }
                }.labelsHidden().pickerStyle(.inline)
            }
            field("翻訳元", source.map(ui.languageName) ?? ui.t("自動判定"), id: "audio.source") {
                ui.audioSourcePicker.labelsHidden().pickerStyle(.inline)
            }
            Image(systemName: "arrow.forward").foregroundStyle(.secondary).padding(.bottom, 11)
                .accessibilityHidden(true)
            field("翻訳先", ui.languageName(target), id: "audio.target") {
                ui.audioTargetPicker.labelsHidden().pickerStyle(.inline)
            }
        }
    }

    private var status: some View {
        HStack(spacing: 12) {
            if listening.preparing || (dub.active && !dub.status.isPlaying) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            Label(listening.running ? ui.t("音声翻訳中") : ui.playbackStatus(dub, listening), systemImage: "waveform")
                .fontWeight(.medium).foregroundStyle(active ? Color.accentColor : .secondary)
                .lineLimit(2)
            if listening.running {
                ProgressView(value: Double(listening.inputLevel), total: 1)
                    .frame(minWidth: 25, maxWidth: 88).accessibilityLabel(ui.t("入力レベル"))
                if !captionsOnly {
                    let seconds = ui.t("{seconds} 秒", ["seconds": ui.number(listening.queueSeconds, places: 1)])
                    Text(ui.t("訳音声の待ち時間") + " " + seconds)
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if active {
                Button(ui.t(dub.active ? "吹き替えを停止" : "音声翻訳を停止"), systemImage: "stop.fill") {
                    if dub.active { dub.stop() } else { listening.stop() }
                }.keyboardShortcut(.cancelAction).fixedSize().layoutPriority(1)
                    .accessibilityIdentifier("audio.stop")
            } else {
                Button(ui.t("音声翻訳を開始"), systemImage: "play.fill") { ui.start(listening) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).fixedSize().layoutPriority(1)
                    .disabled(ui.selectedApp == nil || ui.pair.source == ui.pair.target)
                    .accessibilityIdentifier("audio.start")
            }
        }
    }

    @ViewBuilder private var messages: some View {
        if !dub.active && !listening.message.isEmpty {
            HStack {
                Text(ui.t(listening.message)).foregroundStyle(.orange)
                Spacer()
                Button(ui.t("音声翻訳の設定…")) { ui.openSettings?(.playback) }
            }
        }
        if !ui.preview.message.isEmpty && !captionsOnly {
            Text(ui.t(ui.preview.message)).foregroundStyle(.orange)
        }
        if busy && (listening.skippedSpeech > 0 || listening.skippedTranslation > 0) {
            Text(ui.t("省略した区間 · 翻訳 {translation} · 読み上げ {audio}",
                      ["translation": listening.skippedTranslation.formatted(.number.locale(ui.interfaceLanguage.locale)), "audio": listening.skippedSpeech.formatted(.number.locale(ui.interfaceLanguage.locale))]))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var placeholder: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                Text(ui.t("アプリ音声の翻訳")).font(.title2.bold())
                Text(ui.t("音を再生しているアプリと言語を選び、「音声翻訳を開始」を押します。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(ui.t("ブラウザ拡張で字幕を吹き替える"), systemImage: "chevron.forward") { showBrowserHelp = true }
                    .buttonStyle(.link).popover(isPresented: $showBrowserHelp) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(ui.t("字幕の吹き替え")).font(.headline)
                            Text(ui.t(TranslationInput.youtube.explanation))
                            Text(ui.t("履歴と対訳の保存は、再生前に拡張機能で選択します。"))
                            Button(ui.t("設定…")) { showBrowserHelp = false; ui.openSettings?(.youtube) }
                        }.lineSpacing(3).padding(18).frame(width: 320).fixedSize(horizontal: false, vertical: true)
                    }
            }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical)
        }.defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize)
    }

    private var live: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ui.t("文字起こしと翻訳")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 10)
                let modes = Picker(ui.t("文字起こしと翻訳"), selection: $display) {
                    Text(ui.t("対訳")).tag(VideoNoteDisplay.both)
                    Text(ui.t("原文")).tag(VideoNoteDisplay.original)
                    Text(ui.t("訳文")).tag(VideoNoteDisplay.translation)
                }.labelsHidden().accessibilityIdentifier("audio.display")
                ViewThatFits(in: .horizontal) {
                    modes.pickerStyle(.segmented).fixedSize()
                    modes.pickerStyle(.menu).frame(maxWidth: 170)
                }
            }.padding(.top, 15)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(transcript.lines) { line in
                        let current = line.id == transcript.lines.last?.id
                        VStack(alignment: .leading, spacing: 6) {
                            if display != .translation {
                                Text(line.source)
                                    .font(.system(size: display == .original ? 21 : 18, weight: display == .original && current ? .semibold : .regular))
                                    .foregroundStyle(display == .original && current ? .primary : .secondary)
                            }
                            if display != .original && !line.translation.isEmpty {
                                Text(line.translation)
                                    .font(.system(size: 21, weight: current ? .semibold : .regular))
                                    .foregroundStyle(current ? .primary : .secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 20)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(current ? Color.accentColor : Color.secondary.opacity(0.25))
                                .frame(width: 3)
                        }
                    }
                    if !dub.active && display != .translation {
                        let next = [transcript.pending?.source ?? "", listening.draft].filter { !$0.isEmpty }
                        if !next.isEmpty {
                            Text(next.joined(separator: "\n")).font(.system(size: 17)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
                        }
                    }
                }.lineSpacing(4).textSelection(.enabled).padding(.vertical, 14)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .overlay {
                if transcript.lines.isEmpty && (dub.active || display == .translation ||
                    (listening.draft.isEmpty && transcript.pending == nil)) {
                    Text(ui.playbackStatus(dub, listening)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var previewButton: some View {
        Button(ui.t(ui.preview.active ? "試聴を停止" : "訳音声を試聴"),
               systemImage: ui.preview.active ? "stop.fill" : "play.fill") {
            ui.text.stopReading()
            let voiceID = dub.active ? ui.youtubeSystemVoice : ui.selectedVoice
            ui.preview.toggle(language: target, voiceID: voice == .system ? voiceID : nil,
                              supertonic: voice == .supertonic ? speaker : nil,
                              device: ui.selectedOutput, volume: Float(ui.volume))
        }.buttonStyle(.link).disabled(voice == .supertonic && !SupertonicVoice.isInstalled)
        .accessibilityIdentifier("audio.preview")
    }

    private var mix: some View {
        HStack(spacing: 16) {
            volumeControl("原音", value: dub.active ? $ui.youtubeOriginalVolume : $ui.originalVolume,
                          mute: dub.active ? $ui.youtubeMute : $ui.mute)
            Divider().frame(height: 19)
            volumeControl("訳音声", value: $ui.volume)
            Divider().frame(height: 19)
            voiceMenu
        }
    }

    private func volumeControl(_ title: String, value: Binding<Double>, mute: Binding<Bool>? = nil) -> some View {
        let level = Binding<Double>(get: { mute?.wrappedValue == true ? 0 : value.wrappedValue }, set: { next in
            value.wrappedValue = next
            if next > 0 && mute?.wrappedValue == true { mute?.wrappedValue = false }
        })
        let percent = level.wrappedValue.formatted(.percent.precision(.fractionLength(0)).locale(ui.interfaceLanguage.locale))
        return HStack(spacing: 8) {
            let icon = level.wrappedValue > 0 ? "speaker.wave.2" : "speaker.slash"
            if let mute {
                Button(ui.t("原音を完全にミュート"), systemImage: icon) {
                    if value.wrappedValue == 0 { value.wrappedValue = 0.2; mute.wrappedValue = false }
                    else { mute.wrappedValue.toggle() }
                }
                .accessibilityValue(mute.wrappedValue ? "0%" : percent)
                .buttonStyle(.borderless).labelStyle(.iconOnly).help(ui.t("原音を完全にミュート"))
            } else { Image(systemName: icon).accessibilityHidden(true) }
            ViewThatFits(in: .horizontal) {
                Text(ui.t(title)).lineLimit(1).fixedSize()
                EmptyView()
            }
            Slider(value: level, in: 0...1) { Text(ui.t(title)) }
                .labelsHidden().accessibilityValue(percent)
                .accessibilityIdentifier(mute == nil ? "audio.translatedVolume" : "audio.originalVolume")
                .frame(minWidth: 55)
            Text(percent).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
        }
        .disabled(captionsOnly)
    }

    private var voiceMenu: some View {
        let system = dub.active ? ui.youtubeSystemVoice : ui.selectedVoice
        let label = captionsOnly ? ui.t("字幕のみ") : ui.t(voice.title) + (voice == .supertonic ? " · " + speaker.rawValue : "")
        return Menu {
            if !dub.active {
                Toggle(ui.t("字幕のみ"), isOn: $ui.subtitlesOnly).disabled(busy)
                Divider()
            }
            if !active && !captionsOnly {
                Picker(ui.t("読み上げエンジン"), selection: $ui.listeningVoice) {
                    ForEach(SpeechVoiceEngine.allCases) { engine in
                        Text(ui.t(engine.title)).tag(engine)
                            .disabled(engine == .supertonic && (!SupertonicVoice.isInstalled || !SupertonicVoice.supports(target)))
                    }
                }
                if voice == .supertonic {
                    Picker(ui.t("読み上げの声"), selection: $ui.listeningSupertonicVoice) {
                        ForEach(SupertonicVoice.allCases) { Text($0.rawValue).tag($0) }
                    }
                } else {
                    Picker(ui.t("読み上げの声"), selection: $ui.selectedVoice) {
                        Text(ui.t("既定の音声")).tag(nil as String?)
                        ForEach(ui.voices) { Text($0.name).tag($0.id as String?) }
                    }
                }
                Divider()
            }
            Button(ui.t("読み上げの設定…")) { ui.openSettings?(dub.active ? .youtube : .playback) }
        } label: {
            Label(label, systemImage: "headphones").lineLimit(1)
        }.menuStyle(.borderlessButton).frame(maxWidth: 184)
        .help(label + (voice == .system ? " · " + (system.flatMap { id in ui.voices.first { $0.id == id }?.name } ?? ui.t("既定の音声")) : ""))
        .onChange(of: ui.listeningVoice) { _, _ in ui.preview.stop() }
        .onChange(of: ui.selectedVoice) { _, _ in ui.preview.stop() }
        .onChange(of: ui.listeningSupertonicVoice) { _, _ in ui.preview.stop() }
    }
}

private struct TrialField: NSViewRepresentable {
    let trial: DictationTrial
    let label: String
    func makeNSView(context: Context) -> NSScrollView { trial.scroll }
    func updateNSView(_ view: NSScrollView, context: Context) {
        trial.editor.setAccessibilityLabel(label)
    }
}

struct DictationWorkspace: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    let trial: DictationTrial
    @WorkspaceState private var availability = ModelAvailability.checking
    @WorkspaceState private var refresh = 0
    @AppStorage("lastWritingStyle") private var previousStyle = WritingStyle.natural

    private var ready: Bool {
        controller.enabled && controller.microphoneAllowed && controller.accessibilityAllowed && availability == .ready
    }
    private var trialLabel: String {
        if controller.trialRecording { return ui.t("音声入力中") }
        if controller.busy { return ui.t("確定中") }
        return ui.t("入力待ち")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(ui.t("話した言葉をカーソルの位置に入力")).font(.system(size: 21, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(ui.t("メモやチャットの入力欄にカーソルを置き、{key}を押しながら話します。キーを離すと、話した内容が入力されます。",
                              ["key": ui.t(controller.key.compactLabel)]))
                        .lineSpacing(3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                trialCard
                options
            }
            .frame(maxWidth: 735, alignment: .leading).padding(.horizontal, 32).padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { controller.refreshPermissions(); controller.refreshAutomaticModel() }
        .onDisappear { controller.endTrialIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshPermissions()
            refresh += 1
        }
        .task(id: [controller.language.rawValue, controller.recognition?.rawValue ?? "haas", String(ui.downloading), String(refresh)]) {
            availability = .checking
            let result = await controller.recognition?.availability(for: controller.pair)
            guard !Task.isCancelled else { return }
            availability = result ?? (JapaneseDictation.installed ? .ready : .missing)
        }
    }

    private var trialCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                HStack {
                    Label(ui.t("ここで音声入力を試す"), systemImage: "keyboard")
                        .font(.headline).labelStyle(.titleAndIcon)
                    Spacer()
                    if controller.trialRecording {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                    } else if controller.busy { ProgressView().controlSize(.small) }
                    if ready || controller.busy {
                        Text(trialLabel).font(.callout).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                TrialField(trial: trial, label: ui.t("ここで音声入力を試す")).frame(height: 132)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if ready || controller.trialRecording {
                Button(ui.t(controller.trialRecording ? "入力を確定" : "音声入力を試す"),
                       systemImage: controller.trialRecording ? "return" : "mic") {
                    controller.toggleTrial(in: trial.editor)
                }.buttonStyle(.link).disabled(controller.busy && !controller.trialRecording)
                .accessibilityIdentifier("dictation.toggleTrial")
            } else {
                prerequisites
            }
        }
        .padding(20).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var prerequisites: some View {
        if !controller.enabled {
            Toggle(ui.t("音声入力を有効にする"), isOn: $controller.enabled).toggleStyle(.switch)
        } else if !controller.microphoneAllowed || !controller.accessibilityAllowed {
            HStack {
                Label(ui.t("アクセス権"), systemImage: "lock")
                Spacer()
                Button(ui.t(controller.microphoneAllowed ? "アクセシビリティ設定を開く…" : "マイクのアクセスを設定…")) { controller.authorize() }
                settingsButton
            }
            if let message = controller.settingsError { Text(ui.t(message)).foregroundStyle(.orange) }
        } else if availability == .checking {
            ProgressView().controlSize(.small)
        } else {
            HStack {
                Text(controller.modelName + " · " + ui.t(availability.rawValue))
                Spacer()
                Button(ui.t("モデルカタログ…")) {
                    ui.catalogOrigin = .dictation
                    ui.catalogSection = .recognition
                    ui.navigate?(.models)
                }
                settingsButton
            }
        }
    }

    private var settingsButton: some View {
        Button(ui.t("音声入力の設定…"), systemImage: "gearshape") {
            controller.page = .basic
            ui.openSettings?(.dictation)
        }.labelStyle(.iconOnly).help(ui.t("音声入力の設定…"))
    }

    private var preferences: String {
        guard controller.automatic else { return controller.modelName }
        let overrides = ui.languages.compactMap { code -> String? in
            guard let id = controller.priorities[code] else { return nil }
            let title = id == "haas" ? JapaneseDictation.name : RecognitionModel(rawValue: id)?.title
            guard let title else { return nil }
            return ui.languageName(code) + " · " + ui.t(title)
        }
        return ([controller.modelName] + overrides).joined(separator: "  /  ")
    }

    private var writing: Binding<Bool> {
        Binding(get: { controller.options.standard.style != .verbatim }, set: { enabled in
            if enabled {
                controller.options.standard.style = previousStyle == .verbatim ? .natural : previousStyle
            } else {
                previousStyle = controller.options.standard.style
                controller.options.standard.style = .verbatim
            }
        })
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(ui.t("ショートカット"))
                Spacer()
                Picker(ui.t("音声入力キー"), selection: $controller.key) {
                    ForEach(DictationKey.allCases, id: \.self) { key in
                        Text(ui.t(key.compactLabel)).tag(key)
                    }
                }.labelsHidden().fixedSize().accessibilityIdentifier("dictation.shortcut")
                settingsButton
            }.padding(.vertical, 12)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ui.t("入力言語"))
                    Text(preferences).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).help(preferences)
                }
                Spacer()
                Picker(ui.t("入力言語"), selection: $controller.inputLanguage) {
                    Text(ui.t("自動判定")).tag(DictationLanguage.automatic)
                    Text(ui.t("母国語（{language}）", ["language": ui.languageName(ui.nativeLanguage)])).tag(DictationLanguage.native)
                    Divider()
                    ForEach(ui.languages) { Text(ui.languageName($0)).tag(DictationLanguage.fixed($0)) }
                }.labelsHidden().frame(maxWidth: 200).accessibilityIdentifier("dictation.language")
            }.padding(.vertical, 12)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ui.t("文章を整える"))
                    Button((controller.options.standard.usesPlan ? "ChatGPT" : controller.options.standard.editor.title) + "  ›") {
                        controller.page = .writing
                        ui.openSettings?(.dictation)
                    }.buttonStyle(.link).font(.caption).help(ui.t("文章整形"))
                }
                Spacer()
                Toggle(ui.t("文章を整える"), isOn: writing).labelsHidden().toggleStyle(.switch)
                    .accessibilityIdentifier("dictation.polish")
            }.padding(.vertical, 12)
        }
        .disabled(controller.busy).padding(.horizontal, 18)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }
}
