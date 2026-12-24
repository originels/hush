import SwiftUI

/// What opens beside the sidebar from one's own name: the account, and the way back to the home page.
struct AccountPanel: View {
    @EnvironmentObject var store: VaultStore
    let home: () -> Void
    let close: () -> Void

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
                AccountRow(title: tr("Réglages"), symbol: "gearshape") { close(); store.showSettings = true }
            }
            .padding(6)
            PanelLine()
            AccountRow(title: tr("Sortir du projet"), symbol: "rectangle.portrait.and.arrow.forward", tint: HushTheme.red) { close(); home() }
                .help("Revient à la liste de tes projets. Rien n'est supprimé.")
                .padding(6)
        }
        .modifier(PanelFrame(close: close))
    }
}

private struct AccountRow: View {
    let title: String
    let symbol: String
    var tint: Color?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 20)
                    .foregroundColor(tint ?? HushTheme.secondary)
                Text(verbatim: title).font(.system(size: 13, weight: .medium))
                    .foregroundColor(tint ?? HushTheme.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
    }
}
