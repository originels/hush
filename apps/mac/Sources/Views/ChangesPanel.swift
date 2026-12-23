import SwiftUI

/// Manual mode, beside the sidebar: take in, validate, send.
struct ChangesPanel: View {
    @EnvironmentObject var store: VaultStore
    let close: () -> Void
    @State private var message = ""
    @FocusState private var writing: Bool

    static let width: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let m = store.manual, m.manual {
                incoming(m).padding(14)
                PanelLine()
                drafts(m).padding(14)
                PanelLine()
                ready(m).padding(14)
            }
        }
        .modifier(PanelFrame(width: Self.width, close: close))
        // back to automatic: nothing left to show here
        .onChange(of: store.manual?.manual) { _, on in if on != true { close() } }
    }

    // MARK: - Take in

    @ViewBuilder private func incoming(_ m: ManualStatus) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            title(tr("À récupérer"), m.received, "arrow.down")
            if m.incoming.isEmpty {
                hint(tr("Rien de nouveau chez les autres membres."))
                wide(store.syncing ? tr("Recherche…") : tr("Chercher les nouveautés")) { Task { await store.sync(store.currentInvestigation) } }
                    .disabled(store.syncing)
            } else {
                list(140) {
                    ForEach(m.incoming) { i in
                        ForEach(i.versions) { VersionLine(version: $0, author: true) }
                        DiffLines(diff: i.diff)
                        if i.conflicts > 0 {
                            Text("Conflits à trancher ensuite : \(i.conflicts)").font(.system(size: 11)).foregroundColor(HushTheme.amber)
                        }
                    }
                }
                wide(tr("Récupérer les changements"), primary: true) { store.acceptIncoming() }
            }
        }
    }

    // MARK: - Validate

    @ViewBuilder private func drafts(_ m: ManualStatus) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            title(tr("Tes brouillons"), m.pending, "pencil")
            if m.pending == 0 {
                hint(tr("Aucun changement depuis ta dernière validation."))
            } else {
                list(140) {
                    if !m.drafts.isEmpty { DiffLines(diff: m.drafts) }
                    if m.infoChanged { hint(tr("Titre, résumé ou étiquettes modifiés")) }
                    if m.boardChanged { hint(tr("Cartes déplacées ou dessins modifiés")) }
                }
                HushField(placeholder: "Ce que tu as changé", text: $message)
                    .focused($writing)
                    .onSubmit(validate)
                wide(tr("Valider"), primary: !blank, action: validate).disabled(blank)
            }
        }
    }

    private var blank: Bool { message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func validate() {
        guard !blank, store.validate(message) else { return }
        message = ""
        writing = false
    }

    // MARK: - Send

    @ViewBuilder private func ready(_ m: ManualStatus) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            title(tr("À envoyer"), m.toSend.count, "arrow.up")
            if store.sending {
                hint(tr("Envoi…"))
            } else if m.toSend.isEmpty {
                hint(tr("Les autres ont tout ce que tu as validé, ou l'auront dès qu'ils se connectent."))
            } else {
                list(110) { ForEach(m.toSend) { VersionLine(version: $0, author: false) } }
                wide(tr("Envoyer"), primary: true) { Task { await store.publish() } }
            }
        }
    }

    // MARK: - Pieces

    private func title(_ text: String, _ count: Int, _ symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.secondary).frame(width: 14)
            Text(verbatim: text).font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.text)
            Spacer(minLength: 4)
            if count > 0 {
                Text(verbatim: "\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundColor(HushTheme.secondary)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// As tall as what it holds, up to `max`, then it scrolls.
    private func list<C: View>(_ max: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        let rows = VStack(alignment: .leading, spacing: 6) { content() }.frame(maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .frame(maxHeight: max)
    }

    private func wide(_ text: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(verbatim: text).frame(maxWidth: .infinity) }
            .buttonStyle(HushButtonStyle(primary: primary))
    }
}

/// A version in one line: who, and their message.
private struct VersionLine: View {
    let version: VersionInfo
    let author: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if author { Pseudo.text(version.signedBy).font(.system(size: 11.5, weight: .semibold)).foregroundColor(HushTheme.text) }
            Text(verbatim: version.summary).font(.system(size: 11.5)).foregroundColor(HushTheme.body).lineLimit(2)
            Spacer(minLength: 4)
            Text(verbatim: version.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 10.5)).monospacedDigit().foregroundColor(HushTheme.muted)
        }
        .help(version.signedBy)
    }
}

/// How the open investigation is synced: by itself, or by hand.
struct ManualSwitch: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let manual = store.manual?.manual ?? false
        VStack(alignment: .leading, spacing: 9) {
            Text("Synchroniser cette enquête").font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.text)
            Picker("", selection: Binding(get: { manual }, set: change)) {
                Text("Automatique").tag(false)
                Text("Manuel").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            Text(verbatim: manual
                 ? tr("Tu valides, tu envoies et tu récupères depuis « Changements ». Tes brouillons restent chez toi.")
                 : tr("Tes changements partent et arrivent tout seuls."))
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func change(_ on: Bool) {
        guard let m = store.manual, on != m.manual else { return }
        // what was kept here is about to leave: say so first
        if !on, m.pending > 0 || !m.toSend.isEmpty {
            let a = NSAlert()
            a.messageText = tr("Repasser en automatique ?")
            a.informativeText = tr("Tes brouillons et ce que tu n'as pas encore envoyé partiront chez les autres membres.")
            a.addButton(withTitle: tr("Repasser en automatique"))
            a.addButton(withTitle: tr("Annuler"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        store.setManual(on)
    }
}
