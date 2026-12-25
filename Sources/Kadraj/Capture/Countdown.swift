import AppKit
import SwiftUI

/// Counts down at the bottom of the screen, e.g. to open a menu before it is captured.
@MainActor
final class Countdown {
    /// The running countdown; a capture shortcut pressed meanwhile cancels it.
    private(set) static var active: Countdown?
    private let model = CountdownModel()
    private var task: Task<Bool, Never>?

    /// False if it was cancelled.
    static func run(seconds: Int, on screen: NSScreen?) async -> Bool {
        guard seconds > 0, let screen = screen ?? NSScreen.main else { return true }
        let countdown = Countdown()
        active = countdown
        defer { active = nil }
        return await countdown.run(seconds, on: screen)
    }

    func cancel() { task?.cancel() }

    private func run(_ seconds: Int, on screen: NSScreen) async -> Bool {
        model.remaining = seconds
        model.cancel = { [weak self] in self?.cancel() }
        let area = screen.visibleFrame
        let panel = HUDPanel.controls(CountdownView(model: model), for: CGRect(x: area.midX, y: area.minY, width: 0, height: 0), on: screen)
        panel.level = .popUpMenu // stays visible next to an open menu
        panel.setFrameOrigin(CGPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 40))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let task = Task { [model] in
            while model.remaining > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return false }
                model.remaining -= 1
            }
            return true
        }
        self.task = task
        return await task.value
    }
}

@MainActor
private final class CountdownModel: ObservableObject {
    @Published var remaining = 0
    var cancel: () -> Void = {}
}

private struct CountdownView: View {
    @ObservedObject var model: CountdownModel

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: "\(model.remaining)")
                .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                .frame(width: 50)
                .accessibilityLabel(Text(String(localized: "Seconds left: \(model.remaining)")))
            Button("Cancel") { model.cancel() }.fixedSize()
        }
        .hudBackground()
    }
}
