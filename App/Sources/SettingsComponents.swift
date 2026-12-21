import AppKit
import LeftCore
import SwiftUI

/// A rounded panel of rows, like a System Settings group. Rows draw their own top divider; the first one is clipped away.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.top, -1)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    /// An account whose badge leads the row.
    var badge: ResolvedAccount?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let badge { AccountBadge(account: badge, size: 22) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 40)
        .overlay(alignment: .top) { Divider() }
    }
}

struct SettingsHeader: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 6)
    }
}

struct SettingsHelp: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 6)
    }
}

/// A scrolling column of groups for the form-like tabs.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 22).padding(.top, 2).padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SwitchRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden()
        }
    }
}

/// The account's picture on a rounded square in its colour, glyph in white.
struct AccountBadge: View {
    let account: ResolvedAccount
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27).fill(Color(hex: account.colorHex))
            glyph.foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder private var glyph: some View {
        switch account.icon {
        case .providerLogo:
            AccountIconView.providerLogo(account.id.kind).scaledToFit().frame(width: size * 0.58, height: size * 0.58)
        case .sfSymbol(let name):
            Image(systemName: NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? "questionmark.circle" : name)
                .font(.system(size: size * 0.5, weight: .semibold))
        case .emoji(let text):
            Text(text.prefix(2)).font(.system(size: size * 0.52))
        case .letter:
            Text(account.key.prefix(1)).font(.system(size: size * 0.5, weight: .bold))
        }
    }
}

/// A choice shown as a small picture over a label (title styles, dropdown layouts).
struct StyleCard<Thumbnail: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let thumbnail: Thumbnail

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumbnail
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                Text(title).font(.system(size: 11.5))
            }
            .padding(8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
    }
}

struct StyleCards<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 8) { content }
    }
}

/// A percentage field for the colour thresholds.
struct PercentField: View {
    @Binding var value: Double
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 4) {
            TextField("", value: Binding(
                get: { Int(value) },
                set: { value = Double(min(max($0, range.lowerBound), range.upperBound)) }
            ), format: .number)
                .multilineTextAlignment(.trailing).frame(width: 46).textFieldStyle(.roundedBorder)
            Text("%").foregroundStyle(.secondary)
        }
    }
}
