import AppKit
import FatherTongueCore
import AudioToolbox
import Accelerate
import Synchronization
import Observation
import AVFoundation
import HaasCoreML
import SwiftUI

// A single consumer owns the transcriber. Even a cancelled run must return
// before the controller starts another one (Core ML can finish a prediction late).
final class JapaneseDictation: @unchecked Sendable {
    static let directory = URL.applicationSupportDirectory.appending(path: "fathertongue/Haas/Haas-ja-v1.5-fp16")
    static let name = "Haas-ja-v1.5"
    static var installed: Bool {
        let components = ["config.json", "tokenizer.json", "vocab.json", "mel_window.f32", "mel_filterbank.f32", "decoder.bin"]
        let packages = ["encoder", "speaker"].flatMap { module in
            ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel", "Data/com.apple.CoreML/weights/weight.bin"]
                .map { module + ".mlpackage/" + $0 }
        }
        return (components + packages).allSatisfy { FileManager.default.isReadableFile(atPath: directory.appending(path: $0).path) }
    }
    private var model: HaasTranscriber?

    func prepare() async throws {
        let loaded = try await HaasTranscriber.load(directory: Self.directory, computeUnits: .cpuAndGPU)
        try await loaded.prepare(windows: Array(loaded.config.windows.prefix(2)))
        model = loaded
    }

    func recognize(_ stream: AsyncThrowingStream<[Float], Error>,
                   update: @Sendable (String, String) async -> Void) async throws -> String {
        if model == nil {
            model = try await HaasTranscriber.load(directory: Self.directory, computeUnits: .cpuAndGPU)
        }
        let session = try LiveSession(transcriber: model!, method: .draft, mode: "intended", phrases: PhraseConfig(maxSeconds: 9))
        for try await samples in stream {
            try Task.checkCancellation()
            try session.push(samples)
            while try await session.step() {
                try Task.checkCancellation()
                await update(session.text, session.draft)
            }
        }
        try Task.checkCancellation()
        return try await session.flush().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// The audio tap publishes only a level. Never enqueue audio buffers or UI work here.
final class DictationLevel: Sendable {
    private let latest = Atomic<UInt32>(0)
    private let buffers = Atomic<UInt64>(0)
    var bufferCount: UInt64 { buffers.load(ordering: .relaxed) }

    func measure(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(count))
        latest.store(rms.bitPattern, ordering: .relaxed)
        buffers.wrappingAdd(1, ordering: .relaxed)
    }

    var amplitude: CGFloat {
        let rms = Float(bitPattern: latest.exchange(0, ordering: .relaxed))
        guard rms.isFinite, rms > 0 else { return 0 }
        // Compress speech levels so both quiet and loud syllables are visible.
        return CGFloat(min(1, max(0, (20 * log10f(rms) + 57) / 42)))
    }
}

// Only the tap touches the converter. No audio is persisted.
private final class DictationMic {
    let level = DictationLevel()
    private let engine = AVAudioEngine()
    // Allow for a cold model load (up to the 30 s worker timeout). At 48 kHz
    // with 1024-frame taps, 1600 converted blocks hold ~34 seconds, ~2 MiB.
    private let pipe = AsyncThrowingStream<[Float], Error>.makeStream(bufferingPolicy: .bufferingOldest(1_600))
    private var running = false
    enum Failure: Error { case missingInput, conversion, overloaded }

    func start(deviceUID: String) throws -> AsyncThrowingStream<[Float], Error> {
        let input = engine.inputNode
        if !deviceUID.isEmpty {
            guard let device = try AudioInventory.microphones().first(where: { $0.uid == deviceUID })?.id
            else { throw Failure.missingInput }
            // Rebinding the already active input can leave the tap receiving silence.
            if device != AudioInventory.defaultMicrophoneID && device != input.auAudioUnit.deviceID {
                try input.auAudioUnit.setDeviceID(device)
            }
        }
        let native = input.outputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: native, to: mono) else { throw Failure.missingInput }
        input.installTap(onBus: 0, bufferSize: 1024, format: native) { [sink = pipe.continuation, level] buffer, _ in
            let size = Double(buffer.frameLength) * mono.sampleRate / native.sampleRate
            guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(ceil(size)) + 64)
            else { sink.finish(throwing: Failure.conversion); return }
            var given = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let data = out.floatChannelData else {
                sink.finish(throwing: Failure.conversion); return
            }
            guard out.frameLength > 0 else { return }
            level.measure(data[0], count: Int(out.frameLength))
            if case .dropped = sink.yield(Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))) {
                sink.finish(throwing: Failure.overloaded)
            }
        }
        do { try engine.start(); running = true }
        catch { input.removeTap(onBus: 0); throw error }
        return pipe.stream
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        pipe.continuation.finish()
    }
}

/// One in-memory scratch field per main window. Nothing is inserted on open.
@MainActor
final class DictationTrial {
    static let identifier = NSUserInterfaceItemIdentifier("dictation.trial")
    let scroll = NSTextView.scrollableTextView()
    let editor: NSTextView

    init() {
        editor = scroll.documentView as! NSTextView
        editor.identifier = Self.identifier
        editor.font = .systemFont(ofSize: 17)
        editor.textContainerInset = NSSize(width: 12, height: 12)
        editor.allowsUndo = true
        editor.isRichText = false
        editor.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
    }
}

@MainActor
private struct DictationTarget {
    let pid: pid_t
    let field: AXUIElement
    private let window: CFTypeRef?
    // A trial editor belongs to the app. Never drive the system pasteboard or
    // direct a delayed result to another field when the user changes pages.
    private let trial: NSTextView?
    var isTrial: Bool { trial != nil }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, key as CFString, &value)
        return value
    }

    init?() {
        if NSApp.isActive, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
           editor.identifier == DictationTrial.identifier, editor.isEditable {
            trial = editor
            pid = ProcessInfo.processInfo.processIdentifier
            field = AXUIElementCreateApplication(pid)
            window = nil
            return
        }
        trial = nil
        guard let app = NSWorkspace.shared.frontmostApplication,
              let focused = Self.attribute(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        guard Self.attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              Self.attribute(element, "AXProtectedContent") as? Bool != true else { return nil }
        pid = app.processIdentifier
        field = element
        window = Self.attribute(element, kAXWindowAttribute)
    }

    private var selection: CFRange? {
        guard let value = Self.attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.location >= 0, range.length >= 0 else { return nil }
        return range
    }

    var displayID: CGDirectDisplayID {
        if let position = Self.attribute(field, kAXPositionAttribute),
           CFGetTypeID(position) == AXValueGetTypeID() {
            var point = CGPoint.zero
            if AXValueGetValue(position as! AXValue, .cgPoint, &point) {
                var display = CGDirectDisplayID()
                var count: UInt32 = 0
                if CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 { return display }
            }
        }
        return CGMainDisplayID()
    }

    private var stillFocused: Bool {
        if let trial {
            return NSApp.isActive && trial.window?.isKeyWindow == true && trial.window?.firstResponder === trial
        }
        guard let current = Self() else { return false }
        guard current.pid == pid, CFEqual(current.field, field) else { return false }
        guard let window else { return true }
        return current.window.map { CFEqual(window, $0) } ?? false
    }

    // Only follow a verified insertion. Character count deltas preserve the existing suffix.
    var insertionOffset: Int? { isTrial ? nil : selection?.location }

    private func slice(_ start: Int, _ length: Int) -> String? {
        var range = CFRange(location: start, length: length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                         parameter, &result) == .success else { return nil }
        return result as? String
    }

    func correction(in text: String, at offset: Int) async -> LearnedSpelling? {
        let size = text.utf16.count
        guard size <= 2048, stillFocused,
              let total = Self.attribute(field, kAXNumberOfCharactersAttribute) as? Int,
              offset + size <= total, slice(offset, size) == text else { return nil }
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(45))
        var previous = text
        var settled = clock.now
        while clock.now < end {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return nil }
            guard stillFocused, let caret = selection,
                  let count = Self.attribute(field, kAXNumberOfCharactersAttribute) as? Int else { return nil }
            let length = size + count - total
            guard length > 0, length <= size + 48, caret.location >= offset,
                  caret.location + caret.length <= offset + length else { return nil }
            guard caret.length == 0 else { settled = clock.now; continue }
            guard let now = slice(offset, length), now.utf16.count == length else { return nil }
            if previous != now {
                previous = now
                settled = clock.now
            } else if now != text && clock.now - settled >= .milliseconds(1500),
                      let candidate = LearnedSpelling.correction(text, now) {
                return candidate
            }
        }
        return nil
    }


    // Verify the inserted range without loading the entire document or chat history.
    private func contains(_ text: String, at start: Int?) -> Bool {
        guard let start else { return false }
        var range = CFRange(location: start, length: text.utf16.count)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return false }
        var result: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                       parameter, &result) == .success,
           let actual = result as? String { return actual == text }
        // Some web editors expose only the caret offset.
        guard let caret = selection else { return false }
        return caret.length == 0 && caret.location == start + range.length
    }

    // With per-app Accessibility access the app may allow the Paste menu
    // action without granting permission to post synthetic keyboard events.
    private func pasteCommand() -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard let bar = Self.attribute(app, kAXMenuBarAttribute) else { return nil }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            Self.attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        for top in children(bar as! AXUIElement) {
            guard let menu = children(top).first else { continue }
            for item in children(menu) {
                guard let key = Self.attribute(item, kAXMenuItemCmdCharAttribute) as? String,
                      key.lowercased() == "v",
                      Self.attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int == 0,
                      Self.attribute(item, kAXEnabledAttribute) as? Bool == true else { continue }
                return item
            }
        }
        return nil
    }

    func insert(_ text: String) async -> Bool {
        guard !Task.isCancelled, stillFocused else { return false }
        if let trial {
            let range = trial.selectedRange()
            trial.insertText(text, replacementRange: range)
            let inserted = NSRange(location: range.location, length: text.utf16.count)
            let contents = trial.string as NSString
            return NSMaxRange(inserted) <= contents.length && contents.substring(with: inserted) == text
        }
        let before = selection
        let role = Self.attribute(field, kAXRoleAttribute) as? String ?? ""
        let nativeField = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
        let webField = [kAXGroupRole, "AXWebArea"].contains(role) && before != nil
        guard nativeField || webField else { return false }

        let postEvents = CGPreflightPostEventAccess()
        let command = postEvents ? nil : pasteCommand()
        if postEvents || command != nil,
           let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
           let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false),
           let clipboard = TemporaryPasteboard() {
            guard !Task.isCancelled, stillFocused, clipboard.put(text) else { return false }
            defer { clipboard.restore() }
            if let command {
                guard AXUIElementPerformAction(command, kAXPressAction as CFString) == .success else { return false }
            } else {
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.postToPid(pid)
                up.postToPid(pid)
            }
            // Give the receiving app time to consume the temporary text. Never
            // repeat a posted paste: an unresponsive editor may apply it later.
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(75))
                if contains(text, at: before?.location) { return true }
            }
            return false
        }
        guard stillFocused,
              AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        else { return false }
        try? await Task.sleep(for: .milliseconds(100))
        return contains(text, at: before?.location)
    }
}

