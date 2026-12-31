import FatherTongueCore
import Foundation
import SQLite3

extension CoreTests {
    @MainActor
    static func testLiveNotebook() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "local.fathertongue.test.live." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set(true, forKey: "saveVideoNotes")
        let notes = VideoNotes(directory: root, defaults: defaults)
        let yt = VideoIdentity(liveService: "youtube", videoId: "FTdemo_0001", index: nil, title: "Book", duration: 80)!
        let x = VideoIdentity(liveService: "x", videoId: "1200", index: 2, title: nil, duration: 80)!
        let track = VideoTrack(pair: .englishToJapanese, engine: .apple)
        let cue = DubCue(start: 5, end: 8, text: "Example")
        let next = DubCue(start: 50, end: 54, text: "Another full line.")
        let jitter = DubCue(start: 5.21, end: 8.21, text: cue.text)
        let now = ContinuousClock.now
        for video in [yt, x] {
            try expect(notes.begin(UUID(), video: video, seekable: true, saveNotes: false) == nil, true)
        }
        try expect(FileManager.default.fileExists(atPath: root.path), false)
        for video in [yt, x] {
            let id = UUID()
            let run = notes.begin(id, video: video, seekable: true, saveNotes: true)!
            run.setTrack(track)
            run.sample(time: 1, playing: true, rate: 1, revision: 0, at: now)
            run.sample(time: 2, playing: true, rate: 1, revision: 0, at: now.advanced(by: .seconds(1)))
            run.sample(time: 5, playing: true, rate: 2, revision: 1, cues: [cue], at: now.advanced(by: .seconds(2)))
            run.remember(cue, text: "例", translator: "apple")
            run.sample(time: 6, playing: true, rate: 2, revision: 1, cues: [cue], at: now.advanced(by: .seconds(2.5)))
            run.sample(time: 50, playing: true, rate: 1, revision: 2, cues: [next], at: now.advanced(by: .seconds(3)))
            run.sample(time: 51, playing: false, rate: 1, revision: 2, at: now.advanced(by: .seconds(4)))
            run.remember(next, text: "次", translator: "apple")
            notes.finish(id)
            let book = try await notes.book(video.id)
            try expect(book.lines.map(\.translation), ["例", "次"])
            try expect(book.ranges.count, 2)
            try expect(notes.begin(UUID(), video: video, seekable: true, saveNotes: false) == nil, true)
            try expect(notes.seekTo(video, seconds: 6), false)
            try await notes.setBookmarked(true, video: video, track: track, line: book.lines[0])
        }
        try expect(try await notes.list().map(\.watched), [2, 2])
        try expect(yt.link(at: 5)?.absoluteString, "https://www.youtube.com/watch?v=FTdemo_0001&t=5s")
        try expect(x.link(at: 5)?.absoluteString, "https://x.com/i/web/status/1200")
        let reopened = VideoNotes(directory: root, defaults: defaults)
        for video in [yt, x] {
            let id = UUID()
            let run = reopened.begin(id, video: video, seekable: true, saveNotes: true)!
            run.setTrack(track)
            try expect(await run.reuse([cue])[cue]?.translation, "例")
            try expect(await run.reuse([jitter]).count, video == yt ? 1 : 0)
            let roll = DubCue(start: 50.588, end: 54.588, text: next.text)
            try expect(await run.reuse([roll]).count, video == yt ? 1 : 0)
            try expect(await run.reuse([DubCue(start: 50.801, end: 54.801, text: next.text)]).isEmpty, true)
            try expect(await run.reuse([DubCue(start: 50.588, end: 54.588, text: "A different line.")]).isEmpty, true)
            try expect(await run.reuse([DubCue(start: 5.588, end: 8.588, text: cue.text)]).isEmpty, true)
            try expect(await run.reuse([DubCue(start: 5, end: 8, text: "Changed")]).isEmpty, true)
            try expect(await run.reuse([DubCue(start: 6, end: 9, text: cue.text)]).isEmpty, true)
            if video == yt {
                run.sample(time: 5.21, playing: true, rate: 1, revision: 0, cues: [jitter], at: now)
                run.sample(time: 6, playing: false, rate: 1, revision: 0, at: now.advanced(by: .seconds(1)))
                run.sample(time: 50.588, playing: true, rate: 2, revision: 1, cues: [roll], at: now.advanced(by: .seconds(2)))
                run.sample(time: 51, playing: false, rate: 2, revision: 1, at: now.advanced(by: .seconds(2.206)))
                try expect(try await reopened.book(video.id).lines.count, 2)
                try expect(try await reopened.bookmarks().count, 2)
            }
            try await reopened.delete(video.id)
            try expect(reopened.begin(id, video: video, seekable: true, saveNotes: true) == nil, true)
            run.remember(cue, text: "late", translator: "apple")
            run.sample(time: 6, playing: false, rate: 1, revision: 1, cues: [])
        }
        try expect(try await reopened.list().isEmpty, true)
    }

    @MainActor
    static func testLegacyNotebooks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "local.fathertongue.test.legacy." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set(true, forKey: "saveVideoNotes")
        let files = FileManager.default
        let notes = VideoNotes(directory: root, defaults: defaults)
        let video = VideoIdentity(fileKey: String(repeating: "d", count: 64), title: nil, duration: 100)!
        try expect(notes.begin(UUID(), video: video, seekable: true, saveNotes: false) == nil, true)
        try expect(files.fileExists(atPath: root.path), false)
        try expect(try await notes.list().isEmpty, true)
        var db: OpaquePointer?
        try expect(sqlite3_open(root.appending(path: "notes.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let seed = """
            INSERT INTO videos VALUES ('yt:FTdemo_0001','Legacy',80000,7000,1),('x:1200:2','Post',60000,3000,2);
            INSERT INTO lines VALUES ('yt:FTdemo_0001',0,'en','ja','apple',5000,7000,'Test','テスト','apple',1);
            INSERT INTO bookmarks VALUES (1,'yt:FTdemo_0001',0,'en','ja','apple',5000);
            """
        try expect(sqlite3_exec(db, seed, nil, nil, nil), SQLITE_OK)
        let items = try await notes.list()
        try expect(items.count, 2)
        try expect(items[0].video.link(at: 3)?.absoluteString, "https://x.com/i/web/status/1200")
        try expect(items[1].video.link(at: 5)?.absoluteString, "https://www.youtube.com/watch?v=FTdemo_0001&t=5s")
        for item in items {
            try expect(notes.begin(UUID(), video: item.video, seekable: true, saveNotes: true) == nil, true)
        }
        try expect(try await notes.bookmarks().first?.line.translation, "テスト")
        try await notes.delete("yt:FTdemo_0001")
        try expect(try await notes.bookmarks().isEmpty, true)
        try expect(try await notes.list().count, 1)
        try await notes.delete(nil)
        try expect(try await notes.list().isEmpty, true)
    }

    @MainActor
    static func testVideoBookmarks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "local.fathertongue.test.bookmarks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let video = VideoIdentity(fileKey: String(repeating: "a", count: 64), title: "A lecture", duration: 125)!
        let post = VideoIdentity(fileKey: String(repeating: "b", count: 64), title: "Épisode", duration: 59)!
        let subtitles = VideoTrack(pair: .englishToJapanese, engine: .apple)
        let other = VideoTrack(pair: .englishToJapanese, engine: .translateGemma)
        let french = VideoTrack(pair: .init(source: .en, target: .fr), engine: .apple)
        let audio = VideoTrack(pair: .englishToJapanese, engine: .apple, audio: true)
        let notes = VideoNotes(directory: root, defaults: defaults)
        try expect(notes.display, .both)
        try expect(try await notes.bookmarks().isEmpty, true)
        let cue = DubCue(start: 10.125, end: 12, text: "First statement")
        let next = DubCue(start: 12, end: 16, text: "Another thought")
        func visit(_ video: VideoIdentity, _ track: VideoTrack, _ translation: String?) -> VideoVisit {
            let session = notes.begin(UUID(), video: video, seekable: true, saveNotes: true)!
            session.setTrack(track)
            let t = ContinuousClock.now
            if let translation { session.remember(cue, text: translation, translator: track.engine) }
            session.sample(time: 11, playing: true, rate: 1, revision: 0, cues: [cue, next], at: t)
            session.sample(time: 13, playing: false, rate: 1, revision: 0, at: t.advanced(by: .seconds(2)))
            return session
        }
        let current = visit(video, subtitles, nil)
        let pending = try await notes.book(video.id).lines[0]
        try expect(pending.text(for: .translation), "")
        try await notes.setBookmarked(true, video: video, track: subtitles, line: pending)
        try await notes.setBookmarked(true, video: video, track: subtitles, line: pending)
        try expect(try await notes.bookmarks().count, 1)
        current.remember(cue, text: "最初の発言", translator: "apple")
        let caption = try await notes.book(video.id)
        let line = caption.lines[0]
        try expect(caption.bookmarkedStarts, [10125])
        try expect(try await notes.bookmarks().first?.line, line)
        try expect(line.text(for: .both), "First statement\n最初の発言")
        try expect(line.text(for: .translation), "最初の発言")
        try expect(line.text(for: .original), "First statement")
        let translated = caption.markdown(for: video, track: subtitles, display: .translation)
        try expect(translated.contains("最初の発言"), true)
        try expect(translated.contains("First statement") || translated.contains("Another thought"), false)
        try expect(caption.markdown(for: video, track: subtitles, display: .original).contains("最初の発言"), false)
        try expect(caption.markdown(for: video, track: subtitles).contains("First statement  \n最初の発言"), true)

        // Neither a different input path, a different language nor a different
        // model may inherit a mark from the same millisecond.
        for track in [audio, other, french] {
            _ = visit(video, track, "Un exemple")
            try expect(try await notes.book(video.id, track: track).bookmarkedStarts.isEmpty, true)
        }
        _ = visit(post, audio, "別の動画")
        let summary = try await notes.summary()
        try expect(summary.videos, 2)
        try expect(summary.watchedMS, 4000)
        // Only 11...12 seconds of each translated cue was watched. Four profiles overlap.
        try expect(summary.translatedMS, 2000)
        let xLine = try await notes.book(post.id).lines[0]
        try await notes.setBookmarked(true, video: post, track: audio, line: xLine)
        notes.display = .translation
        notes.close()
        let reopened = VideoNotes(directory: root, defaults: defaults)
        try expect(reopened.display, .translation)
        let marks = try await reopened.bookmarks()
        try expect(marks.map(\.video.id), [post.id, video.id])
        try expect(marks.map(\.track), [audio, subtitles])
        try expect(try await reopened.bookmarks(query: "éPISODE").map(\.id), [marks[0].id])
        try expect(try await reopened.bookmarks(query: "最初").map(\.id), [marks[1].id])
        try expect(try await reopened.bookmarks(query: "FIRST").count, 2)
        try expect(try await reopened.bookmarks(query: "Another thought").isEmpty, true)
        try expect(marks[0].video.link(at: marks[0].line.seconds)?.absoluteString,
                   nil)
        try expect(marks[1].video.link(at: marks[1].line.seconds)?.absoluteString,
                   nil)
        let id = UUID()
        let replay = reopened.begin(id, video: video, seekable: true, saveNotes: true)!
        replay.setTrack(subtitles)
        try expect(await replay.reuse([cue])[cue]?.translation, "最初の発言")
        for mark in marks { try expect(reopened.seekTo(mark.video, seconds: mark.line.seconds), mark.video == video) }
        try expect(reopened.takeSeek(id), 10.125)
        reopened.close()
        try expect(try await reopened.bookmarks().map(\.id), marks.map(\.id))
        try await reopened.setBookmarked(false, video: video, track: subtitles, line: line)
        try expect(try await reopened.bookmarks().map(\.video.id), [post.id])
        try expect(try await reopened.book(video.id, track: subtitles).lines, caption.lines)
        try await reopened.setBookmarked(true, video: video, track: subtitles, line: line)
        try await reopened.delete(post.id)
        try expect(try await reopened.bookmarks().map(\.video.id), [video.id])
        try await reopened.delete(nil)
        try expect(try await reopened.bookmarks().isEmpty, true)
        _ = visit(video, subtitles, "再視聴")
        try expect(try await notes.book(video.id, track: subtitles).bookmarkedStarts.isEmpty, true)
        notes.close()
    }

    @MainActor
    static func testVideoNotes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "local.fathertongue.test.notes." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let identity = VideoIdentity(fileKey: String(repeating: "a", count: 64), title: "  An example  ", duration: 300)!
        try expect(identity.name, "An example")
        try expect(VideoIdentity(youtube: "../bad", post: nil, title: nil, duration: 42), nil)
        try expect(VideoIdentity(youtube: nil, post: "1/video", title: nil, duration: 42), nil)
        let track = VideoTrack(pair: .englishToJapanese, engine: .apple)
        let opening = DubCue(start: 0, end: 2, text: "Never played")
        let first = DubCue(start: 10, end: 14, text: "An example")
        let next = DubCue(start: 14, end: 18, text: "A second sentence")
        let skip = DubCue(start: 25, end: 32, text: "Prefetched only")
        let far = DubCue(start: 90, end: 95, text: "Part two")
        let cues = [opening, first, next, skip, far]
        let now = ContinuousClock.now
        let notes = VideoNotes(directory: root, defaults: defaults)
        let id = UUID()
        let session = notes.begin(id, video: identity, seekable: true, saveNotes: true)!
        session.setTrack(track)
        func point(_ time: Double, _ at: Double, _ revision: Int, _ playing: Bool = true, rate: Double = 1) {
            session.sample(time: time, playing: playing, rate: rate, revision: revision,
                           cues: cues, at: now.advanced(by: .seconds(at)))
        }

        // Loading, buffering and a drag while paused leave no watch history.
        point(0, 0, 0, false)
        session.remember(skip, text: "先読み", translator: "apple")
        point(11, 1, 1, false)
        point(11, 2, 1)
        point(11, 3, 1)
        try expect(try await notes.list().isEmpty, true)
        // The seek skips 12–90. A translation arriving later still belongs at 10.
        point(12, 4, 1)
        point(90, 4.1, 2, rate: 2)
        session.remember(first, text: "例です", translator: "apple")
        session.remember(far, text: "第2部", translator: "apple")
        point(92, 5.1, 2, false, rate: 2)
        // Revisit, overlap previous ranges, and leave at an earlier position.
        point(11.5, 6, 3)
        point(13.5, 8, 3)
        point(14.5, 9, 3, false)
        session.remember(next, text: "2番目の文", translator: "apple")
        // An unannounced jump and a stalled clock may not fill the gap.
        point(14.5, 9.1, 3)
        point(55, 9.2, 3)
        point(57, 14, 3, false)
        try expect(notes.seekTo(identity, seconds: 90), true)
        try expect(notes.takeSeek(UUID()), nil)
        try expect(notes.takeSeek(id), 90)
        try expect(notes.takeSeek(id), nil)
        notes.close()

        // Reopen the same database with no in-memory text or speech cache.
        let saved = VideoNotes(directory: root, defaults: defaults)
        let videos = try await saved.list()
        try expect(videos.count, 1)
        try expect(videos.first?.watched, 5.5)
        try expect(videos.first?.position, 14.5)
        let book = try await saved.book(identity.id)
        try expect(book.ranges, [11..<14.5, 90..<92])
        try expect(book.lines.map(\.original), [first.text, next.text, far.text])
        try expect(book.lines.map(\.translation), ["例です", "2番目の文", "第2部"])
        try expect(book.markdown(for: identity, track: track).contains("1:30"), true)
        for search in ["EXAMPLE", "2番目", "part TWO"] {
            try expect(try await saved.list(query: search).count, 1)
        }
        try expect(try await saved.list(query: "Prefetched").count, 0)
        try expect(saved.seekTo(identity, seconds: 1), false)
        for profile in [VideoTrack(pair: .japaneseToEnglish, engine: .apple),
                        VideoTrack(pair: .englishToJapanese, engine: .translateGemma),
                        VideoTrack(pair: .englishToJapanese, engine: .apple, audio: true)] {
            let other = saved.begin(UUID(), video: identity, seekable: true, saveNotes: true)!
            other.setTrack(profile)
            try expect(await other.reuse(cues).count, 0)
        }
        let replay = saved.begin(UUID(), video: identity, seekable: false, saveNotes: true)!
        replay.setTrack(track)
        try expect(saved.seekTo(identity, seconds: 9), false)
        let changed = [DubCue(start: 10, end: 14, text: "Revised"), DubCue(start: 10, end: 15, text: first.text)]
        try expect(await replay.reuse(changed).count, 0)
        let hits = await replay.reuse([far, first, next, skip, opening])
        try expect(hits.count, 3)
        try expect(hits[first]?.translation, "例です")
        replay.sample(time: 11, playing: true, rate: 1, revision: 0, cues: cues, at: now)
        replay.sample(time: 12, playing: false, rate: 1, revision: 0, cues: cues, at: now.advanced(by: .seconds(1)))
        saved.close()
        try expect(try await saved.book(identity.id).lines, book.lines)
        try expect(try await saved.list().first?.watched, 5.5)

        let french = VideoTrack(pair: .init(source: .fr, target: .de), engine: .apple)
        let other = saved.begin(UUID(), video: identity, seekable: true, saveNotes: true)!
        let accent = DubCue(start: 10, end: 14, text: "Écoutez !")
        other.setTrack(french)
        other.remember(accent, text: "Zuhören!", translator: "apple")
        other.sample(time: 11, playing: true, rate: 1, revision: 0, cues: [accent], at: now)
        other.sample(time: 12, playing: false, rate: 1, revision: 0, cues: [accent], at: now.advanced(by: .seconds(1)))
        saved.close()
        for search in ["écoutez", "ZUHÖREN"] {
            try expect(try await saved.list(query: search).count, 1)
            try expect(try await saved.book(identity.id, query: search).selected, french)
        }
        try expect(try await saved.book(identity.id, query: "第2部").selected, track)
        try expect(try await saved.book(identity.id, track: french, query: "第2部").selected, french)
        let post = VideoIdentity(fileKey: String(repeating: "b", count: 64), title: nil, duration: 59)!
        try expect(post.link(at: 3.125)?.absoluteString, nil)
        let replayID = UUID()
        let again = saved.begin(replayID, video: post, seekable: true, saveNotes: true)!
        again.setTrack(french)
        again.sample(time: 10, playing: true, rate: 2, revision: 0, cues: [accent], at: now)
        again.sample(time: 12, playing: true, rate: 2, revision: 0, cues: [accent], at: now.advanced(by: .seconds(1)))
        try expect(try await saved.book(post.id).lines.map(\.original), [accent.text])
        try await saved.delete(post.id)
        try expect(saved.begin(replayID, video: post, seekable: true, saveNotes: true) == nil, true)
        again.remember(accent, text: "Late result", translator: "apple")
        again.sample(time: 14, playing: false, rate: 2, revision: 0, cues: [accent], at: now.advanced(by: .seconds(2)))
        try expect(try await saved.book(post.id).lines.isEmpty, true)
        try expect(try await saved.book(post.id).ranges.isEmpty, true)
        try expect(try await saved.list().count, 1)
        let resumeID = UUID()
        _ = saved.begin(resumeID, video: identity, seekable: true, saveNotes: true)
        try expect(saved.seekTo(identity, seconds: 10), true)
        saved.finish(resumeID)
        try expect(saved.takeSeek(resumeID), nil)
        try expect(saved.begin(resumeID, video: identity, seekable: true, saveNotes: false) == nil, true)
        let continued = saved.begin(UUID(), video: identity, seekable: true, saveNotes: true)!
        continued.sample(time: 260, playing: true, rate: 2, revision: 0, at: now)
        continued.sample(time: 262, playing: false, rate: 2, revision: 0, at: now.advanced(by: .seconds(1)))
        saved.close()
        try expect(try await saved.book(identity.id).ranges.last, 260..<262)
        let rebooted = VideoNotes(directory: root, defaults: defaults)
        try expect(rebooted.begin(UUID(), video: post, seekable: true, saveNotes: false) == nil, true)
        try await rebooted.delete(nil)
        try expect(try await saved.list().count, 0)
        try expect(try await saved.book(identity.id).lines.count, 0)
    }
}
