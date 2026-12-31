import AppKit
import FatherTongueCore
import SwiftUI
import UniformTypeIdentifiers

private typealias Local<Value> = SwiftUI.State<Value>

private extension PanelSettings {
    func scopeName(_ code: String?) -> String {
        code.flatMap(SpeechLanguage.init(rawValue:)).map(languageName) ?? t("すべての言語")
    }
    func scopePicker(_ scope: Binding<String?>) -> some View {
        Picker(t("入力言語"), selection: scope) {
            Text(t("すべての言語")).tag(nil as String?)
            Divider()
            ForEach(languages) { Text(self.languageName($0)).tag($0.rawValue as String?) }
        }.accessibilityIdentifier("library.language")
    }
}

struct LibraryPanel: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    let snippets: Bool
    private enum Sheet: Identifiable {
        case edit(LibraryEntry?)
        case review(LibraryImport)
        case export
        var id: String {
            switch self { case .edit: "edit"; case .review: "review"; case .export: "export" }
        }
    }
    @Local private var sheet: Sheet? = nil
    @Local private var deleting: LibraryEntry? = nil
    @Local private var query = ""
    @Local private var message = ""
    @Local private var importedCount = 0
    @Local private var problem: LibraryError? = nil

    private var kind: LibraryEntry.Kind? {
        if snippets { return .snippet }
        switch controller.dictionaryPage {
        case .personal: return .term
        case .replacements: return .replacement
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !snippets {
                Picker(ui.t("辞書"), selection: $controller.dictionaryPage) {
                    Text(ui.t("マイ単語帳")).tag(DictationController.DictionaryPage.personal)
                    if controller.supportsJapanese {
                        Text(ui.t("IT用語")).tag(DictationController.DictionaryPage.technology)
                    }
                    Text(ui.t("置換ルール")).tag(DictationController.DictionaryPage.replacements)
                    if controller.supportsJapanese {
                        Text(ui.t("学習と候補")).tag(DictationController.DictionaryPage.learning)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
            }
            if !snippets && !controller.options.standard.useDictionary {
                Text(ui.t("「文章整形」で「音声入力辞書を使う」をオンにしてください。")).foregroundStyle(.secondary)
            }
            if let kind {
                collection(kind)
            } else {
                let tools = DictationTools(ui: ui, controller: controller) { _ in }
                if controller.dictionaryPage == .technology { tools.technology }
                else { tools.learningView }
            }
            Divider()
            HStack(spacing: 12) {
                Button(ui.t("読み込む…"), systemImage: "square.and.arrow.down", action: openFile)
                    .accessibilityIdentifier("library.import")
                Button(ui.t("書き出す…"), systemImage: "square.and.arrow.up") { sheet = .export }
                    .accessibilityIdentifier("library.export")
                    .disabled(controller.options.library.isEmpty && !controller.learning.items.contains(where: \.active))
                Spacer()
                if !message.isEmpty {
                    Label(ui.t(message) + (message == "読み込み完了" ? " · " + importedCount.formatted(.number.locale(ui.interfaceLanguage.locale)) : ""), systemImage: "checkmark").foregroundStyle(.secondary).font(.callout)
                        .lineLimit(2)
                }
            }
        }
        .onChange(of: controller.dictionaryPage) { _, _ in query = ""; controller.termQuery = ""; message = "" }
        .sheet(item: $sheet) { item in
            switch item {
            case .edit(let old):
                if let kind {
                    LibraryEditor(ui: ui, controller: controller, kind: kind, original: old) {
                        query = ""
                        message = ""
                        sheet = nil
                    }
                }
            case .review(let plan):
                LibraryReview(ui: ui, controller: controller, plan: plan) { count in
                    sheet = nil
                    query = ""
                    importedCount = count
                    message = "読み込み完了"
                    let kinds = Set(plan.rows.map { $0.entry.kind })
                    if kinds == [.snippet] { ui.mainPage = .snippets }
                    else if !kinds.contains(.snippet) {
                        controller.dictionaryPage = kinds == [.replacement] ? .replacements : .personal
                        ui.mainPage = .dictionary
                    }
                }
            case .export:
                LibraryExport(ui: ui, controller: controller, snippets: snippets) {
                    message = "書き出し完了"
                    sheet = nil
                }
            }
        }
        .alert(ui.t("この項目を削除しますか？"), isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { entry in
            Button(ui.t("削除"), role: .destructive) {
                save(controller.options.library.filter { $0.id != entry.id })
            }
            Button(ui.t("キャンセル"), role: .cancel) {}
        } message: { entry in Text(verbatim: entry.title + " · " + ui.scopeName(entry.language)) }
        .alert(ui.t(problem?.rawValue ?? "ファイルの形式を確認してください。"), isPresented:
            Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button(ui.t("閉じる")) {} }
    }

    private func collection(_ kind: LibraryEntry.Kind) -> some View {
        let entries = controller.options.library.filter { $0.kind == kind }
        let visible = entries.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) ||
                $0.detail.localizedCaseInsensitiveContains(query) || ui.scopeName($0.language).localizedCaseInsensitiveContains(query)
        }
        return VStack(alignment: .leading, spacing: 12) {
            if snippets {
                Text(ui.t("合図だけを話すと、登録した文章をそのまま入力します。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if kind == .term {
                Text(ui.t(controller.source == .ja ? "正しい表記を追加すると、読みを生成し、文脈に合わせて補正します。" :
                       "正しい表記を登録します。別の読み方があれば追加できます。")).foregroundStyle(.secondary)
            }
            HStack {
                TextField(ui.t("検索"), text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("library.search")
                Text("\(visible.count) / \(entries.count)").monospacedDigit().foregroundStyle(.secondary)
                Button(ui.t("追加"), systemImage: "plus") { sheet = .edit(nil) }
                    .accessibilityIdentifier("library.add")
            }
            List(visible) { entry in
                HStack(spacing: 12) {
                    if snippets {
                        Toggle(ui.t("有効"), isOn: Binding(get: { entry.enabled }, set: { on in
                            var all = controller.options.library
                            guard let index = all.firstIndex(where: { $0.id == entry.id }) else { return }
                            all[index].enabled = on
                            save(all)
                        })).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: entry.title).fontWeight(.medium).lineLimit(1)
                        if !entry.detail.isEmpty {
                            Text(verbatim: entry.detail).foregroundStyle(.secondary).lineLimit(snippets ? 2 : 1)
                        }
                        if kind == .replacement, let rule = controller.options.words.first(where: {
                            $0.heard == entry.trigger && $0.language == entry.language
                        }) {
                            let variants = controller.learning.variants(for: rule.id)
                            if !variants.isEmpty {
                                Text(verbatim: variants.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).opacity(entry.enabled ? 1 : 0.6)
                    Text(ui.scopeName(entry.language)).foregroundStyle(.secondary).font(.callout)
                    if snippets {
                        CopyTextButton(text: entry.text, title: ui.t("コピー"), confirmation: ui.t("コピーしました"))
                    }
                    InlineAction(title: ui.t("編集"), symbol: "pencil") { sheet = .edit(entry) }
                    InlineAction(title: ui.t("削除"), symbol: "trash") { deleting = entry }
                }.padding(.vertical, 4)
            }
            .listStyle(.inset)
            .overlay {
                if visible.isEmpty {
                    ContentUnavailableView(ui.t(query.isEmpty ? (snippets ? "スニペットがありません" : "辞書に単語がありません") : "検索結果がありません"),
                        systemImage: query.isEmpty ? (snippets ? "text.quote" : "book.closed") : "magnifyingglass")
                }
            }
        }
    }

    private func save(_ entries: [LibraryEntry]) {
        do { try controller.saveLibrary(entries); message = "" }
        catch { problem = error as? LibraryError ?? .save }
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .commaSeparatedText, .tabSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = ui.t("読み込む…") + "   JSON · CSV · TSV"
        guard let main = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
        panel.beginSheetModal(for: main) { response in
            guard response == .OK, let url = panel.url else { return }
            message = ""
            do {
                let items = try LibraryFile.read(url, snippets: snippets)
                sheet = .review(try LibraryImport(entries: items, against: controller.options.library))
            } catch { problem = error as? LibraryError ?? .format }
        }
    }
}


private struct LibraryEditor: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    let original: LibraryEntry?
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Local private var entry: LibraryEntry
    @Local private var generating = false
    @Local private var errorKey = ""
    @Local private var task: Task<Void, Never>? = nil

    init(ui: PanelSettings, controller: DictationController, kind: LibraryEntry.Kind,
         original: LibraryEntry?, done: @escaping () -> Void) {
        self.ui = ui
        self.controller = controller
        self.original = original
        self.done = done
        _entry = Local(initialValue: original ?? LibraryEntry(kind: kind, language: controller.language.rawValue))
    }

    private var valid: LibraryEntry? { try? entry.validated() }
    private var duplicate: Bool {
        guard let key = valid?.id, key != original?.id else { return false }
        return controller.options.library.contains { $0.id == key }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(ui.t(entry.kind.title)).font(.headline)
            Form {
                ui.scopePicker($entry.language)
                if entry.kind != .term {
                    TextField(ui.t(entry.kind == .snippet ? "合図" : "認識された言葉"), text: $entry.trigger)
                        .accessibilityIdentifier("library.trigger")
                }
                if entry.kind == .snippet {
                    LabeledContent(ui.t("入力する文章")) {
                        TextEditor(text: $entry.text)
                            .font(.body).frame(height: 124)
                            .scrollContentBackground(.hidden).padding(6)
                            .background(.background, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                            .accessibilityIdentifier("library.body")
                    }
                    Toggle(ui.t("有効"), isOn: $entry.enabled)
                } else {
                    TextField(ui.t("入力する表記"), text: $entry.text)
                        .accessibilityIdentifier("library.text")
                    if entry.kind == .term {
                        TextField(ui.t("読み（任意）"), text: $entry.reading)
                            .accessibilityIdentifier("library.reading")
                    }
                }
            }.textFieldStyle(.roundedBorder).disabled(generating)
            if entry.kind == .snippet {
                Text(ui.t("合図だけを話すと、登録した文章をそのまま入力します。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if duplicate {
                Text(ui.t(LibraryError.duplicate.rawValue)).foregroundStyle(.orange)
            } else if !errorKey.isEmpty {
                Text(ui.t(errorKey)).foregroundStyle(.orange)
            } else if valid == nil && !entry.text.isEmpty && (entry.kind == .term || !entry.trigger.isEmpty) {
                Text(ui.t(LibraryError.entry.rawValue)).foregroundStyle(.orange)
            }
            HStack {
                if generating { ProgressView().controlSize(.small) }
                Spacer()
                Button(ui.t("キャンセル")) { task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui.t(original == nil ? "追加" : "保存"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(generating || valid == nil || duplicate)
                    .accessibilityIdentifier("library.save")
            }
        }
        .padding(22).frame(width: 500)
        .onChange(of: entry.text) { _, _ in
            if original?.text != entry.text && entry.reading == original?.reading { entry.reading = "" }
            errorKey = ""
        }
        .onDisappear { task?.cancel() }
    }

    private func save() {
        guard var row = valid, !duplicate else { return }
        let language = row.language ?? controller.language.rawValue
        let autoRead = row.kind == .term && language == "ja" && row.reading.isEmpty &&
            row.text != original?.text && DictationTerm.valid(row.text) &&
            row.text.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) })
        generating = true
        task = Task { @MainActor in
            defer { generating = false }
            if autoRead && errorKey.isEmpty {
                do { row.reading = try await DictationTerm.pronounce(row.text, editor: controller.options.standard.editor) }
                catch {
                    errorKey = "読みを生成できませんでした。もう一度押すと読みなしで保存します。"
                    return
                }
            }
            guard !Task.isCancelled else { return }
            var items = controller.options.library
            if let original, let index = items.firstIndex(of: original) { items[index] = row }
            else { items.insert(row, at: 0) }
            do { try controller.saveLibrary(items); done() }
            catch { errorKey = ((error as? LibraryError) ?? .save).rawValue }
        }
    }
}


private struct LibraryReview: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    let plan: LibraryImport
    let done: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @Local private var overwrite = false
    @Local private var problem: LibraryError? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ui.t("読み込みの確認")).font(.headline)
            HStack(spacing: 18) {
                Text(ui.t("追加") + " \(plan.additions)")
                Text(ui.t("重複") + " \(plan.unchanged)")
                Text(ui.t("競合") + " \(plan.conflicts)")
            }.foregroundStyle(.secondary).monospacedDigit()
            List(plan.rows.sorted { $0.change == .conflict && $1.change != .conflict }) { row in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(verbatim: row.entry.title).fontWeight(.medium).lineLimit(1)
                        Spacer()
                        Text(ui.t(row.entry.kind.title)).foregroundStyle(.secondary)
                        Text(ui.scopeName(row.entry.language)).foregroundStyle(.secondary)
                        Text(ui.t(row.change == .add ? "追加" : row.change == .same ? "重複" : "競合"))
                    }
                    if row.change == .conflict, let before = row.previous {
                        Text(verbatim: before.kind == .term ? before.text + " " + before.reading : before.text)
                            .lineLimit(2).strikethrough(overwrite).foregroundStyle(.secondary)
                        Image(systemName: "arrow.down").font(.caption).foregroundStyle(.secondary)
                    }
                    if row.change == .conflict && row.entry.kind == .term {
                        Text(verbatim: row.entry.text + " " + row.entry.reading).lineLimit(2)
                    } else if !row.entry.detail.isEmpty {
                        Text(verbatim: row.entry.detail).lineLimit(3).help(row.entry.detail)
                    }
                    if !row.entry.enabled { Text(ui.t("無効")).font(.caption) }
                }.padding(.vertical, 4)
            }.listStyle(.inset).frame(height: 244)
            if plan.conflicts > 0 {
                Toggle(ui.t("競合する項目を上書き"), isOn: $overwrite)
            }
            if let problem { Text(ui.t(problem.rawValue)).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button(ui.t("キャンセル")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui.t("読み込む")) {
                    do {
                        let entries = try plan.merging(into: controller.options.library, overwrite: overwrite)
                        try controller.saveLibrary(entries)
                        done(plan.additions + (overwrite ? plan.conflicts : 0))
                    } catch { problem = error as? LibraryError ?? .save }
                }.keyboardShortcut(.defaultAction)
                    .disabled(plan.additions == 0 && !overwrite)
                    .accessibilityIdentifier("library.commit")
            }
        }.padding(22).frame(width: 580)
    }
}

