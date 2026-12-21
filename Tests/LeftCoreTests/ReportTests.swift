import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2026-12-19T12:00:00Z")
private let claude = AccountID(kind: .claude, dir: nil)
private let codex = AccountID(kind: .codex, dir: nil)
private let agy = AccountID(kind: .antigravity, dir: nil)

private func active(_ id: String, _ span: WindowSpan, _ remaining: Double, in seconds: TimeInterval?, group: String? = nil) -> QuotaWindow {
    QuotaWindow(id: id, span: span, group: group, state: .active(remainingPercent: remaining, resetsAt: seconds.map { t0.addingTimeInterval($0) }))
}

private let day: TimeInterval = 86400

private func snapshot() -> Snapshot {
    func ok(_ id: AccountID, _ windows: [QuotaWindow]) -> AccountSnapshot {
        AccountSnapshot(account: id, fetchedAt: t0, status: .ok(plan: nil, windows: windows, credits: []))
    }
    return Snapshot(checkedAt: t0, accounts: [
        ok(claude, [active("5h", .fiveHour, 79, in: 4800), active("week", .week, 63, in: 2 * day + 17 * 3600 + 120)]),
        ok(codex, [active("week", .week, 73, in: 3 * day + 19 * 3600)]),
        ok(agy, [
            active("gemini-week", .week, 0.001, in: 3 * day, group: "Gemini"),
            QuotaWindow(id: "gemini-5h", span: .fiveHour, group: "Gemini", state: .disabled(reason: "x")),
            QuotaWindow(id: "cgpt-week", span: .week, group: "Claude and GPT", state: .unused),
            QuotaWindow(id: "cgpt-5h", span: .fiveHour, group: "Claude and GPT", state: .unused),
        ]),
    ])
}

private func views(_ config: Config = Config()) -> [AccountView] {
    Report.views(snapshot: snapshot(), accounts: config.resolve(discovered: [claude, codex, agy]), now: t0)
}

private func titleViews(_ config: Config = Config()) -> [AccountView] {
    Report.titleViews(views(config), accounts: config.resolve(discovered: [claude, codex, agy]), display: config.display, now: t0)
}

private func render(_ template: String, _ config: Config = Config()) -> String {
    Template.render(template, views: titleViews(config), groupPick: config.display.groupPick, now: t0)
}

@Test func defaultTemplateRendersKeyAndMinPerTitleAccount() {
    #expect(render(DisplayConfig.defaultTemplate) == "C63 X73 G100")
}

@Test func groupedAccountUsesBestGroupByDefaultAndWorstOnRequest() {
    var config = Config()
    #expect(titleViews(config)[2].representative(groupPick: .best) == Representative(windowID: "cgpt-week", group: "Claude and GPT", remainingPercent: 100, resetsAt: nil))
    #expect(titleViews(config)[2].representative(groupPick: .best)?.label == "claude and gpt")
    config.display.groupPick = .worst
    #expect(render(DisplayConfig.defaultTemplate, config) == "C63 X73 G0")
}

@Test func titleChoiceNamesOneWindowOrTheMinimumOfTheDropdownWindows() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", title: .window("5h"))]
    #expect(render("{key}{min}", config).hasPrefix("C79"))
    config.accounts = [AccountConfig(id: "claude", key: "C", title: .off)]
    #expect(!titleViews(config).contains { $0.account.id == claude })
}

@Test func windowsHiddenFromTheDropdownLeaveItAndTheMinimumButStayAvailableToTheTitle() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", hiddenWindows: ["5h"])]
    #expect(views(config).first { $0.account.id == claude }?.windows.map(\.id) == ["week"])
    #expect(render("{key}{min}", config).hasPrefix("C63"))
    config.accounts = [AccountConfig(id: "claude", key: "C", title: .window("5h"), hiddenWindows: ["5h"])]
    #expect(render("{key}{min}", config).hasPrefix("C79"))
}

@Test func spanTokensAndResetRenderPerAccountWithDashForMissing() {
    #expect(render("{each}{key}:{5h}/{week}/{month}@{reset}{/each}") == "C:79/63/–@2d17h X:–/73/–@3d19h G:100/100/–@–")
}

