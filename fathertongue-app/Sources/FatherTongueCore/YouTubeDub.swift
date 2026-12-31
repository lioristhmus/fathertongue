@preconcurrency import AVFoundation
import CoreAudio
import Darwin
import Foundation
import Network
import Observation
import os

package struct DubCue: Decodable, Hashable, Sendable {
    package let start: Double
    package let end: Double
    package let text: String

    package init(start: Double, end: Double, text: String) {
        self.start = start; self.end = end; self.text = text
    }
}

// Make one pacing decision per phrase. Use nearby silence before speeding up.
// If the voice would become unintelligible, give it time on the video clock.
package struct DubPacing {
    package let tempo: Double
    package let videoRate: Double
    package static let grace = 1.6

    // Supertonic's normal generation speed is 1.05. Share the work with
    // the time-pitch unit instead of stretching a normal voice by >2x.
    package static let normalVoice = 1.05
    package static func voiceSpeed(at rate: Double) -> Double {
        normalVoice + 0.22 * min(1, max(0, rate - 1))
    }

    // A background tab may report less often than the local prediction window.
    package static func discontinuity(delta: Double, elapsed: Double, rate: Double) -> Bool {
        delta < -0.65 || delta > elapsed * rate + 0.65
    }

    package init(seconds: Double, point: Double, end: Double, next: Double?, duration: Double, requested: Double,
                 continuousStart: Double? = nil, voiceSpeed: Double = normalVoice) {
        if let start = continuousStart {
            // Only adjust speech, once per phrase. Repay modest lag over several
            // seconds and use the available silence before the next utterance.
            let lag = max(0, (point - start) / requested - 0.35)
            let room = min(duration, max(end, next ?? end) + 0.8) - point
            let ceiling = min(2.35, 1.5 + 0.85 * max(0, requested - 1))
            // Recover within roughly seven seconds of *video* for live
            // high-speed synthesis, without increasing the speed ceiling.
            let recovery = voiceSpeed > Self.normalVoice ? 7 / max(1, min(2, requested)) : 7
            let base = max(0.8, requested * (1 + min(0.4, lag / recovery)))
            // A clip can outlive a rate change or be reused after seeking back.
            // Account for its actual synthesis setting even at the new rate.
            let ratio = voiceSpeed / Self.normalVoice
            tempo = min(ceiling / ratio, max(base / ratio, seconds * requested / max(0.1, room)))
            videoRate = requested
            return
        }
        let boundary = min(duration, max(end, next ?? end))
        let target = min(duration, min(end + Self.grace, boundary + 0.55))
        let ceiling = min(2.1, 1.32 + 0.75 * max(0, requested - 1))
        let base = min(ceiling, max(0.8, requested))
        tempo = min(ceiling, max(base, seconds * requested / max(0.1, target - point)))
        let deadline = min(duration, boundary + Self.grace)
        videoRate = min(requested, max(0.25, (deadline - point) / (seconds / tempo + 0.18)))
    }
}

// Translate contiguous paragraphs in one local call. Only attach text to
// timestamps if every paragraph survives exactly once in the original order.
package enum DubParagraphs {
    private static func tag(_ index: Int) -> String { String(format: "[%02d]", index) }

    package static func join(_ texts: [String]) -> String {
        texts.enumerated().map { tag($0.offset) + " " + $0.element }.joined(separator: "\n\n")
    }

    package static func split(_ output: String, count: Int) -> [String]? {
        let lines = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count == count else { return nil }
        var result: [String] = []
        for (index, line) in lines.enumerated() {
            let marker = tag(index)
            guard line.hasPrefix(marker) else { return nil }
            let text = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, !text.contains(/\[[0-9]{2}\]/) else { return nil }
            result.append(text)
        }
        return result
    }
}

