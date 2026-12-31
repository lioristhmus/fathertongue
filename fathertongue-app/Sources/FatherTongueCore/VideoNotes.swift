import Foundation
import Observation

// Keep live captions in their own namespace so they cannot silently merge
// with old transcript, audio capture or file notebooks.
public struct VideoIdentity: Sendable, Hashable {
    public let id: String
    public let title: String
    public let duration: Double

    package init?(fileKey: String, title: String?, duration: Double) {
        guard fileKey.wholeMatch(of: /[a-f0-9]{64}/) != nil, duration.isFinite, duration > 0,
              duration <= 86_400, (title?.utf16.count ?? 0) <= 96,
              title?.rangeOfCharacter(from: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\"))) == nil
        else { return nil }
        self.id = "file:" + fileKey
        self.duration = duration
        self.title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public var isLocalFile: Bool { id.hasPrefix("file:") }

    package init?(youtube: String?, post: String?, index: Int = 1, title: String?, duration: Double) {
        guard duration.isFinite, duration > 0, duration <= 86_400 else { return nil }
        if let youtube, post == nil, youtube.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil {
            id = "yt:" + youtube
        } else if let post, youtube == nil, post.wholeMatch(of: /[0-9]{1,22}/) != nil, (1...4).contains(index) {
            id = "x:\(post):\(index)"
        } else { return nil }
        self.duration = duration
        self.title = String((title ?? "").split(whereSeparator: { $0.isWhitespace || $0.asciiValue == 0 })
            .joined(separator: " ").prefix(240))
    }

    package init?(liveService: String, videoId: String, index: Int?, title: String?, duration: Double) {
        guard (title?.utf16.count ?? 0) <= 120,
              title?.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let identity: VideoIdentity?
        switch liveService {
        case "youtube" where index == nil:
            identity = VideoIdentity(youtube: videoId, post: nil, title: title, duration: duration)
        case "x" where index != nil && title == nil:
            identity = VideoIdentity(youtube: nil, post: videoId, index: index ?? 0, title: nil, duration: duration)
        default: return nil
        }
        guard let identity else { return nil }
        self.id = "live:" + identity.id
        self.title = identity.title
        self.duration = identity.duration
    }

    public var isLiveCaption: Bool { id.hasPrefix("live:") }
    // Drawn YouTube subtitles use the observation clock. Native X tracks
    // and local files have precise media timestamps.
    var timestampToleranceMS: Int { id.hasPrefix("live:yt:") ? 800 : 0 }
    private var sourceID: String { isLiveCaption ? String(id.dropFirst(5)) : id }
    public var platform: String { isLocalFile ? "動画ファイル" : sourceID.hasPrefix("yt:") ? "YouTube" : "X" }
    public var name: String {
        if !title.isEmpty { return title }
        if isLocalFile { return "#" + String(id.dropFirst(5).prefix(10)) }
        return platform + " · " + String(sourceID.split(separator: ":")[1])
    }
    public func link(at seconds: Double) -> URL? {
        let parts = sourceID.split(separator: ":")
        guard !isLocalFile, seconds.isFinite else { return nil }
        let time = max(0, min(seconds, duration))
        if platform == "YouTube" {
            return URL(string: "https://www.youtube.com/watch?v=\(parts[1])&t=\(Int(time))s")
        }
        return URL(string: "https://x.com/i/web/status/\(parts[1])")
    }
}

public enum VideoTime {
    package static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    public static func label(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds))
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

public struct VideoTrack: Hashable, Sendable {
    public let pair: LanguagePair
    public let profile: String
    public let audio: Bool
    package init(pair: LanguagePair, engine: TranslationEngine, audio: Bool = false, scope: TranslationScope = .youtube) {
        self.pair = pair
        self.audio = audio
        if engine == .laya {
            let models = TranslationTier.allCases.map { scope.assigned($0)?.rawValue ?? "*" }
            profile = ([engine.rawValue, HubModel.selected(.classification)?.id ?? "standard"] + models)
                .joined(separator: "|")
        } else {
            profile = engine.rawValue
        }
    }
    init(pair: LanguagePair, profile: String, audio: Bool) {
        self.pair = pair; self.profile = profile; self.audio = audio
    }
    public var engine: String { String(profile.prefix { $0 != "|" }) }
}

public enum VideoNoteDisplay: String, CaseIterable, Sendable {
    case original, translation, both
}

public struct VideoLine: Sendable, Identifiable, Hashable {
    public var id: Int { start }
    let start: Int
    let end: Int
    public var seconds: Double { Double(start) / 1000 }
    public var until: Double { Double(end) / 1000 }
    public let original: String
    public let translation: String
    public let translator: String

    init(_ cue: DubCue, translation: String = "", translator: String = "") {
        start = VideoTime.ms(cue.start)
        end = max(start + 1, VideoTime.ms(cue.end))
        original = cue.text
        self.translation = translation
        self.translator = translator
    }

    func nearest(in rows: [VideoLine], tolerance: Int) -> VideoLine? {
        // At 2x YouTube can paint a whole line over half a second later.
        // Only use the wider window for matching full-length display cues.
        // Short interjections may be repeated intentionally in quick succession.
        let fullLine = end - start == 4_000 && original.count >= 12
        return rows.filter { row in
            guard row.original == original else { return false }
            let limit = fullLine && row.end - row.start == 4_000 ? tolerance : min(tolerance, 450)
            return abs(row.start - start) <= limit && abs(row.end - end) <= limit
        }.min { abs($0.start - start) < abs($1.start - start) }
    }

    public func matches(_ query: String) -> Bool {
        query.isEmpty || original.localizedCaseInsensitiveContains(query) || translation.localizedCaseInsensitiveContains(query)
    }

    public func text(for display: VideoNoteDisplay, separator: String = "\n") -> String {
        switch display {
        case .original: original
        case .translation: translation
        case .both: translation.isEmpty ? original : original + separator + translation
        }
    }
}

public struct VideoBookmark: Identifiable, Sendable {
    public let id: Int
    public let video: VideoIdentity
    public let track: VideoTrack
    public let line: VideoLine
}

public struct WatchedVideo: Identifiable, Sendable {
    public let video: VideoIdentity
    public var id: String { video.id }
    public let position: Double
    public let updated: Date
    public let watched: Double
}

public struct TranslationNotebook: Sendable {
    public let ranges: [Range<Double>]
    public let tracks: [VideoTrack]
    public let selected: VideoTrack?
    public let lines: [VideoLine]
    public let bookmarkedStarts: Set<Int>

    public func markdown(for video: VideoIdentity, track: VideoTrack, display: VideoNoteDisplay = .both) -> String {
        let title = "# \(video.name)\n\n\(track.pair.title) · \(track.engine)"
        let paragraphs = lines.compactMap { line -> String? in
            let content = line.text(for: display, separator: "  \n")
            guard !content.isEmpty else { return nil }
            let stamp = VideoTime.label(line.seconds)
            let link = video.link(at: line.seconds).map { "[\(stamp)](\($0.absoluteString))" } ?? stamp
            return "\(link)  \n\(content)"
        }
        return ([title] + paragraphs).joined(separator: "\n\n") + "\n"
    }
}

struct WatchUpdate: Sendable {
    let video: VideoIdentity
    let track: VideoTrack?
    let ranges: [Range<Int>]
    let lines: [VideoLine]
    let time: Date
}

// The player clock can stop for buffering, jump, loop, or run at a different
// speed. Only a positive, continuous advance from a playing sample is evidence
// of viewing. A seek target by itself is never a watched interval.
package struct VideoClock {
    package init() {}

    struct Point {
        let instant: ContinuousClock.Instant
        let time: Double
        let revision: Int
        let playing: Bool
        let rate: Double
    }
    private(set) var previous: Point?

    package mutating func sample(time: Double, playing: Bool, rate: Double, revision: Int,
                                 at instant: ContinuousClock.Instant = .now) -> Range<Double>? {
        let now = Point(instant: instant, time: time, revision: revision, playing: playing, rate: rate)
        defer { previous = now }
        guard let last = previous else { return nil }
        let elapsed = last.instant.duration(to: instant) / .seconds(1)
        let delta = time - last.time
        guard revision == last.revision, elapsed >= 0, elapsed < 3,
              last.playing, delta > 0, delta <= elapsed * max(last.rate, rate) + 0.35 else { return nil }
        return last.time..<time
    }
}

@Observable @MainActor
public final class VideoNotes {
    @ObservationIgnored let store: VideoNoteStore
    @ObservationIgnored private let defaults: UserDefaults
    public private(set) var revision = 0
    public private(set) var failed = false
    public var display: VideoNoteDisplay {
        didSet { defaults.set(display.rawValue, forKey: "videoNoteDisplay") }
    }
    @ObservationIgnored private var active: VideoVisit?
    // If the viewer deletes the open video, do not recreate it on the next heartbeat.
    @ObservationIgnored private var erasedSession: UUID?
    @ObservationIgnored private var seek: (id: UUID, seconds: Double)?
    package var currentID: String? { active?.video.id }

    package init(directory: URL = URL.applicationSupportDirectory.appending(path: "fathertongue/Video Notes"),
                 defaults: UserDefaults = .standard) {
        store = VideoNoteStore(directory: directory)
        self.defaults = defaults
        display = defaults.string(forKey: "videoNoteDisplay").flatMap(VideoNoteDisplay.init(rawValue:)) ?? .both
    }

    // Consent belongs to this playback only. Ignore the old global setting.
    package func begin(_ session: UUID, video: VideoIdentity, seekable: Bool, saveNotes: Bool) -> VideoVisit? {
        guard saveNotes, video.isLocalFile || video.isLiveCaption, erasedSession != session else { return nil }
        active?.finish()
        seek = nil
        let visit = VideoVisit(id: session, video: video, seekable: seekable, library: self)
        active = visit
        return visit
    }

    package func finish(_ session: UUID) {
        guard active?.id == session else { return }
        active?.finish()
        active = nil
        seek = nil
    }
    func write(_ update: WatchUpdate) {
        store.write(update) { [weak self] success in
            self?.failed = !success
            self?.revision &+= 1
        }
    }

    public func list(query: String = "") async throws -> [WatchedVideo] { try await store.list(query) }
    package func summary() async throws -> VideoSummary { try await store.summary() }
    public func book(_ id: String, track: VideoTrack? = nil, query: String = "") async throws -> TranslationNotebook {
        try await store.book(id, track: track, search: query)
    }
    public func bookmarks(query: String = "") async throws -> [VideoBookmark] {
        try await store.bookmarks(query)
    }
    public func setBookmarked(_ value: Bool, video: VideoIdentity, track: VideoTrack, line: VideoLine) async throws {
        try await store.setBookmarked(value, video.id, track, line.start)
        revision &+= 1
    }
    public func delete(_ video: String?) async throws {
        if let active, video == nil || active.video.id == video {
            erasedSession = active.id
            finish(active.id)
        }
        try await store.delete(video)
        revision &+= 1
    }
    public func seekTo(_ video: VideoIdentity, seconds: Double) -> Bool {
        guard seconds.isFinite, let active, active.seekable, active.video.id == video.id else { return false }
        seek = (active.id, min(max(0, seconds), active.video.duration))
        return true
    }
    package func takeSeek(_ session: UUID) -> Double? {
        guard seek?.id == session else { return nil }
        defer { seek = nil }
        return seek?.seconds
    }
    package func close() {
        if let active { finish(active.id) }
        store.drain()
    }
}

// One visit lives only for the authenticated browser session. The in-memory
// lookahead is separate from the persistent notebook in both directions.
@MainActor
package final class VideoVisit {
    let id: UUID
    let video: VideoIdentity
    let seekable: Bool
    private weak var library: VideoNotes?
    private var clock = VideoClock()
    private var track: VideoTrack?
    private var lastWindow: [DubCue] = []
    private var seen: [Int: DubCue] = [:]
    private var pending = Set<DubCue>()
    private var translated: [DubCue: VideoLine] = [:]
    private var checked = Set<DubCue>()
    private var changes: [Int: VideoLine] = [:]
    private var spans = [Range<Int>]()
    private var flushedAt: ContinuousClock.Instant?
    private(set) var closed = false

    init(id: UUID, video: VideoIdentity, seekable: Bool, library: VideoNotes) {
        self.id = id; self.video = video; self.seekable = seekable; self.library = library
    }

    package func setTrack(_ value: @autoclosure () -> VideoTrack) {
        if track == nil { track = value() }
    }

    package func sample(time: Double, playing: Bool, rate: Double, revision: Int,
                cues: [DubCue] = [], at now: ContinuousClock.Instant = .now) {
        guard !closed, (0...86_400).contains(time), (0.1...4).contains(rate), revision >= 0 else { return }
        defer { lastWindow = cues }
        guard let range = clock.sample(time: min(time, video.duration), playing: playing, rate: rate,
                                       revision: revision, at: now) else {
            if !playing { flush(at: now) }
            return
        }
        let low = VideoTime.ms(range.lowerBound), high = VideoTime.ms(range.upperBound)
        guard high > low else { return }
        // An opt-in live visit begins with a visible caption. Time spent with
        // captions disabled or in an ad must not become a viewing record.
        if video.isLiveCaption && lastWindow.isEmpty && cues.isEmpty {
            if !playing { flush(at: now) }
            return
        }
        // Keep order until the database transaction has recorded the true
        // last position (it can precede the furthest position after a rewind).
        if let last = spans.last, last.upperBound == low { spans[spans.count - 1] = last.lowerBound..<high }
        else { spans.append(low..<high) }
        if track != nil {
            for cue in lastWindow + cues where cue.start < range.upperBound && cue.end > range.lowerBound {
                let start = VideoTime.ms(cue.start)
                if seen[start] != cue {
                    if let old = seen[start] { pending.remove(old) }
                    if translated[cue] == nil { pending.insert(cue) }
                    seen[start] = cue
                    changes[start] = translated[cue] ?? VideoLine(cue)
                }
            }
        }
        if !playing || flushedAt.map({ $0.duration(to: now) >= .seconds(1) }) != false { flush(at: now) }
    }

    func finalSample(time: Double?, revision: Int?) {
        if let time, let revision, let last = clock.previous {
            sample(time: time, playing: false, rate: last.rate, revision: revision)
        }
    }

    func flush(at now: ContinuousClock.Instant = .now) {
        guard !closed, !spans.isEmpty || !changes.isEmpty else { return }
        library?.write(WatchUpdate(video: video, track: track, ranges: spans, lines: Array(changes.values), time: Date()))
        spans.removeAll(keepingCapacity: true)
        changes.removeAll(keepingCapacity: true)
        flushedAt = now
    }

    func finish() {
        flush()
        closed = true
        pending.removeAll()
        translated.removeAll()
        changes.removeAll()
        seen.removeAll()
        checked.removeAll()
    }

    package func remember(_ cue: DubCue, text: String, translator: String) {
        guard !closed, !text.isEmpty else { return }
        let line = VideoLine(cue, translation: text, translator: translator)
        pending.remove(cue)
        translated[cue] = line
        if seen[line.start] == cue {
            changes[line.start] = line
            if clock.previous?.playing != true { flush() }
        }
    }

    func missingText(excluding failed: Set<DubCue>) -> DubCue? {
        guard !closed else { return nil }
        return pending.first { !failed.contains($0) }
    }

    package func reuse(_ cues: [DubCue]) async -> [DubCue: VideoLine] {
        guard !closed, let track, let library, !cues.isEmpty else { return [:] }
        let missing = cues.filter { translated[$0] == nil && !checked.contains($0) }
        let starts = missing.map { VideoTime.ms($0.start) }
        if let from = starts.min(), let to = starts.max() {
            let tolerance = video.timestampToleranceMS
            let records = try? await library.store.cached(video.id, track: track,
                                                           from: max(0, from - tolerance), through: to + tolerance)
            guard !closed, !Task.isCancelled else { return [:] }
            if let records {
                for cue in missing {
                    checked.insert(cue)
                    guard let row = VideoLine(cue).nearest(in: records, tolerance: tolerance),
                          !row.translation.isEmpty else { continue }
                    remember(cue, text: row.translation, translator: row.translator)
                }
            }
        }
        var result: [DubCue: VideoLine] = [:]
        for cue in cues { result[cue] = translated[cue] }
        return result
    }
}