@MainActor
private final class TemporaryPasteboard {
    private let board = NSPasteboard.general
    private let originalCount: Int
    private var saved: [NSPasteboardItem] = []
    private var writtenCount: Int?

    init?() {
        originalCount = board.changeCount
        guard let items = board.pasteboardItems else { return nil }
        var remaining = 32 * 1024 * 1024
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard type.rawValue != "org.nspasteboard.ConcealedType",
                      let data = item.data(forType: type), data.count <= remaining,
                      copy.setData(data, forType: type) else { return nil }
                remaining -= data.count
            }
            saved.append(copy)
        }
    }

    func put(_ text: String) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              item.setData(Data(), forType: .init("org.nspasteboard.TransientType")),
              board.changeCount == originalCount else { return false }
        writtenCount = board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { restore(); return false }
        writtenCount = board.changeCount
        return true
    }

    func restore() {
        guard board.changeCount == writtenCount else { return }
        board.clearContents()
        if !saved.isEmpty { board.writeObjects(saved) }
        writtenCount = nil
    }
}

// The first click must work even while another app owns the insertion point.
private final class DictationToggle: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
private final class DictationLanguages: NSPopUpButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class DictationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    static let margin: CGFloat = 14
    let background = NSView()
    private let glass = NSGlassEffectView()

    init(radius: CGFloat) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.animationBehavior = .none
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.becomesKeyOnlyIfNeeded = true
        self.hasShadow = false
        self.appearance = NSAppearance(named: .darkAqua)
        let canvas = NSView()
        canvas.wantsLayer = true
        self.contentView = canvas
        glass.style = .regular
        glass.cornerRadius = radius
        glass.tintColor = NSColor.black.withAlphaComponent(0.16)
        glass.contentView = background
        canvas.addSubview(glass)
        canvas.layer?.shadowColor = NSColor.black.cgColor
        canvas.layer?.shadowOpacity = 0.29
        canvas.layer?.shadowRadius = 6
        canvas.layer?.shadowOffset = CGSize(width: 0, height: -2)
    }

    func place(_ frame: NSRect) {
        if self.frame.size == frame.size {
            if self.frame.origin != frame.origin { setFrameOrigin(frame.origin) }
            return
        }
        setFrame(frame, display: false)
        guard let canvas = self.contentView else { return }
        let bounds = canvas.bounds.insetBy(dx: Self.margin, dy: Self.margin)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.frame = bounds
        canvas.layoutSubtreeIfNeeded()
        canvas.layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: glass.cornerRadius, cornerHeight: glass.cornerRadius, transform: nil)
        CATransaction.commit()
        canvas.needsDisplay = true
    }
}

@MainActor
final class DictationWaveform: NSView {
    private(set) var bars = Array(repeating: CGFloat.zero, count: 7)
    private var sampling: Task<Void, Never>?
    private var phase: CGFloat = 0

    // A quiet travelling ripple is visual only. Never feed it back into the level meter.
    func barHeight(_ index: Int) -> CGFloat {
        let crest = (1 + cos(phase - CGFloat(index) * 0.85)) / 2
        let idle = 2.5 + 2.5 * crest * crest
        return max(idle, 3 + bars[index] * (bounds.height - 3))
    }

    func start(_ level: DictationLevel) {
        stop()
        isHidden = false
        sampling = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                self?.advance(level.amplitude)
                do { try await Task.sleep(for: .milliseconds(42)) } catch { return }
            }
        }
    }

    private func advance(_ sample: CGFloat) {
        let value = max(sample, (bars.last ?? 0) * 0.65)
        phase += 0.16
        bars.removeFirst()
        bars.append(value < 0.01 ? 0 : value)
        needsDisplay = true
    }

    func stop() {
        sampling?.cancel()
        sampling = nil
        isHidden = true
        bars = Array(repeating: 0, count: bars.count)
        needsDisplay = true
    }

    // Once recording stops this is a steady, synthetic ripple, never a microphone level.
    func ripple(at seconds: TimeInterval) {
        for index in bars.indices {
            let crest = (1 + cos(seconds * 7 - Double(index) * 0.9)) / 2
            bars[index] = 0.12 + 0.8 * crest * crest
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        for index in bars.indices {
            let height = barHeight(index)
            let rect = NSRect(x: CGFloat(index) * 3.5, y: bounds.midY - height / 2, width: 2, height: height)
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        }
    }
}

// This click-through panel belongs to the pending insertion, not the microphone.
@MainActor
final class DictationProcessingIndicator {
    private let panel = DictationPanel(radius: 14)
    private let wave = DictationWaveform()
    private let label = NSTextField(labelWithString: "")
    private var animation: Task<Void, Never>?
    private var current = ""
    private var changedAt = 0.0

    init() {
        panel.identifier = .init("dictation.processing")
        panel.ignoresMouseEvents = true
        panel.background.addSubview(wave)
        panel.background.addSubview(label)
        wave.frame = NSRect(x: 11.5, y: 7, width: 23, height: 14)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.identifier = .init("dictation.stage")
    }

    func stage(_ title: String) {
        current = title
        changedAt = CACurrentMediaTime()
        panel.setAccessibilityLabel(title)
    }

