import AppKit
import Combine
import SwiftUI
import OverlayCore

/// The always-on-top overlay: a non-activating floating panel on every Space.
/// It appears on its own while trucks are idling or stopped, and hides when nothing is left.
@MainActor
final class OverlayPanelController {
    private let panel: NSPanel
    private let model: AppModel
    private let ui: OverlayUIState
    private let openSettings: () -> Void
    private let measureView: NSHostingView<OverlayView>
    private let measureWidth: NSLayoutConstraint
    private var expandObserver: AnyCancellable?
    /// Closed by the user: stays hidden until the current activity ends.
    private var dismissedThisSession = false
    /// Opened from the menu: stays open until closed.
    private var pinnedOpen = false

    static let minWidth: CGFloat = 260
    static let defaultWidth: CGFloat = 340

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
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

        let ui = OverlayUIState()
        self.ui = ui
        var close: () -> Void = {}
        let view = OverlayView(model: model, onClose: { close() }, onSettings: openSettings, ui: ui)
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting

        measureView = NSHostingView(rootView: OverlayView(model: model, onClose: {}, onSettings: {}, ui: ui, measuring: true))
        measureView.translatesAutoresizingMaskIntoConstraints = false
        measureWidth = measureView.widthAnchor.constraint(equalToConstant: Self.defaultWidth)
        measureWidth.isActive = true
        close = { [weak self] in self?.dismiss() }

        if !panel.setFrameUsingName("OverlayPanel") {
            placeTopRight()
        }
        panel.setFrameAutosaveName("OverlayPanel")
        applyAppearance()
        applyOpacity()
        expandObserver = ui.$finishedExpanded.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeToContent() }
        }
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

    /// Sets how see-through the whole overlay is: the saved setting, or a preview from the Settings slider.
    func applyOpacity(_ preview: Double? = nil) {
        let range = AppSettings.opacityRange
        let value = min(max(preview ?? model.settings.overlayOpacity, range.lowerBound), range.upperBound)
        panel.alphaValue = CGFloat(value)
    }

    /// Called after every model refresh.
    func update() {
        let active = model.snapshot.isVisible
        if !active { dismissedThisSession = false }
        let automatic = model.settings.truckDisplay.usesWindow && model.settings.showOverlayAutomatically
        let shouldShow = pinnedOpen || (active && automatic && !dismissedThisSession)
        if shouldShow && !panel.isVisible {
            ensureOnScreen()
            resizeToContent()
            panel.orderFrontRegardless()
        } else if !shouldShow && panel.isVisible {
            panel.orderOut(nil)
        }
        if panel.isVisible { resizeToContent() }
    }

    // MARK: Sizing

    /// Lays out the hidden, non-scrolling copy at the panel's width and returns its height.
    private func measuredContentHeight() -> CGFloat {
        measureView.appearance = panel.effectiveAppearance
        measureView.rootView = OverlayView(model: model, onClose: {}, onSettings: {}, ui: ui, measuring: true)
        measureWidth.constant = panel.frame.width
        measureView.layoutSubtreeIfNeeded()
        return ceil(measureView.fittingSize.height)
    }

    /// The transparent title bar still takes room at the top: SwiftUI lays the visible overlay out
    /// below it, but the hidden copy has no title bar, so its height leaves that room out.
    private var titlebarHeight: CGFloat {
        max(0, panel.frame.height - panel.contentLayoutRect.height)
    }

    /// Fits the height to the rows, keeping the top edge in place; width stays as the user set it.
    private func resizeToContent() {
        let screen = panel.screen ?? NSScreen.main
        let maxHeight = (screen?.visibleFrame.height ?? 800) * 0.85
        let height = min(max(measuredContentHeight() + titlebarHeight, 120), maxHeight)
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
