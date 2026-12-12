import Foundation

public typealias PlaceTextResolver = (GeoPoint, String?) -> String

private enum Merged {
    case state(EngineStateEvent)
    case gps(GpsHeartbeat)
}

/// Orders a page's events per vehicle by time, then by the given priority.
private func merge(
    _ states: [EngineStateEvent], _ gps: [GpsHeartbeat],
    statePriority: (EngineStateEvent) -> Int, gpsPriority: Int
) -> [(id: String, time: Date, event: Merged)] {
    let items: [(id: String, time: Date, priority: Int, event: Merged)] =
        states.map { ($0.vehicleId, $0.time, statePriority($0), Merged.state($0)) }
        + gps.map { ($0.vehicleId, $0.time, gpsPriority, Merged.gps($0)) }
    return items.sorted { a, b in
        if a.id != b.id { return a.id < b.id }
        if a.time != b.time { return a.time < b.time }
        return a.priority < b.priority
    }.map { ($0.id, $0.time, $0.event) }
}

private struct PeriodKey: Hashable {
    var vehicleId: String
    var startedAt: Date
}

private let completionRetention: TimeInterval = 65 * 60

// MARK: - Idle

/// Tracks engine-idle periods per vehicle from the Samsara stats feed.
public final class VehicleIdleTracker {
    private final class Vehicle {
        var name = ""
        var lastStateTime: Date?
        var lastStateValue: EngineState?
        var idleStart: Date?
        var latestTelemetry: Date?
        var gps: [Date: (GeoPoint, String?)] = [:]
    }

    private var vehicles: [String: Vehicle] = [:]
    private var completed: [PeriodKey: CompletedIdlePeriod] = [:]
    private var latestEventTime: Date?
    public var placeText: PlaceTextResolver

    public init(placeText: @escaping PlaceTextResolver = { p, geo in geo.map(Wording.normalize) ?? Wording.coordinates(p) }) {
        self.placeText = placeText
    }

    @discardableResult
    public func applyPage(states: [EngineStateEvent], gps: [GpsHeartbeat]) -> [CompletedIdlePeriod] {
        var produced: [CompletedIdlePeriod] = []
        for item in merge(states, gps, statePriority: { $0.value == .idle ? 0 : 2 }, gpsPriority: 1) {
            let v = vehicle(item.id)
            if v.latestTelemetry.map({ item.time > $0 }) ?? true { v.latestTelemetry = item.time }
            if latestEventTime.map({ item.time > $0 }) ?? true { latestEventTime = item.time }
            switch item.event {
            case let .state(s): apply(s, to: v, produced: &produced)
            case let .gps(g): apply(g, to: v)
            }
        }
        if let latest = latestEventTime {
            completed = completed.filter { $0.value.endedAt >= latest - completionRetention }
        }
        return produced
    }

    public func completed(since cutoff: Date) -> [CompletedIdlePeriod] {
        completed.values.filter { $0.endedAt >= cutoff }.sorted {
            $0.endedAt != $1.endedAt ? $0.endedAt < $1.endedAt : $0.vehicleId < $1.vehicleId
        }
    }

    /// Vehicles idling longer than `threshold` whose telemetry is no older than `freshness`.
    public func visible(now: Date, threshold: TimeInterval, freshness: TimeInterval) -> [IdleRow] {
        vehicles.compactMap { id, v -> IdleRow? in
            guard let start = v.idleStart, let latest = v.latestTelemetry else { return nil }
            let duration = now.timeIntervalSince(start)
            guard duration >= 0, duration > threshold, latest <= now, now.timeIntervalSince(latest) <= freshness else { return nil }
            return IdleRow(vehicleId: id, vehicleName: v.name, duration: duration, placeName: location(v), startedAt: start)
        }.sorted { $0.duration != $1.duration ? $0.duration > $1.duration : $0.vehicleId < $1.vehicleId }
    }

    public func hasFreshTelemetry(now: Date, freshness: TimeInterval) -> Bool {
        vehicles.values.contains { v in
            guard let t = v.latestTelemetry else { return false }
            return t <= now && now.timeIntervalSince(t) <= freshness
        }
    }

    public func clear() {
        vehicles.removeAll()
        completed.removeAll()
        latestEventTime = nil
    }

    private func apply(_ s: EngineStateEvent, to v: Vehicle, produced: inout [CompletedIdlePeriod]) {
        if let last = v.lastStateTime {
            if s.time < last || (s.time == last && (v.lastStateValue != .idle || s.value == .idle)) { return }
        }
        v.lastStateTime = s.time
        v.lastStateValue = s.value
        v.name = s.vehicleName
        if s.value == .idle {
            if v.idleStart == nil {
                v.idleStart = s.time
                v.gps.removeAll()
            }
            return
        }
        if let start = v.idleStart, s.time > start {
            let key = PeriodKey(vehicleId: s.vehicleId, startedAt: start)
            if completed[key] == nil {
                let period = CompletedIdlePeriod(
                    vehicleId: s.vehicleId, vehicleName: s.vehicleName, startedAt: start, endedAt: s.time,
                    duration: s.time.timeIntervalSince(start), placeName: location(v, endedAt: s.time))
                completed[key] = period
                produced.append(period)
            }
        }
        v.idleStart = nil
        v.gps.removeAll()
    }

