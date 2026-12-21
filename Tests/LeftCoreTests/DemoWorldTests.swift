import Foundation
import Testing
@testable import LeftCore

private let demoNow = date("2026-12-20T09:30:00Z")

@Test func demoWorldHasTheSixFictionalProfilesInOrder() {
    let world = DemoWorld.make(now: demoNow)
    let resolved = world.config.resolve(discovered: world.discovered)
    #expect(resolved.map(\.name) == [
        "Personal Claude", "Personal Codex", "Personal Antigravity",
        "Acme Claude Team", "Acme Claude Enterprise", "Globex Codex Enterprise",
    ])
    #expect(resolved.map(\.id.kind) == [.claude, .codex, .antigravity, .claude, .claude, .codex])
    #expect(world.snapshot.accounts.map(\.account) == resolved.map(\.id))
    #expect(Set(resolved.map(\.key)).count == 6)
}

@Test func demoWorldCoversEveryStateTheDropdownShows() throws {
    let snapshot = DemoWorld.make(now: demoNow).snapshot
    func windows(_ id: AccountID) -> [QuotaWindow] {
        guard case .ok(_, let windows, _)? = snapshot.accounts.first(where: { $0.account == id })?.status else { return [] }
        return windows
    }
    let all = snapshot.accounts.flatMap { windows($0.account) }
    let paces = all.compactMap { Pace($0, now: demoNow) }
    #expect(paces.contains { $0.surplus > 5 })
    #expect(paces.contains { $0.isOverspending })
    #expect(all.contains { ($0.remainingPercent ?? 100) < DisplayConfig().warn && $0.hasQuotaLeft })
    #expect(windows(DemoWorld.antigravity).contains { $0.remainingPercent == 0 })
    let enterprise = try #require(windows(DemoWorld.acmeEnterprise).first)
    #expect(enterprise.spend == Spend(used: 116, limit: 400, currency: "USD"))
    #expect(snapshot.accounts.first { $0.account == DemoWorld.codexPersonal }.map { if case .ok(_, _, let c) = $0.status { c.count } else { 0 } } == 1)
}

@Test func demoWorldIsAnchoredToNow() {
    let later = demoNow.addingTimeInterval(7200)
    let world = DemoWorld.make(now: demoNow)
    let moved = world.reanchored(to: later)
    #expect(moved.checkedAt == later)
    #expect(world.snapshot.accounts.allSatisfy { $0.fetchedAt == demoNow })
    for entry in moved.accounts {
        guard case .ok(_, let windows, _) = entry.status else { continue }
        #expect(windows.allSatisfy { ($0.resetsAt ?? later.addingTimeInterval(1)) > later })
    }
}

@Test func demoWorldNamesNoRealDirectories() {
    let world = DemoWorld.make(now: demoNow)
    let dirs = world.discovered.compactMap(\.dir)
    #expect(dirs.allSatisfy { $0.hasPrefix("~/.claude-acme") || $0.hasPrefix("~/.codex-globex") })
}

@Test func demoPathsStayInsideTheScratchFolder() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("left-demo-test")
    let paths = DemoWorld.paths(in: root)
    let real = LeftPaths.standard()
    for url in [paths.config, paths.cache, paths.historyDirectory, paths.notifications] {
        #expect(url.path.hasPrefix(root.path + "/"))
    }
    #expect(paths.config != real.config && paths.cache != real.cache)
    #expect(paths.historyDirectory != real.historyDirectory && paths.notifications != real.notifications)
}

@Test func siteCastHoldsOnePlanPerProviderInTheOrderToUseThem() {
    let world = DemoWorld.make(now: demoNow, cast: .site)
    let views = Report.views(snapshot: world.snapshot, accounts: world.config.resolve(discovered: world.discovered), now: demoNow)
    let ordered = Report.useNext(views, now: demoNow)
    #expect(ordered.map(\.account.id) == [DemoWorld.codexPersonal, DemoWorld.claudePersonal, DemoWorld.antigravity])
    #expect(ordered.map { $0.waste(now: demoNow) } == [.crit, .warn, .warn])
    // What the site's receipt prints as unused: remaining minus the share of the week still ahead.
    let unused = ordered.compactMap { $0.nextSummary(now: demoNow) }.compactMap { Pace($0.main, now: demoNow)?.surplus.rounded() }
    #expect(unused == [41, 24, 9])
    #expect(world.reanchored(to: demoNow.addingTimeInterval(60)).accounts.count == 3)
}
