import Foundation

public struct CompletedIdleRow: Equatable, Sendable {
    public var period: CompletedIdlePeriod
    public var sinceEnded: TimeInterval
}

public struct CompletedStopRow: Equatable, Sendable {
    public var stop: CompletedStop
    public var sinceEnded: TimeInterval
}

public struct PresentationSnapshot: Equatable, Sendable {
    public var isVisible: Bool
    public var activeRows: [IdleRow]
    public var finishedRows: [CompletedIdleRow]
    public var countdownEndsAt: Date?
    public var stopRows: [StopRow]
    public var finishedStopRows: [CompletedStopRow]

    public static let empty = PresentationSnapshot(
        isVisible: false, activeRows: [], finishedRows: [], countdownEndsAt: nil, stopRows: [], finishedStopRows: [])
}

/// Decides what the overlay shows. A "session" opens when a truck is idling or stopped and
/// stays open, listing what finished, until nothing has been active for the retention time.
public final class PresentationService {
    private struct Key: Hashable {
        var isStop: Bool
        var vehicleId: String
        var startedAt: Date
    }

    private struct Ended {
        var key: Key
        var endedAt: Date
        var idle: CompletedIdlePeriod?
        var stop: CompletedStop?
    }

    private static let completionRetention: TimeInterval = 65 * 60

    private var finished: [Key: Ended] = [:]
    private var lastZeroActiveAt: Date?
    private var closedThrough: Date?
    private var sessionOpen = false
    private var observedActive = false

    public init() {}

    public func refresh(
        active: [IdleRow], completed: [CompletedIdlePeriod],
        activeStops: [StopRow], completedStops: [CompletedStop],
        now: Date, retention: TimeInterval
    ) -> PresentationSnapshot {
        let source: [Ended] =
            completed.map { Ended(key: Key(isStop: false, vehicleId: $0.vehicleId, startedAt: $0.startedAt), endedAt: $0.endedAt, idle: $0, stop: nil) }
            + completedStops.map { Ended(key: Key(isStop: true, vehicleId: $0.vehicleId, startedAt: $0.offAt), endedAt: $0.backOnAt, idle: nil, stop: $0) }
        let floor = { self.closedThrough ?? .distantPast }

        if let zero = lastZeroActiveAt, zero + retention <= now { closeSession(zero + retention) }

        if !active.isEmpty || !activeStops.isEmpty {
            sessionOpen = true
            observedActive = true
            lastZeroActiveAt = nil
        } else if sessionOpen && observedActive && lastZeroActiveAt == nil {
            lastZeroActiveAt = now
        } else if !sessionOpen {
            if let expired = source.filter({ $0.endedAt <= now && $0.endedAt > floor() && $0.endedAt + retention <= now })
                .max(by: { $0.endedAt < $1.endedAt }) {
                closedThrough = expired.endedAt
            }
            if let recent = source.filter({ $0.endedAt <= now && $0.endedAt > floor() && $0.endedAt + retention > now })
                .max(by: { $0.endedAt < $1.endedAt }) {
                sessionOpen = true
                lastZeroActiveAt = recent.endedAt
            }
        }

        let cutoff = now - Self.completionRetention
        finished = finished.filter { $0.value.endedAt >= cutoff }

        var eligible = Set<Key>()
        if sessionOpen {
            for item in source where item.endedAt <= now && item.endedAt > floor() && item.endedAt >= cutoff {
                eligible.insert(item.key)
                if finished[item.key] == nil { finished[item.key] = item }
            }
        }

        var countdownEndsAt = lastZeroActiveAt.map { $0 + retention }
        if let end = countdownEndsAt, end <= now {
            closeSession(end)
            countdownEndsAt = nil
        }

        let shown = finished.values
            .filter { eligible.contains($0.key) && $0.endedAt + retention > now }
            .sorted { $0.endedAt != $1.endedAt ? $0.endedAt > $1.endedAt : $0.key.vehicleId < $1.key.vehicleId }
        let idleRows = shown.compactMap { e in e.idle.map { CompletedIdleRow(period: $0, sinceEnded: now.timeIntervalSince($0.endedAt)) } }
        let stopRows = shown.compactMap { e in e.stop.map { CompletedStopRow(stop: $0, sinceEnded: now.timeIntervalSince($0.backOnAt)) } }

        return PresentationSnapshot(
            isVisible: !active.isEmpty || !activeStops.isEmpty || countdownEndsAt != nil || !idleRows.isEmpty || !stopRows.isEmpty,
            activeRows: active, finishedRows: idleRows, countdownEndsAt: countdownEndsAt,
            stopRows: activeStops, finishedStopRows: stopRows)
    }

    public func reset() {
        finished.removeAll()
        lastZeroActiveAt = nil
        closedThrough = nil
        sessionOpen = false
        observedActive = false
    }

    private func closeSession(_ endedAt: Date) {
        finished.removeAll()
        lastZeroActiveAt = nil
        closedThrough = endedAt
        sessionOpen = false
        observedActive = false
    }
}
