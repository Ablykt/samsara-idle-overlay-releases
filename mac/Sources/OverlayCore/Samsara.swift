import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SamsaraAPIError: Error, Sendable {
    public var statusCode: Int
    public var retryAfter: TimeInterval?
}

public struct SamsaraDataError: Error, Sendable {
    public var message: String
}

/// Reads the Samsara REST API (vehicle stats feed and addresses) with an API token.
public struct SamsaraClient: Sendable {
    public var baseURL: URL
    public var session: URLSession

    public init(baseURL: URL = URL(string: "https://api.samsara.com")!, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: Feed

    public func feedPage(token: String, after cursor: String?) async throws -> FeedPage {
        var query = [URLQueryItem(name: "types", value: "engineStates,gps")]
        if let cursor { query.append(URLQueryItem(name: "after", value: cursor)) }
        let root = try await getJSON(path: "/fleet/vehicles/stats/feed", query: query, token: token)
        return try Self.parseFeed(root)
    }

    public static func parseFeed(_ root: Any) throws -> FeedPage {
        guard let obj = root as? [String: Any], let data = obj["data"] as? [Any] else {
            throw SamsaraDataError(message: "Samsara feed response is missing its data array.")
        }
        guard let pagination = obj["pagination"] as? [String: Any],
              let cursor = pagination["endCursor"] as? String,
              !cursor.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw SamsaraDataError(message: "Samsara feed response is missing pagination.endCursor.")
        }
        guard let hasNext = pagination["hasNextPage"] as? Bool else {
            throw SamsaraDataError(message: "Samsara feed response is missing pagination.hasNextPage.")
        }
        var states: [EngineStateEvent] = []
        var gps: [GpsHeartbeat] = []
        var withoutEngine = 0
        for case let vehicle as [String: Any] in data {
            guard let id = vehicle["id"] as? String else { continue }
            let name = vehicle["name"] as? String ?? id
            var sawState = false
            for case let e as [String: Any] in (vehicle["engineStates"] as? [Any]) ?? [] {
                if let time = parseDate(e["time"]), let raw = e["value"] as? String, let value = EngineState(rawValue: raw) {
                    states.append(EngineStateEvent(vehicleId: id, vehicleName: name, time: time, value: value))
                    sawState = true
                }
            }
            if !sawState { withoutEngine += 1 }
            for case let g as [String: Any] in (vehicle["gps"] as? [Any]) ?? [] {
                guard let time = parseDate(g["time"]) else { continue }
                let geo = ((g["reverseGeo"] as? [String: Any])?["formattedLocation"] as? String)
                    .map(Wording.normalize).flatMap { $0.isEmpty ? nil : $0 }
                gps.append(GpsHeartbeat(vehicleId: id, time: time, latitude: number(g["latitude"]),
                                        longitude: number(g["longitude"]), reverseGeo: geo))
            }
        }
        return FeedPage(states: states, gps: gps, endCursor: cursor, hasNextPage: hasNext, vehiclesWithoutEngineState: withoutEngine)
    }

    // MARK: Places

    public func allPlaces(token: String) async throws -> [PlaceDefinition] {
        var places: [PlaceDefinition] = []
        var seen = Set<String>()
        var cursor: String?
        for _ in 0..<1000 {
            var query = [URLQueryItem(name: "limit", value: "512")]
            if let cursor { query.append(URLQueryItem(name: "after", value: cursor)) }
            let root = try await getJSON(path: "/places", query: query, token: token, retries: 2)
            let page = try Self.parsePlaces(root)
            places += page.places
            guard page.hasNextPage else { return places }
            guard seen.insert(page.endCursor).inserted else {
                throw SamsaraDataError(message: "Samsara places pagination repeated a cursor.")
            }
            cursor = page.endCursor
        }
        throw SamsaraDataError(message: "Samsara places pagination exceeded the maximum page count.")
    }

