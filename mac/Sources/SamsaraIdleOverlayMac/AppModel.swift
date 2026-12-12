import Foundation
import Combine
import OverlayCore

/// Places loaded from Samsara, shared with the trackers' place-name lookup.
final class PlaceBox {
    var places: [PlaceDefinition] = []
}

/// Owns the Samsara session, computes what the overlay shows every second and raises alerts.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var snapshot = PresentationSnapshot.empty
    @Published private(set) var status: MonitorStatus = .setupRequired
    @Published private(set) var lastUpdate: Date?
    @Published private(set) var stopAlertsPaused = false
    @Published private(set) var placesState = "Not loaded"
    @Published private(set) var settings: AppSettings
    @Published private(set) var hasToken: Bool

    /// Called with (title, body, isStop) when a new alert should be posted.
    var onAlert: ((String, String, Bool) -> Void)?
    /// Called after every refresh so the menu bar and overlay can follow.
    var onRefresh: (() -> Void)?

    private let client: SamsaraClient
    private let placeBox: PlaceBox
    private let monitor: SamsaraMonitor
    private let presentation = PresentationService()
    private let idleLedger = AlertLedger(fileURL: AppPaths.supportDirectory.appendingPathComponent("idle-alerts.json"))
    private let stopLedger = AlertLedger(fileURL: AppPaths.supportDirectory.appendingPathComponent("stop-alerts.json"))

    private var token: String?
    private var placesLoaded = false
    private var placesFailed = false
    private var rules: StopPlaceRules?
    private var monitorTask: Task<Void, Never>?
    private var placesTask: Task<Void, Never>?
    private var timer: Timer?

    private static let placesRefreshInterval: TimeInterval = 6 * 3600
    private static let placesRetryInterval: TimeInterval = 2 * 60

    init() {
        settings = AppSettings.load()
        token = TokenStore.read()
        hasToken = token != nil
        let client = SamsaraClient()
        let box = PlaceBox()
        self.client = client
        self.placeBox = box
        let placeText: PlaceTextResolver = { point, geo in
            PlaceResolver.placeText(point, reverseGeo: geo, places: box.places)
        }
        monitor = SamsaraMonitor(source: client,
                                 idle: VehicleIdleTracker(placeText: placeText),
                                 stops: VehicleStopTracker(placeText: placeText))
        monitor.onChange = { [weak self] in
            self?.status = self?.monitor.status ?? .connecting
            self?.lastUpdate = self?.monitor.lastPageAt
        }
    }

    func start() {
        startSession()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func update(settings newValue: AppSettings) {
        let value = newValue.clamped()
        guard value != settings else { return }
        let exemptChanged = value.exemptPlaceNames != settings.exemptPlaceNames
        settings = value
        value.save()
        if exemptChanged { rebuildRules() }
        refresh()
    }

    /// Saves a new token (or removes it with nil) and restarts the Samsara session.
    func update(token newValue: String?) {
        let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            guard trimmed != token else { return }
            TokenStore.save(trimmed)
            token = trimmed
        } else {
            TokenStore.delete()
            token = nil
        }
        hasToken = token != nil
        startSession()
        refresh()
    }

    func reloadPlaces() {
        guard let token else { return }
        loadPlaces(token: token)
    }

    // MARK: Session

    private func startSession() {
        monitorTask?.cancel()
        placesTask?.cancel()
        monitor.reset()
        presentation.reset()
        placeBox.places = []
        placesLoaded = false
        placesFailed = false
        rules = nil
        guard let token else {
            status = .setupRequired
            placesState = "Not loaded"
            return
        }
        status = .connecting
        let monitor = self.monitor
        monitorTask = Task { @MainActor in
            await monitor.run(token: token)
        }
        loadPlaces(token: token)
    }

    private func loadPlaces(token: String) {
        placesTask?.cancel()
        placesState = placesLoaded ? placesState : "Loading addresses…"
        let client = self.client
        placesTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let wait: TimeInterval
                do {
                    let places = try await client.allPlaces(token: token)
                    guard let self, !Task.isCancelled else { return }
                    self.placeBox.places = places
                    self.placesLoaded = true
                    self.placesFailed = false
                    self.rebuildRules()
                    let yards = places.filter(\.isYard).count
                    self.placesState = "\(places.count) addresses, \(yards) \(yards == 1 ? "yard" : "yards")"
                    wait = Self.placesRefreshInterval
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.placesFailed = true
                    if !self.placesLoaded { self.placesState = "Couldn't load addresses – retrying" }
                    wait = Self.placesRetryInterval
                }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    private func rebuildRules() {
        rules = placesLoaded ? StopPlaceRules(places: placeBox.places, exemptPlaceNames: settings.exemptPlaceNames) : nil
    }

    // MARK: Refresh

    func refresh() {
        let now = Date()
        let s = settings
        let idle = monitor.idle
        let stops = monitor.stops
        let threshold = TimeInterval(s.thresholdMinutes * 60)
        let stopThreshold = TimeInterval(s.stoppedThresholdMinutes * 60)
        let since = now - 65 * 60

        let active = idle.visible(now: now, threshold: threshold, freshness: SamsaraMonitor.freshness)
        let completed = idle.completed(since: since).filter { $0.duration > threshold }
        let activeStops = rules.map { stops.visible(now: now, threshold: stopThreshold, rules: $0) } ?? []
        let completedStops = rules.map { stops.completed(since: since, threshold: stopThreshold, rules: $0) } ?? []

        let next = presentation.refresh(active: active, completed: completed, activeStops: activeStops,
                                        completedStops: completedStops, now: now,
                                        retention: TimeInterval(s.postIdleDisplayMinutes * 60))
        if next != snapshot { snapshot = next }
        let paused = rules == nil && placesFailed && token != nil
        if paused != stopAlertsPaused { stopAlertsPaused = paused }
        status = monitor.status
        lastUpdate = monitor.lastPageAt

        // Alert only while the feed is current, once per idle period or stop.
        if let last = monitor.lastPageAt, now.timeIntervalSince(last) <= 120 {
            let newIdle = idleLedger.claim(active, now: now, key: AlertLedger.idleKey)
            if s.idleAlertsEnabled && !newIdle.isEmpty {
                let text = AlertFormatter.idle(newIdle)
                onAlert?(text.title, text.body, false)
            }
            let newStops = stopLedger.claim(activeStops, now: now, key: AlertLedger.stopKey)
            if s.stopAlertsEnabled && !newStops.isEmpty {
                let text = AlertFormatter.stop(newStops, now: now)
                onAlert?(text.title, text.body, true)
            }
        }
        onRefresh?()
    }
}
