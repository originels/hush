import SwiftUI

// The members of one investigation, beside the sidebar: who is in and with which role, the invitation links,
// the waiting room, alerts, the rules (two admins, successor) and the history of decisions.
// Every change is a decision signed with this vault's key for the investigation.

struct MembersPanel: View {
    @EnvironmentObject var store: VaultStore
    /// The height there is beside the sidebar.
    let room: CGFloat
    let close: () -> Void
    @State private var newLink = false
    @State private var confirm: Confirm?
    @State private var allDecisions = false
    @State private var oldLinks = false

    static let width: CGFloat = 500

    var body: some View {
        let d = store.membersData
        VStack(alignment: .leading, spacing: 0) {
            PanelTitle(title: tr("Membres"), detail: subtitle(d)) { trailing(d) }
            PanelLine()
            PanelScroll(max: room - 50) {
                if let d {
                    VStack(alignment: .leading, spacing: 18) {
                        banners(d)
                        if !d.requests.isEmpty { waitingRoom(d) }
                        membersSection(d)
                        linksSection(d)
                        rulesSection(d)
                        decisionsSection(d)
                    }
                    .padding(14)
                } else {
                    EmptyState(title: "Aucun projet ouvert", detail: "Ouvre un projet pour voir ses membres.", symbol: "person.2")
                        .frame(height: 220)
                }
            }
        }
        .modifier(PanelFrame(width: Self.width, close: close))
        .sheet(isPresented: $newLink) { LinkSheet().environmentObject(store) }
        .confirmationDialog(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible, presenting: confirm) { c in
            Button(c.button, role: .destructive) { c.action() }
            Button("Annuler", role: .cancel) {}
        } message: { c in
            Text(c.message)
        }
    }

    // MARK: - Header

    private func subtitle(_ d: MembersPageData?) -> String {
        guard let d else { return tr("Qui travaille sur ce projet") }
        let n = d.view.members.filter { $0.status == "in" }.count
        let you = d.view.myRole.map { tr(" · tu es \($0.label.lowercased())") } ?? ""
        return tr("\(n) membres") + you
    }