package struct DubRequest: Decodable {
    enum Action: String, Decodable { case localFile, visibleCaption, stop }
    let action: Action
    let session: UUID
    let service: String?
    let videoId: String?
    let mediaIndex: Int?
    let authorized: Bool?
    let saveNotes: Bool?
    let fileKey: String?
    let noteName: String?
    let revision: Int?
    let time: Double?
    let rate: Double?
    let duration: Double?
    let playing: Bool?
    let cues: [DubCue]?

    package var video: VideoIdentity? {
        guard saveNotes == true, let duration else { return nil }
        if action == .visibleCaption, let service, let videoId {
            return VideoIdentity(liveService: service, videoId: videoId, index: mediaIndex,
                                 title: noteName, duration: duration)
        }
        guard action == .localFile, authorized == true, let fileKey else { return nil }
        return VideoIdentity(fileKey: fileKey, title: noteName, duration: duration)
    }

    // Also validate the native boundary. Decodable alone ignores unexpected
    // keys, so a stale or mixed protocol must fail before it reaches playback.
    package static func parse(_ data: Data) -> DubRequest? {
        guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        let common: Set<String> = ["action", "session", "revision", "time"]
        if let time = message.time, !(0...86_400).contains(time) { return nil }
        if let revision = message.revision, revision < 0 { return nil }
        if message.action == .stop { return common.isSuperset(of: fields.keys) ? message : nil }
        var keys = common.union(["saveNotes", "rate", "duration", "playing", "cues"])
        guard let save = message.saveNotes, message.playing != nil,
              message.revision != nil, let time = message.time, let duration = message.duration,
              duration > 0, duration <= 86_400, time <= duration, let rate = message.rate,
              (0.1...4).contains(rate), let cues = message.cues, cues.count <= 20,
              let rows = fields["cues"] as? [[String: Any]], rows.allSatisfy({ $0.count == 3 }),
              cues.allSatisfy({ $0.start >= 0 && $0.end > $0.start && $0.end <= duration &&
                  $0.end > time - 0.25 && $0.start < time + 45 && $0.text.utf16.count <= 700 &&
                  !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              zip(cues, cues.dropFirst()).allSatisfy({ $0.start < $1.start })
        else { return nil }
        if message.action == .visibleCaption {
            guard let service = message.service, ["youtube", "x"].contains(service), cues.count <= 1,
                  cues.allSatisfy({ message.playing == true && $0.start <= time && time < $0.end })
            else { return nil }
            keys.insert("service")
            if save {
                keys.insert("videoId")
                keys.insert(service == "youtube" ? "noteName" : "mediaIndex")
            }
        } else {
            guard message.authorized == true else { return nil }
            keys.insert("authorized")
            if save { keys.formUnion(["fileKey", "noteName"]) }
        }
        if save && message.video == nil { return nil }
        return keys.isSuperset(of: fields.keys) ? message : nil
    }
}

private struct DubReply: Encodable {
    var contextCount: Int?
    var waiting = false
    var start: Double?
    var rendered: Double?
    var peak: Float?
    var outputRate: Float?
    var error: String?
    var voiceMode: String?
    var voiceName: String?
    var originalVolume: Double?
    var seekTime: Double?
    var translationCached: Bool?
    var saving: Bool?
}

public typealias YouTubeVoiceEngine = SpeechVoiceEngine

public struct YouTubeDubSettings {
    let allowed: Bool
    let device: AudioDeviceID?
    let voice: String?
    let volume: Float
    let engine: YouTubeVoiceEngine
    let source: SpeechLanguage?
    let target: SpeechLanguage
    let supertonicVoice: SupertonicVoice
    let translationEngine: TranslationEngine

    public init(allowed: Bool, device: AudioDeviceID? = nil, voice: String? = nil, volume: Float = 0.8,
                engine: YouTubeVoiceEngine = .system,
                source: SpeechLanguage? = nil, target: SpeechLanguage = .systemDefault,
                supertonicVoice: SupertonicVoice = .defaultVoice, translationEngine: TranslationEngine = .apple) {
        self.allowed = allowed
        self.device = device
        self.voice = voice
        self.volume = volume
        self.engine = engine
        self.source = source
        self.target = target
        self.supertonicVoice = supertonicVoice
        self.translationEngine = translationEngine
    }
}

@MainActor @Observable
public final class YouTubeDub {
    public private(set) var active = false
    public private(set) var liveService: String?
    public private(set) var detectedSource: SpeechLanguage?
    public enum Status: Equatable {
        case idle, unavailable, connecting, preparing, playing(String)
        public var isPlaying: Bool {
            if case .playing = self { return true }
            return false
        }
    }
    public private(set) var status = Status.idle
    public private(set) var transcript = LiveTranscript()

    public func setTranslatedVolume(_ value: Float) {
        volume = max(0, min(value, 1))
        output?.configure(rate: outputRate ?? 1, volume: volume)
    }

    private struct Clip {
        let audio: AVAudioPCMBuffer
        let peak: Float
        let voiceSpeed: Double
        var seconds: Double { Double(audio.frameLength) / audio.format.sampleRate }
    }

    private enum PreparationFailure: Error { case translationModel, translationUnsupported }

    public let notes: VideoNotes
    private let cache: YouTubeDubCache
    @ObservationIgnored private var visit: VideoVisit?
    @ObservationIgnored private var missed = Set<DubCue>()
    private var translation: OnDeviceTranslation?
    private var translationEngine = TranslationEngine.apple
    private var originalVolume = 0.0

    public func setOriginalVolume(_ volume: Double) { originalVolume = max(0, min(volume, 1)) }
    private var target: SpeechLanguage = .en
    private var socket: DubSocket?
    private var session: UUID?
    private var savedVideo: VideoIdentity?
    private var sourceWindow: [DubCue] = []
    private struct Caption {
        let text: String
        let count: Int
        let translator: String
        let reused: Bool
    }
    private var paragraphs: [DubCue: Caption] = [:]
    private var batchFailed = false
    private var stoppedSessions: [UUID] = []
    private var timeline: [DubCue] = []
    private var clips: [DubCue: Clip] = [:]
    private var preparationErrors: [DubCue: (attempts: Int, retryAt: ContinuousClock.Instant, message: String)] = [:]
    private let logger = Logger(subsystem: "local.fathertongue.listening", category: "YouTubeDub")
    private var speech: SpeechPCM?
    private var supertonic: SupertonicSpeech?
    private var supertonicVoice: SupertonicVoice = .defaultVoice
    private var engine: YouTubeVoiceEngine = .system
    private var preparation: Task<Void, Never>?
    private var preparationID = UUID()
    private var ticker: Task<Void, Never>?
    private var output: AudioPlayback?
    private var reconnect: (attempts: Int, at: ContinuousClock.Instant)?
    private var current: DubCue?
    private var observedAt = ContinuousClock.now
    private var time = 0.0
    private var rate = 1.0
    private var revision = -1
    private var playing = false
    private var failure: String?
    private var outputRate: Float?
    private var voice: String?
    private var volume: Float = 0.8
    private var requestedRate = 1.0
    private var duration = Double.infinity
    private var lastStart = -1.0

    public convenience init() { self.init(notes: VideoNotes(), cache: YouTubeDubCache()) }

    package init(notes: VideoNotes, cache: YouTubeDubCache) {
        self.notes = notes; self.cache = cache
    }

    public var supertonicInstalled: Bool { SupertonicVoice.isInstalled }
    package func cacheBytes() async throws -> Int64 { try await cache.byteCount() }
    package func clearLegacyCache() async throws { try await cache.clear() }

    public func listen(configuration: @escaping @MainActor () -> YouTubeDubSettings) {
        do {
            let socket = try DubSocket { [weak self] request in
                guard let self else { return DubReply(error: "DUB_APP_UNAVAILABLE") }
                return self.receive(request, configuration: configuration)
            }
            socket.failed = { [weak self] in
                self?.status = .unavailable
            }
            self.socket = socket
        } catch {
            status = .unavailable
        }
    }

    public func close() {
        stop()
        notes.close()
        socket?.close()
        socket = nil
    }

    public func stop() {
        if let session {
            notes.finish(session)
            rememberStop(session)
        }
        visit = nil
        missed.removeAll()
        session = nil
        savedVideo = nil
        liveService = nil
        sourceWindow.removeAll()
        paragraphs.removeAll()
        batchFailed = false
        active = false
        transcript = LiveTranscript()
        status = .idle
        ticker?.cancel()
        ticker = nil
        cancelPreparation()
        translation?.stop()
        translation = nil
        output?.stop()
        output = nil
        reconnect = nil
        playing = false
        revision = -1
        lastStart = -1
        current = nil
        outputRate = nil
        failure = nil
        timeline.removeAll()
        clips.removeAll()
        preparationErrors.removeAll()
    }

    private func rememberStop(_ id: UUID) {
        guard !stoppedSessions.contains(id) else { return }
        stoppedSessions.append(id)
        if stoppedSessions.count > 16 { stoppedSessions.removeFirst() }
    }

    private func receive(_ request: DubRequest,
                         configuration: () -> YouTubeDubSettings) -> DubReply {
        if request.action == .stop {
            if session == request.session {
                UsageStatistics.shared.end(request.session, time: request.time, revision: request.revision)
                visit?.finalSample(time: request.time, revision: request.revision)
                stop()
            }
            else { rememberStop(request.session) }
            return DubReply()
        }
        guard !stoppedSessions.contains(request.session) else { return DubReply(error: "DUB_ENDED") }
        guard let time = request.time, let rate = request.rate, let duration = request.duration,
              let playing = request.playing, let revision = request.revision, let cues = request.cues
        else { return DubReply(error: "INVALID_REQUEST") }

        if let session {
            guard session == request.session else { return DubReply(error: "DUB_BUSY") }
            guard liveService == request.service, savedVideo == request.video, self.duration == duration,
                  revision >= self.revision else {
                return DubReply(error: "INVALID_REQUEST")
            }
        }
        if let failure {
            stop()
            return DubReply(error: failure)
        }
        if session == nil {
            let settings = configuration()
            guard settings.allowed else { return DubReply(error: "DUB_BUSY") }
            if settings.engine == .supertonic {
                guard SupertonicVoice.supports(settings.target) else { return DubReply(error: "DUB_ENGINE_LANGUAGE") }
                guard supertonicInstalled else { return DubReply(error: "DUB_SUPERTONIC_SETUP") }
            }
            // The browser can signal readiness while the first caption is
            // still forming. Do not wait on translation or disk lookups.
            if request.action == .visibleCaption && settings.engine == .supertonic {
                supertonic = try? SupertonicSpeech()
            }
            do {
                output = try AudioPlayback(device: settings.device, rate: 1, volume: settings.volume)
            } catch {
                supertonic?.stop()
                supertonic = nil
                return DubReply(error: "DUB_AUDIO")
            }
            session = request.session
            liveService = request.service
            voice = settings.voice
            engine = settings.engine
            translationEngine = settings.translationEngine
            target = settings.target
            detectedSource = nil
            translation = settings.source.map { OnDeviceTranslation(pair: .init(source: $0, target: target), engine: translationEngine, scope: TranslationScope.youtubeLinked() ? .audio : .youtube) }
            status = .connecting
            savedVideo = request.video
            if let savedVideo {
                visit = notes.begin(request.session, video: savedVideo, seekable: true, saveNotes: request.saveNotes == true)
            }
            supertonicVoice = settings.supertonicVoice
            volume = settings.volume
            active = true
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(28))
                    guard !Task.isCancelled, let self else { return }
                    if self.observedAt.duration(to: .now) > .seconds(2) {
                        self.stop()
                        return
                    }
                    self.update()
                }
            }
        }

        if translation == nil, !cues.isEmpty {
            let sample = cues.prefix(10).map(\.text).joined(separator: " ")
            guard let source = SpeechLanguage.detect(in: sample) else {
                // A live track can open on a timestamp, a name or a symbol.
                // Wait for actual speech, without enabling a different track.
                if liveService != nil {
                    observedAt = .now
                    return DubReply(waiting: true, saving: visit?.closed == false && !notes.failed)
                }
                stop()
                return DubReply(error: "DUB_SOURCE_LANGUAGE")
            }
            detectedSource = source
            translation = OnDeviceTranslation(pair: .init(source: source, target: target), engine: translationEngine, scope: TranslationScope.youtubeLinked() ? .audio : .youtube)
        }

        if let translation {
            visit?.setTrack(VideoTrack(pair: translation.pair, engine: translation.engine,
                                       scope: TranslationScope.youtubeLinked() ? .audio : .youtube))
        }
        // Never count a local timer prediction, an audio hold, or a prefetched
        // cue as viewing. Only browser samples can move the history cursor.
        visit?.sample(time: time, playing: playing, rate: rate, revision: revision, cues: cues)
        UsageStatistics.shared.sample(request.session, time: time, playing: playing, rate: rate, revision: revision)

        let reset = self.revision != revision || DubPacing.discontinuity(
            delta: time - self.time, elapsed: sampleAge, rate: max(rate, self.rate))
        if reset {
            transcript = LiveTranscript()
            if engine != .supertonic {
                cancelPreparation()
            } else if liveService != nil {
                // A Supertonic worker has one pipe and one output file. Let
                // the cancelled task drain its reply before reusing either.
                // Never tear down the loaded model on a seek or ad break.
                preparation?.cancel()
            }
            interruptAudio()
            lastStart = cues.last(where: { $0.end <= time })?.start ?? -1
            timeline.removeAll()
        }

        // Keep pending phrases when the browser slides past their caption end.
        // A seek explicitly drops that backlog and starts a new playback pass.
        sourceWindow = cues
        let first = cues.first?.start ?? .infinity
        // Keep the first few phrases while local models warm up. Don't carry a
        // stale queue indefinitely if inference is much slower than playback.
        let retention = (liveService == nil ? 12.0 : 3.0) * max(1, rate)
        let pending = timeline.filter { $0.start > lastStart && $0.start < first && $0.end >= time - retention }
        timeline = pending + cues.filter { $0.start > lastStart && (!reset || $0.end > time) }
        preparationErrors = preparationErrors.filter { timeline.contains($0.key) }
        if paragraphs.count > 60 {
            paragraphs = paragraphs.filter { clips[$0.key] != nil || timeline.contains($0.key) || sourceWindow.contains($0.key) }
        }
        self.time = time
        self.rate = rate
        self.playing = playing
        self.revision = revision
        self.observedAt = .now
        self.duration = duration
        let requested = rate
        if let current, let clip = clips[current], let output, output.isRunning {
            if abs(requestedRate - requested) > 0.01 {
                let pacing = pace(current, seconds: max(0, clip.seconds - output.dubRendered), at: time, requested: requested)
                outputRate = Float(pacing.tempo)
                output.configure(rate: Float(pacing.tempo), volume: volume)
            }
            output.setDubPlaying(playing)
        }
        requestedRate = requested
        update()
        let cue = current ?? candidate(at: time, lookahead: 0.25)
        let clip = cue.flatMap { clips[$0] }
        let waiting = current == nil && cue != nil && clip == nil
        return DubReply(contextCount: current.flatMap { paragraphs[$0]?.count }, waiting: waiting, start: current?.start,
                        rendered: current == nil ? nil : output?.dubRendered,
                        peak: current.flatMap { clips[$0]?.peak }, outputRate: outputRate,
                        voiceMode: clip == nil ? nil : engine.rawValue,
                        voiceName: clip == nil ? nil : voiceName,
                        originalVolume: originalVolume,
                        seekTime: notes.takeSeek(request.session), translationCached: cue.flatMap { paragraphs[$0]?.reused },
                        saving: visit?.closed == false && !notes.failed)
    }

    private var voiceName: String? {
        switch engine {
        case .supertonic: supertonicVoice.rawValue
        case .system: nil
        }
    }

    private var sampleAge: Double {
        let elapsed = observedAt.duration(to: .now)
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    private var position: Double {
        playing ? time + min(sampleAge, 0.4) * rate : time
    }

    private func candidate(at point: Double, lookahead: Double = 0) -> DubCue? {
        timeline.first { $0.start > lastStart && $0.start <= point + lookahead }
    }

    private func pace(_ cue: DubCue, seconds: Double, at point: Double, requested: Double) -> DubPacing {
        DubPacing(seconds: seconds, point: point, end: cue.end,
                  next: timeline.first(where: { $0.start > cue.start })?.start,
                  duration: duration, requested: requested, continuousStart: cue.start,
                  voiceSpeed: clips[cue]?.voiceSpeed ?? DubPacing.normalVoice)
    }

    private func update() {
        guard active, failure == nil, var output else { return }
        let point = position
        if current != nil && (!output.hasDubClip || !output.isRunning) {
            current = nil
            outputRate = nil
        }
        let cue = candidate(at: point)
        if current == nil, let cue, let error = preparationErrors[cue], error.attempts >= 3 {
            failure = error.message
            interruptAudio()
            return
        }
        if preparation == nil, let next = timeline.first(where: { cue in
            guard cue.start > lastStart, clips[cue] == nil else { return false }
            guard let error = preparationErrors[cue] else { return true }
            return error.attempts < 3 && error.retryAt <= .now
        }) {
            prepare(next)
        } else if preparation == nil, liveService == nil || (playing && lastStart >= 0 && cue == nil),
                  let missing = visit?.missingText(excluding: missed) {
            // A watched cue can still need a translation after a seek.
            // Give the first live phrase at the destination priority.
            if let saved = paragraphs[missing] {
                if saved.text.isEmpty { missed.insert(missing) }
                else { visit?.remember(missing, text: saved.text, translator: saved.translator) }
            } else {
                prepare(missing, textOnly: true)
            }
        }
        guard current == nil else { return }
        guard playing, let cue, let clip = clips[cue] else {
            status = cue != nil && cue.flatMap { clips[$0] } == nil
                ? .preparing : .connecting
            return
        }
        if let reconnect, reconnect.at > .now { return }
        let pacing = pace(cue, seconds: clip.seconds, at: point, requested: requestedRate)
        do {
            // macOS can invalidate the engine while a player is switching
            // sources. Only reconnect when the new passage is ready, using
            // the same selected device. Never replay the old queue.
            if liveService != nil && !output.isRunning {
                let device = output.output
                output.stop()
                output = try AudioPlayback(device: device, rate: 1, volume: volume)
                self.output = output
            }
            try output.playDubClip(clip.audio, rate: Float(pacing.tempo), volume: volume, live: liveService != nil)
            reconnect = nil
            UsageStatistics.shared.playback(audioHit: false, translationHit: paragraphs[cue]?.reused == true)
            current = cue
            // Only show cues that have actually reached playback, never prefetches.
            transcript.complete(cue.text, translation: paragraphs[cue]?.text ?? "")
            lastStart = cue.start
            outputRate = Float(pacing.tempo)
            let label = voiceName.map { "\(engine.title) · \($0)" } ?? "macOS標準音声"
            status = .playing(label)
        } catch {
            let problem = error as NSError
            logger.error("Playback error: \(problem.domain, privacy: .public) \(problem.code)")
            if liveService != nil && !output.isRunning, (reconnect?.attempts ?? 0) < 2 {
                reconnect = ((reconnect?.attempts ?? 0) + 1, .now.advanced(by: .milliseconds(300)))
                status = .connecting
                return
            }
            failure = "DUB_AUDIO"
            interruptAudio()
        }
    }

    private func interruptAudio() {
        guard current != nil else { return }
        output?.stopDubClip()
        current = nil
        outputRate = nil
    }

    private func cancelPreparation() {
        preparationID = UUID()
        supertonic?.stop()
        supertonic = nil
        preparation?.cancel()
        preparation = nil
        speech?.stop()
        speech = nil
    }

    private func loadNotes(for cue: DubCue) async {
        guard let visit, !visit.closed else { return }
        let window = sourceWindow + timeline
        let candidates = Array(Set([cue] + window)).filter { paragraphs[$0] == nil }
        let rows = await visit.reuse(candidates)
        guard self.visit === visit, !Task.isCancelled else { return }
        for (row, line) in rows {
            paragraphs[row] = Caption(text: line.translation, count: 1, translator: line.translator, reused: true)
        }
    }

    private func remember(_ cue: DubCue, _ text: String, using engine: TranslationEngine, count: Int = 1) {
        paragraphs[cue] = Caption(text: text, count: count, translator: engine.rawValue, reused: false)
        visit?.remember(cue, text: text, translator: engine.rawValue)
    }

    private func prepare(_ cue: DubCue, textOnly: Bool = false) {
        guard let translation else { return }
        let id = UUID()
        preparationID = id
        preparation = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.preparationID == id {
                    self.preparation = nil
                    // Start a ready clip (or the destination after a seek)
                    // without another timer cycle.
                    if self.liveService != nil { self.update() }
                }
            }
            do {
                try Task.checkCancellation()
                // Look up saved text before loading, classifying or invoking a model.
                await self.loadNotes(for: cue)
                try Task.checkCancellation()
                guard self.preparationID == id else { return }
                let converter = PCMConverter(output: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!)
                var parts: [AVAudioPCMBuffer] = []
                var frames: AVAudioFrameCount = 0
                func append(_ part: AVAudioPCMBuffer) throws {
                    let sample = try converter.convert(part)
                    frames += sample.frameLength
                    guard frames <= 48_000 * 30 else { throw AudioFailure("動画読み上げ区間が長すぎます。") }
                    parts.append(sample)
                }
                // Load the voice worker while the translation model warms up.
                if !textOnly, self.engine == .supertonic, self.supertonic == nil {
                    self.supertonic = try SupertonicSpeech()
                }
                // Classify nearby subtitles together to include technical context after a seek.
                let sample = translation.engine == .laya
                    ? self.timeline.filter { $0.start >= cue.start && $0.start < cue.start + 18 }
                        .prefix(4).map(\.text).joined(separator: " ") : cue.text
                let resolved = self.paragraphs[cue] == nil ? try await translation.resolve(sample) : translation
                try Task.checkCancellation()
                if textOnly {
                    _ = try await self.translatedText(for: cue, using: resolved, id: id)
                    return
                }
                let text = try await self.translatedText(for: cue, using: resolved, id: id)
                try Task.checkCancellation()
                let language = translation.pair.target
                let spoken = Self.spoken(text, language: language)
                let synthesisStart = ContinuousClock.now
                var voiceSpeed = DubPacing.normalVoice
                switch self.engine {
                case .supertonic:
                    let worker = try self.supertonic ?? SupertonicSpeech()
                    self.supertonic = worker
                    if self.liveService != nil { voiceSpeed = DubPacing.voiceSpeed(at: self.requestedRate) }
                    try append(await worker.audio(for: spoken, language: language, voice: self.supertonicVoice,
                                                  liveSpeed: self.liveService == nil ? nil : voiceSpeed))
                case .system:
                    let speech = self.speech ?? SpeechPCM()
                    self.speech = speech
                    for try await part in try speech.audio(for: spoken, pair: translation.pair, voiceID: self.voice) {
                        try Task.checkCancellation()
                        try append(part)
                    }
                }
                try Task.checkCancellation()
                guard self.preparationID == id, self.timeline.contains(cue) else { return }
                guard frames > 0, let clip = AVAudioPCMBuffer(pcmFormat: converter.output, frameCapacity: frames),
                      let destination = clip.floatChannelData?[0] else { throw AudioFailure("吹き替え音声データが空です。") }
                clip.frameLength = frames
                var written = 0
                var peak: Float = 0
                for part in parts {
                    guard let data = part.floatChannelData?[0] else { throw AudioFailure("音声形式が一致しません。") }
                    let length = Int(part.frameLength)
                    destination.advanced(by: written).update(from: data, count: length)
                    for index in 0..<length { peak = max(peak, abs(data[index])) }
                    written += length
                }
                self.preparationErrors.removeValue(forKey: cue)
                self.clips[cue] = Clip(audio: clip, peak: peak, voiceSpeed: voiceSpeed)
                UsageStatistics.shared.model(.speech, self.engine.title, since: synthesisStart)
                if self.clips.count > 24,
                   let farthest = self.clips.keys.filter({ $0 != self.current && $0 != cue })
                       .max(by: { abs($0.start - self.time) < abs($1.start - self.time) }) {
                    self.clips.removeValue(forKey: farthest)
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.preparationID == id, !Task.isCancelled else { return }
                if textOnly {
                    self.missed.insert(cue)
                    return
                }
                guard self.timeline.contains(cue) else { return }
                if let failure = error as? PreparationFailure {
                    switch failure {
                    case .translationModel: self.preparationErrors[cue] = (3, .now, "DUB_MODEL")
                    case .translationUnsupported: self.preparationErrors[cue] = (3, .now, "DUB_LANGUAGE_PAIR")
                    }
                    return
                }
                let problem = error as NSError
                self.logger.error("Preparation error: \(problem.domain, privacy: .public) \(problem.code)")
                let count = (self.preparationErrors[cue]?.attempts ?? 0) + 1
                self.preparationErrors[cue] = (count, .now.advanced(by: .milliseconds(250 * count)), "DUB_AUDIO")
                self.speech?.stop()
                self.speech = nil
                self.supertonic?.stop()
                self.supertonic = nil
            }
        }
    }

    private func translatedText(for cue: DubCue, using translation: OnDeviceTranslation, id: UUID) async throws -> String {
        if let saved = paragraphs[cue] { return saved.text }
        try Task.checkCancellation()
        if translation.pair.source == translation.pair.target {
            remember(cue, cue.text, using: translation.engine)
            return cue.text
        }
        switch await translation.availability() {
        case .installed: break
        case .supported: throw PreparationFailure.translationModel
        case .unsupported: throw PreparationFailure.translationUnsupported
        @unknown default: throw PreparationFailure.translationUnsupported
        }
        try Task.checkCancellation()
        if !batchFailed, timeline.contains(cue) {
            var batch = Array(sourceWindow.filter { $0.start < cue.start && $0.end > cue.start - 25 && paragraphs[$0] == nil }.suffix(2))
            var length = batch.reduce(0) { $0 + $1.text.utf16.count }
            let context = batch.count
            for row in timeline where row.start >= cue.start {
                guard batch.count < 8, row.start < cue.start + 60,
                      length + row.text.utf16.count <= 950, paragraphs[row] == nil else { break }
                length += row.text.utf16.count
                batch.append(row)
            }
            if batch.count > max(context, 1), batch[context] == cue {
                let source = DubParagraphs.join(batch.map(\.text))
                let result = try? await translation.translate(source)
                try Task.checkCancellation()
                guard preparationID == id else { throw CancellationError() }
                if let result, let texts = DubParagraphs.split(result, count: batch.count) {
                    for (row, text) in zip(batch, texts).dropFirst(context) {
                        remember(row, text, using: translation.engine, count: batch.count)
                    }
                    return texts[context]
                }
                // Some translators do not preserve markers. Never speak a
                // combined block or a marker in the wrong time slot.
                batchFailed = true
            }
        }
        let text = try await translation.translate(cue.text)
        try Task.checkCancellation()
        guard preparationID == id else { throw CancellationError() }
        remember(cue, text, using: translation.engine)
        return text
    }

    private static func spoken(_ text: String, language: SpeechLanguage) -> String {
        language == .ja ? JapaneseDubText.spoken(text) : text
    }
}

