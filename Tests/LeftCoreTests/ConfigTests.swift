import Foundation
import Testing
@testable import LeftCore

let defaults3 = [
    AccountID(kind: .claude, dir: nil), AccountID(kind: .claude, dir: "~/.claude-acme"),
    AccountID(kind: .codex, dir: nil), AccountID(kind: .antigravity, dir: nil),
]

@Test func discoveredAccountsGetDefaultKeysAndTitleFlags() {
    let resolved = Config().resolve(discovered: defaults3)
    #expect(resolved.map(\.key) == ["C", "A", "X", "G"])
    #expect(resolved.map(\.title) == [.min, .off, .min, .min])
    #expect(resolved.allSatisfy { !$0.hidden })
}

@Test func keysAvoidReservedAndTakenLetters() {
    let discovered = [
        AccountID(kind: .claude, dir: "~/.claude-acme"), AccountID(kind: .codex, dir: "~/.codex-acme"),
        AccountID(kind: .claude, dir: "~/.claude-team/.claude-acme"), AccountID(kind: .claude, dir: "~/.claude-xray"),
    ]
    #expect(Config().resolve(discovered: discovered).map(\.key) == ["A", "M", "T", "R"])
}

@Test func configOrderAndSettingsWinOverDiscovery() {
    var config = Config()
    config.accounts = [
        AccountConfig(id: "codex", key: "K", title: .off, hidden: true, hiddenWindows: ["week"]),
        AccountConfig(id: "claude:~/.claude-acme", key: "W"),
    ]
    let resolved = config.resolve(discovered: defaults3)
    #expect(resolved.map(\.id.description) == ["codex", "claude:~/.claude-acme", "claude", "antigravity"])
    #expect(resolved[0].key == "K")
    #expect(resolved[0].hidden)
    #expect(resolved[0].showsInDropdown("week") == false)
    #expect(resolved[0].showsInDropdown("5h"))
    #expect(resolved[1].inTitle)
    #expect(resolved[2].key == "C")
}

@Test func missingConfigFileYieldsDefaultsWithoutCreatingAnything() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("left-cfg-\(UUID().uuidString)/config.json")
    let config = try Config.load(from: url)
    #expect(config.display == DisplayConfig())
    #expect(config.display.template == "{each}{key}{min}{/each}")
    #expect(config.display.warn == 20 && config.display.crit == 5)
    #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
}

@Test func partialConfigJSONFillsDefaultsAndRoundTrips() throws {
    let json = #"{"accounts":[{"id":"claude","key":"C","inTitle":true,"windows":{"5h":"menu"}}],"display":{"titleSort":"burn","groupPick":"worst"}}"#
    let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    #expect(config.display.titleSort == .useFastest)
    #expect(config.display.groupPick == .worst && config.display.barsColumns == .all)
    #expect(config.accounts[0].title == .min && config.accounts[0].hiddenWindows.isEmpty)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("left-cfg-\(UUID().uuidString)/config.json")
    try config.save(to: url)
    #expect(try Config.load(from: url) == config)
}

@Test func useFastestWritesItsOwnNameAndTheGraphDefaultsOff() throws {
    var display = DisplayConfig()
    display.titleSort = .useFastest
    let data = try JSONEncoder().encode(display)
    #expect(String(decoding: data, as: UTF8.self).contains(#""titleSort":"useFastest""#))
    #expect(try !JSONDecoder().decode(DisplayConfig.self, from: Data(#"{"titleSort":"useFastest"}"#.utf8)).showGraph)
    #expect(try JSONDecoder().decode(DisplayConfig.self, from: Data(#"{"showGraph":true}"#.utf8)).showGraph)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(DisplayConfig.self, from: Data(#"{"titleSort":"nope"}"#.utf8)) }
}

@Test func keysOfRemovedDropdownOptionsAreIgnored() throws {
    let json = #"{"sort":"least","menuStyle":"table","keepSections":true,"paceNumber":"balance","showPace":false,"showCredits":false,"showSpend":false}"#
    #expect(try JSONDecoder().decode(DisplayConfig.self, from: Data(json.utf8)) == DisplayConfig())
}

