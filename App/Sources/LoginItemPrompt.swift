import AppKit
import ServiceManagement

/// Asks once whether Left should open at login. A menubar app that is not a login item is simply gone after
/// the next restart, with nothing on screen to say where it went.
@MainActor
enum LoginItemPrompt {
    private static let askedKey = "askedLaunchAtLogin"

    static func askIfNeeded() {
        // A build run from anywhere else would register that path as the login item.
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") || Bundle.main.bundlePath.hasPrefix(NSHomeDirectory() + "/Applications/") else { return }
        let asked = UserDefaults.standard.bool(forKey: askedKey)
        UserDefaults.standard.set(true, forKey: askedKey)
        guard !asked, SMAppService.mainApp.status != .enabled else { return }

        NSApp.activate(ignoringOtherApps: true)
        guard makeAlert().runModal() == .alertFirstButtonReturn else { return }
        do { try SMAppService.mainApp.register() } catch { NSAlert(error: error).runModal() }
    }

    static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Open Left when you log in?"
        alert.informativeText = "Left lives in the menu bar. You can change this in Settings."
        alert.addButton(withTitle: "Open at Login")
        alert.addButton(withTitle: "Not Now")
        return alert
    }
}
