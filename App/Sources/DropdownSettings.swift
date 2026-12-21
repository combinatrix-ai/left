import LeftCore
import SwiftUI

/// What the menubar dropdown lists and how.
struct DropdownTab: View {
    let model: AppModel

    private var display: DisplayConfig { model.display }
    private static let spans: [(label: String, span: WindowSpan)] = [("5h", .fiveHour), ("week", .week), ("month", .month)]

    var body: some View {
        SettingsForm {
            SettingsHeader(title: "Windows shown").padding(.top, 4)
            windowsTable
            SettingsHeader(title: "Graph")
            SettingsGroup {
                SwitchRow(title: "Week graph", subtitle: "A small line chart of the current cycle under each week and month row", isOn: model.binding(\.display.showGraph))
            }
        }
    }

    // MARK: Windows table

    private var windowsTable: some View {
        SettingsGroup {
            HStack(spacing: 0) {
                Text("Account").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Self.spans, id: \.label) { Text($0.label).frame(width: 64) }
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 8)
            ForEach(model.resolved.filter { !$0.hidden }, id: \.id) { account in
                let windows = model.fetchedWindows(for: account)
                HStack(spacing: 0) {
                    HStack(spacing: 8) {
                        AccountBadge(account: account, size: 20)
                        Text(account.name).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Self.spans, id: \.label) { entry in
                        cell(account, windows.filter { $0.span == entry.span }).frame(width: 64)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                .overlay(alignment: .top) { Divider() }
            }
        }
    }

    @ViewBuilder private func cell(_ account: ResolvedAccount, _ windows: [QuotaWindow]) -> some View {
        if windows.isEmpty {
            Text("–").foregroundStyle(.tertiary)
        } else {
            Toggle("", isOn: Binding(
                get: { windows.allSatisfy { account.showsInDropdown($0.id) } },
                set: { shown in model.editAccount(account.id) { $0.setDropdown(shown, for: windows) } }
            ))
            .toggleStyle(.checkbox).labelsHidden()
        }
    }
}
