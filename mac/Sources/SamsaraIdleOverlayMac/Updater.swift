import AppKit

/// A Mac build published on GitHub as a pre-release tagged mac-build-<number>.
struct AvailableUpdate: Equatable {
    var build: Int
    var title: String
    var notes: String
    var zipURL: URL
}

/// Finds newer Mac builds on the releases repo and installs them in place of the running app.
@MainActor
final class Updater {
    static let releasesURL = URL(string: "https://api.github.com/repos/Ablykt/samsara-idle-overlay-releases/releases?per_page=50")!
    static let tagPrefix = "mac-build-"
    static let zipName = "SamsaraIdleOverlay-macOS-arm64.zip"
    static let checkInterval: TimeInterval = 4 * 3600

    private(set) var available: AvailableUpdate?
    private(set) var isChecking = false
    private(set) var isInstalling = false
    private var timer: Timer?
    /// Called when a newer build is found, or when an update finishes failing.
    var onChange: (() -> Void)?

    /// The running app's build number (CFBundleVersion); builds from before the updater count as 0.
    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    func start() {
        check(userInitiated: false)
        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check(userInitiated: false) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Checking

    /// Looks for a newer build. When the user asked, the result is always shown.
    func check(userInitiated: Bool) {
        guard !isChecking, !isInstalling else { return }
        isChecking = true
        Task {
            let result = await Self.fetchNewest()
            isChecking = false
            switch result {
            case .success(let newest):
                let newer = newest.flatMap { $0.build > currentBuild ? $0 : nil }
                let changed = newer != available
                available = newer
                if changed { onChange?() }
                if userInitiated {
                    if let newer { promptToInstall(newer) } else { showUpToDate() }
                }
            case .failure(let error):
                if userInitiated { showError("Couldn't check for updates", error) }
            }
        }
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            var name: String
            var browser_download_url: URL
        }
        var tag_name: String
        var name: String?
        var body: String?
        var draft: Bool
        var assets: [Asset]
    }

    private static func fetchNewest() async -> Result<AvailableUpdate?, Error> {
        var request = URLRequest(url: releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SamsaraIdleOverlay-Mac-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw UpdateError.server(http.statusCode)
            }
            let releases = try JSONDecoder().decode([Release].self, from: data)
            let builds = releases.compactMap { release -> AvailableUpdate? in
                guard !release.draft, release.tag_name.hasPrefix(tagPrefix),
                      let build = Int(release.tag_name.dropFirst(tagPrefix.count)),
                      let zip = release.assets.first(where: { $0.name == zipName }) else { return nil }
                return AvailableUpdate(build: build, title: release.name ?? release.tag_name,
                                       notes: release.body ?? "", zipURL: zip.browser_download_url)
            }
            return .success(builds.max { $0.build < $1.build })
        } catch {
            return .failure(error)
        }
    }

    // MARK: Installing

    func promptToInstall(_ update: AvailableUpdate) {
        let alert = NSAlert()
        alert.messageText = "Build \(update.build) is available"
        let summary = update.notes.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        alert.informativeText = "You have build \(currentBuild).\(summary.isEmpty ? "" : "\n\n\(summary)")\n\nThe app will restart to finish updating."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            install(update)
        }
    }

    func install(_ update: AvailableUpdate) {
        guard !isInstalling else { return }
        isInstalling = true
        onChange?()
        Task {
            do {
                let newApp = try await Self.download(update)
                try Self.replaceRunningApp(with: newApp)
                Self.relaunch(build: update.build)
            } catch {
                isInstalling = false
                onChange?()
                showError("Couldn't install build \(update.build)", error)
            }
        }
    }

    /// Downloads and unpacks the zip, and checks it holds this app.
    private static func download(_ update: AvailableUpdate) async throws -> URL {
        let (zip, response) = try await URLSession.shared.download(from: update.zipURL)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError.server(http.statusCode) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SamsaraIdleOverlayUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        guard let app = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }),
              let bundle = Bundle(url: app),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier else { throw UpdateError.badDownload }
        try run("/usr/bin/codesign", ["--verify", app.path])
        return app
    }

    /// Swaps the new bundle in where the running one lives, replacing the old copy.
    private static func replaceRunningApp(with newApp: URL) throws {
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app" else { throw UpdateError.notInstalled }
        _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp, backupItemName: nil, options: [])
        // Files downloaded by the app aren't quarantined, but clear it in case.
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", current.path])
    }

    /// Has Launch Services start the new copy, then quits this one. A helper process left to
    /// reopen the app after it quit didn't survive the quit, so the app stayed closed.
    private static func relaunch(build: Int) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            DispatchQueue.main.async {
                if error != nil {
                    let alert = NSAlert()
                    alert.messageText = "Build \(build) is installed"
                    alert.informativeText = "Open Samsara Idle Overlay from Applications to start it."
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
                NSApp.terminate(nil)
            }
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.toolFailed(URL(fileURLWithPath: tool).lastPathComponent) }
    }

    // MARK: Messages

    private func showUpToDate() {
        let alert = NSAlert()
        alert.messageText = "You're up to date"
        alert.informativeText = "Build \(currentBuild) is the newest Mac build."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func showError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

enum UpdateError: LocalizedError {
    case server(Int)
    case badDownload
    case notInstalled
    case toolFailed(String)

    var errorDescription: String? {
        switch self {
        case .server(let code): return "GitHub answered with status \(code). Try again later."
        case .badDownload: return "The download wasn't a Samsara Idle Overlay app."
        case .notInstalled: return "The app isn't running from an .app bundle, so it can't replace itself."
        case .toolFailed(let tool): return "\(tool) failed while unpacking the update."
        }
    }
}
