import AppKit
import SwiftUI

/// The bar next to the recorded region: sound switches before the recording starts, then
/// pause, stop and discard. Like all Kadraj windows it isn't part of the video.
@MainActor
final class RecordingBar {
    let model: RecordingBarModel
    private let outline: NSPanel
    private let panel: NSPanel
    private let region: CGRect
    private let screen: NSScreen
    private var continuation: CheckedContinuation<Bool, Never>?

    init(region: CGRect, screen: NSScreen, model: RecordingBarModel) {
        self.model = model
        self.region = region
        self.screen = screen
        outline = HUDPanel.outline(around: region)
        panel = HUDPanel.controls(RecordingBarView(model: model), for: region, on: screen)
        outline.orderFrontRegardless()
        panel.orderFrontRegardless()
        model.start = { [weak self] in self?.finish(true) }
        model.cancel = { [weak self] in self?.finish(false) }
    }

    /// True once Record is pressed, false on Cancel.
    func waitForStart() async -> Bool {
        await withCheckedContinuation { continuation = $0 }
    }

    /// Record was pressed, or the record shortcut a second time.
    func finish(_ start: Bool) {
        continuation?.resume(returning: start)
        continuation = nil
    }

    func showRecording() {
        model.phase = .recording
        // The new buttons take a different width; measure once SwiftUI has updated.
        DispatchQueue.main.async { [self] in
            guard let view = panel.contentView else { return }
            panel.setContentSize(view.fittingSize)
            HUDPanel.place(panel, for: region, on: screen)
            panel.orderFrontRegardless()
        }
    }

    func hide() { panel.orderOut(nil) }

    func close() {
        finish(false)
        outline.orderOut(nil)
        panel.orderOut(nil)
    }
}

@MainActor
final class RecordingBarModel: ObservableObject {
    enum Phase { case ready, recording, paused }
    @Published var phase = Phase.ready
    @Published var systemAudio: Bool
    @Published var microphone: Bool
    let microphoneAvailable: Bool
    var elapsed: () -> String = { "" }
    var start: () -> Void = {}
    var cancel: () -> Void = {}
    var togglePause: () -> Void = {}
    var stop: () -> Void = {}
    var discard: () -> Void = {}

    init(systemAudio: Bool, microphone: Bool, microphoneAvailable: Bool) {
        self.systemAudio = systemAudio
        self.microphone = microphone && microphoneAvailable
        self.microphoneAvailable = microphoneAvailable
    }
}

private struct RecordingBarView: View {
    @ObservedObject var model: RecordingBarModel

    var body: some View {
        HStack(spacing: 10) {
            switch model.phase {
            case .ready:
                Toggle(isOn: $model.systemAudio) { Label("System Audio", systemImage: "speaker.wave.2.fill") }
                    .toggleStyle(.button)
                Toggle(isOn: $model.microphone) { Label("Microphone", systemImage: model.microphone ? "mic.fill" : "mic.slash.fill") }
                    .toggleStyle(.button)
                    .disabled(!model.microphoneAvailable)
                Button("Cancel") { model.cancel() }
                Button { model.start() } label: { Label("Record", systemImage: "record.circle") }
                    .buttonStyle(.borderedProminent).tint(.red)
            case .recording, .paused:
                let paused = model.phase == .paused
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    HStack(spacing: 6) {
                        Circle().fill(paused ? Color.orange : .red).frame(width: 9, height: 9)
                        Text(verbatim: model.elapsed()).monospacedDigit()
                    }
                }
                Button { model.togglePause() } label: {
                    Label(paused ? String(localized: "Resume") : String(localized: "Pause"), systemImage: paused ? "play.fill" : "pause.fill")
                }
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(.borderedProminent).tint(.red)
                Button { model.discard() } label: { Image(systemName: "trash") }
                    .help("Discard Recording").accessibilityLabel(Text("Discard Recording"))
            }
        }
        .fixedSize()
        .hudBackground()
    }
}
