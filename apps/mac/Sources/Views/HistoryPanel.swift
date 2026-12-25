import AppKit
import SwiftUI

/// Every version of the investigation, beside the sidebar; in manual mode, also what waits to
/// be taken in, validated or sent.
struct HistoryPanel: View {
    @EnvironmentObject var store: VaultStore
    /// The height there is beside the sidebar.
    let room: CGFloat
    let close: () -> Void
    @State private var tab = Tab.changes
    /// Kept here, so that looking at the versions doesn't lose what was being written.
    @State private var message = ""

    private enum Tab { case changes, versions }

    static let width: CGFloat = 380

    var body: some View {
        let manual = store.manual.flatMap { $0.manual ? $0 : nil }
        VStack(alignment: .leading, spacing: 0) {
            PanelTitle(title: tr("Historique"), detail: tr("\(store.history.count) versions"))
            if manual != nil {
                Picker("", selection: $tab) {
                    Text("Changements").tag(Tab.changes)
                    Text("Versions").tag(Tab.versions)
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 14).padding(.bottom, 12)
            }
            PanelLine()
            PanelScroll(max: room - (manual == nil ? 50 : 86)) {
                if let manual, tab == .changes {
                    ChangesList(status: manual, message: $message)
                } else {
                    VersionList().padding(.horizontal, 14).padding(.top, 14)
                }
            }
            .id(manual != nil && tab == .changes)
        }
        .scrollIndicators(.never)
        .modifier(PanelFrame(width: Self.width, close: close))
    }
}

/// Like `git log`, with what changed.
private struct VersionList: View {
    @EnvironmentObject var store: VaultStore
    @State private var open: String?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(store.history.enumerated()), id: \.element.id) { i, v in
                VersionRow(version: v, isHead: i == 0, tags: tags(for: v), expanded: open == v.id) {
                    withAnimation(HushMotion.snap) { open = open == v.id ? nil : v.id }
                }
            }
        }
    }

    private func tags(for v: VersionInfo) -> [String] {
        (store.current?.tags ?? [:]).filter { $0.value == v.id }.map(\.key).sorted()
    }
}

private struct VersionRow: View {
    @EnvironmentObject var store: VaultStore
    let version: VersionInfo
    let isHead: Bool
    let tags: [String]
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle()
                    .fill(version.kind == .checkpoint ? HushTheme.accent : Color.white.opacity(0.25))
                    .frame(width: version.kind == .checkpoint ? 11 : 7, height: version.kind == .checkpoint ? 11 : 7)
                    .padding(.top, 5)
                Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1)
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if version.kind == .restore { Image(systemName: "arrow.uturn.backward").font(.system(size: 10)).foregroundColor(HushTheme.amber) }
                    Text(version.summary)
                        .font(.system(size: 12.5, weight: version.kind == .checkpoint ? .semibold : .regular))
                        .foregroundColor(HushTheme.text).lineLimit(expanded ? nil : 1)
                    ForEach(tags, id: \.self) { t in
                        Label(t, systemImage: "tag.fill").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.accent)
                    }
                    if let stage = version.stage {
                        Text(verbatim: stage == .draft ? tr("brouillon") : tr("à envoyer"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(stage == .draft ? HushTheme.secondary : HushTheme.accent)
                    }
                    if isHead {
                        Text("actuelle").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.onPrimary)
                            .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(HushTheme.text))
                    }
                    Spacer()
                    Text(version.short.prefix(7)).font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
                }
                HStack(spacing: 6) {
                    VersionAuthor(version: version)
                    Text(verbatim: "· " + version.date.shown(date: .abbreviated, time: .shortened))
                        .font(.system(size: 10.5)).foregroundColor(HushTheme.muted).lineLimit(1).fixedSize()
                    TrustBadge(trust: version.trust)
                }
                if expanded {
                    if !isHead, let d = store.diff(from: version.id) {
                        DiffSummary(diff: d)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { buttons }
                        VStack(alignment: .leading, spacing: 6) { buttons }
                    }
                    .padding(.bottom, 6)
                }
            }
            .padding(.bottom, 14)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    @ViewBuilder private var buttons: some View {
        if !isHead {
            Button("Revenir à cette version") { confirmRestore() }.buttonStyle(HushButtonStyle())
        }
        Button("Poser un jalon…") { askTag() }.buttonStyle(HushButtonStyle())
    }

    private func confirmRestore() {
        let a = NSAlert()
        a.messageText = tr("Revenir à cette version ?")
        a.informativeText = tr("Le projet redevient comme le \(version.date.shown(date: .long, time: .shortened)). Rien n'est effacé : c'est une nouvelle version, et tu peux revenir en arrière.")
        a.addButton(withTitle: tr("Revenir"))
        a.addButton(withTitle: tr("Annuler"))
        if a.runModal() == .alertFirstButtonReturn { store.restore(version.id) }
    }

    private func askTag() {
        let a = NSAlert()
        a.messageText = tr("Poser un jalon")
        a.informativeText = tr("Un nom pour retrouver cet état, par exemple « rapport-client ».")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        a.accessoryView = f
        a.addButton(withTitle: tr("Poser"))
        a.addButton(withTitle: tr("Annuler"))
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { store.tag(name, version: version.id) }
    }
}
