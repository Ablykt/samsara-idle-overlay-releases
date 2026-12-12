import Foundation

public enum PlaceBoundary: Equatable, Sendable {
    case circle(center: GeoPoint, radiusMeters: Double)
    case polygon(vertices: [GeoPoint])
}

/// A Samsara address with a geofence. `isYard` comes from its "yard" place type.
public struct PlaceDefinition: Equatable, Sendable {
    public var id: String
    public var name: String
    public var boundary: PlaceBoundary
    public var isYard: Bool

    public init(id: String, name: String, boundary: PlaceBoundary, isYard: Bool = false) {
        self.id = id
        self.name = name
        self.boundary = boundary
        self.isYard = isYard
    }
}

/// Geometry and lookup for Samsara geofences (same rules as the Windows app).
public enum PlaceResolver {
    static let earthRadiusMeters = 6_371_008.8

    /// Name of the smallest geofence containing the point, if any.
    public static func resolve(_ point: GeoPoint, in places: [PlaceDefinition]) -> String? {
        guard isValid(point) else { return nil }
        return places
            .filter { contains($0.boundary, point) }
            .sorted { lhs, rhs in
                let la = area(lhs.boundary), ra = area(rhs.boundary)
                if la != ra { return la < ra }
                if lhs.id != rhs.id { return lhs.id < rhs.id }
                return lhs.name < rhs.name
            }
            .first?.name
    }

