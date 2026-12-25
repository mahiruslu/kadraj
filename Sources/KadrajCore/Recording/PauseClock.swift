import CoreMedia

/// Maps the time a sample was captured to its time in a recording whose pauses are cut out.
public struct PauseClock: Sendable {
    private var pauses: [(start: CMTime, end: CMTime?)] = []

    public init() {}

    public var hasPauses: Bool { !pauses.isEmpty }
    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    public mutating func pause(at time: CMTime) {
        if !isPaused { pauses.append((time, nil)) }
    }

    public mutating func resume(at time: CMTime) {
        if isPaused { pauses[pauses.count - 1].end = time }
    }

    /// nil for a moment inside a pause.
    public func recordingTime(_ time: CMTime) -> CMTime? {
        var result = time
        for pause in pauses where time >= pause.start {
            guard let end = pause.end, time >= end else { return nil }
            result = result - (end - pause.start)
        }
        return result
    }

    /// Where the recording ends if it is stopped at `time`: during a pause, where the pause began.
    public func endTime(_ time: CMTime) -> CMTime {
        recordingTime(time) ?? pauses.last { time >= $0.start }.flatMap { pause in
            var before = self
            before.pauses.removeAll { $0.start >= pause.start }
            return before.recordingTime(pause.start)
        } ?? time
    }
}
