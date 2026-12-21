import AppKit
import Observation
import SwiftUI

/// The menubar item, its dropdown panel and the settings window.
///
/// Why not `MenuBarExtra(.window)` + a `Window` scene: that panel closes the moment it stops being key, so it
/// could not stay open while settings were edited, and the app (LSUIElement, so no Dock icon) had no way to
/// keep the settings window in front once another app became active. Here the panel is non-activating and only
/// closes on a second click on the item, Esc, or a click in another app; the settings window is an ordinary
/// window that only the user closes, and it is brought forward again whenever the status item is clicked.
@MainActor
final class AppShell: NSObject {
    let model: AppModel
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private(set) lazy var panel = DropdownPanel(model: model, openSettings: { [weak self] in self?.openSettings() }, openGraph: { [weak self] in self?.openGraph() }, close: { [weak self] in self?.closePanel() })
    private(set) var settingsWindow: NSWindow?
    private(set) var graphWindow: NSWindow?
    private var monitors: [Any] = []

    init(model: AppModel) {
        self.model = model
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        trackTitle()
    }

    /// Re-reads the title image whenever anything it depends on changes; the model is `@Observable`.
    private func trackTitle() {
        let image = withObservationTracking {
            TitleImage.make(model.titleLabel)
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackTitle() }
        }
        statusItem.button?.image = image
    }

    // MARK: Panel

    var isPanelShown: Bool { panel.isVisible }

    @objc private func statusItemClicked() {
        isPanelShown ? closePanel() : showPanel()
    }

    func showPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        panel.present(below: buttonWindow.convertToScreen(button.convert(button.bounds, to: nil)))
        // Clicking the item must not leave settings behind other apps' windows.
        for window in [settingsWindow, graphWindow] { if let window, window.isVisible { window.orderFrontRegardless() } }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.handleClickOutside() }
            } as Any,
        ]
        statusItem.button?.highlight(true)
    }

    func closePanel() {
        panel.orderOut(nil)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        statusItem.button?.highlight(false)
    }

    /// A mouse-down in another app or on the desktop. Clicks inside this app (panel, settings, status item) never reach a global monitor.
    func handleClickOutside() {
        if isPanelShown { closePanel() }
    }

    // MARK: Settings

    func openSettings() {
        let window = settingsWindow ?? makeSettingsWindow()
        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Like settings: an ordinary window that only the user closes and that survives the panel closing.
    func openGraph() {
        let window = graphWindow ?? makeGraphWindow()
        graphWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeGraphWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: GraphView(model: model)))
        window.title = "Left Graph"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.setContentSize(NSSize(width: 620, height: 700))
        window.center()
        return window
    }

    private func makeSettingsWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        window.title = "Left Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.center()
        return window
    }
}

/// The dropdown: a non-activating panel under the status item hosting `MenuContent`.
@MainActor
final class DropdownPanel: NSPanel {
    private let host: SizedHostingView<MenuContent>
    private let closePanel: () -> Void
    private var anchor = NSRect.zero

    init(model: AppModel, openSettings: @escaping () -> Void, openGraph: @escaping () -> Void, close: @escaping () -> Void) {
        host = SizedHostingView(rootView: MenuContent(model: model, openSettings: openSettings, openGraph: openGraph))
        closePanel = close
        super.init(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor), host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor), host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        contentView = effect
        host.onSizeChange = { [weak self] in self?.fit() }
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { closePanel() }

    func present(below item: NSRect) {
        anchor = item
        fit()
        orderFrontRegardless()
        makeKey()
    }

    /// Resizes to the content, keeping the top edge under the item and the panel on screen.
    private func fit() {
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var x = anchor.midX - size.width / 2
        x = min(max(x, visible.minX + 6), visible.maxX - size.width - 6)
        setFrame(NSRect(x: x, y: anchor.minY - 4 - size.height, width: size.width, height: size.height), display: true)
    }
}

/// A hosting view that reports when its content wants a different size (accounts load, a style changes).
final class SizedHostingView<Content: View>: NSHostingView<Content> {
    var onSizeChange: (() -> Void)?
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in self?.onSizeChange?() }
    }
}
