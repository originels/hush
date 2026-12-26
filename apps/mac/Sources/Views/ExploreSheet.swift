import SwiftUI

/// The window of searches: connect a service, make one's own searches, start one, then choose what is added.
/// Nothing leaves before « Faire un essai » or « Lancer la recherche », and nothing is added before « Ajouter ».
struct ExploreSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    private enum Screen: Equatable { case loading, none, service, edit, manage, search, waiting(String), trouble(String, String), nothing, results }
    private enum Tab { case ask, answer, cards }

    /// A result, and what someone decided of it.
    private struct Choice: Identifiable {
        let id: Int
        let found: ExploreFound
        var on: Bool
        var merge: Bool
        var isDated = false
    }

    @State private var from: UUID?
    @State private var screen = Screen.loading
    @State private var book = ExploreBook(services: [], plain: false)
    /// What to correct, under the page.
    @State private var warning: String?

    // the service, then the search being written
    @State private var service = ExploreService()
    @State private var draft = ExploreSearch()
    @State private var tab = Tab.ask
    @State private var tried: ExploreTry?
    @State private var tryValues: [String: String] = [:]

    // the search chosen, its boxes and what came back
    @State private var picked = ""
    @State private var values: [String: String] = [:]
    @State private var choices: [Choice] = []
    /// The images someone asked to see. None: not asked.
    @State private var pictures: [String: NSImage]?
    /// Changes when a wait is given up: what comes back later is forgotten.
    @State private var turn = 0
    /// Where « Retour » leads from a trouble, and whether the service is what to change.
    @State private var back = Screen.search

    init(from: UUID?) { _from = State(initialValue: from) }

    private static let looks = ["globe", "envelope", "person", "building.2", "network", "mappin.and.ellipse", "photo", "tag", "flag", "scope"]
    private static let details = ["E-mail", "Nom complet", "Pseudo", "Téléphone", "Adresse", "Ville", "Pays", "Adresse IP", "Date"]

    private var source: Item? { store.item(from) }
    private var all: [(service: ExploreService, search: ExploreSearch)] {
        let l = book.services.flatMap { s in s.searches.filter { !$0.hidden }.map { (service: s, search: $0) } }
        // from a card, the searches made for its type come first
        guard let t = source?.entityType else { return l }
        return l.filter { $0.search.on.contains(t) } + l.filter { !$0.search.on.contains(t) }
    }
    private var now: (service: ExploreService, search: ExploreSearch)? { all.first { $0.search.id == picked } ?? all.first }

    var body: some View {
        Group {
            switch screen {
            case .loading: frame(tr("Exploration")) { waitingDots("") }
            case .none: none
            case .service: servicePage
            case .edit: editPage
            case .manage: managePage
            case .search: searchPage
            case .waiting(let t): waitingPage(t)
            case .trouble(let title, let text): troublePage(title, text)
            case .nothing: nothingPage
            case .results: resultsPage
            }
        }
        .task {
            do {
                book = try await store.explore("book")
                home()
            } catch { fail(error, back: .none) }
        }
    }

    private func frame<C: View>(_ title: String, _ detail: String = "", @ViewBuilder content: @escaping () -> C) -> some View {
        frame(title, detail, content: content) { EmptyView() }
    }

    private func frame<C: View, F: View>(_ title: String, _ detail: String = "", @ViewBuilder content: @escaping () -> C, @ViewBuilder foot: @escaping () -> F) -> some View {
        ExploreFrame(title: title, detail: detail, close: { dismiss() }) {
            content()
            if let warning { Text(verbatim: warning).font(.system(size: 12.5)).foregroundColor(HushTheme.amber).fixedSize(horizontal: false, vertical: true) }
        } foot: { foot() }
    }

    private func go(_ s: Screen) {
        warning = nil
        screen = s
    }

    /// The first page that makes sense.
    private func home() { go(book.services.isEmpty ? .none : all.isEmpty ? .manage : .search) }

    private func fail(_ e: Error, back to: Screen) {
        back = to
        let code = (e as? HushError)?.code ?? "", text = e.localizedDescription
        let title = switch code {
        case "bad_key", "no_key": tr("Clé refusée")
        case "limit": tr("Limite atteinte")
        case "tor_refused": tr("Demande refusée")
        case "no_tor": tr("Tor ne répond pas")
        default: tr("La recherche n'a pas marché")
        }
        go(.trouble(title, text))
    }

    /// Waits on the network; « Annuler » forgets what comes back.
    private func wait(_ title: String, back to: Screen, _ work: @escaping () async throws -> Void) {
        turn += 1
        let mine = turn
        back = to
        go(.waiting(title))
        Task {
            do { try await work() } catch { if mine == turn { fail(error, back: to) } }
        }
    }

    // MARK: No service yet

    private var none: some View {
        frame(tr("Exploration")) {
            EmptyState(title: "Aucune API connectée", detail: "Hush ne cherche rien tout seul. Connecte un service que tu utilises, puis crée tes propres recherches.", symbol: "powerplug")
                .frame(maxWidth: .infinity).padding(.vertical, 26)
        } foot: {
            Spacer()
            Button("Connecter une API") { connect() }.buttonStyle(HushButtonStyle(primary: true))
        }
    }

    private func connect() {
        service = ExploreService()
        go(.service)
    }

    // MARK: A service

    private var isNew: Bool { service.id.isEmpty }
    private var kept: ExploreService? { book.services.first { $0.id == service.id } }
    /// The key kept goes with the address it was written for.
    private var hasKey: Bool { kept.map { $0.hasKey == true && Self.origin($0.base) == Self.origin(service.base) } ?? false }
    private static func origin(_ s: String) -> String { s.lowercased().split(separator: "/", omittingEmptySubsequences: true).prefix(2).joined(separator: "//") }

    private var servicePage: some View {
        frame(isNew ? tr("Connecter une API") : tr("Modifier le service"), isNew ? tr("D'abord le service et ta clé. Ensuite, tes recherches.") : "") {
            ExploreField(label: tr("Nom"), text: $service.name)
            ExploreField(label: tr("Adresse du service"), text: $service.base, mono: true, note: tr("Ta clé n'est envoyée qu'à cette adresse. Chaque recherche ajoute sa propre suite."))
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Ta clé"))
                ExploreChoices(all: [("head", tr("Dans un en-tête")), ("url", tr("Dans le lien")), ("none", tr("Pas de clé"))], now: service.place) { p in
                    if ["X-Api-Key", "api_key", ""].contains(service.field) { service.field = p == "url" ? "api_key" : "X-Api-Key" }
                    service.place = p
                }
                if service.place != "none" {
                    HStack(alignment: .top, spacing: 12) {
                        ExploreField(label: tr("Nom de la clé"), text: $service.field, mono: true)
                        ExploreField(label: tr("Clé"), text: Binding { service.key ?? "" } set: { service.key = $0 }, hint: hasKey ? tr("Déjà enregistrée") : "", mono: true, secure: true)
                    }
                    ExploreHint(text: book.plain ? tr("Ce coffre n'a pas de mot de passe : il ne peut pas garder une clé. Ajoute un mot de passe dans les réglages.")
                                : tr("Elle reste chiffrée sur ton ordinateur, jamais dans le projet."))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Connexion"))
                ExploreChoices(all: [("tor", tr("Par Tor")), ("", tr("Directe"))], now: service.tor ? "tor" : "") { service.tor = $0 == "tor" }
                ExploreHint(text: (service.tor ? tr("Le service ne voit pas ton adresse IP.") : tr("Le service voit ton adresse IP.")) + (service.place == "none" ? "" : " " + tr("Il te reconnaît par ta clé.")))
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("En-têtes en plus"))
                ForEach(service.heads.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        ExploreBoxField(text: head(i, 0), hint: tr("Nom"), mono: true)
                        ExploreBoxField(text: head(i, 1), hint: tr("Valeur"), mono: true)
                        ExploreIcon(symbol: "xmark", help: tr("Retirer")) { if i < service.heads.count { service.heads.remove(at: i) } }
                    }
                }
                Button("Ajouter un en-tête") { service.heads.append(["", ""]) }.buttonStyle(HushButtonStyle())
            }
        } foot: {
            if !isNew {
                Button("Déconnecter") { keep(book.services.filter { $0.id != service.id }) { home() } }.buttonStyle(HushButtonStyle(danger: true))
            } else if !book.services.isEmpty {
                Button("Annuler") { go(.manage) }.buttonStyle(HushButtonStyle())
            }
            Spacer()
            Button(isNew ? "Créer une recherche" : "Enregistrer", action: saveService).buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    /// A line removed while its box is still on the screen reads nothing.
    private func head(_ i: Int, _ w: Int) -> Binding<String> {
        Binding { i < service.heads.count ? service.heads[i][w] : "" } set: { if i < service.heads.count { service.heads[i][w] = $0 } }
    }

    private func saveService() {
        service.name = service.name.trimmingCharacters(in: .whitespaces)
        service.base = service.base.trimmingCharacters(in: .whitespaces)
        if service.key?.isEmpty == true { service.key = nil }
        service.heads.removeAll { $0.allSatisfy(\.isEmpty) }
        if service.name.isEmpty { return warning = tr("Donne un nom à ce service.") }
        if service.base.wholeMatch(of: ##/https://[^/{}\s?#]+\.[^{}\s?#]+/##) == nil { return warning = tr("L'adresse doit commencer par https://") }
        if service.place != "none" {
            if service.field.trimmingCharacters(in: .whitespaces).isEmpty { return warning = tr("Écris le nom que le service donne à la clé.") }
            if service.key == nil, !hasKey { return warning = tr("Écris la clé de ce service.") }
        }
        let first = isNew
        keep(first ? book.services + [service] : book.services.map { $0.id == service.id ? service : $0 }) {
            if first, let s = book.services.last { write(ExploreSearch(), of: s) } else { go(.manage) }
        }
    }

    private func keep(_ services: [ExploreService], then: @escaping () -> Void) {
        Task {
            do {
                book = try await store.keepServices(services)
                service.key = nil
                then()
            } catch { warning = error.localizedDescription }
        }
    }

    // MARK: A search

    private func write(_ s: ExploreSearch, of owner: ExploreService) {
        service = owner
        draft = s
        tab = .ask
        tried = nil
        tryValues = [:]
        go(.edit)
    }

    private var askFault: String? {
        draft.name.trimmingCharacters(in: .whitespaces).isEmpty ? tr("Donne un nom à cette recherche.")
            : !draft.path.hasPrefix("/") ? tr("La suite du lien commence par /")
            : draft.names.isEmpty ? tr("Écris au moins une case entre accolades, par exemple {domaine}.") : nil
    }

    private func turn(to t: Tab) {
        warning = nil
        if t != .ask, let f = askFault {
            tab = .ask
            warning = f
        } else if t == .answer, tried == nil, draft.roles.isEmpty {
            tab = .ask
            warning = tr("Fais d'abord un essai : Hush lit la réponse pour toi.")
        } else if t == .cards, !draft.roles.values.contains("title") {
            tab = draft.roles.isEmpty ? .ask : .answer
            warning = draft.roles.isEmpty ? tr("Fais d'abord un essai : Hush lit la réponse pour toi.") : tr("Choisis ce qui sert de titre à la carte.")
        } else {
            tab = t
        }
    }

    private var editPage: some View {
        frame(draft.id.isEmpty ? tr("Nouvelle recherche") : tr("Modifier la recherche"), service.name) {
            ExploreChoices(all: [(Tab.ask, tr("1. Demande")), (.answer, tr("2. Réponse")), (.cards, tr("3. Cartes"))], now: tab, pick: turn)
            switch tab {
            case .ask: askTab
            case .answer: answerTab
            case .cards: cardsTab
            }
        } foot: {
            Button("Annuler") { go(book.services.isEmpty ? .none : .manage) }.buttonStyle(HushButtonStyle())
            Spacer()
            switch tab {
            case .ask: Button("Faire un essai", action: tryIt).buttonStyle(HushButtonStyle(primary: true))
            case .answer: Button("Suite") { turn(to: .cards) }.buttonStyle(HushButtonStyle(primary: true))
            case .cards: Button("Enregistrer la recherche", action: saveSearch).buttonStyle(HushButtonStyle(primary: true))
            }
        }
    }

    private var askTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            ExploreField(label: tr("Nom de la recherche"), text: $draft.name)
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Icône"))
                HStack(spacing: 7) {
                    ForEach(Array(Self.looks.enumerated()), id: \.element) { i, l in
                        Button { draft.icon = l } label: {
                            Image(systemName: l).font(.system(size: 14)).foregroundColor(HushTheme.text).frame(width: 38, height: 36)
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(draft.icon == l ? HushTheme.text : Color.white.opacity(0.14), lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr("Icône \(i + 1)"))
                        .accessibilityAddTraits(draft.icon == l ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Façon de demander"))
                ExploreChoices(all: [(false, tr("GET, tout est dans le lien")), (true, tr("POST, avec un contenu"))], now: draft.post) {
                    draft.post = $0
                    if $0, draft.body.isEmpty { draft.body = "{\"\(tr("valeur"))\": \"{\(tr("valeur"))}\"}" }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Lien"))
                HStack(spacing: 0) {
                    Text(verbatim: service.base).foregroundColor(HushTheme.secondary).lineLimit(1).truncationMode(.middle).padding(.leading, 12).layoutPriority(-1)
                    TextField("", text: $draft.path).textFieldStyle(.plain).foregroundColor(HushTheme.text).autocorrectionDisabled().padding(.trailing, 12)
                        .accessibilityLabel(tr("Lien"))
                }
                .font(.system(size: 12, design: .monospaced)).frame(height: 36).background(ExploreBack())
                .environment(\.layoutDirection, .leftToRight)
                ExploreHint(text: tr("Mets entre accolades ce que tu veux remplir à chaque fois : {domaine}, {nom}, {ville}… Hush crée une case pour chacun."))
            }
            if draft.post {
                VStack(alignment: .leading, spacing: 8) {
                    ExploreLabel(text: tr("Contenu envoyé"))
                    TextField("", text: $draft.body, axis: .vertical).textFieldStyle(.plain).lineLimit(3...8).font(.system(size: 12, design: .monospaced)).foregroundColor(HushTheme.text)
                        .autocorrectionDisabled().padding(12).background(ExploreBack()).accessibilityLabel(tr("Contenu envoyé"))
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Tes cases"))
                if draft.names.isEmpty { ExploreHint(text: tr("Aucune case pour l'instant.")) }
                ForEach(draft.names, id: \.self) { n in
                    HStack(spacing: 8) {
                        Text(verbatim: "{\(n)}").font(.system(size: 12, design: .monospaced)).foregroundColor(HushTheme.secondary).lineLimit(1).frame(width: 110, alignment: .leading)
                        ExploreBoxField(text: box(n, \.label), hint: tr("Son nom à l'écran"))
                        ExploreBoxField(text: box(n, \.def), hint: tr("Remplie d'avance"))
                    }
                }
            }
            ExploreNote {
                ExploreLabel(text: tr("Aperçu de la demande"))
                Text(verbatim: draft.preview(service.base)).font(.system(size: 11.5, design: .monospaced)).foregroundColor(HushTheme.body)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).environment(\.layoutDirection, .leftToRight)
            }
            if !draft.names.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ExploreLabel(text: tr("Valeurs pour l'essai"))
                    ForEach(draft.names, id: \.self) { n in
                        ExploreBoxField(text: Binding { tryValues[n] ?? draft.box(n).def } set: { tryValues[n] = $0 }, hint: draft.box(n).label)
                    }
                    ExploreHint(text: tr("L'essai envoie une vraie demande à \(host(service)). Il compte dans ta limite."))
                }
            }
        }
    }

    private func box(_ n: String, _ part: WritableKeyPath<ExploreBox, String>) -> Binding<String> {
        Binding { draft.box(n)[keyPath: part] } set: {
            var b = draft.boxes[n] ?? ExploreBox()
            b[keyPath: part] = $0
            draft.boxes[n] = b
        }
    }

    private func host(_ s: ExploreService) -> String { s.host ?? "" }

    private func tryIt() {
        warning = nil
        if let f = askFault { return warning = f }
        let v = Dictionary(uniqueKeysWithValues: draft.names.map { ($0, (tryValues[$0] ?? draft.box($0).def).trimmingCharacters(in: .whitespaces)) })
        if v.values.contains(where: \.isEmpty) { return warning = tr("Remplis les valeurs pour l'essai.") }
        wait(tr("Essai en cours"), back: .edit) {
            let mine = turn
            let r: ExploreTry = try await store.explore("try", ["service": try VaultStore.plain(service), "search": try VaultStore.plain(draft), "values": v])
            guard mine == turn else { return }
            guard r.count > 0 else {
                go(.edit)
                return warning = tr("Le service a répondu, mais sans aucun résultat. Essaie avec une autre valeur.")
            }
            tried = r
            let old = draft.roles
            draft.list = r.list
            // what was already chosen stays
            draft.roles = r.roles.merging(old.filter { r.first[$0.key] != nil }) { $1 }
            if old.values.contains("title") { for (k, v) in draft.roles where v == "title" && old[k] != "title" { draft.roles[k] = Self.own(k) } }
            tab = .answer
            go(.edit)
        }
    }

    /// The detail a value makes under its own name.
    private static func own(_ k: String) -> String {
        let t = k.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " ")
        return "field:" + t.prefix(1).uppercased() + t.dropFirst()
    }

    private var answerTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            ExploreHint(text: tried == nil ? tr("Ce que tu gardes de chaque résultat. Refais un essai pour voir les valeurs.") : tr("Voici un résultat de l'essai. Dis à Hush quoi garder, et comme quoi."))
            if let t = tried, t.lists.count > 1 {
                HStack {
                    ExploreLabel(text: tr("Où sont les résultats"))
                    Spacer()
                    Picker("", selection: Binding { draft.list ?? "" } set: { l in
                        draft.list = l
                        draft.roles = [:]
                        tryIt()
                    }) {
                        ForEach(t.lists, id: \.self) { l in Text(verbatim: "\(l.path.isEmpty ? tr("Toute la réponse") : l.path) (\(l.count))").tag(l.path) }
                    }
                    .labelsHidden().fixedSize()
                }
                ExploreHint(text: tr("Changer d'endroit refait un essai."))
            }
            ForEach(draft.roles.keys.sorted { a, b in (draft.roles[a] == "title" ? 0 : draft.roles[a] == "" ? 2 : 1, a) < (draft.roles[b] == "title" ? 0 : draft.roles[b] == "" ? 2 : 1, b) }, id: \.self) { k in
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: k).font(.system(size: 11, design: .monospaced)).foregroundColor(HushTheme.secondary)
                        if let v = tried?.first[k] { Text(verbatim: v).font(.system(size: 12.5)).foregroundColor(HushTheme.text).lineLimit(2).textSelection(.enabled) }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 6) {
                        Picker("", selection: role(k)) {
                            Text("Ne pas garder").tag("")
                            Text("Titre de la carte").tag("title")
                            Divider()
                            ForEach(Self.details, id: \.self) { Text(verbatim: FieldCatalog.label($0)).tag("field:" + $0) }
                            Text("Autre détail").tag("other")
                            Divider()
                            Text("Photo de profil").tag("photo")
                            Text("Image").tag("image")
                            Text("Lien").tag("link")
                            Text("Latitude").tag("lat")
                            Text("Longitude").tag("lon")
                        }
                        .labelsHidden().fixedSize().frame(width: 190, alignment: .trailing).accessibilityLabel(tr("Garder \(k) comme"))
                        if role(k).wrappedValue == "other" {
                            ExploreBoxField(text: Binding { String((draft.roles[k] ?? "").dropFirst(6)) } set: { draft.roles[k] = "field:" + $0 }, hint: tr("Nom du détail")).frame(width: 190)
                        }
                    }
                }
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.75)
            }
            ExploreHint(text: tr("Un lieu va aussi dans la Cartographie, une date dans la Chronologie, une image dans la Médiathèque."))
        }
    }

    private func role(_ k: String) -> Binding<String> {
        Binding {
            let r = draft.roles[k] ?? ""
            return r.hasPrefix("field:") && !Self.details.contains(String(r.dropFirst(6))) ? "other" : r
        } set: { r in
            // one title only
            if r == "title" { for (o, v) in draft.roles where v == "title" { draft.roles[o] = Self.own(o) } }
            draft.roles[k] = r == "other" ? Self.own(k) : r
        }
    }

    private var cardsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    ExploreLabel(text: tr("Type des cartes créées"))
                    Menu {
                        Button("Selon le titre") { draft.kind = "" }
                        Divider()
                        EntityTypeItems { draft.kind = $0 }
                    } label: { Text(verbatim: draft.kind.isEmpty ? tr("Selon le titre") : EntityTypes.label(draft.kind)) }
                    .fixedSize().frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                }
                ExploreField(label: tr("Mot écrit sur le lien"), text: $draft.link)
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Si la carte existe déjà, proposer d'abord de"))
                ExploreChoices(all: [("merge", tr("la compléter")), ("new", tr("créer une autre carte")), ("skip", tr("ne rien faire"))], now: draft.dup) { draft.dup = $0 }
            }
            VStack(alignment: .leading, spacing: 8) {
                ExploreLabel(text: tr("Proposer cette recherche sur les cartes de type"))
                FlowLayout(spacing: 7) {
                    ForEach(CardSheet.mainTypes + draft.on.filter { !CardSheet.mainTypes.contains($0) }, id: \.self) { t in
                        let on = draft.on.contains(t)
                        Button { if on { draft.on.removeAll { $0 == t } } else { draft.on.append(t) } } label: {
                            Text(verbatim: EntityTypes.label(t)).font(.system(size: 12, weight: .medium)).foregroundColor(on ? HushTheme.onPrimary : HushTheme.text)
                                .padding(.horizontal, 12).frame(height: 28)
                                .background(Capsule().fill(on ? HushTheme.text : Color.white.opacity(0.05)))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0 : 0.14), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Menu("Plus de types") { EntityTypeItems { t in if !draft.on.contains(t) { draft.on.append(t) } } }.fixedSize().frame(height: 28)
                }
            }
            ExploreHint(text: tr("Dans tous les cas, Hush te demande avant d'ajouter quoi que ce soit."))
        }
    }

    private func saveSearch() {
        if let f = askFault {
            tab = .ask
            return warning = f
        }
        guard draft.roles.values.contains("title") else { return turn(to: .cards) }
        draft.roles = draft.roles.filter { $0.value != "" && $0.value != "field:" }
        draft.boxes = draft.boxes.filter { draft.names.contains($0.key) }
        let fresh = draft.id.isEmpty
        var all = book.services
        guard let i = all.firstIndex(where: { $0.id == service.id }) else { return go(.manage) }
        if let j = all[i].searches.firstIndex(where: { $0.id == draft.id }), !fresh { all[i].searches[j] = draft } else { all[i].searches.append(draft) }
        let at = fresh ? all[i].searches.count - 1 : all[i].searches.firstIndex { $0.id == draft.id }!
        keep(all) {
            pick(book.services[i].searches[at].id)
            home()
        }
    }

    // MARK: My searches

    private var managePage: some View {
        frame(tr("Mes recherches"), tr("L'ordre ici est celui de la page Exploration.")) {
            ForEach(Array(book.services.enumerated()), id: \.element.id) { i, s in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: s.name).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                            Text(verbatim: host(s) + " · " + (s.tor ? tr("par Tor") : tr("connexion directe"))).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                        }
                        .lineLimit(1)
                        Spacer()
                        Button("Modifier") {
                            service = s
                            go(.service)
                        }
                        .buttonStyle(HushButtonStyle()).accessibilityLabel(tr("Modifier \(s.name)"))
                    }
                    .padding(.bottom, 8)
                    ForEach(Array(s.searches.enumerated()), id: \.element.id) { j, q in
                        HStack(spacing: 4) {
                            Image(systemName: q.icon).font(.system(size: 13)).frame(width: 24)
                            Text(verbatim: q.name).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 8)
                            ExploreIcon(symbol: "arrow.up", help: tr("Monter")) { change { $0[i].searches.swapAt(j, j - 1) } }.disabled(j == 0).opacity(j == 0 ? 0.3 : 1)
                            ExploreIcon(symbol: q.hidden ? "eye.slash" : "eye", help: q.hidden ? tr("Montrer") : tr("Cacher")) { change { $0[i].searches[j].hidden.toggle() } }
                            ExploreIcon(symbol: "square.on.square", help: tr("Copier")) {
                                change {
                                    var c = q
                                    c.id = ""
                                    c.name = tr("\(q.name) (copie)")
                                    $0[i].searches.insert(c, at: j + 1)
                                }
                            }
                            ExploreIcon(symbol: "pencil", help: tr("Modifier")) { write(q, of: s) }
                            ExploreIcon(symbol: "trash", help: tr("Supprimer")) { change { $0[i].searches.remove(at: j) } }
                        }
                        .foregroundColor(q.hidden ? HushTheme.muted : HushTheme.text)
                        .frame(height: 38)
                        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.75) }
                    }
                    Button("Nouvelle recherche") { write(ExploreSearch(), of: s) }.buttonStyle(HushButtonStyle()).padding(.top, 8)
                }
                .padding(14).background(ExploreBack())
            }
        } foot: {
            Button("Connecter une autre API") { connect() }.buttonStyle(HushButtonStyle())
            Spacer()
            Button("Terminé") { if all.isEmpty { dismiss() } else { home() } }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func change(_ f: (inout [ExploreService]) -> Void) {
        var all = book.services
        f(&all)
        keep(all) {}
    }

    // MARK: Search

    private func pick(_ id: String) {
        picked = id
        values = [:]
    }

    /// What a box holds: what was typed, what the search says, or what the card has.
    private func value(_ n: String, _ s: ExploreSearch) -> String {
        if let v = values[n] { return v }
        let b = s.box(n)
        if !b.def.isEmpty { return b.def }
        guard let c = source else { return "" }
        if n == s.names.first { return c.title }
        return c.known.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.value ?? ""
    }

    private var searchPage: some View {
        frame(tr("Exploration"), source.map { tr("Depuis la carte « \($0.title) »") } ?? "") {
            if let (s, q) = now {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 2), spacing: 9) {
                    ForEach(all, id: \.search.id) { x in
                        let on = x.search.id == q.id
                        Button { pick(x.search.id) } label: {
                            HStack(spacing: 11) {
                                Image(systemName: x.search.icon).font(.system(size: 15)).frame(width: 22)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(verbatim: x.search.name).font(.system(size: 13, weight: .medium)).foregroundColor(HushTheme.text)
                                    Text(verbatim: x.service.name).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundColor(HushTheme.text)
                            .padding(.horizontal, 13).frame(height: 52)
                            .background(ExploreBack(on: on))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: q.names.count > 1 ? 2 : 1), spacing: 14) {
                    ForEach(q.names, id: \.self) { n in
                        ExploreField(label: q.box(n).label, text: Binding { value(n, q) } set: { values[n] = $0 })
                    }
                }
                ExploreNote {
                    ExploreLabel(text: tr("Ce qui part"))
                    leaving(tr("Vers"), host(s))
                    ForEach(q.names, id: \.self) { n in
                        let v = value(n, q).trimmingCharacters(in: .whitespaces)
                        leaving(q.box(n).label, v.isEmpty ? tr("(vide)") : v)
                    }
                    leaving(tr("Ta clé"), s.place == "none" ? tr("aucune") : tr("oui, cachée ici"))
                    leaving(tr("Ton adresse IP"), s.tor ? tr("non, la demande passe par Tor") : tr("oui, connexion directe"))
                }
            }
        } foot: {
            Button("Mes recherches") { go(.manage) }.buttonStyle(HushButtonStyle())
            Spacer()
            Button("Lancer la recherche", action: run).buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(!ready).opacity(ready ? 1 : 0.45)
        }
    }

    private var ready: Bool { now.map { q in q.search.names.allSatisfy { !value($0, q.search).trimmingCharacters(in: .whitespaces).isEmpty } } ?? false }
    private var asked: String { now.map { q in q.search.names.map { value($0, q.search).trimmingCharacters(in: .whitespaces) }.joined(separator: ", ") } ?? "" }

    private func leaving(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: name).foregroundColor(HushTheme.secondary).frame(width: 130, alignment: .leading)
            Text(verbatim: value).foregroundColor(HushTheme.text).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12.5))
    }

    private func run() {
        guard ready, let (s, q) = now else { return }
        let v = Dictionary(uniqueKeysWithValues: q.names.map { ($0, value($0, q).trimmingCharacters(in: .whitespaces)) })
        picked = q.id
        values = v
        // typed by hand: the card that has this very name is the one it starts from
        if from == nil { from = store.items.first { $0.file == nil && v.values.contains($0.title.lowercased()) || $0.file == nil && v.values.contains($0.title) }?.uuid }
        pictures = nil
        service = s
        wait(tr("Recherche en cours"), back: .search) {
            let mine = turn
            let r: ExploreRun = try await store.explore("run", ["service": s.id, "search": q.id, "values": v, "from": from.map { $0.uuidString.lowercased() } as Any? ?? NSNull()])
            var list: [Choice] = []
            for (i, f) in r.found.enumerated() {
                let dated = await store.readDates(f.fields.map { ($0.name, $0.value) }).contains { $0 != nil }
                list.append(Choice(id: i, found: f, on: f.same == nil || q.dup != "skip", merge: f.same != nil && q.dup != "new", isDated: dated))
            }
            guard mine == turn else { return }
            choices = list
            go(list.isEmpty ? .nothing : .results)
        }
    }

    private func waitingDots(_ text: String) -> some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.small)
            Text(verbatim: text).font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 44)
    }

    private func waitingPage(_ title: String) -> some View {
        frame(title) {
            waitingDots(service.tor ? tr("Demande envoyée par Tor à \(host(service))") : tr("Demande envoyée à \(host(service))"))
        } foot: {
            Spacer()
            Button("Annuler") {
                turn += 1
                go(back)
            }
            .buttonStyle(HushButtonStyle())
        }
    }

    private func troublePage(_ title: String, _ text: String) -> some View {
        frame(title, service.name) {
            ExploreNote {
                Text("Rien n'a été ajouté.").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                Text(verbatim: text).font(.system(size: 12.5)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } foot: {
            if !service.id.isEmpty, let s = book.services.first(where: { $0.id == service.id }) {
                Button("Modifier le service") {
                    service = s
                    go(.service)
                }
                .buttonStyle(HushButtonStyle())
            }
            Spacer()
            Button("Retour") { if back == .none { dismiss() } else { go(back) } }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private var nothingPage: some View {
        frame(tr("Aucun résultat"), service.name) {
            VStack(spacing: 8) {
                Text("Rien pour « \(asked) »").font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                Text("Le service a répondu, mais il ne connaît pas cette valeur.").font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 34)
        } foot: {
            Spacer()
            Button("Nouvelle recherche") { go(.search) }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Results

    private static let places: Set<String> = ["Adresse", "Ville", "Pays", "Lieu", "Coordonnées"]

    private var resultsPage: some View {
        let count = choices.filter(\.on).count
        let hosts = Set(choices.flatMap(\.found.pictures).compactMap { URL(string: $0)?.host }).sorted()
        let total = choices.reduce(0) { $0 + $1.found.pictures.count }
        return frame(tr("\(choices.count) résultats"), tr("\(now?.search.name ?? ""), pour « \(asked) ». Rien n'est encore dans ton projet.")) {
            if total > 0, pictures == nil {
                ExploreNote {
                    HStack(spacing: 14) {
                        Text("\(total) images sont sur \(hosts.prefix(3).joined(separator: ", ")). Hush ne les a pas encore demandées.")
                            .font(.system(size: 12.5)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Voir les images", action: showPictures).buttonStyle(HushButtonStyle()).fixedSize()
                    }
                }
            }
            ForEach($choices) { $c in result($c) }
            if let source { ExploreNote { ExploreHint(text: tr("Les nouvelles cartes seront reliées à « \(source.title) ».")) } }
            if pictures == nil, choices.contains(where: { $0.on && !$0.found.pictures.isEmpty }) {
                ExploreNote {
                    ExploreHint(text: tr("En ajoutant, Hush télécharge aussi les images cochées depuis \(hosts.prefix(3).joined(separator: ", ")).") + " "
                        + (service.tor ? tr("Il passe par Tor, et ta clé ne part pas vers ce site.") : tr("La connexion est directe, et ta clé ne part pas vers ce site.")))
                }
            }
        } foot: {
            Button("Ne rien ajouter") { dismiss() }.buttonStyle(HushButtonStyle())
            Spacer()
            Button(count == 0 ? tr("Ajouter") : tr("Ajouter \(count) résultats"), action: add).buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(count == 0).opacity(count == 0 ? 0.45 : 1)
        }
    }

    private func result(_ c: Binding<Choice>) -> some View {
        let f = c.wrappedValue.found, on = c.wrappedValue.on
        return HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: c.on).toggleStyle(.checkbox).labelsHidden().accessibilityLabel(f.title)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Glyph(EntityTypes.symbol(f.kind), size: 12).foregroundColor(HushTheme.secondary)
                    Text(verbatim: f.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1).textSelection(.enabled)
                }
                if !f.fields.isEmpty {
                    Text(verbatim: f.fields.prefix(6).map(\.value).joined(separator: " · ")).font(.system(size: 12)).foregroundColor(HushTheme.secondary).lineLimit(2)
                        .help(f.fields.map { "\(FieldCatalog.label($0.name)) : \($0.value)" }.joined(separator: "\n"))
                }
                HStack(spacing: 13) {
                    place("point.3.connected.trianglepath.dotted", tr("Topologie"))
                    if f.fields.contains(where: { Self.places.contains(FieldCatalog.base($0.name)) }) { place("globe", tr("Cartographie")) }
                    if c.wrappedValue.isDated { place("calendar", tr("Chronologie")) }
                    if !f.pictures.isEmpty { place("folder", tr("Médiathèque")) }
                }
                if !f.pictures.isEmpty {
                    HStack(spacing: 9) {
                        ForEach(f.pictures.prefix(4), id: \.self) { u in
                            Group {
                                if let p = pictures?[u] {
                                    Image(nsImage: p).resizable().interpolation(.high).scaledToFill()
                                } else {
                                    Image(systemName: "photo").font(.system(size: 14)).foregroundColor(HushTheme.muted).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white.opacity(0.05))
                                }
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: u == f.photo ? 22 : 9, style: .continuous))
                        }
                        Text(f.photo == nil ? "Image" : c.wrappedValue.merge && f.same?.photo != nil ? "Image, la carte garde sa photo actuelle" : "Photo de profil de la carte")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    }
                }
                if let same = f.same {
                    Text("Déjà dans ce projet : carte « \(same.title) »").font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.amber).padding(.top, 2)
                    if on { ExploreChoices(all: [(true, tr("Compléter la carte")), (false, tr("Créer une autre carte"))], now: c.wrappedValue.merge) { c.wrappedValue.merge = $0 } }
                }
            }
            .opacity(on ? 1 : 0.5)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.75) }
    }

    private func place(_ symbol: String, _ name: String) -> some View {
        HStack(spacing: 4.5) {
            Image(systemName: symbol).font(.system(size: 10.5))
            Text(verbatim: name).font(.system(size: 11))
        }
        .foregroundColor(HushTheme.secondary)
    }

    private func showPictures() {
        pictures = [:]
        let mine = turn, id = service.id
        Task {
            for u in choices.flatMap(\.found.pictures) where pictures?[u] == nil && mine == turn {
                struct Out: Decodable { let data: String }
                // one that does not come keeps its empty place
                if let o: Out = try? await store.explore("image", ["service": id, "url": u]), let d = Data(base64Encoded: o.data) { pictures?[u] = NSImage(data: d) }
            }
        }
    }

    private func add() {
        let taken = choices.filter(\.on)
        guard !taken.isEmpty, let link = now?.search.link else { return }
        let note = "\(service.name), \(Date().shown(date: .numeric, time: .omitted))", id = service.id, from = from
        back = .results
        go(.waiting(tr("Ajout en cours")))
        Task {
            do {
                let picks = try taken.map { c -> [String: Any] in
                    ["found": try VaultStore.plain(c.found), "into": c.merge ? c.found.same.map { $0.item.uuidString.lowercased() } as Any? ?? NSNull() : NSNull()]
                }
                let out = try await store.addFound(picks, service: id, from: from, link: link, source: note)
                if case .investigation = store.page {} else if let inv = store.current?.tree.uuid { store.open(inv) }
                store.toShow = out.added.first ?? out.completed.first
                store.syncNote = [out.added.isEmpty ? nil : tr("\(out.added.count) cartes ajoutées"), out.completed.isEmpty ? nil : tr("\(out.completed.count) cartes complétées"),
                                  out.missing == 0 ? nil : tr("\(out.missing) images n'ont pas pu être téléchargées")].compactMap { $0 }.joined(separator: ", ")
                dismiss()
            } catch { fail(error, back: .results) }
        }
    }
}

