import Foundation
import SQLite3

package struct VideoSummary: Sendable {
    package var videos = 0
    package var watchedMS = 0
    package var translatedMS = 0
}

// The connection lives on a FIFO queue. A lookup immediately following a seek
// must see the writes from the previous pass without blocking the audio thread.
final class VideoNoteStore: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.fathertongue.video-notes", qos: .utility)
    private let directory: URL
    private var connection: NoteDatabase?

    init(directory: URL) { self.directory = directory }
    private func database() throws -> NoteDatabase {
        dispatchPrecondition(condition: .onQueue(queue))
        if let connection { return connection }
        let db = try NoteDatabase(directory)
        connection = db
        return db
    }
    func drain() { queue.sync {} }
    func write(_ update: WatchUpdate, finished: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async {
            let success = (try? self.database().write(update)) != nil
            Task { @MainActor in finished(success) }
        }
    }
    private func read<T: Sendable>(_ operation: @escaping @Sendable (NoteDatabase) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try operation(self.database()) }) }
        }
    }
    func list(_ query: String) async throws -> [WatchedVideo] { try await read { try $0.list(query) } }
    func summary() async throws -> VideoSummary { try await read { try $0.summary() } }
    func book(_ id: String, track: VideoTrack?, search: String) async throws -> TranslationNotebook {
        try await read { try $0.book(id, track: track, search: search) }
    }
    func bookmarks(_ search: String) async throws -> [VideoBookmark] {
        try await read { try $0.bookmarks(search) }
    }
    func setBookmarked(_ value: Bool, _ id: String, _ track: VideoTrack, _ start: Int) async throws {
        try await read { try $0.setBookmarked(value, id, track, start) }
    }
    func cached(_ id: String, track: VideoTrack, from: Int, through: Int) async throws -> [VideoLine] {
        try await read { try $0.lines(id, track, range: from...through) }
    }
    func delete(_ id: String?) async throws {
        try await read { db in
            if let id { try db.run("DELETE FROM videos WHERE id = ?", [.text(id)]) }
            else { try db.run("DELETE FROM videos") }
            sqlite3_wal_checkpoint_v2(db.handle, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
        }
    }
}

private enum Field {
    case number(Int), text(String)
}

private struct NoteError: Error {
    let code: Int32
}

private final class NoteDatabase {
    let handle: OpaquePointer

