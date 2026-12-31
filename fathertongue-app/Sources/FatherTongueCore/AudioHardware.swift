import AppKit
import AudioToolbox
import CoreAudio
import CRing
import Darwin
import Foundation

public struct AudioFailure: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    // UI state stores keys, not system-language descriptions or filesystem paths.
    package static func displayKey(_ error: Error, fallback: String) -> String {
        if error is CancellationError || (error as? CocoaError)?.code == .userCancelled { return "" }
        return (error as? AudioFailure)?.message ?? fallback
    }
}

func checkAudio(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else {
        let fourCC = withUnsafeBytes(of: UInt32(bitPattern: status).bigEndian) { bytes in
            bytes.allSatisfy { (32...126).contains($0) } ? String(decoding: bytes, as: UTF8.self) : String(status)
        }
        throw AudioFailure("\(operation) に失敗しました（\(fourCC)）。")
    }
}

public struct CaptureTarget: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let bundleID: String?
    public let bundlePath: String?
    public var id: pid_t { pid }

    public init(pid: pid_t, name: String, bundleID: String?, bundlePath: String?) {
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
        self.bundlePath = bundlePath
    }
}

public struct AudioOutput: Identifiable, Equatable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
}

public enum AudioInventory {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func ids(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        try checkAudio(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &bytes), "オーディオ一覧取得")
        guard bytes > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.stride)
        try values.withUnsafeMutableBytes { pointer in
            try checkAudio(AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, pointer.baseAddress!), "オーディオ一覧取得")
        }
        return Array(values.prefix(Int(bytes) / MemoryLayout<AudioObjectID>.stride))
    }

    static func integer(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result: UInt32 = 0
        var bytes = UInt32(MemoryLayout<UInt32>.stride)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, &result) == noErr else { return nil }
        return result
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result: Unmanaged<CFString>?
        var bytes = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &bytes, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    @MainActor public static func applications() -> [CaptureTarget] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier != getpid(), app.activationPolicy == .regular,
                  let name = app.localizedName else { return nil }
            return CaptureTarget(pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier,
                                 bundlePath: app.bundleURL?.resolvingSymlinksInPath().path)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func processes(matching target: CaptureTarget) throws -> [AudioObjectID] {
        try ids(system, kAudioHardwarePropertyProcessObjectList).filter { object in
            guard let rawPID = integer(object, kAudioProcessPropertyPID) else { return false }
            let pid = pid_t(bitPattern: rawPID)
            guard pid > 0, pid != getpid() else { return false }
            if pid == target.pid { return true }
            if let bundle = target.bundleID, string(object, kAudioProcessPropertyBundleID) == bundle { return true }
            guard let root = target.bundlePath else { return false }
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = path.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            guard length > 0 else { return false }
            let bytes = path.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
            let executable = URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self)).resolvingSymlinksInPath().path
            return executable.hasPrefix(root + "/")
        }
    }

    public static func outputs() throws -> [AudioOutput] { try devices(scope: kAudioObjectPropertyScopeOutput) }
    public static var defaultMicrophoneID: AudioDeviceID? {
        integer(system, kAudioHardwarePropertyDefaultInputDevice)
    }
    public static func microphones() throws -> [AudioOutput] { try devices(scope: kAudioObjectPropertyScopeInput) }

    private static func devices(scope: AudioObjectPropertyScope) throws -> [AudioOutput] {
        try ids(system, kAudioHardwarePropertyDevices).compactMap { device in
            guard let streams = try? ids(device, kAudioDevicePropertyStreams, scope: scope),
                  !streams.isEmpty,
                  let uid = string(device, kAudioDevicePropertyDeviceUID),
                  let name = string(device, kAudioObjectPropertyName) else { return nil }
            return AudioOutput(id: device, uid: uid, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func isAlive(_ device: AudioDeviceID) -> Bool {
        integer(device, kAudioDevicePropertyDeviceIsAlive) == 1
    }
}

public final class PCMQueue: @unchecked Sendable {
    private let ring: OpaquePointer
    public init(capacity: Int) throws {
        guard let ring = ft_ring_create(capacity) else { throw AudioFailure("PCMバッファを確保できません。") }
        self.ring = ring
    }
    deinit { ft_ring_destroy(ring) }

    @discardableResult
    public func write(_ source: UnsafePointer<Float>, frames: Int) -> Int {
        ft_ring_write(ring, source, frames)
    }

    @discardableResult
    public func read(_ destination: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        ft_ring_read(ring, destination, frames)
    }

    public var dropped: UInt64 { ft_ring_dropped(ring) }
}

@MainActor
public final class ProcessTap {
    public let target: CaptureTarget
    public let sampleRate: Double
    public let pcm: PCMQueue
    let originalPCM: PCMQueue?
    private var tap: AudioObjectID = kAudioObjectUnknown
    private var aggregate: AudioObjectID = kAudioObjectUnknown
    private var callback: AudioDeviceIOProcID?
    private var running = false

    public init(target: CaptureTarget, mute: Bool, monitorOriginal: Bool = false) throws {
        let processes = try AudioInventory.processes(matching: target)
        guard !processes.isEmpty else { throw AudioFailure("対象のアプリで音声を再生してから開始してください。") }

        let description = CATapDescription(monoMixdownOfProcesses: processes)
        description.name = "fathertongue · \(target.name)"
        description.isPrivate = true
        description.isProcessRestoreEnabled = target.bundleID != nil
        description.muteBehavior = mute ? .mutedWhenTapped : .unmuted

        var tapID = AudioObjectID(kAudioObjectUnknown)
        try checkAudio(AudioHardwareCreateProcessTap(description, &tapID), "アプリ音声の取得準備")
        do {
            var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var format = AudioStreamBasicDescription()
            var length = UInt32(MemoryLayout.size(ofValue: format))
            try checkAudio(AudioObjectGetPropertyData(tapID, &address, 0, nil, &length, &format), "キャプチャ形式取得")
            guard format.mSampleRate.isFinite, (8_000...192_000).contains(format.mSampleRate),
                  format.mChannelsPerFrame == 1, format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBytesPerFrame == MemoryLayout<Float>.stride else {
                throw AudioFailure("この出力のキャプチャ形式に対応していません。")
            }
            pcm = try PCMQueue(capacity: Int(format.mSampleRate * 2))
            originalPCM = monitorOriginal ? try PCMQueue(capacity: Int(format.mSampleRate / 4)) : nil
            sampleRate = format.mSampleRate
            self.target = target
            self.tap = tapID
        } catch {
            AudioHardwareDestroyProcessTap(tapID)
            throw error
        }

        do {
            var descriptor: [String: Any] = [
                kAudioAggregateDeviceNameKey: "fathertongue Capture",
                kAudioAggregateDeviceUIDKey: "local.fathertongue.capture.\(UUID())",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                   kAudioSubTapDriftCompensationKey: true]],
            ]
            if let device = AudioInventory.integer(AudioInventory.system, kAudioHardwarePropertyDefaultOutputDevice),
               let uid = AudioInventory.string(device, kAudioDevicePropertyDeviceUID) {
                descriptor[kAudioAggregateDeviceMainSubDeviceKey] = uid
                descriptor[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
            }
            try checkAudio(AudioHardwareCreateAggregateDevice(descriptor as CFDictionary, &aggregate), "キャプチャ用オーディオデバイス作成")
            let ring = pcm
            let original = originalPCM
            try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&callback, aggregate, nil) { @Sendable _, input, _, output, _ in
                for buffer in UnsafeMutableAudioBufferListPointer(output) {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                guard input.pointee.mNumberBuffers > 0 else { return }
                let buffer = input.pointee.mBuffers
                if let data = buffer.mData {
                    let samples = UnsafePointer(data.assumingMemoryBound(to: Float.self))
                    let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
                    ring.write(samples, frames: frames)
                    original?.write(samples, frames: frames)
                }
            }, "キャプチャ登録")
        } catch {
            stop()
            throw error
        }
    }

    public func start() throws {
        guard !running, let callback else { return }
        do {
            try checkAudio(AudioDeviceStart(aggregate, callback), "システムオーディオ収録の開始")
            running = true
        } catch {
            stop()
            throw error
        }
    }

    public func stop() {
        if let callback {
            if running { AudioDeviceStop(aggregate, callback) }
            AudioDeviceDestroyIOProcID(aggregate, callback)
            self.callback = nil
        }
        running = false
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = kAudioObjectUnknown
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = kAudioObjectUnknown
        }
    }
}
