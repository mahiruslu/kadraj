import AppKit
import Combine
import KadrajCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore()
    private let hotkeys = HotkeyCenter()
    private let hotkeyStatus = HotkeyStatus()
    private let onboarding = OnboardingWindowController()
    private let quickAccess = QuickAccessController()
    private let toast = ResultToastController()
    private let pins = PinController()
    private var recorder: RecordingController?
    private lazy var history = HistoryController(store: settingsStore)
    private lazy var updater = Updater(toast: toast, isRecording: { [weak self] in self?.recorder?.isRecording ?? false })
    private var statusMenu: StatusMenu?
    private var coordinator: CaptureCoordinator?
    private var settingsWindow: SettingsWindowController?
    private var cancellables: Set<AnyCancellable> = []
    private var updateTimer: Timer?
    private var terminationSignal: DispatchSourceSignal?
    /// URLs that launched the app can arrive before setup is done; they run right after it.
    private var pendingURLs: [URL] = []
    private var isReady = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()
        Task.detached { Updater.sweepLeftovers() }
        QuickAccessModel.removeDragFiles()
        handleTerminationSignal()
        // Load the OCR model now: a cold first recognition can take tens of seconds.
        let ocrLanguages = settingsStore.settings.ocrLanguages
        Task { await TextRecognizer.prewarm(languages: ocrLanguages) }
        let coordinator = CaptureCoordinator(
            settingsStore: settingsStore,
            onPermissionMissing: { [onboarding] in onboarding.show() },
            onResult: { [settingsStore, quickAccess] result in
                let s = settingsStore.settings
                // With every output turned off the capture would vanish: show Quick Access anyway.
                if s.showQuickAccess || result.error != nil || (!s.saveToFile && !s.copyToClipboard) {
                    quickAccess.show(result)
                }
            },
            toast: toast)
        self.coordinator = coordinator
        coordinator.openEditor = { image, scale in EditorWindowController.open(image: image, sourceURL: nil, scale: scale) }
        coordinator.pin = { [pins] image, scale in
            pins.pin(image, pointSize: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        }
        let recorder = RecordingController(toast: toast, settings: { [settingsStore] in settingsStore.settings },
                                           updateSettings: { [settingsStore] change in change(&settingsStore.settings) })
        self.recorder = recorder
        coordinator.startRecording = { rect, screen in try await recorder.start(region: rect, screen: screen) }
        EditorWindowController.settings = { [settingsStore] in settingsStore.settings }
        coordinator.onScreenshot = { [history] image, scale in history.add(image, scale: scale) }
        history.edit = { image, scale in EditorWindowController.open(image: image, sourceURL: nil, scale: scale) }
        history.pin = { [pins] image, scale in
            pins.pin(image, pointSize: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        }
        history.prune()
        quickAccess.pin = { [pins] result in pins.pin(result.image, pointSize: result.pointSize) }
        EditorWindowController.pin = { [pins] image, scale in
            pins.pin(image, pointSize: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        }
        pins.onEdit = { image, scale in EditorWindowController.open(image: image, sourceURL: nil, scale: scale) }
        quickAccess.edit = { result in
            EditorWindowController.open(image: result.image, sourceURL: result.fileURL, scale: result.scale)
        }
        quickAccess.recognizeText = { [settingsStore, toast] image in
            Task {
                do {
                    let languages = settingsStore.settings.ocrLanguages
                    let text = try await RecognitionOutput.withProgress(toast: toast) {
                        try await TextRecognizer.recognize(image, languages: languages)
                    }
                    RecognitionOutput.handleText(text, toast: toast)
                } catch {
                    RecognitionOutput.showError(error.localizedDescription, toast: toast)
                }
            }
        }
        pins.onCopyText = quickAccess.recognizeText

        let settingsWindow = SettingsWindowController(
            store: settingsStore, status: hotkeyStatus,
            onRecordingChange: { [weak self] recording in
                // Don't trigger captures while the user is typing a new shortcut.
                if recording { self?.hotkeys.unregisterAll() } else { self?.registerHotkeys() }
            })
        self.settingsWindow = settingsWindow

        statusMenu = StatusMenu(
            appInfo: AppInfo(infoDictionary: Bundle.main.infoDictionary),
            settingsStore: settingsStore,
            actions: .init(
                capture: { [weak self] in self?.startCapture($0, delay: $1) },
                openHistory: { [history] in history.show() },
                openFile: { EditorWindowController.chooseFile() },
                openOnboarding: { [onboarding] in onboarding.show() },
                openSettings: { settingsWindow.show() },
                pinClipboard: { [pins] in
                    if let nsImage = NSImage(pasteboard: .general),
                       let image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        pins.pin(image, pointSize: nsImage.size)
                    }
                },
                makePinsInteractive: { [pins] in pins.makeAllInteractive() },
                closeAllPins: { [pins] in pins.closeAll() },
                pinState: { [pins] in (pins.hasPins, pins.hasClickThroughPins) },
                recordingState: { (recorder.isRecording, recorder.isPaused, recorder.elapsedText) },
                togglePause: { recorder.togglePause() },
                discardRecording: { recorder.confirmDiscard() },
                stopRecording: { recorder.stop() },
                checkForUpdates: { [weak self] in self?.updater.check() }))
        recorder.onStateChange = { [weak self] on in self?.statusMenu?.setRecording(on) }
        settingsStore.$settings
            .map(\.showMenuBarIcon)
            .removeDuplicates()
            .sink { [weak self] visible in self?.statusMenu?.setIconVisible(visible) }
            .store(in: &cancellables)

        registerHotkeys()
        settingsStore.$settings
            .map(\.hotkeys)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                // @Published emits before the value is stored; register on the next turn.
                DispatchQueue.main.async { self?.registerHotkeys() }
            }
            .store(in: &cancellables)

        if ScreenCapturePermission.status == .notGranted {
            onboarding.show()
        }

        // Daily background update check: shortly after launch, then looked at every hour
        // (it only runs once a day; the hourly look also covers a Mac that slept through it).
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.checkForUpdatesIfDue() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkForUpdatesIfDue()
                self?.history.prune()
            }
        }

        isReady = true
        pendingURLs.forEach(handle)
        pendingURLs.removeAll()
    }

    /// The install script ends a running Kadraj with SIGTERM: finish the video before exiting.
    /// No questions are asked, since nobody may be there to answer them.
    private func handleTerminationSignal() {
        signal(SIGTERM, SIG_IGN) // otherwise the default action ends the process first
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                await self?.recorder?.stopAndWait()
                QuickAccessModel.removeDragFiles()
                exit(0)
            }
        }
        source.resume()
        terminationSignal = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        QuickAccessModel.removeDragFiles()
    }

    private func checkForUpdatesIfDue() {
        updater.checkAutomaticallyIfDue(enabled: settingsStore.settings.checkForUpdatesAutomatically)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard EditorWindowController.confirmCloseAll() else { return .terminateCancel }
        guard let recorder, recorder.hasUnfinishedFile else { return .terminateNow }
        // Finalize the recording first; an unfinished MP4 has no index and won't play.
        Task {
            await recorder.stopAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Opening Kadraj again (Finder, Spotlight, Launchpad) shows the settings: the only way in
    /// when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow?.show()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard isReady else { return pendingURLs.append(contentsOf: urls) }
        urls.forEach(handle)
    }

    /// kadraj://capture/<mode>[?delay=seconds], kadraj://settings, kadraj://history, or a file to edit
    private func handle(_ url: URL) {
        if url.isFileURL { return EditorWindowController.openFile(url) }
        if url.scheme == "kadraj", url.host == "history" { return history.show() }
        if url.scheme == "kadraj", url.host == "settings" {
            settingsWindow?.show()
            return
        }
        if url.scheme == "kadraj", url.host == "check-updates" {
            updater.check()
            return
        }
        guard url.scheme == "kadraj", url.host == "capture",
              let mode = CaptureMode(rawValue: url.lastPathComponent) else {
            NSLog("Kadraj: unsupported URL \(url.absoluteString)")
            return
        }
        let delay = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "delay" }?.value.flatMap(Int.init)
        startCapture(mode, delay: min(max(delay ?? 0, 0), 60))
    }

    /// Takes a screenshot for a Shortcuts action.
    func capture(_ mode: CaptureMode) async throws -> CGImage? {
        guard let coordinator, recorder?.isRecording != true else { throw CaptureError.busy }
        return try await coordinator.capture(mode)
    }

    var ocrLanguages: [String] { settingsStore.settings.ocrLanguages }

    /// Single entry point for menu, shortcuts and URLs: the record action toggles, and nothing
    /// else starts while a recording is running.
    private func startCapture(_ mode: CaptureMode, delay: Int = 0) {
        if let countdown = Countdown.active { return countdown.cancel() }
        if let recorder, recorder.isRecording {
            if mode == .record { recorder.stop() } else { NSSound.beep() }
            return
        }
        // ⌥⇧S again during a scroll capture means Done.
        if mode == .scroll, coordinator?.isBusy == true, let hud = ScrollHUD.active {
            hud.finishKeeping()
            return
        }
        if mode == .record, coordinator?.isBusy == true { recorder?.startNow(); return }
        if mode == .color {
            if coordinator?.isBusy == true { NSSound.beep() } else { pickColor() }
            return
        }
        coordinator?.start(mode, delay: delay)
    }

    /// System color sampler (no permission needed); the color is copied in the chosen format.
    private func pickColor() {
        NSColorSampler().show { [weak self] color in
            guard let rgb = color?.usingColorSpace(.sRGB) else { return }
            let (r, g, b) = (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
            // AppKit calls the sampler handler on the main thread.
            MainActor.assumeIsolated {
                guard let self else { return }
                let text = ColorFormatter.string(red: r, green: g, blue: b, format: self.settingsStore.settings.colorFormat)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.toast.show(symbol: "eyedropper", title: String(localized: "Color copied"), detail: text)
            }
        }
    }

    private func registerHotkeys() {
        let result = hotkeys.register(settingsStore.settings.hotkeys) { [weak self] action in
            self?.perform(action)
        }
        hotkeyStatus.unavailable = Set(result.filter { !$0.value }.keys)
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case .captureArea: startCapture(.area)
        case .captureWindow: startCapture(.window)
        case .captureFullscreen: startCapture(.fullscreen)
        case .scrollCapture: startCapture(.scroll)
        case .recordScreen: startCapture(.record)
        case .recognizeText: startCapture(.text)
        case .readQRCode: startCapture(.qr)
        case .pickColor: startCapture(.color)
        case .ruler: startCapture(.ruler)
        case .repeatArea: startCapture(.repeatArea)
        case .showHistory: history.show()
        }
    }
}

extension AppDelegate {
    /// A minimal main menu. The menu bar isn't shown for this accessory app, but its Edit
    /// items give text fields (editor text, settings) the standard ⌘X/⌘C/⌘V/⌘A/⌘Z.
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Kadraj", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
