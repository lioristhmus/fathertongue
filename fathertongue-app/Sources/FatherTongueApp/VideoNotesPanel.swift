import AppKit
import FatherTongueCore
import SwiftUI
import UniformTypeIdentifiers

private typealias Local<Value> = SwiftUI.State<Value>

struct VideoNotesPanel: View {
    @ObservedObject var ui: PanelSettings
    @Bindable var notes: VideoNotes
    @Local private var reopen = false
    let bookmarksOnly: Bool
    @Local private var videos: [WatchedVideo] = []
    @Local private var bookmarks: [VideoBookmark] = []
    @Local private var selectedID: String? = nil
    @Local private var query = ""
    @Local private var filtered = false
    @Local private var track: VideoTrack? = nil
    @Local private var book: TranslationNotebook? = nil
    @Local private var loadedID: String? = nil
    @Local private var error: String? = nil
    @Local private var loaded = false
    @Local private var removal: Removal? = nil
    @Local private var copied: String? = nil

    private enum Removal: Identifiable {
        case video(WatchedVideo), all
        var id: String { if case .video(let entry) = self { entry.id } else { "*" } }
    }

    private struct Request: Equatable {
        let revision: Int
        let search: String
        let selected: String?
        let track: VideoTrack?
    }
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var entry: WatchedVideo? { videos.first { $0.id == selectedID } }