    init(_ directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = directory.appending(path: "notes.sqlite").path
        var db: OpaquePointer?
        let result = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil)
        guard result == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw NoteError(code: result)
        }
        handle = db
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        sqlite3_busy_timeout(db, 1500)
        // SQLite's built-in lower() only folds ASCII. Match the notebook's
        // text filter for every language, including accented titles and Cyrillic.
        let flag = sqlite3_create_function_v2(db, "ft_contains", 2, SQLITE_UTF8, nil, { context, count, args in
            guard count == 2, let args, let value = sqlite3_value_text(args[0]),
                  let query = sqlite3_value_text(args[1]) else { sqlite3_result_int(context, 0); return }
            let matches = String(cString: value).localizedCaseInsensitiveContains(String(cString: query))
            sqlite3_result_int(context, matches ? 1 : 0)
        }, nil, nil, nil)
        guard flag == SQLITE_OK else { throw NoteError(code: flag) }
        try run("PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON;")
        try run("""
            CREATE TABLE IF NOT EXISTS videos (
                id TEXT PRIMARY KEY, title TEXT NOT NULL, duration INTEGER NOT NULL,
                position INTEGER NOT NULL, updated INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS watched (
                video TEXT REFERENCES videos(id) ON DELETE CASCADE,
                start INTEGER NOT NULL, end INTEGER NOT NULL, PRIMARY KEY(video,start)
            );
            CREATE TABLE IF NOT EXISTS lines (
                video TEXT REFERENCES videos(id) ON DELETE CASCADE, audio INTEGER NOT NULL,
                source TEXT NOT NULL, target TEXT NOT NULL, profile TEXT NOT NULL,
                start INTEGER NOT NULL, end INTEGER NOT NULL, original TEXT NOT NULL,
                translation TEXT NOT NULL, translator TEXT NOT NULL, updated INTEGER NOT NULL,
                PRIMARY KEY(video,audio,source,target,profile,start)
            );
            CREATE INDEX IF NOT EXISTS recent_videos ON videos(updated DESC);
            CREATE TABLE IF NOT EXISTS bookmarks (
                id INTEGER PRIMARY KEY,
                video TEXT NOT NULL, audio INTEGER NOT NULL, source TEXT NOT NULL,
                target TEXT NOT NULL, profile TEXT NOT NULL, start INTEGER NOT NULL,
                UNIQUE(video,audio,source,target,profile,start),
                FOREIGN KEY(video,audio,source,target,profile,start)
                    REFERENCES lines(video,audio,source,target,profile,start) ON DELETE CASCADE
            );
            """)
    }
    deinit { sqlite3_close(handle) }

    func run(_ sql: String, _ values: [Field] = []) throws {
        if values.isEmpty {
            let result = sqlite3_exec(handle, sql, nil, nil, nil)
            if result != SQLITE_OK { throw NoteError(code: result) }
        } else { try query(sql, values) { _ in } }
    }
    private func query(_ sql: String, _ values: [Field], _ row: (OpaquePointer) throws -> Void) throws {
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &pointer, nil) == SQLITE_OK, let statement = pointer else {
            throw NoteError(code: sqlite3_errcode(handle))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let column = Int32(index + 1)
            let result: Int32
            switch value {
            case .number(let number): result = sqlite3_bind_int64(statement, column, Int64(number))
            case .text(let text):
                result = sqlite3_bind_text(statement, column, text, Int32(text.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            if result != SQLITE_OK { throw NoteError(code: result) }
        }
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return }
            guard result == SQLITE_ROW else { throw NoteError(code: result) }
            try row(statement)
        }
    }
    private func text(_ row: OpaquePointer, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(row, column) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(row, column))), as: UTF8.self)
    }
    private func number(_ row: OpaquePointer, _ column: Int32) -> Int { Int(sqlite3_column_int64(row, column)) }
    private func seconds(_ row: OpaquePointer, _ column: Int32) -> Double { Double(number(row, column)) / 1000 }
    private func fields(_ id: String, _ track: VideoTrack) -> [Field] {
        [.text(id), .number(track.audio ? 1 : 0), .text(track.pair.source.rawValue),
         .text(track.pair.target.rawValue), .text(track.profile)]
    }

    // Count the union of watched, translated intervals. Overlaps across
    // languages, translation models, and multiple visits only count once.
    func summary() throws -> VideoSummary {
        var result = VideoSummary()
        try query("SELECT COUNT(DISTINCT video), SUM(end-start) FROM watched", []) { row in
            result.videos = number(row, 0)
            result.watchedMS = number(row, 1)
        }
        var previous = "", through = 0
        try query("""
            SELECT w.video, MAX(w.start,l.start), MIN(w.end,l.end)
            FROM watched w JOIN lines l ON l.video=w.video AND l.start<w.end AND l.end>w.start
            WHERE l.translation<>'' ORDER BY 1,2
            """, []) { row in
            let video = text(row, 0), start = number(row, 1), end = number(row, 2)
            if previous != video { previous = video; through = 0 }
            result.translatedMS += max(0, end - max(start, through))
            through = max(through, end)
        }
        return result
    }

    func write(_ change: WatchUpdate) throws {
        // Legacy service notebooks can be read, bookmarked and removed, never extended.
        guard change.video.isLocalFile || change.video.isLiveCaption else { throw NoteError(code: SQLITE_READONLY) }
        let video = change.video, timestamp = VideoTime.ms(change.time.timeIntervalSince1970)
        try run("BEGIN IMMEDIATE")
        do {
            if let last = change.ranges.last {
                try run("""
                    INSERT INTO videos VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
                    title=CASE WHEN excluded.title<>'' THEN excluded.title ELSE title END,
                    duration=excluded.duration,position=excluded.position,updated=excluded.updated
                    """, [.text(video.id), .text(video.title), .number(VideoTime.ms(video.duration)),
                          .number(last.upperBound), .number(timestamp)])
            }
            // Merge only overlapping or touching playback spans. Never bridge a seek.
            for range in change.ranges {
                var start = range.lowerBound, end = range.upperBound
                let overlap: [Field] = [.text(video.id), .number(end), .number(start)]
                try query("SELECT start,end FROM watched WHERE video=? AND start<=? AND end>=?", overlap) { row in
                    start = min(start, number(row, 0)); end = max(end, number(row, 1))
                }
                try run("DELETE FROM watched WHERE video=? AND start<=? AND end>=?", overlap)
                try run("INSERT INTO watched VALUES(?,?,?)", [.text(video.id), .number(start), .number(end)])
            }
            if let track = change.track {
                for line in change.lines {
                    let key = fields(video.id, track)
                    // Anchor an observed caption to the first saved time on
                    // replay. Keep its bookmark even if polling shifted by a tick.
                    var position = line
                    let tolerance = video.timestampToleranceMS
                    if tolerance > 0 {
                        let window = max(0, line.start - tolerance)...(line.start + tolerance)
                        let rows = try lines(video.id, track, range: window)
                        position = line.nearest(in: rows, tolerance: tolerance) ?? line
                    }
                    // A replay can observe the cue before its cache lookup finishes.
                    // Never replace an exact saved translation with a pending one.
                    try run("""
                        INSERT INTO lines VALUES(?,?,?,?,?,?,?,?,?,?,?)
                        ON CONFLICT(video,audio,source,target,profile,start) DO UPDATE SET
                          end=excluded.end, original=excluded.original, translation=excluded.translation,
                          translator=excluded.translator, updated=excluded.updated
                        WHERE excluded.translation<>'' OR lines.original<>excluded.original OR lines.end<>excluded.end
                        """, key + [.number(position.start), .number(position.end), .text(line.original), .text(line.translation),
                                    .text(line.translator), .number(timestamp)])
                }
            }
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func identity(_ row: OpaquePointer) -> VideoIdentity? {
        let id = text(row, 0), parts = id.components(separatedBy: ":")
        if parts.count == 2, parts[0] == "file" {
            return VideoIdentity(fileKey: parts[1], title: text(row, 1), duration: seconds(row, 2))
        }
        if parts.first == "live" {
            guard parts.count == 3 || parts.count == 4, ["yt", "x"].contains(parts[1]),
                  let video = VideoIdentity(liveService: parts[1] == "yt" ? "youtube" : "x", videoId: parts[2],
                      index: parts.count == 4 ? Int(parts[3]) : nil,
                      title: parts[1] == "yt" ? text(row, 1) : nil, duration: seconds(row, 2)),
                  video.id == id else { return nil }
            return video
        }
        guard parts.count >= 2, let video = VideoIdentity(youtube: parts[0] == "yt" ? parts[1] : nil,
            post: parts[0] == "x" ? parts[1] : nil, index: parts.count == 3 ? Int(parts[2]) ?? 0 : 1,
            title: text(row, 1), duration: seconds(row, 2)), video.id == id else { return nil }
        return video
    }

    // A mark belongs to an existing line, not to a copy of its text. A late
    // translation can fill that row without moving it in the saved list.
    func setBookmarked(_ value: Bool, _ id: String, _ track: VideoTrack, _ start: Int) throws {
        let key = fields(id, track) + [.number(start)]
        if value {
            try run("""
                INSERT INTO bookmarks(video,audio,source,target,profile,start) VALUES(?,?,?,?,?,?)
                ON CONFLICT(video,audio,source,target,profile,start) DO NOTHING
                """, key)
        } else {
            try run("""
                DELETE FROM bookmarks WHERE video=? AND audio=? AND source=? AND target=? AND profile=? AND start=?
                """, key)
        }
    }

    func bookmarks(_ search: String) throws -> [VideoBookmark] {
        let condition = search.isEmpty ? "" : """
            WHERE ft_contains(v.title || ' ' || v.id,?) OR ft_contains(l.original,?) OR ft_contains(l.translation,?)
            """
        var marks = [VideoBookmark]()
        try query("""
            SELECT v.id,v.title,v.duration,b.id,b.source,b.target,b.profile,b.audio,
                   l.start,l.end,l.original,l.translation,l.translator
            FROM bookmarks b JOIN lines l USING(video,audio,source,target,profile,start)
            JOIN videos v ON v.id=b.video
            \(condition) ORDER BY b.id DESC
            """, search.isEmpty ? [] : Array(repeating: .text(search), count: 3)) { row in
                guard let video = identity(row), let source = SpeechLanguage(rawValue: text(row, 4)),
                      let target = SpeechLanguage(rawValue: text(row, 5)) else { return }
                let track = VideoTrack(pair: .init(source: source, target: target),
                                       profile: text(row, 6), audio: number(row, 7) != 0)
                let cue = DubCue(start: seconds(row, 8), end: seconds(row, 9), text: text(row, 10))
                let line = VideoLine(cue, translation: text(row, 11), translator: text(row, 12))
                marks.append(VideoBookmark(id: number(row, 3), video: video, track: track, line: line))
            }
        return marks
    }

    func list(_ search: String) throws -> [WatchedVideo] {
        var videos: [WatchedVideo] = []
        let condition = search.isEmpty ? "" : """
            WHERE ft_contains(v.title || ' ' || v.id,?) OR EXISTS(
              SELECT 1 FROM lines l WHERE l.video=v.id AND (ft_contains(l.original,?)
              OR ft_contains(l.translation,?)))
            """
        try query("""
            SELECT id,title,duration,position,updated,
              (SELECT SUM(end-start) FROM watched WHERE video=v.id) FROM videos v
            \(condition) ORDER BY updated DESC, id
            """, search.isEmpty ? [] : Array(repeating: .text(search), count: 3)) { row in
                guard let video = identity(row) else { return }
                videos.append(WatchedVideo(video: video, position: seconds(row, 3),
                    updated: Date(timeIntervalSince1970: seconds(row, 4)), watched: seconds(row, 5)))
            }
        return videos
    }

    func book(_ id: String, track: VideoTrack?, search: String) throws -> TranslationNotebook {
        var tracks = [VideoTrack](), ranges = [Range<Double>]()
        try query("SELECT start,end FROM watched WHERE video=? ORDER BY start", [.text(id)]) { row in
            let start = seconds(row, 0), end = seconds(row, 1)
            if start < end { ranges.append(start..<end) }
        }
        // A video may have notes for several languages. Prefer the track
        // that actually matched the search, unless manually selected.
        let rank = search.isEmpty ? "" : "MAX(ft_contains(original,?) OR ft_contains(translation,?)) DESC,"
        try query("""
            SELECT source,target,profile,audio FROM lines WHERE video=?
            GROUP BY source,target,profile,audio ORDER BY \(rank) MAX(updated) DESC,source,target,profile,audio
            """, search.isEmpty ? [.text(id)] : [.text(id), .text(search), .text(search)]) { row in
                guard let source = SpeechLanguage(rawValue: text(row, 0)),
                      let target = SpeechLanguage(rawValue: text(row, 1)) else { return }
                tracks.append(VideoTrack(pair: .init(source: source, target: target),
                                         profile: text(row, 2), audio: number(row, 3) != 0))
            }
        let selected = track.flatMap { tracks.contains($0) ? $0 : nil } ?? tracks.first
        let lines = try selected.map { try self.lines(id, $0, range: 0...86_400_000) } ?? []
        var marked = Set<Int>()
        if let selected {
            try query("""
                SELECT start FROM bookmarks WHERE video=? AND audio=? AND source=? AND target=? AND profile=?
                """, fields(id, selected)) { row in marked.insert(number(row, 0)) }
        }
        return TranslationNotebook(ranges: ranges, tracks: tracks, selected: selected, lines: lines, bookmarkedStarts: marked)
    }

    func lines(_ id: String, _ track: VideoTrack, range: ClosedRange<Int>) throws -> [VideoLine] {
        var result = [VideoLine]()
        try query("""
            SELECT start,end,original,translation,translator FROM lines WHERE video=? AND audio=?
            AND source=? AND target=? AND profile=? AND start BETWEEN ? AND ? ORDER BY start
            """, fields(id, track) + [.number(range.lowerBound), .number(range.upperBound)]) { row in
                let cue = DubCue(start: seconds(row, 0), end: seconds(row, 1), text: text(row, 2))
                result.append(VideoLine(cue, translation: text(row, 3), translator: text(row, 4)))
            }
        return result
    }
}
