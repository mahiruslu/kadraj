import CoreMedia
import Testing
@testable import KadrajCore

private func t(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

@Test func pausesAreCutOut() {
    var clock = PauseClock()
    #expect(clock.recordingTime(t(5)) == t(5))
    clock.pause(at: t(10))
    #expect(clock.isPaused)
    #expect(clock.recordingTime(t(9)) == t(9)) // captured before the pause, delivered late
    #expect(clock.recordingTime(t(12)) == nil)
    #expect(clock.endTime(t(12)) == t(10))
    clock.resume(at: t(15))
    #expect(!clock.isPaused)
    #expect(clock.recordingTime(t(15)) == t(10))
    #expect(clock.recordingTime(t(20)) == t(15))
    clock.pause(at: t(21))
    clock.pause(at: t(22)) // ignored: already paused
    #expect(clock.endTime(t(30)) == t(16))
    clock.resume(at: t(31))
    #expect(clock.recordingTime(t(32)) == t(17))
    #expect(clock.recordingTime(t(12)) == nil)
}
