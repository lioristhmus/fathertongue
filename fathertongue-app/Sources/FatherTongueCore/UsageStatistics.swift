import Foundation
import Observation

// This is deliberately a set of daily totals, not an event log. Never pass an
// utterance, page title/URL, app identity or video identifier to the store.
package enum UsageMetric: String, Sendable {
    case dictations, characters, recognized, recordingMS, completionMS, corrected, replacements, snippets
    case textResults, textCharacters, pages, audioPhrases, watchMS, audioHits, translationHits
}

package struct ModelUsage: Codable, Sendable {
    package enum Kind: String, Codable, Sendable { case dictation, recognition, translation, classification, speech, writing }
    package let kind: Kind
    package let name: String
    package var count = 0
    package var milliseconds = 0
    package var average: Double { Double(milliseconds) / Double(max(1, count)) / 1000 }
}

package struct UsageTotals: Codable, Sendable {
    private var values = [String: Int]()
    package private(set) var models = [String: ModelUsage]()
    package subscript(_ key: UsageMetric) -> Int {
        get { values[key.rawValue, default: 0] }
        set { values[key.rawValue] = newValue }
    }

    package func estimatedSavings(charactersPerMinute: Int) -> Double {
        let typed = Double(self[.characters]) * 60 / Double(max(1, charactersPerMinute))
        return max(0, typed - Double(self[.recordingMS] + self[.completionMS]) / 1000)
    }

    fileprivate mutating func add(_ sample: ModelUsage) {
        let key = sample.kind.rawValue + "/" + sample.name
        if var row = models[key] {
            row.count += sample.count
            row.milliseconds += sample.milliseconds
            models[key] = row
        } else { models[key] = sample }
    }

    fileprivate mutating func combine(_ day: Self) {
        values.merge(day.values, uniquingKeysWith: +)
        for row in day.models.values { add(row) }
    }
}

