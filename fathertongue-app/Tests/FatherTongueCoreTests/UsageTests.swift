import FatherTongueCore
import Foundation

extension CoreTests {
    @MainActor static func testUsage() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "local.fathertongue.test.usage." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        calendar.firstWeekday = 2
        var date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 23, minute: 59))!
        let stats = UsageStatistics(directory: root, defaults: defaults, calendar: calendar, now: { date })
        let file = root.appending(path: "daily.json")
        try expect(stats.totals(.today)[.dictations], 0)
        func record(_ delay: Int, snippet: Bool = false) {
            stats.dictation(characters: 30, recognized: 22, recording: .seconds(8),
                            completion: .seconds(1), recognition: .milliseconds(delay),
                            model: "Haas", replacements: snippet ? 0 : 2, snippet: snippet)
        }
        record(100)
        record(200)
        stats.text(characters: 0)
        stats.text(characters: "おはよう🌤️".count)
        stats.page()
        date = date.addingTimeInterval(61)
        record(900, snippet: true)
        stats.audioPhrase(reused: true)
        stats.playback(audioHit: true, translationHit: false)
        stats.playback(audioHit: false, translationHit: false)
        stats.model(.translation, "Haas", since: .now)
        let day = stats.totals(.today)
        try expect(day[.snippets], 1)
        try expect(day[.dictations], 1)
        try expect(day[.pages], 0)
        try expect(day[.recognized], 22)
        try expect(day[.replacements], 0)
        try expect(day[.recordingMS], 8000)
        try expect(day[.completionMS], 1000)
        try expect(day[.audioPhrases], 1)
        try expect(day[.translationHits], 1)
        try expect(day[.audioHits], 1)
        try expect(day.estimatedSavings(charactersPerMinute: 120), 6)
        try expect(day.estimatedSavings(charactersPerMinute: 600), 0)
        try expect(stats.totals(.week)[.characters], 30)
        let month = stats.totals(.month)
        try expect(month[.characters], 90)
        try expect(month[.textResults], 1)
        try expect(month[.textCharacters], 5)
        try expect(month[.replacements], 4)
        try expect(month[.corrected], 2)
        try expect(month.models.count, 2)
        try expect(month.models["dictation/Haas"]?.average, 0.4)
        date = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        try expect(stats.totals(.month)[.characters], 0)
        stats.enabled = false
        record(100)
        stats.text(characters: 30)
        stats.page()
        let persisted = try String(contentsOf: file, encoding: .utf8)
        try expect(persisted.contains("おはよう"), false)
        try expect(persisted.contains("2026-12-14"), true)
        let after = UsageStatistics(directory: root, defaults: defaults, calendar: calendar, now: { date })
        try expect(after.enabled, false)
        try expect(after.totals(.all)[.characters], 90)
        try expect(after.totals(.all)[.pages], 1)
        after.enabled = true
        after.page()
        after.reset()
        let clean = UsageStatistics(directory: root, defaults: defaults, calendar: calendar, now: { date })
        try expect(clean.enabled, true)
        try expect(clean.totals(.all)[.pages], 0)
        try expect(clean.totals(.all).models.isEmpty, true)
        try Data("invalid".utf8).write(to: file)
        let damaged = UsageStatistics(directory: root)
        damaged.page()
        damaged.flush()
        try expect(damaged.saveFailed, true)
        try expect(try String(contentsOf: file, encoding: .utf8), "invalid")
        damaged.reset()
        try expect(damaged.saveFailed, false)
    }

    @MainActor static func testPlaybackUsage() throws {
        let stats = UsageStatistics()
        let id = UUID(), clock = ContinuousClock.now
        func sample(_ t: Double, _ position: Double, _ playing: Bool, _ rev: Int = 0) {
            stats.sample(id, time: position, playing: playing, rate: 2, revision: rev,
                         at: clock.advanced(by: .seconds(t)))
        }
        sample(0, 50, true)
        sample(1, 52, true)
        sample(2, 54, false)
        sample(3, 54, false)
        sample(4, 54, true)
        sample(5, 500, true, 1)
        sample(6, 502, true, 1)
        sample(7, 50, true, 2)
        sample(8, 52, true, 2)
        sample(15, 66, true, 2)
        try expect(stats.totals(.today)[.watchMS], 4000)
        stats.enabled = false
        sample(16, 68, true, 2)
        stats.enabled = true
        sample(17, 70, true, 2)
        stats.sample(UUID(), time: 72, playing: true, rate: 2, revision: 2, at: clock.advanced(by: .seconds(18)))
        try expect(stats.totals(.today)[.watchMS], 4000)
        stats.flush()
        try expect(YouTubeDub.Status.playing("M1").isPlaying, true)
        try expect(YouTubeDub.Status.preparing.isPlaying, false)
    }
}
