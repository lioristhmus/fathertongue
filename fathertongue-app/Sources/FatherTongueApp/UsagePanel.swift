import FatherTongueCore
import SwiftUI

private typealias Local<Value> = SwiftUI.State<Value>

struct UsagePanel: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    let dub: YouTubeDub
    @Bindable var usage: UsageStatistics
    @AppStorage("usageTypingRate") private var typingRate = 120
    @Local private var period: UsageStatistics.Period = .week
    @Local private var options = false
    @Local private var confirmReset = false
    @Local private var confirmClear = false
    @Local private var clearFailed = false
    @Local private var library: VideoSummary?
    @Local private var bytes: Int64?
    @Local private var refresh = 0
    @Local private var loading = true
    private var locale: Locale { ui.interfaceLanguage.locale }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                periodPicker
                Spacer()
                if !usage.enabled {
                    Image(systemName: "pause.circle").foregroundStyle(.secondary)
                        .accessibilityLabel(ui.t("集計を一時停止中")).help(ui.t("集計を一時停止中"))
                }
                Button(ui.t("統計を更新"), systemImage: "arrow.clockwise") { refresh += 1 }
                    .disabled(loading).help(ui.t("統計を更新")).accessibilityIdentifier("usage.refresh")
                Button(ui.t("集計設定"), systemImage: "slider.horizontal.3") { options.toggle() }
                    .help(ui.t("集計設定")).accessibilityIdentifier("usage.options")
                    .popover(isPresented: $options) { preferences }
            }
            .labelStyle(.iconOnly).padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            ScrollView {
                let totals = usage.totals(period)
                VStack(alignment: .leading, spacing: 20) {
                    if usage.saveFailed {
                        Label(ui.t("統計を読み書きできません"), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    overview(totals)
                    HStack(alignment: .top, spacing: 16) {
                        section("翻訳", "character.bubble") {
                            row("視聴時間", duration(totals[.watchMS]))
                            row("音声翻訳した発話数", number(totals[.audioPhrases]))
                            row("テキスト翻訳回数", number(totals[.textResults]))
                            row("翻訳した文字数", number(totals[.textCharacters]))
                            row("翻訳したページ数", number(totals[.pages]))
                        }
                        section("補正と再利用", "book.closed") {
                            row("補正した箇所", number(totals[.replacements]))
                            row("補正のあった入力の割合", correctionRate(totals))
                            row("スニペットの使用回数", number(totals[.snippets]))
                            row("訳文の再利用", number(totals[.translationHits]))
                            row("音声の再利用", number(totals[.audioHits]))
                        }
                    }
                    models(totals)
                    Divider()
                    inventory
                    Text(ui.t("このMacで日別に集計します。統計に本文・音声・URLは保存しません。"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(20).frame(maxWidth: 940, alignment: .leading)
            }
        }
        .task(id: refresh) {
            loading = true
            async let size = try? dub.cacheBytes()
            let summary = try? await dub.notes.summary()
            let count = await size
            guard !Task.isCancelled else { return }
            library = summary
            bytes = count
            loading = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refresh += 1 }
        .alert(ui.t("旧版の吹き替え音声をすべて削除しますか？"), isPresented: $confirmClear) {
            Button(ui.t("キャンセル"), role: .cancel) {}
            Button(ui.t("削除"), role: .destructive) {
                Task {
                    do { try await dub.clearLegacyCache() }
                    catch { clearFailed = true }
                    refresh += 1
                }
            }
        }
        .alert(ui.t("音声キャッシュを削除できませんでした。"), isPresented: $clearFailed) {
            Button(ui.t("閉じる")) {}
        }
        .alert(ui.t("利用統計を消去しますか？"), isPresented: $confirmReset) {
            Button(ui.t("キャンセル"), role: .cancel) {}
            Button(ui.t("削除"), role: .destructive) { usage.reset() }
        } message: { Text(ui.t("すべての期間の統計を消去します。履歴・辞書・キャッシュは残ります。")) }
    }

    private var periodPicker: some View {
        let picker = Picker(ui.t("集計期間"), selection: $period) {
            Text(ui.t("今日")).tag(UsageStatistics.Period.today)
            Text(ui.t("今週")).tag(UsageStatistics.Period.week)
            Text(ui.t("今月")).tag(UsageStatistics.Period.month)
            Text(ui.t("累計")).tag(UsageStatistics.Period.all)
        }.labelsHidden().accessibilityIdentifier("usage.period")
        return ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented).fixedSize()
            picker.pickerStyle(.menu).frame(maxWidth: 190, alignment: .leading)
        }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(ui.t("利用統計を記録"), isOn: $usage.enabled)
                .accessibilityIdentifier("usage.enabled")
            Text(ui.t("このMacで日別に集計します。統計に本文・音声・URLは保存しません。"))
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Text(ui.t("推定短縮時間")).font(.headline)
            Stepper(value: $typingRate, in: 20...600, step: 10) {
                Text(ui.t("手入力で毎分{rate}文字", ["rate": number(typingRate)]))
            }.accessibilityIdentifier("usage.typingRate")
            Text(ui.t("手入力にかかる時間から録音時間と確定までの待ち時間を引いた目安です。"))
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Button(ui.t("利用統計を消去…"), role: .destructive) {
                options = false
                confirmReset = true
            }.accessibilityIdentifier("usage.reset")
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 300).padding(16)
    }

    private func overview(_ totals: UsageTotals) -> some View {
        let count = totals[.dictations]
        let recording = totals[.recordingMS]
        let average = count == 0 ? nil : Double(totals[.completionMS]) / Double(count) / 1000
        let speed = recording == 0 ? "—" : number(Int((Double(totals[.recognized]) * 60_000 / Double(recording)).rounded()))
        let saved = totals.estimatedSavings(charactersPerMinute: typingRate)
        return section("音声入力", "waveform") {
            HStack(spacing: 14) {
                metric("入力文字数", number(totals[.characters]), "音声入力回数", number(count))
                Divider()
                metric("録音時間", duration(recording), "認識文字数/分", speed)
                Divider()
                metric("推定短縮時間", duration(Int(saved * 1000)), "平均確定時間", latency(average))
                    .help(ui.t("手入力で毎分{rate}文字", ["rate": number(typingRate)]))
            }.padding(.vertical, 4)
        }
    }

    private func metric(_ name: String, _ value: String, _ detail: String, _ figure: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ui.t(name)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 24, weight: .medium, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            ViewThatFits(in: .horizontal) {
                HStack { Text(ui.t(detail)); Text(figure).monospacedDigit() }.fixedSize()
                VStack(alignment: .leading) { Text(ui.t(detail)); Text(figure).monospacedDigit() }
            }.font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func models(_ totals: UsageTotals) -> some View {
        let rows = totals.models.sorted { a, b in
            a.value.count == b.value.count ? a.key < b.key : a.value.count > b.value.count
        }
        section("モデル別", "square.stack.3d.up") {
            if rows.isEmpty {
                Text(ui.t("この期間の記録はありません")).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text(ui.t("モデル名")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(ui.t("使用回数")).gridColumnAlignment(.trailing)
                        Text(ui.t("平均処理時間")).gridColumnAlignment(.trailing)
                    }.font(.callout).foregroundStyle(.secondary)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(rows, id: \.key) { _, item in
                        GridRow {
                            HStack {
                                Text(ui.t(item.name))
                                Text(kind(item.kind)).font(.callout).foregroundStyle(.secondary)
                            }
                            Text(number(item.count)).monospacedDigit()
                            Text(latency(item.average)).monospacedDigit()
                        }.accessibilityElement(children: .combine)
                    }
                }
                Text(ui.t("音声入力は録音停止から認識完了まで、翻訳は処理単位ごとに計測します。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var inventory: some View {
        let records = dictation.options
        let size = bytes?.formatted(.byteCount(style: .file).locale(locale))
        let missing = loading ? "…" : "—"
        return section("現在の保存内容", "internaldrive") {
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 9) {
                    row("保存した動画数", library.map { number($0.videos) } ?? missing)
                    row("視聴済みの区間", library.map { duration($0.watchedMS) } ?? missing)
                    row("翻訳済みの区間", library.map { duration($0.translatedMS) } ?? missing)
                    HStack {
                        row("音声キャッシュ", size ?? missing)
                        if let bytes, bytes > 0 {
                            Button(ui.t("削除…"), systemImage: "trash") { confirmClear = true }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help(ui.t("削除…"))
                        }
                    }
                }
                Divider()
                VStack(spacing: 9) {
                    row("マイ単語帳", number(records.personalTerms?.count ?? 0))
                    row("置換ルール", number(records.words.count))
                    row("学習した単語", number(dictation.learning.items.filter(\.active).count))
                    row("スニペット", number(records.snippets?.count ?? 0))
                }
            }
        }
    }

    private func section(_ title: String, _ icon: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(ui.t(title), systemImage: icon).font(.headline).accessibilityAddTraits(.isHeader)
            GroupBox {
                VStack(alignment: .leading, spacing: 10, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(7)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(ui.t(title)).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(value).monospacedDigit().layoutPriority(1)
        }.accessibilityElement(children: .combine)
    }

    private func kind(_ kind: ModelUsage.Kind) -> String {
        switch kind {
        case .dictation: ui.t("音声入力")
        case .recognition: ui.t("音声認識")
        case .translation: ui.t("翻訳")
        case .classification: ui.t("文章分類")
        case .writing: ui.t("文章整形")
        case .speech: ui.t("読み上げ")
        }
    }

    private func number(_ n: Int) -> String { n.formatted(.number.locale(locale)) }

    private func duration(_ ms: Int) -> String {
        Duration.milliseconds(ms).formatted(.units(allowed: [.hours, .minutes, .seconds],
                                                  width: .abbreviated, maximumUnitCount: 2).locale(locale))
    }

    private func latency(_ seconds: Double?) -> String {
        guard let seconds else { return "—" }
        if seconds < 1 {
            return Duration.milliseconds(Int((seconds * 1000).rounded())).formatted(
                .units(allowed: [.milliseconds], width: .abbreviated).locale(locale))
        }
        return Duration.seconds(seconds).formatted(
            .units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 2)).locale(locale))
    }

    private func correctionRate(_ totals: UsageTotals) -> String {
        let count = totals[.dictations] - totals[.snippets]
        guard count > 0 else { return "—" }
        return (Double(totals[.corrected]) / Double(count)).formatted(.percent.precision(.fractionLength(0...1)).locale(locale))
    }
}