    var body: some View {
        let request = Request(revision: notes.revision, search: search, selected: selectedID, track: track)
        VStack(spacing: 0) {
            if let problem = error ?? (notes.failed ? "履歴を更新できませんでした" : nil) {
                Label(ui.t(problem), systemImage: "exclamationmark.triangle").padding(8)
                Divider()
            }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if bookmarksOnly {
                bookmarkList
            } else if videos.isEmpty && !filtered {
                empty
            } else {
                HSplitView {
                    library.frame(minWidth: 183, idealWidth: 224, maxWidth: 320)
                    Group {
                        if let entry, entry.id == loadedID, let book {
                            notebook(entry, book: book)
                        } else if videos.isEmpty {
                            ContentUnavailableView(ui.t("検索結果がありません"), systemImage: "magnifyingglass")
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onChange(of: search) { track = nil }
        .task(id: request) { await refresh(request) }
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { copied = nil }
        }
        .alert(ui.t("同じ動画と字幕を開き、保存を選んで吹き替えを開始してください。"), isPresented: $reopen) {
            Button(ui.t("閉じる")) {}
        }
        .alert(item: $removal) { item in
            let all = item.id == "*"
            let title = all ? "視聴履歴と翻訳ノートをすべて削除しますか？" : "この動画の視聴履歴と翻訳ノートを削除しますか？"
            let name = videos.first { $0.id == item.id }?.video.name
            let message = [name, ui.t("関連するブックマークも削除されます。")].compactMap { $0 }.joined(separator: "\n\n")
            return Alert(title: Text(ui.t(title)), message: Text(message),
                         primaryButton: .destructive(Text(ui.t("削除"))) {
                Task {
                    do { try await notes.delete(all ? nil : item.id) }
                    catch { self.error = "履歴を更新できませんでした" }
                }
            }, secondaryButton: .cancel(Text(ui.t("キャンセル"))))
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(ui.t("視聴履歴"), systemImage: "play.rectangle.on.rectangle")
        } description: {
            Text(ui.t("履歴と対訳の保存は、再生前に拡張機能で選択します。"))
                .frame(maxWidth: 355)
        }
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(ui.t(bookmarksOnly ? "ブックマークを検索" : "履歴を検索"), text: $query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier(bookmarksOnly ? "bookmarks.search" : "videos.search")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(ui.t("クリア"))
            }
        }
        .padding(.horizontal, 7).frame(height: 26)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    private var displayPicker: some View {
        let picker = Picker(ui.t("翻訳ノート"), selection: $notes.display) {
            Text(ui.t("原文のみ")).tag(VideoNoteDisplay.original)
            Text(ui.t("訳文のみ")).tag(VideoNoteDisplay.translation)
            Text(ui.t("対訳")).tag(VideoNoteDisplay.both)
        }
        .labelsHidden().accessibilityIdentifier("notes.display")
        return ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented).fixedSize()
            picker.pickerStyle(.menu).frame(maxWidth: 190, alignment: .leading)
        }
    }

    @ViewBuilder private var bookmarkList: some View {
        if bookmarks.isEmpty && !filtered {
            ContentUnavailableView(ui.t("ブックマーク"), systemImage: "star",
                description: Text(ui.t("「視聴履歴」で発言の横の星をクリックすると、ここに表示されます。")))
        } else {
            HStack(spacing: 16) {
                searchField.frame(minWidth: 148, maxWidth: 300)
                Spacer(minLength: 0)
                displayPicker
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            if bookmarks.isEmpty {
                ContentUnavailableView(ui.t("検索結果がありません"), systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(bookmarks) { mark in
                            noteRow(mark.line, video: mark.video, track: mark.track, marked: true,
                                    key: "bookmarks." + String(mark.id))
                            Divider()
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private var library: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                searchField
                Menu {
                    Button(ui.t("すべて削除…"), systemImage: "trash", role: .destructive) { removal = .all }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(ui.t("視聴履歴")).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }.padding(12)
            List(selection: Binding(get: { selectedID }, set: { next in
                if let next, next != selectedID { selectedID = next; track = nil }
            })) {
                ForEach(videos) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.video.name).font(.headline).lineLimit(2)
                        HStack {
                            Text(ui.t(item.video.platform))
                            Spacer(minLength: 3)
                            Text(item.updated, format: .dateTime.month().day().hour().minute())
                        }
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    .tag(item.id)
                    .contextMenu {
                        Button(ui.t("再生"), systemImage: "play") { seek(item.video, item.position) }
                        Button(ui.t("削除…"), systemImage: "trash", role: .destructive) { removal = .video(item) }
                    }
                    .help(item.video.name)
                }
            }.listStyle(.inset)
        }
        .frame(maxHeight: .infinity)
    }

    private func notebook(_ item: WatchedVideo, book: TranslationNotebook) -> some View {
        let video = item.video
        let selected = book.selected
        let matches = search.isEmpty ? [] : book.lines.filter { $0.matches(search) }
        let lines = matches.isEmpty ? book.lines : matches
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    displayPicker
                    Spacer(minLength: 8)
                    if let selected {
                        icon("コピー", copied == "book" ? "checkmark" : "doc.on.doc") {
                            copy(book.markdown(for: video, track: selected, display: notes.display), key: "book")
                        }
                        icon("書き出す…", "square.and.arrow.up") {
                            export(book.markdown(for: video, track: selected, display: notes.display))
                        }
                    }
                    icon("削除…", "trash") { removal = .video(item) }
                }
                Text(video.name).font(.title3.bold()).lineLimit(2).help(video.name).textSelection(.enabled)
                if let selected {
                    if book.tracks.count > 1 {
                        Picker(ui.t("翻訳ノート"), selection: Binding(get: { selected }, set: { track = $0 })) {
                            ForEach(book.tracks, id: \.self) { option in
                                Text(description(option)).tag(option)
                            }
                        }.labelsHidden().fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(description(selected)).foregroundStyle(.secondary).font(.callout).lineLimit(2)
                    }
                }
                WatchTimeline(ranges: book.ranges, duration: video.duration, position: item.position) {
                    seek(video, $0)
                }
                HStack(spacing: 6) {
                    Label(VideoTime.label(item.watched) + " / " + VideoTime.label(video.duration), systemImage: "clock")
                        .monospacedDigit().foregroundStyle(.secondary).font(.caption)
                        .accessibilityLabel(ui.t("視聴時間") + " " + VideoTime.label(item.watched))
                        .help(ui.t("視聴時間"))
                    Spacer(minLength: 1)
                    Button {
                        seek(video, item.position)
                    } label: {
                        Label(VideoTime.label(item.position), systemImage: "play.fill").monospacedDigit()
                    }
                    .help(ui.t("続きから再生")).accessibilityLabel(ui.t("続きから再生") + " " + VideoTime.label(item.position))
                }
            }.padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            if let selected, !lines.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            noteRow(line, video: video, track: selected, marked: book.bookmarkedStarts.contains(line.id),
                                    key: String(line.id))
                            Divider()
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .id(item.id + selected.profile + selected.pair.title + String(selected.audio))
            } else {
                ContentUnavailableView(ui.t("翻訳ノート"), systemImage: "text.bubble",
                                       description: Text(ui.t("該当する履歴はありません")))
            }
        }
    }

