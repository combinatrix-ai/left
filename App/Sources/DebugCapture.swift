import AppKit
import LeftCore
import SwiftUI

/// Development aid behind `Left --capture <dir>`: draws the app's own windows into PNGs. It exists because
/// `screencapture` needs Screen Recording permission, which a build machine or CI host often lacks.
/// It runs on demo mode (`DebugOptions.demo`), so the PNGs hold only fictional accounts and no real file is touched.
@MainActor
enum DebugCapture {
    static func run(shell: AppShell, into directory: URL) async {
        let model = shell.model
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { NSApp.terminate(nil) }

        try? await Task.sleep(for: .seconds(1))
        if let button = shell.statusItem.button { saveTitle(button, to: directory.appendingPathComponent("menubar-title.png")) }

        captureMenu(model: model, to: directory.appendingPathComponent("menu.png"))
        captureMenu(model: model, dark: true, to: directory.appendingPathComponent("menu-dark.png"))

        let prompt = LoginItemPrompt.makeAlert()
        prompt.layout()
        save(prompt.window, to: directory.appendingPathComponent("login-prompt.png"))
        let asking = AutoAskingPrompt.makeAlert()
        asking.layout()
        save(asking.window, to: directory.appendingPathComponent("auto-asking-prompt.png"))

        // The small line chart under each row is off by default; photograph it too.
        model.update { $0.display.showGraph = true }
        try? await Task.sleep(for: .seconds(1))
        captureMenu(model: model, to: directory.appendingPathComponent("menu-graph.png"))
        model.update { $0.display.showGraph = false }

        for preset in [TitlePreset.logoNumber, .bars, .next] {
            model.update { $0.display.titlePreset = preset }
            try? await Task.sleep(for: .seconds(1))
            if let button = shell.statusItem.button { saveTitle(button, to: directory.appendingPathComponent("menubar-title-\(preset.rawValue).png")) }
        }

        NSApp.activate(ignoringOtherApps: true)
        shell.openSettings()
        try? await Task.sleep(for: .seconds(2))
        model.selectedAccount = model.resolved.first?.id
        func shot(_ name: String) async {
            try? await Task.sleep(for: .seconds(1))
            if let window = NSApp.windows.first(where: { $0.title == "Left Settings" }) {
                save(window, to: directory.appendingPathComponent("\(name).png"))
            }
        }
        for tab in SettingsTab.allCases {
            model.settingsTab = tab
            await shot("settings-\(tab.rawValue)")
        }

        model.settingsTab = .menuBar
        model.update { $0.display.titlePreset = .logoNumber }
        await shot("settings-menuBar-logoNumber")

        // The scrolling tabs again in a taller window, to see what the normal height scrolls past.
        model.settingsHeight = 1300
        for tab in [SettingsTab.menuBar, .dropdown, .autoAsking] {
            model.settingsTab = tab
            await shot("settings-\(tab.rawValue)-full")
        }
        model.settingsHeight = 640

        shell.openGraph()
        try? await Task.sleep(for: .seconds(2))
        if let window = NSApp.windows.first(where: { $0.title == "Left Graph" }) { save(window, to: directory.appendingPathComponent("graph-window.png")) }

        if let failing = model.resolved.last(where: { $0.id.kind != .antigravity }) {
            model.debugFail(failing.id, command: "CODEX_HOME=\(failing.id.dir ?? "~/.codex") codex login")
            model.selectedAccount = failing.id
            model.settingsTab = .accounts
            await shot("settings-accounts-failed")
        }

        // The "+" sheet is its own window attached to Settings. Results are injected: a real check needs a signed-in CLI.
        let windows = [QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 63, resetsAt: nil)),
                       QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 41, resetsAt: nil))]
        let drafts: [(String, AddAccountDraft)] = [
            ("empty", AddAccountDraft()),
            ("checked", AddAccountDraft(kind: .claude, dir: "~/.claude-acme", result: .ok(plan: "max", windows: windows, credits: []))),
            ("login", AddAccountDraft(kind: .codex, dir: "~/.codex-acme",
                result: .failed(.needsLogin(command: "CODEX_HOME=~/.codex-acme codex login")))),
        ]
        for (name, draft) in drafts {
            model.addAccountDraft = draft
            model.isAddingAccount = true
            try? await Task.sleep(for: .seconds(1.5))
            if let sheet = NSApp.windows.first(where: { $0.title == "Left Settings" })?.attachedSheet {
                save(sheet, to: directory.appendingPathComponent("add-account-\(name).png"))
            }
            model.isAddingAccount = false
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The dropdown's SwiftUI content, laid out in a window parked off-screen. A real click on the menubar
    /// item needs a visible menubar, which a headless build host may not have.
    private static func captureMenu(model: AppModel, dark: Bool = false, to url: URL) {
        let host = NSHostingView(rootView: MenuContent(model: model).background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        if dark { window.appearance = NSAppearance(named: .darkAqua) }
        window.setFrameOrigin(NSPoint(x: -20000, y: 0))
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        if let rep = render(host) { write(rep, to: url) }
        window.orderOut(nil)
    }

    private static func render(_ view: NSView) -> NSBitmapImageRep? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private static func write(_ rep: NSBitmapImageRep, to url: URL) {
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func save(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView, let rep = render(view) else { return }
        write(rep, to: url)
    }

    /// The status item's own window is transparent; put the title on a bar-coloured strip so it reads.
    private static func saveTitle(_ button: NSStatusBarButton, to url: URL) {
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let size = NSSize(width: button.bounds.width + 24, height: 28)
        let image = NSImage(size: size)
        image.lockFocus()
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.9, alpha: 1)).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            button.image?.draw(in: NSRect(x: 12, y: (size.height - button.bounds.height) / 2, width: button.bounds.width, height: button.bounds.height))
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
        write(rep, to: url)
    }
}

/// Made-up readings for `--capture` when there is no real history, shaped like real use: bursts in the day, flat nights, ending at the
/// window's real current value. Seed 1 also has a stretch with no readings, to show a gap.
enum SyntheticHistory {
    static func entries(for window: QuotaWindow, seed: Int, now: Date) -> [HistoryEntry] {
        guard window.span != .fiveHour, let end = window.resetsAt, let remaining = window.remainingPercent,
              let length = Pace.length(of: window.span, endingAt: end) else { return [] }
        let start = end.addingTimeInterval(-length)
        let target = 100 - remaining
        var state = UInt64(seed + 1) &* 6364136223846793005 &+ 1442695040888963407
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31)
        }
        var times: [Date] = []
        var t = start.addingTimeInterval(1800)
        while t < now.addingTimeInterval(-1800) {
            let inGap = seed == 1 && t.timeIntervalSince(start) > length * 0.3 && t.timeIntervalSince(start) < length * 0.3 + 20 * 3600
            if !inGap { times.append(t) }
            t.addTimeInterval(1800)
        }
        let weights = times.map { time -> Double in
            let night = Calendar.current.component(.hour, from: time) < 8
            return night ? 0 : (random() < 0.3 ? random() * 3 : 0.1 * random())
        }
        let total = max(weights.reduce(0, +), 0.001)
        var running = 0.0
        return times.enumerated().map { index, time in
            running += weights[index]
            return .sample(HistoryRecord(t: time, window: window.id, remaining: 100 - target * running / total, resetsAt: end))
        }
    }
}