@Test func literalTextAndTokensOutsideEachReadFirstAccount() {
    #expect(render("left [{each}{key}={min}%{/each}] {key}") == "left [C=63% X=73% G=100%] C")
    #expect(render("no tokens {unknown}") == "no tokens {unknown}")
}

@Test func titleFollowsTheDropdownSortUnlessGivenItsOwn() {
    var config = Config()
    #expect(titleViews(config).map(\.account.key) == Report.useNext(views(config), now: t0).map(\.account.key))
    config.display.titleSort = .custom
    #expect(titleViews(config).map(\.account.key) == ["C", "X", "G"])
    config.display.titleSort = .least
    #expect(titleViews(config).map(\.account.key) == ["G", "C", "X"])
}

@Test func oneBarsColumnShowsOnlyTheTopOfTheTitleOrder() {
    var config = Config()
    config.display.titlePreset = .bars
    config.display.barsPerColumn = 2
    config.display.barsColumns = .one
    let label = TitleLabel.make(titleViews: titleViews(config), display: config.display, now: t0)
    guard case .bars(let bars, _) = label.content else { Issue.record("expected bars"); return }
    #expect(bars.count == 2)
}

@Test func accountsSortByBestWindowUnderTheRule() {
    // claude 5h resets in 80 minutes; gemini-week has no quota left so agy goes behind codex
    #expect(views().map(\.account.key) == ["C", "X", "G"])
    #expect(views()[0].windows.map(\.id) == ["5h", "week"])
}

@Test func hiddenAccountsAreNotViewed() {
    var config = Config()
    config.accounts = [AccountConfig(id: "codex", key: "X", hidden: true)]
    #expect(views(config).map(\.account.key) == ["C", "G"])
}

@Test func relativeAndAbsoluteTimeFormats() {
    #expect(TimeFormat.relative(from: t0, to: t0.addingTimeInterval(2 * day + 17 * 3600 + 119)) == "2d17h")
    #expect(TimeFormat.relative(from: t0, to: t0.addingTimeInterval(2 * 3600 + 31 * 60)) == "2h31m")
    #expect(TimeFormat.relative(from: t0, to: t0.addingTimeInterval(45)) == "<1m")
    #expect(TimeFormat.relative(from: t0, to: t0.addingTimeInterval(-5)) == "now")
    #expect(TimeFormat.absolute(date("2026-12-26T14:57:00Z"), timeZone: TimeZone(identifier: "UTC")!) == "12/26 14:57")
}

private func label(_ preset: TitlePreset, _ edit: (inout Config) -> Void = { _ in }) -> TitleLabel {
    var config = Config()
    config.display.titlePreset = preset
    edit(&config)
    return TitleLabel.make(titleViews: titleViews(config), display: config.display, now: t0)
}

// At t0 Claude's week has 63% left with 39% of its time ahead (+24) and Codex's 73% with 54% ahead (+19): both are
// behind. Antigravity's Gemini is spent and its other group not started, so nothing of it is going to waste.
@Test func titleColoursQuotaGoingUnusedNotQuotaRunningLow() {
    guard case .text(let lines) = label(.logoNumber).content else { Issue.record("expected text"); return }
    #expect(lines[0].filter { $0.severity == .warn }.map(\.text) == ["63", "73"])   // keys keep their own colour
    guard case .bars(let bars, _) = label(.bars).content else { Issue.record("expected bars"); return }
    #expect(Dictionary(uniqueKeysWithValues: bars.map { ($0.key, $0.severity) }) == ["C": .warn, "X": .warn, "G": .ok])
}

@Test func nextPresetShowsOnlyTheAccountToUseNextWithItsReset() {
    let next = label(.next)
    #expect(next.plainText == "C63% 2d17h")
    #expect(next.severity == .warn)
    guard case .text(let lines) = next.content else { Issue.record("expected text"); return }
    #expect(lines[0].first == TitleLabel.Run(text: "C", severity: .ok, tint: "#D97757", logo: .claude))
}

