import AppKit
import Combine
import KadrajCore

/// Shows the image fitted into the view and turns mouse input into annotations.
/// Drawing uses `AnnotationRenderer.draw` in image-pixel space, so the canvas and the
/// exported image always match.
final class AnnotationCanvasView: NSView, NSTextFieldDelegate {
    private let model: EditorModel
    private var cancellable: AnyCancellable?
    private var styleCancellable: AnyCancellable?
    /// The annotation being drawn or dragged (not yet in the history).
    private var draft: Annotation?
    private var dragStart: CGPoint?
    private var moveOriginal: Annotation?
    /// Crop rectangle being dragged (image pixels).
    private var cropDraft: CGRect?
    /// Inline text editor and what it edits.
    var textField: NSTextField?
    var textOrigin: CGPoint = .zero
    var editingTextID: UUID?
    /// An annotation hidden while it is edited inline.
    var draftHiddenID: UUID?
    var textStyle = AnnotationStyle(color: .red, width: .medium)
    var textSize: CGFloat = 40

    enum Command { case copy, save, saveAs }
    /// ⌘C / ⌘S / ⇧⌘S (the menu-less accessory app has no menu key equivalents).
    var onCommand: (Command) -> Void = { _ in }
    /// Plain letter pressed that isn't a tool shortcut; returns true when it was handled (overlay actions).
    var onActionKey: (Character) -> Bool = { _ in false }

    /// Embedded in the capture overlay: no margin or background, Esc/Return go to the overlay.
    let embedded: Bool
    /// Embedded mode: the capture area in image pixels. Only this part is drawn (the overlay
    /// shows the dimmed screen around it) and it can be resized with the handles.
    var captureRect: CGRect? { didSet { needsDisplay = true } }
    var onCaptureRectChange: (CGRect) -> Void = { _ in }
    private var resizeEdges: (left: Bool, right: Bool, top: Bool, bottom: Bool)?
    private var resizeOrigin: CGRect?

    init(model: EditorModel, embedded: Bool = false) {
        self.model = model
        self.embedded = embedded
        super.init(frame: .zero)
        styleCancellable = model.$style.dropFirst().sink { [weak self] style in
            DispatchQueue.main.async { self?.textStyleChanged(style) }
        }
        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.needsDisplay = true }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Keep the inline text field on its spot (and at the right size) when the window resizes.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let field = textField else { return }
        let p = viewPoint(textOrigin)
        field.font = NSFont.boldSystemFont(ofSize: textSize * viewScale)
        field.frame = CGRect(x: p.x - 2, y: p.y, width: max(240, bounds.maxX - p.x - 8),
                             height: textSize * viewScale * 1.4)
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Geometry

    private var imageSize: CGSize { CGSize(width: model.base.width, height: model.base.height) }

    /// Fit with a margin, never larger than the image's natural (on-screen) size.
    private var scale: CGFloat {
        let margin: CGFloat = embedded ? 0 : 24
        let natural = 1 / model.imageScale
        let padding = (model.document.backdrop?.padding(for: imageSize) ?? 0) * 2
        let fit = min((bounds.width - margin * 2) / (imageSize.width + padding), (bounds.height - margin * 2) / (imageSize.height + padding))
        return max(0.05, min(natural, fit))
    }

    private var imageRect: CGRect {
        let s = scale
        let size = CGSize(width: imageSize.width * s, height: imageSize.height * s)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// View point → image pixel.
    func imagePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let r = imageRect, s = scale
        return CGPoint(x: (p.x - r.minX) / s, y: (p.y - r.minY) / s)
    }

    /// Image pixel → view point.
    func viewPoint(_ p: CGPoint) -> CGPoint {
        let r = imageRect, s = scale
        return CGPoint(x: r.minX + p.x * s, y: r.minY + p.y * s)
    }