    /// Text shown for a location: geofence name, else Samsara's reverse-geocoded address, else coordinates.
    public static func placeText(_ point: GeoPoint, reverseGeo: String?, places: [PlaceDefinition]) -> String {
        if let name = resolve(point, in: places), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Wording.normalize(name)
        }
        if let reverseGeo, !reverseGeo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Wording.normalize(reverseGeo)
        }
        return Wording.coordinates(point)
    }

    public static func distanceToBoundaryMeters(_ boundary: PlaceBoundary, _ point: GeoPoint) -> Double {
        guard isValid(point) else { return .infinity }
        switch boundary {
        case let .circle(center, radius):
            guard isValid(center), radius.isFinite, radius > 0 else { return .infinity }
            return max(0, distanceMeters(center, point) - radius)
        case let .polygon(vertices):
            guard vertices.count >= 3, vertices.allSatisfy(isValid) else { return .infinity }
            if containsPolygon(vertices, point) { return 0 }
            let scale = 111_195.0802335329
            let cosLat = cos(point.latitude * .pi / 180)
            let projected = vertices.map { v in
                (x: normalizeLongitude(v.longitude - point.longitude) * cosLat * scale,
                 y: (v.latitude - point.latitude) * scale)
            }
            var best = Double.infinity
            for i in projected.indices {
                best = min(best, distanceToSegment(projected[i], projected[(i + 1) % projected.count]))
            }
            return best
        }
    }

    static func contains(_ boundary: PlaceBoundary, _ point: GeoPoint) -> Bool {
        switch boundary {
        case let .circle(center, radius):
            return isValid(center) && radius.isFinite && radius > 0
                && distanceMeters(center, point) <= radius + 1e-6
        case let .polygon(vertices):
            return containsPolygon(vertices, point)
        }
    }

    private static func distanceToSegment(_ s: (x: Double, y: Double), _ e: (x: Double, y: Double)) -> Double {
        let dx = e.x - s.x, dy = e.y - s.y
        let len = dx * dx + dy * dy
        let t = len == 0 ? 0 : min(1, max(0, -(s.x * dx + s.y * dy) / len))
        let px = s.x + t * dx, py = s.y + t * dy
        return (px * px + py * py).squareRoot()
    }

    private static func containsPolygon(_ vertices: [GeoPoint], _ point: GeoPoint) -> Bool {
        guard vertices.count >= 3, vertices.allSatisfy(isValid) else { return false }
        let ref = vertices[0].longitude
        let poly = unwrap(vertices, ref)
        let p = GeoPoint(latitude: point.latitude, longitude: ref + normalizeLongitude(point.longitude - ref))
        var inside = false
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            if isOnSegment(p, a, b) { return true }
            if (a.latitude > p.latitude) != (b.latitude > p.latitude) {
                let x = (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude
                if p.longitude < x { inside.toggle() }
            }
        }
        return inside
    }

    private static func isOnSegment(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Bool {
        let cross = (p.longitude - a.longitude) * (b.latitude - a.latitude) - (p.latitude - a.latitude) * (b.longitude - a.longitude)
        let scale = max(1, abs(b.latitude - a.latitude) + abs(b.longitude - a.longitude))
        if abs(cross) > 1e-10 * scale { return false }
        return p.latitude >= min(a.latitude, b.latitude) - 1e-10
            && p.latitude <= max(a.latitude, b.latitude) + 1e-10
            && p.longitude >= min(a.longitude, b.longitude) - 1e-10
            && p.longitude <= max(a.longitude, b.longitude) + 1e-10
    }

    private static func area(_ boundary: PlaceBoundary) -> Double {
        switch boundary {
        case let .circle(_, radius):
            return radius.isFinite && radius > 0 ? Double.pi * radius * radius : .infinity
        case let .polygon(vertices):
            guard vertices.count >= 3, vertices.allSatisfy(isValid) else { return .infinity }
            let avgLat = vertices.map(\.latitude).reduce(0, +) / Double(vertices.count)
            let k = cos(avgLat * .pi / 180)
            let poly = unwrap(vertices, vertices[0].longitude)
            var sum = 0.0
            for i in poly.indices {
                let a = poly[i], b = poly[(i + 1) % poly.count]
                let x1 = a.longitude * .pi / 180 * k * earthRadiusMeters
                let y1 = a.latitude * .pi / 180 * earthRadiusMeters
                let x2 = b.longitude * .pi / 180 * k * earthRadiusMeters
                let y2 = b.latitude * .pi / 180 * earthRadiusMeters
                sum += x1 * y2 - x2 * y1
            }
            return abs(sum) / 2
        }
    }

    static func distanceMeters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let p1 = a.latitude * .pi / 180, p2 = b.latitude * .pi / 180
        let dp = p2 - p1
        let dl = normalizeLongitude(b.longitude - a.longitude) * .pi / 180
        let h = pow(sin(dp / 2), 2) + cos(p1) * cos(p2) * pow(sin(dl / 2), 2)
        return 2 * earthRadiusMeters * asin(min(1, max(0, h)).squareRoot())
    }

    static func isValid(_ p: GeoPoint) -> Bool {
        p.latitude.isFinite && p.longitude.isFinite
            && (-90.0...90.0).contains(p.latitude) && (-180.0...180.0).contains(p.longitude)
    }

    private static func unwrap(_ vertices: [GeoPoint], _ ref: Double) -> [GeoPoint] {
        vertices.map { GeoPoint(latitude: $0.latitude, longitude: ref + normalizeLongitude($0.longitude - ref)) }
    }

    private static func normalizeLongitude(_ value: Double) -> Double {
        var l = value.truncatingRemainder(dividingBy: 360)
        if l > 180 { l -= 360 } else if l < -180 { l += 360 }
        return l
    }
}

/// Decides which stop locations don't count as "outside a yard".
public struct StopPlaceRules: Sendable {
    public static let yardBufferMeters = 250.0
    public static let defaultExemptPlaceNames = ["Mechanic Shop LVR", "TEC Equipment - Las Vegas"]

    private let yards: [PlaceDefinition]
    private let exemptPlaces: [PlaceDefinition]

    public init(places: [PlaceDefinition], exemptPlaceNames: [String]) {
        let exempt = Set(exemptPlaceNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty })
        yards = places.filter(\.isYard)
        exemptPlaces = places.filter {
            !$0.isYard && exempt.contains($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }

    /// Within 250 m of any Samsara yard, or inside an exempt address's geofence.
    public func isExempt(_ point: GeoPoint) -> Bool {
        if yards.contains(where: { PlaceResolver.distanceToBoundaryMeters($0.boundary, point) <= Self.yardBufferMeters }) {
            return true
        }
        return exemptPlaces.contains { PlaceResolver.distanceToBoundaryMeters($0.boundary, point) == 0 }
    }
}
