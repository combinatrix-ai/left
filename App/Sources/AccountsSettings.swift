import AppKit
import LeftCore
import SwiftUI

/// Account management only: a list on the left, the selected account's details on the right.
struct AccountsTab: View {
    let model: AppModel

    private struct Section: Identifiable {
        let title: String
        let accounts: [ResolvedAccount]
        var id: String { title }
    }

    /// Sections come from what each account returns and from `hidden`; they are never edited.
    private var sections: [Section] {
        func title(_ account: ResolvedAccount) -> String {
            if account.hidden { return "Hidden" }
            switch model.status(of: account) {
            case .failed?: return "Needs attention"
            case .ok?: return model.status(of: account)?.category == .enterprise ? "Enterprise" : "Subscription"
            case nil: return "Subscription"
            }
        }
        return ["Subscription", "Enterprise", "Needs attention", "Hidden"].compactMap { name in
            let members = model.resolved.filter { title($0) == name }
            return members.isEmpty ? nil : Section(title: name, accounts: members)
        }
    }

    private var selectedID: AccountID? {
        model.selectedAccount.flatMap { id in model.resolved.contains { $0.id == id } ? id : nil } ?? model.resolved.first?.id
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 230)
            Divider()
            Group {
                if let account = model.resolved.first(where: { $0.id == selectedID }) {
                    AccountDetail(model: model, account: account).id(account.id)
                } else {
                    Text("No accounts found").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List {
                ForEach(sections) { section in
                    SwiftUI.Section(section.title.uppercased()) {
                        ForEach(section.accounts, id: \.id) { account in
                            AccountListRow(model: model, account: account, selected: account.id == selectedID)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selectedAccount = account.id }
                                .listRowBackground(
                                    RoundedRectangle(cornerRadius: 7).fill(account.id == selectedID ? Color.accentColor : .clear)
                                        .padding(.horizontal, 6))
                        }
                            .onMove { source, destination in
                                guard let from = source.first else { return }
                                let moving = section.accounts[from].id
                                model.move(moving, before: destination < section.accounts.count ? section.accounts[destination].id : nextAfter(section))
                            }
                    }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            Divider()
            HStack(spacing: 2) {
                barButton("plus", help: "Add an account by folder") {
                    model.addAccountDraft = AddAccountDraft()
                    model.isAddingAccount = true
                }
                barButton("minus", help: removalHelp) { if let id = selectedID { remove(id) } }
                    .disabled(selected == nil || selected?.hidden == true && removal == .hidden)
                Spacer()
                barButton("arrow.clockwise", help: "Look for accounts again and refresh") { model.rescan() }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        .sheet(isPresented: Bindable(model).isAddingAccount) { AddAccountSheet(model: model, draft: model.addAccountDraft) }
    }

    private var selected: ResolvedAccount? { model.resolved.first { $0.id == selectedID } }
    private var removal: RemovalOutcome? { selected.map(model.removalOutcome(of:)) }

    private var removalHelp: String {
        removal == .removed ? "Remove the selected account from the list" : "Hide the selected account; it is found automatically, so it cannot be removed"
    }

    private func remove(_ id: AccountID) {
        if model.removalOutcome(of: selected!) == .removed { model.removeAccount(id) } else { model.editAccount(id) { $0.hidden = true } }
    }

    private func barButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.borderless).help(help)
    }

    /// The account just below a section, so dropping at its end keeps the account inside the section.
    private func nextAfter(_ section: Section) -> AccountID? {
        guard let last = section.accounts.last, let index = model.resolved.firstIndex(where: { $0.id == last.id }) else { return nil }
        return model.resolved.indices.contains(index + 1) ? model.resolved[index + 1].id : nil
    }
}

private struct AccountListRow: View {
    let model: AppModel
    let account: ResolvedAccount
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            AccountBadge(account: account, size: 24)
                .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(.white.opacity(selected ? 0.85 : 0), lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 0) {
                Text(account.name).lineLimit(1).foregroundStyle(selected ? Color.white : Color.primary)
                Text(subtitle.text).font(.caption).lineLimit(1)
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : subtitle.failed ? Color.red : Color.secondary)
            }
            Spacer(minLength: 4)
            Circle().fill(dot).frame(width: 7, height: 7)
        }
        .opacity(account.hidden ? 0.55 : 1)
    }

    private var subtitle: (text: String, failed: Bool) {
        if account.hidden { return ("Hidden", false) }
        switch model.status(of: account) {
        case .failed(let failure)?: return (Format.failure(failure), true)
        case .ok?:
            guard let lowest = model.view(for: account)?.lowestOverall(groupPick: model.display.groupPick) else { return ("No windows", false) }
            return ("\(Format.percent(lowest.remainingPercent)) left", false)
        case nil: return ("Not read yet", false)
        }
    }

    private var dot: Color {
        if account.hidden { return .gray.opacity(0.5) }
        switch model.status(of: account) {
        case .failed?: return .red
        case .ok?:
            guard let view = model.view(for: account), !view.windows.isEmpty else { return .gray }
            return view.waste(now: model.now).tint
        case nil: return .gray.opacity(0.5)
        }
    }
}

// MARK: Detail

private struct AccountDetail: View {
    let model: AppModel
    let account: ResolvedAccount
    @State private var name: String
    @State private var key: String
    @State private var emoji = ""
    @State private var symbol = ""

    private static let swatches = ["#D97757", "#10A37F", "#4285F4", "#8B5CF6", "#E11D48", "#F59E0B", "#14B8A6", "#64748B"]
    private static let symbols = ["star.fill", "bolt.fill", "briefcase.fill", "house.fill", "flame.fill"]
    private static let emojis = ["💼", "🏠", "🔥", "🧪"]

