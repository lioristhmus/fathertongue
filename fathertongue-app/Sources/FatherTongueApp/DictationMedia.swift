import AudioToolbox
import CoreAudio
import Foundation

/// A HAL object ID can be reused after a device disconnects.
struct DictationOutput: Hashable, Codable {
    let id: AudioDeviceID
    let uid: String

    enum Control: String, CaseIterable, Codable {
        case mute, volume, virtualVolume

        var selector: AudioObjectPropertySelector {
            switch self {
            case .mute: kAudioDevicePropertyMute
            case .volume: kAudioDevicePropertyVolumeScalar
            case .virtualVolume: kAudioHardwareServiceDeviceProperty_VirtualMainVolume
            }
        }
        var silent: Float { self == .mute ? 1 : 0 }
    }
}

protocol DictationAudioHardware {
    func routes() -> Set<DictationOutput>
    func value(_ control: DictationOutput.Control, on device: DictationOutput) -> Float?
    func set(_ control: DictationOutput.Control, on device: DictationOutput, to value: Float) -> Bool
}

/// The input node and player transports are never targets of these writes.
private struct MacOutputs: DictationAudioHardware {
    private func uid(_ id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }

    func routes() -> Set<DictationOutput> {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var outputs = Set<DictationOutput>()
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var id = AudioDeviceID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout.size(ofValue: id))
            guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &id) == noErr,
                  id != kAudioObjectUnknown, let uid = uid(id), !uid.isEmpty else { continue }
            outputs.insert(DictationOutput(id: id, uid: uid))
        }
        return outputs
    }

    func value(_ control: DictationOutput.Control, on device: DictationOutput) -> Float? {
        guard uid(device.id) == device.uid else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: control.selector,
            mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var bits: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: bits))
        guard AudioObjectGetPropertyData(device.id, &address, 0, nil, &size, &bits) == noErr else { return nil }
        let value = control == .mute ? Float(bits) : Float(bitPattern: bits)
        return (0...1).contains(value) ? value : nil
    }

    func set(_ control: DictationOutput.Control, on device: DictationOutput, to value: Float) -> Bool {
        guard (0...1).contains(value), uid(device.id) == device.uid else { return false }
        var address = AudioObjectPropertyAddress(mSelector: control.selector,
            mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device.id, &address, &writable) == noErr, writable.boolValue else { return false }
        var bits = control == .mute ? UInt32(value) : value.bitPattern
        return AudioObjectSetPropertyData(device.id, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: bits)), &bits) == noErr
    }
}

/// Only change the Mac's playback and alert outputs for the lifetime of the mic.
/// Serialize with start/stop so even a failed mic start or a very short tap restores sound.
@MainActor
final class DictationMedia {
    private struct Change: Codable, Equatable {
        let control: DictationOutput.Control
        let original: Float
    }

    private let hardware: any DictationAudioHardware
    private var attached = Set<DictationOutput>()
    private var changes = [DictationOutput: Change]() {
        didSet { if oldValue != changes { updateRecovery() } }
    }
    private var unsupported = Set<DictationOutput>()
    private var active = false

    private let recoveryExecutable: URL?
    private var recovery: FileHandle?

    init(hardware: any DictationAudioHardware = MacOutputs(), recoveryExecutable: URL? = nil) {
        self.hardware = hardware
        self.recoveryExecutable = recoveryExecutable
    }

    // HAL mute outlives a crash. A short-lived child receives only our changes over
    // stdin. EOF with no final empty snapshot means the parent exited mid-recording.
    static let recoveryArgument = "--restore-dictation-output"

    static func recoverAfterExit() {
        let media = DictationMedia()
        while let line = readLine() {
            guard let snapshot = try? JSONDecoder().decode([DictationOutput: Change].self, from: Data(line.utf8)) else { continue }
            media.changes = snapshot
        }
        for device in Array(media.changes.keys) { _ = media.restore(device) }
    }

    private func updateRecovery() {
        guard let recoveryExecutable else { return }
        if recovery == nil && !changes.isEmpty {
            let child = Process()
            child.executableURL = recoveryExecutable
            child.arguments = [Self.recoveryArgument]
            let input = Pipe()
            child.standardInput = input
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            let writer = input.fileHandleForWriting
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return }
            do { try child.run() } catch { return }
            recovery = writer
        }
        guard let writer = recovery else { return }
        do {
            var line = try JSONEncoder().encode(changes)
            line.append(10)
            try writer.write(contentsOf: line)
            if !changes.isEmpty { return }
        } catch { /* The parent still restores on every normal exit path. */ }
        try? writer.close()
        recovery = nil
    }

    @discardableResult
    func begin() -> Bool {
        active = true
        return refresh()
    }

    private func silence(_ device: DictationOutput) {
        // Prefer the mute bit so the user's volume and stereo balance stay intact.
        for control in DictationOutput.Control.allCases {
            guard let original = hardware.value(control, on: device) else { continue }
            if original == control.silent { return }
            changes[device] = Change(control: control, original: original)
            if hardware.set(control, on: device, to: control.silent) {
                // Some drivers accept writes before they take effect. Keep ownership
                // even if confirmation fails, so a late mute is never left unpaired.
                if !confirmed(control, on: device, value: control.silent) { unsupported.insert(device) }
                return
            }
            changes[device] = nil
        }
        unsupported.insert(device)
    }

    private func confirmed(_ control: DictationOutput.Control, on device: DictationOutput, value: Float) -> Bool {
        // Usually the first read is current. Bound the extra wait for a slow device.
        for attempt in 0..<4 {
            if attempt > 0 { usleep(1_000) }
            if hardware.value(control, on: device) == value { return true }
        }
        return false
    }

    private func restore(_ device: DictationOutput) -> Bool {
        unsupported.remove(device)
        guard let change = changes[device] else { return true }
        defer { changes[device] = nil }
        // The audio driver may briefly be busy as the mic is closed. Re-check
        // ownership before every retry, including device identity in the HAL adapter.
        for attempt in 0..<3 {
            if attempt > 0 { usleep(1_000) }
            guard let current = hardware.value(change.control, on: device) else { continue }
            guard current == change.control.silent else { return true }
            if hardware.set(change.control, on: device, to: change.original),
               confirmed(change.control, on: device, value: change.original) { return true }
        }
        return false
    }

    // Called by the existing recording watchdog. A manual unmute or volume
    // adjustment gives that output back to the user for the rest of the session.
    @discardableResult
    func refresh() -> Bool {
        guard active else { return true }
        let current = hardware.routes()
        guard !current.isEmpty else { return false }
        for device in current.subtracting(attached) { silence(device) }
        for device in attached.intersection(current) {
            guard let change = changes[device], let value = hardware.value(change.control, on: device) else { continue }
            if value == change.control.silent { unsupported.remove(device) }
            else if !unsupported.contains(device) { changes[device] = nil }
        }
        var success = true
        for device in attached.subtracting(current) {
            if !restore(device) { success = false }
        }
        attached = current
        return success && unsupported.isEmpty
    }

    @discardableResult
    func end() -> Bool {
        active = false
        var success = true
        for device in attached {
            if !restore(device) { success = false }
        }
        attached.removeAll()
        return success
    }
}
