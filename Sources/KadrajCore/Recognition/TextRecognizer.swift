import CoreGraphics
import Vision

/// On-device OCR via Apple's Vision framework (no network).
public enum TextRecognizer {
    public static func supportedLanguages() -> [String] {
        (try? makeRequest().supportedRecognitionLanguages()) ?? []
    }

    public static func recognize(_ image: CGImage, languages: [String]) async throws -> String {
        try await VisionQueue.shared.run {
            let request = makeRequest()
            let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
            let usable = languages.filter(supported.contains)
            if !usable.isEmpty { request.recognitionLanguages = usable }
            try VNImageRequestHandler(cgImage: image).perform([request])
            let fragments = (request.results ?? []).compactMap { observation -> RecognizedFragment? in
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

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Off: copied codes, IDs and URLs must match the screen exactly, not be "corrected".
        request.usesLanguageCorrection = false
        request.revision = VNRecognizeTextRequestRevision3
        return request
    }
}