@Test func nextPresetSkipsAnAccountWaitingOnItsFiveHourWindow() {
    func ok(_ id: AccountID, _ windows: [QuotaWindow]) -> AccountSnapshot {
        AccountSnapshot(account: id, fetchedAt: t0, status: .ok(plan: nil, windows: windows, credits: []))
    }
    func next(_ accounts: [AccountSnapshot]) -> String {
        let config = Config(), resolved = config.resolve(discovered: accounts.map(\.account))
        let views = Report.views(snapshot: Snapshot(checkedAt: t0, accounts: accounts), accounts: resolved, now: t0)
        return TitleLabel.make(
            titleViews: Report.titleViews(views, accounts: resolved, display: config.display, now: t0), display: config.display, now: t0
        ).plainText
    }
    let blocked = ok(claude, [active("5h", .fiveHour, 0, in: 2460), active("week", .week, 90, in: day)])
    #expect(next([blocked, ok(codex, [active("week", .week, 40, in: 5 * day)])]) == "X40% 5d0h")
    #expect(next([blocked]) == "C0% 41m")   // nothing else to use: when it comes back
}

@Test func barsPresetDrawsOneBarPerTitleAccount() {
    guard case .bars(let bars, let perColumn) = label(.bars).content else { Issue.record("expected bars"); return }
    #expect(bars.map(\.key) == ["C", "X", "G"])
    #expect(perColumn == 3)
    #expect(bars[0].fraction == 0.63 && bars[2].fraction == 1)
}

@Test func customPresetUsesTheTemplateAndAbsoluteResetFormat() {
    let custom = label(.custom) { $0.display.template = "{each}{key}:{reset}{/each}"; $0.display.resetFormat = .absolute }
    #expect(custom.plainText.hasPrefix("C:12/22"))
}

@Test func keyLettersTakeTheAccountColourAndDigitsKeepSeverity() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", color: "#112233")]
    config.display.titlePreset = .logoNumber
    guard case .text(let lines) = label(.logoNumber, { $0 = config }).content else { Issue.record("expected text"); return }
    #expect(lines[0].first == TitleLabel.Run(text: "C", severity: .ok, tint: "#112233", logo: .claude))
    #expect(lines[0].dropFirst().first?.tint == nil)
    #expect(lines[0].contains { $0.text == "X" && $0.tint == "#10A37F" })
}

@Test func customNameShowsInTheOneLiner() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", name: "Acme main")]
    let resolved = config.resolve(discovered: [claude])
    let views = Report.views(snapshot: snapshot(), accounts: resolved, now: t0)
    #expect(Renderer(display: config.display, now: t0).oneLine(views).hasPrefix("Acme main 63%"))
}

@Test func logoPresetKeepsTheKeyTextAndNamesTheProvider() {
    guard case .text(let lines) = label(.logoNumber).content else { Issue.record("expected text"); return }
    #expect(lines[0].compactMap(\.logo) == [.claude, .codex, .antigravity])
    #expect(lines[0].first == TitleLabel.Run(text: "C", severity: .ok, tint: "#D97757", logo: .claude))
    #expect(label(.logoNumber).plainText == "C63 X73 G100")
}

@Test func untintedKeysDropTheAccountColour() {
    let plain = label(.logoNumber) { $0.display.tintKeys = false }
    guard case .text(let lines) = plain.content else { Issue.record("expected text"); return }
    #expect(lines[0].allSatisfy { $0.tint == nil })
    guard case .bars(let bars, _) = label(.bars, { $0.display.tintKeys = false }).content else { Issue.record("expected bars"); return }
    #expect(bars.allSatisfy { $0.tint == nil })
}

@Test func bothResetFormatShowsRelativeThenAbsolute() {
    let reset = t0.addingTimeInterval(2 * day + 17 * 3600)
    let utc = TimeZone(identifier: "UTC")!
    #expect(TimeFormat.reset(reset, now: t0, format: .both, timeZone: utc) == "2d17h · 12/22 05:00")
}
