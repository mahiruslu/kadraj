import AppKit
import KadrajCore
import SwiftUI

/// The region outline (click-through, so the content underneath can be scrolled) and a small
/// control panel with the stitched height, hints and Done / Cancel.
@MainActor
final class ScrollHUD {
    /// The HUD of the running scroll capture (⌥⇧S again finishes it).
    static weak var active: ScrollHUD?
    private let frame: NSPanel
    private let panel: NSPanel
    private let model = ScrollHUDModel()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(region: CGRect, screen: NSScreen) {
        frame = HUDPanel.outline(around: region)
        frame.orderFrontRegardless()
        panel = HUDPanel.controls(ScrollHUDView(model: model), for: region, on: screen)
        panel.orderFrontRegardless()

        model.done = { [weak self] in self?.finish(true) }
        model.cancel = { [weak self] in self?.finish(false) }
        Self.active = self
    }

    func waitForDecision() async -> Bool {
        await withCheckedContinuation { continuation = $0 }
    }

    func update(result: ScrollStitcher.AddResult, height: Int) {
        model.height = height
        switch result {
        // After a miss the next frames can only match again if the user goes back a little.
        case .noMatch: model.hint = String(localized: "Scroll back up a little, then continue slowly")
        case .limitReached:
            model.hint = String(localized: "Maximum height reached")
            finish(true)
        case .appended, .first: model.hint = nil
        case .unchanged: break
        }
    }

    /// Ends the session as if Done was pressed (e.g. the stream stopped by itself).
    func finishKeeping() { finish(true) }

    func setPreview(_ image: CGImage) {
        model.preview = NSImage(cgImage: image, size: .zero)
    }

    func close() {
        frame.orderOut(nil)
        panel.orderOut(nil)
    }

    private func finish(_ keep: Bool) {
        continuation?.resume(returning: keep)
        continuation = nil
    }
}

@MainActor
final class ScrollHUDModel: ObservableObject {
    @Published var height = 0
    @Published var hint: String?
    @Published var preview: NSImage?
    var done: () -> Void = {}
    var cancel: () -> Void = {}
}

private struct ScrollHUDView: View {
    @ObservedObject var model: ScrollHUDModel

    var body: some View {
        HStack(spacing: 12) {
            if let preview = model.preview {
                Image(nsImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 44, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.4), lineWidth: 1))
            } else {
                // Same footprint as the preview, so the panel is sized for it from the start
                // (otherwise the buttons get squeezed once the preview appears).
                Image(systemName: "arrow.down.doc").font(.system(size: 18)).foregroundStyle(.tint)
                    .frame(width: 44, height: 70)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Scroll the selected area down").font(.system(size: 13, weight: .semibold))
                Text(model.hint ?? (model.height > 0 ? "\(model.height) px" : String(localized: "Start scrolling")))
                    .font(.system(size: 12))
                    .foregroundStyle(model.hint == nil ? Color.secondary : Color.orange)
            }
            .frame(minWidth: 170, alignment: .leading)
            Button("Cancel") { model.cancel() }.fixedSize()
            Button("Done") { model.done() }.buttonStyle(.borderedProminent).fixedSize()
        }
        .hudBackground()
    }
}
