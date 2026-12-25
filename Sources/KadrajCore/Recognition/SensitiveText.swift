import Foundation

/// Finds text people usually hide before sharing a screenshot. It leans towards finding too much:
/// the user sees every suggestion and can undo it, while a missed number would be published.
public enum SensitiveText {
    private static let patterns: [(pattern: String, isValid: @Sendable (String) -> Bool)] = [
        (#"[A-Za-z0-9._%+\-]+\s?@\s?[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+"#, { _ in true }),
        // IBAN. Not checksum-tested: one misread character would leave the whole number visible.
        (#"(?<![A-Za-z0-9])[A-Z]{2}[0-9]{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,3})?(?![A-Za-z0-9])"#, { s in
            s.filter(\.isNumber).count >= 10
        }),
        // Payment cards
        (#"(?<![0-9])[0-9](?:[ \-]?[0-9]){12,18}(?![0-9])"#, { passesLuhn($0) }),
        // Phone numbers: +<country> …, or 10–11 digits in the usual groups (also catches 11-digit ID numbers)
        (#"\+[0-9][0-9 ().\-]{7,16}[0-9]"#, { _ in true }),
        (#"(?<![0-9])(?:\([0-9]{3,4}\)|[0-9]{3,4})[ .\-]?[0-9]{3}[ .\-]?[0-9]{2}[ .\-]?[0-9]{2}(?![0-9])"#, { _ in true }),
    ]

    /// Non-overlapping, in reading order.
    public static func ranges(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for (pattern, isValid) in patterns {
            var start = text.startIndex
            while let range = text.range(of: pattern, options: .regularExpression, range: start..<text.endIndex) {
                if isValid(String(text[range])) { found.append(range) }
                start = range.upperBound
            }
        }
        found.sort { $0.lowerBound < $1.lowerBound }
        return found.reduce(into: []) { merged, range in
            if let last = merged.last, range.lowerBound < last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
    }

    static func passesLuhn(_ text: String) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        let sum = digits.reversed().enumerated().reduce(0) { sum, item in
            let doubled = item.element * (item.offset % 2 == 1 ? 2 : 1)
            return sum + (doubled > 9 ? doubled - 9 : doubled)
        }
        return digits.count >= 13 && sum % 10 == 0
    }
}
