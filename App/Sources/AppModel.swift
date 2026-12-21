import AppKit
import LeftCore
import Observation
import SwiftUI

/// The one source of truth for the app: config on disk, the latest snapshot, and the refresh/notify loop.
/// Views read it; settings write through `update`, which saves config.json immediately (the CLI reads the same file).
@MainActor @Observable
final class AppModel {
    let home = FileManager.default.homeDirectoryForCurrentUser
    /// `--demo-mode`: a synthetic world instead of the real accounts. Paths point into a scratch folder, so
    /// config, cache, history and the notification ledger of the real app are never read or written.
    let demo: DemoWorld?
    let paths: LeftPaths
    let updater: Updater?

    private(set) var config = Config()
    private(set) var resolved: [ResolvedAccount] = []
    private(set) var snapshot: Snapshot?
    private(set) var isRefreshing = false
    /// Ticks every 30 s so relative times ("2m ago", "resets in 2d17h") stay current.
    private(set) var now = Date()
    private(set) var lastError: String?
    /// The current cycle of every week and month window, from left's own history. Rebuilt after each refresh.
    private(set) var graphs: [AccountID: [CycleGraph]] = [:]
    var settingsTab = SettingsTab(rawValue: DebugOptions.settingsTab ?? "") ?? .accounts
    var selectedAccount: AccountID?
    var isAddingAccount = false
    var addAccountDraft = AddAccountDraft()
    /// 640 pt; `--capture` makes it taller to photograph the whole of a scrolling tab.
    var settingsHeight: CGFloat = 640

    private var discovered: [AccountID] = []
    private var ledger: NotificationLedger
    private let ledgerStore: NotificationLedgerStore
    private var configStamp: Date?
    private var tickTask: Task<Void, Never>?
    private var timedTask: Task<Void, Never>?

