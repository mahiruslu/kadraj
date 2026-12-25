import AppKit
import ImageIO
import KadrajCore
import SwiftUI

/// Keeps finished screenshots for a few days (only if turned on in Settings) and shows them.
@MainActor
final class HistoryController {
    private let history: CaptureHistory
    private let store: SettingsStore
    private let model = HistoryModel()
    private var window: NSWindow?
    var edit: (CGImage, CGFloat) -> Void = { _, _ in }
    var pin: (CGImage, CGFloat) -> Void = { _, _ in }

    init(store: SettingsStore) {
        self.store = store
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Kadraj")
        history = CaptureHistory(folder: support.appendingPathComponent("History", isDirectory: true))
        model.copy = { [weak self] item in self?.withImage(item) { CaptureOutput.copyToClipboard($0) } }
        model.edit = { [weak self] item in self?.withImage(item) { self?.edit($0, item.scale) } }
        model.pin = { [weak self] item in self?.withImage(item) { self?.pin($0, item.scale) } }
        model.delete = { [weak self] item in self?.change { try $0.remove(item) } }
        model.clear = { [weak self] in self?.confirmClear() }
    }

    func add(_ image: CGImage, scale: CGFloat) {
        guard store.settings.keepHistory else { return }
        let history = history, days = store.settings.historyDays
        Task {
            let error: (any Error)? = await Task.detached(priority: .utility) {
                do {
                    guard let png = ImageEncoder.data(for: image, format: .png) else { throw CocoaError(.fileWriteUnknown) }
                    try history.add(png: png, scale: scale)
                    history.prune(days: days)
                    return nil
                } catch { return error }
            }.value
            if let error { NSLog("Kadraj: history: \(error.localizedDescription)") }
            refresh()
        }
    }

    /// Also runs while the history is turned off, so what it holds still expires.
    func prune() {
        let history = history, days = store.settings.historyDays
        Task {
            await Task.detached(priority: .utility) { history.prune(days: days) }.value
            refresh()
        }
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: HistoryView(model: model, store: store)))
            window.title = String(localized: "Capture History")
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(CGSize(width: 720, height: 480))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        prune()
        refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func refresh() {
        if window != nil { model.items = history.items() }
    }

    private func change(_ body: (CaptureHistory) throws -> Void) {
        do { try body(history) } catch { NSAlert(error: error).runModal() }
        refresh()
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete all screenshots in the history?")
        alert.informativeText = String(localized: "Files you saved to your own folder are not affected.")
        alert.addButton(withTitle: String(localized: "Delete All")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { change { try $0.clear() } }
    }

    private func withImage(_ item: CaptureHistory.Item, _ body: (CGImage) -> Void) {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            NSSound.beep()
            return refresh() // expired or deleted meanwhile
        }
        body(image)
    }
}

@MainActor
private final class HistoryModel: ObservableObject {
    @Published var items: [CaptureHistory.Item] = []
    var copy: (CaptureHistory.Item) -> Void = { _ in }
    var edit: (CaptureHistory.Item) -> Void = { _ in }
    var pin: (CaptureHistory.Item) -> Void = { _ in }
    var delete: (CaptureHistory.Item) -> Void = { _ in }
    var clear: () -> Void = {}
}

private struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    @ObservedObject var store: SettingsStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Keep a history of screenshots", isOn: $store.settings.keepHistory)
                Spacer()
                Button("Delete All…") { model.clear() }.disabled(model.items.isEmpty)
            }
            .padding(12)
            Divider()
            if model.items.isEmpty {
                ContentUnavailableView {
                    Label("No screenshots yet", systemImage: "photo.on.rectangle.angled")
                } description: {
                    Text(store.settings.keepHistory
                        ? String(localized: "New screenshots appear here.")
                        : String(localized: "Turn the history on to find screenshots again. They stay on this Mac."))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 14) {
                        ForEach(model.items) { HistoryCell(item: $0, model: model) }
                    }
                    .padding(14)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 320)
    }
}

private struct HistoryCell: View {
    let item: CaptureHistory.Item
    let model: HistoryModel
    @State private var thumbnail: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Color.clear
                }
            }
            .frame(height: 120).frame(maxWidth: .infinity)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.edit(item) }
            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
            .accessibilityElement()
            .accessibilityLabel(Text(item.date, format: .dateTime))
            Text(item.date, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                button(String(localized: "Copy"), "doc.on.doc") { model.copy(item) }
                button(String(localized: "Edit"), "pencil.tip.crop.circle") { model.edit(item) }
                button(String(localized: "Pin"), "pin") { model.pin(item) }
                button(String(localized: "Delete"), "trash") { model.delete(item) }
            }
        }
        .task(id: item.id) {
            let url = item.url
            thumbnail = await Task.detached(priority: .utility) { Self.load(url) }.value
        }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 18) }
            .buttonStyle(.borderless).help(title).accessibilityLabel(Text(title))
    }

    nonisolated private static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
        ] as CFDictionary)
    }
}
