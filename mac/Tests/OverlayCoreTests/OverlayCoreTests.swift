import XCTest
@testable import OverlayCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
private func state(_ id: String, _ minutes: Double, _ value: EngineState, name: String? = nil) -> EngineStateEvent {
    EngineStateEvent(vehicleId: id, vehicleName: name ?? "Truck \(id)", time: at(minutes), value: value)
}
private func gps(_ id: String, _ minutes: Double, _ lat: Double, _ lon: Double, geo: String? = nil) -> GpsHeartbeat {
    GpsHeartbeat(vehicleId: id, time: at(minutes), latitude: lat, longitude: lon, reverseGeo: geo)
}

final class IdleTrackerTests: XCTestCase {
    func testIdlePastThresholdIsVisibleWithLocation() {
        let tracker = VehicleIdleTracker()
        tracker.applyPage(states: [state("1", 0, .on), state("1", 1, .idle)], gps: [gps("1", 2, 36.1, -115.1, geo: "  Main   St ")])
        XCTAssertTrue(tracker.visible(now: at(5), threshold: 300, freshness: 900).isEmpty, "4 min idle is under a 5 min threshold")
        let rows = tracker.visible(now: at(7), threshold: 300, freshness: 900)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].placeName, "Main St")
        XCTAssertEqual(rows[0].duration, 360, accuracy: 0.001)
        XCTAssertTrue(tracker.visible(now: at(30), threshold: 300, freshness: 900).isEmpty, "stale telemetry hides the row")
    }

    func testIdleEndsIntoCompletedPeriod() {
        let tracker = VehicleIdleTracker()
        tracker.applyPage(states: [state("1", 0, .idle)], gps: [])
        let done = tracker.applyPage(states: [state("1", 8, .on)], gps: [])
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done[0].duration, 480, accuracy: 0.001)
        XCTAssertEqual(done[0].placeName, locationUnavailable)
        XCTAssertTrue(tracker.visible(now: at(9), threshold: 60, freshness: 900).isEmpty)
    }
}

final class StopTrackerTests: XCTestCase {
    let yard = PlaceDefinition(id: "y", name: "Yard", boundary: .circle(center: GeoPoint(latitude: 36.0, longitude: -115.0), radiusMeters: 100), isYard: true)

    func testStopOutsideYardIsVisible() {
        let tracker = VehicleStopTracker()
        let rules = StopPlaceRules(places: [yard], exemptPlaceNames: [])
        tracker.applyPage(states: [state("1", 0, .on), state("1", 1, .off)], gps: [gps("1", 0.5, 36.5, -115.5)])
        XCTAssertEqual(tracker.visible(now: at(12), threshold: 600, rules: rules).count, 1)
        XCTAssertTrue(tracker.visible(now: at(5), threshold: 600, rules: rules).isEmpty)
    }

    func testStopNearYardIsExempt() {
        let tracker = VehicleStopTracker()
        let rules = StopPlaceRules(places: [yard], exemptPlaceNames: [])
        // ~200 m from the yard's edge: inside the 250 m buffer.
        tracker.applyPage(states: [state("1", 0, .on), state("1", 1, .off)], gps: [gps("1", 0.5, 36.0027, -115.0)])
        XCTAssertTrue(tracker.visible(now: at(20), threshold: 600, rules: rules).isEmpty)
    }

    func testExemptAddressByName() {
        let shop = PlaceDefinition(id: "s", name: "Mechanic Shop LVR",
                                   boundary: .polygon(vertices: [GeoPoint(latitude: 36.4, longitude: -115.6), GeoPoint(latitude: 36.6, longitude: -115.6),
                                                                  GeoPoint(latitude: 36.6, longitude: -115.4), GeoPoint(latitude: 36.4, longitude: -115.4)]))
        let tracker = VehicleStopTracker()
        tracker.applyPage(states: [state("1", 0, .on), state("1", 1, .off)], gps: [gps("1", 0.5, 36.5, -115.5)])
        let exempt = StopPlaceRules(places: [shop], exemptPlaceNames: StopPlaceRules.defaultExemptPlaceNames)
        XCTAssertTrue(tracker.visible(now: at(20), threshold: 600, rules: exempt).isEmpty)
        let notExempt = StopPlaceRules(places: [shop], exemptPlaceNames: [])
        XCTAssertEqual(tracker.visible(now: at(20), threshold: 600, rules: notExempt).count, 1)
    }

    func testStopsOverFourHoursAreDropped() {
        let tracker = VehicleStopTracker()
        let rules = StopPlaceRules(places: [], exemptPlaceNames: [])
        tracker.applyPage(states: [state("1", 0, .off)], gps: [gps("1", 0, 36.5, -115.5)])
        XCTAssertTrue(tracker.visible(now: at(241), threshold: 600, rules: rules).isEmpty)
    }
}

final class PlaceTests: XCTestCase {
    func testSmallestContainingPlaceWins() {
        let big = PlaceDefinition(id: "b", name: "Big", boundary: .circle(center: GeoPoint(latitude: 36, longitude: -115), radiusMeters: 5000))
        let small = PlaceDefinition(id: "s", name: "Small", boundary: .circle(center: GeoPoint(latitude: 36, longitude: -115), radiusMeters: 50))
        XCTAssertEqual(PlaceResolver.resolve(GeoPoint(latitude: 36, longitude: -115), in: [big, small]), "Small")
        XCTAssertEqual(PlaceResolver.placeText(GeoPoint(latitude: 10, longitude: 10), reverseGeo: nil, places: [big]), "10.00000, 10.00000")
    }

