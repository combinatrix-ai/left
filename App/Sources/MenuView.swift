import AppKit
import LeftCore
import SwiftUI

/// The dropdown: one block per account, then the footer.
struct MenuContent: View {
    let model: AppModel
    var openSettings: () -> Void = {}
    var openGraph: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.snapshot == nil {
                Text(model.isRefreshing ? "Reading accounts…" : "No data yet")
                    .foregroundStyle(.secondary).padding(14)
            } else if model.views.isEmpty {
                Text("No accounts found").foregroundStyle(.secondary).padding(14)
            } else {
                content.padding(.vertical, 8)
            }
            if let error = model.lastError {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 14).padding(.bottom, 6)
            }
            Divider()
            footer
        }
        .frame(width: 340)
        .onAppear { model.refreshIfStale() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.refreshIfStale() }
    }

    @ViewBuilder private var content: some View {
        ForEach(Report.useNext(model.views, now: model.now), id: \.account.id) { AccountRow(view: $0, model: model) }
    }

    /// Only while Auto Asking is on. Opens its settings tab.
    private var autoAskingLine: some View {
        Button {
            model.settingsTab = .autoAsking
            openSettings()
        } label: {
            HStack {
                Text("Auto Asking").fontWeight(.medium) + Text(" · \(model.asks.count) queued")
                Spacer()
                if let next = model.nextAskCheck, next > model.now { Text("next check in \(AskReport.minutes(until: next, from: model.now))") }
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.config.autoAsking.enabled { autoAskingLine }
            Text(model.isRefreshing ? "Updating…" : Format.updated(model.snapshot?.checkedAt, now: model.now))
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 6)
            FooterButton(title: "Refresh", shortcut: "⌘R") { Task { await model.refresh(force: true) } }
                .keyboardShortcut("r")
            FooterButton(title: "Graph…", shortcut: "⌘G", action: openGraph)
                .keyboardShortcut("g")
            FooterButton(title: "Settings…", shortcut: "⌘,", action: openSettings)
            .keyboardShortcut(",")
            FooterButton(title: "Quit", shortcut: "⌘Q") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(.bottom, 6)
    }
}

private struct FooterButton: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack { Text(title); Spacer(); Text(shortcut).foregroundStyle(.secondary) }
                .padding(.horizontal, 14).padding(.vertical, 3).contentShape(Rectangle())
                .background(hovering ? Color.accentColor.opacity(0.18) : .clear)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: Account rows

private struct AccountRow: View {
    let view: AccountView
    let model: AppModel

    var body: some View {
        let summaries = view.summaries
        let rows = WindowRow.rows(of: view, display: model.display, now: model.now)
        let grouped = summaries.count > 1
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Centred on the name's capitals: the row aligns on text baselines, and the icon has none.
                AccountIconView(account: view.account, size: 12)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                Text(view.account.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                if let plan = view.plan { Text(plan).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 4)
                if !grouped, let summary = summaries.first, let main = rows.first(where: { $0.id == summary.main.id }) {
                    Headline(row: main, spent: summary.availability == .exhausted, size: 15, model: model)
                }
            }
            .opacity(view.availability == .exhausted ? 0.55 : 1)
            if let failure = view.failure {
                FailureRow(failure: failure)
            } else {
                ForEach(summaries, id: \.main.id) { summary in
                    QuotaBlock(summary: summary, rows: rows, grouped: grouped, account: view.account, model: model)
                }
            }
            if !view.credits.isEmpty {
                Label(Format.creditsLine(view.credits), systemImage: "ticket").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }
}

/// The bar and its line of text for one account, or for one model group of a grouped account.
private struct QuotaBlock: View {
    let summary: AccountSummary
    let rows: [WindowRow]
    let grouped: Bool
    let account: ResolvedAccount
    let model: AppModel

    var body: some View {
        let display = model.display
        let spent = summary.availability == .exhausted
        if let main = rows.first(where: { $0.id == summary.main.id }) {
            VStack(alignment: .leading, spacing: 4) {
                if grouped {
                    HStack(alignment: .firstTextBaseline) {
                        Text(summary.group ?? "").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        Headline(row: main, spent: spent, size: 13, model: model)
                    }
                    .padding(.top, 2)
                }
                if !spent {
                    if let percent = main.percent {
                        ProgressTrack(
                            fraction: percent / 100, marker: main.pace.map { $0.evenRemaining / 100 },
                            surplusTint: main.severity == .ok ? nil : main.severity.fill)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text([main.spanLabel, main.resetText(now: model.now)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let short = summary.short.flatMap({ s in rows.first { $0.id == s.id } }) { ShortWindowNote(row: short, model: model) }
                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    WeekGraph(window: summary.main, account: account, model: model, indent: 0)
                }
            }
            .opacity(spent ? 0.55 : 1)
        }
    }
}

/// The large number at the right; for a spent window, when it comes back instead.
private struct Headline: View {
    let row: WindowRow
    let spent: Bool
    let size: CGFloat
    let model: AppModel

    var body: some View {
        if spent {
            Text(row.resetsAt.map { "back in \(TimeFormat.relative(from: model.now, to: $0))" } ?? "used up")
                .font(.system(size: 12)).monospacedDigit()
        } else {
            Text(row.percent.map(Format.percent) ?? "paused")
                .font(.system(size: size, weight: .semibold)).monospacedDigit().foregroundStyle(row.severity.tint)
        }
    }
}

/// "5h 92%" beside the long window; when it comes back once it is spent.
private struct ShortWindowNote: View {
    let row: WindowRow
    let model: AppModel

    var body: some View {
        if let percent = row.percent {
            let back = percent.rounded() == 0 ? row.resetsAt.map { "back in \(TimeFormat.relative(from: model.now, to: $0))" } : nil
            Text("\(row.spanLabel) \(back ?? Format.percent(percent))").monospacedDigit().lineLimit(1)
        }
    }
}

private struct ProgressTrack: View {
    let fraction: Double
    /// Where an even pace would leave the bar, 0...1.
    var marker: Double? = nil
    /// Colours what is left beyond the marker: the part that goes unused at this pace.
    var surplusTint: Color? = nil

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let filled = max(6, width * min(max(fraction, 0), 1))
            let tick = marker.map { min(max(width * $0 - 1, 0), width - 2) }
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.22))
                Capsule().fill(.primary.opacity(0.78)).frame(width: filled)
                if let surplusTint, let tick, filled > tick {
                    Rectangle().fill(surplusTint).frame(width: filled - tick).offset(x: tick)
                        .frame(width: width, alignment: .leading)
                        .mask(alignment: .leading) { Capsule().frame(width: filled) }
                }
            }
            // An overlay, so the taller tick does not stretch the bar it sits on.
            .overlay(alignment: .leading) {
                if let tick { Capsule().fill(.primary).frame(width: 2, height: 12).offset(x: tick) }
            }
        }
        .frame(height: 6)
    }
}

/// The current cycle's small line chart under a week or month row, when "Week graph" is on.
private struct WeekGraph: View {
    let window: QuotaWindow
    let account: ResolvedAccount
    let model: AppModel
    let indent: CGFloat

    var body: some View {
        if let graph = model.dropdownGraph(for: account, windowID: window.id) {
            Sparkline(graph: graph, tint: Color(hex: account.colorHex)).padding(.leading, indent).padding(.vertical, 2)
        }
    }
}

struct FailureRow: View {
    let failure: FetchFailure

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(Format.failure(failure), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.red)
            if case .needsLogin(let command) = failure {
                HStack(spacing: 6) {
                    Text(command).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .lineLimit(2).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless).help("Copy command")
                }
            }
        }
    }
}