@MainActor @Observable
package final class UsageStatistics {
    package enum Period: String, CaseIterable { case today, week, month, all }
    // In-memory until the application explicitly opens its own storage.
    package static var shared = UsageStatistics()
    package var enabled: Bool {
        didSet {
            defaults?.set(enabled, forKey: "usageEnabled")
            video = nil
            if !enabled { flush() }
        }
    }
    package private(set) var saveFailed = false
    private var revision = 0
    @ObservationIgnored private var days = [String: UsageTotals]()
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var video: (id: UUID, clock: VideoClock)?
    @ObservationIgnored private var unreadable = false
    @ObservationIgnored private var dirty = false
    private let directory: URL?
    private let defaults: UserDefaults?
    private let calendar: Calendar
    private let now: () -> Date
    private let writer = DispatchQueue(label: "local.fathertongue.usage", qos: .utility)
    private var file: URL? { directory?.appending(path: "daily.json") }

    package init(directory: URL? = nil, defaults: UserDefaults? = nil,
                 calendar: Calendar = .autoupdatingCurrent, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        enabled = defaults?.object(forKey: "usageEnabled") as? Bool ?? true
        if let file, FileManager.default.fileExists(atPath: file.path) {
            do { days = try JSONDecoder().decode([String: UsageTotals].self, from: Data(contentsOf: file)) }
            catch { unreadable = true; saveFailed = true }
        }
    }

    // Keep civil day boundaries in the user's time zone, independent of UI language.
    private func key(_ date: Date) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    package func totals(_ period: Period) -> UsageTotals {
        _ = revision
        let today = now()
        let start: String
        switch period {
        case .today: start = key(today)
        case .week: start = key(calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today)
        case .month: start = key(calendar.dateInterval(of: .month, for: today)?.start ?? today)
        case .all: start = ""
        }
        let end = key(today)
        var total = UsageTotals()
        for (day, values) in days where period == .all || (day >= start && day <= end) { total.combine(values) }
        return total
    }

    private func update(_ body: (inout UsageTotals) -> Void) {
        guard enabled, !unreadable else { return }
        body(&days[key(now()), default: UsageTotals()])
        dirty = true
        // Coalesce audio/video samples and keep the UI and file off the playback cadence.
        guard pending == nil else { return }
        revision += 1
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.save()
        }
    }

    // A background snapshot must never overtake an explicit reset or exit.
    package func flush() { save(wait: true) }

    private func save(wait: Bool = false) {
        pending?.cancel()
        pending = nil
        guard dirty, !unreadable else {
            if wait { writer.sync {} }
            return
        }
        revision += 1
        dirty = false
        guard let file, let directory else { return }
        let snapshot = days
        if wait {
            saveFailed = !writer.sync { Self.write(snapshot, to: file, in: directory) }
            dirty = saveFailed
            return
        }
        let generation = revision
        writer.async { [weak self] in
            let success = Self.write(snapshot, to: file, in: directory)
            Task { @MainActor in
                guard let self, self.revision == generation else { return }
                self.saveFailed = !success
                if !success { self.dirty = true }
            }
        }
    }

    private nonisolated static func write(_ days: [String: UsageTotals], to file: URL, in directory: URL) -> Bool {
        do {
            let manager = FileManager.default
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(days).write(to: file, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch { return false }
    }

    package func reset() {
        days.removeAll()
        video = nil
        unreadable = false
        dirty = true
        flush()
    }

    private static func ms(_ duration: Duration) -> Int {
        Int((max(0, duration / .seconds(1)) * 1000).rounded())
    }

    package func dictation(characters: Int, recognized: Int, recording: Duration, completion: Duration,
                           recognition: Duration, model: String, replacements: Int, snippet: Bool) {
        guard characters > 0 else { return }
        update {
            $0[.dictations] += 1
            $0[.characters] += characters
            $0[.recognized] += recognized
            $0[.recordingMS] += Self.ms(recording)
            $0[.completionMS] += Self.ms(completion)
            if snippet { $0[.snippets] += 1 }
            if replacements > 0 {
                $0[.corrected] += 1
                $0[.replacements] += replacements
            }
            $0.add(.init(kind: .dictation, name: model, count: 1, milliseconds: Self.ms(recognition)))
        }
    }

    package func model(_ kind: ModelUsage.Kind, _ name: String, since start: ContinuousClock.Instant) {
        guard !Task.isCancelled else { return }
        update { $0.add(.init(kind: kind, name: name, count: 1, milliseconds: Self.ms(start.duration(to: .now)))) }
    }

    package func text(characters: Int) {
        guard characters > 0 else { return }
        update { $0[.textResults] += 1; $0[.textCharacters] += characters }
    }

    package func page() { update { $0[.pages] += 1 } }

    package func audioPhrase(reused: Bool) {
        update {
            $0[.audioPhrases] += 1
            if reused { $0[.translationHits] += 1 }
        }
    }

    package func playback(audioHit: Bool, translationHit: Bool) {
        guard audioHit || translationHit else { return }
        update {
            if audioHit { $0[.audioHits] += 1 }
            if translationHit { $0[.translationHits] += 1 }
        }
    }

    // The session ID and positions are transient. A seek, stall, preview or
    // pause must never contribute the skipped media time to elapsed viewing.
    package func sample(_ id: UUID, time: Double?, playing: Bool?, rate: Double?, revision: Int?,
                        at instant: ContinuousClock.Instant = .now) {
        guard enabled, let time, time.isFinite, time >= 0, let playing, let rate, (0.1...4).contains(rate),
              let revision else { return }
        if video?.id != id { video = (id, VideoClock()) }
        let speed = video?.clock.previous?.rate ?? rate
        guard let range = video?.clock.sample(time: time, playing: playing, rate: rate,
                                              revision: revision, at: instant) else { return }
        let elapsed = (range.upperBound - range.lowerBound) / speed
        update { $0[.watchMS] += Int((elapsed * 1000).rounded()) }
    }

    package func end(_ id: UUID, time: Double?, revision: Int?) {
        guard video?.id == id else { return }
        sample(id, time: time, playing: false, rate: video?.clock.previous?.rate, revision: revision)
        video = nil
    }
}
