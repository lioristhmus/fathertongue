import Foundation
import AppKit
import HaasCoreML
import FatherTongueCore

// Run with scripts/test-dictation.sh after installing Haas. No microphone or TCC grants needed.
@main struct LiveRecognitionTest {
    @MainActor static func checkAutomaticInput() throws {
        precondition(DictationLanguage(stored: nil) == .native)
        precondition(DictationLanguage(stored: "unknown") == .native)
        precondition(DictationLanguage(stored: "auto") == .automatic)
        precondition(DictationLanguage.automatic.source(native: .es) == nil)
        precondition(DictationLanguage.native.source(native: .fr) == .fr)
        for value in SpeechLanguage.allCases {
            let fixed = DictationLanguage.fixed(value)
            precondition(DictationLanguage(stored: fixed.stored) == fixed)
            precondition(fixed.source(native: .el) == value)
        }
        precondition(DictationLanguage.automaticModel(saved: "apple", available: { _ in true }) == .largeV3TurboQ5)
        precondition(DictationLanguage.automaticModel(saved: "smallEnglish", available: { [.smallEnglish, .tiny].contains($0) }) == .tiny)
        precondition(DictationLanguage.automaticModel(saved: "small", available: { _ in true }) == .small)
        precondition(DictationLanguage.automaticModel(saved: "base", available: { $0 == .medium }) == .medium)
        precondition(DictationLanguage.automaticModel(saved: nil, available: { _ in false }) == .largeV3TurboQ5)
        var options = DictationOptions()
        options.usesIT = false
        options.standard.correctNames = false
        precondition(options.standard.recordingTarget(from: nil) == SpeechLanguage.nativeLanguage)
        options.standard.destination = "es"
        precondition(options.standard.recordingTarget(from: nil) == .es)
        precondition(options.standard.recordingTarget(from: .es) != .es)
        precondition(options.standard.usesEditor(for: nil))
        try options.replaceLibrary(with: [
            LibraryEntry(kind: .replacement, language: "ru", trigger: "test", text: "RU"),
            LibraryEntry(kind: .replacement, language: "uk", trigger: "test", text: "UK"),
            LibraryEntry(kind: .snippet, language: "es", trigger: "mi firma", text: "Una firma"),
            LibraryEntry(kind: .snippet, language: "pt", trigger: "mi firma", text: "Uma assinatura")
        ])
        let empty = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let session = RecordingVocabulary(settings: options, profile: options.standard,
                                          learning: DictationLearning(directory: empty))
        try options.replaceLibrary(with: [])
        let russian = session.hints(for: .ru)
        precondition(russian.render("", "test").draft == "RU")
        let pending = Task<Void, Never> { try? await Task.sleep(for: .seconds(1)) }
        russian.previewTask = pending
        let ukrainian = session.hints(for: .uk)
        precondition(pending.isCancelled && ukrainian === session.hints(for: .uk))
        precondition(ukrainian.render("test", "").committed == "UK")
        precondition(session.hints(for: .pt).render("", "mi firma").draft == "Uma assinatura")
        precondition(session.hints(for: .es).render("Mi firma.", "").committed == "Una firma")
        precondition(session.hints(for: .fr).render("Mi firma.", "").committed == "Mi firma.")
        session.cancel()
        print("Automatic input modes, model fallback, language-specific vocabulary and target passed")
    }

