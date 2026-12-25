import AppKit
import KadrajCore

enum EditorTool: String, CaseIterable {
    case select, arrow, line, rectangle, ellipse, pen, highlighter, text, step, blur, pixelate, redact, crop

    var title: String {
        switch self {
        case .select: String(localized: "Select")
        case .arrow: String(localized: "Arrow")
        case .line: String(localized: "Line")
        case .rectangle: String(localized: "Rectangle")
        case .ellipse: String(localized: "Ellipse")
        case .pen: String(localized: "Pen")
        case .highlighter: String(localized: "Highlighter")
        case .text: String(localized: "Text")
        case .step: String(localized: "Numbered Step")
        case .blur: String(localized: "Blur")
        case .pixelate: String(localized: "Pixelate")
        case .redact: String(localized: "Redact")
        case .crop: String(localized: "Crop")
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .text: "textformat"
        case .step: "1.circle"
        case .blur: "drop"
        case .pixelate: "squareshape.split.3x3"
        case .redact: "rectangle.inset.filled"
        case .crop: "crop"
        }
    }

    /// Single-key shortcut (no modifiers).
    var shortcut: Character {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "o"
        case .pen: "p"
        case .highlighter: "h"
        case .text: "t"
        case .step: "n"
        case .blur: "b"
        case .pixelate: "m"
        case .redact: "x"
        case .crop: "c"
        }
    }
}

@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var history: EditHistory
    @Published var tool: EditorTool = .arrow {
        didSet { if tool != .select { selection = nil } }
    }
    @Published var style = AnnotationStyle(color: .red, width: .medium) {
        didSet { applyStyleToSelection(from: oldValue) }
    }
    @Published var selection: UUID?
    let base: CGImage
    /// Pixels per point of the source screen; the canvas shows the image at that natural size.
    let imageScale: CGFloat
    private(set) var sourceURL: URL?
    /// The capture area in the overlay; sensitive text is only looked for inside it.
    var searchArea: CGRect?
    @Published private(set) var isScanning = false
    /// Result of the last search, shown on its button for a few seconds.
    @Published private(set) var notice: String?
    /// Document state at the last save; used to detect unsaved changes.
    private var savedDocument: AnnotationDocument

    init(base: CGImage, sourceURL: URL?, imageScale: CGFloat = 2, document: AnnotationDocument? = nil) {
        self.base = base
        self.imageScale = max(imageScale, 1)
        self.sourceURL = sourceURL
        let doc = document ?? AnnotationDocument(imageSize: CGSize(width: base.width, height: base.height))
        history = EditHistory(doc)
        savedDocument = doc
    }

    var document: AnnotationDocument { history.current }
    var hasUnsavedChanges: Bool { document != savedDocument }

    func add(_ annotation: Annotation) {
        history.apply { $0.annotations.append(annotation) }
    }

    func replace(_ annotation: Annotation) {
        history.apply { doc in
            if let i = doc.annotations.firstIndex(where: { $0.id == annotation.id }) { doc.annotations[i] = annotation }
        }
    }

    func deleteSelection() {
        guard let id = selection else { return }
        history.apply { $0.annotations.removeAll { $0.id == id } }
        selection = nil
    }

    func setCrop(_ rect: CGRect?) {
        history.apply { $0.crop = rect }
    }

    func setBackdrop(_ backdrop: Backdrop?) {
        history.apply { $0.backdrop = backdrop }
    }

    /// Covers what `SensitiveText` finds, as one undoable step.
    func hideSensitiveText() {
        guard !isScanning else { return }
        isScanning = true
        notice = String(localized: "Searching…")
        let full = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let area = (searchArea ?? document.crop ?? full).integral.intersection(full)
        let languages = EditorWindowController.settings().ocrLanguages
        Task {
            var message = String(localized: "Search failed")
            if let image = base.cropping(to: area),
               let found = try? await TextRecognizer.sensitiveAreas(in: image, languages: languages) {
                let rects = found.map { $0.offsetBy(dx: area.minX, dy: area.minY) }
                history.apply { doc in
                    for rect in rects where !doc.annotations.contains(where: { $0.kind == .redact(rect) }) {
                        doc.annotations.append(Annotation(kind: .redact(rect), style: AnnotationStyle(color: .black, width: .medium)))
                    }
                }
                message = rects.isEmpty ? String(localized: "Nothing found") : String(localized: "\(rects.count) covered")
            }
            isScanning = false
            notice = message
            try? await Task.sleep(for: .seconds(4))
            if !isScanning { notice = nil }
        }
    }

    func undo() { history.undo(); dropStaleSelection() }
    func redo() { history.redo(); dropStaleSelection() }

    func render() -> CGImage? { AnnotationRenderer.render(base: base, document: document) }

    func markSaved(at url: URL) {
        sourceURL = url
        savedDocument = document
    }

    private func dropStaleSelection() {
        if let id = selection, !document.annotations.contains(where: { $0.id == id }) { selection = nil }
    }

    /// Changing color, width or fill while something is selected restyles it (one undo step), leaving
    /// the other properties as they are. `history` ignores a change that makes no difference.
    private func applyStyleToSelection(from old: AnnotationStyle) {
        guard let id = selection, var annotation = document.annotations.first(where: { $0.id == id }) else { return }
        if style.width != old.width {
            annotation.style.width = style.width
        } else if style.filled != old.filled {
            annotation.style.filled = style.filled
        } else {
            annotation.style.color = style.color
        }
        replace(annotation)
    }
}
