import SwiftUI

/// Small caps section label (Nook's HubLabel).
struct HushLabel: View {
    let text: Text
    init(_ key: LocalizedStringKey) { text = Text(key) }
    /// A label already in the app's language, such as a field name.
    init(verbatim s: String) { text = Text(verbatim: s) }

    var body: some View {
        text
            .textCase(.uppercase)
            .font(.system(size: 10.5, weight: .bold))
            .tracking(1.1)
            .foregroundColor(HushTheme.muted)
    }
}

/// A row of the sidebar: 28 pt, rounded 7, white selection (Nook's HubSidebarItem).
struct SidebarItem: View {
    let title: String
    var symbol: String? = nil
    var dot: Color? = nil
    var badge: String? = nil
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let dot {
                    Circle().fill(dot).frame(width: 6, height: 6).frame(width: 18)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 12.5, weight: .medium)).frame(width: 18)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(HushTheme.secondary)
                }
            }
            .foregroundColor(selected ? HushTheme.text : HushTheme.sidebarIdle)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.white.opacity(0.095) : (hover ? Color.white.opacity(0.045) : .clear)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(selected ? Color.white.opacity(0.14) : .clear, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Crisp white (primary) or subtle dark (secondary) button.
struct HushButtonStyle: ButtonStyle {
    var primary = false
    var danger = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: primary ? .semibold : .medium))
            .foregroundColor(primary ? HushTheme.onPrimary : (danger ? HushTheme.red : HushTheme.text))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(primary ? HushTheme.text : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(primary ? Color.clear : Color.white.opacity(0.10), lineWidth: 0.75))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

struct HushCard<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
    }
}

/// A text field in the Hub style.
struct HushField: View {
    let placeholder: LocalizedStringKey
    @Binding var text: String
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 12.5))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }
}

/// The title band of a page, with the cat behind it at 32 % (Nook's HubHero, Mochis → cat).
struct HushHero<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.3)
                    .foregroundColor(HushTheme.text)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(HushTheme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(height: 68)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }
}

extension HushHero where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}

/// Pill tabs, the active one in white (Nook's HubSegmentedTabs).
struct PillTabs<Tab: Hashable>: View {
    let tabs: [(Tab, LocalizedStringKey, String)]
    @Binding var selection: Tab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs.map { PillTab(tab: $0.0, label: $0.1, symbol: $0.2) }, id: \.tab) { t in
                let (tab, label, symbol) = (t.tab, t.label, t.symbol)
                let active = selection == tab
                Button {
                    withAnimation(HushMotion.snap) { selection = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                        Text(label).font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    }
                    .foregroundColor(active ? HushTheme.onPrimary : HushTheme.body)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? HushTheme.text : Color.white.opacity(0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(active ? Color.clear : Color.white.opacity(0.08), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct PillTab<Tab: Hashable> {
    let tab: Tab
    let label: LocalizedStringKey
    let symbol: String
}

/// The lock of the open file: blue when encrypted, amber and open when not.
struct LockBadge: View {
    let encrypted: Bool
    var body: some View {
        Image(systemName: encrypted ? "lock.fill" : "lock.open.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(encrypted ? HushTheme.accent : HushTheme.amber)
    }
}

/// An empty state: an invitation, not an apology.
struct EmptyState: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var symbol: String = "tray"

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundColor(HushTheme.secondary)
                .frame(height: 40)
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
            Text(detail)
                .font(.system(size: 12))
                .foregroundColor(HushTheme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