private struct LibraryExport: View {
    @ObservedObject var ui: PanelSettings
    @ObservedObject var controller: DictationController
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Local private var selected: Set<LibraryEntry.Kind>
    @Local private var learned = false
    @Local private var scope: String? = nil
    @Local private var format = LibraryFile.Format.json
    @Local private var problem: LibraryError? = nil

    init(ui: PanelSettings, controller: DictationController, snippets: Bool, done: @escaping () -> Void) {
        self.ui = ui
        self.controller = controller
        self.done = done
        _selected = Local(initialValue: snippets ? [.snippet] : [.term, .replacement])
    }

    var body: some View {
        let library = controller.options.library
        let rules = controller.options.approvedRules(controller.learning)
        let languages = Set((library + rules).compactMap(\.language))
        let groups = Dictionary(grouping: library.filter { scope == nil || $0.language == scope }, by: \.kind)
        let approved = scope == nil || scope == "ja" ? rules : []
        let items = LibraryEntry.Kind.allCases.filter(selected.contains).flatMap { groups[$0] ?? [] } +
            (learned ? approved : [])
        return VStack(alignment: .leading, spacing: 14) {
            Text(ui.t("書き出す項目")).font(.headline)
            if languages.count > 1 || (!languages.isEmpty && library.contains(where: { $0.language == nil })) {
                Picker(ui.t("入力言語"), selection: $scope) {
                    Text(ui.t("すべての言語")).tag(nil as String?)
                    Divider()
                    ForEach(ui.languages.filter { languages.contains($0.rawValue) }) {
                        Text(ui.languageName($0)).tag($0.rawValue as String?)
                    }
                }.accessibilityIdentifier("library.exportLanguage")
            }
            ForEach(LibraryEntry.Kind.allCases, id: \.self) { kind in
                let count = groups[kind]?.count ?? 0
                Toggle(ui.t(kind.title) + "  (\(count))", isOn: Binding(get: { count > 0 && selected.contains(kind) }, set: { on in
                    if on { selected.insert(kind) } else { selected.remove(kind) }
                })).disabled(count == 0)
            }
            if !approved.isEmpty {
                Toggle(ui.t("学習済みの置換ルール") + "  (\(approved.count))", isOn: $learned)
            }
            Divider()
            Picker(ui.t("ファイル形式"), selection: $format) {
                ForEach(LibraryFile.Format.allCases) { Text($0.rawValue.uppercased()).tag($0) }
            }.pickerStyle(.segmented)
            if let problem { Text(ui.t(problem.rawValue)).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button(ui.t("キャンセル")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui.t("書き出す…")) { write(items) }.keyboardShortcut(.defaultAction)
                    .disabled(items.isEmpty).accessibilityIdentifier("library.write")
            }
        }.padding(22).frame(width: 420)
            .onChange(of: scope) { _, _ in learned = false }
    }

    private func write(_ entries: [LibraryEntry]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .json ? .json : format == .csv ? .commaSeparatedText : .tabSeparatedText]
        panel.nameFieldStringValue = "fathertongue." + format.rawValue
        panel.canCreateDirectories = true
        guard let main = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
        panel.beginSheetModal(for: main.attachedSheet ?? main) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try LibraryFile.encode(entries, format: format)
                try data.write(to: url, options: .atomic)
                done()
            } catch { problem = error as? LibraryError ?? .save }
        }
    }
}
