import CoreGraphics
import Vision

/// On-device OCR via Apple's Vision framework (no network).
public enum TextRecognizer {
    public static func supportedLanguages() -> [String] {
        (try? makeRequest().supportedRecognitionLanguages()) ?? []
    }

    /// Pixel rects (top-left origin) of e-mail addresses, phone, card and account numbers in `image`.
    public static func sensitiveAreas(in image: CGImage, languages: [String]) async throws -> [CGRect] {
        try await VisionQueue.shared.run {
            let size = CGSize(width: image.width, height: image.height)
            return try observations(image, languages: languages).flatMap { observation -> [CGRect] in
                guard let candidate = observation.topCandidates(1).first else { return [] }
                return SensitiveText.ranges(in: candidate.string).map { range in
                    // Without a box for the exact words, cover the whole line rather than nothing.
                    let box = (try? candidate.boundingBox(for: range))?.boundingBox ?? observation.boundingBox
                    let rect = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                                      width: box.width * size.width, height: box.height * size.height)
                    return rect.insetBy(dx: -rect.height * 0.2, dy: -rect.height * 0.12).integral
                        .intersection(CGRect(origin: .zero, size: size))
                }
            }
        }
    }

    public static func recognize(_ image: CGImage, languages: [String]) async throws -> String {
        try await VisionQueue.shared.run {
            let fragments = try observations(image, languages: languages).compactMap { observation -> RecognizedFragment? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                return RecognizedFragment(text: candidate.string, box: observation.boundingBox)
            }
            return TextAssembler.assemble(fragments)
        }
    }

    /// Loads (and lets the system cache) the on-device model ahead of the first real request.
    /// A cold start can take tens of seconds, so run it at launch instead of on the user's first OCR.
    public static func prewarm(languages: [String]) async {
        let size = 128
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 20, y: 56, width: 88, height: 16))
        guard let image = ctx.makeImage() else { return }
        _ = try? await recognize(image, languages: languages)
    }

    private static func observations(_ image: CGImage, languages: [String]) throws -> [VNRecognizedTextObservation] {
        let request = makeRequest()
        let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
        let usable = languages.filter(supported.contains)
        if !usable.isEmpty { request.recognitionLanguages = usable }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Off: copied codes, IDs and URLs must match the screen exactly, not be "corrected".
        request.usesLanguageCorrection = false
        request.revision = VNRecognizeTextRequestRevision3
        return request
    }
}