    func start(_ title: String, from origin: NSPoint, centerX: CGFloat, animated: Bool, empty: Bool) {
        stop()
        stage(title)
        label.stringValue = ""
        label.frame = .zero
        animation = Task { [weak self] in
            // Avoid flashing the indicator on a quick, silent dismissal.
            if empty {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            let start = CACurrentMediaTime()
            var first = true
            var revealAt: Double?
            while !Task.isCancelled, let self {
                let now = CACurrentMediaTime()
                let elapsed = now - start
                // Skip fleeting labels, particularly normal paste verification.
                let changed = label.stringValue != current && now - changedAt >= 0.12
                if changed && (!animated || elapsed >= 0.45) {
                    label.stringValue = current
                    // The text field's intrinsic width omits its cell's drawing insets.
                    let size = label.cell?.cellSize ?? label.intrinsicContentSize
                    let height = ceil(size.height) + 1
                    label.frame = NSRect(x: 40, y: floor((28 - height) / 2), width: ceil(size.width) + 2, height: height)
                    if revealAt == nil { revealAt = now }
                }
                let travel = animated ? 1 - pow(max(0, 1 - elapsed / 0.18), 3) : 1
                let reveal = animated ? min(1, (now - (revealAt ?? now)) / 0.13) : 1
                if animated || first || changed {
                    let width = 46 + (label.frame.width * reveal).rounded()
                    let x = origin.x + (centerX - origin.x) * travel
                    let rect = NSRect(x: (x - width / 2).rounded(), y: (origin.y - 14).rounded(), width: width, height: 28)
                    panel.place(rect.insetBy(dx: -DictationPanel.margin, dy: -DictationPanel.margin))
                    wave.ripple(at: animated ? elapsed : 0.4)
                    label.alphaValue = reveal
                }
                if first { panel.orderFrontRegardless(); first = false }
                let moving = animated && (travel < 1 || (revealAt != nil && reveal < 1))
                do { try await Task.sleep(for: .milliseconds(moving ? 16 : 42)) } catch { return }
            }
        }
    }

    func stop() {
        animation?.cancel()
        animation = nil
        if panel.isVisible { panel.orderOut(nil) }
    }
}

@MainActor
final class DictationHUD {
    private let panel = DictationPanel(radius: 18)
    private let margin = DictationPanel.margin
    let processing = DictationProcessingIndicator()
    private let scroll = NSScrollView()
    private let transcript = NSTextView(frame: .zero)
    private let status = NSTextField(labelWithString: "")
    private let model = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let waveform = DictationWaveform()
    private let progress = NSProgressIndicator()
    private let review = NSTextField(labelWithString: "")
    private let reviewIcon = NSImageView()
    private let translate = DictationToggle()
    private let languages = DictationLanguages(frame: .zero, pullsDown: false)
    private(set) var translationTarget: SpeechLanguage?
    private static let defaultWidth: CGFloat = 488
    private var width = DictationHUD.defaultWidth
    private var menuWidth: CGFloat { min(126, max(90, languages.intrinsicContentSize.width)) }
    private var buttonWidth: CGFloat { min(240, translate.intrinsicContentSize.width + 3) }
    private let maxReviewWidth: CGFloat = 158
    private let inset: CGFloat = 16
    private let line: CGFloat = 24
    private var maxHeight: CGFloat = 280
    private var dismiss: Task<Void, Never>?
    private var hasTranscript = false
    private var fade: Task<Void, Never>?
    private var resize: Task<Void, Never>?
    private let motion: Bool
    private var animates: Bool { motion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var message = "" {
        didSet { if oldValue != message { fitStatus() } }
    }
    private(set) var recording = false {
        didSet {
            icon.image = NSImage(systemSymbolName: recording ? "mic.fill" : "waveform", accessibilityDescription: nil)
            icon.contentTintColor = recording ? .white : .secondaryLabelColor
        }
    }

    init(motion: Bool = true) {
        self.motion = motion
        let background = panel.background
        for view in [scroll, status, model, icon, waveform, progress, review, reviewIcon, translate, languages] {
            background.addSubview(view)
        }
        progress.style = .spinning
        progress.controlSize = .small
        progress.isIndeterminate = true
        progress.isDisplayedWhenStopped = false
        progress.isHidden = true
        review.font = .systemFont(ofSize: 12, weight: .medium)
        review.lineBreakMode = .byTruncatingTail
        review.identifier = .init("dictationReview")
        reviewIcon.isHidden = true
        review.isHidden = true
        translate.setButtonType(.switch)
        translate.identifier = .init("translateDictation")
        languages.identifier = .init("dictationLanguageMenu")
        for control in [translate, languages] {
            control.controlSize = .small
            control.font = .systemFont(ofSize: 11)
            control.refusesFirstResponder = true
            control.isHidden = true
        }
        languages.bezelStyle = .texturedRounded
        status.font = .systemFont(ofSize: 12, weight: .medium)
        model.font = .systemFont(ofSize: 11)
        model.textColor = .secondaryLabelColor
        model.alignment = .right
        for label in [status, model] { label.lineBreakMode = .byTruncatingTail }
        icon.frame = NSRect(x: inset, y: 13, width: 16, height: 16)
        waveform.frame = NSRect(x: inset, y: 12, width: 23, height: 18)
        waveform.isHidden = true
        transcript.isEditable = false
        transcript.isSelectable = false
        transcript.drawsBackground = false
        transcript.isVerticallyResizable = false
        transcript.textContainerInset = .zero
        transcript.textContainer?.lineFragmentPadding = 0
        transcript.textContainer?.widthTracksTextView = false
        transcript.textContainer?.containerSize = NSSize(width: width - 2 * inset - 12, height: 1_000_000)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.documentView = transcript
    }

    // Each transition can be superseded by a newer transcript or a new recording.
    private func animate(_ duration: Double, apply: @escaping @MainActor (CGFloat) -> Void) -> Task<Void, Never>? {
        guard animates else { apply(1); return nil }
        let start = CACurrentMediaTime()
        return Task {
            while !Task.isCancelled {
                let t = CGFloat(min(1, (CACurrentMediaTime() - start) / duration))
                apply(1 - (1 - t) * (1 - t) * (1 - t))
                if t >= 1 { return }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    func showRecording(_ status: String, modelName: String, source: SpeechLanguage?, target: SpeechLanguage, enabled: Bool,
                       localize: (String) -> String, languageName: (SpeechLanguage) -> String,
                       choices: [SpeechLanguage] = SpeechLanguage.allCases, level: DictationLevel? = nil,
                       shortcut: DictationKey = .rightCommand) {
        translate.title = localize("翻訳して入力")
        translate.state = enabled ? .on : .off
        translate.toolTip = localize("録音を終了すると、選んだ言語に翻訳して入力します。")
        languages.setAccessibilityLabel(localize("翻訳先"))
        languages.removeAllItems()
        for language in choices where language != source {
            let item = NSMenuItem(title: languageName(language), action: nil, keyEquivalent: "")
            item.representedObject = language.rawValue
            languages.menu?.addItem(item)
            if language == target { languages.select(item) }
        }
        // Reserve room for the primary shortcut even if review starts later.
        // Pick one width per recording so the transcript never reflows on a status change.
        let keyHint = localize("{key}で停止  ·  Escで取消").replacingOccurrences(of: "{key}", with: localize(shortcut.compactLabel))
        let prompts = [keyHint, localize("離して入力  ·  Escで取消")]
        let font = self.status.font ?? .systemFont(ofSize: 12)
        let action = prompts.map { prompt in
            let first = prompt.prefix { $0 != "·" }
            return ceil((String(first) as NSString).size(withAttributes: [.font: font]).width)
        }.max() ?? 0
        let controls = 2 * inset + 30 + 8 + buttonWidth + 8 + menuWidth
        let reviewLabels = ["補正中…", "補正済み", "補正未完了"].map(localize)
        let label = reviewLabels.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 8 }.max() ?? 0
        let reviewSpace = 14 + 4 + min(maxReviewWidth, label) + 8
        let required = controls + reviewSpace + action + 36 // language code and separator
        width = max(Self.defaultWidth, ceil(required))
        show(status, live: true, modelName: modelName)
        if let level, animates {
            icon.isHidden = true
            waveform.start(level)
            layoutFooter()
        }
    }

    // Keep the final translation choice. The transcript and its controls disappear
    // synchronously, even when the recognizer still has audio to flush.
    @discardableResult
    func endRecording(processing label: String? = nil) -> SpeechLanguage? {
        guard recording else { return nil }
        let language = (languages.selectedItem?.representedObject as? String).flatMap(SpeechLanguage.init(rawValue:))
        translationTarget = translate.state == .on ? language : nil
        let wave = panel.convertToScreen(waveform.convert(waveform.bounds, to: nil))
        let centerX = panel.frame.midX
        let empty = transcript.string.isEmpty
        hide(animated: false)
        if let label {
            processing.start(label, from: NSPoint(x: wave.midX, y: wave.midY),
                             centerX: centerX, animated: animates, empty: empty)
        }
        return language
    }

    func showModel(_ name: String) {
        guard recording, model.stringValue != name else { return }
        model.stringValue = name
        icon.toolTip = name
        layoutFooter()
    }

    private func layoutFooter() {
        translate.isHidden = !recording
        languages.isHidden = !recording
        model.isHidden = recording
        var right = width - inset
        if recording {
            right -= menuWidth
            languages.frame = NSRect(x: right, y: 10, width: menuWidth, height: 22)
            right -= buttonWidth + 8
            translate.frame = NSRect(x: right, y: 11, width: buttonWidth, height: 20)
        } else {
            let labelWidth = min(164, model.intrinsicContentSize.width + 3)
            right -= labelWidth
            model.frame = NSRect(x: right, y: 13, width: labelWidth, height: 16)
        }
        var left = inset + (waveform.isHidden ? 22 : 30)
        if recording && !review.isHidden {
            let mark = NSRect(x: left, y: 14, width: 14, height: 14)
            reviewIcon.frame = mark
            progress.frame = mark
            let labelWidth = min(maxReviewWidth, review.intrinsicContentSize.width + 2)
            review.frame = NSRect(x: mark.maxX + 4, y: 12, width: labelWidth, height: 18)
            left = review.frame.maxX + 8
        }
        let space = max(1, right - left - 8)
        status.cell?.usesSingleLineMode = recording
        status.maximumNumberOfLines = recording ? 1 : 0
        status.lineBreakMode = recording ? .byTruncatingTail : .byWordWrapping
        status.preferredMaxLayoutWidth = recording ? 0 : space
        status.frame = NSRect(x: left, y: 12, width: space, height: 18)
        fitStatus()
        // A localized notice may need several lines. Only the recording footer is fixed.
        if !recording {
            let bounds = NSRect(x: 0, y: 0, width: space, height: .greatestFiniteMagnitude)
            let height = status.cell?.cellSize(forBounds: bounds).height ?? 18
            status.frame.size.height = max(18, ceil(height))
        }
        icon.frame.origin.y = floor(status.frame.midY - 8)
    }

    // Give the primary action priority over secondary hints. Always keep
    // the full instructions available to VoiceOver and on hover.
    private func fitStatus() {
        status.stringValue = message
        status.setAccessibilityLabel(message)
        status.toolTip = message
        guard recording, status.intrinsicContentSize.width > status.frame.width else { return }
        if let separator = message.lastIndex(of: "·") {
            status.stringValue = message[..<separator].trimmingCharacters(in: .whitespaces)
        }
    }

    private func spin(_ active: Bool) {
        guard progress.isHidden == active else { return }
        progress.isHidden = !active
        if active { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    // The microphone and stop shortcut remain visible throughout live correction.
    func liveReview(_ label: String, checking: Bool = false, incomplete: Bool = false) {
        guard recording else { return }
        review.stringValue = label
        review.isHidden = label.isEmpty
        reviewIcon.isHidden = checking || label.isEmpty
        reviewIcon.image = NSImage(systemSymbolName: incomplete ? "exclamationmark.circle" : "checkmark.circle",
                                   accessibilityDescription: nil)
        reviewIcon.contentTintColor = incomplete ? .systemOrange : .labelColor
        layoutFooter()
        spin(checking)
    }

    func transcriptChanged() {
        // Keep the wheel turning while newer drafts supersede an in-flight review.
        if progress.isHidden && !review.isHidden { liveReview("") }
    }

    func show(_ status: String) { show(status, live: false, modelName: "") }

    private func show(_ status: String, live: Bool, modelName: String) {
        hide(animated: false)
        translationTarget = nil
        recording = live
        message = status
        model.stringValue = modelName
        icon.toolTip = modelName
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        width = min(live ? width : Self.defaultWidth, area.width - 2 * margin)
        transcript.textContainer?.containerSize.width = width - 2 * inset - 12
        layoutFooter()
        maxHeight = floor(area.height / 3)
        panel.place(NSRect(x: floor(area.midX - width/2) - margin, y: area.minY + 34 - margin,
                         width: width + 2 * margin, height: (live ? 54 + line : self.status.frame.height + 24) + 2 * margin))
        scroll.isHidden = true
        panel.alphaValue = animates ? 0 : 1
        panel.orderFrontRegardless()
        fade = animate(0.14) { [weak self] in self?.panel.alphaValue = $0 }
        if !live {
            dismiss = Task {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                hide()
            }
        }
    }

    func update(_ committed: String, _ draft: String) {
        guard panel.isVisible, let layout = transcript.layoutManager, let container = transcript.textContainer else { return }
        let oldTop = scroll.contentView.bounds.minY
        // Before the layout changes, remember whether the reader was at the end.
        let follow = !hasTranscript || scroll.contentView.bounds.maxY >= transcript.frame.height - 2
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        let text = NSMutableAttributedString(string: committed + draft, attributes: [
            .font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.white, .paragraphStyle: paragraph
        ])
        text.addAttribute(.foregroundColor, value: NSColor(white: 0.86, alpha: 1),
                          range: NSRange(location: committed.utf16.count, length: draft.utf16.count))
        transcript.textStorage?.setAttributedString(text)
        layout.ensureLayout(for: container)
        let height = max(line, ceil(layout.usedRect(for: container).maxY))
        // After insertion, a multi-line notice can share this panel with the transcript.
        let textBottom = max(40, status.frame.maxY + 10)
        let chrome = textBottom + 14 + 2 * margin
        let visible = min(height, max(line, maxHeight - chrome))
        let start = max(line, panel.frame.height - chrome)
        let end = visible
        resize?.cancel()
        scroll.isHidden = false
        hasTranscript = true
        func layoutHeight(_ current: CGFloat) {
            var frame = panel.frame
            frame.size.height = current + chrome
            if panel.frame != frame { panel.place(frame) }
            scroll.frame = NSRect(x: inset, y: textBottom, width: width - 2 * inset, height: current)
            transcript.setFrameSize(NSSize(width: scroll.contentSize.width, height: height))
            let last = max(0, height - current)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: follow ? last : min(oldTop, last)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        guard start != end, animates else { layoutHeight(end); return }
        layoutHeight(start)
        resize = animate(0.16) { fraction in
            layoutHeight((start + (end - start) * fraction).rounded())
        }
    }

    func hide(animated: Bool = true) {
        processing.stop()
        dismiss?.cancel()
        dismiss = nil
        resize?.cancel()
        resize = nil
        fade?.cancel()
        fade = nil
        languages.menu?.cancelTracking()
        waveform.stop()
        if animated && animates && panel.isVisible {
            let opacity = panel.alphaValue
            fade = animate(0.12) { [weak self] t in
                self?.panel.alphaValue = opacity * (1 - t)
                if t == 1 { self?.clearPanel() }
            }
        } else {
            clearPanel()
        }
    }

    private func clearPanel() {
        panel.orderOut(nil)
        spin(false)
        review.isHidden = true
        reviewIcon.isHidden = true
        icon.isHidden = false
        recording = false
        translate.isHidden = true
        languages.isHidden = true
        hasTranscript = false
        transcript.string = ""
    }
}

// Physical macOS key codes distinguish left and right even when the modifier flags match.
enum DictationKey: UInt16, CaseIterable {
    case rightCommand = 54, leftCommand = 55
    case rightOption = 61, leftOption = 58
    case rightControl = 62, leftControl = 59
    case rightShift = 60, leftShift = 56

    var label: String {
        switch self {
        case .rightCommand: "右Command ⌘"
        case .leftCommand: "左Command ⌘"
        case .rightOption: "右Option ⌥"
        case .leftOption: "左Option ⌥"
        case .rightControl: "右Control ⌃"
        case .leftControl: "左Control ⌃"
        case .rightShift: "右Shift ⇧"
        case .leftShift: "左Shift ⇧"
        }
    }

    var compactLabel: String {
        switch self {
        case .rightCommand: "右⌘"
        case .leftCommand: "左⌘"
        case .rightOption: "右⌥"
        case .leftOption: "左⌥"
        case .rightControl: "右⌃"
        case .leftControl: "左⌃"
        case .rightShift: "右⇧"
        case .leftShift: "左⇧"
        }
    }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .rightCommand, .leftCommand: .command
        case .rightOption, .leftOption: .option
        case .rightControl, .leftControl: .control
        case .rightShift, .leftShift: .shift
        }
    }

    func heldAlone(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .option, .control, .shift, .function]) == flag
    }
}

// A tap starts hands-free input. A hold only records until key-up.
// A release without a matching press (including the end of a shortcut) does nothing.
enum DictationGesture {
    case idle, pressed, holding, handsFree, stopPressed
    enum Action { case wait, start, finish, cancel, none }

    mutating func press() -> Action {
        switch self {
        case .idle: self = .pressed; return .wait
        case .handsFree: self = .stopPressed; return .none
        default: return .none
        }
    }

    mutating func hold() -> Action {
        guard self == .pressed else { return .none }
        self = .holding
        return .start
    }

    mutating func release() -> Action {
        switch self {
        case .pressed: self = .handsFree; return .start
        case .holding, .stopPressed: self = .idle; return .finish
        default: return .none
        }
    }

    mutating func interrupt(escape: Bool) -> Action {
        if !escape && (self == .stopPressed || self == .handsFree) {
            self = .handsFree
            return .none
        }
        guard self != .idle else { return .none }
        self = .idle
        return .cancel
    }
}

// Read by the status item via withObservationTracking, independently of translation.
@MainActor @Observable
final class DictationHealth {
    enum Issue: String {
        case microphone = "マイクを開始できませんでした"
        case missingAudio = "マイクから音声データが届いていません"
        case recognition = "音声認識に失敗しました"
        case permission = "「音声入力」でマイクを許可してください"
        case output = "Macの消音設定を変更できませんでした"
    }

    var issue: Issue?
    private var previous: UInt64 = 0
    private var missed = 0

    func reset() {
        issue = nil
        previous = 0
        missed = 0
    }

    // Called every 100 ms. Silent samples still count as a healthy audio stream.
    func stalled(_ count: UInt64) -> Bool {
        if count != previous && issue == .missingAudio { issue = nil }
        missed = count == previous ? missed + 1 : 0
        previous = count
        guard missed >= 30 else { return false }
        if issue == nil { issue = .missingAudio }
        return true
    }
}

// "native" remains an absent preference so upgrades keep following the Mac.
// Automatic recognition has a separate model slot and never rewrites a fixed choice.
enum DictationLanguage: Hashable {
    case native, automatic, fixed(SpeechLanguage)

    init(stored: String?) {
        if stored == "auto" { self = .automatic }
        else if let code = stored.flatMap(SpeechLanguage.init(rawValue:)) { self = .fixed(code) }
        else { self = .native }
    }

    var stored: String? {
        switch self {
        case .native: nil
        case .automatic: "auto"
        case .fixed(let value): value.rawValue
        }
    }

    func source(native: SpeechLanguage) -> SpeechLanguage? {
        switch self {
        case .native: native
        case .automatic: nil
        case .fixed(let value): value
        }
    }

    static var current: Self { Self(stored: UserDefaults.standard.string(forKey: "dictationLanguage")) }

    static func automaticModel(saved: String?, available: (RecognitionModel) -> Bool) -> RecognitionModel {
        if let saved, let model = RecognitionModel(rawValue: saved),
           model.supportsLanguageDetection, available(model) { return model }
        // Prefer the small, multilingual Turbo download over a large shared copy.
        if available(.largeV3TurboQ5) { return .largeV3TurboQ5 }
        return RecognitionModel.allCases.first { $0.supportsLanguageDetection && available($0) } ?? .largeV3TurboQ5
    }
}

@MainActor
final class RecordingVocabulary {
    private let settings: DictationOptions
    private let profile: WritingProfile
    private let learning: DictationLearning
    private var current: DictationNames?
    var context = "" { didSet { current?.text = context } }

    init(settings: DictationOptions, profile: WritingProfile, learning: DictationLearning) {
        self.settings = settings
        self.profile = profile
        self.learning = learning
    }

    // Build only the active language's dictionary from the start-of-recording
    // snapshot. A corrected draft must discard any pending edits for the old one.
    func hints(for language: SpeechLanguage) -> DictationNames {
        if let current, current.dictionary.language == language { return current }
        current?.cancel()
        let dictionary = settings.dictionary(for: language, profile: profile, learning: learning)
        let next = DictationNames(dictionary: dictionary, editor: profile.editor)
        next.text = context
        current = next
        return next
    }

    func cancel() { current?.cancel() }
}

@MainActor
final class DictationController: NSObject, ObservableObject {
    var finishWithPlan: ((String, WritingProfile, SpeechLanguage) async throws -> String)?
    let health = DictationHealth()
    enum Page: String, CaseIterable {
        case basic = "入力", writing = "文章整形", translation = "翻訳", applications = "アプリ別"
    }
    @Published var page = Page.basic
    @Published var options = DictationOptions.load() {
        didSet {
            options.save()
            if options.historyEnabled != oldValue.historyEnabled || options.standard.editorID != oldValue.standard.editorID {
                scheduleAnalysis()
            }
        }
    }
    @Published var history = DictationHistory() {
        didSet { scheduleAnalysis() }
    }
    @Published var learning = DictationLearning()
    @Published var preferences = LearningPreferences.load() {
        didSet {
            preferences.save()
            if !preferences.corrections { observation?.cancel() }
            if preferences.periodic != oldValue.periodic { scheduleAnalysis() }
        }
    }
    @Published var confirmingReset = false
    enum DictionaryPage { case personal, technology, replacements, learning }
    @Published var dictionaryPage = DictionaryPage.personal
    @Published var termQuery = ""

    func saveLibrary(_ entries: [LibraryEntry]) throws {
        var updated = options
        try updated.replaceLibrary(with: entries)
        let kept = Set(updated.words.map(\.id))
        let removed = options.words.filter { !kept.contains($0.id) }
        options = updated
        for word in removed { learning.forgetVariants(for: word.id) }
    }

    @Published var analyzing = false
    @Published var analysisNote = ""
    private var observation: Task<Void, Never>?
    private var analysis: Task<Void, Never>?

    func resetLearning() {
        observation?.cancel()
        preferences = LearningPreferences()
        stopAnalysis()
        learning.reset(lastEntry: history.entries.first?.id)
        analysisNote = ""
    }

    private func stopAnalysis() {
        analysis?.cancel()
        analysis = nil
        analyzing = false
    }

    private func scheduleAnalysis() {
        stopAnalysis()
        guard supportsJapanese, preferences.periodic, options.historyEnabled, !busy, let first = history.entries.first,
              first.id != learning.lastEntry else { return }
        analysis = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.analyzeHistory(periodic: true)
        }
    }

    func analyzeHistory(periodic: Bool = false) {
        guard !busy, !analyzing, let first = history.entries.first else { return }
        stopAnalysis()
        let recent = history.entries.prefix { !periodic || $0.id != learning.lastEntry }
        let terms = learning.terms(Array(recent), manual: options.rules(for: .ja))
        let editor = options.standard.editor
        analyzing = true
        analysisNote = ""
        analysis = Task(priority: .utility) { [weak self] in
            do {
                let results = try await DictationLearning.infer(terms, editor: editor)
                guard let self, !Task.isCancelled else { return }
                learning.add(results, manual: options.rules(for: .ja), automatic: false, entry: first.id)
                analysisNote = results.isEmpty ? "新しい候補はありません" : "履歴の解析が完了しました"
                analyzing = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                analysisNote = "解析できませんでした。文章整形のモデルを確認してください。"
                analyzing = false
            }
        }
    }


    @Published var search = ""
    @Published var confirmingClear = false
    @Published var selectedRule = ""
    @Published var appChoices: [CaptureTarget] = []
    private var recordingAppID: String?
    private var recordingTarget: SpeechLanguage?
    private var detectedLanguage: SpeechLanguage?
    private var screenTask: Task<String, Never>?
    private var model = JapaneseDictation()
    @Published var microphones: [AudioOutput] = []
    @Published var inputStatus: [RecognitionModel: ModelAvailability] = [:]
    @Published private(set) var busy = false
    @Published private(set) var trialRecording = false

    func toggleTrial(in editor: NSTextView) {
        guard enabled, !busy || trialRecording, editor.identifier == DictationTrial.identifier,
              let window = editor.window, window.isKeyWindow, window.makeFirstResponder(editor),
              window.firstResponder === editor else { return }
        if trialRecording {
            finish()
        } else {
            guard gesture == .idle, job == nil else { return }
            gesture = .handsFree
            performGesture(.start)
        }
    }

    func endTrialIfNeeded() {
        if trialRecording { cancel() }
    }
    // Honor an explicit opt-out from the former player-pause setting.
    @Published var muteOutput = UserDefaults.standard.object(forKey: "dictationMuteOutput") as? Bool
        ?? UserDefaults.standard.object(forKey: "dictationPauseMedia") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(muteOutput, forKey: "dictationMuteOutput")
            if mic != nil { checkOutput(muteOutput ? media.begin() : media.end()) }
            else if !muteOutput && health.issue == .output { health.issue = nil }
        }
    }
    private func checkOutput(_ success: Bool) {
        if success {
            if health.issue == .output { health.issue = nil }
        } else if health.issue == nil { health.issue = .output }
    }
    @Published var keepLast = UserDefaults.standard.object(forKey: "dictationKeepLast") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepLast, forKey: "dictationKeepLast")
            if !keepLast { recovery = nil }
        }
    }
    @Published var microphone = UserDefaults.standard.string(forKey: "dictationMicrophone") ?? "" {
        didSet { UserDefaults.standard.set(microphone, forKey: "dictationMicrophone") }
    }
    @Published var inputLanguage = DictationLanguage.current {
        didSet {
            guard oldValue != inputLanguage else { return }
            UserDefaults.standard.set(inputLanguage.stored, forKey: "dictationLanguage")
            refreshLanguage()
        }
    }
    // This is a settings/catalog fallback only. During a recording, the source
    // comes from the recognition result, never from the interface language.
    @Published private(set) var language = DictationLanguage.current.source(native: .nativeLanguage) ?? .nativeLanguage
    var automatic: Bool { inputLanguage == .automatic }
    var source: SpeechLanguage? { automatic ? nil : language }
    var supportsJapanese: Bool { automatic || language == .ja }
    var languageLabel: String { automatic ? t("自動判定") : languageName(language) }

    func refreshLanguage() {
        let newSource = inputLanguage.source(native: .nativeLanguage)
        language = newSource ?? .nativeLanguage
        recognition = Self.preferred(for: newSource)
        refreshPriorities()
        if !supportsJapanese && (dictionaryPage == .technology || dictionaryPage == .learning) { dictionaryPage = .personal }
        scheduleAnalysis()
    }

    // nil model means Haas. nil source means multilingual Whisper.
    private static func preferred(for source: SpeechLanguage?) -> RecognitionModel? {
        let saved = UserDefaults.standard.string(forKey: "dictationModel." + (source?.rawValue ?? "auto"))
        guard let language = source else {
            return DictationLanguage.automaticModel(saved: saved) { $0.hasWhisperModel }
        }
        if let saved {
            if saved == "haas" && language == .ja { return nil }
            if let model = RecognitionModel(rawValue: saved), model.supports(language) { return model }
        }
        if language == .ja && JapaneseDictation.installed { return nil }
        return RecognitionModel.allCases.first {
            $0 != .apple && $0.supports(language) && $0.hasWhisperModel
        } ?? .apple
    }
    // Inherit a fixed-language preference for the native language and
    // favorites until the user explicitly assigns a model (or the default).
    // The empty string means "use the general model", even for a favorite.
    @Published private(set) var priorities: [SpeechLanguage: String] = loadPriorities()

    private static func loadPriorities() -> [SpeechLanguage: String] {
        let prefs = UserDefaults.standard
        let overrides = prefs.dictionary(forKey: "dictationPriorities") as? [String: String] ?? [:]
        let favorites = Set([SpeechLanguage.nativeLanguage] + SpeechLanguage.frequent)
        let installed = RecognitionModel.allCases
        var result = [SpeechLanguage: String]()
        for code in SpeechLanguage.allCases {
            var id = overrides[code.rawValue]
            if id == nil && favorites.contains(code) {
                id = prefs.string(forKey: "dictationModel." + code.rawValue)
                if id == nil, code == .ja, JapaneseDictation.installed { id = "haas" }
            }
            guard let id, !id.isEmpty else { continue }
            if id == "haas" && code == .ja || installed.contains(where: {
                $0.rawValue == id && $0.supports(code)
            }) { result[code] = id }
        }
        return result
    }

    func refreshPriorities() {
        let next = Self.loadPriorities()
        guard next != priorities else { return }
        let wasHaas = usesHaas
        priorities = next
        if wasHaas != usesHaas { resetWarmup() }
    }

    func choosePriority(_ value: String, for code: SpeechLanguage) {
        guard automatic, !busy else { return }
        let prefs = UserDefaults.standard
        var values = prefs.dictionary(forKey: "dictationPriorities") as? [String: String] ?? [:]
        values[code.rawValue] = value
        prefs.set(values, forKey: "dictationPriorities")
        refreshPriorities()
    }

    private func resetWarmup() {
        warmup?.cancel()
        warmup = nil
        model = JapaneseDictation()
        ready = false
        if enabled { warmUp() }
    }

    @Published var recognition: RecognitionModel? = preferred(for: DictationLanguage.current.source(native: .nativeLanguage)) {
        didSet {
            UserDefaults.standard.set(recognition?.rawValue ?? "haas", forKey: "dictationModel." + (source?.rawValue ?? "auto"))
            guard recognition != oldValue else { return }
            resetWarmup()
        }
    }
    var usesHaas: Bool { automatic ? priorities[.ja] == "haas" : recognition == nil && language == .ja }

    // Keep fallback decisions local to this recording. A shared model can
    // disappear between a settings check and a key press.
    func preferredRoutes() -> [DictationPriority] {
        guard automatic else { return [] }
        let choices = RecognitionModel.allCases
        return priorities.compactMap { code, value in
            if value == "haas", code == .ja, JapaneseDictation.installed {
                return DictationPriority(language: code, ready: { [warmup] in
                    do { try await warmup?.value; return JapaneseDictation.installed }
                    catch { return false }
                }) { [weak self, model] samples, report in
                    self?.activeRecognizer = JapaneseDictation.name
                    self?.hud.showModel(JapaneseDictation.name)
                    try Task.checkCancellation()
                    return try await model.recognize(samples) { text, draft in await report(text, draft) }
                }
            }
            guard let selected = choices.first(where: { $0.rawValue == value && $0.supports(code) }), selected != recognition else { return nil }
            let pair = LanguagePair(source: code, target: code.alternative())
            if selected == .apple {
                return .system(for: pair) { [weak self] in
                    self?.activeRecognizer = selected.title
                    self?.hud.showModel(self?.t(selected.title) ?? selected.title)
                }
            }
            return DictationPriority(language: code, ready: {
                await selected.availability(for: pair) == .ready
            }) { [weak self] samples, report in
                self?.activeRecognizer = selected.title
                self?.hud.showModel(self?.t(selected.title) ?? selected.title)
                return try await selected.dictate(samples, language: code, update: report)
            }
        }
    }

    func refreshAutomaticModel() {
        guard automatic, !busy, recognition?.hasWhisperModel != true else { return }
        let next = Self.preferred(for: nil)
        if recognition != next { recognition = next }
    }
    var pair: LanguagePair { options.standard.pair(from: language) }
    var modelName: String { recognition.map { t($0.title) } ?? JapaneseDictation.name }
    private let hud = DictationHUD()
    private let t: (String) -> String
    private let languages: () -> [SpeechLanguage]
    private let languageName: (SpeechLanguage) -> String
    private var warmup: Task<Void, Error>?
    private var monitors: [Any] = []
    private var ready = false
    private var gesture = DictationGesture.idle
    private var pending: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var mic: DictationMic?
    private let media = DictationMedia(recoveryExecutable: Bundle.main.executableURL)
    private var activeRecognizer = ""
    private var stoppedAt: ContinuousClock.Instant?
    private var cancelled = false
    private var recovery: String?
    // Keep the previous on/off preference when upgrading from the right-Option-only version.
    @Published var enabled = UserDefaults.standard.object(forKey: "rightOptionDictation") as? Bool ?? true {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: "rightOptionDictation")
            if enabled { warmUp(); authorize() } else { cancel(); health.reset() }
        }
    }
    @Published var key = DictationKey(rawValue: UInt16(clamping: UserDefaults.standard.integer(forKey: "dictationHoldKey"))) ?? .rightCommand {
        didSet {
            guard key != oldValue else { return }
            cancel()
            UserDefaults.standard.set(Int(key.rawValue), forKey: "dictationHoldKey")
        }
    }

    init(languages: @escaping () -> [SpeechLanguage] = { SpeechLanguage.allCases },
         languageName: @escaping (SpeechLanguage) -> String, localize: @escaping (String) -> String) {
        self.languages = languages
        self.languageName = languageName
        t = localize
        super.init()
    }

    func start() {
        guard monitors.isEmpty else { return }
        scheduleAnalysis()
        if enabled { warmUp() }
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPermissions),
            name: NSApplication.didBecomeActiveNotification, object: nil)
        // Register both types together. Adding a second monitor after a modifier
        // can miss an immediately following shortcut (e.g. Command-C).
        monitors = observe([.flagsChanged, .keyDown])
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(cancel),
            name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(cancel),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    private func observe(_ mask: NSEvent.EventTypeMask) -> [Any] {
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
            return event
        }
        return [global, local].compactMap { $0 }
    }

    private func warmUp() {
        guard usesHaas, JapaneseDictation.installed, warmup == nil, job == nil else { return }
        warmup = Task { [model] in
            try await model.prepare()
            try Task.checkCancellation()
            ready = true
            if mic != nil { hud.message = recordingMessage }
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        cancel()
        media.end()
    }

    func menuItem(workspace: NSMenuItem, settings: NSMenuItem, historyItem: NSMenuItem) -> NSMenuItem {
        let item = NSMenuItem(title: t("音声入力") + "  ·  " + t(key.label), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        func add(_ label: String, _ selector: Selector) -> NSMenuItem {
            let action = menu.addItem(withTitle: t(label), action: selector, keyEquivalent: "")
            action.target = self
            return action
        }
        _ = menu.addItem(withTitle: modelName + "  ·  " + languageLabel, action: nil, keyEquivalent: "")
        add("音声入力を有効にする", #selector(toggle)).state = enabled ? .on : .off
        refreshPermissions()
        if !microphoneAllowed { _ = add("マイクのアクセスを設定…", #selector(setupMicrophone)) }
        if !accessibilityAllowed { _ = add("アクセシビリティ設定を開く…", #selector(setupAccessibility)) }
        if recovery != nil {
            menu.addItem(.separator())
            _ = add("直前の音声入力をコピー", #selector(copyResult))
            if !busy { _ = add("直前の音声入力を再挿入", #selector(reinsert)) }
        }
        menu.addItem(.separator())
        menu.addItem(workspace)
        menu.addItem(historyItem)
        menu.addItem(settings)
        item.submenu = menu
        return item
    }

    @objc private func toggle() {
        enabled.toggle()
    }

    @objc private func copyResult() {
        guard let recovery else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(recovery, forType: .string)
    }

    @objc private func reinsert() {
        guard !busy, let recovery, let target = DictationTarget() else {
            hud.show(t("入力欄にカーソルを置いてください"))
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard !busy, self.recovery == recovery else { return }
            if !(await target.insert(recovery)) {
                hud.show(t("入力を確認できません。音声入力メニューからコピーできます"))
            }
        }
    }

    @Published private(set) var microphoneAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @Published private(set) var accessibilityAllowed = AXIsProcessTrusted()
    @Published private(set) var settingsError: String?

    @objc func refreshPermissions() {
        let micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let axOK = AXIsProcessTrusted()
        if microphoneAllowed != micOK { microphoneAllowed = micOK }
        if micOK && health.issue == .permission { health.reset() }
        if !micOK && mic != nil { health.issue = .permission }
        if accessibilityAllowed != axOK {
            accessibilityAllowed = axOK
            // A monitor created before access was granted may never receive global keys.
            if !monitors.isEmpty {
                monitors.forEach(NSEvent.removeMonitor)
                monitors = observe([.flagsChanged, .keyDown])
            }
        }
        if micOK && axOK {
            if settingsError != nil { settingsError = nil }
        } else if mic != nil { cancel() }
    }

    @objc func authorize() {
        refreshPermissions()
        if !microphoneAllowed { setupMicrophone() }
        else if !accessibilityAllowed { setupAccessibility() }
    }

    @objc func setupMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refreshPermissions()
            }
        } else { openPrivacy("Microphone") }
    }

    func setupScreenCapture() {
        if !CGRequestScreenCaptureAccess() { openPrivacy("ScreenCapture") }
    }

    @objc func setupAccessibility() {
        // macOS can suppress a repeated AX prompt. Always take the user to the pane.
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        openPrivacy("Accessibility")
    }

    private func openPrivacy(_ pane: String) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)!
        settingsError = NSWorkspace.shared.open(url) ? nil : "システム設定の「プライバシーとセキュリティ」を開いてください。"
    }

    private var recordingMessage: String {
        if recognition == nil && !ready { return t("録音中  ·  モデルを準備しています…") }
        let prefix = detectedLanguage.map { $0.rawValue.uppercased() + "  ·  " } ?? ""
        if gesture == .holding { return prefix + t("離して入力  ·  Escで取消") }
        return prefix + t("{key}で停止  ·  Escで取消").replacingOccurrences(of: "{key}", with: t(key.compactLabel))
    }

    private func handle(_ event: NSEvent) {
        guard enabled else { return }
        if event.type == .keyDown {
            // Only the Escape key code is needed. Never read typed characters.
            let escape = event.keyCode == 53
            if escape && job != nil { cancel(); return }
            performGesture(gesture.interrupt(escape: escape))
            return
        }
        guard event.keyCode == key.rawValue else {
            performGesture(gesture.interrupt(escape: false))
            return
        }
        if !event.modifierFlags.contains(key.flag) {
            performGesture(gesture.release())
        } else if key.heldAlone(event.modifierFlags), job == nil || mic != nil {
            performGesture(gesture.press())
        }
    }

    private func performGesture(_ action: DictationGesture.Action) {
        switch action {
        case .wait:
            pending = Task {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard !Task.isCancelled, gesture == .pressed else { return }
                pending = nil
                guard key.heldAlone(NSEvent.modifierFlags) else { cancel(); return }
                performGesture(gesture.hold())
            }
        case .start:
            pending?.cancel()
            pending = nil
            begin()
            if mic == nil { gesture = .idle }
        case .finish: finish()
        case .cancel: cancel()
        case .none: break
        }
    }

    private func begin() {
        refreshAutomaticModel()
        if automatic && (recognition?.supportsLanguageDetection != true || recognition?.hasWhisperModel != true) {
            hud.show(t("自動判定には多言語版のWhisperをダウンロードしてください。"))
            return
        }
        guard recognition != nil || JapaneseDictation.installed
        else { hud.show(t("Haasのモデルが見つかりません")); return }
        refreshPermissions()
        guard microphoneAllowed else { health.issue = .permission; return }
        guard accessibilityAllowed else {
            hud.show(t("「音声入力」でアクセシビリティを許可してください"))
            return
        }
        guard let target = DictationTarget() else { hud.show(t("入力欄にカーソルを置いてください")); return }
        let app = NSRunningApplication(processIdentifier: target.pid)
        let appName = app?.localizedName ?? ""
        let settings = options
        let profile = settings.profile(for: app?.bundleIdentifier)
        let selectedSource = source
        let selectedModel = recognition
        let vocabulary = RecordingVocabulary(settings: settings, profile: profile, learning: learning)

        let input = DictationMic()
        let stream: AsyncThrowingStream<[Float], Error>
        // Silence playback before the first input buffer, even for a cold start.
        if muteOutput { media.begin() }
        do { stream = try input.start(deviceUID: microphone) }
        catch {
            media.end()
            health.issue = .microphone
            return
        }
        let started = ContinuousClock.now
        stoppedAt = nil
        activeRecognizer = selectedModel?.title ?? JapaneseDictation.name
        health.reset()
        observation?.cancel()
        stopAnalysis()
        mic = input
        trialRecording = target.isTrial
        // Activating a headset microphone can also switch the output device.
        if muteOutput { checkOutput(media.refresh()) }
        cancelled = false
        busy = true
        let screen: Task<String, Never>?
        if !profile.usesPlan && profile.useScreen && profile.style != .verbatim && CGPreflightScreenCaptureAccess() {
            let displayID = target.displayID
            screen = Task.detached(priority: .userInitiated) {
                await ScreenContext.read(displayID: displayID, language: selectedSource) ?? ""
            }
        } else { screen = nil }
        screenTask = screen
        // Reuse the existing opt-in OCR snapshot without making preview wait for it.
        if let selectedSource { _ = vocabulary.hints(for: selectedSource) }
        if let screen {
            Task { [weak vocabulary] in vocabulary?.context = await screen.value }
        }
        recordingAppID = app?.bundleIdentifier
        detectedLanguage = nil
        let initialTarget = profile.recordingTarget(from: selectedSource)
        recordingTarget = initialTarget
        hud.showRecording(recordingMessage, modelName: modelName, source: selectedSource, target: initialTarget,
                          enabled: profile.translate, localize: t, languageName: languageName,
                          choices: languages(), level: input.level, shortcut: key)
        watchdog = Task {
            // A menu or another process can swallow a modifier-up event.
            for _ in 0..<3000 {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                if muteOutput { checkOutput(media.refresh()) }
                // If capture stops mid-utterance, let the user finish the audio already received.
                let count = input.level.bufferCount
                if health.stalled(count) && count == 0 { cancel(); return }
                if (gesture == .holding || gesture == .stopPressed) && !NSEvent.modifierFlags.contains(key.flag) { break }
            }
            finish()
        }
        job = Task { [self] in
            defer {
                hud.processing.stop()
                vocabulary.cancel()
                screen?.cancel()
                screenTask = nil
                detectedLanguage = nil
                job = nil
                busy = false
                scheduleAnalysis()
            }
            do {
                let result: String
                let language: SpeechLanguage
                if let selectedModel {
                    let transcript = try await selectedModel.dictate(stream, language: selectedSource,
                                                                  priorities: preferredRoutes()) { [weak self] text, draft, current in
                        guard let self, !self.cancelled, self.mic != nil else { return }
                        if selectedSource == nil { self.detectedLanguage = current }
                        self.preview(text, draft, hints: vocabulary.hints(for: current))
                    }
                    guard let transcript else { finish(); return }
                    (result, language) = transcript
                } else {
                    _ = try? await warmup?.value
                    try Task.checkCancellation()
                    language = .ja
                    let hints = vocabulary.hints(for: language)
                    result = try await model.recognize(stream) { [weak self] text, draft in
                        await self?.preview(text, draft, hints: hints)
                    }
                }
                guard !cancelled else { return }
                finish()
                let recognizedAt = ContinuousClock.now
                // Ending a recording without words is a normal dismissal.
                if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
                let hints = vocabulary.hints(for: language)
                let context = hints.dictionary.snippets.expansion(result) == nil ? await screen?.value ?? "" : ""
                try Task.checkCancellation()
                await deliver(result, to: target, app: appName, profile: profile, settings: settings,
                              hints: hints, context: context, started: started, recognizedAt: recognizedAt)
            } catch {
                if cancelled { return }
                finish()
                if let error = error as? DictationDetectionError {
                    hud.show(t(error == .undetermined ? "言語を判定できませんでした。入力言語を指定してください。" :
                                  "自動判定には多言語版のWhisperをダウンロードしてください。"))
                    return
                }
                health.issue = error is DictationMic.Failure ? .missingAudio : .recognition
            }
        }
    }

    private func deliver(_ original: String, to target: DictationTarget, app: String, profile: WritingProfile,
                         settings: DictationOptions, hints: DictationNames, context: String,
                         started: ContinuousClock.Instant, recognizedAt: ContinuousClock.Instant) async {
        // Always match against final recognition, never a provisional or corrected transcript.
        let language = hints.dictionary.language
        let expansion = hints.dictionary.snippets.expansion(original)
        let destination = expansion == nil && hud.translationTarget != language ? hud.translationTarget : nil
        hints.previewTask?.cancel()
        hints.text = context
        let review: DictationReadings.Resolution.State
        var replacements = 0
        var output: String
        if let expansion {
            hints.cancel()
            review = .idle
            output = expansion
        } else {
            hud.processing.stage(t("補正中"))
            review = await hints.prepare(original)
            hints.runner.release()
            output = hints.render(original, "", onReplacement: { replacements += 1 }).committed
        }
        guard !cancelled, !Task.isCancelled else { return }
        var notice: String?
        var translationFailed = false
        if expansion == nil && profile.style != .verbatim {
            hud.processing.stage(t(profile.usesPlan ? "ChatGPTで整形中" : "整形中"))
            do {
                let began = ContinuousClock.now
                let edited: String
                if profile.usesPlan {
                    guard let finishWithPlan else { throw AudioFailure("接続を確認してください。") }
                    edited = try await finishWithPlan(output, profile, language)
                } else {
                    edited = try await DictationProcessing.edit(output, profile: profile, language: language, context: context)
                }
                UsageStatistics.shared.model(.writing, profile.usesPlan ? "ChatGPT" : profile.editor.title, since: began)
                output = edited
            } catch { notice = "整形できなかったため、元の文章を使用しました" }
        }
        guard !cancelled, !Task.isCancelled else { return }
        if let destination {
            hud.processing.stage(t("翻訳中"))
            do {
                output = try await DictationProcessing.translate(output, pair: LanguagePair(source: language, target: destination), engine: settings.engine)
            } catch {
                translationFailed = true
                notice = "翻訳できませんでした。原文は自動入力していません"
            }
        }
        guard !cancelled, !Task.isCancelled else { return }
        if keepLast { recovery = output }
        let offset = expansion == nil && language == .ja && preferences.corrections && profile.useDictionary && destination == nil
            ? target.insertionOffset : nil
        if !translationFailed { hud.processing.stage(t("入力中")) }
        let inserted = translationFailed ? false : await target.insert(output)
        hud.processing.stop()
        guard !cancelled, !Task.isCancelled else { return }
        if inserted, let stoppedAt {
            UsageStatistics.shared.dictation(characters: output.count, recognized: original.count,
                recording: started.duration(to: stoppedAt), completion: stoppedAt.duration(to: .now),
                recognition: stoppedAt.duration(to: recognizedAt), model: activeRecognizer,
                replacements: replacements, snippet: expansion != nil)
        }
        if inserted, let offset, preferences.corrections {
            observation = Task { [weak self, output] in
                guard let edit = await target.correction(in: output, at: offset), !Task.isCancelled,
                      let self, preferences.corrections, original.contains(edit.heard) else { return }
                learning.add([edit], manual: options.rules(for: .ja), automatic: preferences.automatic)
            }
        }
        if settings.historyEnabled && options.historyEnabled {
            history.record(DictationEntry(app: app, original: original, output: output, language: language.rawValue,
                destination: translationFailed ? nil : destination?.rawValue, inserted: inserted, snippet: expansion != nil))
        }
        if !inserted && !translationFailed {
            notice = keepLast ? "入力を確認できません。音声入力メニューからコピーできます" : "入力を確認できませんでした"
        }
        if let notice {
            hud.show(t(notice))
            if !inserted { hud.update(output, "") }
        } else if inserted && review == .incomplete {
            hud.show(t("入力しましたが、一部の補正が完了しませんでした"))
        }
    }

    private func preview(_ text: String, _ draft: String, hints: DictationNames) {
        guard !cancelled, mic != nil else { return }
        hud.message = recordingMessage
        let preview = hints.render(text, draft)
        hud.update(preview.committed, preview.draft)
        let raw = text + draft
        let previous = hints.previewInput
        hints.previewInput = (text, draft)
        if let previous, previous.committed + previous.draft == raw { return }
        hints.previewTask?.cancel()
        hud.transcriptChanged()
        if hints.dictionary.snippets.expansion(raw) != nil {
            hud.liveReview(t("スニペット"))
            return
        }
        hints.previewTask = Task { [weak self, weak hints] in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            guard let hints, let self, !self.cancelled, self.mic != nil else { return }
            self.hud.liveReview(self.t("補正中…"), checking: true)
            let review = await hints.prepare(raw)
            guard !Task.isCancelled, !self.cancelled, self.mic != nil else { return }
            guard let current = hints.previewInput else { return }
            let updated = hints.render(current.committed, current.draft)
            self.hud.update(updated.committed, updated.draft)
            let changed = updated.committed + updated.draft != raw
            switch review {
            case .incomplete: self.hud.liveReview(self.t("補正未完了"), incomplete: true)
            case .checked: self.hud.liveReview(self.t(changed ? "補正済み" : "確認済み"))
            case .idle: self.hud.liveReview(changed ? self.t("補正済み") : "")
            }
        }
    }

    private func finish() {
        gesture = .idle
        pending?.cancel()
        pending = nil
        guard let mic else { return }
        stoppedAt = .now
        watchdog?.cancel()
        watchdog = nil
        self.mic = nil
        trialRecording = false
        let target = hud.endRecording(processing: cancelled ? nil : t("確定中"))
        mic.stop()
        checkOutput(media.end())
        if let target, !cancelled, target != recordingTarget {
            options.setDestination(target, for: recordingAppID)
        }
        recordingAppID = nil
        recordingTarget = nil
    }

    @objc private func cancel() {
        observation?.cancel()
        cancelled = true
        job?.cancel()
        screenTask?.cancel()
        finish()
        hud.hide()
    }
}

