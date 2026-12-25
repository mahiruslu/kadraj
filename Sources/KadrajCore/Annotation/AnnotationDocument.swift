import CoreGraphics

/// A gradient with padding, rounded corners and a shadow around the exported image.
public struct Backdrop: Codable, Hashable, Sendable {
    public var start: RGBAColor
    public var end: RGBAColor

    public init(start: RGBAColor, end: RGBAColor) {
        self.start = start
        self.end = end
    }

    public static let presets: [Backdrop] = [
        Backdrop(start: RGBAColor(hex: 0x6D5DF6), end: RGBAColor(hex: 0xC86DD7)),
        Backdrop(start: RGBAColor(hex: 0x2193B0), end: RGBAColor(hex: 0x6DD5ED)),
        Backdrop(start: RGBAColor(hex: 0xFF7E5F), end: RGBAColor(hex: 0xFEB47B)),
        Backdrop(start: RGBAColor(hex: 0x11998E), end: RGBAColor(hex: 0x38EF7D)),
        Backdrop(start: RGBAColor(hex: 0x232526), end: RGBAColor(hex: 0x414345)),
        Backdrop(start: RGBAColor(hex: 0xF5F5F7), end: RGBAColor(hex: 0xE3E3E8)),
    ]

    /// Proportional to the image, so it looks the same at every size.
    public func padding(for size: CGSize) -> CGFloat { (max(size.width, size.height) * 0.07).rounded() }
    public func cornerRadius(for size: CGSize) -> CGFloat { min(padding(for: size) * 0.25, min(size.width, size.height) / 2) }
}

public struct AnnotationDocument: Codable, Equatable, Sendable {
    public let imageSize: CGSize
    public var annotations: [Annotation]
    /// Crop in image pixels (top-left origin); nil = whole image.
    public var crop: CGRect?
    public var backdrop: Backdrop?

    public init(imageSize: CGSize, annotations: [Annotation] = [], crop: CGRect? = nil, backdrop: Backdrop? = nil) {
        self.imageSize = imageSize
        self.annotations = annotations
        self.crop = crop
        self.backdrop = backdrop
    }

    /// Numbers never shift when a step is deleted: the next one is the highest + 1.
    public var nextStepNumber: Int {
        annotations.reduce(0) { current, annotation in
            if case .step(_, let number) = annotation.kind { return max(current, number) }
            return current
        } + 1
    }
}

/// Snapshot-based undo/redo.
public struct EditHistory: Sendable {
    public static let limit = 100
    private var undoStack: [AnnotationDocument] = []
    private var redoStack: [AnnotationDocument] = []
    public private(set) var current: AnnotationDocument

    public init(_ document: AnnotationDocument) { current = document }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public mutating func apply(_ change: (inout AnnotationDocument) -> Void) {
        var next = current
        change(&next)
        guard next != current else { return }
        undoStack.append(current)
        if undoStack.count > Self.limit { undoStack.removeFirst(undoStack.count - Self.limit) }
        redoStack.removeAll()
        current = next
    }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(current)
        current = previous
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(current)
        current = next
    }
}