// MARK: - Parts

/// Its title, a middle that scrolls, and its buttons.
struct ExploreFrame<Content: View, Foot: View>: View {
    let title: String
    var detail = ""
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    @ViewBuilder let foot: () -> Foot
    @State private var room = max(320, ((NSApp.mainWindow ?? NSApp.keyWindow)?.frame.height ?? 760) - 190)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title).font(.system(size: 16, weight: .bold)).foregroundColor(HushTheme.text)
                    if !detail.isEmpty { Text(verbatim: detail).font(.system(size: 12.5)).foregroundColor(HushTheme.secondary).lineLimit(2) }
                }
                Spacer(minLength: 12)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).help(tr("Fermer")).accessibilityLabel(tr("Fermer"))
            }
            .padding(.horizontal, 26).padding(.top, 22).padding(.bottom, 16)
            line
            UpTo(height: room) {
                ScrollView { VStack(alignment: .leading, spacing: 18) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.vertical, 20) }
                    .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            }
            line
            HStack(spacing: 10) { foot() }.padding(.horizontal, 26).padding(.vertical, 15).frame(minHeight: 20)
        }
        .frame(width: 600)
        .background(Color.black)
    }

    private var line: some View { Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.75) }
}

struct ExploreLabel: View {
    let text: String
    var body: some View { Text(verbatim: text).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text) }
}

