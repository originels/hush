import Foundation

/// A web address found in a detail, on any site: whose page it is, and how to show it in a small space.
struct WebLink: Hashable {
    let url: URL
    /// The service, when it is a known one. It never changes a detail's name or icon.
    let service: String?
    /// The part of the host someone owns: « evil.ru » for « xbox.com.evil.ru ».
    let site: String
    /// « twitch.tv/finalsky », « forum.net/u/finalsky ».
    let short: String
    /// « /finalsky »: enough beside a detail named after the service.
    let page: String

    /// Only http and https are ever opened. A bare address (« alexm.com ») counts when `expected`: the detail is
    /// one that holds addresses. When `free` (a detail that may hold anything), it needs a real ending, so that neither
    /// « facture.pdf » nor « alex.martin » is a link. Otherwise it needs a known service, a path or « www. ».
    init?(_ text: String, expected: Bool = false, free: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        let lower = t.lowercased(), full = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        if !full {
            guard lower.range(of: "^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,24}(:[0-9]{1,5})?([/?#].*)?$", options: .regularExpression) != nil else { return nil }
        }
        guard let u = URL(string: full ? t : "https://" + t), var host = u.host(percentEncoded: false)?.lowercased(), host.contains("."),
              // the usual browser cannot open an onion address, and would tell the DNS about it
              !host.hasSuffix(".onion") else { return nil }
        let brand = Self.brand(host: host, path: u.path)
        guard full || expected || brand != nil || t.contains("/") || lower.hasPrefix("www.") || free && Self.real(host) else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        url = u
        service = brand?.name
        var rest = u.path
        while rest.hasSuffix("/") { rest.removeLast() }
        if let q = u.query(percentEncoded: false), !q.isEmpty { rest += "?" + q }
        // no invisible character may disguise the address
        rest.unicodeScalars.removeAll { [.control, .format].contains($0.properties.generalCategory) }
        site = Self.site(of: host)
        // a port or an anchor may be all that tells two pages of a small site apart
        if brand == nil, let f = u.fragment(percentEncoded: true), !f.isEmpty { rest += "#" + f }
        let shown = host + (brand == nil ? u.port.map { ":\($0)" } ?? "" : "")
        short = shown + rest
        page = rest.isEmpty ? short : rest
    }

