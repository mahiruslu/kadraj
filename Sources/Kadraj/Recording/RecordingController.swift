import AppKit
import AVFoundation
import CoreMedia
import KadrajCore

/// Owns the active recording, the menu bar indicator state and the result toast.
@MainActor
final class RecordingController {
    private var session: RecordingSession?
    private var overlay: RecordingOverlay?
    private(set) var startedAt: Date?
    private let toast: ResultToastController
    private let settings: () -> CaptureSettings
    private let updateSettings: ((inout CaptureSettings) -> Void) -> Void
    private var bar: RecordingBar?
    private var pausedAt: Date?
    private var pausedTime: TimeInterval = 0
    var onStateChange: (Bool) -> Void = { _ in }

    init(toast: ResultToastController, settings: @escaping () -> CaptureSettings,
         updateSettings: @escaping ((inout CaptureSettings) -> Void) -> Void) {
        self.toast = toast
        self.settings = settings
        self.updateSettings = updateSettings
    }

    var isRecording: Bool { session != nil }
    var isPaused: Bool { pausedAt != nil }
    /// Stopped recordings whose file is still being written, by file.
    private var finalizing: [URL: Task<Void, Never>] = [:]
    /// Quitting now would lose or damage a video: one is running or still being written.
    var hasUnfinishedFile: Bool { isRecording || !finalizing.isEmpty }

