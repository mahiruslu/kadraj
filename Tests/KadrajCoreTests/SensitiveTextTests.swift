import Testing
@testable import KadrajCore

private func found(_ text: String) -> [String] { SensitiveText.ranges(in: text).map { String(text[$0]) } }

@Test(arguments: [
    ("Mail: ayse.yilmaz@example.com.tr, thanks", "ayse.yilmaz@example.com.tr"),
    ("IBAN TR33 0006 1005 1978 6457 8413 26 Ahmet", "TR33 0006 1005 1978 6457 8413 26"),
    ("DE89370400440532013000", "DE89370400440532013000"),
    ("Card 4111 1111 1111 1111 exp 12/29", "4111 1111 1111 1111"),
    ("Tel: 0532 123 45 67", "0532 123 45 67"),
    ("+90 (532) 123 45 67", "+90 (532) 123 45 67"),
    ("call 415-555-2671 now", "415-555-2671"),
])
func findsSensitiveText(text: String, expected: String) {
    #expect(found(text) == [expected])
}

@Test(arguments: ["Kadraj 2026-12-16 at 14.03.22", "1920 × 1080 px", "Total 1.250,00 TL", "v1.0.3 (build 412)", "@handle", ""])
func leavesOrdinaryTextAlone(text: String) {
    #expect(found(text).isEmpty)
}

@Test func findsSeveralInOneLine() {
    #expect(found("a@b.co / 0532 123 45 67") == ["a@b.co", "0532 123 45 67"])
}
