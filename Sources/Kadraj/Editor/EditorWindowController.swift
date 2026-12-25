import AppKit
import KadrajCore
import SwiftUI

@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    /// One editor per capture: reopening the same capture brings its window forward.
    private static var open: [String: EditorWindowController] = [:]
    /// Pins an image, given its pixels per point (provided by AppDelegate).
    static var pin: (CGImage, CGFloat) -> Void = { _, _ in }
    /// Current capture settings (save folder, format), provided by AppDelegate.
    static var settings: () -> CaptureSettings = { .defaults(home: FileManager.default.homeDirectoryForCurrentUser) }

    let model: EditorModel
    private let window: NSWindow
    private let key: String
    private let canvas: AnnotationCanvasView
    /// The document the user chose not to save, so an update doesn't ask twice about it.
    private var discarded: AnnotationDocument?

    /// `scale`: pixels per point of the screen the image came from (1x captures show at full size).
    static func open(image: CGImage, sourceURL: URL?, scale: CGFloat = 2) {
        let key = sourceURL?.standardizedFileURL.path ?? "image-\(ObjectIdentifier(image).hashValue)"
        if let existing = open[key] {
            existing.show()
            return
        }
        let controller = EditorWindowController(image: image, sourceURL: sourceURL, scale: scale, key: key)
        open[key] = controller
        controller.show()
    }

    private init(image: CGImage, sourceURL: URL?, scale: CGFloat, key: String) {
        model = EditorModel(base: image, sourceURL: sourceURL, imageScale: scale)
        canvas = AnnotationCanvasView(model: model)
        self.key = key

        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let natural = CGSize(width: CGFloat(image.width) / scale + 48, height: CGFloat(image.height) / scale + 48 + 44)
        let size = CGSize(width: min(max(natural.width, 760), visible.width * 0.8),
                          height: min(max(natural.height, 480), visible.height * 0.8))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = sourceURL?.lastPathComponent ?? String(localized: "New Capture")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = CGSize(width: 640, height: 400)

        let toolbar = NSHostingView(rootView: EditorToolbar(model: model,
                                                            onCopy: { [weak self] in self?.copy() },
                                                            onSave: { [weak self] in self?.save() },
                                                            onPin: { [weak self] in
                                                                self?.canvas.commitText()
                                                                if let self, let image = self.model.render() {
                                                                    Self.pin(image, self.model.imageScale)
                                                                }
                                                            }))
        let stack = NSStackView(views: [toolbar, canvas])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        toolbar.setContentHuggingPriority(.required, for: .vertical)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toolbar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            canvas.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        window.contentView = stack
        canvas.onCommand = { [weak self] command in
            switch command {
            case .copy: self?.copy()
            case .save: self?.save()
            case .saveAs: self?.saveAs()
            }
        }
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.makeFirstResponder(canvas)
    }

    // MARK: Output

    func copy() {
        canvas.commitText()
        guard let image = model.render() else { return }
        CaptureOutput.copyToClipboard(image)
    }

    /// Overwrites the original capture (same format), or saves a new file to the capture folder.
    @discardableResult
    func save() -> Bool {
        canvas.commitText()
        guard let image = model.render() else { return false }
        do {
            if let url = model.sourceURL {
                try CaptureOutput.write(image, to: url)
                model.markSaved(at: url)
            } else {
                let url = try CaptureOutput.save(image, settings: Self.settings(), date: Date())
                model.markSaved(at: url)
                window.title = url.lastPathComponent
            }
            return true
        } catch {
            NSAlert(error: error).beginSheetModal(for: window)
            return false
        }
    }

    func saveAs() {
        canvas.commitText()
        guard let image = model.render() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = model.sourceURL?.lastPathComponent ?? "Kadraj.png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try CaptureOutput.write(image, to: url)
                self.model.markSaved(at: url)
                self.window.title = url.lastPathComponent
            } catch {
                NSAlert(error: error).beginSheetModal(for: self.window)
            }
        }
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitText()
        guard model.hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save your changes?")
        alert.informativeText = String(localized: "Your annotations will be lost if you don't save them.")
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Don't Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn:
            discarded = model.document
            return true
        default: return false
        }
    }

    /// Runs the unsaved-changes prompt for every open editor; false if the user cancelled.
    static func confirmCloseAll() -> Bool {
        for controller in open.values {
            controller.canvas.commitText()
            if controller.discarded == controller.model.document { continue } // already answered
            guard controller.windowShouldClose(controller.window) else {
                forgetDiscardedChanges()
                controller.show()
                return false
            }
        }
        return true
    }

    /// The app keeps running after all: unsaved changes must be asked about again.
    static func forgetDiscardedChanges() {
        for controller in open.values { controller.discarded = nil }
    }

    func windowWillClose(_ notification: Notification) {
        Self.open[key] = nil
    }
}
