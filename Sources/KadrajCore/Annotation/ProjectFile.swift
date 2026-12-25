import CoreGraphics
import Foundation
import ImageIO

/// A `.kadraj` file: the untouched capture plus its annotations, so they can be edited later.
/// The original image is inside, including whatever the annotations cover.
public struct ProjectFile {
    public static let fileExtension = "kadraj"

    public let image: CGImage
    public let document: AnnotationDocument
    /// Pixels per point.
    public let scale: CGFloat

    public init(image: CGImage, document: AnnotationDocument, scale: CGFloat) {
        self.image = image
        self.document = document
        self.scale = scale
    }

    private struct Payload: Codable {
        var version = 1
        let png: Data
        let document: AnnotationDocument
        let scale: Double
    }

    public func encoded() throws -> Data {
        guard let png = ImageEncoder.data(for: image, format: .png) else { throw CocoaError(.fileWriteUnknown) }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Payload(png: png, document: document, scale: scale))
    }

    public init(data: Data) throws {
        let payload = try PropertyListDecoder().decode(Payload.self, from: data)
        guard payload.version == 1, payload.scale.isFinite, payload.scale > 0,
              let source = CGImageSourceCreateWithData(payload.png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              payload.document.imageSize == CGSize(width: image.width, height: image.height) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.init(image: image, document: payload.document, scale: payload.scale)
    }
}
