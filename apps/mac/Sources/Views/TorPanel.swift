import SwiftUI

/// What is open beside the sidebar.
enum SidebarPanel {
    case account, tor, changes
}

/// The frame of both panels.
struct PanelFrame: ViewModifier {
    var width = AccountPanel.width
    let close: () -> Void
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .frame(width: width)
            .floating(shape)
            .contentShape(shape)
            .shadow(color: .black.opacity(0.5), radius: 18, y: 6)
            // Escape closes it
            .background {
                Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
    }
}

struct PanelLine: View {
    var body: some View { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
}

/// Where sync stands, the button that turns Tor off or on, and the path it takes.
struct TorPanel: View {
    @EnvironmentObject var store: VaultStore
    @ObservedObject private var network = NetworkWatch.shared
    let close: () -> Void

    var body: some View {
        let phase = store.syncPhase
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    OnionMark(size: 18, color: SyncLabel.tint(phase))
                    Text(verbatim: SyncLabel.title(phase)).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    Spacer(minLength: 4)
                    if let note = SyncLabel.note(store) {
                        Text(verbatim: note).font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundColor(HushTheme.secondary)
                            .help("Le temps d'un aller-retour à travers trois relais Tor")
                    }
                }
                SyncTrack(phase: phase, tint: SyncLabel.tint(phase))
                Text(verbatim: SyncLabel.detail(phase)).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TorSwitch()
            }
            .padding(14)
            if store.currentInvestigation != nil {
                PanelLine()
                ManualSwitch().padding(14)
            }
            PanelLine()
            VStack(alignment: .leading, spacing: 10) {
                Text("Le chemin par Tor").font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.text)
                TorRoutes(limit: 210)
            }
            .padding(14)
        }
        .modifier(PanelFrame(close: close))
        .animation(.easeOut(duration: 0.2), value: phase)
    }
}
