import Foundation

// No hardware or media player is touched by this suite.
@main enum PlaybackTests {
    typealias Device = DictationOutput
    typealias Control = Device.Control
    final class Audio: DictationAudioHardware {
        var connected: [Device: [Control: Float]] = [:]
        var selected = Set<Device>()
        var rejected = Set<Control>()
        var failures = 0
        var readsUnavailable = 0
        var writes = 0
        func routes() -> Set<Device> { selected }
        func value(_ control: Control, on device: Device) -> Float? {
            if readsUnavailable > 0 { readsUnavailable -= 1; return nil }
            return connected[device]?[control]
        }
        func set(_ control: Control, on device: Device, to value: Float) -> Bool {
            guard !rejected.contains(control), connected[device]?[control] != nil else { return false }
            if failures > 0 { failures -= 1; return false }
            writes += 1
            connected[device]?[control] = value
            return true
        }
    }

    @MainActor static func main() {
        let speaker = Device(id: 1, uid: "speaker")
        let display = Device(id: 2, uid: "display")
        let headset = Device(id: 3, uid: "headset")
        let replacement = Device(id: 1, uid: "different")
        let audio = Audio()
        let media = DictationMedia(hardware: audio)
        func check(_ device: Device, _ property: Control, _ expected: Float) {
            precondition(audio.value(property, on: device) == expected)
        }

        audio.connected[speaker] = [.mute: 0, .volume: 0.73]
        audio.selected = [speaker]
        precondition(media.begin() && media.begin() && media.refresh())
        check(speaker, .mute, 1)
        check(speaker, .volume, 0.73)
        precondition(audio.writes == 1)
        precondition(media.end() && media.end() && media.refresh())
        check(speaker, .mute, 0)
        precondition(audio.writes == 2)

        // Existing silence belongs to the user, including a manual unmute.
        audio.connected[speaker]?[.mute] = 1
        precondition(media.begin())
        check(speaker, .mute, 1)
        precondition(media.end())
        check(speaker, .mute, 1)
        precondition(audio.writes == 2)
        media.begin()
        audio.connected[speaker]?[.mute] = 0
        media.refresh()
        media.end()
        check(speaker, .mute, 0)
        precondition(audio.writes == 2)

        // Unmute and re-mute manually, or change volume while still muted.
        media.begin()
        audio.connected[speaker]?[.mute] = 0
        media.refresh()
        check(speaker, .mute, 0)
        audio.connected[speaker]?[.mute] = 1
        media.end()
        check(speaker, .mute, 1)
        audio.connected[speaker]?[.mute] = 0
        media.begin()
        audio.connected[speaker]?[.volume] = 0.25
        media.end()
        check(speaker, .volume, 0.25)
        check(speaker, .mute, 0)
        print("PASS mute bit, duplicate calls, existing mute, manual override, unchanged volume")

        // Distinct alert device, volume-only output and an output switch.
        audio.connected[display] = [.volume: 0.51]
        audio.connected[headset] = [.virtualVolume: 0.44]
        audio.selected = [speaker, display]
        precondition(media.begin())
        check(speaker, .mute, 1)
        check(display, .volume, 0)
        audio.selected = [speaker, headset]
        precondition(media.refresh())
        check(speaker, .mute, 1)
        check(display, .volume, 0.51)
        check(headset, .virtualVolume, 0)
        audio.connected[headset]?[.virtualVolume] = 0.16
        precondition(media.end())
        check(headset, .virtualVolume, 0.16)
        check(speaker, .mute, 0)

        // Read-only mute falls through to the gain control.
        audio.selected = [speaker]
        audio.rejected = [.mute]
        precondition(media.begin())
        check(speaker, .volume, 0)
        precondition(media.end())
        check(speaker, .volume, 0.25)
        audio.rejected = [.mute, .volume]
        precondition(!media.begin())
        check(speaker, .volume, 0.25)
        media.end()
        audio.rejected = []
        print("PASS separate alert device, route switch, volume fallback, read-only hardware")

        // A new device can reuse an old AudioObjectID. Never restore to it.
        media.begin()
        audio.connected[speaker] = nil
        audio.connected[replacement] = [.mute: 1, .volume: 0.31]
        audio.selected = [replacement]
        media.refresh()
        media.end()
        check(replacement, .mute, 1)
        check(replacement, .volume, 0.31)
        audio.selected = []
        precondition(!media.begin())
        audio.selected = [display]
        precondition(media.refresh())
        check(display, .volume, 0)
        audio.selected = []
        precondition(!media.refresh())
        media.end()
        check(display, .volume, 0.51)
        audio.selected = [display]
        for _ in 0..<100 {
            precondition(media.begin())
            check(display, .volume, 0)
            precondition(media.end())
            check(display, .volume, 0.51)
        }
        print("PASS reused device ID, temporary route loss, 100 short recordings")

        media.begin()
        audio.readsUnavailable = 1
        audio.failures = 1
        precondition(media.end())
        check(display, .volume, 0.51)
        media.begin()
        audio.rejected = [.volume]
        precondition(!media.end())
        audio.rejected = []
        audio.connected[display]?[.volume] = 0.60
        media.end()
        check(display, .volume, 0.60)
        print("PASS transient read/write errors, persistent failure reported, no stale restore")
    }
}