    public static func parsePlaces(_ root: Any) throws -> (places: [PlaceDefinition], endCursor: String, hasNextPage: Bool) {
        guard let obj = root as? [String: Any], let data = obj["data"] as? [Any],
              let pagination = obj["pagination"] as? [String: Any],
              let hasNext = pagination["hasNextPage"] as? Bool,
              let cursor = pagination["endCursor"] as? String else {
            throw SamsaraDataError(message: "Samsara places response has invalid pagination or data.")
        }
        if hasNext && cursor.trimmingCharacters(in: .whitespaces).isEmpty {
            throw SamsaraDataError(message: "Samsara places response has no cursor for its next page.")
        }
        return (data.compactMap { ($0 as? [String: Any]).flatMap(parsePlace) }, cursor, hasNext)
    }

    static func parsePlace(_ item: [String: Any]) -> PlaceDefinition? {
        guard let id = item["id"] as? String, !id.trimmingCharacters(in: .whitespaces).isEmpty,
              let name = item["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty,
              let fence = item["geofence"] as? [String: Any] else { return nil }
        let circle = fence["circle"].flatMap { $0 is NSNull ? nil : $0 }
        let polygon = fence["polygon"].flatMap { $0 is NSNull ? nil : $0 }
        let boundary: PlaceBoundary
        switch (circle, polygon) {
        case let (c as [String: Any], nil):
            guard let lat = number(c["latitude"], -90, 90), let lon = number(c["longitude"], -180, 180),
                  let r = number(c["radiusMeters"], .leastNonzeroMagnitude, .greatestFiniteMagnitude) else { return nil }
            boundary = .circle(center: GeoPoint(latitude: lat, longitude: lon), radiusMeters: r)
        case let (nil, p as [String: Any]):
            guard let raw = p["vertices"] as? [Any], raw.count >= 3 else { return nil }
            var vertices: [GeoPoint] = []
            for case let v as [String: Any] in raw {
                guard let lat = number(v["latitude"], -90, 90), let lon = number(v["longitude"], -180, 180) else { return nil }
                vertices.append(GeoPoint(latitude: lat, longitude: lon))
            }
            guard vertices.count == raw.count else { return nil }
            boundary = .polygon(vertices: vertices)
        default:
            return nil
        }
        let isYard = (item["placeTypes"] as? [Any])?.contains { ($0 as? String) == "yard" } ?? false
        return PlaceDefinition(id: id, name: name, boundary: boundary, isYard: isYard)
    }

    // MARK: HTTP

    private func getJSON(path: String, query: [URLQueryItem], token: String, retries: Int = 0) async throws -> Any {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        var request = URLRequest(url: components.url!, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var attempt = 0
        while true {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw SamsaraDataError(message: "Samsara returned a non-HTTP response.")
            }
            if (200..<300).contains(http.statusCode) {
                guard data.count <= 8 * 1024 * 1024 else { throw SamsaraDataError(message: "Samsara response is too large.") }
                do {
                    return try JSONSerialization.jsonObject(with: data)
                } catch {
                    throw SamsaraDataError(message: "Samsara response contains invalid JSON.")
                }
            }
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Self.parseRetryAfter)
            if http.statusCode == 429 && attempt < retries {
                let delay = retryAfter.map { $0 > 0 ? $0 : 1 } ?? 1
                if delay <= 30 {
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    continue
                }
            }
            throw SamsaraAPIError(statusCode: http.statusCode, retryAfter: retryAfter)
        }
    }

    static func parseRetryAfter(_ value: String) -> TimeInterval? {
        if let seconds = Double(value.trimmingCharacters(in: .whitespaces)) { return seconds }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: value).map { $0.timeIntervalSinceNow }
    }

    private static func number(_ value: Any?, _ lo: Double = -.greatestFiniteMagnitude, _ hi: Double = .greatestFiniteMagnitude) -> Double? {
        guard let n = value as? NSNumber else { return nil }
        let d = n.doubleValue
        return d.isFinite && d >= lo && d <= hi ? d : nil
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseDate(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        return isoFractional.date(from: s) ?? iso.date(from: s)
    }
}
