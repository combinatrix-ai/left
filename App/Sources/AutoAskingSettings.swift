import AppKit
import LeftCore
import SwiftUI

/// Schedule rules, the queue and the run log of Auto Asking.
struct AutoAskingTab: View {
    let model: AppModel
    @State private var openRule: String?
    @State private var openEntry: UUID?
    @State private var prompt = ""
    @State private var directory = UserDefaults.standard.string(forKey: "askLastDirectory") ?? NSHomeDirectory()
    @State private var account: AccountID?
    @State private var repeats = false

    private var enabled: Bool { model.config.autoAsking.enabled }
    private var report: AskReport { model.askReport }
    private var visibleAccounts: [ResolvedAccount] { model.resolved.filter { !$0.hidden } }

    var body: some View {
        SettingsForm {
            banner.padding(.top, 4)
            Group {
                header("Schedule", note: "Checked every 10 minutes while your Mac is awake")
                SettingsGroup {
                    ForEach(model.config.autoAsking.rules) { rule in
                        RuleRow(model: model, rule: rule, isOpen: openRule == rule.id) { openRule = openRule == rule.id ? nil : rule.id }
                    }
                    Button("+ Add rule") { addRule() }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor).font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 9)
                        .overlay(alignment: .top) { Divider() }
                }
                SettingsHelp(text: "A \"hi\" leaves no conversation in your history, except on Antigravity.")
                header("Queue", note: "\(model.asks.count) waiting")
                SettingsGroup {
                    if model.asks.isEmpty {
                        Text("No tasks waiting").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    ForEach(model.asks) { queued in queueRow(queued) }
                    addRow
                }
                SettingsHelp(text: "Top first, in Auto mode inside their folder, saved as a normal conversation. A repeating task goes to the back of the queue after each run, and stops after failing twice in a row. From the terminal: left ask \"…\"")
                header("History", note: "Last 7 days")
                SettingsGroup {
                    if model.askLog.isEmpty {
                        Text("Nothing sent yet").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    ForEach(model.askLog.reversed().prefix(40)) { entry in historyRow(entry) }
                }
            }
            .disabled(!enabled).opacity(enabled ? 1 : 0.4)
        }
    }

    // MARK: Pieces

    private var banner: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Auto Asking").fontWeight(.semibold)
                Text("Use at your own risk. Left sends messages from your accounts when a rule below matches. Every message uses quota, and your plan's terms may not allow automated use.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: model.autoAskingEnabled).toggleStyle(.switch).labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.yellow.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.yellow.opacity(0.7), lineWidth: 1))
    }