    var viewScale: CGFloat { scale }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect, s = scale
        if !embedded {
            NSColor.windowBackgroundColor.blended(withFraction: 0.15, of: .black)?.setFill()
            bounds.fill()
            if let backdrop = model.document.backdrop {
                AnnotationRenderer.drawBackdrop(backdrop, around: r, in: ctx)
            } else {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 12, color: NSColor.black.withAlphaComponent(0.35).cgColor)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(r)
                ctx.restoreGState()
            }
        }

        ctx.saveGState()
        let radius = model.document.backdrop?.cornerRadius(for: r.size) ?? 0
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: s, y: s)
        if let captureRect { ctx.clip(to: captureRect) }
        ctx.interpolationQuality = .high
        // Committed annotations come from a cached full-resolution layer (CoreImage blur/pixelate
        // runs once per edit, not on every mouse-drag frame); only the draft is drawn live.
        let excluded = draft?.id ?? draftHiddenID
        if let layer = committedLayer(excluding: excluded) {
            AnnotationRenderer.drawImage(layer, in: CGRect(origin: .zero, size: imageSize), ctx: ctx)
        }
        if let draft {
            AnnotationRenderer.draw(draft, in: ctx, base: model.base, imageHeight: imageSize.height)
        }
        let annotations = model.document.annotations.map { $0.id == draft?.id ? draft! : $0 }
        drawSelection(in: ctx, annotations: annotations)
        drawCrop(in: ctx)
        ctx.restoreGState()
        if let captureRect { drawHandles(around: captureRect) }
    }

    /// Border and eight resize handles around the capture area (view coordinates).
    private func drawHandles(around rect: CGRect) {
        let a = viewPoint(rect.origin), b = viewPoint(CGPoint(x: rect.maxX, y: rect.maxY))
        let frame = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: frame.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
        for p in Self.handlePoints(frame) {
            let box = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2).fill()
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2).stroke()
        }
    }

    static func handlePoints(_ f: CGRect) -> [CGPoint] {
        [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.midX, y: f.minY), CGPoint(x: f.maxX, y: f.minY),
         CGPoint(x: f.minX, y: f.midY), CGPoint(x: f.maxX, y: f.midY),
         CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.midX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY)]
    }

    /// Which edges a click near the capture border grabs (view coordinates, 6 pt slack).
    private func edges(at p: CGPoint, of rect: CGRect) -> (left: Bool, right: Bool, top: Bool, bottom: Bool)? {
        let a = viewPoint(rect.origin), b = viewPoint(CGPoint(x: rect.maxX, y: rect.maxY))
        let f = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        let slack: CGFloat = 6
        guard f.insetBy(dx: -slack, dy: -slack).contains(p) else { return nil }
        let e = (left: abs(p.x - f.minX) <= slack, right: abs(p.x - f.maxX) <= slack,
                 top: abs(p.y - f.minY) <= slack, bottom: abs(p.y - f.maxY) <= slack)
        return (e.left || e.right || e.top || e.bottom) ? e : nil
    }

    private func setCaptureRect(_ rect: CGRect) {
        let bounded = rect.intersection(CGRect(origin: .zero, size: imageSize)).integral
        guard bounded.width >= 8, bounded.height >= 8 else { return }
        captureRect = bounded
        onCaptureRectChange(bounded)
    }

    private func drawSelection(in ctx: CGContext, annotations: [Annotation]) {
        guard let id = model.selection, let annotation = annotations.first(where: { $0.id == id }) else { return }
        let box = AnnotationGeometry.bounds(of: annotation.kind, width: annotation.style.width.rawValue).insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1.5 / scale)
        ctx.setLineDash(phase: 0, lengths: [5 / scale, 4 / scale])
        ctx.stroke(box)
        ctx.restoreGState()
    }

    private var layerCache: (document: AnnotationDocument, excluded: UUID?, image: CGImage)?

    /// Base image + committed annotations (except `excluded`), without the crop.
    private func committedLayer(excluding excluded: UUID?) -> CGImage? {
        var doc = model.document
        doc.crop = nil
        doc.backdrop = nil // drawn around the image, not into it
        if let cache = layerCache, cache.document == doc, cache.excluded == excluded { return cache.image }
        doc.annotations.removeAll { $0.id == excluded }
        guard let image = AnnotationRenderer.render(base: model.base, document: doc) else { return nil }
        var key = model.document
        key.crop = nil
        key.backdrop = nil
        layerCache = (key, excluded, image)
        return image
    }

    /// Darkens everything outside the crop.
    func drawCrop(in ctx: CGContext) {
        guard let crop = cropDraft ?? model.document.crop else { return }
        let full = CGRect(origin: .zero, size: imageSize)
        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(full)
        path.addRect(crop)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5 / scale)
        ctx.setLineDash(phase: 0, lengths: [6 / scale, 4 / scale])
        ctx.stroke(crop)
        ctx.restoreGState()
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if textField != nil { commitText() }
        window?.makeFirstResponder(self)
        let p = imagePoint(event)
        if let captureRect {
            let v = convert(event.locationInWindow, from: nil)
            if let grabbed = edges(at: v, of: captureRect) {
                resizeEdges = grabbed
                resizeOrigin = captureRect
                dragStart = p
                return
            }
            guard captureRect.contains(p) else { return } // outside the capture area: nothing to draw on
        }
        dragStart = p
        switch model.tool {
        case .select where event.clickCount == 2:
            if let id = AnnotationGeometry.hitTest(p, annotations: AnnotationRenderer.drawingOrder(model.document.annotations), tolerance: 8 / scale),
               let annotation = model.document.annotations.first(where: { $0.id == id }),
               case .text(let origin, let string, let size) = annotation.kind {
                model.selection = nil
                beginText(at: origin, editing: annotation.id, initial: string, style: annotation.style, size: size)
            }
        case .select:
            model.selection = AnnotationGeometry.hitTest(p, annotations: AnnotationRenderer.drawingOrder(model.document.annotations),
                                                         tolerance: 8 / scale)
            moveOriginal = model.document.annotations.first { $0.id == model.selection }
        case .pen, .highlighter:
            draft = Annotation(kind: model.tool == .pen ? .pen([p]) : .highlighter([p]), style: model.style)
        case .step:
            model.add(Annotation(kind: .step(center: p, number: model.document.nextStepNumber), style: model.style))
            dragStart = nil
        case .text:
            beginText(at: p, editing: nil, initial: "")
            dragStart = nil
        default:
            break
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        var p = imagePoint(event)
        if let e = resizeEdges, let o = resizeOrigin {
            let dx = p.x - start.x, dy = p.y - start.y
            var minX = o.minX, maxX = o.maxX, minY = o.minY, maxY = o.maxY
            if e.left { minX = min(o.minX + dx, o.maxX - 8) }
            if e.right { maxX = max(o.maxX + dx, o.minX + 8) }
            if e.top { minY = min(o.minY + dy, o.maxY - 8) }
            if e.bottom { maxY = max(o.maxY + dy, o.minY + 8) }
            setCaptureRect(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
            return
        }
        let shift = event.modifierFlags.contains(.shift)
        let id = draft?.id ?? UUID()
        switch model.tool {
        case .select:
            if let original = moveOriginal {
                draft = original.translated(dx: p.x - start.x, dy: p.y - start.y)
            }
        case .arrow, .line:
            if shift { p = Self.snapTo45(from: start, to: p) }
            draft = Annotation(id: id, kind: model.tool == .arrow ? .arrow(start, p) : .line(start, p), style: model.style)
        case .rectangle, .ellipse, .blur, .pixelate, .redact:
            var rect = SelectionGeometry.normalizedRect(from: start, to: p)
            if shift, model.tool == .rectangle || model.tool == .ellipse {
                let side = max(rect.width, rect.height)
                rect = CGRect(x: p.x < start.x ? start.x - side : start.x, y: p.y < start.y ? start.y - side : start.y,
                              width: side, height: side)
            }
            let kind: AnnotationKind = switch model.tool {
            case .rectangle: .rectangle(rect)
            case .ellipse: .ellipse(rect)
            case .blur: .blur(rect)
            case .redact: .redact(rect)
            default: .pixelate(rect)
            }
            // Redaction bars are black by convention; select one to give it another color.
            var style = model.style
            if model.tool == .redact { style.color = .black }
            draft = Annotation(id: id, kind: kind, style: style)
        case .crop:
            let full = CGRect(origin: .zero, size: imageSize)
            cropDraft = SelectionGeometry.normalizedRect(from: start, to: p).intersection(full)
        case .pen, .highlighter:
            if case .pen(let points) = draft?.kind { draft?.kind = .pen(points + [p]) }
            if case .highlighter(let points) = draft?.kind { draft?.kind = .highlighter(points + [p]) }
        default:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if resizeEdges != nil {
            resizeEdges = nil
            resizeOrigin = nil
            dragStart = nil
            return
        }
        if model.tool == .crop, let crop = cropDraft {
            cropDraft = nil
            dragStart = nil
            // Undoable; a tiny drag is ignored.
            if crop.width > 8, crop.height > 8 { model.setCrop(crop.integral) }
            needsDisplay = true
            return
        }
        defer {
            draft = nil
            dragStart = nil
            moveOriginal = nil
            needsDisplay = true
        }
        guard let draft else { return }
        if model.tool == .select {
            model.replace(draft)
        } else if Self.isMeaningful(draft) {
            model.add(draft)
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.contains(.command) {
            switch chars {
            case "z": flags.contains(.shift) ? model.redo() : model.undo()
            case "c": onCommand(.copy)
            case "s": onCommand(flags.contains(.shift) ? .saveAs : .save)
            default: super.keyDown(with: event)
            }
            return
        }
        switch event.keyCode {
        case 51, 117: model.deleteSelection()          // Delete, Forward Delete
        case 53:                                       // Esc
            if cropDraft != nil {
                cropDraft = nil
                needsDisplay = true
            } else if model.tool == .crop, model.document.crop != nil {
                model.setCrop(nil) // Esc in the crop tool removes the crop (undoable)
            } else if embedded, model.selection == nil {
                super.keyDown(with: event) // nothing to deselect: let the overlay cancel
            } else {
                model.selection = nil
            }
        case 123, 124, 125, 126:                       // arrows nudge the selected annotation
            guard let id = model.selection, let a = model.document.annotations.first(where: { $0.id == id }) else {
                // No annotation selected: arrows move the capture area, ⌥+arrows resize it.
                if let rect = captureRect {
                    let step = (flags.contains(.shift) ? 10 : 1) * model.imageScale
                    var r = rect
                    let resize = flags.contains(.option)
                    switch event.keyCode {
                    case 123: if resize { r.size.width -= step } else { r.origin.x -= step }
                    case 124: if resize { r.size.width += step } else { r.origin.x += step }
                    case 125: if resize { r.size.height += step } else { r.origin.y += step }
                    default: if resize { r.size.height -= step } else { r.origin.y -= step }
                    }
                    if !resize {
                        r.origin.x = min(max(0, r.origin.x), imageSize.width - r.width)
                        r.origin.y = min(max(0, r.origin.y), imageSize.height - r.height)
                    }
                    setCaptureRect(r)
                } else if !embedded {
                    super.keyDown(with: event)
                }
                return
            }
            let step: CGFloat = (flags.contains(.shift) ? 10 : 1) * model.imageScale
            let d: (CGFloat, CGFloat) = switch event.keyCode {
            case 123: (-step, 0)
            case 124: (step, 0)
            case 125: (0, step)
            default: (0, -step)
            }
            model.replace(a.translated(dx: d.0, dy: d.1))
        default:
            if let c = chars.first, flags.isEmpty,
               // In the capture overlay the selection itself is the crop.
               let tool = EditorTool.allCases.first(where: { $0.shortcut == c && !(embedded && $0 == .crop) }) {
                model.tool = tool
            } else if let c = chars.first, flags.isEmpty, onActionKey(c) {
                return
            } else {
                super.keyDown(with: event)
            }
        }
    }

    // MARK: Helpers

    static func snapTo45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: a.x + length * cos(angle), y: a.y + length * sin(angle))
    }

    /// Ignore accidental clicks that would create invisible annotations.
    static func isMeaningful(_ a: Annotation) -> Bool {
        switch a.kind {
        case .arrow(let p, let q), .line(let p, let q): return hypot(q.x - p.x, q.y - p.y) > 4
        case .rectangle(let r), .ellipse(let r), .blur(let r), .pixelate(let r), .redact(let r): return r.width > 3 && r.height > 3
        case .pen(let pts), .highlighter(let pts): return pts.count > 1
        default: return true
        }
    }
}

