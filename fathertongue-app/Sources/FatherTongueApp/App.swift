import AppKit
import ServiceManagement
import CoreAudio
import Darwin
import Combine
import FatherTongueCore
import Observation
import SwiftUI
import Speech
import Translation

@main
enum FatherTongueApp {
    static let reopen = Notification.Name("local.fathertongue.listening.reopen")

    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual([DictationMedia.recoveryArgument]) {
            DictationMedia.recoverAfterExit()
            return
        }
        let app = NSApplication.shared
        // Copies launched from different paths still share preferences and the service port.
        let current = NSRunningApplication.current
        if let id = current.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
               !$0.isTerminated && ($0.launchDate ?? .distantPast, $0.processIdentifier)
                   < (current.launchDate ?? .distantPast, current.processIdentifier)
           }) {
            let command = CommandLine.arguments.first { $0 == "--text" || $0 == "--settings" || $0 == "--main" }
            DistributedNotificationCenter.default().postNotificationName(
                reopen, object: command ?? "show", userInfo: nil, deliverImmediately: true)
            return
        }
        let delegate = ApplicationController()
        app.delegate = delegate
        // Launch Services applies LSUIElement before AppKit registers the status item.
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class ApplicationController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSToolbarDelegate {
    // Snapshot before the controllers register defaults or write any files.
    private let offerSetup = SetupPanel.isFirstLaunch()
    private let listening = ListeningController()
    private let dub = YouTubeDub()
    private let ui = PanelSettings()
    private lazy var dictation = DictationController(languages: { [ui] in ui.languages }, languageName: { [ui] in ui.languageName($0) }) { [ui] in ui.t($0) }
    private var statusItem: NSStatusItem?
    private lazy var statusFace: NSImage? = {
        guard let url = Bundle.main.url(forResource: "StatusFace", withExtension: "png"),
              let face = NSImage(contentsOf: url) else { return nil }
        face.size = NSSize(width: 16, height: 16)
        return face
    }()
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var setupWindow: NSWindow?
    private var captionsWindow: NSWindow?

    // Only desktop windows count. Hidden and minimized windows stay open,
    // while status menus, popovers and sheets never acquire their own Dock entry.
    private var openWindows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        UsageStatistics.shared = UsageStatistics(
            directory: URL.applicationSupportDirectory.appending(path: "fathertongue/Usage"),
            defaults: .standard)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reopenFromCopy(_:)), name: FatherTongueApp.reopen, object: nil)
        dictation.finishWithPlan = { text, profile, language in
            try await ExternalServices.shared.edit(text, profile: profile, language: language)
        }
        dictation.start()
        if CommandLine.arguments.contains("--setup-dictation") { dictation.authorize() }
        ui.startBridge()
        dub.listen { [weak self] in
            guard let self else { return YouTubeDubSettings(allowed: false) }
            return YouTubeDubSettings(allowed: !self.listening.running && !self.listening.preparing,
                                      device: self.ui.selectedOutput,
                                      voice: self.ui.youtubeSystemVoice,
                                      volume: Float(self.ui.volume), engine: self.ui.youtubeVoice,
                                      source: self.ui.youtubeSource, target: self.ui.youtubeTargetLanguage,
                                      supertonicVoice: self.ui.youtubeSupertonicVoice,
                                      translationEngine: self.ui.youtubeEngine)
        }
        ui.appearance.apply()
        ui.configureMix(listening: listening, dub: dub)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "fathertongue"
        if let button = item.button {
            button.title = "fathertongue"
            button.imagePosition = .imageOnly
            button.toolTip = "fathertongue"
            button.setAccessibilityIdentifier("local.fathertongue.listening.status")
            button.setAccessibilityLabel("fathertongue")
        }
        statusItem = item

        let menu = NSMenu(title: "fathertongue")
        menu.delegate = self
        item.menu = menu
        menuNeedsUpdate(menu)

        ui.openSetup = { [weak self] in self?.showSetup() }
        ui.navigate = { [weak self] page in self?.presentMain(page) }
        ui.openSettings = { [weak self] pane in self?.presentSettings(pane) }
        ui.nativeDidChange = { [weak self] in self?.dictation.refreshLanguage() }
        ui.languageDidChange = { [weak self] in self?.refreshInterfaceLanguage() }
        installApplicationMenu()
        observeStatus()
        item.isVisible = true
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        if offerSetup && CommandLine.arguments.allSatisfy({ !$0.hasPrefix("--") }) { showSetup() }
        if CommandLine.arguments.contains("--main") { showMain() }
        if CommandLine.arguments.contains("--text") { showText() }
        if CommandLine.arguments.contains("--settings") { presentSettings(.text) }
    }

    private func installApplicationMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let items = NSMenu(title: ui.t(title))
            let root = NSMenuItem(title: items.title, action: nil, keyEquivalent: "")
            root.submenu = items
            bar.addItem(root)
            return items
        }
        func command(_ group: NSMenu, _ title: String, _ selector: Selector, _ key: String = "",
                     modifiers: NSEvent.ModifierFlags = .command) {
            let item = group.addItem(withTitle: ui.t(title), action: selector, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
        }

        let app = menu("fathertongue")
        command(app, "fathertongueについて", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        app.addItem(action("初期設定…", #selector(showSetup)))
        app.addItem(action("設定…", #selector(showSettings), key: ","))
        app.addItem(action("モデルカタログ…", #selector(showModelCatalog)))
        app.addItem(action("利用統計", #selector(showStatistics)))
        app.addItem(.separator())
        let services = NSMenu(title: ui.t("サービス"))
        let servicesItem = NSMenuItem(title: services.title, action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        app.addItem(servicesItem)
        NSApp.servicesMenu = services
        app.addItem(.separator())
        command(app, "fathertongueを非表示", #selector(NSApplication.hide(_:)), "h")
        command(app, "ほかを非表示", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command, .option])
        command(app, "すべてを表示", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        app.addItem(action("fathertongueを終了", #selector(quit), key: "q"))

        let file = menu("ファイル")
        file.addItem(action("メインウインドウを開く", #selector(showMain), key: "1"))
        file.addItem(action("テキスト翻訳を開く", #selector(showText), key: "t"))
        file.addItem(action("アプリ音声の翻訳を開く", #selector(showListening)))
        file.addItem(action("音声入力", #selector(showDictation)))
        file.addItem(action("視聴履歴", #selector(showVideos)))
        file.addItem(action("ブックマーク", #selector(showBookmarks)))
        file.addItem(.separator())
        file.addItem(action("閉じる", #selector(closeKeyWindow), key: "w"))

        let edit = menu("編集")
        command(edit, "取り消す", NSSelectorFromString("undo:"), "z")
        command(edit, "やり直す", NSSelectorFromString("redo:"), "z", modifiers: [.command, .shift])
        edit.addItem(.separator())
        command(edit, "カット", #selector(NSText.cut(_:)), "x")
        command(edit, "コピー", #selector(NSText.copy(_:)), "c")
        command(edit, "ペースト", #selector(NSText.paste(_:)), "v")
        command(edit, "すべてを選択", #selector(NSResponder.selectAll(_:)), "a")

        let view = menu("表示")
        let sidebar = action("サイドバーの表示を切り替え", #selector(toggleMainSidebar), key: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        view.addItem(sidebar)
        view.addItem(action("字幕を表示", #selector(showCaptions)))
        view.addItem(.separator())
        command(view, "フルスクリーンにする", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command, .control])

        let window = menu("ウインドウ")
        command(window, "しまう", #selector(NSWindow.performMiniaturize(_:)), "m")
        command(window, "拡大／縮小", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        command(window, "すべてを手前に移動", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window
        NSApp.mainMenu = bar
    }


    private func refreshInterfaceLanguage() {
        installApplicationMenu()
        mainWindow?.title = ui.t(ui.mainPage.title)
        captionsWindow?.title = ui.t("fathertongue · 字幕")
        settingsWindow?.title = ui.t(ui.settingsPane.title)
        setupWindow?.title = ui.t("初期設定")
        for item in settingsWindow?.toolbar?.items ?? [] {
            if let pane = SettingsPane(rawValue: item.itemIdentifier.rawValue) {
                configure(item, for: pane)
            }
        }
        updateStatusTooltip()
    }

    private func updateStatusTooltip() {
        let status = dictation.health.issue.map { ui.t($0.rawValue) } ?? ui.playbackStatus(dub, listening)
        statusItem?.button?.toolTip = "fathertongue · \(status)"
        statusItem?.button?.setAccessibilityLabel("fathertongue · \(status)")
    }

    @objc private func reopenFromCopy(_ notification: Notification) {
        switch notification.object as? String {
        case "--main": showMain()
        case "--text": showText()
        case "--settings": presentSettings(.text)
        case "show": _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: !openWindows.isEmpty)
        default: break
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window = openWindows.last(where: { !$0.isMiniaturized }) ?? openWindows.last {
            show(window)
        } else {
            showMain()
        }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Only a launch hint. URLs can never authorize an extension or carry text.
        if urls.contains(where: { $0.absoluteString == "fathertongue://services" || $0.absoluteString == "fathertongue://services/" }) {
            presentSettings(.services)
        }
        if urls.contains(where: { $0.absoluteString == "fathertongue://open" || $0.absoluteString == "fathertongue://open/" }) {
            ui.retryBridge()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dictation.stop()
        ui.stopBridge()
        for window in openWindows { saveFrame(of: window) }
        ui.preview.stop()
        ui.text.close()
        dub.close()
        listening.stop()
        UsageStatistics.shared.flush()
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: ui.t(title), action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let issue = dictation.health.issue {
            let warning = action(issue.rawValue, #selector(showDictationSettings))
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            warning.toolTip = ui.t("音声入力の設定…")
            menu.addItem(warning)
            menu.addItem(.separator())
        }
        menu.addItem(action("メインウインドウを開く", #selector(showMain), key: "1"))
        menu.addItem(.separator())
        let idle = !dub.active && !listening.running && !listening.preparing
        let control = dub.active ? "吹き替えを停止" : (idle ? "音声翻訳を開始" : "音声翻訳を停止")
        menu.addItem(action(control, #selector(toggleListening)))
        if !idle {
            menu.addItem(NSMenuItem(title: ui.playbackStatus(dub, listening), action: nil, keyEquivalent: ""))
        }
        menu.addItem(action("アプリ音声の翻訳を開く", #selector(showListening)))
        menu.addItem(action("視聴履歴", #selector(showVideos)))
        menu.addItem(action("ブックマーク", #selector(showBookmarks)))
        menu.addItem(action("字幕を表示", #selector(showCaptions)))
        let modelItem = NSMenuItem(title: ui.t("音声翻訳のモデル"), action: nil, keyEquivalent: "")
        let models = NSMenu(title: modelItem.title)
        models.autoenablesItems = false
        for engine in TranslationEngine.allCases where engine.runtimeInstalled {
            let entry = action(engine == .laya ? "内容に応じて自動選択" : engine.title, #selector(selectTranslationEngine(_:)))
            entry.representedObject = engine.rawValue
            entry.state = ui.translationEngine == engine ? .on : .off
            entry.isEnabled = idle
            models.addItem(entry)
        }
        models.addItem(.separator())
        models.addItem(action("音声翻訳の設定…", #selector(showAudioSettings)))
        modelItem.submenu = models
        menu.addItem(modelItem)
        menu.addItem(.separator())
        menu.addItem(action("テキスト翻訳を開く", #selector(showText), key: "t"))
        menu.addItem(dictation.menuItem(workspace: action("音声入力を試す", #selector(showDictation)),
                                        settings: action("音声入力の設定…", #selector(showDictationSettings)),
                                        historyItem: action("音声入力の履歴…", #selector(showDictationHistory))))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: ui.t("ブラウザ拡張") + " · " + ui.t(ui.bridgeStatus), action: nil, keyEquivalent: ""))
        menu.addItem(action("モデルカタログ…", #selector(showModelCatalog)))
        menu.addItem(action("利用統計", #selector(showStatistics)))
        menu.addItem(action("初期設定…", #selector(showSetup)))
        menu.addItem(action("設定…", #selector(showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(action("fathertongueを終了", #selector(quit), key: "q"))
    }

    private func observeStatus() {
        withObservationTracking {
            let symbol: String?
            if dictation.health.issue != nil {
                symbol = "exclamationmark.triangle"
            } else if listening.preparing || (dub.active && !dub.status.isPlaying) {
                symbol = "ellipsis.circle"
            } else if dub.active || listening.running {
                symbol = "waveform.circle.fill"
            } else if !listening.message.isEmpty {
                symbol = "exclamationmark.circle"
            } else {
                symbol = nil
            }
            let image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: "fathertongue") }
                ?? statusFace ?? NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "fathertongue")
            image?.accessibilityDescription = "fathertongue"
            image?.isTemplate = true
            statusItem?.button?.image = image
            updateStatusTooltip()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
    }

    @objc private func selectTranslationEngine(_ item: NSMenuItem) {
        guard let rawValue = item.representedObject as? String, let engine = TranslationEngine(rawValue: rawValue)
        else { return }
        ui.translationEngine = engine

    }

    @objc private func toggleListening() {
        if dub.active {
            dub.stop()
        } else if listening.running || listening.preparing {
            listening.stop()
        } else if !ui.start(listening) {
            showListening()
        }
    }

    @objc private func closeKeyWindow() {
        // A menu command can arrive before AppKit restores the key window.
        let target = NSApp.keyWindow ?? openWindows.last { $0.isVisible && !$0.isMiniaturized }
        guard let target, target.attachedSheet == nil else { return }
        target.performClose(nil)
    }

    @objc(translateSelection:userData:error:)
    func translateSelection(_ pasteboard: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pasteboard.string(forType: .string), text.contains(where: { !$0.isWhitespace }) else {
            error.pointee = ui.t("翻訳するテキストを選択してください。") as NSString
            return
        }
        // Return immediately to the sending app. Inference runs asynchronously.
        ui.text.receive(text)
        showText()
    }

    func windowDidBecomeMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let index = openWindows.firstIndex(of: window) else { return }
        openWindows.remove(at: index)
        openWindows.append(window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        saveFrame(of: window)
        openWindows.removeAll { $0 === window }
        if window === setupWindow { setupWindow = nil }
        if window === captionsWindow { ui.captionsVisible = false }
        if window === mainWindow {
            dictation.endTrialIfNeeded()
            mainWindow = nil
            ui.catalogOrigin = nil
            ui.text.close()
        }
        guard openWindows.isEmpty else { return }
        // Finish AppKit's close before demoting. A replacement window may already
        // have opened by the time the main queue runs this block.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.openWindows.isEmpty else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @objc private func showMain() { presentMain(ui.mainPage) }
    @objc private func showText() { presentMain(.text) }
    @objc private func toggleMainSidebar() {
        showMain()
        ui.toggleSidebar()
    }
    @objc private func showDictation() { presentMain(.dictation) }
    @objc private func showListening() { presentMain(.audio) }
    @objc private func showVideos() { presentMain(.videos) }
    @objc private func showBookmarks() { presentMain(.bookmarks) }

    private func presentMain(_ page: MainPage) {
        if ui.mainPage != page { ui.mainPage = page }
        if mainWindow == nil {
            let root = MainPanel(listening: listening, dub: dub, ui: ui, dictation: dictation,
                                 showCaptions: { [weak self] in
                guard let self else { return }
                if let window = self.captionsWindow, window.isVisible && !window.isMiniaturized {
                    window.close()
                } else { self.showCaptions() }
            })
            let window = makeWindow(ui.t(page.title), id: "main", root: root,
                                    size: NSSize(width: 1140, height: 700))
            window.contentMinSize = NSSize(width: 900, height: 510)
            window.toolbarStyle = .unified
            window.isRestorable = false
            mainWindow = window
        }
        show(mainWindow)
    }

    @objc private func showSetup() {
        if setupWindow == nil {
            let root = SetupPanel(ui: ui, dictation: dictation, listening: listening, dub: dub) { [weak self] page in
                self?.setupWindow?.close()
                if let page { self?.presentMain(page) }
            }
            let window = makeWindow(ui.t("初期設定"), id: "setup", root: root, size: NSSize(width: 566, height: 600))
            window.contentMinSize = NSSize(width: 488, height: 430)
            window.isRestorable = false
            setupWindow = window
        }
        show(setupWindow)
        UserDefaults.standard.set(true, forKey: "setupSeen")
    }

    @objc private func showSettings() { presentSettings() }

    @objc private func showDictationSettings() { dictation.page = .basic; presentSettings(.dictation) }
    @objc private func showDictationHistory() { presentMain(.history) }
    @objc private func showAudioSettings() { presentSettings(.playback) }
    @objc private func showModelCatalog() { ui.catalogOrigin = nil; presentMain(.models) }
    @objc private func showStatistics() { presentMain(.statistics) }

    private func presentSettings(_ pane: SettingsPane? = nil) {
        if let pane {
            ui.settingsPane = pane
        }
        if settingsWindow == nil {
            let root = SettingsPanel(listening: listening, dub: dub, ui: ui, dictation: dictation,
                                     onHeightChange: { [weak self] height in self?.resizeSettings(height) },
                                     onPaneChange: { [weak self] pane in
                                         self?.settingsWindow?.title = self?.ui.t(pane.title) ?? pane.title
                                         self?.settingsWindow?.toolbar?.selectedItemIdentifier = pane.identifier
                                     })
            let window = makeWindow(ui.t(ui.settingsPane.title), id: "settings", root: root,
                                    size: NSSize(width: 660, height: 342))
            window.styleMask = [.titled, .closable]
            window.contentMinSize = NSSize(width: 660, height: 125)
            let toolbar = NSToolbar(identifier: "fathertongue.settings")
            toolbar.delegate = self
            toolbar.allowsUserCustomization = false
            toolbar.displayMode = .iconAndLabel
            toolbar.allowsDisplayModeCustomization = false
            window.toolbarStyle = .preference
            window.toolbar = toolbar
            settingsWindow = window
        }
        guard let window = settingsWindow else { return }
        window.title = ui.t(ui.settingsPane.title)
        window.toolbar?.selectedItemIdentifier = ui.settingsPane.identifier
        show(window)
    }

    private func resizeSettings(_ contentHeight: CGFloat) {
        guard let window = settingsWindow, contentHeight.isFinite && contentHeight > 0 else { return }
        let height = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 660, height: ceil(contentHeight))).height
        guard abs(window.frame.height - height) > 1 else { return }
        var frame = window.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        if let screen = window.screen {
            frame.origin.y = max(screen.visibleFrame.minY, min(frame.origin.y, screen.visibleFrame.maxY - height))
        }
        window.setFrame(frame, display: true)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map(\.identifier)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = SettingsPane(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        configure(item, for: pane)
        item.target = self
        item.action = #selector(selectPane(_:))
        return item
    }

    private func configure(_ item: NSToolbarItem, for pane: SettingsPane) {
        let title = ui.t(pane.title)
        item.label = title
        item.paletteLabel = title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: title)
    }

    @objc private func selectPane(_ item: NSToolbarItem) {
        guard let pane = SettingsPane(rawValue: item.itemIdentifier.rawValue) else { return }
        presentSettings(pane)
    }

    @objc private func showCaptions() {
        if captionsWindow == nil {
            captionsWindow = makeWindow(ui.t("fathertongue · 字幕"), id: "captions", root: CaptionPanel(listening: listening, dub: dub, ui: ui),
                                        size: NSSize(width: 600, height: 360))
        }
        show(captionsWindow)
        ui.captionsVisible = true
    }

    private func makeWindow<V: View>(_ title: String, id: String, root: V, size: NSSize) -> NSWindow {
        let host = NSHostingController(rootView: root)
        if id == "main" { host.sizingOptions = [] }
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.identifier = NSUserInterfaceItemIdentifier(id)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        if id == "main" { window.styleMask.insert(.fullSizeContentView) }
        window.contentMinSize = NSSize(width: 420, height: 280)
        window.setContentSize(size)
        return window
    }

    private func saveFrame(of window: NSWindow) {
        guard let name = window.identifier?.rawValue, !window.styleMask.contains(.fullScreen) else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "windowFrame." + name)
    }

    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.isVisible,
              !window.isMiniaturized, openWindows.contains(window) else { return }
        saveFrame(of: window)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if let window = notification.object as? NSWindow { saveFrame(of: window) }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow { saveFrame(of: window) }
    }

    private func restoreFrame(of window: NSWindow) {
        // Restore after configuring the toolbar and minimum size. Keep the saved
        // height until resizeSettings measures the pane, even near the screen edge.
        guard let name = window.identifier?.rawValue else { return }
        var frame: NSRect
        if let saved = UserDefaults.standard.string(forKey: "windowFrame." + name),
           !NSRectFromString(saved).isEmpty {
            frame = NSRectFromString(saved)
        } else if window.setFrameUsingName(name, force: true) {
            // Import the previous release's AppKit frame on first use.
            frame = window.frame
        } else {
            window.center()
            return
        }
        let screens = NSScreen.screens.filter { $0.frame.intersects(frame) }
        func overlap(_ screen: NSScreen) -> CGFloat {
            let rect = screen.frame.intersection(frame)
            return rect.width * rect.height
        }
        let destination = screens.max { overlap($0) < overlap($1) } ?? NSScreen.main
        if let bounds = destination?.visibleFrame {
            frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
            frame.origin.y = min(bounds.maxY - frame.height, max(bounds.minY, frame.minY))
        }
        if frame != window.frame { window.setFrame(frame, display: false) }
    }

    private func show(_ window: NSWindow?) {
        guard let window else { return }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if !openWindows.contains(window) {
            restoreFrame(of: window)
            openWindows.append(window)
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

enum SettingsPane: String, CaseIterable {
    case dictation, text, playback, youtube, services, general

    var identifier: NSToolbarItem.Identifier { NSToolbarItem.Identifier(rawValue) }
    var title: String {
        switch self {
        case .text: "テキスト翻訳"
        case .dictation: "音声入力"
        case .services: "外部サービス"
        case .general: "一般"
        case .playback: "アプリ音声"
        case .youtube: "字幕の吹き替え"
        }
    }
    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .dictation: "mic"
        case .services: "cloud"
        case .general: "gearshape"
        case .playback: "speaker.wave.2"
        case .youtube: "play.rectangle"
        }
    }
}

enum InterfaceLanguage: Hashable, Identifiable {
    case system, language(SpeechLanguage)

    static let choices: [Self] = [.system] + SpeechLanguage.allCases.map(Self.language)

    init?(rawValue: String) {
        if rawValue == "system" {
            self = .system
        } else if let language = SpeechLanguage(rawValue: rawValue == "zh-Hans" ? "zh" : rawValue) {
            self = .language(language)
        } else {
            return nil
        }
    }

    var id: Self { self }

    var rawValue: String {
        switch self {
        case .system: "system"
        case .language(.zh): "zh-Hans"
        case .language(let language): language.rawValue
        }
    }

    var name: String {
        switch self {
        case .system: "システム設定に従う"
        case .language(.zh): "简体中文"
        case .language(let language): language.title
        }
    }

    private var resolved: Self {
        if self != .system { return self }
        return .language(Locale.preferredLanguages.lazy.compactMap(SpeechLanguage.matching).first ?? .en)
    }

    var locale: Locale { Locale(identifier: resolved.rawValue) }
    var direction: LayoutDirection { resolved == .language(.ar) ? .rightToLeft : .leftToRight }

    private static let strings: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "InterfaceStrings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let strings = try? JSONDecoder().decode([String: [String: String]].self, from: data) else { return [:] }
        return strings
    }()

    func text(_ source: String, _ values: [String: String] = [:]) -> String {
        let language = resolved.rawValue
        let localized = Self.strings[source]
        // Keep source keys stable for statuses and errors from the audio pipeline.
        let template = localized?[language] ?? (language == "ja" ? source : localized?["en"] ?? source)
        return values.reduce(template) { text, value in
            // Preserve the order of model names, shortcuts and numbers in RTL sentences.
            let argument = language == "ar" ? "\u{2068}\(value.value)\u{2069}" : value.value
            return text.replacingOccurrences(of: "{\(value.key)}", with: argument)
        }
    }
}

enum TranslationInput {
    case appAudio, youtube

    var title: String {
        switch self {
        case .appAudio: "アプリの再生音"
        case .youtube: "YouTube · X · SRT / WebVTT"
        }
    }

    var explanation: String {
        switch self {
        case .appAudio:
            "選んだ音声認識モデルで、アプリの再生音を文字に起こします。"
        case .youtube:
            "YouTubeやXでは、字幕をオンにして拡張機能から開始します。手元の動画には字幕ファイルを選びます。"
        }
    }
}

enum ModelItem: Hashable {
    case haas
    case writing(WritingModel)
    case recognition(RecognitionModel, source: SpeechLanguage? = nil)
    case translation(TranslationEngine, pair: LanguagePair? = nil)
    case speech(SpeechVoiceEngine)
    case variant(HubModel)

    var custom: HubModel? {
        switch self {
        case .variant(let m), .recognition(.hub(let m), _), .translation(.hub(let m), _): m
        default: nil
        }
    }
    var variantKind: HubModel.Kind? {
        switch self {
        case .variant(let m): m.kind
        case .speech(.supertonic): .voice
        case .translation(.laya, _): .classification
        default: nil
        }
    }

    var title: String {
        switch self {
        case .variant(let m): m.title
        case .writing(let model): model.title
        case .haas: JapaneseDictation.name
        case .recognition(let model, _): model.title
        case .translation(let model, _): model == .laya ? "Laya Multilingual" : model.title
        case .speech(let model): model == .supertonic ? "Supertonic 3" : model.title
        }
    }

    @MainActor var managedDownload: URL? {
        switch self {
        case .variant(let m): m.managedDownload
        case .writing(let model): model.managedDownload
        case .haas: JapaneseDictation.installed ? JapaneseDictation.directory : nil
        case .recognition(let model, _): model.managedDownload
        case .translation(let model, _): model.managedDownload
        case .speech(let model): model.managedDownload
        }
    }
}

enum CatalogSection: String, CaseIterable {
    case recognition = "音声認識", writing = "文章整形", translation = "翻訳", voice = "読み上げ", classification = "文章分類"

    var hint: String {
        switch self {
        case .recognition: "ggerganov/whisper.cpp の ggml-…bin ファイルのURL"
        case .writing, .translation: "mlx-community の4ビットチャットモデル（単一ファイル）のURL"
        case .voice: "Supertonic 3 互換のONNXモデルのURL。読み上げの全用途で共通です。"
        case .classification: "Laya MLX または mlx-community の4ビットチャットモデルのURL。自動選択の全用途で共通です。"
        }
    }

}

enum AssetStatus: String {
    case checking = "確認中…"
    case ready = "利用可能"
    case missing = "ダウンロードが必要"
    case unsupported = "この言語には未対応"
}

@MainActor
final class PanelSettings: ObservableObject {
    // The bundled server owns the HTTP API. Its control pipe is private to this process.
    let services = ExternalServices.shared
    @Published private(set) var bridgeStatus = "起動中…"
    @Published private(set) var bridgeError: String?
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var loginError: String?
    private var server: Process?
    private var input: FileHandle?
    private var stopping = false
    private var retries = 0

    func refreshLogin() { loginStatus = SMAppService.mainApp.status }

    func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginError = "ログイン時の起動設定を変更できませんでした。システム設定の「ログイン項目と機能拡張」を確認してください。" }
        refreshLogin()
    }

    func stopBridge() {
        stopping = true
        services.disconnect()
        // EOF also shuts the helper down if the app crashes.
        try? input?.close()
        input = nil
    }

    func startBridge() {
        guard !stopping, server == nil, let resources = Bundle.main.resourceURL,
              let executables = Bundle.main.executableURL?.deletingLastPathComponent() else { return }
        let process = Process()
        let commands = Pipe(), events = Pipe()
        process.executableURL = executables.appendingPathComponent("fathertongue-server")
        process.arguments = [resources.appendingPathComponent("Browser/index.mjs").path, "--mac-app"]
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(),
                               "TMPDIR": NSTemporaryDirectory(),
                               "FATHERTONGUE_LAYA_WORKER": resources.appendingPathComponent("laya-worker.py").path]
        process.standardInput = commands
        process.standardOutput = events
        process.standardError = FileHandle.nullDevice
        bridgeError = nil
        bridgeStatus = "起動中…"
        do { try process.run() }
        catch { bridgeStatus = "起動できませんでした"; return }
        server = process
        input = commands.fileHandleForWriting
        Task { [weak self] in
            let stream = events.fileHandleForReading
            do {
                for try await line in stream.bytes.lines {
                    guard let self, self.server === process, !self.stopping else { return }
                    if line == "READY" {
                        self.bridgeStatus = "利用可能"
                        if let input = self.input { self.services.connect(input) }
                    } else if line == "CHATGPT_STATE_UNREADABLE" || line == "CHATGPT_STATE_UNWRITABLE" {
                        self.bridgeError = ExternalServices.description(line)
                    } else if line.hasPrefix("PLAN ") {
                        self.services.receive(String(line.dropFirst(5)))
                    } else if line == "PAGE_TRANSLATED" {
                        UsageStatistics.shared.page()
                    } else if line.hasPrefix("PAIR ") {
                        self.approveBrowser(line)
                    }
                }
            } catch { if process.isRunning { process.terminate() } }
            guard let self, self.server === process, !self.stopping else { return }
            self.services.disconnect()
            self.server = nil
            self.input = nil
            self.bridgeStatus = "起動できませんでした"
            // Allow a previous instance time to finish cancelling and release its lock.
            if self.retries < 3 {
                self.retries += 1
                try? await Task.sleep(for: .seconds(2))
                self.startBridge()
            }
        }
    }

    func retryBridge() { retries = 0; startBridge() }

    private func approveBrowser(_ line: String) {
        let args = line.split(separator: " ").map(String.init)
        guard args.count == 4, UUID(uuidString: args[1]) != nil else { return }
        let alert = NSAlert()
        alert.messageText = t("ブラウザ拡張の接続を許可しますか？")
        alert.informativeText = t("拡張に同じコードが表示されている場合だけ許可してください。") + "\n\n" + args[3] + "\n\nID  " + args[2]
        alert.addButton(withTitle: t("キャンセル"))
        alert.addButton(withTitle: t("許可"))
        NSApp.activate()
        let deadline = Date().addingTimeInterval(54)
        let timeout = Timer(timeInterval: 54, repeats: false) { _ in
            MainActor.assumeIsolated { if NSApp.modalWindow === alert.window { NSApp.abortModal() } }
        }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        let allowed = alert.runModal() == .alertSecondButtonReturn && Date() < deadline
        timeout.invalidate()
        try? input?.write(contentsOf: Data((args[1] + (allowed ? " yes\n" : " no\n")).utf8))
    }


    var languageDidChange: (() -> Void)?
    @Published var interfaceLanguage = InterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: "interfaceLanguage") ?? "") ?? .system {
        didSet {
            UserDefaults.standard.set(interfaceLanguage.rawValue, forKey: "interfaceLanguage")
            languageDidChange?()
        }
    }

    func playbackStatus(_ dub: YouTubeDub, _ listening: ListeningController) -> String {
        guard dub.active else { return t(listening.status) }
        let service = dub.liveService == "youtube" ? "YouTube" : dub.liveService == "x" ? "X" : t("動画ファイル")
        switch dub.status {
        case .idle: return t("{service}吹き替え：待機中", ["service": service])
        case .unavailable: return t("{service}吹き替え：接続を開始できませんでした", ["service": service])
        case .connecting: return t("{service}吹き替え：接続中", ["service": service])
        case .preparing: return t("{service}吹き替え：音声を準備中", ["service": service])
        case .playing(let voice):
            return t("{service}吹き替え：{voice}で再生中", ["service": service, "voice": t(voice)])
        }
    }

    func t(_ source: String, _ values: [String: String] = [:]) -> String {
        if source.hasSuffix("）。"), let separator = source.range(of: " に失敗しました（") {
            let operation = interfaceLanguage.text(String(source[..<separator.lowerBound]))
            let code = String(source[separator.upperBound...].dropLast(2))
            return interfaceLanguage.text("{operation} に失敗しました（{code}）。", ["operation": operation, "code": code])
        }
        return interfaceLanguage.text(source, values)
    }

    @Published var nativeOverride = UserDefaults.standard.string(forKey: "nativeLanguage").flatMap(SpeechLanguage.init(rawValue:)) {
        didSet {
            UserDefaults.standard.set(nativeOverride?.rawValue, forKey: "nativeLanguage")
            text.defaultTarget = nativeLanguage
            nativeDidChange?()
            preview.stop()
            reloadVoices()
        }
    }
    func toggleSidebar() {
        withAnimation { visibility = visibility == .detailOnly ? .all : .detailOnly }
    }
    var nativeDidChange: (() -> Void)?
    var nativeLanguage: SpeechLanguage { nativeOverride ?? .systemDefault }
    @Published var frequent = SpeechLanguage.frequent {
        didSet { UserDefaults.standard.set(frequent.map(\.rawValue), forKey: "frequentLanguages") }
    }

    var languages: [SpeechLanguage] {
        SpeechLanguage.ordered(native: nativeLanguage, favorites: frequent, locale: interfaceLanguage.locale)
    }

    func permissionRow(_ title: String, allowed: Bool, action: @escaping () -> Void) -> some View {
        LabeledContent(t(title)) {
            HStack(spacing: 10) {
                Label(t(allowed ? "許可済み" : "未許可"), systemImage: allowed ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(allowed ? Color.secondary : .orange)
                if !allowed { Button(t("権限を設定…"), action: action).accessibilityLabel(t(title) + " · " + t("権限を設定…")) }
            }
        }
    }

    var nativePicker: some View {
        Picker(t("母国語"), selection: Binding(get: { self.nativeOverride }, set: { self.nativeOverride = $0 })) {
            Text(t("Macの優先言語（{language}）", ["language": languageName(.systemDefault)]))
                .tag(nil as SpeechLanguage?)
            Divider()
            ForEach(languages) { Text(self.languageName($0)).tag($0 as SpeechLanguage?) }
        }
    }

    func targetPicker(_ title: String, selection: Binding<SpeechLanguage?>) -> some View {
        Picker(t(title), selection: selection) {
            Text(t("母国語（{language}）", ["language": languageName(nativeLanguage)])).tag(nil as SpeechLanguage?)
            Divider()
            ForEach(languages) { Text(self.languageName($0)).tag($0 as SpeechLanguage?) }
        }
    }

    func languageName(_ language: SpeechLanguage) -> String {
        interfaceLanguage.locale.localizedString(forLanguageCode: language.rawValue) ?? language.title
    }

    func number(_ value: Double, places: Int) -> String {
        value.formatted(.number.precision(.fractionLength(places)).locale(interfaceLanguage.locale))
    }

    @Published var applications: [CaptureTarget] = []
    @Published var outputs: [AudioOutput] = []
    @Published var voices: [VoiceChoice] = []
    @Published var selectedApp: pid_t?
    @Published var selectedOutput: AudioDeviceID?
    @Published var selectedVoice: String?
    @Published private var preferredListeningVoice = SpeechVoiceEngine(rawValue: UserDefaults.standard.string(forKey: "listeningVoice") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(preferredListeningVoice.rawValue, forKey: "listeningVoice") }
    }
    var listeningVoice: SpeechVoiceEngine {
        get { preferredListeningVoice.available(for: pair.target) }
        set { preferredListeningVoice = newValue }
    }
    @Published private var listeningSupertonicVoices = UserDefaults.standard.dictionary(forKey: "listeningSupertonicVoices") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(listeningSupertonicVoices, forKey: "listeningSupertonicVoices") }
    }
    var listeningSupertonicVoice: SupertonicVoice {
        get { listeningSupertonicVoices[pair.target.rawValue].flatMap(SupertonicVoice.init(rawValue:)) ?? .defaultVoice }
        set { listeningSupertonicVoices[pair.target.rawValue] = newValue.rawValue }
    }
    @Published private var preferredYouTubeVoice: YouTubeVoiceEngine = {
        let stored = UserDefaults.standard.string(forKey: "youtubeVoice") ?? ""
        if stored == "zonos" || stored == "eleven" {
            let target = SpeechLanguage(rawValue: UserDefaults.standard.string(forKey: "youtubeTarget") ?? "") ?? .nativeLanguage
            return SupertonicVoice.supports(target) ? .supertonic : .system
        }
        return YouTubeVoiceEngine(rawValue: stored) ?? .system
    }() {
        didSet { UserDefaults.standard.set(preferredYouTubeVoice.rawValue, forKey: "youtubeVoice") }
    }
    var youtubeVoice: YouTubeVoiceEngine {
        get { preferredYouTubeVoice.available(for: youtubeTargetLanguage) }
        set { preferredYouTubeVoice = newValue }
    }
    @Published var youtubeSource = SpeechLanguage(rawValue: UserDefaults.standard.string(forKey: "youtubeSource") ?? "") {
        didSet { UserDefaults.standard.set(youtubeSource?.rawValue, forKey: "youtubeSource") }
    }
    @Published var youtubeTarget = SpeechLanguage(rawValue: UserDefaults.standard.string(forKey: "youtubeTarget") ?? "") {
        didSet { UserDefaults.standard.set(youtubeTarget?.rawValue, forKey: "youtubeTarget") }
    }
    @Published private var youtubeSystemVoices = UserDefaults.standard.dictionary(forKey: "youtubeSystemVoices") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(youtubeSystemVoices, forKey: "youtubeSystemVoices") }
    }
    var youtubeTargetLanguage: SpeechLanguage { youtubeTarget ?? nativeLanguage }
    var youtubeSystemVoice: String? {
        get { youtubeSystemVoices[youtubeTargetLanguage.rawValue] }
        set { youtubeSystemVoices[youtubeTargetLanguage.rawValue] = newValue }
    }
    var youtubeLanguageVoices: [VoiceChoice] {
        SpeechPCM.voices(for: .init(source: youtubeTargetLanguage.alternative(), target: youtubeTargetLanguage))
            .map { VoiceChoice(id: $0.identifier, name: "\($0.name) · \($0.language)") }
    }
    @Published private var youtubeSupertonicVoices = UserDefaults.standard.dictionary(forKey: "youtubeSupertonicVoices") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(youtubeSupertonicVoices, forKey: "youtubeSupertonicVoices") }
    }
    var youtubeSupertonicVoice: SupertonicVoice {
        get { youtubeSupertonicVoices[youtubeTargetLanguage.rawValue].flatMap(SupertonicVoice.init(rawValue:)) ?? .defaultVoice }
        set { youtubeSupertonicVoices[youtubeTargetLanguage.rawValue] = newValue.rawValue }
    }
    @Published private var audioSource = UserDefaults.standard.string(forKey: "audioSource").flatMap(SpeechLanguage.init(rawValue:)) {
        didSet { UserDefaults.standard.set(audioSource?.rawValue, forKey: "audioSource") }
    }
    @Published private var audioTarget = UserDefaults.standard.string(forKey: "audioTarget").flatMap(SpeechLanguage.init(rawValue:)) {
        didSet { UserDefaults.standard.set(audioTarget?.rawValue, forKey: "audioTarget") }
    }
    var pair: LanguagePair {
        let target = audioTarget ?? nativeLanguage
        let source = audioSource.flatMap { $0 != target ? $0 : nil } ?? target.alternative(preferred: frequent)
        return .init(source: source, target: target)
    }
    var audioSourcePicker: some View {
        Picker(t("翻訳元"), selection: Binding(get: { self.pair.source }, set: { next in
            if next == self.pair.target { self.audioTarget = self.pair.source }
            self.audioSource = next
        })) {
            ForEach(languages) { Text(self.languageName($0)).tag($0) }
        }
    }
    var audioTargetPicker: some View {
        targetPicker("翻訳先", selection: Binding(get: { self.audioTarget }, set: { next in
            let previous = self.pair
            if (next ?? self.nativeLanguage) == previous.source { self.audioSource = previous.target }
            self.audioTarget = next
        }))
    }
    @ViewBuilder var audioLanguages: some View {
        audioSourcePicker
        audioTargetPicker
    }
    @Published var settingsPane = SettingsPane(rawValue: UserDefaults.standard.string(forKey: "settingsPane") ?? "") ?? .general {
        didSet { UserDefaults.standard.set(settingsPane.rawValue, forKey: "settingsPane") }
    }
    let preview = TextSpeechPlayer()
    @Published var translationEngine = TranslationEngine(rawValue: UserDefaults.standard.string(forKey: "translationEngine") ?? "") ?? .apple {
        didSet { TranslationScope.audio.save(translationEngine) }
    }
    @Published var youtubeLinked = TranslationScope.youtubeLinked() {
        didSet {
            TranslationScope.linkYouTube(youtubeLinked)
            if !youtubeLinked { customYouTube = TranslationScope.youtube.engine() }
        }
    }
    @Published var customYouTube = TranslationScope.youtube.engine() {
        didSet { TranslationScope.youtube.save(customYouTube) }
    }
    var youtubeEngine: TranslationEngine { youtubeLinked ? translationEngine : customYouTube }
    func engine(_ scope: TranslationScope) -> TranslationEngine {
        switch scope {
        case .text: text.engine
        case .audio: translationEngine
        case .youtube: youtubeEngine
        }
    }
    func automatic(for scope: TranslationScope) -> Binding<Bool> {
        Binding(get: { self.engine(scope) == .laya },
                set: { self.choose($0 ? .laya : scope.fixed(), for: scope) })
    }
    func selection(for scope: TranslationScope, tier: TranslationTier?, available: Set<TranslationEngine>) -> Binding<TranslationEngine> {
        Binding(get: {
            guard let tier else { return self.engine(scope) }
            _ = self.catalogRevision
            return scope.assigned(tier) ?? scope.model(tier, available: available) ?? .apple
        }, set: { choice in
            guard choice != .laya && available.contains(choice) else { return }
            if let tier { self.assign(choice, to: tier, for: scope) }
            else { self.choose(choice, for: scope) }
        })
    }
    func choose(_ model: TranslationEngine, for scope: TranslationScope) {
        switch scope {
        case .text: text.engine = model
        case .audio: translationEngine = model
        case .youtube: customYouTube = model
        }
    }
    func assign(_ model: TranslationEngine, to tier: TranslationTier, for scope: TranslationScope) {
        scope.assign(model, to: tier)
        catalogRevision += 1
        if scope == .text { text.updateDefaults() }
    }
    @Published var appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appAppearance") ?? "") ?? .system {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "appAppearance")
            appearance.apply()
        }
    }
    @Published var captionsVisible = false
    // Both the main window and Settings edit the same mix, even if one is closed.
    private weak var audioSession: ListeningController?
    private weak var videoSession: YouTubeDub?
    func configureMix(listening: ListeningController, dub: YouTubeDub) {
        audioSession = listening
        videoSession = dub
        dub.setOriginalVolume(youtubeMix)
        syncPlayback()
    }
    private func syncPlayback() {
        if let audioSession { applyPlayback(to: audioSession) }
        videoSession?.setTranslatedVolume(Float(volume))
    }
    @Published var mute = UserDefaults.standard.bool(forKey: "muteListeningOriginal") {
        didSet {
            UserDefaults.standard.set(mute, forKey: "muteListeningOriginal")
            audioSession?.setOriginalVolume(listeningMix)
        }
    }
    @Published var originalVolume = UserDefaults.standard.object(forKey: "listeningOriginalVolume") as? Double ?? 0.2 {
        didSet {
            UserDefaults.standard.set(originalVolume, forKey: "listeningOriginalVolume")
            audioSession?.setOriginalVolume(listeningMix)
        }
    }
    @Published var youtubeMute = UserDefaults.standard.object(forKey: "muteYouTubeOriginal") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(youtubeMute, forKey: "muteYouTubeOriginal")
            videoSession?.setOriginalVolume(youtubeMix)
        }
    }
    @Published var youtubeOriginalVolume = UserDefaults.standard.object(forKey: "youtubeOriginalVolume") as? Double ?? 0.2 {
        didSet {
            UserDefaults.standard.set(youtubeOriginalVolume, forKey: "youtubeOriginalVolume")
            videoSession?.setOriginalVolume(youtubeMix)
        }
    }
    var listeningMix: Float { mute ? 0 : Float(originalVolume) }
    var youtubeMix: Double { youtubeMute ? 0 : youtubeOriginalVolume }
    @Published var subtitlesOnly = false
    @Published var automaticRate = true { didSet { syncPlayback() } }
    @Published var rate = 1.0 { didSet { syncPlayback() } }
    @Published var volume = UserDefaults.standard.object(forKey: "translatedVoiceVolume") as? Double ?? 0.8 {
        didSet {
            UserDefaults.standard.set(volume, forKey: "translatedVoiceVolume")
            syncPlayback()
        }
    }
    @Published var downloadingModel: ModelItem?
    var downloading: Bool { downloadingModel != nil }
    let text = TextTranslator()
    var navigate: ((MainPage) -> Void)?
    var openSettings: ((SettingsPane) -> Void)?
    var openSetup: (() -> Void)?
    @Published var visibility: NavigationSplitViewVisibility = UserDefaults.standard.bool(forKey: "mainSidebarHidden") ? .detailOnly : .all {
        didSet { UserDefaults.standard.set(visibility == .detailOnly, forKey: "mainSidebarHidden") }
    }
    @Published var mainPage = MainPage(rawValue: UserDefaults.standard.string(forKey: "mainPage") ?? "") ?? .text {
        didSet { UserDefaults.standard.set(mainPage.rawValue, forKey: "mainPage") }
    }
    @Published var catalogOrigin: SettingsPane?
    @Published var catalogSection: CatalogSection = .translation
    @Published var modelReview: ModelReview?
    @Published var modelToRemove: ModelItem?
    @Published var sharedToRemove: WritingModel?
    @Published var hubURL = ""
    @Published var showSuggestions = false
    @Published var enteringURL = false
    @Published var registrationFocus: ModelItem?
    @Published var resolvingURL = false
    @Published var catalogRevision = 0
    @Published var recognitionStatus: [RecognitionModel: ModelAvailability] = [:]
    @Published var translationStatus: [TranslationEngine: ModelAvailability] = [:]
    @Published private var savedRecognitionModel = RecognitionModel(rawValue: UserDefaults.standard.string(forKey: "recognitionModel") ?? "") ?? .apple {
        didSet { UserDefaults.standard.set(savedRecognitionModel.rawValue, forKey: "recognitionModel") }
    }
    var recognitionModel: RecognitionModel {
        get { savedRecognitionModel.supports(pair.source) ? savedRecognitionModel : .apple }
        set { savedRecognitionModel = newValue }
    }
    @Published var youtubeStatus: AssetStatus = .checking
    @Published var inputHelp: TranslationInput?
    @Published var downloadNote = "" {
        didSet { registration = nil }
    }
    private var registration: (name: String, section: String)?
    var catalogMessage: String {
        guard let registration else { return downloadNote }
        return [registration.name, t(registration.section), t("登録済み")].joined(separator: " · ")
    }

    func didRegister(_ name: String, in section: String) {
        downloadNote = ""
        registration = (name, section)
    }
    @Published var preparation: TranslationSession.Configuration?
    @discardableResult
    func start(_ listening: ListeningController) -> Bool {
        guard pair.source != pair.target, let choice = applications.first(where: { $0.pid == selectedApp }) else { return false }
        preview.stop()
        applyPlayback(to: listening)
        listening.start(target: choice, pair: pair, device: selectedOutput, muteOriginal: mute,
                        subtitlesOnly: subtitlesOnly, voice: selectedVoice,
                        supertonicVoice: listeningVoice == .supertonic ? listeningSupertonicVoice : nil,
                        originalMix: listeningMix, translationEngine: translationEngine, recognitionModel: recognitionModel)
        return true
    }

    func reloadAudioDevices() {
        applications = AudioInventory.applications()
        outputs = (try? AudioInventory.outputs()) ?? []
        if !applications.contains(where: { $0.pid == selectedApp }) { selectedApp = nil }
        if !outputs.contains(where: { $0.id == selectedOutput }) { selectedOutput = nil }
        reloadVoices()
    }

    func reloadVoices() {
        voices = SpeechPCM.voices(for: pair).map { VoiceChoice(id: $0.identifier, name: "\($0.name) · \($0.language)") }
        if !voices.contains(where: { $0.id == selectedVoice }) { selectedVoice = nil }
    }

    func applyPlayback(to listening: ListeningController) {
        listening.configurePlayback(rate: Float(rate), volume: Float(volume), automatic: automaticRate)
    }
}

enum MainPage: String, Identifiable, CaseIterable {
    case text, audio, videos, bookmarks, dictation, history, dictionary, snippets, models, statistics
    var id: Self { self }

    var title: String {
        switch self {
        case .text: "テキスト翻訳"
        case .audio: "音声翻訳"
        case .videos: "視聴履歴"
        case .bookmarks: "ブックマーク"
        case .dictation: "音声入力"
        case .history: "音声入力の履歴"
        case .dictionary: "辞書"
        case .snippets: "スニペット"
        case .models: "モデルカタログ"
        case .statistics: "利用統計"
        }
    }

    var symbol: String {
        switch self {
        case .text: "translate"
        case .audio: "waveform"
        case .videos: "clock.arrow.circlepath"
        case .bookmarks: "star"
        case .dictation: "mic"
        case .history: "clock"
        case .dictionary: "book.closed"
        case .snippets: "text.alignleft"
        case .models: "square.grid.2x2"
        case .statistics: "chart.bar"
        }
    }
}

private struct MainPanel: View {
    let listening: ListeningController
    let dub: YouTubeDub
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    let showCaptions: () -> Void
    @WorkspaceState private var trial = DictationTrial()
    @WorkspaceState private var helpShown = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationSplitView(columnVisibility: $ui.visibility) {
            List(selection: Binding<MainPage?>(get: { ui.mainPage }, set: { page in
                if let page { ui.mainPage = page }
            })) {
                Section(ui.t("翻訳")) { row(.text); row(.audio); row(.videos); row(.bookmarks) }
                Section(ui.t("入力")) { row(.dictation); row(.history); row(.dictionary); row(.snippets) }
                Section(ui.t("ツール")) { row(.models); row(.statistics) }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 214, max: 290)
            .safeAreaInset(edge: .bottom, alignment: .leading) {
                HStack {
                    Button(ui.t("設定…"), systemImage: "gearshape") { ui.openSettings?(.general) }
                    Spacer()
                    let next: AppAppearance = scheme == .dark ? .light : .dark
                    Button(ui.t(next.rawValue), systemImage: scheme == .dark ? "sun.max" : "moon") {
                        ui.appearance = next
                    }
                    .labelStyle(.iconOnly)
                    .help(ui.t(next.rawValue))
                    .accessibilityIdentifier("main.appearance")
                    .contextMenu {
                        Picker(ui.t("外観"), selection: $ui.appearance) {
                            ForEach(AppAppearance.allCases, id: \.self) { Text(ui.t($0.rawValue)).tag($0) }
                        }
                    }
                }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 14)
            }
        } detail: {
            detail
                .navigationTitle(ui.t(ui.mainPage.title))
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button(ui.t("サイドバーの表示を切り替え"), systemImage: "sidebar.leading") {
                            ui.toggleSidebar()
                        }.help(ui.t("サイドバーの表示を切り替え"))
                    }
                    if ui.mainPage == .audio {
                        ToolbarItem {
                            Button(ui.t("音声翻訳の設定…"), systemImage: "slider.horizontal.3") {
                                ui.openSettings?(dub.active ? .youtube : .playback)
                            }.help(ui.t("音声翻訳の設定…"))
                        }
                    }
                    ToolbarItem {
                        Button(ui.t("ヘルプ"), systemImage: "questionmark.circle") { helpShown.toggle() }
                            .help(ui.t("ヘルプ")).accessibilityIdentifier("main.help")
                            .popover(isPresented: $helpShown) {
                                WorkspaceHelp(ui: ui, dictation: dictation) { helpShown = false }
                            }
                    }
                }
        }
        .onChange(of: ui.mainPage) { old, _ in
            helpShown = false
            if old == .models { ui.catalogOrigin = nil }
        }
        .environment(\.locale, ui.interfaceLanguage.locale)
        .environment(\.layoutDirection, ui.interfaceLanguage.direction)
    }

    private func row(_ page: MainPage) -> some View {
        HStack {
            Label(ui.t(page.title), systemImage: page.symbol)
            if (page == .audio && (listening.preparing || listening.running || dub.active))
                || (page == .dictation && dictation.busy) {
                Spacer()
                Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                    .accessibilityLabel(ui.t(page == .audio ? "翻訳中" : "入力中"))
            }
        }.frame(minHeight: 25)
        .tag(page)
        .accessibilityIdentifier("main." + page.rawValue)
    }

    @ViewBuilder private var detail: some View {
        switch ui.mainPage {
        case .text:
            TextTranslationPanel(ui: ui, model: ui.text) { ui.openSettings?(.text) }
        case .audio:
            ListeningPanel(listening: listening, dub: dub, ui: ui, showCaptions: showCaptions)
        case .dictation:
            DictationWorkspace(ui: ui, controller: dictation, trial: trial)
        case .videos, .bookmarks:
            VideoNotesPanel(ui: ui, notes: dub.notes, bookmarksOnly: ui.mainPage == .bookmarks)
                .id(ui.mainPage)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        case .history:
            DictationTools(ui: ui, controller: dictation) { _ in }.history
                .padding(20)
                // Don't let the wrapped hint set the minimum height of both split-view columns.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        case .dictionary, .snippets:
            LibraryPanel(ui: ui, controller: dictation, snippets: ui.mainPage == .snippets)
                .id(ui.mainPage).padding(20)
                // Keep the split view's minimum independent of localized labels and list contents.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        case .models:
            SettingsPanel(listening: listening, dub: dub, ui: ui, dictation: dictation, catalogOnly: true)
        case .statistics:
            UsagePanel(ui: ui, dictation: dictation, dub: dub, usage: .shared)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    let manageTitle: String
    var manage: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let manage {
                    Button(manageTitle, action: manage).buttonStyle(.link)
                        .accessibilityLabel(title + " · " + manageTitle)
                }
            }.padding(.horizontal, 3)
            GroupBox {
                Form { content() }.formStyle(.columns)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
        }
    }

}

private struct SettingsPanel: View {
    let listening: ListeningController
    let dub: YouTubeDub
    @ObservedObject var ui: PanelSettings
    @ObservedObject var dictation: DictationController
    var catalogOnly = false
    var onHeightChange: (CGFloat) -> Void = { _ in }
    var onPaneChange: (SettingsPane) -> Void = { _ in }
    private var catalogPair: LanguagePair {
        switch ui.catalogOrigin ?? ui.settingsPane {
        case .text: ui.text.pair
        case .dictation: dictation.options.standard.pair(from: dictation.language)
        case .youtube: youtubePair ?? LanguagePair(source: ui.youtubeTargetLanguage.alternative(),
                                                   target: ui.youtubeTargetLanguage)
        default: ui.pair
        }
    }



    private var inUse: Bool { listening.running || listening.preparing || dub.active }
    private var youtubePair: LanguagePair? {
        (ui.youtubeSource ?? dub.detectedSource).map { .init(source: $0, target: ui.youtubeTargetLanguage) }
    }

    var body: some View {
        let settings = ui
        let limit = max(400, (NSScreen.main?.visibleFrame.height ?? 850) - 110)
        Group {
            if catalogOnly {
                catalog.padding(20)
            } else {
                ViewThatFits(in: .vertical) {
                    contents.fixedSize(horizontal: false, vertical: true)
                    ScrollView { contents }.frame(height: limit)
                }
                .frame(width: 660)
                .frame(maxHeight: limit, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
            }
        }
        .onAppear { ui.reloadAudioDevices() }
        .onDisappear { ui.preview.stop() }
        .environment(\.layoutDirection, ui.interfaceLanguage.direction)
        .environment(\.locale, ui.interfaceLanguage.locale)
        .onChange(of: ui.settingsPane) { _, pane in
            guard !catalogOnly else { return }
            onPaneChange(pane)
            ui.preview.stop()
            ui.inputHelp = nil
        }
        .onChange(of: ui.pair.target) { _, _ in ui.reloadVoices() }
        .onChange(of: ui.frequent) { _, _ in dictation.refreshPriorities() }
        .onChange(of: dub.active) { _, active in if active { ui.preview.stop() } }
        .task(id: [ui.pair.title, catalogPair.title, ui.youtubeEngine.rawValue, youtubePair?.title ?? "",
                   dictation.source?.rawValue ?? "auto", dictation.language.rawValue, String(ui.downloading), ui.settingsPane.rawValue, String(ui.catalogRevision)]) {
            await refreshModelStatus()
        }
        .translationTask(catalogOnly ? ui.preparation : nil) { @Sendable session in
            let note: String
            do {
                try await session.prepareTranslation()
                note = "翻訳用の言語データを利用できます。"
            } catch { note = AudioFailure.displayKey(error, fallback: "翻訳用の言語データをダウンロードできませんでした。もう一度お試しください。") }
            await MainActor.run {
                guard case .translation(.apple, _) = settings.downloadingModel else { return }
                settings.downloadNote = note
                settings.downloadingModel = nil
                settings.preparation = nil
            }
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch ui.settingsPane {
            case .text: textSettings
            case .playback: playback
            case .youtube: youtube
            case .dictation:
                Picker(ui.t("音声入力"), selection: $dictation.page) {
                    ForEach(DictationController.Page.allCases, id: \.self) { Text(ui.t($0.rawValue)).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity)
                if dictation.page == .basic { basicDictation }
                else {
                    DictationTools(ui: ui, controller: dictation, manage: openCatalog)
                }
            case .services:
                ExternalServicesPanel(ui: ui, service: ui.services)
            case .general:
                block("一般") {
                    Picker(ui.t("外観"), selection: $ui.appearance) {
                        ForEach(AppAppearance.allCases, id: \.self) { Text(ui.t($0.rawValue)).tag($0) }
                    }
                    Button(ui.t("初期設定…")) { ui.openSetup?() }
                    Toggle(ui.t("ログイン時に自動的に起動"), isOn: Binding(
                        get: { ui.loginStatus == .enabled || ui.loginStatus == .requiresApproval },
                        set: { ui.setLogin($0) }))
                        .onAppear { ui.refreshLogin() }
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in ui.refreshLogin() }
                    if ui.loginStatus == .requiresApproval {
                        Button(ui.t("システム設定で許可…")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                    if let error = ui.loginError { Text(ui.t(error)).font(.caption).foregroundStyle(.orange) }
                }
                block("言語") {
                    Picker(ui.t("アプリの表示言語"), selection: $ui.interfaceLanguage) {
                        ForEach(InterfaceLanguage.choices) { language in
                            Text(language == .system ? ui.t(language.name) : language.name).tag(language)
                        }
                    }
                    ui.nativePicker.disabled(inUse || dictation.busy)
                    note("音声入力と翻訳先の初期値です。個別に選んだ言語は変わりません。")
                    LabeledContent(ui.t("よく使う言語")) {
                        Menu {
                            ForEach(SpeechLanguage.allCases) { language in
                                Toggle(ui.languageName(language), isOn: Binding(
                                    get: { ui.frequent.contains(language) },
                                    set: { include in
                                        ui.frequent.removeAll { $0 == language }
                                        if include { ui.frequent.append(language) }
                                    }))
                            }
                        } label: {
                            Text(ui.frequent.isEmpty ? ui.t("言語を選択") : ui.frequent.map(ui.languageName).formatted(.list(type: .and, width: .short).locale(ui.interfaceLanguage.locale)))
                                .lineLimit(1)
                        }
                    }.disabled(inUse || dictation.busy)
                }
                block("ブラウザ拡張") {
                    LabeledContent(ui.t("接続状態")) {
                        HStack {
                            if ui.bridgeStatus == "利用可能" {
                                Label(ui.t(ui.bridgeStatus), systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(Color.secondary)
                            } else {
                                Text(ui.t(ui.bridgeStatus))
                            }
                            if ui.bridgeStatus == "起動できませんでした" {
                                Button(ui.t("再試行")) { ui.retryBridge() }
                            }
                        }
                    }
                    if let error = ui.bridgeError { note(error) }
                }
            }
        }.padding(22).frame(width: 660, alignment: .leading)
    }

    private func block<Content: View>(_ title: String, manage: CatalogSection? = nil,
                                      @ViewBuilder _ content: @escaping () -> Content) -> some View {
        SettingsGroup(title: ui.t(title), manageTitle: ui.t("モデルを管理…"),
                      manage: manage.map { category in { openCatalog(category) } }, content: content)
    }

    private func openCatalog(_ category: CatalogSection) {
        ui.catalogOrigin = ui.settingsPane
        ui.catalogSection = category
        ui.navigate?(.models)
    }

    private var basicDictation: some View {
        Group {
            block("操作") {
                Toggle(ui.t("音声入力を有効にする"), isOn: $dictation.enabled)
                Picker(ui.t("音声入力キー"), selection: $dictation.key) {
                    ForEach(DictationKey.allCases, id: \.self) { key in
                        Text(ui.t(key.label)).tag(key)
                    }
                }
                note("長押しで話し、離すと入力します。短押しなら、もう一度押すまで録音します。Escで取り消せます。")
                    .frame(maxWidth: 400, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(ui.t("音声入力中はMacを消音"), isOn: $dictation.muteOutput)
                    .help(ui.t("音楽や動画は再生を続けます。録音中だけMacの出力を消音し、録音が終わると元に戻します。"))
                Toggle(ui.t("直前の音声入力を保持"), isOn: $dictation.keepLast)
                Button(ui.t("音声入力の履歴…"), systemImage: "clock") { ui.navigate?(.history) }
                note("アプリを終了するまで、直前の文章をメニューバーからコピー・再挿入できます。")
                    .frame(maxWidth: 400, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            inputPreferences
            block("アクセス権") {
                ui.permissionRow("マイク", allowed: dictation.microphoneAllowed, action: dictation.setupMicrophone)
                ui.permissionRow("アクセシビリティ", allowed: dictation.accessibilityAllowed, action: dictation.setupAccessibility)
                if !dictation.accessibilityAllowed {
                    note("文字を入力するため、システム設定でfathertongueをオンにしてください。一覧にない場合は、アプリを追加してください。")
                    Button(ui.t("Finderでアプリを表示")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }.buttonStyle(.link)
                }
                if let error = dictation.settingsError { Text(ui.t(error)).foregroundStyle(.orange) }
            }
            .onAppear { dictation.refreshPermissions() }
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                dictation.refreshPermissions()
            }
        }
    }

    private var recognitionHint: String {
        if !dictation.automatic { return "入力言語ごとにモデルを記憶します。音声翻訳の設定には影響しません。" }
        if let model = dictation.recognition, dictation.inputStatus[model] == .missing {
            return "自動判定には多言語版のWhisperをダウンロードしてください。"
        }
        return "録音ごとに言語を判定し、言語別のモデルで入力します。未設定または利用できない場合は汎用モデルを使います。"
    }

    private func recognitionPicker(_ label: String, selection: Binding<RecognitionModel?>, detects: Bool) -> some View {
        Picker(label, selection: selection) {
            if !detects && dictation.language == .ja && (JapaneseDictation.installed || selection.wrappedValue == nil) {
                Text(JapaneseDictation.name + (JapaneseDictation.installed ? "" : " · " + ui.t("未ダウンロード")))
                    .tag(RecognitionModel?.none)
            }
            ForEach(RecognitionModel.allCases.filter {
                (!detects || $0.supportsLanguageDetection) && $0.supports(dictation.language) &&
                ($0 == selection.wrappedValue || dictation.inputStatus[$0] == .ready)
            }) { model in
                let status = dictation.inputStatus[model] ?? .checking
                Text(ui.t(model.title) + (status == .ready ? "" : " · " + ui.t(status.rawValue)))
                    .tag(Optional(model))
            }
        }
    }

    private var inputPreferences: some View {
        block("マイクと音声認識", manage: .recognition) {
            Picker(ui.t("マイク"), selection: $dictation.microphone) {
                Text(ui.t("Macの既定の入力")).tag("")
                ForEach(dictation.microphones) { Text($0.name).tag($0.uid) }
                if !dictation.microphone.isEmpty && !dictation.microphones.contains(where: { $0.uid == dictation.microphone }) {
                    Text(ui.t("未接続")).tag(dictation.microphone)
                }
            }
            Picker(ui.t("入力言語"), selection: $dictation.inputLanguage) {
                Text(ui.t("自動判定")).tag(DictationLanguage.automatic)
                Text(ui.t("母国語（{language}）", ["language": ui.languageName(ui.nativeLanguage)])).tag(DictationLanguage.native)
                Divider()
                ForEach(ui.languages) { Text(ui.languageName($0)).tag(DictationLanguage.fixed($0)) }
            }
            .accessibilityIdentifier("dictation.source")
            recognitionPicker(ui.t(dictation.automatic ? "汎用モデル" : "音声認識モデル"),
                              selection: $dictation.recognition, detects: dictation.automatic)
                .accessibilityIdentifier("dictation.model")
            if dictation.automatic {
                DictationPriorityButton(ui: ui, dictation: dictation)
            }
            note(recognitionHint)
        }
        .disabled(dictation.busy)
        .onAppear { dictation.microphones = (try? AudioInventory.microphones()) ?? [] }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            dictation.microphones = (try? AudioInventory.microphones()) ?? []
        }
    }

    private var textSettings: some View {
        @Bindable var text = ui.text
        return Group {
            block("翻訳する言語") {
                LabeledContent(ui.t("翻訳元"), value: ui.t("自動判定"))
                ui.targetPicker("翻訳先", selection: $text.targetOverride)
            }
            translationControls(.text)
            Button(ui.t("外部サービス…"), systemImage: "cloud") { ui.openSettings?(.services) }
                .buttonStyle(.link)
            block("読み上げ", manage: .voice) {
                voicePicker($text.voice, target: text.target)
                if text.voice == .supertonic {
                    supertonicVoiceOptions(target: text.target, voice: $text.supertonicVoice)
                } else {
                    systemVoiceOptions(voices: SpeechPCM.voices(for: text.pair).map {
                        VoiceChoice(id: $0.identifier, name: "\($0.name) · \($0.language)")
                    }, voice: $text.voiceID, target: text.target)
                }
                if !ui.preview.message.isEmpty { note(ui.preview.message) }
            }.onChange(of: text.target) { _, _ in ui.preview.stop() }
        }
    }

    private func modelPicker(_ title: String, scope: TranslationScope, tier: TranslationTier? = nil) -> some View {
        let ready = TranslationEngine.allCases.filter { $0 != .laya && ui.translationStatus[$0] == .ready }
        let binding = ui.selection(for: scope, tier: tier, available: Set(ready))
        let selected = binding.wrappedValue
        return Picker(ui.t(title), selection: binding) {
            if !ready.contains(selected) {
                Text(ui.t(selected.title) + " · " + ui.t((ui.translationStatus[selected] ?? .checking).rawValue))
                    .tag(selected).disabled(true)
            }
            ForEach(ready) { model in Text(ui.t(model.title)).tag(model) }
        }.frame(maxWidth: 410)
    }

    private func translationControls(_ scope: TranslationScope) -> some View {
        let auto = ui.engine(scope) == .laya
        let locked = scope == .audio ? listening.running || listening.preparing || (dub.active && ui.youtubeLinked)
                                     : scope == .youtube && dub.active
        return block("翻訳モデル", manage: .translation) {
            Picker(ui.t("選び方"), selection: ui.automatic(for: scope)) {
                Text(ui.t("1つに固定")).tag(false)
                Text(ui.t("内容に応じて自動選択")).tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 374, alignment: .leading).disabled(locked)
            if auto {
                LabeledContent(ui.t("文章分類")) {
                    Button(HubModel.selected(.classification)?.title ?? "Laya Multilingual", systemImage: "chevron.right") { openCatalog(.classification) }
                        .buttonStyle(.link)
                    if !TranslationEngine.laya.runtimeInstalled {
                        Button(ui.t("ダウンロード…")) { openCatalog(.classification) }
                    }
                }
                note("文章の種類を判定し、下で指定したモデルで翻訳します。")
                ForEach(TranslationTier.allCases, id: \.self) { tier in
                    modelPicker(tier.label, scope: scope, tier: tier).disabled(locked)
                }
            } else {
                modelPicker("使用するモデル", scope: scope).disabled(locked)
            }
        }
    }

    private var playback: some View {
        Group {
            block("アプリ音声の翻訳", manage: .recognition) {
                inputSource(.appAudio)
                Group {
                    ui.audioLanguages
                    Picker(ui.t("音声認識"), selection: $ui.recognitionModel) {
                        ForEach(RecognitionModel.allCases.filter {
                            $0.supports(ui.pair.source) && ($0 == ui.recognitionModel || ui.recognitionStatus[$0] == .ready)
                        }) { model in
                            let status = ui.recognitionStatus[model] ?? .checking
                            Text(ui.t(model.title) + (status == .ready ? "" : " · " + ui.t(status.rawValue))).tag(model)
                        }
                    }
                }.disabled(inUse)
            }
            translationControls(.audio)
            block("音量と出力先") {
                Picker(ui.t("出力先"), selection: $ui.selectedOutput) {
                    Text(ui.t("Macの既定の出力")).tag(nil as AudioDeviceID?)
                    ForEach(ui.outputs) { Text($0.name).tag($0.id as AudioDeviceID?) }
                }.disabled(inUse)
                Slider(value: $ui.volume, in: 0...1) { Text(ui.t("訳音声の音量")) }
                Toggle(ui.t("字幕のみ"), isOn: $ui.subtitlesOnly)
                    .disabled(listening.running || listening.preparing)
                originalAudio(mute: $ui.mute, volume: $ui.originalVolume).disabled(ui.subtitlesOnly)
            }
            if !ui.subtitlesOnly {
                block("読み上げ", manage: .voice) {
                    Group {
                        voicePicker($ui.listeningVoice, target: ui.pair.target)
                        if ui.listeningVoice == .supertonic {
                            supertonicVoiceOptions(target: ui.pair.target, voice: $ui.listeningSupertonicVoice)
                        } else {
                            systemVoiceOptions(voices: ui.voices, voice: $ui.selectedVoice, target: ui.pair.target)
                        }
                    }.disabled(inUse)
                    if !ui.preview.message.isEmpty { note(ui.preview.message) }
                    Slider(value: $ui.rate, in: 1...Double(ListeningController.maximumRate), step: 0.05) {
                        Text(ui.t("読み上げ速度 {rate} 倍", ["rate": ui.number(ui.rate, places: 2)]))
                    }
                    Toggle(ui.t("再生待ちに応じて速度を調整"), isOn: $ui.automaticRate)
                }
            }
        }
    }

    private func voicePicker(_ selection: Binding<SpeechVoiceEngine>, target: SpeechLanguage) -> some View {
        Picker(ui.t("読み上げエンジン"), selection: selection) {
            Text(ui.t(SpeechVoiceEngine.system.title)).tag(SpeechVoiceEngine.system)
            if selection.wrappedValue == .supertonic || (SupertonicVoice.isInstalled && SupertonicVoice.supports(target)) {
                Text(SpeechVoiceEngine.supertonic.title + " · " + ui.t("AI合成音声")).tag(SpeechVoiceEngine.supertonic)
            }
        }.onChange(of: selection.wrappedValue) { _, _ in ui.preview.stop() }
    }

    private var youtube: some View {
        Group {
            block("字幕と吹き替えの言語") {
                inputSource(.youtube)
                Group {
                    Picker(ui.t("字幕の言語"), selection: $ui.youtubeSource) {
                        Text(ui.t("自動判定")).tag(nil as SpeechLanguage?)
                        ForEach(ui.languages) { Text(ui.languageName($0)).tag($0 as SpeechLanguage?) }
                    }
                    ui.targetPicker("吹き替え先", selection: $ui.youtubeTarget)
                    if let pair = youtubePair, pair.source != pair.target, ui.youtubeEngine == .apple, ui.youtubeStatus != .ready {
                        LabeledContent(ui.t("翻訳用の言語データ")) {
                            if ui.youtubeStatus == .missing {
                                TranslationDownload(ui: ui, pair: pair) {
                                    Task { await refreshModelStatus() }
                                }.id(pair).disabled(inUse)
                            } else {
                                Text(ui.t(ui.youtubeStatus.rawValue)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.disabled(dub.active)
                Toggle(ui.t("音声翻訳と同じ設定を使う"), isOn: $ui.youtubeLinked).disabled(dub.active)
                if ui.youtubeLinked {
                    LabeledContent(ui.t("翻訳モデル")) {
                        Button(ui.t(ui.youtubeEngine == .laya ? "内容に応じて自動選択" : ui.youtubeEngine.title)) {
                            ui.settingsPane = .playback
                        }.buttonStyle(.link)
                    }
                }
            }
            note("履歴と対訳の保存は、再生前に拡張機能で選択します。")
            if !ui.youtubeLinked { translationControls(.youtube) }
            block("吹き替え音声", manage: .voice) {
                originalAudio(mute: $ui.youtubeMute, volume: $ui.youtubeOriginalVolume)
                Group {
                    voicePicker($ui.youtubeVoice, target: ui.youtubeTargetLanguage)
                    if ui.youtubeVoice == .system {
                        systemVoiceOptions(voices: ui.youtubeLanguageVoices, voice: $ui.youtubeSystemVoice, target: ui.youtubeTargetLanguage)
                    } else {
                        supertonicVoiceOptions(target: ui.youtubeTargetLanguage, voice: $ui.youtubeSupertonicVoice)
                    }
                }.disabled(inUse)
                if !ui.preview.message.isEmpty { note(ui.preview.message) }
            }
        }
    }

    private func inputSource(_ source: TranslationInput) -> some View {
        let description = ui.t(source.explanation)
        let presenting = Binding(
            get: { ui.inputHelp == source },
            set: { visible in
                if visible { ui.inputHelp = source }
                else if ui.inputHelp == source { ui.inputHelp = nil }
            }
        )
        return LabeledContent(ui.t("入力元")) {
            HStack(spacing: 6) {
                Text(ui.t(source.title))
                Button {
                    presenting.wrappedValue.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(ui.t("入力元のヘルプ")))
                .help(description)
                .popover(isPresented: presenting, arrowEdge: .bottom) {
                    Text(description)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 282, alignment: .leading)
                        .padding(13)
                }
            }
        }
    }

    @ViewBuilder private func originalAudio(mute: Binding<Bool>, volume: Binding<Double>) -> some View {
        Toggle(ui.t("原音を完全にミュート"), isOn: mute)
        Slider(value: volume, in: 0...1, step: 0.01) {
            Text(ui.t("原音の音量 {percent}%", ["percent": ui.number(volume.wrappedValue * 100, places: 0)]))
        }.disabled(mute.wrappedValue)
    }

    private func systemVoiceOptions(voices: [VoiceChoice], voice: Binding<String?>, target: SpeechLanguage) -> some View {
        HStack {
            Picker(ui.t("読み上げの声"), selection: voice) {
                Text(ui.t("既定の音声")).tag(nil as String?)
                ForEach(voices) { Text($0.name).tag($0.id as String?) }
            }
            previewButton {
                ui.preview.toggle(language: target, voiceID: voice.wrappedValue, supertonic: nil,
                                  device: ui.selectedOutput, volume: Float(ui.volume))
            }
        }.onChange(of: voice.wrappedValue) { _, _ in ui.preview.stop() }
    }

    @ViewBuilder private func supertonicVoiceOptions(target: SpeechLanguage, voice: Binding<SupertonicVoice>) -> some View {
        if SupertonicVoice.supports(target) {
            HStack {
                Picker(ui.t("読み上げの声"), selection: voice) {
                    ForEach(SupertonicVoice.allCases) { Text($0.rawValue).tag($0) }
                }
                previewButton {
                    ui.preview.toggle(language: target, voiceID: nil, supertonic: voice.wrappedValue,
                                      device: ui.selectedOutput, volume: Float(ui.volume))
                }.disabled(!SupertonicVoice.isInstalled)
            }.onChange(of: voice.wrappedValue) { _, _ in ui.preview.stop() }
            if !SupertonicVoice.isInstalled { note("モデルカタログで利用条件とダウンロード状況を確認してください。") }
        } else {
            note("Supertonic 3は中国語の読み上げに対応していません。")
        }
    }

    private func previewButton(action: @escaping () -> Void) -> some View {
        Button(ui.t(ui.preview.active ? "試聴を停止" : "試聴"), systemImage: ui.preview.active ? "stop.fill" : "play.fill") {
            ui.text.stopReading()
            action()
        }
    }

    private func note(_ text: String) -> some View {
        Text(ui.t(text)).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: 360, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var catalog: some View {
        VStack(spacing: 12) {
            Picker(ui.t("モデルカタログ"), selection: $ui.catalogSection) {
                ForEach(CatalogSection.allCases, id: \.self) { Text(ui.t($0.rawValue)).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
                .disabled(ui.resolvingURL)
                .onChange(of: ui.catalogSection) { _, _ in
                    ui.registrationFocus = nil
                    if !ui.downloading { ui.downloadNote = "" }
                }
            catalogBrowser
            if !ui.catalogMessage.isEmpty { note(ui.catalogMessage) }
            if let origin = ui.catalogOrigin {
                HStack {
                    Button(ui.t(origin.title) + " · " + ui.t("戻る"), systemImage: "chevron.left") {
                        ui.catalogOrigin = nil
                        ui.openSettings?(origin)
                    }.buttonStyle(.link)
                    Spacer()
                }
            }
        }
        .sheet(item: $ui.modelReview) { request in
            ModelLicensePanel(ui: ui, request: request)
        }
        .alert(ui.t(ui.modelToRemove.map { !usage($0).isEmpty } == true ? "このモデルは使用中です" : "モデルを削除しますか？"), isPresented: Binding(
            get: { ui.modelToRemove != nil },
            set: { if !$0 { ui.modelToRemove = nil } }
        ), presenting: ui.modelToRemove) { item in
            if usage(item).isEmpty {
                Button(ui.t("ゴミ箱に移動"), role: .destructive) { removeDownload(item) }
            }
            Button(ui.t(usage(item).isEmpty ? "キャンセル" : "閉じる"), role: .cancel) {}
        } message: { item in
            let uses = usage(item)
            Text(uses.isEmpty ? ui.t(item.title) + " · " + ui.t("ゴミ箱に移動")
                 : uses.formatted(.list(type: .and, width: .standard).locale(ui.interfaceLanguage.locale)) + "\n" + ui.t("削除する前に、使用先の設定で別のモデルに変更してください。"))
        }
        .alert(ui.t(ui.sharedToRemove.map { !usage(.writing($0)).isEmpty } == true ? "このモデルは使用中です" : "共有キャッシュを削除しますか？"), isPresented: Binding(
            get: { ui.sharedToRemove != nil },
            set: { if !$0 { ui.sharedToRemove = nil } }
        ), presenting: ui.sharedToRemove) { model in
            if usage(.writing(model)).isEmpty {
                Button(ui.t("ゴミ箱に移動"), role: .destructive) {
                    guard !inUse, !ui.text.busy, !dictation.busy, !ui.downloading,
                          usage(.writing(model)).isEmpty, let url = model.removableCache else { return }
                    do {
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                        ui.catalogRevision += 1
                        ui.downloadNote = ""
                    } catch { ui.downloadNote = AudioFailure.displayKey(error, fallback: "共有キャッシュをゴミ箱に移動できませんでした。") }
                }
            }
            Button(ui.t(usage(.writing(model)).isEmpty ? "キャンセル" : "閉じる"), role: .cancel) {}
        } message: { model in
            let uses = usage(.writing(model))
            Text(uses.isEmpty ? model.title + "\n" + ui.t("ほかのアプリでもこのモデルが使えなくなります。") + "\n" + (model.removableCache?.path ?? "")
                 : uses.formatted(.list(type: .and, width: .standard).locale(ui.interfaceLanguage.locale)) + "\n" + ui.t("削除する前に、使用先の設定で別のモデルに変更してください。"))
        }
    }

    private var catalogBrowser: some View {
        ScrollViewReader { scroll in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(ui.t(ui.showSuggestions ? "追加候補" : "モデル一覧")).font(.headline)
                    Spacer()
                    if ui.resolvingURL { ProgressView().controlSize(.small) }
                    Button(ui.t(ui.showSuggestions ? "一覧に戻る" : "追加候補を見る"),
                           systemImage: ui.showSuggestions ? "list.bullet" : "plus.circle") {
                        ui.showSuggestions.toggle()
                        ui.enteringURL = false
                        if !ui.downloading { ui.downloadNote = "" }
                    }.disabled(ui.resolvingURL)
                    if !ui.enteringURL {
                        Button(ui.t("URLから登録…")) {
                            ui.enteringURL = true
                            if !ui.downloading { ui.downloadNote = "" }
                        }.disabled(ui.resolvingURL)
                    }
                }
                if ui.enteringURL {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            TextField("https://huggingface.co/…", text: $ui.hubURL)
                                .accessibilityLabel(ui.t("Hugging FaceのモデルURL"))
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addHubModel() }
                            Button(ui.t("キャンセル")) {
                                ui.enteringURL = false
                                if !ui.downloading { ui.downloadNote = "" }
                            }
                            Button(ui.t("登録")) { addHubModel() }
                                .disabled(ui.hubURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }.disabled(ui.resolvingURL)
                        Text(ui.t(ui.catalogSection.hint)).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ScrollView {
                    VStack(spacing: 8) {
                        if ui.showSuggestions {
                            suggestionList
                        } else {
                            switch ui.catalogSection {
                            case .writing: writingCatalog
                            case .recognition: recognitionCatalog
                            case .translation:
                                ForEach(catalogModels) { model in catalogTranslation(model) }
                            case .voice, .classification: variantCatalog
                            }
                        }
                    }.padding(.trailing, 8)
                }
                .frame(maxHeight: .infinity)
                .id(ui.catalogSection.rawValue + String(ui.showSuggestions))
            }
            .onChange(of: ui.registrationFocus) { _, item in
                if let item { scroll.scrollTo(item, anchor: .center) }
            }
        }
    }

    private var suggestionList: some View {
        let section = ui.catalogSection
        let registered = section.registeredPaths
        return VStack(alignment: .leading, spacing: 8) {
            Text(ui.t(section.guidance)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(section.suggestions) { suggestion in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(suggestion.name).fontWeight(.medium)
                            Text("≈ " + suggestion.size).foregroundStyle(.secondary)
                        }
                        Text(ui.t(suggestion.detail)).font(.callout).fixedSize(horizontal: false, vertical: true)
                        if let url = URL(string: suggestion.url) {
                            Link("Hugging Face · " + String(suggestion.path.prefix(while: { $0 != "/" })),
                                 destination: url).font(.caption).help(suggestion.url)
                        }
                    }
                    Spacer()
                    if registered.contains(suggestion.path) {
                        Label(ui.t("登録済み"), systemImage: "checkmark").foregroundStyle(.secondary)
                    } else {
                        Button(ui.t("追加")) { addHubModel(suggestion) }
                            .accessibilityHint(suggestion.name)
                            .disabled(ui.resolvingURL)
                    }
                }
                .padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            }
            Text(ui.t("追加時に形式を確認します。モデル本体は一覧からダウンロードできます。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }


    private func addHubModel(_ suggestion: ModelSuggestion? = nil) {
        let input = suggestion?.url ?? ui.hubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ui.resolvingURL, !input.isEmpty else { return }
        let section = ui.catalogSection
        if section == .recognition && input.hasPrefix("https://huggingface.co/StudioYebisu-ship-it/Haas-ja-v1.5-Ternary-4bit") {
            ui.downloadNote = "Haasの三値版と4bit版は未対応です。日本語の音声入力には一覧のHaas-ja-v1.5を選んでください。"
            return
        }
        ui.registrationFocus = nil
        ui.resolvingURL = true
        ui.downloadNote = ""
        Task {
            defer { ui.resolvingURL = false }
            do {
                let item: ModelItem
                if section == .writing {
                    let model = try await WritingModel.resolve(input)
                    try model.register()
                    item = .writing(model)
                } else {
                    let kind: HubModel.Kind
                    switch section {
                    case .recognition: kind = .recognition
                    case .voice: kind = .voice
                    case .translation: kind = .translation
                    case .classification: kind = .classification
                    case .writing: return
                    }
                    let model = try await HubModel.resolve(input, for: kind)
                    try model.register()
                    switch kind {
                    case .recognition: item = .recognition(.hub(model))
                    case .translation: item = .translation(.hub(model))
                    case .voice, .classification: item = .variant(model)
                    }
                }
                ui.catalogRevision += 1
                if suggestion == nil { ui.hubURL = "" }
                if ui.catalogSection == section {
                    ui.enteringURL = false
                    ui.showSuggestions = false
                    ui.registrationFocus = item
                }
                ui.didRegister(item.title, in: section.rawValue)
            } catch let error as AudioFailure {
                ui.downloadNote = error.message
            } catch { ui.downloadNote = "モデル情報を取得できませんでした。" }
        }
    }

    private var variantCatalog: some View {
        let voice = ui.catalogSection == .voice
        let kind: HubModel.Kind = voice ? .voice : .classification
        let base: [ModelItem] = voice ? [.speech(.system), .speech(.supertonic)] : [.translation(.laya)]
        let items = base + HubModel.models(kind).map(ModelItem.variant)
        return ForEach(items.sorted { !usage($0).isEmpty && usage($1).isEmpty }, id: \.self) { item in
            switch item {
            case .variant(let model):
                let format = model.chat ? "MLX · 4-bit" : voice ? "Supertonic 3" : "Laya MLX"
                catalogRow(item, details: [model.size, format], status: model.installed ? .ready : .missing) {
                    installLocalModel(item, scriptName: model.chat ? "setup-translategemma" : "setup-hub",
                                      arguments: model.downloadArguments, installed: { model.installed })
                }
            case .speech(let model):
                let ready = model == .system || SupertonicVoice.builtinInstalled
                let details = model == .system ? [ui.t("macOSが管理")] : ["≈ 400 MB", ui.t("多言語")]
                catalogRow(item, details: details, status: ready ? .ready : .missing) {
                    installLocalModel(item, scriptName: "setup-supertonic", installed: { SupertonicVoice.builtinInstalled })
                }
            default: catalogTranslation(.laya)
            }
        }
    }

    private var writingCatalog: some View {
        let models = WritingModel.allCases.map { ModelItem.writing($0) }
        let sorted = models.sorted { !usage($0).isEmpty && usage($1).isEmpty }
        return ForEach(sorted, id: \.self) { item in
            if case .writing(let model) = item {
                let apple = model == .apple
                let ready = apple ? DictationProcessing.supportsEditing(dictation.language) : model.installed
                let info = apple ? [ui.t("macOSが管理"), ui.languageName(dictation.language)] :
                    [model.size, "MLX · 4-bit"] + (model.usesShared ? [ui.t("共有キャッシュ")] : [])
                catalogRow(item, details: info, status: ready ? .ready : (apple ? .unsupported : .missing)) {
                    installLocalModel(item, scriptName: "setup-translategemma",
                                      arguments: model.downloadArguments, installed: { model.installed })
                }
            }
        }
    }

    private var recognitionItems: [ModelItem] {
        let items: [ModelItem] = [.haas] + RecognitionModel.allCases.map { .recognition($0) }
        return items.sorted { !usage($0).isEmpty && usage($1).isEmpty }
    }

    private var recognitionCatalog: some View {
        ForEach(recognitionItems, id: \.self) { item in
            if case .haas = item {
                catalogRow(item, details: ["≈ 1.3 GB", ui.t("日本語・音声入力専用")],
                           status: JapaneseDictation.installed ? .ready : .missing) {
                    installLocalModel(item, scriptName: "setup-haas", installed: { JapaneseDictation.installed })
                }
            } else if case .recognition(.apple, _) = item {
                systemRecognitionCard(item)
            } else if case .recognition(let model, _) = item {
                let details = [ByteCountFormatter.string(fromByteCount: Int64(model.byteCount), countStyle: .file),
                               model.specializedLanguage.map { ui.languageName($0) } ?? ui.t("多言語")]
                    + (model.usesVoiceInkFile ? [ui.t("VoiceInkのモデルを使用")] : [])
                catalogRow(item, details: details, status: model.whisperInstallation) {
                    installRecognition(model, pair: ui.pair)
                }
            }
        }
    }

    // One recognition engine, with separate macOS assets for each source language.
    private func systemRecognitionCard(_ item: ModelItem) -> some View {
        let uses = usage(item)
        let pairs = dictation.language == ui.pair.source ? [ui.pair] : [ui.pair, dictation.pair]
        let content = VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ui.t(item.title)).fontWeight(.medium)
                Link(ui.t("macOSが管理"), destination: item.systemTerms).font(.caption)
            }
            ForEach(pairs, id: \.source) { pair in
                let voiceInput = pair.source == dictation.language
                let status = (voiceInput ? dictation.inputStatus[.apple] : ui.recognitionStatus[.apple]) ?? .checking
                let downloading = ui.downloadingModel == .recognition(.apple, source: pair.source)
                let language = ui.languageName(pair.source)
                HStack(spacing: 8) {
                    Text(language)
                    Text(ui.t(downloading ? "ダウンロード中…" : status.rawValue))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if downloading {
                        ProgressView().controlSize(.small).accessibilityLabel(language + " · " + ui.t("ダウンロード中…"))
                    } else if status == .missing {
                        Button(ui.t("ダウンロード…")) { installRecognition(.apple, pair: pair) }
                            .accessibilityLabel(language + " · " + ui.t("ダウンロード…"))
                            .disabled(inUse || ui.downloading)
                    }
                }
            }
            catalogUsage(uses)
        }
        return catalogCard(content, item: item, selected: !uses.isEmpty)
    }

    private var catalogModels: [TranslationEngine] {
        let models = TranslationEngine.allCases.filter { $0 != .laya }
        let used = Set(models.filter { !usage(.translation($0)).isEmpty })
        return models.sorted { used.contains($0) && !used.contains($1) }
    }

    private func catalogTranslation(_ model: TranslationEngine) -> some View {
        let pair = catalogPair
        let title = ui.languageName(pair.source) + " → " + ui.languageName(pair.target)
        let item = ModelItem.translation(model, pair: model == .apple ? pair : nil)
        let details = model == .laya ? ["678 MB", ui.t("Mac内で文章の種類を判定します。")]
            : model.downloadSize.map { [$0, ui.t("多言語")] } ?? [title, ui.t("macOSが管理")]
        return catalogRow(item, details: details + (model.usesSharedDownload ? [ui.t("共有キャッシュ")] : []),
                          status: model == .laya ? (model.builtinRuntimeInstalled ? .ready : .missing) : (ui.translationStatus[model] ?? .checking)) {
            if model == .apple { prepareTranslation(pair) }
            else { installLocalModel(item, scriptName: model == .laya ? "setup-laya" : "setup-translategemma",
                                     arguments: model.downloadArguments, installed: { model.builtinRuntimeInstalled }) }
        }
    }

    private func usage(_ item: ModelItem) -> [String] {
        if let kind = item.variantKind, HubModel.selected(kind) != item.custom { return [] }
        if case .variant(let model) = item {
            let uses = actualUsage(model.kind == .voice ? .speech(.supertonic) : .translation(.laya))
            return uses.isEmpty ? [ui.t(model.kind == .voice ? "読み上げ" : "文章分類")] : uses
        }
        return actualUsage(item)
    }

    private func actualUsage(_ item: ModelItem) -> [String] {
        switch item {
        case .variant: return []
        case .writing(let model):
            var uses = [String]()
            let standard = dictation.options.standard
            if standard.editor == model && standard.usesEditor(for: dictation.source) { uses.append(ui.t("音声入力")) }
            uses += dictation.options.rules.filter {
                $0.profile.editor == model && $0.profile.usesEditor(for: dictation.source)
            }.map(\.name)
            return uses
        case .haas: return dictation.usesHaas ? [ui.t("音声入力")] : []
        case .recognition(let model, let source):
            let preferred = dictation.automatic && dictation.priorities.contains { code, id in
                id == model.rawValue && (source == nil || source == code)
            }
            let mic = preferred || (model == dictation.recognition && (source == nil || source == dictation.language))
            let video = model == ui.recognitionModel && (source == nil || source == ui.pair.source)
            return [mic ? ui.t("音声入力") : nil, video ? ui.t("音声翻訳") : nil].compactMap { $0 }
        case .speech(let model):
            return [model == ui.text.voice ? ui.t("テキスト翻訳") : nil,
                    model == ui.listeningVoice ? ui.t("音声翻訳") : nil, model == ui.youtubeVoice ? ui.t("字幕の吹き替え") : nil].compactMap { $0 }
        case .translation(let model, _):
            var uses = TranslationScope.allCases.compactMap { scope -> String? in
                let title = ui.t(scope == .text ? "テキスト翻訳" : scope == .audio ? "音声翻訳" : "字幕の吹き替え")
                let engine = ui.engine(scope)
                if engine == model { return title }
                guard engine == .laya else { return nil }
                let source: TranslationScope = scope == .youtube && ui.youtubeLinked ? .audio : scope
                let tiers = TranslationTier.allCases.filter { tier in
                    if let assigned = source.assigned(tier) { return assigned == model }
                    return tier.order(document: source == .text, preference: nil).first(where: { $0.runtimeInstalled }) == model
                }
                return tiers.isEmpty ? nil : title + " (" + tiers.map { ui.t($0.label) }.joined(separator: ", ") + ")"
            }
            if ui.text.comparing && (ui.text.effectiveEngine == model || ui.text.secondEngine == model) {
                uses.append(ui.t("モデルを比較"))
            } else if ui.text.temporary == model {
                uses.append(ui.t("今回のみ"))
            }
            if model == dictation.options.engine {
                uses.append(ui.t("音声入力"))
            }
            return uses
        }
    }

    private func catalogRow(_ item: ModelItem, details: [String], status: ModelAvailability,
                            download: @escaping () -> Void) -> some View {
        let downloading = ui.downloadingModel == item
        let license = item.license
        let needsReview = license?.approved == false
        let present = needsReview && item.filesPresent
        let state = downloading ? "ダウンロード中…" : present ? "ダウンロード済み" : status.rawValue
        let uses = usage(item)
        let content = HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ui.t(item.title)).fontWeight(.medium)
                Text((details + [ui.t(state)]).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let license {
                    if license.needsAgreement {
                        HStack(spacing: 6) {
                            let label = license.rule == .unreviewed ? ui.t("ライセンス未確認") : license.rule.rawValue
                            if needsReview {
                                Text(label).foregroundStyle(.secondary)
                            } else {
                                Button(label) { ui.modelReview = ModelReview(item: item, license: license, install: nil) }
                                    .buttonStyle(.link)
                            }
                            if license.rule == .plamo { Text("· Built with PLaMo").foregroundStyle(.secondary) }
                            if license.rule == .rail { Text("· " + ui.t("AI合成音声")).foregroundStyle(.secondary) }
                        }.font(.caption)
                    } else {
                        Link(license.rule.rawValue + " ↗", destination: license.source)
                            .font(.caption).help(license.source.absoluteString)
                    }
                } else {
                    Link(ui.t("利用条件") + " ↗", destination: item.systemTerms).font(.caption)
                }
                catalogUsage(uses)
            }
            Spacer()
            if downloading {
                ProgressView().controlSize(.small).accessibilityLabel(ui.t("ダウンロード中…"))
            } else {
                if let kind = item.variantKind, (status == .ready || item.custom == nil), !HubModel.models(kind).isEmpty {
                    if HubModel.selected(kind) == item.custom {
                        if status == .ready { Text(ui.t("選択中")).foregroundStyle(.secondary).font(.caption) }
                    } else {
                        Button(ui.t(status == .ready ? "使用する" : "標準に戻す")) {
                            ui.preview.stop()
                            ui.text.stopReading()
                            if kind == .classification { OnDeviceTranslation.unloadClassifier() }
                            HubModel.select(item.custom, for: kind)
                            ui.catalogRevision += 1
                            ui.downloadNote = ""
                        }.disabled(inUse || ui.text.busy || dictation.busy)
                    }
                }
                if let custom = item.custom, item.managedDownload == nil {
                    Button(ui.t("登録解除")) {
                        do {
                            try custom.unregister()
                            ui.catalogRevision += 1
                            ui.downloadNote = ""
                        } catch { ui.downloadNote = AudioFailure.displayKey(error, fallback: "モデルを一覧から削除できませんでした。") }
                    }.disabled(!uses.isEmpty || dictation.busy)
                }
                if needsReview, let license {
                    Button(ui.t("利用条件") + "…") {
                        ui.modelReview = ModelReview(item: item, license: license, install: present ? nil : download)
                    }.disabled(!present && (inUse || ui.downloading))
                } else if status == .missing {
                    Button(ui.t("ダウンロード…"), action: download).disabled(inUse || ui.downloading)
                }
                if case .writing(let model) = item {
                    if model.removableCache != nil {
                        Button(ui.t("共有キャッシュを削除…")) { ui.sharedToRemove = model }
                            .disabled(inUse || ui.text.busy || dictation.busy || ui.downloading)
                    }
                    if model.isCustom && model.managedDownload == nil {
                        Button(ui.t("登録解除")) {
                            do {
                                try model.unregister()
                                ui.catalogRevision += 1
                                ui.downloadNote = ""
                            } catch { ui.downloadNote = AudioFailure.displayKey(error, fallback: "モデルを一覧から削除できませんでした。") }
                        }.disabled(!uses.isEmpty || dictation.busy)
                    }
                }
                if item.managedDownload != nil {
                    Button(ui.t("削除…")) { ui.modelToRemove = item }.disabled(inUse || ui.text.busy || dictation.busy)
                }
            }
        }
        return catalogCard(content, item: item, selected: !uses.isEmpty)
    }

    @ViewBuilder private func catalogUsage(_ uses: [String]) -> some View {
        if !uses.isEmpty {
            Text(ui.t("使用先") + "  " + uses.joined(separator: "  ·  "))
                .font(.caption).foregroundStyle(Color(nsColor: .systemBlue))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func catalogCard(_ content: some View, item: ModelItem, selected: Bool) -> some View {
        content
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .systemBlue), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .id(item)
    }

    private func removeDownload(_ item: ModelItem) {
        guard !inUse, !ui.text.busy, !dictation.busy, ui.downloadingModel != item, usage(item).isEmpty,
              let destination = item.managedDownload else { return }
        ui.preview.stop()
        ui.text.stopReading()
        if item == .translation(.laya) { OnDeviceTranslation.unloadClassifier() }
        do {
            try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            ui.downloadNote = ""
            ui.catalogRevision += 1
        } catch { ui.downloadNote = AudioFailure.displayKey(error, fallback: "モデルをゴミ箱に移動できませんでした。") }
    }

    private func refreshModelStatus() async {
        let pair = ui.pair, engine = ui.youtubeEngine
        let microphonePair = dictation.pair
        let catalogPair = self.catalogPair
        let selectedYouTubePair = youtubePair
        var recognition: [RecognitionModel: ModelAvailability] = [:]
        var translation: [TranslationEngine: ModelAvailability] = [:]
        var input: [RecognitionModel: ModelAvailability] = [:]
        for model in RecognitionModel.allCases {
            let status = await model.availability(for: pair)
            recognition[model] = status
            input[model] = pair.source == microphonePair.source ? status : await model.availability(for: microphonePair)
        }
        guard !Task.isCancelled else { return }
        dictation.inputStatus = input
        dictation.refreshAutomaticModel()
        dictation.refreshPriorities()
        ui.recognitionStatus = recognition
        for model in TranslationEngine.allCases {
            if model == .laya {
                translation[model] = model.runtimeInstalled ? .ready : .missing
                continue
            }
            switch await OnDeviceTranslation(pair: catalogPair, engine: model).availability() {
            case .installed: translation[model] = .ready
            case .supported: translation[model] = .missing
            default: translation[model] = .unsupported
            }
        }
        let youtube: AssetStatus
        if let selectedYouTubePair { youtube = await Self.asset(for: selectedYouTubePair, engine: engine) }
        else { youtube = .checking }
        guard !Task.isCancelled else { return }
        ui.translationStatus = translation
        ui.youtubeStatus = youtube
    }

    private static func asset(for pair: LanguagePair, engine: TranslationEngine) async -> AssetStatus {
        switch await OnDeviceTranslation(pair: pair, engine: engine).availability() {
        case .installed: .ready
        case .supported: .missing
        default: .unsupported
        }
    }

    private func installRecognition(_ model: RecognitionModel, pair: LanguagePair) {
        guard !ui.downloading else { return }
        ui.downloadingModel = .recognition(model, source: model == .apple ? pair.source : nil)
        ui.downloadNote = ""
        Task {
            defer { ui.downloadingModel = nil }
            do { try await model.download(for: pair) }
            catch { ui.downloadNote = AudioFailure.displayKey(error, fallback: "音声認識データをダウンロードできませんでした。もう一度お試しください。") }
        }
    }

    private func installLocalModel(_ item: ModelItem, scriptName: String, arguments: [String] = [],
                                   installed: @escaping () -> Bool) {
        guard !ui.downloading else { return }
        guard item.license?.approved == true else {
            ui.downloadNote = "モデルカタログで利用条件とダウンロード状況を確認してください。"
            return
        }
        guard let script = Bundle.main.url(forResource: scriptName, withExtension: "sh"),
              item == .haas || (Bundle.main.url(forAuxiliaryExecutable: "uv") != nil &&
                                Bundle.main.url(forResource: "model-runtime", withExtension: "sh") != nil) else {
            ui.downloadNote = "モデルのダウンロードに失敗しました。"
            return
        }
        ui.downloadingModel = item
        ui.downloadNote = ""
        Task {
            defer { ui.downloadingModel = nil }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path] + arguments
            process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
                                   "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let succeeded = await withCheckedContinuation { continuation in
                process.terminationHandler = { process in
                    continuation.resume(returning: process.terminationStatus == 0)
                }
                do { try process.run() }
                catch { continuation.resume(returning: false) }
            }
            if !succeeded || !installed() { ui.downloadNote = "モデルのダウンロードに失敗しました。" }
        }
    }

    private func prepareTranslation(_ pair: LanguagePair) {
        guard !ui.downloading else { return }
        ui.downloadingModel = .translation(.apple, pair: pair)
        ui.downloadNote = "翻訳用の言語データをダウンロード中…"
        ui.preparation = pair.appleConfiguration
    }
}

struct VoiceChoice: Identifiable {
    let id: String
    let name: String
}

private struct CaptionPanel: View {
    let listening: ListeningController
    let dub: YouTubeDub
    @ObservedObject var ui: PanelSettings

    var body: some View {
        let lines = dub.transcript.lines
        VStack(alignment: .leading, spacing: 10) {
            caption(ui.t("原文"), text: dub.active ? lines.map(\.source).joined(separator: "\n") : listening.source,
                    draft: dub.active ? "" : listening.draft)
            Divider()
            caption(ui.t("訳文"), text: dub.active ? lines.map(\.translation).joined(separator: "\n") : listening.translated, draft: "")
            if !dub.active, let median = listening.delay.percentile(0.5), let tail = listening.delay.percentile(0.95) {
                Text(ui.t("発話末尾から再生投入までの推定 · 中央値 {median} 秒 · P95 {tail} 秒 · {count} 区間",
                          ["median": ui.number(median, places: 2), "tail": ui.number(tail, places: 2),
                           "count": listening.delay.count.formatted(.number.locale(ui.interfaceLanguage.locale))]))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(16)
        .environment(\.layoutDirection, ui.interfaceLanguage.direction)
    }

    private func caption(_ label: String, text: String, draft: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.headline)
            ScrollView {
                VStack(alignment: .leading) {
                    Text(text.isEmpty && draft.isEmpty ? "—" : text).textSelection(.enabled)
                    if !draft.isEmpty { Text(draft).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
        }
    }
}