    private func apply(_ g: GpsHeartbeat, to v: Vehicle) {
        guard let start = v.idleStart, g.time >= start, let point = g.point, v.gps[g.time] == nil else { return }
        v.gps[g.time] = (point, g.reverseGeo)
    }

    private func location(_ v: Vehicle, endedAt: Date? = nil) -> String {
        let candidate = v.gps
            .filter { endedAt == nil || $0.key <= endedAt! }
            .max { $0.key < $1.key }
        guard let (point, geo) = candidate?.value else { return locationUnavailable }
        return placeText(point, geo)
    }

    private func vehicle(_ id: String) -> Vehicle {
        if let v = vehicles[id] { return v }
        let v = Vehicle()
        vehicles[id] = v
        return v
    }
}

// MARK: - Stops

/// Tracks engine-off stops per vehicle (capped at 4 hours) from the Samsara stats feed.
public final class VehicleStopTracker {
    public static let cap: TimeInterval = 4 * 3600
    private static let maxRecentGps = 50

    private final class OpenStop {
        let offAt: Date
        var position: GpsHeartbeat?
        var place: String?
        init(offAt: Date) { self.offAt = offAt }
    }

    private final class Vehicle {
        var name = ""
        var lastStateTime: Date?
        var lastStateValue: EngineState?
        var stop: OpenStop?
        var recent: [GpsHeartbeat] = []
    }

    private var vehicles: [String: Vehicle] = [:]
    private var completed: [(stop: CompletedStop, position: GeoPoint)] = []
    private var latestEventTime: Date?
    public var placeText: PlaceTextResolver

    public init(placeText: @escaping PlaceTextResolver = { p, _ in Wording.coordinates(p) }) {
        self.placeText = placeText
    }

    public func applyPage(states: [EngineStateEvent], gps: [GpsHeartbeat]) {
        for item in merge(states, gps, statePriority: { _ in 1 }, gpsPriority: 0) {
            let v = vehicle(item.id)
            if latestEventTime.map({ item.time > $0 }) ?? true { latestEventTime = item.time }
            switch item.event {
            case let .state(s): apply(s, to: v)
            case let .gps(g): apply(g, to: v)
            }
        }
        if let latest = latestEventTime {
            completed.removeAll { $0.stop.backOnAt < latest - completionRetention }
        }
    }

    public func visible(now: Date, threshold: TimeInterval, rules: StopPlaceRules) -> [StopRow] {
        vehicles.compactMap { id, v -> StopRow? in
            guard let stop = v.stop, let pos = stop.position?.point else { return nil }
            let duration = now.timeIntervalSince(stop.offAt)
            guard duration > threshold, duration <= Self.cap, !rules.isExempt(pos) else { return nil }
            return StopRow(vehicleId: id, vehicleName: v.name, offAt: stop.offAt, duration: duration, placeName: place(stop))
        }.sorted { $0.duration != $1.duration ? $0.duration > $1.duration : $0.vehicleId < $1.vehicleId }
    }

    public func completed(since cutoff: Date, threshold: TimeInterval, rules: StopPlaceRules) -> [CompletedStop] {
        completed
            .filter { $0.stop.backOnAt >= cutoff && $0.stop.duration > threshold && !rules.isExempt($0.position) }
            .map(\.stop)
            .sorted { $0.backOnAt != $1.backOnAt ? $0.backOnAt < $1.backOnAt : $0.vehicleId < $1.vehicleId }
    }

    public func clear() {
        vehicles.removeAll()
        completed.removeAll()
        latestEventTime = nil
    }

    private func apply(_ s: EngineStateEvent, to v: Vehicle) {
        if let last = v.lastStateTime, s.time < last { return }
        let previous = v.lastStateValue
        v.lastStateTime = s.time
        v.lastStateValue = s.value
        v.name = s.vehicleName
        if s.value == .off {
            if previous != .off && v.stop == nil {
                let stop = OpenStop(offAt: s.time)
                stop.position = v.recent.last { $0.time <= s.time }
                v.stop = stop
            }
            return
        }
        if let stop = v.stop, s.time > stop.offAt {
            let duration = s.time.timeIntervalSince(stop.offAt)
            if let pos = stop.position?.point, duration <= Self.cap {
                completed.append((CompletedStop(
                    vehicleId: s.vehicleId, vehicleName: s.vehicleName, offAt: stop.offAt, backOnAt: s.time,
                    duration: duration, placeName: place(stop)), pos))
            }
        }
        v.stop = nil
    }

    private func apply(_ g: GpsHeartbeat, to v: Vehicle) {
        guard g.point != nil else { return }
        v.recent.append(g)
        if v.recent.count > Self.maxRecentGps { v.recent.removeFirst() }
        if let stop = v.stop, stop.position == nil { stop.position = g }
    }

    private func place(_ stop: OpenStop) -> String {
        if stop.place == nil, let pos = stop.position, let point = pos.point {
            stop.place = placeText(point, pos.reverseGeo)
        }
        return stop.place ?? locationUnavailable
    }

    private func vehicle(_ id: String) -> Vehicle {
        if let v = vehicles[id] { return v }
        let v = Vehicle()
        vehicles[id] = v
        return v
    }
}