// MARK: - Text tool

extension AnnotationCanvasView {
    /// Text size in image pixels for each stroke width.
    static func fontSize(for width: StrokeWidth) -> CGFloat {
        switch width {
        case .small: 28
        case .medium: 40
        case .large: 60
        }
    }

    /// `style`/`size` default to the toolbar; when editing, the annotation keeps its own.
    func beginText(at origin: CGPoint, editing id: UUID?, initial: String,
                   style: AnnotationStyle? = nil, size: CGFloat? = nil) {
        let style = style ?? model.style
        let size = size ?? Self.fontSize(for: model.style.width)
        textStyle = style
        textSize = size
        let field = NSTextField(string: initial)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.boldSystemFont(ofSize: size * viewScale)
        field.textColor = NSColor(cgColor: style.color.cgColor)
        field.placeholderString = String(localized: "Text")
        field.delegate = self
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        let p = viewPoint(origin)
        field.frame = CGRect(x: p.x - 2, y: p.y, width: max(240, bounds.maxX - p.x - 8), height: size * viewScale * 1.4)
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
        textOrigin = origin
        editingTextID = id
        if let id { // hide the original while editing
            draftHiddenID = id
        }
        needsDisplay = true
    }

    /// Toolbar color/width changes while typing restyle the text being edited.
    func textStyleChanged(_ style: AnnotationStyle) {
        guard let field = textField, style != textStyle else { return }
        textStyle = style
        textSize = Self.fontSize(for: style.width)
        field.textColor = NSColor(cgColor: style.color.cgColor)
        field.font = NSFont.boldSystemFont(ofSize: textSize * viewScale)
    }

    func commitText() {
        guard let field = textField else { return }
        let string = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // Detach first: removing an editing field fires controlTextDidEndEditing synchronously,
        // which would otherwise commit a second time.
        textField = nil
        field.delegate = nil
        field.removeFromSuperview()
        draftHiddenID = nil
        let size = textSize
        let style = textStyle
        if let id = editingTextID, var annotation = model.document.annotations.first(where: { $0.id == id }) {
            if string.isEmpty {
                model.selection = id
                model.deleteSelection()
            } else {
                annotation.kind = .text(origin: textOrigin, string: string, fontSize: size)
                annotation.style = style
                model.replace(annotation)
            }
        } else if editingTextID == nil, !string.isEmpty {
            // (If the edited text was undone away meanwhile, it isn't re-created.)
            model.add(Annotation(kind: .text(origin: textOrigin, string: string, fontSize: size), style: style))
        }
        editingTextID = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func cancelText() {
        let field = textField
        textField = nil
        field?.delegate = nil
        field?.removeFromSuperview()
        editingTextID = nil
        draftHiddenID = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): commitText(); return true
        case #selector(NSResponder.cancelOperation(_:)): cancelText(); return true
        default: return false
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if textField != nil { commitText() }
    }
}
