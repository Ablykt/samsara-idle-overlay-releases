import Foundation

public enum MonitorStatus: Equatable, Sendable {
    case setupRequired
    case connecting
    case connected
    case dataDelayed
    case retrying
    case authorizationFailed

    public var label: String {
        switch self {
        case .setupRequired: return "Add your Samsara API token in Settings"
        case .connecting: return "Connecting to Samsara…"
        case .connected: return "Connected"
        case .dataDelayed: return "Connected – data delayed"
        case .retrying: return "Can't reach Samsara – retrying"
        case .authorizationFailed: return "Samsara rejected the API token"
        }
    }
}

public protocol FeedSource {
    func feedPage(token: String, after cursor: String?) async throws -> FeedPage
}

extension SamsaraClient: FeedSource {}

/// Polls the Samsara stats feed every 5 seconds and feeds both trackers.
@MainActor
public final class SamsaraMonitor {
    public static let pollInterval: TimeInterval = 5
    public static let freshness: TimeInterval = 15 * 60
    static let maxBackoff: TimeInterval = 60

    private let source: FeedSource
    public let idle: VehicleIdleTracker
    public let stops: VehicleStopTracker
    private let sleep: (TimeInterval) async throws -> Void

    private var cursor: String?
    private var failureCount = 0
    public private(set) var status: MonitorStatus = .connecting
    public private(set) var lastPageAt: Date?
    public var onChange: (() -> Void)?

    public init(source: FeedSource, idle: VehicleIdleTracker, stops: VehicleStopTracker,
                sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.source = source
        self.idle = idle
        self.stops = stops
        self.sleep = sleep
    }

    public func reset() {
        cursor = nil
        failureCount = 0
        lastPageAt = nil
        idle.clear()
        stops.clear()
        setStatus(.connecting)
    }

    /// Runs until cancelled or the token is missing or rejected.
    public func run(token: String) async {
        while !Task.isCancelled {
            await runOnce(token: token)
            if status == .setupRequired || status == .authorizationFailed || Task.isCancelled { return }
            if status != .retrying {
                try? await sleep(Self.pollInterval)
            }
        }
    }

    public func runOnce(token: String) async {
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setStatus(.setupRequired)
            return
        }
        var restarted = false
        var pages = 0
        while !Task.isCancelled {
            let requested = cursor
            let page: FeedPage
            do {
                if pages >= 1000 { throw SamsaraDataError(message: "Too many feed pages.") }
                page = try await source.feedPage(token: token, after: requested)
                pages += 1
            } catch let error as SamsaraAPIError where error.statusCode == 401 || error.statusCode == 403 {
                setStatus(.authorizationFailed)
                return
            } catch let error as SamsaraAPIError where error.statusCode == 400 && requested != nil && !restarted {
                // The cursor expired: start a new snapshot once.
                cursor = nil
                idle.clear()
                stops.clear()
                restarted = true
                continue
            } catch let error as SamsaraAPIError {
                await waitForRetry(error.retryAfter)
                return
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                await waitForRetry(nil)
                return
            }
            if Task.isCancelled { return }
            failureCount = 0
            idle.applyPage(states: page.states, gps: page.gps)
            stops.applyPage(states: page.states, gps: page.gps)
            lastPageAt = Date()
            cursor = page.endCursor
            setStatus(idle.hasFreshTelemetry(now: Date(), freshness: Self.freshness) ? .connected : .dataDelayed)
            onChange?()
            if !page.hasNextPage || page.endCursor == requested { return }
        }
    }

    private func waitForRetry(_ retryAfter: TimeInterval?) async {
        setStatus(.retrying)
        let exponent = min(failureCount, 4)
        failureCount += 1
        let backoff = min(Self.maxBackoff, Self.pollInterval * Double(1 << exponent))
        let delay = max(backoff, retryAfter ?? 0)
        try? await sleep(delay)
    }

    private func setStatus(_ value: MonitorStatus) {
        guard status != value else { return }
        status = value
        onChange?()
    }
}
