import Foundation

public enum EngineState: String, Sendable {
    case off = "Off"
    case on = "On"
    case idle = "Idle"
}

public struct EngineStateEvent: Equatable, Sendable {
    public var vehicleId: String
    public var vehicleName: String
    public var time: Date
    public var value: EngineState

    public init(vehicleId: String, vehicleName: String, time: Date, value: EngineState) {
        self.vehicleId = vehicleId
        self.vehicleName = vehicleName
        self.time = time
        self.value = value
    }
}

public struct GpsHeartbeat: Equatable, Sendable {
    public var vehicleId: String
    public var time: Date
    public var latitude: Double?
    public var longitude: Double?
    public var reverseGeo: String?

    public init(vehicleId: String, time: Date, latitude: Double?, longitude: Double?, reverseGeo: String? = nil) {
        self.vehicleId = vehicleId
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.reverseGeo = reverseGeo
    }

    /// The heartbeat's position, when it carries valid coordinates.
    var point: GeoPoint? {
        guard let lat = latitude, let lon = longitude, lat.isFinite, lon.isFinite,
              (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else { return nil }
        return GeoPoint(latitude: lat, longitude: lon)
    }
}

public struct FeedPage: Sendable {
    public var states: [EngineStateEvent]
    public var gps: [GpsHeartbeat]
    public var endCursor: String
    public var hasNextPage: Bool
    public var vehiclesWithoutEngineState: Int
}

public struct GeoPoint: Equatable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A vehicle that is idling right now, past the threshold.
public struct IdleRow: Equatable, Sendable {
    public var vehicleId: String
    public var vehicleName: String
    public var duration: TimeInterval
    public var placeName: String
    public var startedAt: Date
}

public struct CompletedIdlePeriod: Equatable, Sendable {
    public var vehicleId: String
    public var vehicleName: String
    public var startedAt: Date
    public var endedAt: Date
    public var duration: TimeInterval
    public var placeName: String
}

/// A vehicle whose engine is off outside a yard, past the threshold.
public struct StopRow: Equatable, Sendable {
    public var vehicleId: String
    public var vehicleName: String
    public var offAt: Date
    public var duration: TimeInterval
    public var placeName: String
}

public struct CompletedStop: Equatable, Sendable {
    public var vehicleId: String
    public var vehicleName: String
    public var offAt: Date
    public var backOnAt: Date
    public var duration: TimeInterval
    public var placeName: String
}

public enum Wording {
    /// Collapses runs of whitespace to single spaces and trims the ends.
    public static func normalize(_ value: String) -> String {
        value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func truncate(_ value: String, _ maxLength: Int) -> String {
        if maxLength <= 0 { return "" }
        if value.count <= maxLength { return value }
        if maxLength == 1 { return "…" }
        return String(value.prefix(maxLength - 1)) + "…"
    }

    public static func coordinates(_ point: GeoPoint) -> String {
        String(format: "%.5f, %.5f", locale: Locale(identifier: "en_US_POSIX"), point.latitude, point.longitude)
    }

    public static func joinNames(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return names[0] + " and " + names[1]
        default: return names.dropLast().joined(separator: ", ") + ", and " + names[names.count - 1]
        }
    }
}

public let locationUnavailable = "Location unavailable"