    private func header(_ title: String, note: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 11, weight: .semibold))
            Spacer()
            Text(note).font(.system(size: 11))
        }
        .foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 6)
    }

    private func queueRow(_ queued: QueuedAsk) -> some View {
        let task = queued.task
        let runs = task.runs > 0 ? " · \(task.runs) run\(task.runs == 1 ? "" : "s")" : ""
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(task.prompt).lineLimit(1)
                Text("\(task.account.map(report.account) ?? "Any account") · \(report.folder(task.directory))\(runs)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(task.repeats ? "↻ Repeat" : "Once") { model.toggleRepeat(queued) }
                .buttonStyle(.plain).font(.system(size: 11))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(task.repeats ? Color.primary : Color.primary.opacity(0.1), in: Capsule())
                .foregroundStyle(task.repeats ? Color(nsColor: .windowBackgroundColor) : .primary)
                .help("Click to switch between Once and Repeat")
            Button { model.removeAsk(queued) } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove")
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .overlay(alignment: .top) { Divider() }
    }

    private var addRow: some View {
        HStack(spacing: 8) {
            TextField("Add a task: a prompt to run", text: $prompt).textFieldStyle(.roundedBorder).onSubmit(add).frame(minWidth: 120)
            Button("\(report.folder(directory)) ▾") { chooseFolder() }
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 130)
                .help("Choose the folder the task runs in")
            Picker("", selection: $account) {
                Text("Any account").tag(AccountID?.none)
                ForEach(visibleAccounts, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            .labelsHidden().fixedSize()
            Picker("", selection: $repeats) {
                Text("Once").tag(false)
                Text("Repeat").tag(true)
            }
            .labelsHidden().fixedSize()
            Button("Add", action: add).disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .top) { Divider() }
    }

    private func historyRow(_ entry: AskLogEntry) -> some View {
        let reply = entry.reply.flatMap { $0.isEmpty ? nil : $0 }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(report.time(entry.t)).foregroundStyle(.secondary).monospacedDigit().frame(width: 104, alignment: .leading)
                Text(report.account(entry.account)).font(.caption).foregroundStyle(.secondary).frame(width: 90, alignment: .leading).lineLimit(1)
                Text(report.what(entry.what, limit: 60)).lineLimit(1)
                Spacer(minLength: 8)
                Text(report.outcome(entry.outcome))
                    .foregroundStyle(entry.outcome == .ok || entry.outcome == .done ? Color.green : Color.orange)
                if reply != nil {
                    Button(openEntry == entry.id ? "Hide" : "Show") { openEntry = openEntry == entry.id ? nil : entry.id }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
            }
            if let reply, openEntry == entry.id {
                Text(reply).font(.system(size: 11)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14).padding(.vertical, 6)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Actions

    private func add() {
        model.addAsk(prompt: prompt, directory: directory, account: account, repeats: repeats)
        prompt = ""
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: directory)
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        directory = url.path
        UserDefaults.standard.set(directory, forKey: "askLastDirectory")
    }

    private func addRule() {
        let rule = AskRule(when: .time(hour: 7, minute: 0, days: .weekdays), from: .anyWithSpare, send: .nextTask(ifEmpty: .nothing))
        model.update { $0.autoAsking.rules.append(rule) }
        openRule = rule.id
    }
}

// MARK: Rules

private struct RuleRow: View {
    let model: AppModel
    let rule: AskRule
    let isOpen: Bool
    let toggleOpen: () -> Void

    private var report: AskReport { model.askReport }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.semibold).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: edit(\.enabled)).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            .padding(.horizontal, 14).padding(.vertical, 8).contentShape(Rectangle())
            .onTapGesture(perform: toggleOpen)
            if isOpen { editor }
        }
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Words

    private static let dayNames: [AskDays: String] = [.everyDay: "Every day", .weekdays: "Weekdays", .weekends: "Weekends"]

    private var title: String {
        switch rule.when {
        case .windowIdle: "5h window isn't running"
        case .wasting: "Quota is going to waste"
        case .time(let hour, let minute, let days): "\(Self.dayNames[days] ?? "") at \(String(format: "%02d:%02d", hour, minute))"
        }
    }

    private var subtitle: String { "\(sourceName(rule.from)) · \(sendName)" }

    private func sourceName(_ source: AskSource) -> String {
        switch source {
        case .allWithFiveHour: "All accounts with a 5h window"
        case .anyWithSpare: "Any account with quota to spare"
        case .account(let id): report.account(id)
        }
    }

    private var sendName: String {
        switch rule.send {
        case .hi: "Just \"hi\""
        case .nextTask(let ifEmpty): "Next task in the queue, \(ifEmpty == .hi ? "else \"hi\"" : "else nothing")"
        case .prompt(let text, _): text.isEmpty ? "This prompt" : "“\(AskReport.oneLine(text, limit: 50))”"
        }
    }

    // MARK: Editing

    private enum WhenKind: String { case windowIdle, time, wasting }
    private enum SendKind: String { case hi, nextTask, prompt }

    private func edit<V>(_ keyPath: WritableKeyPath<AskRule, V>) -> Binding<V> {
        Binding(
            get: { rule[keyPath: keyPath] },
            set: { value in model.update { config in
                if let index = config.autoAsking.rules.firstIndex(where: { $0.id == rule.id }) { config.autoAsking.rules[index][keyPath: keyPath] = value }
            } })
    }

    private var whenKind: Binding<WhenKind> {
        Binding(
            get: {
                switch rule.when {
                case .windowIdle: .windowIdle
                case .time: .time
                case .wasting: .wasting
                }
            },
            set: { kind in
                switch kind {
                case .windowIdle: edit(\.when).wrappedValue = .windowIdle
                case .wasting: edit(\.when).wrappedValue = .wasting
                case .time: edit(\.when).wrappedValue = .time(hour: 7, minute: 0, days: .weekdays)
                }
            })
    }

    private var timeOfDay: Binding<Date> {
        Binding(
            get: {
                guard case .time(let hour, let minute, _) = rule.when else { return Date() }
                return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                guard case .time(_, _, let days) = rule.when else { return }
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                edit(\.when).wrappedValue = .time(hour: parts.hour ?? 7, minute: parts.minute ?? 0, days: days)
            })
    }

    private var days: Binding<AskDays> {
        Binding(
            get: { if case .time(_, _, let days) = rule.when { days } else { .everyDay } },
            set: { days in
                guard case .time(let hour, let minute, _) = rule.when else { return }
                edit(\.when).wrappedValue = .time(hour: hour, minute: minute, days: days)
            })
    }

    private var sendKind: Binding<SendKind> {
        Binding(
            get: {
                switch rule.send {
                case .hi: .hi
                case .nextTask: .nextTask
                case .prompt: .prompt
                }
            },
            set: { kind in
                switch kind {
                case .hi: edit(\.send).wrappedValue = .hi
                case .nextTask: edit(\.send).wrappedValue = .nextTask(ifEmpty: .hi)
                case .prompt: edit(\.send).wrappedValue = .prompt("", directory: UserDefaults.standard.string(forKey: "askLastDirectory") ?? NSHomeDirectory())
                }
            })
    }

    private var sources: [AskSource] {
        var all: [AskSource] = [.allWithFiveHour, .anyWithSpare] + model.resolved.filter { !$0.hidden }.map { .account($0.id.description) }
        if !all.contains(rule.from) { all.append(rule.from) }
        return all
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            field("When") {
                Picker("", selection: whenKind) {
                    Text("5h window isn't running").tag(WhenKind.windowIdle)
                    Text("At a time").tag(WhenKind.time)
                    Text("Quota is going to waste").tag(WhenKind.wasting)
                }
                if case .time = rule.when {
                    Picker("", selection: days) { ForEach(AskDays.allCases, id: \.self) { Text(Self.dayNames[$0] ?? "").tag($0) } }
                    DatePicker("", selection: timeOfDay, displayedComponents: .hourAndMinute)
                }
            }
            field("From") {
                Picker("", selection: edit(\.from)) { ForEach(sources, id: \.self) { Text(sourceName($0)).tag($0) } }
            }
            field("Send") {
                Picker("", selection: sendKind) {
                    Text("Just \"hi\"").tag(SendKind.hi)
                    Text("Next task in the queue").tag(SendKind.nextTask)
                    Text("This prompt").tag(SendKind.prompt)
                }
                if case .nextTask(let ifEmpty) = rule.send {
                    Picker("", selection: Binding(get: { ifEmpty }, set: { edit(\.send).wrappedValue = .nextTask(ifEmpty: $0) })) {
                        Text("if empty, \"hi\"").tag(EmptyQueue.hi)
                        Text("if empty, nothing").tag(EmptyQueue.nothing)
                    }
                }
            }
            if case .prompt(let text, let directory) = rule.send {
                field("") {
                    TextField("Prompt", text: Binding(get: { text }, set: { edit(\.send).wrappedValue = .prompt($0, directory: directory) }))
                        .textFieldStyle(.roundedBorder)
                    Button("\(report.folder(directory)) ▾") { chooseFolder(current: directory, text: text) }.frame(maxWidth: 160)
                }
            }
            field("") {
                Button("Delete rule") { model.update { $0.autoAsking.rules.removeAll { $0.id == rule.id } } }
            }
        }
        .padding(.horizontal, 14).padding(.leading, 20).padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
            content().labelsHidden().fixedSize(horizontal: false, vertical: false)
            Spacer(minLength: 0)
        }
    }

    private func chooseFolder(current: String, text: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: current.hasPrefix("~") ? NSHomeDirectory() : current)
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        edit(\.send).wrappedValue = .prompt(text, directory: url.path)
    }
}
