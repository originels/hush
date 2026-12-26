import WebKit

/// What a site seen in Hush cannot do: remember, recognise this Mac, tell others, or reach what is around it.
/// It goes with the door (hush-net/src/passage.rs), by which everything goes through Tor.
enum SiteGuard {
    /// Those that follow people from one site to another.
    static let followers = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com", "googletagmanager.com", "googletagservices.com",
        "adservice.google.com", "facebook.net", "connect.facebook.com", "amazon-adsystem.com", "bat.bing.com", "clarity.ms", "ads.linkedin.com", "snap.licdn.com",
        "analytics.twitter.com", "static.ads-twitter.com", "ads-twitter.com", "analytics.tiktok.com", "ct.pinterest.com", "tr.snapchat.com", "sc-static.net",
        "hotjar.com", "hotjar.io", "mixpanel.com", "segment.com", "segment.io", "amplitude.com", "fullstory.com", "mouseflow.com", "crazyegg.com", "heap.io", "heapanalytics.com",
        "luckyorange.com", "inspectlet.com", "smartlook.com", "logrocket.com", "lr-ingest.io", "quantserve.com", "quantcount.com", "scorecardresearch.com", "chartbeat.com", "chartbeat.net",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "adnxs.com", "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com", "smartadserver.com",
        "adform.net", "adsrvr.org", "demdex.net", "omtrdc.net", "everesttech.net", "bluekai.com", "krxd.net", "agkn.com", "mathtag.com", "rlcdn.com", "id5-sync.com", "3lift.com", "sharethrough.com",
        "media.net", "moatads.com", "adsafeprotected.com", "doubleverify.com", "branch.io", "appsflyer.com", "adjust.com", "newrelic.com", "nr-data.net", "bugsnag.com", "browser.sentry-cdn.com",
        "permutive.com", "xiti.com", "at-internet.com", "mc.yandex.ru", "top-fwz1.mail.ru", "hs-analytics.net", "hsadspixel.net", "marketo.net", "pardot.com", "matheranalytics.com", "fingerprint.com", "fpjs.io", "threatmetrix.com",
    ]

    /// What this Mac and its network answer to, and no site needs.
    private static let near = [
        #"^[a-z]+://([^/:]*\.)?localhost\.?[:/]"#, #"^[a-z]+://[^/:]*\.local[:/]"#, #"^[a-z]+://127\.[0-9]"#, #"^[a-z]+://0\.[0-9]"#, #"^[a-z]+://10\.[0-9]+\.[0-9]+\.[0-9]+[:/]"#,
        #"^[a-z]+://192\.168\."#, #"^[a-z]+://169\.254\."#, #"^[a-z]+://172\.1[6-9]\."#, #"^[a-z]+://172\.2[0-9]\."#, #"^[a-z]+://172\.3[01]\."#, #"^[a-z]+://\["#,
    ]

    /// Whether an address leads to this Mac or to what is around it. The system does not go by Tor to reach this Mac:
    /// such an address is never even tried.
    static func isNear(_ u: URL) -> Bool {
        guard let h = u.host()?.lowercased(), !h.isEmpty else { return false }
        let whole = "http://\(h)/"
        return h.contains(":") || !h.contains(".") || h.hasSuffix(".localhost") || h.hasSuffix(".localhost.") || near.contains { whole.range(of: $0, options: .regularExpression) != nil }
    }

    static let rules: String = {
        func rule(_ filter: String, _ action: String, _ more: [String: Any] = [:]) -> [String: Any] {
            ["trigger": ["url-filter": filter].merging(more) { a, _ in a }, "action": ["type": action]]
        }
        // the last relay can read and change what is not encrypted; an onion address is already
        var all = [rule("^http://", "make-https"), rule(#"^http://[^/:]*\.onion[:/]"#, "ignore-previous-rules")]
        all.append(rule(".*", "block-cookies", ["load-type": ["third-party"]]))
        all.append(rule(".*", "block", ["resource-type": ["media", "ping"]]))
        all += near.map { rule($0, "block") }
        all += followers.map { rule("^[a-z]+://([^/:]*\\.)?" + $0.replacingOccurrences(of: ".", with: "\\.") + "[:/]", "block", ["load-type": ["third-party"]]) }
        return String(data: (try? JSONSerialization.data(withJSONObject: all)) ?? Data(), encoding: .utf8) ?? ""
    }()

    /// While a site is there, what the system says for it speaks English: it would tell the language of this Mac with each
    /// picture and script. Hush's own texts do not go by this (Shown), and nothing is written.
    @MainActor static var open = 0 {
        didSet {
            guard (open > 0) != (oldValue > 0) else { return }
            var d = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            if open > 0 {
                before = d["AppleLanguages"]
                d["AppleLanguages"] = ["en-US"]
            } else {
                d["AppleLanguages"] = before
            }
            UserDefaults.standard.setVolatileDomain(d, forName: UserDefaults.argumentDomain)
        }
    }
    @MainActor private static var before: Any?

    /// The parts of an address that only say who sent it, taken away.
    static func clean(_ u: URL) -> URL {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false), let q = c.percentEncodedQueryItems, !q.isEmpty else { return u }
        let kept = q.filter { i in
            let n = i.name.lowercased()
            return !n.hasPrefix("utm_") && !marks.contains(n)
        }
        if kept.count == q.count { return u }
        c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return c.url ?? u
    }
    private static let marks: Set = ["fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "ysclid", "twclid", "ttclid", "li_fat_id", "igshid", "igsh", "mc_cid", "mc_eid",
                                     "_hsenc", "_hsmi", "__hstc", "__hssc", "hsctatracking", "mkt_tok", "vero_id", "oly_anon_id", "oly_enc_id", "s_cid", "_openstat", "wickedid", "rb_clickid", "irclickid"]

    /// Before anything of the page runs: the same answers for everyone, in English and at Greenwich, and nothing by which
    /// two sites could tell that they see the same Mac.
    static let mask = #"""
    (function mask(base) {
      const window = self, page = typeof document !== 'undefined';
      const fix = (o, n, v) => { try { Object.defineProperty(o, n, {get: () => v, configurable: false}) } catch (e) {} };
      const put = (o, n, f) => { try { Object.defineProperty(o, n, {value: f, writable: false, configurable: false}) } catch (e) {} };
      for (const n of ['RTCPeerConnection','webkitRTCPeerConnection','RTCDataChannel','RTCSessionDescription','RTCIceCandidate','WebTransport','PresentationRequest','AudioContext','webkitAudioContext','OfflineAudioContext','webkitOfflineAudioContext','WebGLRenderingContext','WebGL2RenderingContext','GPU','SharedWorker','OffscreenCanvas','Notification','SpeechSynthesisUtterance','ApplePaySession','PaymentRequest','DeviceMotionEvent','DeviceOrientationEvent']) put(window, n, undefined);
      put(window, 'speechSynthesis', undefined);
      const N = Object.getPrototypeOf(navigator);
      fix(N, 'language', 'en-US'); fix(N, 'languages', Object.freeze(['en-US', 'en'])); fix(N, 'hardwareConcurrency', 4); fix(N, 'maxTouchPoints', 0);
      for (const n of ['geolocation','mediaDevices','permissions','serviceWorker','gpu','wakeLock','credentials','clipboard','connection','getGamepads','sendBeacon']) fix(N, n, undefined);
      if (page) {
      // the page only knows the room it has
      for (const [n, v] of [['width', () => innerWidth], ['height', () => innerHeight], ['availWidth', () => innerWidth], ['availHeight', () => innerHeight], ['availLeft', () => 0], ['availTop', () => 0], ['colorDepth', () => 24], ['pixelDepth', () => 24]]) { try { Object.defineProperty(Screen.prototype, n, {get: v, configurable: false}) } catch (e) {} }
      for (const [n, v] of [['screenX', 0], ['screenY', 0], ['screenLeft', 0], ['screenTop', 0], ['devicePixelRatio', 2]]) fix(window, n, v);
      for (const n of ['outerWidth', 'outerHeight']) { try { Object.defineProperty(window, n, {get: () => n === 'outerWidth' ? innerWidth : innerHeight, configurable: false}) } catch (e) {} }

      // a drawing cannot be read back: its smallest details tell one Mac from another
      const C = HTMLCanvasElement.prototype, url = C.toDataURL, blob = C.toBlob, get = C.getContext;
      const blank = c => { const b = document.createElement('canvas'); b.width = c.width; b.height = c.height; return b };
      put(C, 'toDataURL', function (...a) { return url.apply(blank(this), a) });
      put(C, 'toBlob', function (...a) { return blob.apply(blank(this), a) });
      put(C, 'getContext', function (t, ...a) { return /webgl|webgpu/i.test(String(t)) ? null : get.call(this, t, ...a) });
      const D2 = CanvasRenderingContext2D.prototype, data = D2.getImageData;
      put(D2, 'getImageData', function (...a) { const d = data.apply(this, a); d.data.fill(255); return d });
      }

      // the hour of Greenwich
      const Real = Date, P = Real.prototype;
      const bare = s => /\d[T ]\d{1,2}:\d{2}|[A-Za-z]{3}|\//.test(s) && !/(Z|GMT|UTC|[+-]\d{2}:?\d{2})\s*(\(.*\))?$/i.test(s);
      const off = P.getTimezoneOffset, parse = Real.parse;
      const read = s => { const t = parse(s); return bare(String(s)) && !isNaN(t) ? t - off.call(new Real(t)) * 60000 : t };
      for (const n of ['FullYear','Month','Date','Day','Hours','Minutes','Seconds','Milliseconds']) {
        P['get' + n] = P['getUTC' + n];
        if (P['setUTC' + n]) P['set' + n] = P['setUTC' + n];
      }
      P.getTimezoneOffset = function () { return 0 };
      const F = Intl.DateTimeFormat;
      const Fake = function (l, o) { return new F(l === undefined ? 'en-US' : l, Object.assign({}, o, {timeZone: (o && o.timeZone) || 'UTC'})) };
      Fake.prototype = F.prototype; Fake.supportedLocalesOf = F.supportedLocalesOf; F.prototype.constructor = Fake;
      put(Intl, 'DateTimeFormat', Fake);
      for (const n of ['toLocaleString','toLocaleDateString','toLocaleTimeString']) { const f = P[n]; P[n] = function (l, o) { return f.call(this, l === undefined ? 'en-US' : l, Object.assign({}, o, {timeZone: (o && o.timeZone) || 'UTC'})) } }
      const two = n => String(n).padStart(2, '0'), days = ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'], months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
      P.toDateString = function () { return isNaN(this) ? 'Invalid Date' : `${days[this.getUTCDay()]} ${months[this.getUTCMonth()]} ${two(this.getUTCDate())} ${String(this.getUTCFullYear()).padStart(4, '0')}` };
      P.toTimeString = function () { return isNaN(this) ? 'Invalid Date' : `${two(this.getUTCHours())}:${two(this.getUTCMinutes())}:${two(this.getUTCSeconds())} GMT+0000 (Coordinated Universal Time)` };
      P.toString = function () { return isNaN(this) ? 'Invalid Date' : this.toDateString() + ' ' + this.toTimeString() };
      const Masked = function (...a) {
        if (!new.target) return new Real().toString();
        const t = a.length === 0 ? Real.now() : a.length > 1 ? Real.UTC(...a) : typeof a[0] === 'string' ? read(a[0]) : a[0];
        return Reflect.construct(Real, [t], new.target);
      };
      Masked.prototype = P; P.constructor = Masked; Masked.now = Real.now; Masked.UTC = Real.UTC; Masked.parse = read;
      Object.defineProperty(Masked, 'name', {value: 'Date'}); Object.defineProperty(Masked, 'length', {value: 7});
      window.Date = Masked;

      // what a page runs beside itself wears the same mask, or does not run
      const Beside = window.Worker, make = URL.createObjectURL.bind(URL), blobs = new Map();
      if (Beside) {
        put(URL, 'createObjectURL', o => { const u = make(o); if (o instanceof Blob) { blobs.set(u, o); if (blobs.size > 200) blobs.delete(blobs.keys().next().value) } return u });
        const script = (...a) => new Blob(a, {type: 'text/javascript'});
        const Kept = function (u, o) {
          if (!new.target) throw new TypeError("Constructor Worker requires 'new'");
          const at = new URL(u, page ? document.baseURI : base).href, own = blobs.get(at);
          const head = `(${mask})(${JSON.stringify(at)});\n`;
          const body = o && o.type === 'module'
            ? script(`import ${JSON.stringify(make(script(head)))};\nimport ${JSON.stringify(own ? make(own) : at)};`)
            : own ? script(head, own) : script(head, `importScripts(${JSON.stringify(at)});`);
          return Reflect.construct(Beside, [make(body), o], new.target);
        };
        Kept.prototype = Beside.prototype; Object.defineProperty(Kept, 'name', {value: 'Worker'}); Beside.prototype.constructor = Kept;
        put(window, 'Worker', Kept);
      }
      if (!page) {
        // its addresses are those of the script it stands for
        const from = u => { try { return new URL(u, base).href } catch (e) { return u } }, get = window.fetch, load = window.importScripts, open = XMLHttpRequest.prototype.open;
        if (!base.startsWith('blob:') && !base.startsWith('data:')) {
          fix(window, 'location', new URL(base));
          put(window, 'fetch', (u, o) => get(u instanceof Request ? u : from(u), o));
          put(window, 'importScripts', (...a) => load(...a.map(from)));
          XMLHttpRequest.prototype.open = function (m, u, ...a) { return open.call(this, m, from(u), ...(a.length ? a : [true])) };
        }
        return;
      }

      // the next site does not learn which one it is reached from
      const tell = () => { const m = document.createElement('meta'); m.name = 'referrer'; m.content = 'same-origin'; (document.head || document.documentElement).prepend(m) };
      if (document.documentElement) tell(); else new MutationObserver((_, o) => { if (document.documentElement) { o.disconnect(); tell() } }).observe(document, {childList: true});
    })('');
    """#
}

/// The page itself, whose menu has nothing that would leave Hush: no search, translation, sharing or download.
final class SitePage: WKWebView {
    private static let kept: Set = ["WKMenuItemIdentifierCopy", "WKMenuItemIdentifierCopyLink", "WKMenuItemIdentifierCopyImage", "WKMenuItemIdentifierGoBack",
                                    "WKMenuItemIdentifierGoForward", "WKMenuItemIdentifierReload", "WKMenuItemIdentifierOpenLink", "WKMenuItemIdentifierPaste"]

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        menu.items = menu.items.filter { $0.identifier.map { Self.kept.contains($0.rawValue) } ?? false }
        menu.allowsContextMenuPlugIns = false
    }
    /// Nothing for the Services menu either.
    override func validRequestor(forSendType s: NSPasteboard.PasteboardType?, returnType r: NSPasteboard.PasteboardType?) -> Any? { nil }
}
