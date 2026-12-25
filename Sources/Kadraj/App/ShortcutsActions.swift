import AppIntents
import AppKit
import ImageIO
import KadrajCore

// Actions for the Shortcuts app. Unlike kadraj:// links they hand their result to the next step.

struct CaptureScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Full Screen"
    static let description = IntentDescription("Takes a screenshot of the screen under the pointer and returns the image.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        .result(value: try await screenshot(.fullscreen))
    }
}

struct CaptureAreaIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Area"
    static let description = IntentDescription("Lets you select an area and returns the image.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        .result(value: try await screenshot(.area))
    }
}

struct RecognizeTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Recognize Text"
    static let description = IntentDescription("Reads the text in an image, on this Mac.")

    @Parameter(title: "Image", supportedTypeIdentifiers: ["public.image"])
    var image: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        let languages = (NSApp.delegate as? AppDelegate)?.ocrLanguages ?? []
        return .result(value: try await TextRecognizer.recognize(decoded, languages: languages))
    }
}

@MainActor
private func screenshot(_ mode: CaptureMode) async throws -> IntentFile {
    guard let app = NSApp.delegate as? AppDelegate else { throw CaptureError.busy }
    guard let image = try await app.capture(mode) else { throw CancellationError() }
    guard let png = ImageEncoder.data(for: image, format: .png) else { throw CocoaError(.fileWriteUnknown) }
    return IntentFile(data: png, filename: FileNamer.fileName(date: Date(), ext: "png"), type: .png)
}