@Test func phaseOneConfigStillLoadsWithDefaultsForNewKeys() throws {
    let json = #"{"accounts":[{"id":"claude","key":"C","inTitle":true}],"display":{"sort":"least","warn":30}}"#
    let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    #expect(config.display.warn == 30)
    #expect(config.display.titlePreset == .next && config.display.resetFormat == .relative)
    #expect(config.refresh.minutes == 5 && config.refresh.onOpenIfOlderThan == 60)
    #expect(config.notifications.low && config.notifications.creditExpiry && config.notifications.fiveHour)
}

@Test func customisedPhaseOneTemplateBecomesTheCustomPreset() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"display":{"template":"{each}{key}{week}{/each}"}}"#.utf8))
    #expect(config.display.titlePreset == .custom)
    #expect(config.display.effectiveTemplate == "{each}{key}{week}{/each}")
}

@Test func onlyTheCustomPresetUsesItsOwnTemplate() {
    var display = DisplayConfig()
    display.template = "{key}"
    #expect(display.effectiveTemplate == DisplayConfig.defaultTemplate)
    display.titlePreset = .custom
    #expect(display.effectiveTemplate == "{key}")
}

@Test func presetsOfEarlierVersionsReadAsTheDefault() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"display":{"titlePreset":"warnOnly"}}"#.utf8))
    #expect(config.display.titlePreset == .next)
}

@Test func configRoundTripsThroughJSON() throws {
    var config = Config()
    config.display.titlePreset = .bars
    config.refresh.minutes = 0
    config.notifications.fiveHour = false
    let decoded = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
    #expect(decoded == config)
}

@Test func draggingAnAccountReordersConfigAndMakesTheTitleFollowIt() {
    var config = Config()
    let resolved = config.resolve(discovered: defaults3)   // C, A, X, G
    config.moveAccount(in: resolved, from: 3, to: 0)
    #expect(config.display.titleSort == .custom)
    #expect(config.accounts.map(\.key) == ["G", "C", "A", "X"])
    let again = config.resolve(discovered: defaults3)
    config.moveAccount(in: again, from: 0, to: 3)   // SwiftUI: dropping below index 2 means destination 3
    #expect(config.accounts.map(\.key) == ["C", "A", "G", "X"])
}

@Test func customSortKeepsConfigOrderInTheMenuAndTheTitle() {
    var config = Config()
    let resolved = config.resolve(discovered: defaults3)
    config.moveAccount(in: resolved, from: 3, to: 0)
    let order = config.resolve(discovered: defaults3)
    let snapshot = Snapshot(checkedAt: Date(timeIntervalSince1970: 0), accounts: [])
    let views = Report.views(snapshot: snapshot, accounts: order, now: snapshot.checkedAt)
    #expect(views.map(\.account.key) == ["G", "C", "A", "X"])
    #expect(Report.titleViews(views, accounts: order, display: config.display, now: snapshot.checkedAt).map(\.account.key) == ["G", "C", "X"])
}

@Test func accountAppearanceRoundTripsAndOldEntriesStillDecode() throws {
    var config = Config()
    config.accounts = [
        AccountConfig(id: "claude", key: "C", name: "Acme main", color: "#AABBCC", icon: .sfSymbol("star.fill")),
        AccountConfig(id: "codex", key: "X", icon: .emoji("🦊")),
        AccountConfig(id: "antigravity", key: "G", icon: .letter),
    ]
    #expect(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config)) == config)

    let old = try JSONDecoder().decode(Config.self, from: Data(#"{"accounts":[{"id":"codex","key":"X","inTitle":true}]}"#.utf8))
    #expect(old.accounts[0].name == nil && old.accounts[0].color == nil && old.accounts[0].icon == nil)
    let resolved = old.resolve(discovered: [])[0]
    #expect(resolved.name == "codex" && resolved.colorHex == "#10A37F" && resolved.icon == .providerLogo)
}

@Test func appearanceOverridesApplyAndResetClearsThem() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", name: "Acme main", color: "aabbcc", icon: .letter)]
    let resolved = config.resolve(discovered: [AccountID(kind: .claude, dir: nil)])[0]
    #expect(resolved.name == "Acme main" && resolved.colorHex == "#AABBCC" && resolved.icon == .letter)
    config.accounts[0].resetAppearance()
    #expect(config.resolve(discovered: [])[0].name == "claude" && config.resolve(discovered: [])[0].colorHex == "#D97757")
}

@Test func adoptKeepsAppearance() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", name: "Acme main")]
    config.adopt(config.resolve(discovered: defaults3))
    #expect(config.accounts[0].name == "Acme main")
}

