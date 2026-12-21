import AppKit

/// Asks once before Auto Asking is switched on for the first time. Left then sends messages from the user's accounts
/// without anyone pressing a button, so the first "on" has to be a deliberate one.
@MainActor
enum AutoAskingPrompt {
    private static let confirmedKey = "confirmedAutoAsking"

    /// True when Auto Asking may turn on: confirmed now, or confirmed before.
    static func confirm() -> Bool {
        if UserDefaults.standard.bool(forKey: confirmedKey) { return true }
        NSApp.activate(ignoringOtherApps: true)
        guard makeAlert().runModal() == .alertFirstButtonReturn else { return false }
        UserDefaults.standard.set(true, forKey: confirmedKey)
        return true
    }

    static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Turn on Auto Asking?"
        alert.informativeText = "Left will send messages from your accounts whenever a rule matches, even when you are not using them. Every message uses quota, and your plan's terms may not allow automated use. Use at your own risk."
        alert.addButton(withTitle: "Turn On")
        alert.addButton(withTitle: "Cancel")
        return alert
    }
}