    /// « bbc.co.uk » for « news.bbc.co.uk », « forum.net » for « www2.forum.net ».
    private static func site(of host: String) -> String {
        let p = host.split(separator: ".")
        guard p.count > 2, !p.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return host }
        let two = p[p.count - 1].count == 2 && ["co", "com", "net", "org", "gov", "gouv", "gob", "edu", "ac", "asso", "or", "ne", "go", "nom"].contains(p[p.count - 2])
        return p.suffix(two ? 3 : 2).joined(separator: ".")
    }

    /// Whether a bare name ends like a site: a country, or one of the usual endings; never like a file (« notes.md », « run.sh »).
    private static func real(_ host: String) -> Bool {
        guard let end = host.split(separator: ".").last.map(String.init) else { return false }
        return endings.contains(end) || countries.contains(end) && !["md", "sh", "py", "rs", "pl", "ps", "so", "cc", "ai"].contains(end)
    }

    private static let countries = Set(Locale.Region.isoRegions.map { $0.identifier.lowercased() }.filter { $0.count == 2 } + ["uk", "eu", "su"])
    private static let endings: Set = ["com", "net", "org", "info", "biz", "edu", "gov", "mil", "int", "xyz", "online", "site", "website", "web", "shop", "store", "blog",
                                       "dev", "tech", "cloud", "live", "stream", "club", "top", "fun", "space", "pro", "link", "page", "wiki", "news", "media", "games", "social",
                                       "chat", "forum", "community", "world", "life", "agency", "studio", "design", "art", "email", "network", "digital", "group", "team", "bio",
                                       "icu", "vip", "work", "today", "center", "company", "cat", "paris", "bzh", "alsace", "corsica", "moe", "lol", "red", "one"]

    /// The service of a host: the host itself, then what it is a part of (« play.xbox.com », « xbox.com »).
    private static func brand(host: String, path: String) -> (name: String, logo: String)? {
        var parts = host.split(separator: ".")[...]
        while parts.count > 1 {
            if let logo = hosts[parts.joined(separator: ".")] {
                let real = logo == "google" && path.hasPrefix("/maps") ? "googlemaps" : logo
                return Brands.all.first { $0.logo == real }
            }
            parts = parts.dropFirst()
        }
        return nil
    }

    private static let hosts: [String: String] = {
        var d: [String: String] = [:]
        for b in Brands.all where sites[b.logo] == nil { d[b.logo + ".com"] = b.logo }
        for (logo, list) in sites { for h in list.split(separator: " ") { d[String(h)] = logo } }
        return d
    }()

    /// The addresses of the services that are not simply « name.com ».
    private static let sites: [String: String] = [
        "myanimelist": "myanimelist.net", "wakanim": "wakanim.tv", "adn": "animationdigitalnetwork.com animationdigitalnetwork.fr",
        "kitsu": "kitsu.app kitsu.io", "shikimori": "shikimori.one shikimori.me", "animeplanet": "anime-planet.com",
        "mangadex": "mangadex.org", "webtoon": "webtoons.com", "hbomax": "max.com hbomax.com", "appletv": "tv.apple.com",
        "canalplus": "canalplus.com mycanal.fr", "tf1plus": "tf1.fr", "francetv": "france.tv", "arte": "arte.tv", "molotov": "molotov.tv",
        "tubi": "tubitv.com", "fubo": "fubo.tv", "sky": "sky.com", "rtl": "rtl.de rtl.fr", "zdf": "zdf.de", "bbciplayer": "",
        "itvx": "itv.com", "nebula": "nebula.tv", "niconico": "nicovideo.jp nico.ms", "jellyfin": "jellyfin.org", "emby": "emby.media",
        "kodi": "kodi.tv", "allocine": "allocine.fr", "kinopoisk": "kinopoisk.ru", "youtubemusic": "music.youtube.com",
        "iheartradio": "iheart.com", "applepodcasts": "podcasts.apple.com", "overcast": "overcast.fm", "castbox": "castbox.fm",
        "audible": "audible.com audible.fr audible.de audible.co.uk", "leboncoin": "leboncoin.fr",
        "rakuten": "rakuten.com rakuten.tv rakuten.co.jp",
        "instagram": "instagram.com instagr.am", "x": "x.com twitter.com t.co", "facebook": "facebook.com fb.com fb.me",
        "discord": "discord.com discord.gg discordapp.com", "telegram": "t.me telegram.me telegram.org", "linkedin": "linkedin.com lnkd.in",
        "reddit": "reddit.com redd.it", "threads": "threads.net threads.com", "bluesky": "bsky.app",
        "mastodon": "mastodon.social mastodon.online joinmastodon.org",
        "pinterest": "pinterest.com pinterest.fr pinterest.de pinterest.es pinterest.co.uk pin.it", "bereal": "bereal.com bere.al",
        "vk": "vk.com vk.ru", "odnoklassniki": "ok.ru", "sinaweibo": "weibo.com weibo.cn", "lemmy": "lemmy.world lemmy.ml join-lemmy.org",
        "pixelfed": "pixelfed.social pixelfed.org", "diaspora": "diasporafoundation.org", "ello": "ello.co",
        "clubhouse": "clubhouse.com joinclubhouse.com", "whatsapp": "whatsapp.com wa.me", "signal": "signal.org signal.me signal.group",
        "messenger": "messenger.com m.me", "imessage": "", "line": "line.me", "wechat": "wechat.com weixin.qq.com", "tencentqq": "qq.com",
        "kakaotalk": "kakao.com", "zalo": "zalo.me", "microsoftteams": "teams.microsoft.com teams.live.com", "zoom": "zoom.us zoom.com",
        "googlemeet": "meet.google.com", "googlechat": "chat.google.com", "matrix": "matrix.org matrix.to", "element": "element.io",
        "session": "getsession.org", "simplex": "simplex.chat", "threema": "threema.ch threema.id", "xmpp": "xmpp.org",
        "keybase": "keybase.io", "mumble": "mumble.info", "guilded": "guilded.gg", "revoltdotchat": "revolt.chat",
        "rocketdotchat": "rocket.chat", "zulip": "zulip.com zulipchat.com", "jitsi": "jitsi.org meet.jit.si",
        "youtube": "youtube.com youtu.be", "twitch": "twitch.tv", "dailymotion": "dailymotion.com dai.ly",
        "bilibili": "bilibili.com b23.tv", "peertube": "joinpeertube.org", "caffeine": "caffeine.tv", "obsstudio": "obsproject.com",
        "plex": "plex.tv", "trakt": "trakt.tv", "letterboxd": "letterboxd.com boxd.it", "anilist": "anilist.co", "kofi": "ko-fi.com",
        "boosty": "boosty.to", "afdian": "afdian.com afdian.net", "applemusic": "music.apple.com", "lastdotfm": "last.fm",
        // the players' pages are on sites of their own: PlayStation has no public ones
        "playstation": "playstation.com psntools.com psnprofiles.com",
        "steam": "steamcommunity.com steampowered.com s.team", "nintendoswitch": "", "battledotnet": "battle.net blizzard.com",
        "minecraft": "minecraft.net", "valorant": "playvalorant.com", "counterstrike": "counter-strike.net", "osu": "osu.ppy.sh",
        "squareenix": "square-enix.com", "gogdotcom": "gog.com", "itchdotio": "itch.io", "retroachievements": "retroachievements.org",
        "chessdotcom": "chess.com", "lichess": "lichess.org", "sourceforge": "sourceforge.net", "bitbucket": "bitbucket.org",
        "codeberg": "codeberg.org", "gitea": "gitea.com gitea.io", "ycombinator": "news.ycombinator.com", "devdotto": "dev.to",
        "huggingface": "huggingface.co", "npm": "npmjs.com", "pypi": "pypi.org", "docker": "hub.docker.com docker.com",
        "codepen": "codepen.io", "jsfiddle": "jsfiddle.net", "hackaday": "hackaday.com hackaday.io",
        "hackthebox": "hackthebox.com hackthebox.eu", "paypal": "paypal.com paypal.me", "cashapp": "cash.app", "zelle": "zellepay.com",
        "applepay": "", "googlepay": "pay.google.com", "opensea": "opensea.io", "bitcoin": "bitcoin.org", "ethereum": "ethereum.org",
        "monero": "getmonero.org", "litecoin": "litecoin.org litecoin.com", "tether": "tether.to", "bnbchain": "bnbchain.org",
        // a coin named like an everyday word has no site of its own here: « flow.com » is not always Flow
        "usdc": "", "bnb": "", "tron": "tron.network tronscan.org", "toncoin": "ton.org tonscan.org tonviewer.com", "dai": "makerdao.com",
        "avalanche": "avax.network snowtrace.io", "polygon": "polygon.technology polygonscan.com", "chainlink": "chain.link",
        "bitcoincash": "bitcoincash.org", "bitcoinsv": "", "bitcoingold": "", "ethereumclassic": "ethereumclassic.org",
        "stellar": "stellar.org", "shibainu": "", "pepe": "", "sui": "sui.io", "aptos": "aptosfoundation.org", "near": "near.org",
        "arbitrum": "arbitrum.io arbiscan.io", "optimism": "optimism.io", "basechain": "base.org basescan.org",
        "cosmoshub": "cosmos.network", "algorand": "algorand.co", "internetcomputer": "internetcomputer.org", "filecoin": "filecoin.io",
        "vechain": "vechain.org", "kaspa": "kaspa.org", "multiversx": "", "hyperliquid": "hyperliquid.xyz", "fantom": "", "sonic": "",
        "cronos": "", "celestia": "", "sei": "", "injective": "", "starknet": "starknet.io", "zksync": "zksync.io", "mantle": "",
        "linea": "", "stacks": "", "immutable": "", "thorchain": "", "kusama": "", "terraclassic": "", "eos": "", "neo": "", "iota": "",
        "nano": "", "qtum": "", "zilliqa": "", "waves": "", "harmony": "", "celo": "", "flow": "", "mina": "", "arweave": "", "theta": "",
        "helium": "", "ontology": "", "iconchain": "", "lisk": "", "nem": "", "siacoin": "", "firo": "", "beam": "", "grin": "",
        "piratechain": "", "dero": "", "horizen": "", "secretnetwork": "", "oasis": "", "pivx": "", "verge": "", "decred": "",
        "digibyte": "", "ravencoin": "", "komodo": "", "electroneum": "", "bytecoin": "", "vertcoin": "", "namecoin": "", "peercoin": "",
        "uniswap": "uniswap.org", "maker": "", "lido": "lido.fi", "pancakeswap": "pancakeswap.finance", "compound": "", "synthetix": "",
        "sushiswap": "", "1inch": "1inch.io", "thegraph": "", "quant": "", "ens": "ens.domains", "jupiter": "jup.ag", "pyth": "",
        "raydium": "raydium.io", "dydx": "dydx.exchange", "wrappedbitcoin": "", "trueusd": "", "pyusd": "", "fdusd": "", "usde": "",
        "eurc": "", "paxgold": "", "tethergold": "", "decentraland": "decentraland.org", "thesandbox": "sandbox.game", "axieinfinity": "",
        "apecoin": "", "gala": "", "chiliz": "", "basicattentiontoken": "", "fetchai": "", "worldcoin": "", "metamask": "metamask.io",
        "phantom": "phantom.com phantom.app", "trezor": "trezor.io", "atomicwallet": "atomicwallet.io", "rabby": "rabby.io",
        "rainbow": "rainbow.me", "safewallet": "safe.global", "argentwallet": "argent.xyz", "zerion": "zerion.io", "imtoken": "token.im",
        "tokenpocket": "tokenpocket.pro", "coin98": "", "backpack": "backpack.app", "keplr": "keplr.app", "bitbox": "bitbox.swiss",
        "walletconnect": "walletconnect.com walletconnect.network", "blockchaindotcom": "blockchain.com", "gateio": "gate.io gate.com",
        "cryptodotcom": "crypto.com", "geminiexchange": "gemini.com", "bitstamp": "bitstamp.net",
        "xrp": "xrpl.org", "cardano": "cardano.org", "polkadot": "polkadot.com polkadot.network", "dash": "dash.org", "zcash": "z.cash",
        "amazon": "amazon.com amazon.fr amazon.de amazon.es amazon.it amazon.ca amazon.co.uk amazon.co.jp amzn.to amzn.eu",
        "ebay": "ebay.com ebay.fr ebay.de ebay.es ebay.it ebay.co.uk",
        "vinted": "vinted.com vinted.fr vinted.de vinted.es vinted.it vinted.be vinted.co.uk",
        "airbnb": "airbnb.com airbnb.fr airbnb.co.uk", "bookingdotcom": "booking.com",
        "tripadvisor": "tripadvisor.com tripadvisor.fr tripadvisor.co.uk", "deliveroo": "deliveroo.com deliveroo.fr deliveroo.co.uk",
        "justeat": "just-eat.com just-eat.fr just-eat.co.uk", "gmail": "gmail.com mail.google.com",
        "microsoftoutlook": "outlook.com outlook.live.com outlook.office.com", "protonmail": "proton.me protonmail.com",
        "tutanota": "tuta.com tutanota.com", "google": "google.com google.fr goo.gl", "googlemaps": "maps.google.com maps.app.goo.gl",
        "googledrive": "drive.google.com docs.google.com", "mega": "mega.nz mega.io", "dropbox": "dropbox.com db.tt",
        "notion": "notion.so notion.site notion.com", "wordpress": "wordpress.com wordpress.org", "blogger": "blogger.com blogspot.com",
        "ghost": "ghost.org ghost.io", "linktree": "linktr.ee", "carrd": "carrd.co", "aboutdotme": "about.me", "malt": "malt.fr malt.com",
        "glassdoor": "glassdoor.com glassdoor.fr", "angellist": "angel.co wellfound.com", "researchgate": "researchgate.net",
        "googlescholar": "scholar.google.com scholar.google.fr", "orcid": "orcid.org", "academia": "academia.edu", "zotero": "zotero.org",
        "behance": "behance.net", "komoot": "komoot.com komoot.de", "geocaching": "geocaching.com coord.info", "wikipedia": "wikipedia.org",
        "internetarchive": "archive.org",
    ]
}