@Test func badColourTextIsIgnored() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data(#"{"accounts":[{"id":"claude","color":"red"}]}"#.utf8))
    #expect(config.accounts[0].color == nil)
}

private func decodeAccount(_ json: String) throws -> AccountConfig {
    try JSONDecoder().decode(AccountConfig.self, from: Data(json.utf8))
}

@Test func oldInTitleAndWindowSwitchesDecodeToTheSameBehaviour() throws {
    // Not in the title: nothing from this account, whatever its windows said.
    let out = try decodeAccount(#"{"id":"claude","key":"C","inTitle":false,"windows":{"week":"off"}}"#)
    #expect(out.title == .off && out.hiddenWindows == ["week"])
    // In the title with every window left on: the minimum of the shown windows.
    #expect(try decodeAccount(#"{"id":"claude","key":"C","inTitle":true}"#).title == .min)
    // `off` windows leave the dropdown; `menu` and `title` ones stay in it.
    let mixed = try decodeAccount(#"{"id":"codex","key":"X","inTitle":true,"windows":{"5h":"off","week":"menu","month":"title"}}"#)
    #expect(mixed.hiddenWindows == ["5h"])
    // A lone titled window with the rest menu-only is that window.
    #expect(mixed.title == .window("month"))
    var config = Config()
    config.accounts = [mixed]
    let resolved = config.resolve(discovered: [])[0]
    #expect(!resolved.showsInDropdown("5h") && resolved.showsInDropdown("week"))
}

@Test func newAccountFieldsRoundTripWithoutLegacyKeys() throws {
    let account = AccountConfig(id: "claude", key: "C", title: .window("week"), hiddenWindows: ["5h"])
    let data = try JSONEncoder().encode(account)
    let text = String(decoding: data, as: UTF8.self)
    #expect(!text.contains("inTitle") && !text.contains("\"windows\""))
    #expect(try JSONDecoder().decode(AccountConfig.self, from: data) == account)
    #expect(try decodeAccount(#"{"id":"claude","title":"off"}"#).title == .off)
    #expect(try decodeAccount(#"{"id":"claude","title":"min","inTitle":false}"#).title == .min)
}

@Test func displayDefaultsCoverTheNewSwitches() throws {
    let display = try JSONDecoder().decode(DisplayConfig.self, from: Data(#"{"resetFormat":"both"}"#.utf8))
    #expect(display.resetFormat == .both && display.tintKeys)
}

@Test func dropdownCheckboxHidesAndShowsAWholeSpan() {
    let groupedWeek = [
        QuotaWindow(id: "gemini-week", span: .week, group: "Gemini", state: .unused),
        QuotaWindow(id: "cgpt-week", span: .week, group: "Claude and GPT", state: .unused),
    ]
    var account = AccountConfig(id: "antigravity", key: "G", hiddenWindows: ["gemini-5h"])
    account.setDropdown(false, for: groupedWeek)
    #expect(account.hiddenWindows == ["cgpt-week", "gemini-5h", "gemini-week"])
    account.setDropdown(true, for: groupedWeek)
    #expect(account.hiddenWindows == ["gemini-5h"])
}

@Test func barsPerColumnDefaultsToThreeAndIsClampedToTwoThroughFour() throws {
    func decode(_ json: String) throws -> DisplayConfig { try JSONDecoder().decode(DisplayConfig.self, from: Data(json.utf8)) }
    #expect(try decode("{}").barsPerColumn == 3)
    #expect(try decode(#"{"barsPerColumn": 9}"#).barsPerColumn == 4)
    #expect(try decode(#"{"barsPerColumn": 1}"#).barsPerColumn == 2)
}