    @ViewBuilder
    private func trailing(_ d: MembersPageData?) -> some View {
        HStack(spacing: 6) {
            Button {
                Task { await store.sync(store.shownInvestigation) }
            } label: {
                if store.syncing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
            .accessibilityLabel(store.syncing ? tr("Synchronisation…") : tr("Synchroniser"))
            .buttonStyle(HushButtonStyle())
            .disabled(store.syncing || store.tor?.enabled != true)
            .help(store.tor?.enabled == true ? "Récupère les changements des membres joignables par Tor, et leur donne les tiens" : "Active la synchronisation par Tor dans les réglages du coffre")
            if let d, canInvite(d) {
                Button { newLink = true } label: { Label("Inviter…", systemImage: "person.badge.plus") }
                    .buttonStyle(HushButtonStyle(primary: true))
                    .help("Crée un lien d'invitation pour ce projet")
            }
        }
    }

    // MARK: - Who may do what (the same rules as the core, which checks again)

    private func mine(_ d: MembersPageData) -> Role? { d.view.myRole }
    private func isOwner(_ d: MembersPageData) -> Bool { mine(d) == .owner }
    private func isAdmin(_ d: MembersPageData) -> Bool { (mine(d) ?? .reader) >= .admin }
    private func canInvite(_ d: MembersPageData) -> Bool { isAdmin(d) || d.view.open }

    /// The roles I may give this member.
    private func roles(for m: MemberInfo, _ d: MembersPageData) -> [Role] {
        guard let t = m.role, !m.me, t != .owner else { return [] }
        if isOwner(d) { return [.reader, .writer, .admin].filter { $0 != t } }
        if isAdmin(d), t < .admin { return [.reader, .writer].filter { $0 != t } }
        return []
    }

    private func canExclude(_ m: MemberInfo, _ d: MembersPageData) -> Bool {
        guard let t = m.role, !m.me, t != .owner else { return false }
        return isOwner(d) || (isAdmin(d) && t < .admin)
    }

    // MARK: - Banners: old investigation, claim, pending exclusions, alerts

    @ViewBuilder
    private func banners(_ d: MembersPageData) -> some View {
        if d.view.open {
            note(symbol: "info.circle", color: HushTheme.secondary,
                 text: "Projet d'avant les signatures : les rôles ne sont pas encore vérifiés. Ils le seront dès qu'un membre écrit avec cette version de Hush.")
        }
        if let c = d.view.claim {
            let who = d.view.name(c.key)
            let when = c.effective.formatted(date: .long, time: .omitted)
            if isOwner(d) {
                banner(color: HushTheme.amber, symbol: "exclamationmark.triangle.fill",
                       title: "\(who) réclame le projet",
                       text: "Elle passera à \(who) le \(when) si tu ne dis rien d'ici là.") {
                    Button("Je suis toujours là") { store.stillHere() }
                        .buttonStyle(HushButtonStyle(primary: true))
                }
            } else {
                note(symbol: "hourglass", color: HushTheme.amber,
                     text: "\(who) a réclamé le projet : il lui reviendra le \(when) si le propriétaire ne répond pas.")
            }
        }
        ForEach(d.view.pending) { p in
            let mineToApprove = isAdmin(d) && p.byKey != d.view.myKey
            banner(color: HushTheme.amber, symbol: "person.2.slash",
                   title: "\(Pseudo.tagged(p.by, p.byKey)) veut exclure \(Pseudo.tagged(p.name, p.key))",
                   text: "Il faut l'accord d'un second admin ou du propriétaire.") {
                if mineToApprove {
                    Button("Accepter l'exclusion") { store.approve(p.decision) }
                        .buttonStyle(HushButtonStyle(danger: true))
                }
            }
        }
        if !d.alerts.isEmpty {
            HushCard(padding: 14) {
                HStack {
                    Label("Alertes", systemImage: "bell.badge.fill")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.red)
                    Spacer()
                    Button("Effacer") { store.clearAlerts() }.buttonStyle(HushButtonStyle())
                }
                ForEach(d.alerts) { a in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(a.at.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(HushTheme.muted)
                        Text(a.message).font(.system(size: 12)).foregroundColor(HushTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func note(symbol: String, color: Color, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundColor(color).font(.system(size: 12))
            Text(text).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func banner<A: View>(color: Color, symbol: String, title: LocalizedStringKey, text: LocalizedStringKey, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundColor(color)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                Text(text).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                action()
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(color.opacity(0.35), lineWidth: 0.75))
    }

    // MARK: - Waiting room

    private func waitingRoom(_ d: MembersPageData) -> some View {
        section("Salle d'attente", count: d.requests.count) {
            ForEach(d.requests) { r in
                row {
                    avatar(r.name, color: HushTheme.amber)
                    VStack(alignment: .leading, spacing: 3) {
                        Pseudo.text(r.handle)
                            .font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                        Text("par « \(linkName(r.link, d)) » · \(r.at.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                    }
                    Spacer()
                    if isAdmin(d) {
                        Button("Refuser") { store.refuse(r) }.buttonStyle(HushButtonStyle())
                        Button("Laisser entrer") { store.accept(r) }.buttonStyle(HushButtonStyle(primary: true))
                    }
                }
            }
            hint("Avant de laisser entrer quelqu'un, comparez de vive voix ses 4 caractères. Il reçoit le projet à son prochain essai.")
        }
    }

    private func linkName(_ id: String, _ d: MembersPageData) -> String {
        d.links.first { $0.id == id }?.name ?? tr("lien")
    }

    // MARK: - Members

    private func membersSection(_ d: MembersPageData) -> some View {
        let inside = d.view.members.filter { $0.status == "in" }
        let gone = d.view.members.filter { $0.status != "in" }
        return section("Dans le projet", count: inside.count) {
            ForEach(inside) { m in memberRow(m, d) }
            if !gone.isEmpty {
                HushLabel("Ne font plus partie du projet").padding(.top, 8)
                ForEach(gone) { m in memberRow(m, d).opacity(0.55) }
            }
            hint("Chaque membre a une clé à lui dans ce projet, différente de celles de ses autres projets. Pour être sûr de qui est qui, comparez les 4 caractères de vive voix.")
        }
    }

    private func onion(_ key: String) -> String? {
        store.current?.tree.members.first { $0.key == key }?.onion
    }

    private func memberRow(_ m: MemberInfo, _ d: MembersPageData) -> some View {
        row {
            if m.me, store.photo != nil {
                ProfilePhoto(size: 34)
            } else if !m.me, m.photo != nil {
                MemberPhoto(member: m, size: 34)
            } else {
                avatar(m.name, color: m.me ? HushTheme.accent : HushTheme.amber)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Pseudo.text(m.handle)
                        .font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    if m.me {
                        Text("toi").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.onPrimary)
                            .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(HushTheme.text))
                    }
                    if let o = onion(m.key) {
                        Label("Tor", systemImage: "network")
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.accent)
                            .help("Joignable par Tor : \(o)")
                    }
                    if d.view.successor?.key == m.key {
                        Label("successeur", systemImage: "arrow.turn.down.right")
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.secondary)
                    }
                }
                Text(Fingerprint.long(m.key))
                    .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.secondary)
                    // never cut: it is there to be compared
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .textSelection(.enabled)
            }
            Spacer()
            rolePill(m)
            memberMenu(m, d)
        }
    }

    private func rolePill(_ m: MemberInfo) -> some View {
        let (text, color): (String, Color) = switch (m.role, m.status) {
        case (.owner?, _): (Role.owner.label, HushTheme.accent)
        case (.admin?, _): (Role.admin.label, HushTheme.green)
        case (.writer?, _): (Role.writer.label, HushTheme.text)
        case (.reader?, _): (Role.reader.label, HushTheme.secondary)
        case (nil, "excluded"): (tr("Exclu"), HushTheme.red)
        default: (tr("Parti"), HushTheme.muted)
        }
        return Text(text)
            .font(.system(size: 11, weight: .semibold)).foregroundColor(color)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(color.opacity(0.12)))
            .help(m.role?.detail ?? "")
    }

    @ViewBuilder
    private func memberMenu(_ m: MemberInfo, _ d: MembersPageData) -> some View {
        let roles = roles(for: m, d)
        let exclude = canExclude(m, d)
        let owner = isOwner(d) && !m.me && m.status == "in"
        if !roles.isEmpty || exclude || owner {
            Menu {
                if !roles.isEmpty {
                    Section("Rôle") {
                        ForEach(roles, id: \.self) { r in
                            Button("Passer \(r.label.lowercased())") { store.setRole(m.key, r) }
                        }
                    }
                }
                if owner {
                    Section("Propriété") {
                        if d.view.successor?.key == m.key {
                            Button("Ne plus être successeur") { store.setSuccessor(nil, days: 90) }
                        } else {
                            Menu("Désigner comme successeur") {
                                ForEach([30, 90, 180, 365], id: \.self) { n in
                                    Button("après \(n) jours sans nouvelles de toi") { store.setSuccessor(m.key, days: n) }
                                }
                            }
                        }
                        Button("Transmettre le projet…") {
                            confirm = Confirm(title: tr("Transmettre le projet à \(m.handle) ?"),
                                              message: tr("\(m.handle) devient propriétaire. Tu restes admin ; seul le nouveau propriétaire pourra te rendre le projet."),
                                              button: tr("Transmettre")) { store.transfer(m.key) }
                        }
                    }
                }
                if exclude {
                    Divider()
                    Button("Exclure \(m.handle)…", role: .destructive) {
                        confirm = Confirm(title: tr("Exclure \(m.handle) ?"),
                                          message: d.view.twoAdmins && !isOwner(d) && (m.role ?? .reader) >= .writer
                                              ? tr("Un second admin devra l'accepter. \(m.handle) garde ce qu'il a déjà reçu, mais ne recevra plus rien et ce qu'il écrira sera refusé.")
                                              : tr("\(m.handle) garde ce qu'il a déjà reçu, mais ne recevra plus rien et ce qu'il écrira sera refusé."),
                                          button: tr("Exclure")) { store.exclude(m.key) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundColor(HushTheme.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        } else {
            Color.clear.frame(width: 18, height: 1)
        }
    }

    // MARK: - Invitation links

    private func linksSection(_ d: MembersPageData) -> some View {
        let live = d.links.filter { $0.valid || ($0.locked && !$0.revoked) }
        let old = d.links.filter { !($0.valid || ($0.locked && !$0.revoked)) }
        return section("Liens d'invitation", count: live.count, trailing: {
            if canInvite(d) {
                Button { newLink = true } label: { Label("Nouveau lien…", systemImage: "link.badge.plus") }
                    .buttonStyle(HushButtonStyle())
            }
        }) {
            if live.isEmpty {
                Text(canInvite(d) ? "Aucun lien en cours. Un lien laisse entrer une ou plusieurs personnes, avec le rôle que tu choisis."
                                  : "Seuls les admins peuvent inviter dans ce projet.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            }
            ForEach(live) { l in linkRow(l, d) }
            if !old.isEmpty {
                Button {
                    withAnimation(HushMotion.snap) { oldLinks.toggle() }
                } label: {
                    Label("\(old.count) liens terminés", systemImage: oldLinks ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.secondary)
                }
                .buttonStyle(.plain)
                if oldLinks {
                    ForEach(old) { l in linkRow(l, d).opacity(0.55) }
                }
            }
        }
    }

    private func linkRow(_ l: LinkInfo, _ d: MembersPageData) -> some View {
        row {
            Image(systemName: l.locked ? "lock.fill" : "link")
                .font(.system(size: 14)).foregroundColor(l.locked ? HushTheme.red : HushTheme.accent)
                .frame(width: 34, height: 34)
                .background(Circle().fill((l.locked ? HushTheme.red : HushTheme.accent).opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(l.name).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                Text("\(l.role.label) · \(l.uses)/\(l.maxUses) utilisés · \(linkState(l))")
                    .font(.system(size: 11)).foregroundColor(l.locked ? HushTheme.red : HushTheme.muted)
                if l.hasPassword || l.waitingRoom {
                    HStack(spacing: 8) {
                        if l.hasPassword { tag("mot de passe", "key.fill") }
                        if l.waitingRoom { tag("salle d'attente", "person.crop.circle.badge.clock") }
                    }
                    .lineLimit(1)
                }
            }
            Spacer()
            if isAdmin(d) || d.view.open {
                if l.locked && !l.revoked {
                    Button("Débloquer") { store.unlockLink(l.id) }.buttonStyle(HushButtonStyle())
                        .help("Trop de mots de passe faux : le lien s'est bloqué. Débloque-le si c'était bien la bonne personne.")
                }
                if l.valid, let code = l.code {
                    CopyButton(text: code)
                }
                if !l.revoked && (l.valid || l.locked) {
                    Button("Révoquer") {
                        confirm = Confirm(title: tr("Révoquer « \(l.name) » ?"), message: tr("Personne ne pourra plus entrer par ce lien. Ceux qui sont déjà entrés restent membres."), button: tr("Révoquer")) {
                            store.revokeLink(l.id)
                        }
                    }
                    .buttonStyle(HushButtonStyle(danger: true))
                }
            }
        }
    }

    private func linkState(_ l: LinkInfo) -> String {
        if l.revoked { return tr("révoqué") }
        if l.locked { return tr("bloqué après trop de mots de passe faux") }
        if l.uses >= l.maxUses { return tr("plus de place") }
        if l.expires < Date() { return tr("expiré le \(l.expires.formatted(date: .abbreviated, time: .omitted))") }
        return tr("jusqu'au \(l.expires.formatted(date: .abbreviated, time: .omitted))")
    }

    private func tag(_ text: LocalizedStringKey, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.secondary)
    }

    // MARK: - Rules

    private func rulesSection(_ d: MembersPageData) -> some View {
        section("Règles et identité") {
            HushCard(padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Deux admins pour exclure").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                        Text("Un admin seul ne peut plus exclure un rédacteur : un second admin, ou le propriétaire, doit être d'accord.")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { d.view.twoAdmins }, set: { store.setTwoAdmins($0) }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        .disabled(!isOwner(d))
                        .help(isOwner(d) ? "" : "Seul le propriétaire change cette règle")
                }
            }
            successorCard(d)
            PersonaCard(me: d.me)
            if let r = mine(d), r != .owner, !d.view.open {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Quitter le projet").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                        Text("Ta copie reste sur ce Mac, en lecture. Elle ne sera plus synchronisée.")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    }
                    Spacer()
                    Button("Quitter…") {
                        confirm = Confirm(title: tr("Quitter le projet ?"), message: tr("Tu ne recevras plus rien et ne pourras plus écrire. Pour revenir, il faudra une nouvelle invitation."), button: tr("Quitter")) {
                            store.leave()
                        }
                    }
                    .buttonStyle(HushButtonStyle(danger: true))
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func successorCard(_ d: MembersPageData) -> some View {
        HushCard(padding: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Successeur").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                    if let s = d.view.successor {
                        Text("\(Pseudo.tagged(s.name, s.key)) pourra réclamer le projet après \(s.days) jours sans nouvelles du propriétaire. Le propriétaire a encore 7 jours pour répondre.")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(isOwner(d) ? "Personne. Si tu disparais, le projet reste sans propriétaire : désigne un successeur depuis le menu d'un membre."
                                        : "Aucun successeur désigné.")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let last = d.view.lastOwner {
                        Text("Dernière nouvelle du propriétaire : \(last.formatted(date: .abbreviated, time: .omitted))")
                            .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                    }
                }
                Spacer()
                if isOwner(d), d.view.successor != nil {
                    Button("Retirer") { store.setSuccessor(nil, days: 90) }.buttonStyle(HushButtonStyle())
                }
                if let s = d.view.successor, s.key == d.view.myKey, d.view.claim == nil {
                    Button("Réclamer le projet…") {
                        confirm = Confirm(title: tr("Réclamer le projet ?"), message: tr("Si le propriétaire ne donne pas de nouvelles dans les 7 jours, le projet sera à toi. S'il répond, rien ne change."), button: tr("Réclamer")) {
                            store.claimInvestigation()
                        }
                    }
                    .buttonStyle(HushButtonStyle())
                }
            }
        }
    }

    // MARK: - Decisions

    private func decisionsSection(_ d: MembersPageData) -> some View {
        let shown = allDecisions ? d.decisions : Array(d.decisions.prefix(6))
        return section("Historique des décisions", count: d.decisions.count) {
            VStack(spacing: 0) {
                ForEach(shown) { x in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(Text(verbatim: Pseudo.tagged(x.signerName, x.signer)).fontWeight(.semibold)) \(sentence(x.act, d))")
                            .font(.system(size: 12.5)).foregroundColor(x.state == "rejected" ? HushTheme.muted : HushTheme.text)
                            .strikethrough(x.state == "rejected")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        stateBadge(x.state)
                        Text(x.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                            .font(.system(size: 10.5)).monospacedDigit().foregroundColor(HushTheme.muted)
                            .lineLimit(1).fixedSize()
                            .help(x.date.formatted(date: .long, time: .shortened))
                    }
                    .padding(.vertical, 7)
                    .help("Décision \(String(x.id.prefix(12))), signée par \(Fingerprint.short(x.signer))")
                    if x.id != shown.last?.id { Divider().overlay(HushTheme.line) }
                }
            }
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
            if d.decisions.count > 6 {
                Button(allDecisions ? "Moins" : "Tout voir (\(d.decisions.count))") {
                    withAnimation(HushMotion.snap) { allDecisions.toggle() }
                }
                .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.accent)
            }
            hint("Chaque décision est signée et part avec le projet : tous les membres rejouent les mêmes règles et arrivent aux mêmes rôles. Une décision prise sans en avoir le droit est refusée partout.")
        }
    }

    private func sentence(_ a: ActInfo, _ d: MembersPageData) -> String {
        let who = { (k: String?) in k.map { d.view.name($0) } ?? "?" }
        switch a.op {
        case "genesis": return tr("crée le projet")
        case "admit": return tr("fait entrer \(a.key.map { k in a.name.map { Pseudo.tagged($0, k) } ?? d.view.name(k) } ?? "?") comme \(a.role?.label.lowercased() ?? tr("membre"))")
        case "set_role": return tr("fait passer \(who(a.key)) \(a.role?.label.lowercased() ?? "")")
        case "exclude": return tr("exclut \(who(a.key))")
        case "approve": return tr("accepte une exclusion")
        case "leave": return tr("quitte le projet")
        case "transfer": return tr("transmet le projet à \(who(a.key))")
        case "policy": return a.twoAdmins == true ? tr("exige deux admins pour exclure") : tr("n'exige plus deux admins pour exclure")
        case "successor": return a.key == nil ? tr("retire le successeur") : tr("désigne \(who(a.key)) comme successeur (\(a.days ?? 0) jours)")
        case "alive": return tr("est toujours là")
        case "claim": return tr("réclame le projet")
        case "rekey": return tr("passe à une clé propre à ce projet")
        default: return a.op
        }
    }

    @ViewBuilder
    private func stateBadge(_ s: String) -> some View {
        switch s {
        case "pending": Text("attend un second admin").font(.system(size: 10.5, weight: .semibold)).foregroundColor(HushTheme.amber)
        case "waiting": Text("attend une décision précédente").font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
        case "rejected": Text("refusée").font(.system(size: 10.5, weight: .semibold)).foregroundColor(HushTheme.red)
                .help("Son auteur n'avait pas le droit de la prendre")
        default: EmptyView()
        }
    }

    // MARK: - Pieces

    private func section<C: View, T: View>(_ title: LocalizedStringKey, count: Int? = nil, @ViewBuilder trailing: () -> T, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HushLabel(title)
                if let count, count > 0 {
                    Text("\(count)").font(.system(size: 10.5, weight: .semibold)).foregroundColor(HushTheme.muted)
                }
                Spacer()
                trailing()
            }
            content()
        }
    }

    private func section<C: View>(_ title: LocalizedStringKey, count: Int? = nil, @ViewBuilder content: () -> C) -> some View {
        section(title, count: count, trailing: { EmptyView() }, content: content)
    }

    private func row<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) { content() }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }

    private func avatar(_ name: String, color: Color) -> some View {
        ZStack {
            Circle().fill(color.opacity(0.16))
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: 14, weight: .bold)).foregroundColor(color)
        }
        .frame(width: 34, height: 34)
    }

    private func hint(_ s: LocalizedStringKey) -> some View {
        Text(s).font(.system(size: 11)).foregroundColor(HushTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A destructive action, asked once more.
private struct Confirm {
    let title: String
    let message: String
    let button: String
    let action: () -> Void
}

/// Copies a link's code, and says so for a moment.
private struct CopyButton: View {
    @EnvironmentObject var store: VaultStore
    let text: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copié" : "Copier") {
            store.copy(text)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        }
        .buttonStyle(HushButtonStyle())
        .help("Copie le lien d'invitation, à envoyer par un canal sûr")
    }
}

/// Your face in this investigation: its own key and a name for here only.
private struct PersonaCard: View {
    @EnvironmentObject var store: VaultStore
    let me: IdentityInfo?
    @State private var name = ""

    var body: some View {
        HushCard(padding: 14) {
            Text("Toi dans ce projet").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
            if let me {
                Pseudo.text(me.handle).textSelection(.enabled)
                    .font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
                Text(me.fingerprintLong)
                    .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.secondary)
                    .textSelection(.enabled)
                HStack {
                    HushField(placeholder: "Pseudo dans ce projet (sinon celui du coffre)", text: $name)
                        .onSubmit(save)
                    Text(verbatim: "#" + me.fingerprint)
                        .font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundColor(HushTheme.muted)
                    Button("Changer", action: save)
                        .buttonStyle(HushButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespaces) == me.name)
                }
            }
            Text("Cette clé et l'adresse Tor du projet ne servent qu'ici : les membres de tes autres projets ne peuvent pas savoir que c'est toi.")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { name = me?.name ?? "" }
        .onChange(of: me?.name) { _, n in name = n ?? "" }
    }

    private func save() {
        store.setPersonaName(name)
    }
}

/// A new invitation link: who it lets in, how many, how long, with a password or a waiting room.
struct LinkSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = tr("Invitation")
    @State private var role: Role = .writer
    @State private var uses = 1
    @State private var days = 7
    @State private var usePassword = false
    @State private var password = ""
    @State private var waitingRoom = false
    @State private var working = false
    @State private var made: LinkInfo?
    @State private var copied = false