    private func noteRow(_ line: VideoLine, video: VideoIdentity, track: VideoTrack, marked: Bool, key: String) -> some View {
        let label = ui.t(marked ? "ブックマークを解除" : "ブックマークに追加")
        let text = line.text(for: notes.display)
        let time = VideoTime.label(line.seconds)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                Task {
                    do { try await notes.setBookmarked(!marked, video: video, track: track, line: line) }
                    catch { self.error = "履歴を更新できませんでした" }
                }
            } label: {
                Image(systemName: marked ? "star.fill" : "star")
                    .foregroundStyle(marked ? Color.accentColor : .secondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(label).accessibilityLabel(label + " · " + time)
            .accessibilityIdentifier("videos.star." + key)
            Button(time) { seek(video, line.seconds) }
                .buttonStyle(.link).monospacedDigit().help(ui.t("この位置から再生"))
                .frame(minWidth: bookmarksOnly || video.duration >= 3600 ? 62 : 40, alignment: .leading)
                .accessibilityIdentifier("videos.time." + key)
            VStack(alignment: .leading, spacing: 5) {
                if bookmarksOnly {
                    Text(video.name).font(.headline).lineLimit(2).help(video.name)
                    Text(ui.t(video.platform) + " · " + description(track))
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 3)
                }
                if notes.display != .translation {
                    Text(line.original).foregroundStyle(notes.display == .both && !line.translation.isEmpty
                                                        ? Color.secondary : .primary)
                }
                if notes.display != .original && !line.translation.isEmpty { Text(line.translation) }
                if text.isEmpty { Text(ui.t("未翻訳")).foregroundStyle(.secondary).italic() }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            icon("コピー", copied == key ? "checkmark" : "doc.on.doc") {
                copy(text, key: key)
            }
            .disabled(text.isEmpty)
        }
        .padding(.vertical, 13)
        .contextMenu {
            Button(ui.t("原文をコピー")) { copy(line.original, key: key) }
            if !line.translation.isEmpty {
                Button(ui.t("訳文をコピー")) { copy(line.translation, key: key) }
            }
        }
    }

    private func description(_ track: VideoTrack) -> String {
        let engine = TranslationEngine(rawValue: track.engine)
        let name = engine == .laya ? ui.t("内容に応じて自動選択") : ui.t(engine?.title ?? track.engine)
        let pair = ui.languageName(track.pair.source) + " → " + ui.languageName(track.pair.target)
        return pair + " · " + ui.t(track.audio ? "音声認識" : "字幕") + " · " + name
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(ui.t(title), systemImage: symbol, action: action)
            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help(ui.t(title))
    }

    private func seek(_ video: VideoIdentity, _ seconds: Double) {
        if notes.seekTo(video, seconds: seconds) { return }
        if let url = video.link(at: seconds) { NSWorkspace.shared.open(url) }
        else if video.isLocalFile { reopen = true }
    }

    private func copy(_ text: String, key: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) { copied = key }
    }

    private func export(_ text: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = ui.t("翻訳ノート") + ".md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { self.error = "ファイルを書き出せませんでした。" }
    }

    private func refresh(_ request: Request) async {
        do {
            if !request.search.isEmpty { try await Task.sleep(for: .milliseconds(130)) }
            if bookmarksOnly {
                let items = try await notes.bookmarks(query: request.search)
                try Task.checkCancellation()
                bookmarks = items
                filtered = !request.search.isEmpty
                error = nil
                loaded = true
                return
            }
            let items = try await notes.list(query: request.search)
            try Task.checkCancellation()
            let selected = items.first { $0.id == request.selected } ?? items.first
            let current = selected?.id == request.selected ? request.track : nil
            var result: TranslationNotebook?
            if let selected { result = try await notes.book(selected.id, track: current, query: request.search) }
            try Task.checkCancellation()
            videos = items
            filtered = !request.search.isEmpty
            book = result
            selectedID = selected?.id
            loadedID = selected?.id
            if current != track { track = current }
            error = nil
            loaded = true
        } catch is CancellationError {
        } catch {
            self.error = "履歴を読み込めませんでした"
            loaded = true
        }
    }
}

private struct WatchTimeline: View {
    let ranges: [Range<Double>]
    let duration: Double
    let position: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 5)
                ForEach(ranges, id: \.self) { part in
                    Capsule().fill(.tint)
                        .frame(width: max(2, width * (part.upperBound - part.lowerBound) / duration), height: 5)
                        .offset(x: width * part.lowerBound / duration)
                }
                Capsule().frame(width: 2, height: 13)
                    .offset(x: min(width - 2, width * position / duration))
            }
            .frame(width: width, height: 14)
            .contentShape(Rectangle())
            .onTapGesture { point in seek(duration * min(1, max(0, point.x / max(1, width)))) }
        }
        .frame(height: 14)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}
