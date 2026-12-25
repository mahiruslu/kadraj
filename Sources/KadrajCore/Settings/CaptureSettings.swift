import Foundation

public struct CaptureSettings: Codable, Equatable, Sendable {
    public var saveDirectory: URL
    public var format: ImageFormat
    public var saveToFile: Bool
    public var copyToClipboard: Bool
    public var showQuickAccess: Bool
    public var includeWindowShadow: Bool
    public var showLoupe: Bool
    /// false: the selection stays after release and is confirmed with Return / double-click (iShot style).
    public var captureOnRelease: Bool
    public var hotkeys: [HotkeyAction: Hotkey]
    /// Vision language codes in priority order.
    public var ocrLanguages: [String]
    public var colorFormat: ColorFormat
    /// false: no menu bar icon; reopening Kadraj (Finder, Spotlight) shows the settings.
    public var showMenuBarIcon: Bool
    /// Looks for a new version once a day (a single GitHub API request) and only speaks up if there is one.
    public var checkForUpdatesAutomatically: Bool
    /// Screen recordings: the Mac's sound output, and the microphone (macOS 15+), as AAC tracks.
    public var recordSystemAudio: Bool
    public var recordMicrophone: Bool
    /// The system "screen capture" sound when a screenshot is taken or a recording is saved.
    public var playCaptureSound: Bool
    /// Screen recordings: a ring where the mouse is clicked, and the keyboard shortcuts pressed.
    public var highlightClicks: Bool
    public var showKeystrokes: Bool
    /// File name of screenshots; `{date}` and `{time}` are filled in.
    public var fileNameTemplate: String
    /// JPEG and HEIC quality, 0…1.
    public var imageQuality: Double
    /// Keeps a copy of every screenshot for `historyDays` days (off: nothing extra is stored).
    public var keepHistory: Bool
    /// Days a screenshot stays in the history.
    public var historyDays: Int
    /// Shows a bar with sound switches before a recording, and pause / stop during it.
    public var showRecordingControls: Bool
    /// Counts down from three before a recording starts.
    public var recordingCountdown: Bool

    public static func defaults(home: URL) -> CaptureSettings {
        CaptureSettings(
            saveDirectory: home.appendingPathComponent("Pictures/Kadraj", isDirectory: true),
            format: .png,
            saveToFile: true,
            copyToClipboard: true,
            showQuickAccess: true,
            includeWindowShadow: true,
            showLoupe: true,
            captureOnRelease: false,
            hotkeys: Hotkey.defaults,
            ocrLanguages: ["tr-TR", "en-US"],
            colorFormat: .hex,
            showMenuBarIcon: true,
            checkForUpdatesAutomatically: true,
            recordSystemAudio: true,
            recordMicrophone: true,
            playCaptureSound: true,
            highlightClicks: false,
            showKeystrokes: false
        )
    }

    public init(saveDirectory: URL, format: ImageFormat, saveToFile: Bool, copyToClipboard: Bool,
                showQuickAccess: Bool, includeWindowShadow: Bool, showLoupe: Bool,
                captureOnRelease: Bool, hotkeys: [HotkeyAction: Hotkey], ocrLanguages: [String],
                colorFormat: ColorFormat, showMenuBarIcon: Bool = true,
                checkForUpdatesAutomatically: Bool = true, recordSystemAudio: Bool = true,
                recordMicrophone: Bool = true, playCaptureSound: Bool = true,
                highlightClicks: Bool = false, showKeystrokes: Bool = false,
                fileNameTemplate: String = FileNamer.defaultTemplate, imageQuality: Double = 0.9,
                keepHistory: Bool = false, historyDays: Int = 7,
                showRecordingControls: Bool = true, recordingCountdown: Bool = true) {
        self.saveDirectory = saveDirectory
        self.format = format
        self.saveToFile = saveToFile
        self.copyToClipboard = copyToClipboard
        self.showQuickAccess = showQuickAccess
        self.includeWindowShadow = includeWindowShadow
        self.showLoupe = showLoupe
        self.captureOnRelease = captureOnRelease
        self.hotkeys = hotkeys
        self.ocrLanguages = ocrLanguages
        self.colorFormat = colorFormat
        self.showMenuBarIcon = showMenuBarIcon
        self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
        self.recordSystemAudio = recordSystemAudio
        self.recordMicrophone = recordMicrophone
        self.playCaptureSound = playCaptureSound
        self.highlightClicks = highlightClicks
        self.showKeystrokes = showKeystrokes
        self.fileNameTemplate = fileNameTemplate
        self.imageQuality = imageQuality
        self.keepHistory = keepHistory
        self.historyDays = historyDays
        self.showRecordingControls = showRecordingControls
        self.recordingCountdown = recordingCountdown
    }

    /// Decodes stored settings; keys missing from older versions fall back to defaults.
    public static func decode(_ data: Data, home: URL) throws -> CaptureSettings {
        let decoder = JSONDecoder()
        decoder.userInfo[.kadrajHome] = home
        return try decoder.decode(CaptureSettings.self, from: data)
    }

    private enum CodingKeys: String, CodingKey {
        case saveDirectory, format, saveToFile, copyToClipboard, showQuickAccess,
             includeWindowShadow, showLoupe, captureOnRelease, hotkeys, ocrLanguages, colorFormat,
             showMenuBarIcon, checkForUpdatesAutomatically, recordSystemAudio, recordMicrophone,
             playCaptureSound, highlightClicks, showKeystrokes, fileNameTemplate, imageQuality,
             keepHistory, historyDays, showRecordingControls, recordingCountdown
    }