    private var roles: [Role] {
        store.membersData?.view.myRole == .owner ? [.reader, .writer, .admin] : [.reader, .writer]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(made == nil ? "Nouveau lien d'invitation" : "Lien prêt")
                .font(.system(size: 17, weight: .semibold)).foregroundColor(HushTheme.text)
            if let l = made {
                ready(l)
            } else {
                form
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(HushTheme.window)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Nom du lien (pour toi)") { HushField(placeholder: "Invitation", text: $name) }
            field("Rôle donné") {
                Picker("", selection: $role) {
                    ForEach(roles, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(role.detail).font(.system(size: 11)).foregroundColor(HushTheme.muted)
            }
            HStack(spacing: 16) {
                Stepper(value: $uses, in: 1...50) {
                    Text("\(uses) personnes").font(.system(size: 12.5)).foregroundColor(HushTheme.text)
                }
                Stepper(value: $days, in: 1...90) {
                    Text("\(days) jours").font(.system(size: 12.5)).foregroundColor(HushTheme.text)
                }
            }
            option("Salle d'attente", "Chaque personne attend que tu la laisses entrer.", $waitingRoom)
            option("Mot de passe", "À donner par un autre canal que le lien. 5 essais faux bloquent le lien.", $usePassword)
            if usePassword {
                HushField(placeholder: "Mot de passe du lien", text: $password, secure: true)
            }
            if store.tor?.enabled != true {
                Text("La synchronisation par Tor sera activée : le lien ne marche que pendant que Hush est ouvert.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.amber)
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
                Button {
                    create()
                } label: {
                    if working { ProgressView().controlSize(.small) } else { Text("Créer le lien") }
                }
                .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(working || (usePassword && password.count < 4))
            }
        }
    }

    private func ready(_ l: LinkInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l.code ?? "")
                .font(.system(size: 12, design: .monospaced)).foregroundColor(HushTheme.text)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
            Text(verbatim: [tr("\(l.role.label) · \(l.maxUses) personnes · jusqu'au \(l.expires.formatted(date: .long, time: .omitted))"),
                            l.hasPassword ? tr("mot de passe") : nil,
                            l.waitingRoom ? tr("salle d'attente") : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
            Text(l.hasPassword
                 ? "Envoie-le par un canal sûr (Signal, en main propre), et le mot de passe par un autre. Il ne marche que pendant que Hush est ouvert ici. Tu peux le révoquer à tout moment depuis « Membres »."
                 : "Envoie-le par un canal sûr (Signal, en main propre). Il ne marche que pendant que Hush est ouvert ici. Tu peux le révoquer à tout moment depuis « Membres ».")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
                Button(copied ? "Copié" : "Copier le lien") {
                    store.copy(l.code ?? "")
                    copied = true
                }
                .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func option(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ on: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5)).foregroundColor(HushTheme.text)
                Text(detail).font(.system(size: 11)).foregroundColor(HushTheme.muted)
            }
            Spacer()
            Toggle("", isOn: on).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }

    private func field<C: View>(_ label: LocalizedStringKey, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.secondary)
            c()
        }
    }

    private func create() {
        working = true
        Task {
            let n = name.trimmingCharacters(in: .whitespaces)
            made = await store.createLink(name: n.isEmpty ? tr("Invitation") : n, role: role, uses: uses, days: days,
                                          password: usePassword ? password : nil, waitingRoom: waitingRoom)
            working = false
        }
    }
}
