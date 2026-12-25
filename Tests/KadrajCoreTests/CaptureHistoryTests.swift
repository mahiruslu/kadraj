import Foundation
import Testing
@testable import KadrajCore

private func withHistory(_ body: (CaptureHistory) throws -> Void) rethrows {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kadraj-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(CaptureHistory(folder: folder))
}

@Test func historyListsNewestFirstAndKeepsScale() throws {
    try withHistory { history in
        #expect(history.items().isEmpty)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try history.add(png: Data([1]), scale: 1, date: now.addingTimeInterval(-60))
        try history.add(png: Data([2]), scale: 2, date: now)
        try history.add(png: Data([3]), scale: 2, date: now) // same moment: both are kept
        #expect(history.items().count == 3)
        #expect(history.items().map(\.scale) == [2, 2, 1])
        let mode = try FileManager.default.attributesOfItem(atPath: history.folder.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }
}

@Test func historyPrunesOldItemsAndLeavesForeignFiles() throws {
    try withHistory { history in
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try history.add(png: Data([1]), scale: 2, date: now.addingTimeInterval(-8 * 86_400))
        try history.add(png: Data([2]), scale: 2, date: now.addingTimeInterval(-6 * 86_400))
        let foreign = history.folder.appendingPathComponent("notes.txt")
        try Data([9]).write(to: foreign)
        history.prune(days: 7, now: now)
        #expect(history.items().count == 1)
        try history.clear()
        #expect(history.items().isEmpty)
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }
}
