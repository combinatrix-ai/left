import AppKit
import LeftCore
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case accounts, menuBar, dropdown, notifications, autoAsking, general

    var title: String {
        switch self {
        case .accounts: "Accounts"
        case .menuBar: "Menu Bar"
        case .dropdown: "Dropdown"
        case .notifications: "Notifications"
        case .autoAsking: "Auto Ask"
        case .general: "General"
        }
    }

    var icon: String {
        switch self {
        case .accounts: "person.2"
        case .menuBar: "menubar.rectangle"
        case .dropdown: "list.bullet.rectangle"
        case .notifications: "bell"
        case .autoAsking: "paperplane"
        case .general: "gearshape"
        }
    }
}

/// Our own tab strip instead of `TabView`: on current macOS the system strip draws the selected tab's label
/// blank (and drops its icon) however the labels are built, so it cannot show the icons this window needs.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    TabButton(tab: tab, selected: model.settingsTab == tab) { model.settingsTab = tab }
                }
            }
            .padding(.vertical, 8)
            Divider()
            Group {
                switch model.settingsTab {
                case .accounts: AccountsTab(model: model)
                case .menuBar: MenuBarTab(model: model)
                case .dropdown: DropdownTab(model: model)
                case .notifications: NotificationsTab(model: model)
                case .autoAsking: AutoAskingTab(model: model)
                case .general: GeneralTab(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 760, height: model.settingsHeight)
    }
}

private struct TabButton: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.icon).font(.system(size: 17)).frame(height: 20)
                Text(tab.title).font(.system(size: 11.5))
            }
            .frame(width: 84).padding(.vertical, 5)
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .background(selected ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Notifications

private struct NotificationsTab: View {
    let model: AppModel

    var body: some View {
        SettingsForm {
            SettingsHeader(title: "Notify when").padding(.top, 4)
            SettingsGroup {
                SwitchRow(title: "A window runs low", isOn: model.binding(\.notifications.low))
                SwitchRow(title: "A window is used up", isOn: model.binding(\.notifications.exhausted))
                SwitchRow(title: "A used-up window resets", isOn: model.binding(\.notifications.recovered))
                SwitchRow(title: "Any window resets", subtitle: "Every new 5h, week or month cycle", isOn: model.binding(\.notifications.reset))
                SwitchRow(title: "A reset credit arrives", isOn: model.binding(\.notifications.creditArrival))
                SwitchRow(title: "A reset credit is about to expire", subtitle: "24 hours and 1 hour before", isOn: model.binding(\.notifications.creditExpiry))
                SwitchRow(title: "An account needs login", isOn: model.binding(\.notifications.needsLogin))
            }
            SettingsHeader(title: "Scope")
            SettingsGroup {
                SwitchRow(title: "Include 5h windows", isOn: model.binding(\.notifications.fiveHour))
                SwitchRow(title: "Enterprise: only at the second level", isOn: model.binding(\.notifications.enterpriseCritOnly))
                SettingsRow(title: "Low below", subtitle: "\"A window runs low\" fires here") {
                    PercentField(value: model.binding(\.display.warn), range: Int(model.display.crit) + 1...99)
                }
                SettingsRow(title: "And again below") {
                    PercentField(value: model.binding(\.display.crit), range: 0...Int(model.display.warn) - 1)
                }
            }
            SettingsHelp(text: "Each level notifies once per window cycle. Windows hidden in Dropdown never notify. Several alerts from one refresh arrive as one notification. left never uses a reset credit.")
            Button("Send a test notification") {
                Notifier.shared.deliver(title: "left", body: "Notifications are working.")
            }
            .padding(.top, 14)
        }
    }
}

// MARK: General

private struct GeneralTab: View {
    let model: AppModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var cli = CLIInstaller()
    @State private var cliMessage: String?
    @State private var checksForUpdates: Bool

    init(model: AppModel) {
        self.model = model
        _checksForUpdates = State(initialValue: model.updater?.checksAutomatically ?? true)
    }

    /// Demo mode shows a fixed, made-up General tab: the login item and the `left` link are this Mac's real state,
    /// and their controls would change it.
    private var isDemo: Bool { model.demo != nil }

    var body: some View {
        SettingsForm {
            SettingsHeader(title: "Startup and refresh").padding(.top, 4)
            SettingsGroup {
                SwitchRow(title: "Open at login", subtitle: launchError, isOn: Binding(get: { isDemo || launchAtLogin }, set: setLaunchAtLogin))
                SettingsRow(
                    title: "Update every",
                    subtitle: "The menu also refreshes when opened if the data is over \(Int(model.config.refresh.onOpenIfOlderThan)) s old"
                ) {
                    Picker("", selection: model.binding(\.refresh.minutes)) {
                        Text("1 minute").tag(1)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("Manual only").tag(0)
                    }
                    .labelsHidden().fixedSize()
                }
            }
            SettingsHeader(title: "Updates")
            SettingsGroup {
                SettingsRow(title: "Left \(leftVersion)") {
                    Button("Check for Updates…") { model.updater?.check() }.disabled(model.updater == nil)
                }
                SwitchRow(title: "Check automatically", isOn: $checksForUpdates)
                    .disabled(model.updater == nil)
                    .onChange(of: checksForUpdates) { _, on in model.updater?.checksAutomatically = on }
            }
            SettingsHeader(title: "Command line")
            SettingsGroup {
                SettingsRow(title: "left command", subtitle: cliSubtitle) {
                    if isDemo {
                        Button("Remove") {}
                    } else if case .installed = cli.status {
                        Button("Remove") { run { try cli.uninstall() } }
                    } else {
                        Button("Install…") { run { cliMessage = "Installed \(try cli.install().path)" } }
                            .disabled(cli.status == .bundledMissing)
                    }
                }
            }
            SettingsHeader(title: "Config file")
            SettingsGroup {
                SettingsRow(title: model.configDisplayPath, subtitle: "Every change is saved at once, and left reads the same file") {
                    Button("Show in Finder") { revealConfig() }
                }
            }
        }
    }

    private var cliSubtitle: String {
        if isDemo { return "Installed at /usr/local/bin/left" }
        if let cliMessage { return cliMessage }
        switch cli.status {
        case .bundledMissing: return "Not bundled in this build"
        case .notInstalled:
            return cli.targetIsOnPath ? "Not installed" : "Not installed; \(abbreviateHome(cli.target.deletingLastPathComponent(), home: model.home)) is not on your PATH yet"
        case .installed(let link): return "Installed at \(abbreviateHome(link, home: model.home))"
        case .conflict(let link): return "\(abbreviateHome(link, home: model.home)) is another copy"
        }
    }

    private func run(_ work: () throws -> Void) {
        do { try work(); cli = CLIInstaller() } catch { cliMessage = error.localizedDescription }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        guard !isDemo else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchError = nil
        } catch {
            launchError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func revealConfig() {
        guard !isDemo else { return }
        let url = model.paths.config
        if !FileManager.default.fileExists(atPath: url.path) { try? model.config.save(to: url) }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
