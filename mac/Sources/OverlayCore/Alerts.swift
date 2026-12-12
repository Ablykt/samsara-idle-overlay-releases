import Foundation

/// Remembers which events already raised a notification, so each one alerts once,
/// including across app restarts.
public final class AlertLedger {
    private let fileURL: URL?
    private let memory: TimeInterval
    private var claimed: [String: Date]

    public init(fileURL: URL?, memory: TimeInterval = 48 * 3600) {
        self.fileURL = fileURL
        self.memory = memory
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([String: Date].self, from: data) {
            claimed = stored
        } else {
            claimed = [:]
        }
    }

    /// Returns the items not alerted before and records them.
    public func claim<T>(_ items: [T], now: Date, key: (T) -> String) -> [T] {
        let expired = claimed.filter { $0.value < now - memory }.map(\.key)
        expired.forEach { claimed.removeValue(forKey: $0) }
        var fresh: [T] = []
        for item in items {
            let k = key(item)
            if claimed[k] == nil {
                claimed[k] = now
                fresh.append(item)
            }
        }
        if !fresh.isEmpty || !expired.isEmpty { save() }
        return fresh
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(claimed).write(to: fileURL, options: .atomic)
        } catch {
            // Losing the ledger only risks a repeated alert.
        }
    }

    public static func idleKey(_ row: IdleRow) -> String {
        "idle|\(row.vehicleId)|\(Int64(row.startedAt.timeIntervalSince1970 * 1000))"
    }

    public static func stopKey(_ row: StopRow) -> String {
        "stop|\(row.vehicleId)|\(Int64(row.offAt.timeIntervalSince1970 * 1000))"
    }
}

/// Notification text, matching the Windows tray alerts.
public enum AlertFormatter {
    static let bodyBudget = 240
    public static let idleTitle = "Vehicle idle threshold reached"
    public static let stopTitle = "Truck stopped outside a yard"

    public static func idle(_ rows: [IdleRow]) -> (title: String, body: String) {
        guard !rows.isEmpty else { return (idleTitle, "") }
        let names = disambiguate(rows.map { ($0.vehicleName, $0.vehicleId) })
        if rows.count == 1 {
            let minutes = max(0, Int(rows[0].duration / 60))
            return (idleTitle, single(name: names[0], middle: " has been idle for \(minutes) \(minutes == 1 ? "minute" : "minutes") at ", place: rows[0].placeName))
        }
        let items = rows.enumerated().map { names[$0.offset] + " — " + place($0.element.placeName) }
        return (idleTitle, summary(prefix: "\(rows.count) vehicles reached the idle threshold: ", items: items))
    }

    public static func stop(_ rows: [StopRow], now: Date) -> (title: String, body: String) {
        guard !rows.isEmpty else { return (stopTitle, "") }
        let names = disambiguate(rows.map { ($0.vehicleName, $0.vehicleId) })
        if rows.count == 1 {
            let minutes = max(0, Int(now.timeIntervalSince(rows[0].offAt) / 60))
            return (stopTitle, single(name: names[0], middle: " has been stopped for \(minutes) \(minutes == 1 ? "minute" : "minutes") at ", place: rows[0].placeName))
        }
        let items = rows.enumerated().map { names[$0.offset] + " — " + place($0.element.placeName) }
        return (stopTitle, summary(prefix: "\(rows.count) trucks stopped outside a yard: ", items: items))
    }

    private static func single(name: String, middle: String, place rawPlace: String) -> String {
        var placeText = place(rawPlace)
        let n = Wording.truncate(name, max(1, bodyBudget - middle.count - placeText.count - 1))
        placeText = Wording.truncate(placeText, max(1, bodyBudget - n.count - middle.count - 1))
        return n + middle + placeText + "."
    }

    private static func summary(prefix: String, items: [String]) -> String {
        func build(_ included: [String], omitted: Int) -> String {
            omitted == 0
                ? prefix + Wording.joinNames(included) + "."
                : prefix + included.joined(separator: ", ") + ", and \(omitted) more."
        }
        var included: [String] = []
        for item in items {
            let candidate = included + [item]
            if build(candidate, omitted: items.count - candidate.count).count > bodyBudget { break }
            included = candidate
        }
        if included.isEmpty {
            return String(prefix.dropLast(2)) + "."
        }
        return build(included, omitted: items.count - included.count)
    }

    private static func disambiguate(_ rows: [(name: String, id: String)]) -> [String] {
        let names = rows.map { Wording.normalize($0.name) }
        var counts: [String: Int] = [:]
        names.forEach { counts[$0, default: 0] += 1 }
        return zip(names, rows).map { name, row in
            counts[name, default: 0] > 1 ? "\(name) (ID \(Wording.normalize(row.id)))" : name
        }
    }

    private static func place(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "Unregistered place" ? locationUnavailable : Wording.normalize(trimmed)
    }
}

/// Overlay text helpers shared with the UI.
public enum DurationText {
    /// "mm:ss" under an hour, "h:mm:ss" otherwise.
    public static func clock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public static func minutes(_ interval: TimeInterval) -> Int { max(0, Int(interval / 60)) }
}