    init(demo: Bool = DebugOptions.demo) {
        let world = demo ? DemoWorld.make(now: Date(), cast: DebugOptions.demoCast) : nil
        self.demo = world
        updater = world == nil ? Updater() : nil
        paths = world == nil
            ? LeftPaths.standard()
            : DemoWorld.paths(in: FileManager.default.temporaryDirectory.appendingPathComponent("left-demo-\(UUID().uuidString)"))
        ledgerStore = NotificationLedgerStore(url: paths.notifications)
        if let world {
            ledger = NotificationLedger()
            config = world.config
            discovered = world.discovered
            resolved = config.resolve(discovered: discovered)
            snapshot = world.snapshot
            useSyntheticGraphs()
            Notifier.shared.isSilent = true
            tickTask = Task { [weak self] in await self?.runTicks() }
            return
        }
        ledger = ledgerStore.load()
        loadConfigFromDisk()
        discovered = Discovery.accounts(home: home)
        resolved = config.resolve(discovered: discovered)
        snapshot = SnapshotCache(url: paths.cache).load()
        Notifier.shared.start()
        Task { await reloadGraphs() }
        tickTask = Task { [weak self] in await self?.runTicks() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in await self?.refresh(force: false) } }
        Task { await refresh(force: false) }
    }

    // MARK: Derived

    var display: DisplayConfig { config.display }

    var views: [AccountView] {
        guard let snapshot else { return [] }
        return Report.views(snapshot: snapshot, accounts: resolved, now: now)
    }

    var titleViews: [AccountView] {
        Report.titleViews(views, accounts: resolved, display: config.display, now: now)
    }

    var titleLabel: TitleLabel {
        TitleLabel.make(titleViews: titleViews, display: config.display, now: now)
    }

    func view(for account: ResolvedAccount) -> AccountView? {
        snapshot.map { Report.views(snapshot: $0, accounts: [account], now: now).first } ?? nil
    }

    /// What the last fetch returned for this account, in the provider's order. Empty until the first successful read.
    func fetchedWindows(for account: ResolvedAccount) -> [QuotaWindow] {
        if case .ok(_, let windows, _)? = status(of: account) { windows } else { [] }
    }

    func plan(of account: ResolvedAccount) -> String? {
        if case .ok(let plan, _, _)? = status(of: account) { plan } else { nil }
    }

    func status(of account: ResolvedAccount) -> AccountStatus? {
        snapshot?.accounts.first { $0.account == account.id }?.status
    }

    // MARK: Config

    /// Applies a change and writes config.json right away.
    func update(_ change: (inout Config) -> Void) {
        change(&config)
        save()
        resolved = config.resolve(discovered: discovered)
    }

    func binding<Value>(_ keyPath: WritableKeyPath<Config, Value>) -> Binding<Value> {
        Binding(get: { self.config[keyPath: keyPath] }, set: { value in self.update { $0[keyPath: keyPath] = value } })
    }

    /// Edits one account's entry, first writing every resolved account into the config so the edit has a home.
    func editAccount(_ id: AccountID, _ change: (inout AccountConfig) -> Void) {
        update { config in
            if !config.accounts.contains(where: { $0.id == id.description }) || config.accounts.count < self.resolved.count {
                config.adopt(self.resolved)
            }
            guard let index = config.accounts.firstIndex(where: { $0.id == id.description }) else { return }
            change(&config.accounts[index])
        }
    }

    /// What "−" will do to this account, from the discovery result of the last scan.
    func removalOutcome(of account: ResolvedAccount) -> RemovalOutcome {
        account.removalOutcome(discovered: discovered)
    }

    func addAccount(_ id: AccountID) throws {
        var edited = config
        try edited.addAccount(id, discovered: discovered)
        update { $0 = edited }
        selectedAccount = id
        Task { await refresh(force: true) }
    }

    func removeAccount(_ id: AccountID) {
        update { [discovered] in $0.removeAccount(id, discovered: discovered) }
        selectedAccount = nil
        Task { await refresh(force: true) }
    }

    /// One real fetch, outside the snapshot and the cache: the sheet's "Check". Demo mode never starts a CLI.
    func check(_ id: AccountID) async -> AccountStatus {
        if let demo {
            return demo.snapshot.accounts.first { $0.account == id }?.status
                ?? .failed(.needsLogin(command: "\(id.kind.rawValue) login"))
        }
        return await LiveFetcher(home: home).fetch(id)
    }

    /// Drag-and-drop: put `moving` where `target` is (or at the end when `target` is nil). Sort becomes custom.
    func move(_ moving: AccountID, before target: AccountID?) {
        guard let source = resolved.firstIndex(where: { $0.id == moving }) else { return }
        let destination = target.flatMap { id in resolved.firstIndex { $0.id == id } } ?? resolved.count
        let snapshotOfResolved = resolved
        update { $0.moveAccount(in: snapshotOfResolved, from: source, to: destination) }
    }

    private func save() {
        do {
            try config.save(to: paths.config)
            configStamp = modificationDate(paths.config)
            lastError = nil
        } catch {
            lastError = "Could not save config: \(error.localizedDescription)"
        }
    }

    private func loadConfigFromDisk() {
        configStamp = modificationDate(paths.config)
        do { config = try Config.load(from: paths.config) } catch {
            lastError = "Ignoring unreadable config: \(error.localizedDescription)"
        }
    }

    /// Picks up edits made by hand or by another tool.
    private func reloadConfigIfChanged() {
        guard modificationDate(paths.config) != configStamp else { return }
        loadConfigFromDisk()
        resolved = config.resolve(discovered: discovered)
    }

    private func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    // MARK: Refresh

    /// On menu open: refresh only if what we show is older than `refresh.onOpenIfOlderThan`.
    func refreshIfStale() {
        reloadConfigIfChanged()
        let age = snapshot.map { Date().timeIntervalSince($0.checkedAt) } ?? .infinity
        if age > config.refresh.onOpenIfOlderThan { Task { await refresh(force: true) } }
    }

    func refresh(force: Bool) async {
        guard !isRefreshing else { return }
        if let demo {
            now = Date()
            snapshot = Snapshot(checkedAt: now, accounts: demo.reanchored(to: now).accounts)
            useSyntheticGraphs()
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        reloadConfigIfChanged()
        let home = self.home
        discovered = await Task.detached { Discovery.accounts(home: home) }.value
        resolved = config.resolve(discovered: discovered)
        let accounts = resolved.filter { !$0.hidden }.map(\.id)
        let fresh = await Refresher.snapshot(
            accounts: accounts, fetcher: LiveFetcher(home: home), paths: paths, forceRefresh: force)
        let previous = snapshot
        snapshot = fresh
        now = Date()
        notify(previous: previous, current: fresh)
        await reloadGraphs()
    }

    func graphs(for account: ResolvedAccount) -> [CycleGraph] { graphs[account.id] ?? [] }

    /// The graph of one window, when the dropdown shows that window and graphs are on.
    func dropdownGraph(for account: ResolvedAccount, windowID: String) -> CycleGraph? {
        guard config.display.showGraph, account.showsInDropdown(windowID) else { return nil }
        return graphs(for: account).first { $0.windowID == windowID }
    }

    private func reloadGraphs() async {
        guard demo == nil, let snapshot else { return }
        let store = HistoryStore(directory: paths.historyDirectory)
        let now = Date()
        graphs = await Task.detached {
            var built: [AccountID: [CycleGraph]] = [:]
            for entry in snapshot.accounts {
                guard case .ok(_, let windows, _) = entry.status else { continue }
                built[entry.account] = CycleGraph.cycles(windows: windows, history: store.entries(entry.account), now: now)
            }
            return built
        }.value
    }

    /// Demo mode: draws every graph from made-up readings. Nothing is read from or written to a history directory.
    private func useSyntheticGraphs() {
        guard let snapshot else { return }
        var built: [AccountID: [CycleGraph]] = [:]
        for (index, entry) in snapshot.accounts.enumerated() {
            guard case .ok(_, let windows, _) = entry.status else { continue }
            let history = windows.flatMap { SyntheticHistory.entries(for: $0, seed: index, now: now) }
            built[entry.account] = CycleGraph.cycles(windows: windows, history: history, now: now)
        }
        graphs = built
    }

    /// The ↻ button: look for accounts again and read them all.
    func rescan() { Task { await refresh(force: true) } }

    /// The config path as the settings window shows it; in demo mode the real file is not the one in use.
    var configDisplayPath: String {
        demo == nil ? abbreviateHome(paths.config, home: home) : DemoWorld.displayedConfigPath
    }

    /// `--capture` only: shows an account as signed out so its failure screens can be photographed.
    func debugFail(_ id: AccountID, command: String) {
        guard let current = snapshot else { return }
        let accounts = current.accounts.map {
            $0.account == id ? AccountSnapshot(account: id, fetchedAt: $0.fetchedAt, status: .failed(.needsLogin(command: command))) : $0
        }
        snapshot = Snapshot(checkedAt: current.checkedAt, accounts: accounts)
    }

    private func notify(previous: Snapshot?, current: Snapshot) {
        let settings = config.notificationSettings(resolved: resolved)
        let (events, next) = NotificationEngine.evaluate(
            previous: previous, current: current, ledger: ledger, settings: settings, now: Date())
        ledger = next
        try? ledgerStore.save(ledger)
        if !events.isEmpty {
            let names = Dictionary(uniqueKeysWithValues: resolved.map { ($0.id, $0.name) })
            let summary = NotificationEngine.summary(events, names: names)
            Notifier.shared.deliver(title: summary.title, body: summary.body)
        }
        scheduleTimedCheck(snapshot: current)
    }

    /// One timer for the soonest moment that matters: a window reset or a credit expiry stage.
    private func scheduleTimedCheck(snapshot: Snapshot) {
        timedTask?.cancel()
        guard let next = NotificationEngine.nextTimedEvents(snapshot: snapshot, ledger: ledger, now: Date(), allResets: config.notifications.reset).first else { return }
        timedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow + 3)))
            guard !Task.isCancelled else { return }
            await self?.refresh(force: true)
        }
    }

    private func runTicks() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            now = Date()
            reloadConfigIfChanged()
            let minutes = config.refresh.minutes
            guard minutes > 0 else { continue }
            let age = snapshot.map { Date().timeIntervalSince($0.checkedAt) } ?? .infinity
            if age >= Double(minutes) * 60 - 5 { await refresh(force: true) }
        }
    }
}
