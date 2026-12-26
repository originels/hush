import Network
import SwiftUI
import WebKit

/// The door by which sites are seen through Tor: one on this Mac, that only Hush can open (hush-net/src/passage.rs).
struct Passage: Decodable, Sendable {
    struct State: Decodable, Sendable {
        let state: String
        let message: String?
    }
    let port: UInt16
    let password: String
    let tor: State

    /// Nothing goes around it: without Tor, there is no answer.
    func proxy(_ name: String) -> ProxyConfiguration {
        var p = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        p.applyCredential(username: name, password: password)
        p.allowFailover = false
        return p
    }
}

extension VaultStore {
    func passage() async throws -> Passage {
        guard let handle else { throw HushError(code: "closed", message: tr("coffre fermé")) }
        return try await handle.getInBackground("web_open")
    }

    func closePassage() { Task { _ = try? await handle?.callInBackground("web_close") } }
}

/// A site seen through Tor. It is alive while its preview is there; closed, nothing of it stays.
@MainActor final class Site: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Phase: Equatable { case tor, loading, shown, refused, failed }

    let link: WebLink
    @Published private(set) var phase = Phase.tor
    @Published private(set) var picture: NSImage?
    @Published private(set) var address: URL
    @Published private(set) var canBack = false
    @Published private(set) var canForward = false
    @Published private(set) var loading = false
    private(set) var web: WKWebView?
    private var data: WKWebsiteDataStore?
    private var counted = false
    private weak var store: VaultStore?
    private var work: Task<Void, Never>?
    private var watches: [NSKeyValueObservation] = []
    static let page = CGSize(width: 1120, height: 720)
    /// Its name at the door, which gives it circuits of its own.
    private let name = UUID().uuidString
    private var asked: ContinuousClock.Instant?
    /// How long the last page took, in seconds.
    @Published private(set) var took: Double?

    init(_ link: WebLink, _ store: VaultStore) {
        self.link = link
        self.store = store
        address = link.url
        super.init()
        start()
    }

    func start() {
        close()
        phase = .tor
        work = Task {
            do {
                guard let store else { return }
                // no more than a minute and a half, as the door itself
                for _ in 0..<180 {
                    let p = try await store.passage()
                    if Task.isCancelled { return }
                    if p.tor.state == "failed" { return phase = .failed }
                    if p.tor.state == "ready" { return try await open(p) }
                    try await Task.sleep(for: .milliseconds(500))
                }
                phase = .failed
            } catch {
                if !Task.isCancelled { phase = .failed }
            }
        }
    }

    func close() {
        work?.cancel()
        watches = []
        web?.stopLoading()
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.removeFromSuperview()
        web = nil
        picture = nil
        // it was only ever in memory; and it leaves it now
        data?.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        data = nil
        if counted {
            counted = false
            SiteGuard.open -= 1
        }
    }

    private func open(_ p: Passage) async throws {
        if !counted {
            counted = true
            SiteGuard.open += 1
        }
        let c = WKWebViewConfiguration(), data = WKWebsiteDataStore.nonPersistent()
        data.proxyConfigurations = [p.proxy(name)]
        c.websiteDataStore = data
        c.allowsAirPlayForMediaPlayback = false
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        c.preferences.isFraudulentWebsiteWarningEnabled = false
        c.upgradeKnownHostsToHTTPS = true
        // the hardened mode of the system: fewer ways in for a page that would attack
        c.defaultWebpagePreferences.isLockdownModeEnabled = true
        c.userContentController.addUserScript(WKUserScript(source: SiteGuard.mask, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "hush-tor", encodedContentRuleList: SiteGuard.rules) else { return phase = .failed }
        c.userContentController.add(list)
        if Task.isCancelled { return }
        let w = SitePage(frame: CGRect(origin: .zero, size: Self.page), configuration: c)
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsLinkPreview = false
        w.allowsBackForwardNavigationGestures = true
        w.underPageBackgroundColor = .black
        // the same for everyone, as any Safari
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        web = w
        self.data = data
        watches = [
            w.observe(\.url) { [weak self] w, _ in MainActor.assumeIsolated { if let u = w.url, u.scheme != "about" { self?.address = u } } },
            w.observe(\.canGoBack) { [weak self] w, _ in MainActor.assumeIsolated { self?.canBack = w.canGoBack } },
            w.observe(\.canGoForward) { [weak self] w, _ in MainActor.assumeIsolated { self?.canForward = w.canGoForward } },
            w.observe(\.isLoading) { [weak self] w, _ in MainActor.assumeIsolated { self?.loading = w.isLoading } },
        ]
        phase = .loading
        go(address)
    }

    func go(_ u: URL) {
        guard ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return }
        if SiteGuard.isNear(u) {
            address = u
            phase = .failed
            return
        }
        let u = SiteGuard.clean(u)
        address = u
        phase = .loading
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 90)
        r.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        web?.load(r)
    }

    struct Way: Decodable, Equatable, Sendable {
        let host: String
        let hops: [TorInfo.Hop]
        let reached: Int
        let trip: Int?
    }
    private struct Ways: Decodable, Sendable { let way: Way? }

    /// The relays by which it is seen, timed now.
    func way() async -> Way? {
        guard let handle = store?.handle, let host = address.host() else { return nil }
        return (try? await handle.getInBackground("web_way", ["name": name, "host": host]) as Ways)?.way
    }

    /// What it looks like now, for the panel.
    func snap() {
        guard let web, phase == .shown else { return }
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 880
        web.takeSnapshot(with: c) { [weak self] i, _ in MainActor.assumeIsolated { if let i { self?.picture = i } } }
    }

    // MARK: Its delegates

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        if a.shouldPerformDownload { return .cancel }
        guard let u = a.request.url, ["http", "https", "about", "data", "blob"].contains(u.scheme?.lowercased() ?? ""), !SiteGuard.isNear(u) else { return .cancel }
        // a link that says where one comes from is followed without it
        if a.targetFrame?.isMainFrame == true, a.request.httpMethod ?? "GET" == "GET", SiteGuard.clean(u) != u {
            go(u)
            return .cancel
        }
        return .allow
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if r.isForMainFrame, let h = r.response as? HTTPURLResponse, [401, 403, 406, 429, 451, 503].contains(h.statusCode) {
            // some ask to prove one is not a machine: that page is worth seeing
            refusal = true
        } else if r.isForMainFrame {
            refusal = false
        }
        return r.canShowMIMEType ? .allow : .cancel
    }
    private var refusal = false

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) {
        asked = .now
        took = nil
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        if let t = asked { took = t.duration(to: .now) / .seconds(1) }
        phase = refusal ? .refused : .shown
        if refusal { return }
        snap()
        // what comes a little later
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.snap() }
    }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        // no need to wait for the last picture of the page
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, phase == .loading, !refusal else { return }
            phase = .shown
            snap()
        }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { fails(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { fails(e) }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { phase = .failed }
    private func fails(_ e: Error) {
        let c = (e as NSError).code
        // stopped to go elsewhere, or a file that is not shown
        if c == NSURLErrorCancelled || c == 102 { return }
        phase = .failed
    }

    /// A link that wants another window opens in this one.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { go(u) }
        return nil
    }
    func webView(_ w: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type t: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}

/// While a site is on its way: the dots of the maps, and a ring of light that goes out from the middle.
struct DotWave: View {
    let big: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            let now = t.date.timeIntervalSinceReferenceDate
            Canvas(opaque: true) { g, size in
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                let gap: CGFloat = big ? 14 : 9, r: CGFloat = big ? 1.3 : 1
                let nx = Int(size.width / 2 / gap), ny = Int(size.height / 2 / gap)
                let far = hypot(size.width, size.height) / 2, width = far * 0.22
                // a little further than the corners, so that it starts again unseen
                let at = CGFloat((now / (big ? 2.6 : 2.1)).truncatingRemainder(dividingBy: 1)) * (far + 2 * width) - width
                // dots of the same light are drawn at once
                var paths = [Path](repeating: Path(), count: 10)
                for j in -ny...ny {
                    for i in -nx...nx {
                        let x = CGFloat(i) * gap, y = CGFloat(j) * gap
                        let light = still ? 0.5 + 0.5 * sin(now * 1.6) : max(0, 1 - abs(hypot(x, y) - at) / width)
                        let k = Int((light * light * (3 - 2 * light) * 9).rounded()), s = r * (1 + 0.35 * CGFloat(k) / 9)
                        paths[k].addEllipse(in: CGRect(x: size.width / 2 + x - s, y: size.height / 2 + y - s, width: s * 2, height: s * 2))
                    }
                }
                for (k, p) in paths.enumerated() { g.fill(p, with: .color(.white.opacity(0.14 + 0.76 * Double(k) / 9))) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Connexion par Tor…"))
    }
}

/// What is said when there is nothing to see.
private struct SiteState: View {
    @ObservedObject var site: Site
    let big: Bool

    var body: some View {
        let points: CGFloat = big ? 13 : 9.5
        VStack(spacing: big ? 12 : 7) {
            switch site.phase {
            case .tor, .loading, .shown:
                EmptyView()
            case .refused, .failed:
                Text(site.phase == .refused ? tr("Ce site refuse les visites par Tor.") : tr("Ce site n'a pas répondu par Tor.")).multilineTextAlignment(.center)
                HStack(spacing: 6) {
                    Button(action: site.start) {
                        Text("Réessayer").fontWeight(.semibold).foregroundColor(HushTheme.text).padding(.horizontal, big ? 14 : 9).frame(height: big ? 30 : 20)
                            .contentShape(Capsule()).floating(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .font(.system(size: points))
        .foregroundColor(HushTheme.secondary)
        .padding(10)
    }
}

/// The site at the top of its card.
struct SitePreview: View {
    @ObservedObject var site: Site
    let size: CGSize

    var body: some View {
        ZStack {
            Color.black
            if let i = site.picture, site.phase != .refused, site.phase != .failed {
                Image(nsImage: i).resizable().aspectRatio(contentMode: .fill).frame(width: size.width, height: size.height, alignment: .top).clipped()
            } else {
                if site.phase == .refused || site.phase == .failed { SiteState(site: site, big: false) } else { DotWave(big: false) }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityLabel(Text(verbatim: site.link.short))
    }
}

/// The site itself: its links, its fields, back, forward, and where one is.
struct SiteWindow: View {
    @ObservedObject var site: Site
    var beside: (left: CGFloat, right: CGFloat) = (0, 0)
    var margin: CGFloat = 36
    let close: () -> Void
    @State private var typed = ""
    @FocusState private var typing: Bool
    @State var path = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous)
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    GraphBarButton(symbol: "chevron.left", help: tr("Page précédente")) { site.web?.goBack() }.disabled(!site.canBack).opacity(site.canBack ? 1 : 0.35)
                    GraphBarButton(symbol: "chevron.right", help: tr("Page suivante")) { site.web?.goForward() }.disabled(!site.canForward).opacity(site.canForward ? 1 : 0.35)
                    GraphBarButton(symbol: site.loading ? "xmark" : "arrow.clockwise", help: site.loading ? tr("Arrêter") : tr("Recharger")) { if site.loading { site.web?.stopLoading() } else { site.web?.reload() } }
                    TextField("https://…", text: $typed)
                        .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundColor(HushTheme.text)
                        .focused($typing)
                        .onSubmit {
                            if let l = WebLink(typed, free: true) { site.go(l.url) }
                            typing = false
                        }
                        .padding(.horizontal, 12).frame(height: 30)
                        .floating(Capsule())
                    Button { withAnimation(HushMotion.snap) { path.toggle() } } label: {
                        HStack(spacing: 5) {
                            OnionMark(size: 13, color: path ? HushTheme.text : HushTheme.secondary)
                            Text("Par Tor").font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(path ? HushTheme.text : HushTheme.secondary).padding(.horizontal, 10).frame(height: 30).fixedSize()
                        .background(Capsule().fill(Color.white.opacity(path ? 0.12 : 0)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(tr("Voir le chemin par Tor"))
                    GraphBarButton(symbol: "xmark", help: tr("Fermer"), action: close)
                }
                .padding(.horizontal, 10).frame(height: 48)
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.75)
                ZStack {
                    Color.black
                    if let w = site.web, site.phase == .shown || site.phase == .loading { WebHolder(web: w) }
                    if site.phase != .shown, site.picture == nil || site.phase != .loading { if site.phase == .refused || site.phase == .failed { SiteState(site: site, big: true).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black) } else { DotWave(big: true) } }
                }
                .overlay(alignment: .topTrailing) {
                    if path { SitePath(site: site).padding(10).transition(.opacity) }
                }
            }
            .background(Color.black)
            .clipShape(shape)
            .overlay(shape.strokeBorder(HushTheme.edge, lineWidth: 1).allowsHitTesting(false))
            .frame(maxWidth: 1240, maxHeight: 860)
            .padding(margin)
            .padding(.leading, beside.left)
            .padding(.trailing, beside.right)
        }
        .onChange(of: site.address, initial: true) { _, u in if !typing { typed = u.absoluteString } }
        .onDisappear { site.snap() }
        .transition(.opacity)
    }
}

/// The way to the site: each relay, where it is, and how long it takes. Timed again while it is open.
struct SitePath: View {
    @ObservedObject var site: Site
    @State private var way: Site.Way?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Le chemin par Tor").font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.text).padding(14)
            PanelLine()
            if let way {
                let onion = way.host.hasSuffix(".onion")
                VStack(alignment: .leading, spacing: 0) {
                    TorStep(title: tr("Toi"), role: tr("ce Mac"), dot: HushTheme.text)
                    ForEach(Array(way.hops.enumerated()), id: \.offset) { i, h in
                        TorStep(title: "\(TorRoutes.flag(h.country)) \(h.nickname)", role: role(i, way.hops.count, h, onion))
                    }
                    if onion { TorStep(title: tr("3 relais cachés"), role: tr("choisis par le site"), dot: HushTheme.muted, dashed: true) }
                    TorStep(title: way.host, role: onion ? tr("il ne sait pas d'où tu viens") : tr("il ne voit que la sortie"), dot: HushTheme.text, last: true)
                }
                .padding(14)
                PanelLine()
                VStack(spacing: 7) {
                    time(tr("Aller-retour dans Tor"), way.trip.map { "\($0) ms" })
                    time(tr("Réponse du site"), "\(way.reached) ms")
                    time(tr("Page affichée en"), site.took.map { "\($0.formatted(.number.precision(.fractionLength(1)).locale(appLocale))) s" })
                }
                .padding(14)
            } else {
                DotWave(big: false).frame(height: 150)
            }
        }
        .frame(width: 290)
        .floatingPanel()
        .clipShape(RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous))
        .task(id: site.address.host()) {
            while !Task.isCancelled {
                if let w = await site.way() { way = w }
                try? await Task.sleep(for: .seconds(way == nil ? 1 : 5))
            }
        }
    }

    private func role(_ i: Int, _ n: Int, _ h: TorInfo.Hop, _ onion: Bool) -> String {
        let kind = i == 0 ? tr("entrée") : i < n - 1 ? tr("milieu") : onion ? tr("point de rendez-vous") : tr("sortie")
        let country = h.country.flatMap { appLocale.localizedString(forRegionCode: $0.uppercased()) }
        let owner = h.address.flatMap { IPBook.look($0)?.found?.network?.name }
        let first = [kind, country, h.address].compactMap { $0 }.joined(separator: " · ")
        return owner.map { first + "\n" + $0 } ?? first
    }

    private func time(_ name: String, _ value: String?) -> some View {
        HStack {
            Text(verbatim: name).foregroundColor(HushTheme.secondary)
            Spacer()
            Text(verbatim: value ?? "–").foregroundColor(HushTheme.text).monospacedDigit()
        }
        .font(.system(size: 11.5))
    }
}

private struct WebHolder: NSViewRepresentable {
    let web: WKWebView

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        put(v)
        return v
    }
    func updateNSView(_ v: NSView, context: Context) { if web.superview !== v { put(v) } }
    private func put(_ v: NSView) {
        v.subviews.forEach { $0.removeFromSuperview() }
        web.frame = v.bounds
        web.autoresizingMask = [.width, .height]
        v.addSubview(web)
    }
}

// MARK: - The public registers

/// Who an IP address was given to, as the public registers say it (RDAP). Asked through Tor only, and never of the address itself.
enum Registers {
    struct Answer: Sendable {
        var facts: [Field] = []
        var relay = false
    }
    private struct Relay: Decodable, Sendable { let relay: Bool; let names: [String] }
    struct Trouble: Error {}

    @MainActor static func ask(_ ip: String, _ store: VaultStore) async throws -> Answer {
        guard let handle = store.handle, IPBook.look(ip)?.isPublic == true else { throw Trouble() }
        var p = try await store.passage(), n = 0
        while p.tor.state != "ready" {
            n += 1
            if p.tor.state == "failed" || n > 180 { throw Trouble() }
            try await Task.sleep(for: .milliseconds(500))
            p = try await store.passage()
        }
        guard let safe = ip.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: ".:"))), let u = URL(string: "https://rdap.arin.net/registry/ip/\(safe)") else { throw Trouble() }
        // the first one sends to the register that knows
        async let relay: Relay? = try? handle.getInBackground("web_ip", ["ip": ip])
        var found: [String: Any]?
        // a relay at the end of a path may be refused, or slow: another one is tried. Each name has a path of its own
        for _ in 0..<3 where found == nil {
            try Task.checkCancellation()
            let c = URLSessionConfiguration.ephemeral
            c.proxyConfigurations = [p.proxy(UUID().uuidString)]
            c.timeoutIntervalForRequest = 20
            c.httpAdditionalHeaders = ["Accept": "application/rdap+json", "User-Agent": "Mozilla/5.0", "Accept-Language": "en"]
            let session = URLSession(configuration: c)
            defer { session.invalidateAndCancel() }
            guard let (data, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { continue }
            found = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let found else { throw Trouble() }
        var a = read(found)
        if let t = await relay {
            a.relay = t.relay
            if !t.names.isEmpty { a.facts.append(Field(name: tr("Nom DNS"), value: t.names.prefix(2).joined(separator: ", "))) }
        }
        return a
    }

    static func read(_ d: [String: Any]) -> Answer {
        var a = Answer()
        let add = { (n: String, v: String?) in if let v, !v.isEmpty { a.facts.append(Field(name: n, value: String(v.prefix(120)))) } }
        func all(_ e: [[String: Any]]) -> [[String: Any]] { e.flatMap { [$0] + all($0["entities"] as? [[String: Any]] ?? []) } }
        let people = all(d["entities"] as? [[String: Any]] ?? [])
        func card(_ role: String, _ key: String) -> String? {
            for p in people where (p["roles"] as? [String] ?? []).contains(role) {
                for l in (p["vcardArray"] as? [Any])?.last as? [[Any]] ?? [] where l.count > 3 && l[0] as? String == key { if let v = l[3] as? String, !v.isEmpty { return v } }
            }
            return nil
        }
        add(tr("Propriétaire"), card("registrant", "fn") ?? d["name"] as? String)
        if let l = d["startAddress"] as? String, let h = d["endAddress"] as? String { add(tr("Plage"), "\(l) – \(h)") }
        add(tr("Contact pour les abus"), card("abuse", "email"))
        let days = (d["events"] as? [[String: Any]] ?? []).first { $0["eventAction"] as? String == "registration" }?["eventDate"] as? String
        add(tr("Enregistrée le"), days.flatMap { ISO8601DateFormatter().date(from: $0) }?.formatted(.dateTime.locale(appLocale).day().month(.wide).year()))
        return a
    }
}