    @MainActor static func checkHUD() {
        let app = NSApplication.shared
        let hud = DictationHUD(motion: false)
        func showLive(_ enabled: Bool) {
            hud.showRecording("右⌘で停止  ·  Escで取消",
                              modelName: JapaneseDictation.name, source: .ja, target: .en, enabled: enabled,
                              localize: { $0 }, languageName: { $0.rawValue })
        }
        showLive(false)
        defer { hud.hide() }
        guard let panel = app.windows.first(where: { $0.isVisible && $0 is NSPanel }),
              let glass = panel.contentView?.subviews.compactMap({ $0 as? NSGlassEffectView }).first,
              let content = glass.contentView,
              let scroll = content.subviews.compactMap({ $0 as? NSScrollView }).first,
              let document = scroll.documentView, let screen = panel.screen else {
            preconditionFailure("Missing dictation overlay")
        }
        let base = panel.frame.minY
        let limit = floor(screen.visibleFrame.height / 3)
        let line = "録音中、長い文章を読み返しても表示位置が動かないことを確認しています。"
        hud.update("短い文章", "")
        let start = panel.frame.height
        precondition(!panel.hasShadow && glass.cornerRadius == 18 && glass.style == .regular)
        precondition(panel.contentView!.layer?.shadowPath?.boundingBox == glass.frame)
        let dictionary = DictationDictionary([
            DictationWord(heard: "ギットハブ", written: "GitHub"),
            DictationWord(heard: "コーデックス", written: "Codex", learned: true),
            DictationWord(heard: "Codex", written: "二重置換")
        ])
        let french = DictationDictionary([DictationWord(heard: "art", written: "ART"),
                                          DictationWord(heard: "étude", written: "Étude")], language: .fr)
        precondition(french.render("écart art article étude").committed == "écart ART article Étude")
        let ukrainian = DictationDictionary([DictationWord(heard: "Київ", written: "Kyiv")], language: .uk)
        precondition(ukrainian.render("Київський Київ").committed == "Київський Kyiv")
        let chinese = DictationDictionary([DictationWord(heard: "swift", written: "Swift")], language: .zh)
        precondition(chinese.render("使用swift开发").committed == "使用Swift开发")
        precondition(WritingProfile().usesEditor(for: .ja) && !WritingProfile().usesEditor(for: .fr))
        print("Multilingual dictionary boundaries passed")
        let raw = "📚ギットハブとコーデックスを使う"
        let expected = "📚GitHubとCodexを使う"
        for i in Array(raw.indices) + [raw.endIndex] {
            let preview = dictionary.render(String(raw[..<i]), String(raw[i...]))
            precondition(preview.committed + preview.draft == expected)
        }
        precondition(dictionary.render(raw).committed == expected)
        precondition(dictionary.render("コー", "デ") == ("コー", "デ"))
        precondition(dictionary.render("", "コーデックス") == ("", "Codex"))
        precondition(dictionary.render("コーデックス", "アプリ") == ("コーデックス", "アプリ"))
        precondition(dictionary.render("📚ギットハブ", "に戻す") == ("📚GitHub", "に戻す"))
        precondition(DictationDictionary([]).render("ギットハブ", "コーデックス") == ("ギットハブ", "コーデックス"))
        let crossing = dictionary.render("📚ギットハブとコーデ", "ックスを使う")
        precondition(crossing == ("📚GitHubと", "Codexを使う"))
        hud.update(crossing.committed, crossing.draft)
        let live = (document as! NSTextView).textStorage!
        let split = crossing.committed.utf16.count
        precondition(live.string == expected)
        precondition((live.attribute(.foregroundColor, at: split - 1, effectiveRange: nil) as! NSColor) == .white)
        precondition((live.attribute(.foregroundColor, at: split, effectiveRange: nil) as! NSColor).whiteComponent < 1)
        print("Live manual and learned dictionary, split, color and final output passed")
        hud.update("文", "字")
        let storage = (document as! NSTextView).textStorage!
        let color = storage.attribute(.foregroundColor, at: 1, effectiveRange: nil) as! NSColor
        precondition(color.whiteComponent > 0.8 && color.alphaComponent == 1)
        precondition(!panel.canBecomeKey && !panel.ignoresMouseEvents)
        hud.update(String(repeating: line, count: 3), "入力中")
        precondition(panel.frame.height > start && panel.frame.minY == base)
        let long = String(repeating: line, count: 90)
        hud.update(long, "入力中")
        precondition(panel.frame.height == limit && panel.frame.minY == base)
        precondition(panel.contentView!.layer?.shadowPath?.boundingBox == glass.frame)
        precondition(content.bounds.height == panel.frame.height - 28)
        precondition(abs(scroll.contentView.bounds.maxY - document.frame.height) < 2)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 48))
        hud.update(long + line, "追加")
        precondition(scroll.contentView.bounds.minY == 48)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - scroll.contentSize.height))
        hud.update(long + line + line, "末尾")
        precondition(abs(scroll.contentView.bounds.maxY - document.frame.height) < 2)
        hud.update("", "短文")
        precondition(panel.frame.height == start && panel.frame.minY == base)
        print("HUD height, scroll and resume passed", start, limit)
        let controls = content.subviews
        let button = controls.first { $0.identifier?.rawValue == "translateDictation" } as! NSButton
        let languages = controls.first { $0.identifier?.rawValue == "dictationLanguageMenu" } as! NSPopUpButton
        precondition(!languages.isHidden && !button.isHidden && button.state == .off)
        precondition(languages.titleOfSelectedItem == "en" && languages.indexOfItem(withTitle: "ja") == -1)
        precondition(button.frame.maxX < languages.frame.minX && languages.frame.maxX < panel.frame.width)
        button.performClick(nil)
        languages.selectItem(withTitle: "fr")
        hud.update("続き", "")
        precondition(hud.recording && button.state == .on && hud.translationTarget == nil)
        precondition(hud.endRecording() == .fr && hud.translationTarget == .fr)
        precondition(!panel.isVisible && button.isHidden && languages.isHidden)
        precondition(hud.endRecording() == nil && hud.translationTarget == .fr)
        showLive(false)
        precondition(button.state == .off && hud.translationTarget == nil && languages.titleOfSelectedItem == "en")
        button.performClick(nil)
        button.performClick(nil)
        hud.endRecording()
        precondition(hud.translationTarget == nil)
        showLive(true)
        precondition(button.state == .on)
        button.performClick(nil)
        hud.endRecording()
        precondition(hud.translationTarget == nil)
        hud.showRecording("FR", modelName: "Whisper", source: nil, target: .ja, enabled: true,
                          localize: { $0 }, languageName: { $0.rawValue })
        precondition(languages.numberOfItems == SpeechLanguage.allCases.count)
        precondition(languages.titleOfSelectedItem == "ja")
        languages.selectItem(withTitle: "uk")
        precondition(hud.endRecording() == .uk && hud.translationTarget == .uk)
        print("HUD translation choice, reset and cancellation passed")
        showLive(false)
        hud.update("ことりんでアプリを開発します。", "")
        let spinner = controls.compactMap { $0 as? NSProgressIndicator }.first!
        let review = controls.first { $0.identifier?.rawValue == "dictationReview" } as! NSTextField
        let status = controls.compactMap { $0 as? NSTextField }.first { $0.stringValue == hud.message }!
        precondition(spinner.isHidden && review.isHidden)
        let original = hud.message
        let stop = "EN  ·  Right ⌘ to stop"
        let instructions = stop + "  ·  Press Escape to cancel this recording and discard the draft"
        hud.message = instructions
        precondition(status.stringValue == stop && status.toolTip == instructions)
        precondition(status.accessibilityLabel() == instructions && hud.message == instructions)
        hud.message = "Stop"
        precondition(status.stringValue == "Stop" && status.toolTip == nil)
        hud.message = original
        hud.liveReview("補正中…", checking: true)
        hud.transcriptChanged()
        precondition(!spinner.isHidden && !review.isHidden && !button.isHidden)
        precondition(review.frame.maxX < status.frame.minX && status.frame.maxX < button.frame.minX)
        precondition(spinner.frame.maxX < review.frame.minX && hud.message.contains("で停止"))
        hud.liveReview("補正済み")
        precondition(spinner.isHidden && review.stringValue == "補正済み")
        hud.transcriptChanged()
        precondition(review.isHidden)
        hud.liveReview("補正中…", checking: true)
        hud.endRecording()
        precondition(!panel.isVisible && spinner.isHidden && review.isHidden && button.isHidden && !hud.recording)
        // A recognition callback can arrive while the audio stream drains.
        hud.update("Kotlinでアプリを開発します。", "")
        hud.liveReview("補正済み")
        precondition(!panel.isVisible && live.string.isEmpty && review.isHidden)
        // Failed insertion still gives the user a chance to recover the text.
        hud.show("入力を確認できませんでした")
        hud.update("Kotlinでアプリを開発します。", "")
        precondition(panel.isVisible && !hud.recording && live.string.hasPrefix("Kotlin"))
        showLive(false)
        hud.liveReview("補正未完了", incomplete: true)
        precondition(!review.isHidden && spinner.isHidden && hud.recording)
        hud.hide()
        precondition(!panel.isVisible && spinner.isHidden && review.isHidden)
        print("HUD live correction, immediate stop, late preview, recovery and reset passed")
    }


    @MainActor static func checkMotion() async throws {
        precondition(DictationKey.rightCommand.compactLabel == "右⌘")
        precondition(Set(DictationKey.allCases.map(\.compactLabel)).count == 8)
        let level = DictationLevel()
        let health = DictationHealth()
        let silence = [Float](repeating: 0, count: 256)
        for _ in 0..<60 {
            level.measure(silence, count: silence.count)
            precondition(level.amplitude == 0 && !health.stalled(level.bufferCount))
        }
        precondition(health.issue == nil)
        for _ in 0..<29 { precondition(!health.stalled(level.bufferCount)) }
        precondition(health.stalled(level.bufferCount) && health.issue == .missingAudio)
        level.measure(silence, count: silence.count)
        precondition(!health.stalled(level.bufferCount) && health.issue == nil)
        health.issue = .microphone
        health.reset()
        precondition(health.issue == nil)
        let tone = [Float](repeating: 0.08, count: 256)
        level.measure(tone, count: tone.count)
        precondition(level.amplitude > 0.5 && level.amplitude == 0)
        let hud = DictationHUD()
        func start() {
            hud.showRecording("右⌘で停止  ·  Escで取消", modelName: "Haas", source: .ja, target: .en,
                              enabled: false, localize: { $0 }, languageName: { $0.rawValue }, level: level)
        }
        start()
        let panel = NSApplication.shared.windows.first { $0.isVisible && $0 is NSPanel }!
        let glass = panel.contentView!.subviews.compactMap { $0 as? NSGlassEffectView }.first!
        let wave = glass.contentView!.subviews.compactMap { $0 as? DictationWaveform }.first!
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let frame = panel.frame
        level.measure(tone, count: tone.count)
        try await Task.sleep(for: .milliseconds(180))
        precondition(panel.alphaValue == 1 && wave.isHidden != motion)
        if motion {
            precondition(wave.bars.indices.map(wave.barHeight).max()! > 6)
        }
        hud.update("行1\n行2\n行3", "")
        if motion { precondition(panel.frame.height == frame.height) }
        try await Task.sleep(for: .milliseconds(235))
        precondition(panel.frame.minY == frame.minY && panel.frame.height == frame.height + 48)
        hud.update("短文", "")
        hud.update("行1\n行2", "")
        try await Task.sleep(for: .milliseconds(230))
        precondition(panel.frame.height == frame.height + 24 && panel.frame.minY == frame.minY)
        // Wait for the decaying tail to leave all seven bars, including on a busy display.
        for _ in 0..<20 where wave.bars.contains(where: { $0 > 0 }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(wave.bars.allSatisfy { $0 == 0 })
        if motion {
            let first = wave.bars.indices.map(wave.barHeight)
            try await Task.sleep(for: .milliseconds(220))
            let second = wave.bars.indices.map(wave.barHeight)
            precondition(first != second && (first + second).allSatisfy { (3...5).contains($0) })
            precondition(level.amplitude == 0)
        }
        print("Idle ripple, silent input, missing audio and recovery passed")
        hud.update("最後の行\n追加の行\nさらに追加", "")
        hud.liveReview("補正中…", checking: true)
        hud.endRecording()
        precondition(!panel.isVisible && wave.isHidden && !hud.recording)
        // No in-flight resize or fade may resurrect or dismiss the next recording.
        start()
        hud.endRecording()
        precondition(!panel.isVisible && wave.isHidden)
        start()
        try await Task.sleep(for: .milliseconds(230))
        precondition(panel.isVisible && panel.alphaValue == 1 && panel.frame == frame)
        hud.hide()
        try await Task.sleep(for: .milliseconds(200))
        precondition(!panel.isVisible && wave.isHidden)
        print("Live waveform, shortcut symbols, bottom anchoring, resize, fade and immediate reopen passed")
    }

    @MainActor static func checkProcessing() async throws {
        let app = NSApplication.shared
        func indicator() -> NSWindow? {
            app.windows.first { $0.isVisible && $0.identifier?.rawValue == "dictation.processing" }
        }
        for motion in [true, false] {
            let animated = motion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let hud = DictationHUD(motion: motion)
            defer { hud.hide(animated: false) }
            func start() {
                hud.showRecording("右⌘で停止", modelName: "Haas", source: .ja, target: .en, enabled: true,
                                  localize: { $0 }, languageName: { $0.title }, level: DictationLevel())
            }
            start()
            let recording = app.windows.first { $0.isVisible && $0 is NSPanel }!
            let before = recording.frame
            hud.update("1行目\n2行目\n3行目", "続き")
            hud.liveReview("補正中…", checking: true)
            precondition(hud.endRecording(processing: "確定中") == .en)
            precondition(!recording.isVisible && !hud.recording && hud.translationTarget == .en)
            hud.update("遅れたプレビュー", "")
            hud.processing.stage("整形中")
            try await Task.sleep(for: .milliseconds(275))
            guard let panel = indicator(),
                  let glass = panel.contentView?.subviews.first as? NSGlassEffectView,
                  let views = glass.contentView?.subviews,
                  let wave = views.compactMap({ $0 as? DictationWaveform }).first,
                  let label = views.compactMap({ $0 as? NSTextField }).first else {
                preconditionFailure("Missing processing indicator")
            }
            precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)
            precondition(!recording.isVisible && views.count == 2 && glass.cornerRadius == 14)
            precondition(abs(panel.frame.midX - before.midX) <= 0.5 && panel.frame.midY == before.minY + 35)
            precondition(glass.frame.height == 28 && (!animated || glass.frame.width == 46))
            let bars = wave.bars
            try await Task.sleep(for: .milliseconds(420))
            precondition((bars != wave.bars) == animated)
            precondition(label.stringValue == "整形中" && label.alphaValue == 1)
            precondition(label.frame.width >= label.cell!.cellSize.width && label.frame.maxX < glass.frame.width)
            precondition(abs(panel.frame.midX - before.midX) <= 0.5 && glass.frame.width < 100)
            hud.processing.stage("Traduction en cours")
            try await Task.sleep(for: .milliseconds(220))
            precondition(label.stringValue == "Traduction en cours" && label.frame.width >= label.cell!.cellSize.width)
            precondition(abs(panel.frame.midX - before.midX) <= 0.5 && !recording.isVisible)
            hud.processing.stop()
            precondition(indicator() == nil && !recording.isVisible)

            // A delayed start on an empty preview must not survive a cancellation.
            start()
            hud.endRecording(processing: "確定中")
            hud.hide()
            try await Task.sleep(for: .milliseconds(250))
            precondition(indicator() == nil && !recording.isVisible)
            start()
            hud.update("試験", "")
            hud.endRecording(processing: "補正中")
            try await Task.sleep(for: .milliseconds(80))
            precondition(indicator() != nil)
            hud.show("入力を確認できませんでした")
            hud.processing.stop() // the recording task's defer must preserve the notice
            precondition(indicator() == nil && recording.isVisible && hud.message == "入力を確認できませんでした")
            start()
            try await Task.sleep(for: .milliseconds(200))
            precondition(indicator() == nil && recording.isVisible && hud.recording)
        }
        print("Processing indicator, stage labels, motion, focus, cancellation and recovery passed")
    }

    @MainActor static func checkWriting() throws {
        let suite = "local.fathertongue.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = DictationOptions.load(defaults)
        precondition(!options.historyEnabled && !options.standard.useScreen)
        precondition(options.standard.style == .verbatim && !options.standard.translate)
        options.rules = [AppWritingRule(id: "test.editor", name: "Editor",
                                        profile: WritingProfile(style: .business, translate: true))]
        options.words = [
            DictationWord(heard: "ファザー", written: "father"),
            DictationWord(heard: "ファザータン", written: "fathertongue"),
            DictationWord(heard: "father", written: "Dad"),
            DictationWord(heard: "c++", written: "C++")
        ]
        precondition(DictationDictionary(options.words).render("ファザータンとファザー father grandfather c++").committed ==
                     "fathertongueとfather Dad grandfather C++")
        options.rules[0].profile.editor = .qwen4
        options.rules[0].profile.useScreen = true
        options.save(defaults)
        var bookSettings = DictationOptions.load(defaults)
        precondition(bookSettings.words.count == 4 && bookSettings.usesIT && bookSettings.personalTerms == nil)
        let it = bookSettings.vocabulary
        precondition(it.count >= 80 && Set(it.map(\.id)).count == it.count)
        let book = DictationWordbook(it)
        precondition(book.nearest("ピグマ")?.written == "Figma")
        precondition(book.nearest("yoshon")?.written == "Python")
        precondition(book.matches("カメラのズーム。ズームで会議", excluding: []).count == 2)
        precondition(book.matches("https://zoom.us zoom@example.test", excluding: []).isEmpty)
        precondition(book.matches("ズームで会議", excluding: [NSRange(location: 0, length: 3)]).isEmpty)
        let noisy = "youtunで分析。vyonでコードを書く"
        let ranges = book.uncertainLatin(noisy, excluding: [])
        precondition(book.jointTerm("Python", raw: noisy as NSString, ranges: ranges)?.written == "Python")
        precondition(book.jointTerm("YouTube", raw: noisy as NSString, ranges: ranges) == nil)
        let term = DictationTerm(written: "Kotlin", reading: "コトリン")
        bookSettings.personalTerms = [term]
        bookSettings.usesIT = false
        bookSettings.save(defaults)
        let reopened = DictationOptions.load(defaults)
        precondition(reopened.vocabulary == [term] && reopened.words.count == 4)
        precondition(DictationWordbook(reopened.vocabulary).nearest("コトリン") == term)
        let personal = DictationWordbook(reopened.vocabulary)
        precondition(personal.matches("ことりんでアプリを開発します。", excluding: []).first?.hit.replacement == term.written)
        precondition(personal.matches("言語のことりんを使う。", excluding: []).count == 1)
        precondition(personal.matches("あことりんで開発。ことりんごを買う。", excluding: []).isEmpty)
        precondition(personal.matches("ことりんで開発", excluding: [NSRange(location: 0, length: 4)]).isEmpty)
        precondition(DictationWordbook([term, DictationTerm(written:"Other",reading:term.reading)]).nearest("コトリン") == nil)
        options.save(defaults)
        print("Wordbook migration, persistence, IT terms, ambiguity, exclusions and joint matches passed")
        let saved = DictationOptions.load(defaults)
        precondition(saved.profile(for: "test.editor").style == .business)
        precondition(saved.profile(for: "test.editor").translate)
        precondition(saved.profile(for: "test.editor").editor == .qwen4)
        precondition(saved.profile(for: "test.editor").useScreen)
        precondition(saved.standard.editor == .apple && !saved.standard.useScreen)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved.standard)) as! [String:Any]
        old["useContext"] = true
        let migrated = try JSONDecoder().decode(WritingProfile.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(!migrated.useScreen)
        let reference = ScreenContext.reference("Other material\n会議 fathertongue\n会議 token 6789012", for: "次の会議のこと")
        precondition(reference == "会議 fathertongue")
        let sample = "fathertongueの会議"
        let useful = ScreenContext.reference("fathertongue meeting\nMoonGarden 会議", for: sample)
        precondition(useful == "fathertongue meeting")
        precondition(!ScreenContext.preservesNames(sample, in: "MoonGarden 会議"))
        precondition(!saved.profile(for: "other").translate)
        options.setDestination(.fr, for: "test.editor")
        precondition(options.profile(for: "test.editor").destination == "fr")
        precondition(options.standard.destination == "native")
        let preferred = SpeechLanguage.nativeLanguage
        precondition(options.standard.pair(from: preferred.alternative()).target == preferred)
        precondition(options.standard.pair(from: preferred).target != preferred)
        // Prior releases saved an explicit language code even when it happened to match the default.
        old["destination"] = "en"
        let explicit = try JSONDecoder().decode(WritingProfile.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(explicit.destination == "en" && explicit.pair(from: .de).target == .en)
        options.setDestination(.ko, for: "other")
        precondition(options.standard.destination == "ko" && !options.standard.translate)
        precondition(options.profile(for: "test.editor").destination == "fr")
        precondition(saved.standard.pair(from: .en).target != .en)
        var legacy = try JSONSerialization.jsonObject(with: defaults.data(forKey: "dictationOptions")!) as! [String: Any]
        legacy["translationKey"] = 60
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "dictationOptions")
        precondition(DictationOptions.load(defaults).rules.count == 1)
        precondition(saved.words.count == 4)
        let folder = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: folder) }
        var history = DictationHistory(directory: folder)
        precondition(history.entries.isEmpty)
        for index in 0...101 {
            history.record(.init(app: "Example", original: "原文 \(index)", output: "Text \(index)",
                                 language: "ja", destination: "en", inserted: index % 2 == 0))
        }
        history = DictationHistory(directory: folder)
        precondition(history.entries.count == 100 && history.entries.first?.output == "Text 101")
        precondition(history.entries.last?.original == "原文 2" && history.entries.first?.inserted == false)
        history.remove(history.entries[0].id)
        precondition(DictationHistory(directory: folder).entries.first?.output == "Text 100")
        history.clear()
        precondition(DictationHistory(directory: folder).entries.isEmpty)
        print("Dictation profiles, dictionary and history passed")
    }


    static func checkLearning() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var db = DictationLearning(directory: dir)
        let before = "🗒️ コーデックスを試します。"
        let after = "🗒️ Codexを試します。"
        let edit = LearnedSpelling.correction(before, after)!
        precondition(edit.heard == "コーデックス" && edit.written == "Codex" && edit.unambiguous)
        precondition(LearnedSpelling.correction("githubを開く", "GitHubを開く")?.heard == "github")
        precondition(LearnedSpelling.correction("王政翻訳", "音声翻訳")?.unambiguous == false)
        precondition(LearnedSpelling.correction(before, before + "追記") == nil)
        precondition(LearnedSpelling.correction(before, "") == nil)
        precondition(LearnedSpelling.correction(before, "別の文です。") == nil)
        precondition(LearnedSpelling.correction(before, "🗒️ test@example.comを試します。") == nil)
        let history = [
            DictationEntry(app: "Test", original: before, output: after, language: "ja", destination: nil, inserted: true),
            DictationEntry(app: "Test", original: "テスト", output: "test", language: "ja", destination: "en", inserted: true),
            DictationEntry(app: "Test", original: "スキップ", output: "", language: "ja", destination: nil, inserted: false)
        ]
        let terms = db.terms(history, manual: [])
        precondition(terms == ["コーデックス"])
        let suggestions = DictationLearning.parse("コーデックス=Codex\n誤り=Other\nコーデックス=Fake", terms: terms)
        precondition(suggestions.count == 1)
        let markdown = DictationLearning.parse("- コーデックス=Codex\n2. **ギットハブ**＝GitHub\n• マック=Mac\n- 未登録=Fake\n- テスト=invalid/path",
                                                terms: ["コーデックス", "ギットハブ", "マック", "テスト"])
        precondition(markdown.map(\.written) == ["Codex", "GitHub", "Mac"])
        db.add(suggestions, manual: [], automatic: true, entry: history[0].id)
        precondition(db.items.count == 1 && db.dictionary([]).isEmpty)
        precondition(DictationDictionary(db.dictionary([])).render("", before) == ("", before))
        db.approve(db.items[0].id)
        precondition(DictationDictionary(db.dictionary([])).render("", before) == ("", after))
        precondition(DictationDictionary(db.dictionary([])).render(before).committed == after)
        db.remove(db.items[0])
        db.add([edit], manual: [], automatic: false)
        precondition(db.dictionary([]).isEmpty)
        db.add([edit], manual: [], automatic: true)
        db = DictationLearning(directory: dir)
        precondition(db.items.count == 1 && db.lastEntry == history[0].id)
        precondition(DictationDictionary(db.dictionary([])).render(before).committed == after)
        precondition(DictationDictionary(db.dictionary([])).render("マイコーデックス").committed == "マイコーデックス")
        let manual = [DictationWord(heard: "コーデックス", written: "CODEX")]
        precondition(DictationDictionary(db.dictionary(manual)).render("コーデックス").committed == "CODEX")
        db.reset(lastEntry: nil)
        precondition(DictationLearning(directory: dir).items.isEmpty)
        db.add(suggestions, manual: [], automatic: true)
        db.remove(db.items[0])
        precondition(db.terms(history, manual: []).isEmpty)
        print("Learning tests passed")
    }


    @MainActor static func checkReadings() async throws {
        let github = DictationWord(heard: "ギットハブ", written: "GitHub")
        let d = DictationDictionary([github])
        let examples = [
            ("きっとハブにプッシュして", "GitHubにプッシュして"),
            ("ギットアップのリポジトリ", "GitHubのリポジトリ"),
            ("コミットをきっとハブに送る", "コミットをGitHubに送る"),
            ("ぎっとはぶでブランチを作成", "GitHubでブランチを作成"),
            ("ギットハブで公開する", "GitHubで公開する"),
            ("きっとハブ空港になる", "きっとハブ空港になる"),
            ("プッシュ通知はきっとハブに届きます", "プッシュ通知はきっとハブに届きます"),
            ("きっと明日は晴れる", "きっと明日は晴れる"),
            ("これはきっとハブだろう", "これはきっとハブだろう"),
            ("きっとハブ", "きっとハブ"),
            ("プッシュ通知。きっとハブ空港になる", "プッシュ通知。きっとハブ空港になる"),
            ("リポジトリによると、きっとハブ空港になる", "リポジトリによると、きっとハブ空港になる")
        ]
        let unknown = DictationReadings([])
        let sentence = "📷ズームで会議に参加し、カメラのズームを調節する"
        let expected = "📷Zoomで会議に参加し、カメラのズームを調節する"
        let tokens = unknown.candidates(in: sentence, excluding: [], discover: true)
        precondition(unknown.candidates(in: sentence, excluding: [], discover: false).isEmpty)
        let empty = DictationDictionary([], discover: true)
        let edits = DictationReadings.project(expected, onto: sentence, tokens: tokens, names: ["Zoom"])
        precondition(edits.count == 1)
        for split in Array(sentence.indices) + [sentence.endIndex] {
            let p = empty.render(String(sentence[..<split]), String(sentence[split...]), hits: edits)
            precondition(p.committed + p.draft == expected)
        }
        for bad in [expected + "追記", "別の文章", sentence, expected.replacingOccurrences(of: "Zoom", with: "Other")] {
            precondition(DictationReadings.project(bad, onto: sentence, tokens: tokens, names: ["Zoom"]).isEmpty)
        }
        let override = DictationDictionary([DictationWord(heard: "ズーム", written: "拡大")])
        precondition(override.render(sentence, hits: edits).committed == sentence.replacingOccurrences(of: "ズーム", with: "拡大"))
        let legacy = try JSONDecoder().decode(WritingProfile.self, from: JSONEncoder().encode(WritingProfile()))
        precondition(legacy.correctNames)
        var disabled = legacy
        disabled.correctNames = false
        let restored = try JSONDecoder().decode(WritingProfile.self, from: JSONEncoder().encode(disabled))
        precondition(!restored.correctNames)
        if DictationProcessing.supportsEditing(.ja) {
            for (input, expected) in examples {
                let hits = await d.resolve(input, screen: "GitHub", editor: .apple)
                let final = d.render(input, hits: hits).committed
                precondition(final == expected, "Contextual dictation: \(input) → \(final)")
                for split in Array(input.indices) + [input.endIndex] {
                    let preview = d.render(String(input[..<split]), String(input[split...]), hits: hits)
                    precondition(preview.committed + preview.draft == expected, input)
                }
            }
            let emoji = await d.resolve("📚きっとハブにプッシュして", screen: "", editor: .apple)
            precondition(d.render("📚きっと", "ハブにプッシュして", hits: emoji) == ("📚", "GitHubにプッシュして"))
            let open = await d.resolve("きっとハブを開く", screen: "github.com", editor: .apple)
            precondition(d.render("きっとハブを開く", hits: open).committed == "GitHubを開く")
        }
        let clash = DictationDictionary([github, DictationWord(heard: "キットハブ", written: "KitHub")])
        precondition(clash.render("きっとハブにプッシュ").committed == "きっとハブにプッシュ")
        let priority = DictationDictionary([github, DictationWord(heard: "きっとハブ", written: "別名")])
        precondition(priority.render("きっとハブにプッシュ").committed == "別名にプッシュ")
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var db = DictationLearning(directory: dir)
        let edit = LearnedSpelling.correction("きっとハブを開く", "GitHubを開く")!
        db.add([edit], manual: [github], automatic: true)
        db = DictationLearning(directory: dir)
        precondition(db.items.isEmpty && db.variants(for: github.id) == ["きっとハブ"])
        let linked = DictationDictionary(db.dictionary([github]))
        if DictationProcessing.supportsEditing(.ja) {
            let open = await linked.resolve("きっとハブを開く", screen: "", editor: .apple)
            precondition(linked.render("きっとハブを開く", hits: open).committed == "GitHubを開く")
            let literal = await linked.resolve("きっとハブ空港になる", screen: "", editor: .apple)
            precondition(literal.isEmpty)
        }
        db.forgetVariants(for: github.id)
        precondition(db.variants(for: github.id).isEmpty)
        print("Contextual readings, negative controls, split, conflicts and correction links passed")
    }


    // Drive AppKit's event loop through all animation frames. Swift's async-main
    // drain can return while an NSPanel is transitioning on command-line builds.
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do {
                try await runTests()
                print("Dictation suite completed")
                exit(0)
            } catch {
                fatalError("Dictation suite failed: \(error)")
            }
        }
        app.run()
        fatalError("AppKit stopped before the tests finished")
    }

    @MainActor static func runTests() async throws {
        try checkAutomaticInput()
        try await checkLibrary()
        try await checkReadings()
        try checkLearning()
        try checkWriting()
        checkHUD()
        try await checkMotion()
        try await checkProcessing()
        precondition(DictationKey.rightCommand.rawValue == 54 && DictationKey.leftCommand.rawValue == 55)
        for key in DictationKey.allCases {
            precondition(key.heldAlone(key.flag))
            precondition(!key.heldAlone([]))
            precondition(!key.heldAlone([.command, .option]))
        }
        var gesture = DictationGesture.idle
        precondition(gesture.release() == .none)
        precondition(gesture.press() == .wait && gesture.release() == .start)
        precondition(gesture == .handsFree && gesture.hold() == .none)
        precondition(gesture.press() == .none && gesture.release() == .finish)
        precondition(gesture.press() == .wait && gesture.hold() == .start)
        precondition(gesture == .holding && gesture.release() == .finish)
        precondition(gesture.press() == .wait && gesture.interrupt(escape: false) == .cancel)
        precondition(gesture.release() == .none && gesture == .idle)
        precondition(gesture.press() == .wait && gesture.release() == .start)
        precondition(gesture.press() == .none && gesture.interrupt(escape: false) == .none)
        precondition(gesture.release() == .none && gesture == .handsFree)
        precondition(gesture.interrupt(escape: true) == .cancel && gesture == .idle)
        let samples = try loadAudio(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        let model = JapaneseDictation()
        try await model.prepare()
        let input = AsyncThrowingStream<[Float], Error>.makeStream()
        let start = Date()
        let sender = Task.detached {
            for i in stride(from: 0, to: samples.count, by: 1600) {
                input.continuation.yield(Array(samples[i..<min(i+1600,samples.count)]))
                try await Task.sleep(for: .milliseconds(100))
            }
            input.continuation.finish()
        }
        let updates = Preview()
        let result = try await model.recognize(input.stream) { text, draft in
            let elapsed = Date().timeIntervalSince(start)
            if elapsed < Double(samples.count) / 16000 {
                await updates.add(text + draft, at: elapsed)
            }
        }
        try await sender.value
        let count = await updates.count
        print("Final:", result)
        precondition(count >= 2, "No successive live previews before the end")
        precondition(result.contains("天気") && result.contains("駅") && result.contains("会いましょう"))
        if CommandLine.arguments.count == 4 {
            try await checkLibraryRecognition(model)
        }
    }
    actor Preview {
        private var last = ""
        private(set) var count = 0
        func add(_ value: String, at elapsed: TimeInterval) {
            guard !value.isEmpty, value != last else { return }
            last = value
            count += 1
            print(String(format: "%.2f", elapsed), value)
        }
    }
}
