import AppKit
import AVKit
import KadrajCore
import SwiftUI

/// Plays a finished recording, cuts its beginning and end, and exports a GIF with chosen settings.
/// The original video is never changed.
@MainActor
final class RecordingEditorWindow: NSObject, NSWindowDelegate {
    private static var open: [URL: RecordingEditorWindow] = [:]
    private let url: URL
    private let window: NSWindow
    private let playerView = AVPlayerView()
    private let model = RecordingEditorModel()

    static func open(_ url: URL) {
        let editor = open[url] ?? RecordingEditorWindow(url)
        open[url] = editor
        NSApp.activate()
        editor.window.makeKeyAndOrderFront(nil)
    }

    private init(_ url: URL) {
        self.url = url
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 560),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 640, height: 400)
        window.delegate = self
        playerView.player = AVPlayer(url: url)
        playerView.controlsStyle = .inline
        model.trim = { [weak self] in self?.trim() }
        model.save = { [weak self] in self?.save() }
        model.exportGIF = { [weak self] in self?.exportGIF() }

        let controls = NSHostingView(rootView: RecordingEditorControls(model: model))
        controls.setContentHuggingPriority(.required, for: .vertical)
        let stack = NSStackView(views: [playerView, controls])
        stack.orientation = .vertical
        stack.spacing = 0
        for view in [playerView, controls] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        window.contentView = stack
        window.center()
    }

    func windowWillClose(_ notification: Notification) {
        playerView.player?.pause()
        Self.open[url] = nil
    }

    /// AVKit's own trimming controls, the same as in QuickTime Player.
    private func trim() {
        guard playerView.canBeginTrimming else { return NSSound.beep() }
        playerView.beginTrimming { [weak self] result in
            MainActor.assumeIsolated {
                guard result == .okButton, let self else { return }
                self.model.range = self.trimmedRange
            }
        }
    }

    private var trimmedRange: CMTimeRange? {
        guard let item = playerView.player?.currentItem, item.duration.isNumeric else { return nil }
        let start = item.reversePlaybackEndTime.isNumeric ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isNumeric ? item.forwardPlaybackEndTime : item.duration
        guard end > start, start > .zero || end < item.duration else { return nil }
        return CMTimeRange(start: start, end: end)
    }

    private func save() {
        guard let range = model.range else { return }
        run { [url] in try await VideoTrimmer.export(url, range: range) }
    }

    private func exportGIF() {
        let options = GIFExporter.Options(fps: model.fps, size: model.size, range: model.range)
        run { [url] in try await GIFExporter.export(url, options: options) }
    }

    private func run(_ work: @escaping @Sendable () async throws -> URL) {
        model.isBusy = true
        Task {
            defer { model.isBusy = false }
            do { NSWorkspace.shared.activateFileViewerSelecting([try await work()]) } catch {
                _ = await NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }
}

enum VideoTrimmer {
    /// Copies the samples without re-encoding into "<name> (2).mp4" next to the original.
    static func export(_ video: URL, range: CMTimeRange) async throws -> URL {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: video), presetName: AVAssetExportPresetPassthrough) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = FileNamer.uniqueURL(directory: video.deletingLastPathComponent(), fileName: video.lastPathComponent) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        session.outputURL = url
        session.outputFileType = .mp4
        session.timeRange = range
        await session.export()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw session.error ?? CocoaError(.fileWriteUnknown)
        }
        return url
    }
}

@MainActor
private final class RecordingEditorModel: ObservableObject {
    @Published var range: CMTimeRange?
    @Published var fps = 15.0
    @Published var size = 640
    @Published var isBusy = false
    var trim: () -> Void = {}
    var save: () -> Void = {}
    var exportGIF: () -> Void = {}
}

private struct RecordingEditorControls: View {
    @ObservedObject var model: RecordingEditorModel

    var body: some View {
        HStack(spacing: 10) {
            Button { model.trim() } label: { Label("Trim…", systemImage: "scissors") }
            Button("Save Trimmed Video") { model.save() }.disabled(model.range == nil)
            if model.isBusy { ProgressView().controlSize(.small) }
            Spacer()
            Picker("Frames per second", selection: $model.fps) {
                ForEach([10.0, 15, 20, 25], id: \.self) { Text(verbatim: "\(Int($0)) fps").tag($0) }
            }
            .labelsHidden().fixedSize()
            Picker("Size", selection: $model.size) {
                ForEach([480, 640, 960, 1280], id: \.self) { Text(verbatim: "\($0) px").tag($0) }
            }
            .labelsHidden().fixedSize()
            Button("Export GIF") { model.exportGIF() }
        }
        .disabled(model.isBusy)
        .padding(12)
    }
}
