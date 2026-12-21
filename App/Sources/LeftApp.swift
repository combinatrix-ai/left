import LeftCore
import SwiftUI

@main
struct LeftApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    /// No scenes of its own: the status item, the dropdown panel and the settings window are AppKit objects
    /// owned by `AppShell`, because a SwiftUI `MenuBarExtra` panel closes whenever it resigns key, and a
    /// `Window` scene cannot be opened from outside a SwiftUI view.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shell: AppShell?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let shell = AppShell(model: AppModel())
        self.shell = shell
        // Development aids, see DebugOptions.
        if DebugOptions.openSettings { shell.openSettings() }
        if let directory = DebugOptions.captureDirectory {
            Task { await DebugCapture.run(shell: shell, into: directory) }
        }
        if DebugOptions.selfTestWindows {
            Task { await SelfTest.run(shell: shell) }
        }
        if !DebugOptions.demo, !DebugOptions.selfTestWindows {
            Task { LoginItemPrompt.askIfNeeded() }
        }
    }
}

enum DebugOptions {
    private static let arguments = CommandLine.arguments
    static var openSettings: Bool { arguments.contains("--open-settings") }
    static var settingsTab: String? {
        arguments.firstIndex(of: "--open-settings").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
    /// `Left --demo-mode` (or `LEFT_DEMO=1`): six fictional accounts and made-up history, no CLI, credential or real
    /// file touched. `--capture` always runs on it, so screenshots never show a real account.
    static var demo: Bool {
        arguments.contains("--demo-mode") || ProcessInfo.processInfo.environment["LEFT_DEMO"] == "1" || captureDirectory != nil
    }
    /// `--demo-cast site` swaps the six demo accounts for the three the product site shows. Anything else is the full cast.
    static var demoCast: DemoWorld.Cast {
        arguments.firstIndex(of: "--demo-cast").flatMap { arguments.indices.contains($0 + 1) ? DemoWorld.Cast(rawValue: arguments[$0 + 1]) : nil } ?? .full
    }
    /// `Left --capture <dir>` (implies demo mode) saves PNGs of the menubar title, the open menu and every settings tab, then quits.
    static var captureDirectory: URL? {
        arguments.firstIndex(of: "--capture").flatMap { arguments.indices.contains($0 + 1) ? URL(fileURLWithPath: arguments[$0 + 1]) : nil }
    }
    /// `Left --selftest-windows` checks that the panel and the settings window stay up together, prints PASS/FAIL, then quits.
    static var selfTestWindows: Bool { arguments.contains("--selftest-windows") }
}
