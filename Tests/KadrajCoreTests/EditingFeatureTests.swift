import CoreGraphics
import Foundation
import Testing
@testable import KadrajCore

private func white(_ width: Int, _ height: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// RGBA at a pixel, top-left origin.
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var p = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    return p
}

private func document(_ kind: AnnotationKind, color: RGBAColor = .black, filled: Bool = false) -> AnnotationDocument {
    AnnotationDocument(imageSize: CGSize(width: 200, height: 100),
                       annotations: [Annotation(kind: kind, style: AnnotationStyle(color: color, width: .small, filled: filled))])
}

@Test func redactionIsOpaqueToItsEdges() throws {
    let doc = document(.redact(CGRect(x: 20.4, y: 10.4, width: 50, height: 30)), color: RGBAColor(r: 0, g: 0, b: 0, a: 0.3))
    let image = try #require(AnnotationRenderer.render(base: white(200, 100), document: doc))
    for (x, y) in [(20, 10), (70, 40), (45, 25)] { #expect(pixel(image, x, y) == [0, 0, 0, 255]) }
    #expect(pixel(image, 80, 25) == [255, 255, 255, 255])
}

@Test func filledShapesCoverTheirInsideAndAreHitThere() throws {
    let rect = CGRect(x: 20, y: 20, width: 100, height: 60)
    let base = white(200, 100)
    for kind in [AnnotationKind.rectangle(rect), .ellipse(rect)] {
        let outlined = document(kind), filled = document(kind, filled: true)
        #expect(pixel(try #require(AnnotationRenderer.render(base: base, document: outlined)), 70, 50) == [255, 255, 255, 255])
        #expect(pixel(try #require(AnnotationRenderer.render(base: base, document: filled)), 70, 50) == [0, 0, 0, 255])
        #expect(AnnotationGeometry.hitTest(CGPoint(x: 70, y: 50), annotations: outlined.annotations) == nil)
        #expect(AnnotationGeometry.hitTest(CGPoint(x: 70, y: 50), annotations: filled.annotations) != nil)
    }
}

@Test func backdropPadsTheCroppedImage() throws {
    var doc = AnnotationDocument(imageSize: CGSize(width: 200, height: 100), crop: CGRect(x: 0, y: 0, width: 100, height: 100))
    doc.backdrop = Backdrop(start: .red, end: .red)
    let image = try #require(AnnotationRenderer.render(base: white(200, 100), document: doc))
    #expect(image.width == 114 && image.height == 114)
    #expect(pixel(image, 0, 0)[0] > 200 && pixel(image, 0, 0)[1] < 100)
    #expect(pixel(image, 57, 57) == [255, 255, 255, 255])
}

@Test func projectFileRoundTrip() throws {
    var doc = document(.text(origin: CGPoint(x: 5, y: 6), string: "Çok iyi", fontSize: 28), color: .blue, filled: true)
    doc.annotations.append(Annotation(kind: .arrow(.zero, CGPoint(x: 9, y: 9)), style: AnnotationStyle(color: .red, width: .large)))
    doc.crop = CGRect(x: 1, y: 2, width: 50, height: 40)
    doc.backdrop = Backdrop.presets[0]
    let data = try ProjectFile(image: white(200, 100), document: doc, scale: 2).encoded()
    let opened = try ProjectFile(data: data)
    #expect(opened.document == doc)
    #expect(opened.scale == 2)
    #expect(opened.image.width == 200 && opened.image.height == 100)
    #expect(throws: (any Error).self) { try ProjectFile(data: Data("nope".utf8)) }
}

@Test func fileNameTemplates() {
    let date = Date(timeIntervalSince1970: 0), utc = TimeZone(identifier: "UTC")!
    func name(_ template: String) -> String { FileNamer.fileName(template: template, date: date, ext: "png", timeZone: utc) }
    #expect(name(FileNamer.defaultTemplate) == FileNamer.fileName(date: date, ext: "png", timeZone: utc))
    #expect(name("{date}_{time}") == "1970-01-01_00.00.00.png")
    #expect(name("a/b:c") == "a-b-c.png")
    #expect(name("../x") == "-x.png")
    #expect(name("  ") == "Kadraj 1970-01-01 at 00.00.00.png")
    #expect(name(String(repeating: "ş", count: 300)).utf8.count <= 204)
}

@Test func heicEncodesAndFormatsFollowTheExtension() throws {
    let data = try #require(ImageEncoder.data(for: white(64, 64), format: .heic, quality: 0.5))
    #expect(!data.isEmpty)
    #expect(ImageFormat(pathExtension: "JPEG") == .jpeg)
    #expect(ImageFormat(pathExtension: "heic") == .heic)
    #expect(ImageFormat(pathExtension: "webp") == .png)
}
