import LeftCore
import SwiftUI

/// How the menubar title looks and which accounts feed it.
struct MenuBarTab: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var advancedOpen = false

    private var display: DisplayConfig { model.display }

    var body: some View {
        SettingsForm {
            SettingsHeader(title: "Preview").padding(.top, 4)
            preview
            SettingsHeader(title: "Style")
            styleCards
            SettingsHeader(title: "Accounts in the title")
            accountsTable
            SettingsHelp(text: "Min is the account's lowest window. The order is set under Order and groups below.")
            SettingsHeader(title: "Colors")
            SettingsGroup {
                SwitchRow(title: "Tint key with account colour", isOn: model.binding(\.display.tintKeys))
                if display.titlePreset == .bars {
                    SettingsRow(title: "Bars per column", subtitle: "More accounts start a new column") {
                        Picker("", selection: model.binding(\.display.barsPerColumn)) {
                            ForEach(2...4, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    SettingsRow(title: "Columns", subtitle: "One column shows only the first accounts in the title order") {
                        Picker("", selection: model.binding(\.display.barsColumns)) {
                            Text("One").tag(BarsColumns.one)
                            Text("All").tag(BarsColumns.all)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
            }
            SettingsHelp(text: "Yellow means quota is piling up unused; red means it is about to be lost at the reset. Running low is never coloured.")
            SettingsHeader(title: "Order and groups")
            SettingsGroup {
                SettingsRow(title: "Order", subtitle: "Which account comes first in the title") {
                    Picker("", selection: model.binding(\.display.titleSort)) {
                        Text("Same as Dropdown").tag(SortRule?.none)
                        Divider()
                        ForEach(SortRule.allCases, id: \.self) { Text($0.title).tag(SortRule?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: "Antigravity groups", subtitle: "Which model group the title number comes from") {
                    Picker("", selection: model.binding(\.display.groupPick)) {
                        ForEach([GroupPick.best, .worst], id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            DisclosureGroup("Advanced: template", isExpanded: $advancedOpen) {
                SettingsGroup {
                    HStack {
                        TextField("Template", text: Binding(
                            get: { display.effectiveTemplate },
                            set: { value in model.update { $0.display.template = value; $0.display.titlePreset = .custom } }
                        ))
                        .font(.system(.body, design: .monospaced)).textFieldStyle(.roundedBorder)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
                .padding(.top, 6)
                SettingsHelp(text: "Words: {key} {min} {5h} {week} {month} {reset}. Text between {each} and {/each} repeats for every account in the title. Typing here replaces the style with this template.")
            }
            .padding(.top, 14).foregroundStyle(.secondary)
        }
    }

    // MARK: Preview

    private var preview: some View {
        HStack(spacing: 14) {
            Spacer()
            Text("Wi-Fi").opacity(0.45)
            Image(nsImage: TitleImage.make(model.titleLabel))
                .padding(.horizontal, 6).background(Color.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
            Text("Fri 14:32").opacity(0.45)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 12).padding(.vertical, 5)
        .foregroundStyle(scheme == .dark ? Color(white: 0.95) : Color(white: 0.12))
        .background(
            LinearGradient(colors: scheme == .dark ? [Color(white: 0.23), Color(white: 0.19)] : [Color(white: 0.91), Color(white: 0.86)],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Style cards

    private var styleCards: some View {
        StyleCards {
            styleCard(.next, title: "Next to use") {
                HStack(spacing: 4) {
                    sampleLogo(.claude, "#D97757", "53%")
                    Text("2d").font(.system(size: 12, weight: .semibold, design: .monospaced))
                }
            }
            styleCard(.logoNumber, title: "Numbers") {
                HStack(spacing: 7) {
                    sampleLogo(.claude, "#D97757", "53")
                    sampleLogo(.codex, "#10A37F", "64")
                }
            }
            styleCard(.bars, title: "Bars") {
                VStack(spacing: 4) {
                    ForEach([("#D97757", 0.53), ("#10A37F", 0.64), ("#4285F4", 1.0)], id: \.0) { hex, fraction in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.15))
                            Capsule().fill(Color(hex: hex)).frame(width: 40 * fraction)
                        }
                        .frame(width: 40, height: 4)
                    }
                }
            }
        }
    }

    private func styleCard<Thumbnail: View>(_ preset: TitlePreset, title: String, @ViewBuilder thumbnail: () -> Thumbnail) -> some View {
        StyleCard(title: title, selected: display.titlePreset == preset, action: { model.update { $0.display.titlePreset = preset } }, thumbnail: thumbnail)
    }

    private func sampleLogo(_ kind: ProviderKind, _ hex: String, _ number: String) -> some View {
        HStack(spacing: 2) {
            AccountIconView.providerLogo(kind).scaledToFit().frame(width: 11, height: 11).foregroundStyle(Color(hex: hex))
            Text(number).font(.system(size: 12, weight: .semibold, design: .monospaced))
        }
    }

    // MARK: Accounts

    private var accountsTable: some View {
        SettingsGroup {
            ForEach(model.resolved.filter { !$0.hidden }, id: \.id) { account in
                SettingsRow(title: account.name, badge: account) {
                    HStack(spacing: 8) {
                        if case .failed? = model.status(of: account) {
                            Text("Needs login").font(.caption).foregroundStyle(.red)
                        }
                        titlePicker(account)
                    }
                }
            }
        }
    }

    @ViewBuilder private func titlePicker(_ account: ResolvedAccount) -> some View {
        let windows = model.fetchedWindows(for: account).map(\.id)
        let options = Self.options(for: account, windows: windows)
        // One window only: "min" and that window are the same thing.
        let current: TitleChoice = account.title == .min && windows.count == 1 ? .window(windows[0]) : account.title
        let selection = Binding(get: { current }, set: { choice in model.editAccount(account.id) { $0.title = choice } })
        let choices = ForEach(options, id: \.self) { Text(Self.label($0)).tag($0) }
        if options.count > 5 {
            Picker("", selection: selection) { choices }.pickerStyle(.menu).labelsHidden().fixedSize()
        } else {
            Picker("", selection: selection) { choices }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    private static func options(for account: ResolvedAccount, windows: [String]) -> [TitleChoice] {
        var options: [TitleChoice] = [.off]
        if windows.count > 1 { options.append(.min) }
        options += windows.map(TitleChoice.window)
        if case .window(let id) = account.title, !windows.contains(id) { options.append(account.title) }
        return options
    }

    private static func label(_ choice: TitleChoice) -> String {
        switch choice {
        case .off: "Off"
        case .min: "Min"
        case .window(let id): id
        }
    }
}