@MainActor
private final class DubSocket {
    private let listener: NWListener
    private let lock: Int32
    private let path: String
    var failed: (() -> Void)?

    init(receive: @escaping @MainActor (DubRequest) -> DubReply) throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        path = directory.appendingPathComponent("fathertongue-file-dub.sock").path
        let file = directory.appendingPathComponent("fathertongue-file-dub.lock").path
        lock = Darwin.open(file, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw AudioFailure("動画接続の準備に失敗しました。") }
        do {
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw AudioFailure("別のfathertongueが起動中です。") }
            var old = stat()
            if lstat(path, &old) == 0 {
                guard old.st_mode & S_IFMT == S_IFSOCK, old.st_uid == getuid(), unlink(path) == 0
                else { throw AudioFailure("動画接続用のソケットを準備できません。") }
            }
            let options = NWParameters.tcp
            options.requiredLocalEndpoint = .unix(path: path)
            listener = try NWListener(using: options)
        } catch {
            Darwin.close(lock)
            throw error
        }
        let socketPath = path
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state { chmod(socketPath, S_IRUSR | S_IWUSR) }
            if case .failed = state { Task { @MainActor in self?.failed?() } }
        }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                DubPeer(connection).start(receive)
            }
        }
        listener.start(queue: .main)
    }

    func close() {
        listener.cancel()
        unlink(path)
        Darwin.close(lock)
    }
}

@MainActor
private final class DubPeer {
    private let connection: NWConnection
    private var received = Data()

    init(_ connection: NWConnection) { self.connection = connection }

    func start(_ handle: @escaping @MainActor (DubRequest) -> DubReply) {
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.connection.cancel() }
        read(handle)
    }

    private func read(_ handle: @escaping @MainActor (DubRequest) -> DubReply) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_537) { data, _, complete, error in
            Task { @MainActor in
                if let data { self.received.append(data) }
                guard error == nil, self.received.count <= 65_537 else { self.connection.cancel(); return }
                if let end = self.received.firstIndex(of: 10) {
                    let request = DubRequest.parse(self.received[..<end])
                    let reply = request.map(handle) ?? DubReply(error: "INVALID_REQUEST")
                    var bytes = (try? JSONEncoder().encode(reply)) ?? Data()
                    bytes.append(10)
                    let connection = self.connection
                    connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
                } else if complete {
                    self.connection.cancel()
                } else {
                    self.read(handle)
                }
            }
        }
    }
}