    var elapsedText: String {
        guard let startedAt else { return "" }
        let s = max(0, Int((pausedAt ?? Date()).timeIntervalSince(startedAt) - pausedTime))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// The record shortcut pressed again while the bar waits for Record.
    func startNow() { bar?.finish(true) }

    /// Shows the bar and the countdown (if turned on), then records. Returns without recording if
    /// the user cancels either.
    func start(region: CGRect, screen: NSScreen) async throws {
        var settings = settings()
        if settings.showRecordingControls {
            let microphoneAvailable = if #available(macOS 15.0, *) { true } else { false }
            let model = RecordingBarModel(systemAudio: settings.recordSystemAudio, microphone: settings.recordMicrophone,
                                          microphoneAvailable: microphoneAvailable)
            model.elapsed = { [weak self] in self?.elapsedText ?? "" }
            model.togglePause = { [weak self] in self?.togglePause() }
            model.stop = { [weak self] in self?.stop() }
            model.discard = { [weak self] in self?.confirmDiscard() }
            let bar = RecordingBar(region: region, screen: screen, model: model)
            self.bar = bar
            guard await bar.waitForStart() else { return closeBar() }
            bar.hide()
            settings.recordSystemAudio = model.systemAudio
            if microphoneAvailable { settings.recordMicrophone = model.microphone }
            updateSettings { [settings] stored in // the choice is remembered for the next recording
                stored.recordSystemAudio = settings.recordSystemAudio
                stored.recordMicrophone = settings.recordMicrophone
            }
        }
        do {
            if settings.recordingCountdown, !(await Countdown.run(seconds: 3, on: screen)) { return closeBar() }
            try await startSession(region: region, screen: screen, settings: settings)
        } catch {
            closeBar()
            throw error
        }
        bar?.showRecording()
    }

    private func closeBar() {
        bar?.close()
        bar = nil
    }

    func togglePause() {
        guard let session else { return }
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        if let since = pausedAt {
            pausedTime += Date().timeIntervalSince(since)
            pausedAt = nil
        } else {
            pausedAt = Date()
        }
        session.setPaused(isPaused, at: time)
        bar?.model.phase = isPaused ? .paused : .recording
    }

    /// Asks first (paused meanwhile), then throws the recording away.
    func confirmDiscard() {
        guard let session else { return }
        let wasPaused = isPaused
        if !wasPaused { togglePause() }
        let alert = NSAlert()
        alert.messageText = String(localized: "Discard this recording?")
        alert.informativeText = String(localized: "The video will be deleted.")
        alert.addButton(withTitle: String(localized: "Discard")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        let discard = alert.runModal() == .alertFirstButtonReturn
        guard self.session === session else { return } // stopped by itself meanwhile
        if discard {
            reset()
            finalizing[session.url] = Task {
                await session.discard()
                finalizing[session.url] = nil
            }
        } else if !wasPaused {
            togglePause()
        }
    }

    /// Back to idle; the caller takes care of the session that was running.
    private func reset() {
        overlay?.close()
        overlay = nil
        closeBar()
        session = nil
        startedAt = nil
        pausedAt = nil
        onStateChange(false)
    }

    private func startSession(region: CGRect, screen: NSScreen, settings: CaptureSettings) async throws {
        try FileManager.default.createDirectory(at: settings.saveDirectory, withIntermediateDirectories: true)
        let name = FileNamer.fileName(date: Date(), ext: "mp4", prefix: String(localized: "Kadraj Recording"))
        let url = FileNamer.uniqueURL(directory: settings.saveDirectory, fileName: name) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        let audio = await audioOptions(settings)
        // Shown before the stream starts: ScreenCaptureKit must see the window to include it.
        let overlay = makeOverlay(region: region, settings: settings)
        let session: RecordingSession
        do {
            session = try await RecordingSession.start(region: region, screen: screen, url: url, audio: audio,
                                                       includingWindow: overlay?.windowID) { [weak self] in
                Task { @MainActor in
                    // Only stop if this is still the current recording (identified by its file).
                    if let self, self.session?.url == url { self.stop() }
                }
            }
        } catch {
            overlay?.close()
            throw error
        }
        self.overlay = overlay
        self.session = session
        startedAt = Date()
        pausedTime = 0
        pausedAt = nil
        onStateChange(true)
    }

    private static let microphoneNoticeKey = "toldMicrophoneIsOff"
    private static let accessibilityAskedKey = "askedAccessibilityForShortcuts"

    /// Click rings and shortcut badges, if turned on. macOS is asked for Accessibility access
    /// (needed to see key presses) once; until it is granted only clicks are shown.
    private func makeOverlay(region: CGRect, settings: CaptureSettings) -> RecordingOverlay? {
        guard settings.highlightClicks || settings.showKeystrokes else { return nil }
        var keys = false
        if settings.showKeystrokes {
            let asked = UserDefaults.standard.bool(forKey: Self.accessibilityAskedKey)
            keys = RecordingOverlay.canShowKeys(prompt: !asked)
            UserDefaults.standard.set(true, forKey: Self.accessibilityAskedKey)
        }
        guard settings.highlightClicks || keys else { return nil }
        return RecordingOverlay(region: region, clicks: settings.highlightClicks, keys: keys)
    }

    /// The sound to record. A refused microphone doesn't block the recording: it goes ahead
    /// without it and says how to allow it.
    private func audioOptions(_ settings: CaptureSettings) async -> RecordingAudio {
        var audio = RecordingAudio(system: settings.recordSystemAudio)
        guard settings.recordMicrophone, #available(macOS 15.0, *) else { return audio }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: audio.microphone = true
        case .notDetermined: audio.microphone = await AVCaptureDevice.requestAccess(for: .audio)
        default: audio.microphone = false
        }
        // Told once: with the microphone on by default, a deliberate "Don't Allow" shouldn't
        // be followed by a toast on every recording.
        if !audio.microphone, !UserDefaults.standard.bool(forKey: Self.microphoneNoticeKey) {
            UserDefaults.standard.set(true, forKey: Self.microphoneNoticeKey)
            toast.show(symbol: "mic.slash", title: String(localized: "Recording without the microphone"),
                       detail: String(localized: "Allow Kadraj in System Settings → Privacy & Security → Microphone."),
                       actions: [ToastAction(title: String(localized: "Open System Settings")) {
                           NSWorkspace.shared.open(SystemSettingsLink.microphone)
                       }])
        }
        return audio
    }

    /// Stops and returns once every file is complete, including one stopped earlier (used when
    /// quitting, so the MP4 stays playable).
    func stopAndWait() async {
        stop()
        while let task = finalizing.values.first { await task.value }
    }

    func stop() {
        guard let session else { return }
        let endTime = CMClockGetTime(CMClockGetHostTimeClock()) // before any await
        let elapsed = elapsedText
        reset()
        let file = session.url
        finalizing[file] = Task {
            defer { finalizing[file] = nil }
            do {
                let url = try await session.stop(endTime: endTime)
                showResult(url, elapsed: elapsed)
            } catch {
                RecognitionOutput.showError(error.localizedDescription, toast: toast)
            }
        }
    }

    private func showResult(_ url: URL, elapsed: String) {
        CaptureSound.play(if: settings().playCaptureSound)
        toast.show(symbol: "record.circle", title: String(localized: "Recording saved (\(elapsed))"), detail: url.lastPathComponent, actions: [
            ToastAction(title: String(localized: "Open")) { NSWorkspace.shared.open(url) },
            ToastAction(title: String(localized: "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            ToastAction(title: String(localized: "Trim…")) { RecordingEditorWindow.open(url) },
            ToastAction(title: String(localized: "Convert to GIF")) { [weak self] in self?.exportGIF(url) },
        ])
    }

    private func exportGIF(_ url: URL) {
        toast.show(symbol: "photo.stack", title: String(localized: "Preparing GIF…"), detail: url.lastPathComponent, sticky: true)
        Task {
            do {
                let gif = try await GIFExporter.export(url)
                toast.show(symbol: "photo.stack", title: String(localized: "GIF ready"), detail: gif.lastPathComponent, actions: [
                    ToastAction(title: String(localized: "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([gif]) },
                ])
            } catch {
                NSLog("Kadraj: GIF export failed: \(error)")
                RecognitionOutput.showError(error.localizedDescription, toast: toast)
            }
        }
    }
}