    func testParsePlacesAndFeed() throws {
        let places: [String: Any] = [
            "data": [["id": "1", "name": "Yard A", "placeTypes": ["yard"],
                      "geofence": ["circle": ["latitude": 36.0, "longitude": -115.0, "radiusMeters": 120]]],
                     ["id": "2", "name": "No fence"]],
            "pagination": ["endCursor": "", "hasNextPage": false],
        ]
        let page = try SamsaraClient.parsePlaces(places)
        XCTAssertEqual(page.places.count, 1)
        XCTAssertTrue(page.places[0].isYard)

        let feed: [String: Any] = [
            "data": [["id": "v1", "name": "T-1",
                      "engineStates": [["time": "2027-01-01T10:00:00.123Z", "value": "Idle"]],
                      "gps": [["time": "2027-01-01T10:00:01Z", "latitude": 36.1, "longitude": -115.2,
                               "reverseGeo": ["formattedLocation": "Las Vegas, NV"]]]],
                     ["id": "v2", "name": "T-2"]],
            "pagination": ["endCursor": "abc", "hasNextPage": true],
        ]
        let parsed = try SamsaraClient.parseFeed(feed)
        XCTAssertEqual(parsed.states.first?.value, .idle)
        XCTAssertEqual(parsed.gps.first?.reverseGeo, "Las Vegas, NV")
        XCTAssertEqual(parsed.vehiclesWithoutEngineState, 1)
        XCTAssertTrue(parsed.hasNextPage)
    }
}

final class PresentationTests: XCTestCase {
    func testFinishedRowsLingerForRetention() {
        let service = PresentationService()
        let row = IdleRow(vehicleId: "1", vehicleName: "T", duration: 400, placeName: "X", startedAt: at(0))
        var snap = service.refresh(active: [row], completed: [], activeStops: [], completedStops: [], now: at(7), retention: 120)
        XCTAssertTrue(snap.isVisible)
        let done = CompletedIdlePeriod(vehicleId: "1", vehicleName: "T", startedAt: at(0), endedAt: at(8), duration: 480, placeName: "X")
        snap = service.refresh(active: [], completed: [done], activeStops: [], completedStops: [], now: at(8.1), retention: 120)
        XCTAssertTrue(snap.isVisible)
        XCTAssertEqual(snap.finishedRows.count, 1)
        snap = service.refresh(active: [], completed: [done], activeStops: [], completedStops: [], now: at(11), retention: 120)
        XCTAssertFalse(snap.isVisible)
    }
}

final class AlertTests: XCTestCase {
    func testLedgerClaimsOnce() {
        let ledger = AlertLedger(fileURL: nil)
        let row = IdleRow(vehicleId: "1", vehicleName: "T", duration: 400, placeName: "X", startedAt: at(0))
        XCTAssertEqual(ledger.claim([row], now: at(7), key: AlertLedger.idleKey).count, 1)
        XCTAssertEqual(ledger.claim([row], now: at(8), key: AlertLedger.idleKey).count, 0)
    }

    func testFormatting() {
        let one = AlertFormatter.idle([IdleRow(vehicleId: "1", vehicleName: "T-1", duration: 360, placeName: "Yard", startedAt: at(0))])
        XCTAssertEqual(one.body, "T-1 has been idle for 6 minutes at Yard.")
        let stops = [StopRow(vehicleId: "1", vehicleName: "A", offAt: at(0), duration: 0, placeName: "P1"),
                     StopRow(vehicleId: "2", vehicleName: "A", offAt: at(0), duration: 0, placeName: "P2")]
        XCTAssertEqual(AlertFormatter.stop(stops, now: at(11)).body,
                       "2 trucks stopped outside a yard: A (ID 1) — P1 and A (ID 2) — P2.")
        XCTAssertEqual(DurationText.clock(3725), "1:02:05")
        XCTAssertEqual(DurationText.clock(65), "01:05")
    }
}

@MainActor
final class MonitorTests: XCTestCase {
    struct FakeFeed: FeedSource {
        var pages: [String?: Result<FeedPage, Error>]
        func feedPage(token: String, after cursor: String?) async throws -> FeedPage {
            try pages[cursor, default: .failure(SamsaraAPIError(statusCode: 500, retryAfter: nil))].get()
        }
    }

    func testReadsAllPagesAndRejectsBadToken() async {
        let now = Date()
        let p1 = FeedPage(states: [EngineStateEvent(vehicleId: "1", vehicleName: "T", time: now, value: .idle)], gps: [], endCursor: "c1", hasNextPage: true, vehiclesWithoutEngineState: 0)
        let p2 = FeedPage(states: [], gps: [], endCursor: "c2", hasNextPage: false, vehiclesWithoutEngineState: 0)
        let monitor = SamsaraMonitor(source: FakeFeed(pages: [nil: .success(p1), "c1": .success(p2)]),
                                     idle: VehicleIdleTracker(), stops: VehicleStopTracker(), sleep: { _ in })
        await monitor.runOnce(token: "t")
        XCTAssertEqual(monitor.status, .connected)
        XCTAssertNotNil(monitor.lastPageAt)

        let rejected = SamsaraMonitor(source: FakeFeed(pages: [nil: .failure(SamsaraAPIError(statusCode: 401, retryAfter: nil))]),
                                      idle: VehicleIdleTracker(), stops: VehicleStopTracker(), sleep: { _ in })
        await rejected.run(token: "t")
        XCTAssertEqual(rejected.status, .authorizationFailed)
    }
}