struct ExploreHint: View {
    let text: String
    var body: some View { Text(verbatim: text).font(.system(size: 12)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct ExploreBack: View {
    var on = false
    var body: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(on ? HushTheme.text : Color.white.opacity(0.16), lineWidth: 1))
    }
}

private struct ExploreNote<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content() }.padding(13).frame(maxWidth: .infinity, alignment: .leading).background(ExploreBack())
    }
}

private struct ExploreBoxField: View {
    @Binding var text: String
    var hint = ""
    var mono = false
    var secure = false

    var body: some View {
        Group {
            if secure { SecureField("", text: $text, prompt: Text(verbatim: hint)) } else { TextField("", text: $text, prompt: Text(verbatim: hint)) }
        }
        .textFieldStyle(.plain).autocorrectionDisabled()
        .font(.system(size: 12.5, design: mono ? .monospaced : .default)).foregroundColor(HushTheme.text)
        .padding(.horizontal, 12).frame(height: 36).background(ExploreBack())
        .accessibilityLabel(hint)
    }
}

private struct ExploreField: View {
    let label: String
    @Binding var text: String
    var hint = ""
    var mono = false
    var secure = false
    var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExploreLabel(text: label)
            ExploreBoxField(text: $text, hint: hint, mono: mono, secure: secure).accessibilityLabel(label)
            if !note.isEmpty { ExploreHint(text: note) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ExploreIcon: View {
    let symbol: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12.5)).foregroundColor(HushTheme.secondary).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// A few answers side by side, the chosen one in white.
private struct ExploreChoices<V: Hashable>: View {
    let all: [(V, String)]
    let now: V
    let pick: (V) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(all, id: \.0) { v, t in
                Button { pick(v) } label: {
                    Text(verbatim: t).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundColor(v == now ? HushTheme.onPrimary : HushTheme.text)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(v == now ? HushTheme.text : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(v == now ? .isSelected : [])
            }
        }
        .padding(3).background(ExploreBack())
    }
}
