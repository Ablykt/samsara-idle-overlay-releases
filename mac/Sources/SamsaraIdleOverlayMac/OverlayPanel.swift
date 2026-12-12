import AppKit
import SwiftUI
import OverlayCore

/// The always-on-top overlay: a non-activating floating panel on every Space.
/// It appears on its own while trucks are idling or stopped, and hides when nothing is left.
@MainActor
final class OverlayPanelController {
    private let panel: NSPanel
    private let model: AppModel
    private var contentHeight: CGFloat = 160
    /// Closed by the user: stays hidden until the current activity ends.
    private var dismissedThisSession = false
    /// Opened from the menu: stays open until closed.
    private var pinnedOpen = false

    static let minWidth: CGFloat = 260
    static let defaultWidth: CGFloat = 340

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.defaultWidth, height: 200),
            styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered, defer: false)
        panel.title = "Truck activity"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: Self.minWidth, height: 120)

        let view = OverlayView(
            model: model,
            onClose: { [weak self] in self?.dismiss() },
            onSettings: openSettings,
            onHeight: { [weak self] in self?.contentHeightChanged($0) })
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting

        if !panel.setFrameUsingName("OverlayPanel") {
            placeTopRight()
        }
        panel.setFrameAutosaveName("OverlayPanel")
        applyAppearance()
    }

    var isVisible: Bool { panel.isVisible }

    /// Shows the overlay from the menu or a notification, even with nothing to list.
    func showPinned() {
        pinnedOpen = true
        dismissedThisSession = false
        update()
    }

    func dismiss() {
        pinnedOpen = false
        dismissedThisSession = true
        update()
    }

    func applyAppearance() {
        switch model.settings.appearance {
        case .system: panel.appearance = nil
        case .light: panel.appearance = NSAppearance(named: .aqua)
        case .dark: panel.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Called after every model refresh.
    func update() {
        let active = model.snapshot.isVisible
        if !active { dismissedThisSession = false }
        let shouldShow = pinnedOpen || (active && model.settings.showOverlayAutomatically && !dismissedThisSession)
        if shouldShow && !panel.isVisible {
            ensureOnScreen()
            resizeToContent()
            panel.orderFrontRegardless()
        } else if !shouldShow && panel.isVisible {
            panel.orderOut(nil)
        }
    }

    // MARK: Sizing

    private func contentHeightChanged(_ height: CGFloat) {
        guard abs(height - contentHeight) > 0.5 else { return }
        contentHeight = height
        resizeToContent()
    }

    /// Fits the height to the rows, keeping the top edge in place; width stays as the user set it.
    private func resizeToContent() {
        let screen = panel.screen ?? NSScreen.main
        let maxHeight = (screen?.visibleFrame.height ?? 800) * 0.85
        let height = min(max(contentHeight, 120), maxHeight)
        var frame = panel.frame
        guard abs(frame.height - height) > 0.5 else { return }
        let top = frame.maxY
        frame.size.height = height
        frame.origin.y = top - height
        if let visible = screen?.visibleFrame, frame.minY < visible.minY {
            frame.origin.y = visible.minY
        }
        panel.setFrame(frame, display: true, animate: false)
    }

    private func placeTopRight() {
        guard let visible = NSScreen.main?.visibleFrame else { return }
        let frame = NSRect(x: visible.maxX - Self.defaultWidth - 16, y: visible.maxY - 216,
                           width: Self.defaultWidth, height: 200)
        panel.setFrame(frame, display: false)
    }

    /// Brings the panel back if the display it was on went away.
    private func ensureOnScreen() {
        let frame = panel.frame
        let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
        if !onScreen { placeTopRight() }
    }
}
