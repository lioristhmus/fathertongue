@preconcurrency import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

@MainActor
public final class AudioPlayback {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let tempo = AVAudioUnitTimePitch()
    private var originalMixer: AVAudioMixerNode?
    private let converter: PCMConverter
    let output: AudioDeviceID?
    private var queuedFrames: AVAudioFramePosition = 0
    var queued: Double { Double(queuedFrames) / format.sampleRate }
    private(set) var playedBuffers = 0
    var isRunning: Bool { engine.isRunning }

    // The original sound mixer can be running before the first translated buffer.
    var hasStartedSpeech: Bool { playedBuffers > 0 || (player.isPlaying && dubRendered > 0) }

    // queuedFrames enforces the memory limit, but includes the entire buffer
    // being played. Track its remaining part in the player's own timebase.
    private var scheduledEnd: Double = 0
    private var speechQueue = UUID()

    func clearSpeech() {
        speechQueue = UUID()
        player.stop()
        queuedFrames = 0
        scheduledEnd = 0
    }

    public convenience init(device: AudioDeviceID?, rate: Float, volume: Float) throws {
        try self.init(device: device, rate: rate, volume: volume, originalTap: nil, originalVolume: 0)
    }

    init(device: AudioDeviceID?, rate: Float, volume: Float,
         originalTap: ProcessTap?, originalVolume: Float) throws {
        output = device
        converter = PCMConverter(output: format)
        if var device {
            guard let unit = engine.outputNode.audioUnit else { throw AudioFailure("出力オーディオユニットを取得できません。") }
            try checkAudio(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                                 0, &device, UInt32(MemoryLayout.size(ofValue: device))), "再生先デバイス選択")
        }
        engine.attach(player)
        engine.attach(tempo)
        engine.connect(player, to: tempo, format: format)
        engine.connect(tempo, to: engine.mainMixerNode, format: format)
        player.volume = volume
        tempo.rate = rate
        if let tap = originalTap, let ring = tap.originalPCM,
           let originalFormat = AVAudioFormat(standardFormatWithSampleRate: tap.sampleRate, channels: 1) {
            // Core Audio calls this block on its render thread. Capture only the PCM queue.
            let source = AVAudioSourceNode(format: originalFormat) { @Sendable _, _, frameCount, buffers in
                let pcm = UnsafeMutableAudioBufferListPointer(buffers)
                if let data = pcm.first?.mData?.assumingMemoryBound(to: Float.self) {
                    let frames = Int(frameCount)
                    let read = ring.read(data, frames: frames)
                    if read < frames { data.advanced(by: read).update(repeating: 0, count: frames - read) }
                }
                return noErr
            }
            let mixer = AVAudioMixerNode()
            engine.attach(source)
            engine.attach(mixer)
            engine.connect(source, to: mixer, format: originalFormat)
            engine.connect(mixer, to: engine.mainMixerNode, format: originalFormat)
            originalMixer = mixer
        }
        // Attaching a mixer resets its gain to unity. Apply the saved mix before the first render.
        setOriginalVolume(originalVolume)
        engine.prepare()
        try engine.start()
    }

    func configure(rate: Float, volume: Float) {
        tempo.rate = rate
        player.volume = volume
    }

    func setOriginalVolume(_ volume: Float) {
        originalMixer?.outputVolume = max(0, min(volume, 1))
    }

    func waitUntilQueued(atMost seconds: Double) async throws {
        while true {
            try Task.checkCancellation()
            guard isRunning else { throw AudioFailure("再生先との接続が切れました。") }
            if queued <= seconds + 0.000_001 { return }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    @discardableResult
    func enqueue(_ sample: AVAudioPCMBuffer) async throws -> Double {
        let buffer = try converter.convert(sample)
        let frames = AVAudioFramePosition(buffer.frameLength)
        let duration = Double(frames) / format.sampleRate
        guard frames > 0 else { return queued }
        guard duration <= 20 else { throw AudioFailure("1個の読み上げバッファが長すぎます。") }
        let token = speechQueue
        try await waitUntilQueued(atMost: 20 - duration)
        guard token == speechQueue else { return 0 }
        let rendered = dubRendered
        let pending = min(queued, max(0, scheduledEnd - rendered))
        scheduledEnd = rendered + pending + duration
        queuedFrames += frames
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning, self.speechQueue == token else { return }
                self.queuedFrames = max(0, self.queuedFrames - frames)
                self.playedBuffers += 1
            }
        }
        if !player.isPlaying { player.play() }
        return pending
    }

    private var playerSeconds: Double {
        guard let render = player.lastRenderTime, let sample = player.playerTime(forNodeTime: render) else { return 0 }
        return max(0, Double(sample.sampleTime) / sample.sampleRate)
    }

    // The live player stays running between phrases. Its sample time is
    // cumulative, whereas a dubbing reply reports progress in this clip.
    private var dubOffset = 0.0
    var dubRendered: Double { max(0, playerSeconds - dubOffset) }

    private var dubToken: UUID?
    var hasDubClip: Bool { dubToken != nil }

    func playDubClip(_ clip: AVAudioPCMBuffer, rate: Float, volume: Float, live: Bool) throws {
        if !live || hasDubClip { stopDubClip() }
        guard isRunning else { throw AudioFailure("吹き替えの再生先との接続が切れました。") }
        configure(rate: rate, volume: volume)
        let token = UUID()
        dubToken = token
        dubOffset = live && player.isPlaying ? playerSeconds : 0
        // As soon as the final frames enter the render pipeline it is safe
        // to append another phrase. Waiting for the physical output device
        // here adds its presentation latency to *every* caption.
        player.scheduleBuffer(clip, completionCallbackType: live ? .dataRendered : .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in
                // stop() also invokes the completion of a discarded clip after a seek.
                if self?.dubToken == token { self?.dubToken = nil }
            }
        }
        if !player.isPlaying { player.play() }
    }

    func setDubPlaying(_ playing: Bool) {
        guard hasDubClip, playing != player.isPlaying else { return }
        if playing { player.play() } else { player.pause() }
    }

    func stopDubClip() {
        dubToken = nil
        dubOffset = 0
        player.stop()
    }

    func stop() {
        stopDubClip()
        engine.stop()
        queuedFrames = 0
        scheduledEnd = 0
    }
}