    init(model: AppModel, account: ResolvedAccount) {
        self.model = model
        self.account = account
        _name = State(initialValue: account.customName ?? "")
        _key = State(initialValue: account.key)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                if case .failed(let failure)? = model.status(of: account) { banner(failure).padding(.top, 14) }
                SettingsHeader(title: "Appearance")
                appearance
                SettingsHeader(title: "Info")
                info
                footer.padding(.top, 16)
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Header and banner

    private var hero: some View {
        HStack(spacing: 14) {
            AccountBadge(account: account, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name).font(.system(size: 17, weight: .semibold))
                Text(subtitle).foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String {
        let provider = [account.id.kind.title, model.plan(of: account)?.capitalized].compactMap { $0 }.joined(separator: " ")
        guard let category = model.status(of: account)?.category else { return "\(provider) · not read" }
        return "\(provider) · \(category.title) (auto)"
    }

    private func banner(_ failure: FetchFailure) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(isLogin(failure) ? "Login expired" : Format.failure(failure)).fontWeight(.medium)
                if case .needsLogin(let command) = failure {
                    Text("Run in a terminal").font(.caption).foregroundStyle(.secondary)
                    Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                }
            }
            Spacer()
            if case .needsLogin(let command) = failure {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
            }
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private func isLogin(_ failure: FetchFailure) -> Bool {
        if case .needsLogin = failure { true } else { false }
    }

    // MARK: Appearance

    private var appearance: some View {
        SettingsGroup {
            SettingsRow(title: "Name") {
                TextField(account.id.displayName, text: $name).textFieldStyle(.roundedBorder).frame(width: 240)
                    .onChange(of: name) { _, value in
                        let trimmed = value.trimmingCharacters(in: .whitespaces)
                        model.editAccount(account.id) { $0.name = trimmed.isEmpty ? nil : trimmed }
                    }
            }
            SettingsRow(title: "Key", subtitle: "The letter in the menubar and in left --short") {
                TextField("", text: $key).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
                    .font(.system(.body, design: .monospaced)).frame(width: 52)
                    .onChange(of: key) { _, value in
                        let limited = String(value.prefix(3))
                        if limited != value { key = limited }
                        if !limited.isEmpty, limited != account.key { model.editAccount(account.id) { $0.key = limited } }
                    }
            }
            SettingsRow(title: "Color") {
                HStack(spacing: 7) {
                    ForEach(Self.swatches, id: \.self) { hex in
                        Button { model.editAccount(account.id) { $0.color = hex } } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.primary, lineWidth: account.colorHex == hex ? 2 : 0).padding(-3))
                        }
                        .buttonStyle(.plain)
                    }
                    ColorPicker("", selection: Binding(
                        get: { Color(hex: account.colorHex) },
                        set: { color in model.editAccount(account.id) { $0.color = color.hexString } }
                    ), supportsOpacity: false).labelsHidden()
                }
            }
            SettingsRow(title: "Icon") {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 5) {
                        iconButton(.providerLogo) { AccountIconView.providerLogo(account.id.kind).scaledToFit().frame(width: 15, height: 15) }
                        ForEach(Self.symbols, id: \.self) { name in iconButton(.sfSymbol(name)) { Image(systemName: name) } }
                        ForEach(Self.emojis, id: \.self) { text in iconButton(.emoji(text)) { Text(text) } }
                        iconButton(.letter) { Text(account.key.prefix(1)).bold() }
                    }
                    HStack(spacing: 8) {
                        TextField("Emoji", text: $emoji).frame(width: 64).textFieldStyle(.roundedBorder)
                            .onChange(of: emoji) { _, value in
                                guard let first = value.first else { return }
                                emoji = String(first)
                                model.editAccount(account.id) { $0.icon = .emoji(String(first)) }
                            }
                        TextField("SF Symbol name", text: $symbol).frame(width: 150).textFieldStyle(.roundedBorder)
                            .onSubmit {
                                guard NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil else { return }
                                model.editAccount(account.id) { $0.icon = .sfSymbol(symbol) }
                            }
                    }
                }
            }
        }
    }

    private func iconButton<Label: View>(_ icon: AccountIcon, @ViewBuilder label: () -> Label) -> some View {
        Button { model.editAccount(account.id) { $0.icon = icon } } label: {
            label().foregroundStyle(Color(hex: account.colorHex)).frame(width: 30, height: 28)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(account.icon == icon ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: account.icon == icon ? 2 : 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Info and footer

    private var info: some View {
        SettingsGroup {
            infoRow("Folder", account.id.dir ?? defaultDirectory)
            infoRow("Fetched with", account.id.kind.fetchMethod)
            infoRow("Windows", windowList)
        }
    }

    private var defaultDirectory: String {
        switch account.id.kind {
        case .claude: "~/.claude"
        case .codex: "~/.codex"
        case .antigravity: "agy"
        }
    }

    private var windowList: String {
        let ids = model.fetchedWindows(for: account).map(\.id)
        return ids.isEmpty ? "After the first read" : ids.joined(separator: " · ")
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        SettingsRow(title: title) {
            Text(value).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).multilineTextAlignment(.trailing)
        }
    }

    private var footer: some View {
        HStack {
            Button("Reset appearance") {
                name = ""; emoji = ""; symbol = ""
                model.editAccount(account.id) { $0.resetAppearance() }
            }
            Spacer()
            Toggle("Hide", isOn: Binding(
                get: { account.hidden }, set: { value in model.editAccount(account.id) { $0.hidden = value } }))
                .toggleStyle(.switch)
        }
    }
}
