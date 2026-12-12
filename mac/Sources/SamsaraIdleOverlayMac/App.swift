import AppKit
import SwiftUI
import UserNotifications
import OverlayCore

@main
enum SamsaraIdleOverlayApp {
    @MainActor private static var delegate: AppDelegate?

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = makeMainMenu()
        app.run()
    }

    /// A menu-bar app shows no menu bar of its own, but ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z
    /// only reach text fields through an Edit menu, so one is installed anyway.
    @MainActor
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Samsara Idle Overlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private let model = AppModel()
    private var overlay: OverlayPanelController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var lastAppearance: AppearancePreference?
    private var lastOpacity: Double?
    private var currentSymbol = "truck.box"

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlay = OverlayPanelController(model: model, openSettings: { [weak self] in self?.showSettings() })

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "truck.box", accessibilityDescription: "Samsara Idle Overlay")
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        model.onAlert = { [weak self] title, body, isStop in self?.postAlert(title: title, body: body, isStop: isStop) }
        model.onRefresh = { [weak self] in self?.modelRefreshed() }
        model.start()

        if !model.hasToken { showSettings() }
    }

    // MARK: Refresh

    private func modelRefreshed() {
        if lastAppearance != model.settings.appearance {
            lastAppearance = model.settings.appearance
            overlay.applyAppearance()
        }
        if lastOpacity != model.settings.overlayOpacity {
            lastOpacity = model.settings.overlayOpacity
            overlay.applyOpacity()
        }
        overlay.update()
        let idle = model.snapshot.activeRows.count
        let stopped = model.snapshot.stopRows.count
        var title = ""
        if idle > 0 || stopped > 0 { title = " \(idle)·\(stopped)" }
        if statusItem.button?.title != title { statusItem.button?.title = title }
        statusItem.button?.toolTip = "Samsara Idle Overlay – \(idle) idling, \(stopped) stopped"
        let problem = model.status == .authorizationFailed || model.status == .setupRequired || model.stopAlertsPaused
        statusItem.button?.appearsDisabled = model.status == .retrying || model.status == .dataDelayed
        let symbol = problem ? "exclamationmark.triangle" : "truck.box"
        if symbol != currentSymbol {
            currentSymbol = symbol
            statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Samsara Idle Overlay")
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let idle = model.snapshot.activeRows.count
        let stopped = model.snapshot.stopRows.count
        menu.addItem(disabled("\(idle) idling · \(stopped) stopped outside a yard"))
        menu.addItem(disabled(model.status.label))
        if model.stopAlertsPaused {
            menu.addItem(disabled("Stopped-truck alerts paused: yards couldn't be loaded"))
        }
        menu.addItem(.separator())
        if overlay.isVisible {
            menu.addItem(item("Hide Overlay", #selector(hideOverlay)))
        } else {
            menu.addItem(item("Show Overlay", #selector(showOverlay)))
        }
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit Samsara Idle Overlay", #selector(quit), key: "q"))
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func showOverlay() { overlay.showPinned() }
    @objc private func hideOverlay() { overlay.dismiss() }
    @objc private func openSettings() { showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Settings

    private func showSettings() {
        if let window = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(
            model: model,
            onTestAlert: { [weak self] in
                self?.postAlert(title: "Test alert", body: "Alerts from Samsara Idle Overlay will look like this.", isStop: false)
            },
            onPreviewOpacity: { [weak self] value in self?.overlay.applyOpacity(value) },
            onClose: { [weak self] in self?.settingsWindow?.close() })
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Samsara Idle Overlay Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsWindow = nil; self?.overlay.applyOpacity() }
        }
        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Notifications

    private func postAlert(title: String, body: String, isStop: Bool) {
        guard !body.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = isStop ? "stops" : "idle"
        if model.settings.alertSound { content.sound = .default }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if error != nil { NSSound.beep() }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            self.overlay.showPinned()
            completionHandler()
        }
    }
}
