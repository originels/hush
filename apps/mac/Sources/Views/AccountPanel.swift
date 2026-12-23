import SwiftUI

/// What opens beside the sidebar from one's own name: the settings, joining, the sidebar's
/// place, sharing, and locking the vault.
struct AccountPanel: View {
    @EnvironmentObject var store: VaultStore
    let join: () -> Void
    let share: (() -> Void)?
    let close: () -> Void
    private let place = SidebarPlace()

    static let width: CGFloat = 270

    var body: some View {
        let encrypted = store.meta?.encrypted ?? true
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                ProfilePhotoButton(size: 38, corner: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Pseudo.text(store.myHandle).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    HStack(spacing: 4) {
                        LockBadge(encrypted: encrypted).scaleEffect(0.8)
                        Text(verbatim: (store.meta?.name ?? "") + " · " + (encrypted ? tr("Chiffré") : tr("Non chiffré")))
                            .font(.system(size: 11)).foregroundColor(encrypted ? HushTheme.secondary : HushTheme.amber)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(14)
            PanelLine()
            VStack(spacing: 1) {
                if store.account?.keyNoted == false {
                    AccountRow(title: tr("Garde ta clé de récupération"), symbol: "key", tint: HushTheme.amber) { close(); store.showAccount = true }
                } else if store.account?.needsBackup == true, store.account?.saved == false {
                    AccountRow(title: tr("Sauvegarde ton compte"), symbol: "externaldrive", tint: HushTheme.amber) { close(); store.showAccount = true }
                }
                AccountRow(title: tr("Mon compte"), symbol: "person.crop.circle") { close(); store.showAccount = true }
                AccountRow(title: tr("Réglages du coffre"), symbol: "gearshape", keys: "⌘ ,") { close(); store.showSettings = true }
                AccountRow(title: tr("Rejoindre une enquête"), symbol: "person.badge.plus") { close(); join() }
                AccountRow(title: place.side == .left ? tr("Mettre la barre à droite") : tr("Mettre la barre à gauche"),
                           symbol: place.side == .left ? "sidebar.right" : "sidebar.left") {
                    withAnimation(HushMotion.slide) { place.side = place.side == .left ? .right : .left }
                }
                AccountRow(title: tr("Garder la barre dépliée"), symbol: "pin", checked: place.pinned) {
                    withAnimation(HushMotion.slide) { place.pinned.toggle() }
                }
            }
            .padding(6)
            if let share, let title = store.current?.tree.title {
                Button { close(); share() } label: {
                    Text(verbatim: tr("Partager « \(title) »"))
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.onPrimary)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HushTheme.text))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            PanelLine()
            AccountRow(title: tr("Verrouiller"), symbol: "rectangle.portrait.and.arrow.right", keys: "⌃ ⌘ L", danger: true) { close(); store.close() }
                .padding(6)
        }
        .modifier(PanelFrame(close: close))
    }
}

private struct AccountRow: View {
    let title: String
    let symbol: String
    var keys: String?
    var checked = false
    var danger = false
    var tint: Color?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 20)
                    .foregroundColor(tint ?? (danger ? HushTheme.text : HushTheme.secondary))
                Text(verbatim: title).font(.system(size: 13, weight: .medium))
                    .foregroundColor(tint ?? (danger ? HushTheme.red : HushTheme.text))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if checked {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.accent)
                }
                if let keys {
                    Text(verbatim: keys).font(.system(size: 10.5, weight: .medium)).foregroundColor(HushTheme.secondary)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.07)))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}
