import AppKit

/// `Left --selftest-windows`: opens the dropdown and the settings window, makes settings key, edits a setting,
/// simulates a click outside, and asserts what stays on screen. Prints PASS/FAIL per check and exits non-zero on failure.
/// It edits config.json (title preset) and puts the original bytes back before quitting.
@MainActor
enum SelfTest {
    static func run(shell: AppShell) async {
        let model = shell.model
        let configURL = model.paths.config
        let original = try? Data(contentsOf: configURL)
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL") \(name) \(detail)")
            if !ok { failures += 1 }
        }
        func occluded(_ window: NSWindow?) -> String { "visible=\(window?.isVisible ?? false) occlusionVisible=\(window?.occlusionState.contains(.visible) ?? false)" }
        func settle() async { try? await Task.sleep(for: .seconds(1)) }

        for _ in 0..<50 where shell.statusItem.button?.window == nil { try? await Task.sleep(for: .milliseconds(100)) }
        check("status item has a window", shell.statusItem.button?.window != nil)
        await settle()
        shell.showPanel()
        shell.openSettings()
        await settle()
        let settings = shell.settingsWindow
        check("panel open", shell.isPanelShown, occluded(shell.panel))
        check("settings open", settings?.isVisible == true, occluded(settings))
        check("settings is key", settings?.isKeyWindow == true, "key=\(settings?.isKeyWindow ?? false) appActive=\(NSApp.isActive)")
        check("panel stays open while settings is key", shell.isPanelShown)

        let before = model.display.titlePreset
        model.update { $0.display.titlePreset = before == .next ? .logoNumber : .next }
        model.settingsTab = .menuBar
        await settle()
        check("title image follows the edit", shell.statusItem.button?.image != nil)
        check("panel still open after edit", shell.isPanelShown, occluded(shell.panel))
        check("settings still visible after edit", settings?.isVisible == true && settings?.occlusionState.contains(.visible) == true, occluded(settings))

        shell.handleClickOutside()
        await settle()
        check("click outside closes the panel", !shell.isPanelShown, occluded(shell.panel))
        check("settings stays after click outside", settings?.isVisible == true && settings?.occlusionState.contains(.visible) == true, occluded(settings))

        shell.showPanel()
        await settle()
        check("settings visible while panel reopened", settings?.isVisible == true && settings?.occlusionState.contains(.visible) == true, occluded(settings))
        shell.showPanel()
        shell.closePanel()

        model.update { $0.display.titlePreset = before }
        if let original { try? original.write(to: configURL) } else { try? FileManager.default.removeItem(at: configURL) }
        print(failures == 0 ? "SELFTEST PASS" : "SELFTEST FAIL (\(failures))")
        exit(failures == 0 ? 0 : 1)
    }
}