    public init(from decoder: Decoder) throws {
        let home = decoder.userInfo[.kadrajHome] as? URL ?? FileManager.default.homeDirectoryForCurrentUser
        let d = CaptureSettings.defaults(home: home)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        saveDirectory = try c.decodeIfPresent(URL.self, forKey: .saveDirectory) ?? d.saveDirectory
        format = (try? c.decodeIfPresent(ImageFormat.self, forKey: .format)) ?? d.format
        saveToFile = try c.decodeIfPresent(Bool.self, forKey: .saveToFile) ?? d.saveToFile
        copyToClipboard = try c.decodeIfPresent(Bool.self, forKey: .copyToClipboard) ?? d.copyToClipboard
        showQuickAccess = try c.decodeIfPresent(Bool.self, forKey: .showQuickAccess) ?? d.showQuickAccess
        includeWindowShadow = try c.decodeIfPresent(Bool.self, forKey: .includeWindowShadow) ?? d.includeWindowShadow
        showLoupe = try c.decodeIfPresent(Bool.self, forKey: .showLoupe) ?? d.showLoupe
        captureOnRelease = try c.decodeIfPresent(Bool.self, forKey: .captureOnRelease) ?? d.captureOnRelease
        // Stored null = cleared by the user; absent = action added in a later version → default.
        // Keys are decoded as strings so an action from a newer version (after a downgrade)
        // doesn't discard every stored shortcut.
        let raw = (try? c.decodeIfPresent([String: Hotkey?].self, forKey: .hotkeys)) ?? [:]
        var stored: [HotkeyAction: Hotkey?] = [:]
        for (key, value) in raw { if let action = HotkeyAction(rawValue: key) { stored[action] = value } }
        var merged: [HotkeyAction: Hotkey] = [:]
        for (action, value) in stored { if let value { merged[action] = value } }
        // New actions get their default only if the user hasn't already put that combo elsewhere.
        for (action, hotkey) in d.hotkeys where stored[action] == nil && !merged.values.contains(hotkey) {
            merged[action] = hotkey
        }
        hotkeys = merged
        let languages = (try? c.decodeIfPresent([String].self, forKey: .ocrLanguages)) ?? nil
        ocrLanguages = (languages?.isEmpty == false ? languages : nil) ?? d.ocrLanguages
        colorFormat = (try? c.decodeIfPresent(ColorFormat.self, forKey: .colorFormat)) ?? nil ?? d.colorFormat
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? d.showMenuBarIcon
        checkForUpdatesAutomatically = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdatesAutomatically)
            ?? d.checkForUpdatesAutomatically
        recordSystemAudio = try c.decodeIfPresent(Bool.self, forKey: .recordSystemAudio) ?? d.recordSystemAudio
        recordMicrophone = try c.decodeIfPresent(Bool.self, forKey: .recordMicrophone) ?? d.recordMicrophone
        playCaptureSound = try c.decodeIfPresent(Bool.self, forKey: .playCaptureSound) ?? d.playCaptureSound
        highlightClicks = try c.decodeIfPresent(Bool.self, forKey: .highlightClicks) ?? d.highlightClicks
        showKeystrokes = try c.decodeIfPresent(Bool.self, forKey: .showKeystrokes) ?? d.showKeystrokes
        fileNameTemplate = try c.decodeIfPresent(String.self, forKey: .fileNameTemplate) ?? d.fileNameTemplate
        imageQuality = try c.decodeIfPresent(Double.self, forKey: .imageQuality) ?? d.imageQuality
        keepHistory = try c.decodeIfPresent(Bool.self, forKey: .keepHistory) ?? d.keepHistory
        historyDays = try c.decodeIfPresent(Int.self, forKey: .historyDays) ?? d.historyDays
        showRecordingControls = try c.decodeIfPresent(Bool.self, forKey: .showRecordingControls) ?? d.showRecordingControls
        recordingCountdown = try c.decodeIfPresent(Bool.self, forKey: .recordingCountdown) ?? d.recordingCountdown
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(saveDirectory, forKey: .saveDirectory)
        try c.encode(format, forKey: .format)
        try c.encode(saveToFile, forKey: .saveToFile)
        try c.encode(copyToClipboard, forKey: .copyToClipboard)
        try c.encode(showQuickAccess, forKey: .showQuickAccess)
        try c.encode(includeWindowShadow, forKey: .includeWindowShadow)
        try c.encode(showLoupe, forKey: .showLoupe)
        try c.encode(captureOnRelease, forKey: .captureOnRelease)
        // Write every known action so a cleared shortcut is stored as null, not as "missing".
        var all: [HotkeyAction: Hotkey?] = [:]
        for action in HotkeyAction.allCases { all[action] = .some(hotkeys[action]) }
        try c.encode(all, forKey: .hotkeys)
        try c.encode(ocrLanguages, forKey: .ocrLanguages)
        try c.encode(colorFormat, forKey: .colorFormat)
        try c.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
        try c.encode(checkForUpdatesAutomatically, forKey: .checkForUpdatesAutomatically)
        try c.encode(recordSystemAudio, forKey: .recordSystemAudio)
        try c.encode(recordMicrophone, forKey: .recordMicrophone)
        try c.encode(playCaptureSound, forKey: .playCaptureSound)
        try c.encode(highlightClicks, forKey: .highlightClicks)
        try c.encode(showKeystrokes, forKey: .showKeystrokes)
        try c.encode(fileNameTemplate, forKey: .fileNameTemplate)
        try c.encode(imageQuality, forKey: .imageQuality)
        try c.encode(keepHistory, forKey: .keepHistory)
        try c.encode(historyDays, forKey: .historyDays)
        try c.encode(showRecordingControls, forKey: .showRecordingControls)
        try c.encode(recordingCountdown, forKey: .recordingCountdown)
    }
}

public extension CodingUserInfoKey {
    static let kadrajHome = CodingUserInfoKey(rawValue: "kadrajHome")!
}
