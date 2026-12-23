import Foundation

/// The networks and services a card can name, by family: each is a type of card and a detail.
/// Their names are the same in every language; their logos are in Resources/logos.
struct BrandFamily: Identifiable {
    let id: String
    let symbol: String
    let label: String
    let brands: [(name: String, logo: String)]
}

enum Brands {
    static let all: [(name: String, logo: String)] = families.flatMap(\.brands)

    static let families: [BrandFamily] = [
        BrandFamily(id: "social", symbol: "bubble.left.and.bubble.right", label: tr("Réseaux sociaux"), brands: [
            ("Instagram", "instagram"), ("TikTok", "tiktok"), ("Snapchat", "snapchat"), ("X (Twitter)", "x"),
            ("Facebook", "facebook"), ("Discord", "discord"), ("Telegram", "telegram"), ("LinkedIn", "linkedin"),
            ("Reddit", "reddit"), ("Threads", "threads"), ("Bluesky", "bluesky"), ("Mastodon", "mastodon"),
            ("Pinterest", "pinterest"), ("Tumblr", "tumblr"), ("BeReal", "bereal"), ("VK", "vk"),
            ("Odnoklassniki", "odnoklassniki"), ("Weibo", "sinaweibo"), ("Xiaohongshu", "xiaohongshu"),
            ("Zhihu", "zhihu"), ("Douban", "douban"), ("Naver", "naver"), ("Quora", "quora"), ("Medium", "medium"),
            ("Substack", "substack"), ("Flickr", "flickr"), ("VSCO", "vsco"), ("Lemmy", "lemmy"),
            ("Pixelfed", "pixelfed"), ("Diaspora", "diaspora"), ("Minds", "minds"), ("Ello", "ello"),
            ("Myspace", "myspace"), ("LiveJournal", "livejournal"), ("Disqus", "disqus"),
            ("Clubhouse", "clubhouse"), ("Nextdoor", "nextdoor"), ("Meetup", "meetup"), ("Foursquare", "foursquare"),
            ("Tinder", "tinder"), ("Badoo", "badoo"), ("OkCupid", "okcupid"),
        ]),
        BrandFamily(id: "chat", symbol: "message", label: tr("Messageries"), brands: [
            ("WhatsApp", "whatsapp"), ("Signal", "signal"), ("Messenger", "messenger"), ("iMessage", "imessage"),
            ("Viber", "viber"), ("LINE", "line"), ("WeChat", "wechat"), ("QQ", "tencentqq"),
            ("KakaoTalk", "kakaotalk"), ("Zalo", "zalo"), ("Skype", "skype"), ("Slack", "slack"),
            ("Microsoft Teams", "microsoftteams"), ("Zoom", "zoom"), ("Google Meet", "googlemeet"),
            ("Google Chat", "googlechat"), ("Matrix", "matrix"), ("Element", "element"), ("Session", "session"),
            ("SimpleX", "simplex"), ("Threema", "threema"), ("Wire", "wire"), ("XMPP", "xmpp"),
            ("Keybase", "keybase"), ("ICQ", "icq"), ("TeamSpeak", "teamspeak"), ("Mumble", "mumble"),
            ("Guilded", "guilded"), ("Revolt", "revoltdotchat"), ("Rocket.Chat", "rocketdotchat"),
            ("Mattermost", "mattermost"), ("Zulip", "zulip"), ("Jitsi", "jitsi"),
        ]),
        BrandFamily(id: "video", symbol: "play.rectangle", label: tr("Vidéo et streaming"), brands: [
            ("YouTube", "youtube"), ("Twitch", "twitch"), ("Kick", "kick"), ("Rumble", "rumble"), ("Vimeo", "vimeo"),
            ("Dailymotion", "dailymotion"), ("Bilibili", "bilibili"), ("Odysee", "odysee"), ("PeerTube", "peertube"),
            ("Caffeine", "caffeine"), ("Streamlabs", "streamlabs"), ("OBS Studio", "obsstudio"),
            ("Netflix", "netflix"), ("Prime Video", "primevideo"), ("Disney+", "disneyplus"), ("Max", "hbomax"),
            ("HBO", "hbo"), ("Hulu", "hulu"), ("Apple TV", "appletv"), ("Paramount+", "paramountplus"),
            ("Canal+", "canalplus"), ("TF1+", "tf1plus"), ("France.tv", "francetv"), ("Arte", "arte"),
            ("Molotov", "molotov"), ("Viki", "viki"), ("MUBI", "mubi"), ("DAZN", "dazn"), ("STARZ", "starz"),
            ("Tubi", "tubi"), ("Roku", "roku"), ("Fubo", "fubo"), ("Sky", "sky"), ("RTL", "rtl"), ("ZDF", "zdf"),
            ("BBC iPlayer", "bbciplayer"), ("ITVX", "itvx"), ("Channel 4", "channel4"), ("Nebula", "nebula"),
            ("Floatplane", "floatplane"), ("TED", "ted"), ("Niconico", "niconico"), ("Kuaishou", "kuaishou"),
            ("Stremio", "stremio"), ("Jellyfin", "jellyfin"), ("Emby", "emby"), ("Kodi", "kodi"), ("Plex", "plex"),
            ("Trakt", "trakt"), ("IMDb", "imdb"), ("AlloCiné", "allocine"), ("SensCritique", "senscritique"),
            ("Rotten Tomatoes", "rottentomatoes"), ("Metacritic", "metacritic"), ("Kinopoisk", "kinopoisk"),
            ("Simkl", "simkl"), ("TV Time", "tvtime"), ("Letterboxd", "letterboxd"), ("OnlyFans", "onlyfans"),
            ("Patreon", "patreon"), ("Ko-fi", "kofi"), ("Buy Me a Coffee", "buymeacoffee"), ("Boosty", "boosty"),
            ("Afdian", "afdian"), ("Liberapay", "liberapay"),
        ]),
        BrandFamily(id: "anime", symbol: "sparkles.tv", label: tr("Anime et manga"), brands: [
            ("Crunchyroll", "crunchyroll"), ("Wakanim", "wakanim"), ("ADN", "adn"), ("Funimation", "funimation"),
            ("HIDIVE", "hidive"), ("MyAnimeList", "myanimelist"), ("AniList", "anilist"), ("Kitsu", "kitsu"),
            ("Shikimori", "shikimori"), ("Anime-Planet", "animeplanet"), ("MangaDex", "mangadex"),
            ("MangaUpdates", "mangaupdates"), ("Webtoon", "webtoon"),
        ]),
        BrandFamily(id: "music", symbol: "music.note", label: tr("Musique"), brands: [
            ("Spotify", "spotify"), ("Apple Music", "applemusic"), ("SoundCloud", "soundcloud"), ("Deezer", "deezer"),
            ("Tidal", "tidal"), ("Bandcamp", "bandcamp"), ("Last.fm", "lastdotfm"), ("Shazam", "shazam"),
            ("Audiomack", "audiomack"), ("Mixcloud", "mixcloud"), ("Beatport", "beatport"), ("Genius", "genius"),
            ("Discogs", "discogs"), ("YouTube Music", "youtubemusic"), ("Qobuz", "qobuz"), ("Pandora", "pandora"),
            ("Napster", "napster"), ("TuneIn", "tunein"), ("iHeartRadio", "iheartradio"),
            ("Apple Podcasts", "applepodcasts"), ("Pocket Casts", "pocketcasts"), ("Overcast", "overcast"),
            ("Castbox", "castbox"), ("Audible", "audible"),
        ]),
        BrandFamily(id: "games", symbol: "gamecontroller", label: tr("Jeux vidéo"), brands: [
            ("PlayStation", "playstation"), ("Xbox", "xbox"), ("Steam", "steam"), ("Nintendo", "nintendo"),
            ("Nintendo Switch", "nintendoswitch"), ("Epic Games", "epicgames"), ("Riot Games", "riotgames"),
            ("Battle.net", "battledotnet"), ("Roblox", "roblox"), ("Minecraft", "minecraft"),
            ("Fortnite", "fortnite"), ("Valorant", "valorant"), ("League of Legends", "leagueoflegends"),
            ("Counter-Strike", "counterstrike"), ("osu!", "osu"), ("EA", "ea"), ("Ubisoft", "ubisoft"),
            ("Rockstar Games", "rockstargames"), ("Activision", "activision"), ("Bungie", "bungie"),
            ("Square Enix", "squareenix"), ("GOG", "gogdotcom"), ("itch.io", "itchdotio"),
            ("Steam Deck", "steamdeck"), ("RetroAchievements", "retroachievements"), ("Faceit", "faceit"),
            ("Chess.com", "chessdotcom"), ("Lichess", "lichess"), ("SEGA", "sega"), ("Konami", "konami"),
            ("BoardGameGeek", "boardgamegeek"),
        ]),
        BrandFamily(id: "dev", symbol: "chevron.left.forwardslash.chevron.right", label: tr("Développement"), brands: [
            ("GitHub", "github"), ("GitLab", "gitlab"), ("Bitbucket", "bitbucket"), ("Codeberg", "codeberg"),
            ("Gitea", "gitea"), ("SourceForge", "sourceforge"), ("Stack Overflow", "stackoverflow"),
            ("Hacker News", "ycombinator"), ("dev.to", "devdotto"), ("Hugging Face", "huggingface"),
            ("Kaggle", "kaggle"), ("npm", "npm"), ("PyPI", "pypi"), ("Docker Hub", "docker"), ("Replit", "replit"),
            ("CodePen", "codepen"), ("JSFiddle", "jsfiddle"), ("Glitch", "glitch"), ("LeetCode", "leetcode"),
            ("Codewars", "codewars"), ("HackerRank", "hackerrank"), ("Codeforces", "codeforces"),
            ("Hackaday", "hackaday"), ("HackerOne", "hackerone"), ("Bugcrowd", "bugcrowd"),
            ("TryHackMe", "tryhackme"), ("Hack The Box", "hackthebox"), ("Product Hunt", "producthunt"),
            ("Pastebin", "pastebin"), ("VirusTotal", "virustotal"), ("Cloudflare", "cloudflare"),
        ]),
        BrandFamily(id: "money", symbol: "creditcard", label: tr("Argent et crypto"), brands: [
            ("PayPal", "paypal"), ("Revolut", "revolut"), ("Wise", "wise"), ("N26", "n26"), ("Monzo", "monzo"),
            ("Cash App", "cashapp"), ("Venmo", "venmo"), ("Zelle", "zelle"), ("Western Union", "westernunion"),
            ("Payoneer", "payoneer"), ("Klarna", "klarna"), ("Stripe", "stripe"), ("Apple Pay", "applepay"),
            ("Google Pay", "googlepay"), ("Alipay", "alipay"), ("Open Collective", "opencollective"),
            ("Binance", "binance"), ("Coinbase", "coinbase"), ("OKX", "okx"), ("KuCoin", "kucoin"),
            ("OpenSea", "opensea"), ("Bitcoin", "bitcoin"), ("Ethereum", "ethereum"), ("Monero", "monero"),
            ("Litecoin", "litecoin"), ("Solana", "solana"), ("Tether", "tether"), ("Dogecoin", "dogecoin"),
            ("BNB Chain", "bnbchain"), ("XRP", "xrp"), ("Cardano", "cardano"), ("Polkadot", "polkadot"),
            ("Dash", "dash"), ("Zcash", "zcash"),
        ]),
        BrandFamily(id: "shop", symbol: "bag", label: tr("Achats et voyages"), brands: [
            ("Amazon", "amazon"), ("eBay", "ebay"), ("Vinted", "vinted"), ("Leboncoin", "leboncoin"),
            ("Rakuten", "rakuten"), ("Etsy", "etsy"), ("AliExpress", "aliexpress"), ("Shopify", "shopify"),
            ("Gumroad", "gumroad"), ("Kickstarter", "kickstarter"), ("Airbnb", "airbnb"),
            ("Booking.com", "bookingdotcom"), ("Tripadvisor", "tripadvisor"), ("Expedia", "expedia"),
            ("Hilton", "hilton"), ("Uber", "uber"), ("Uber Eats", "ubereats"), ("Lyft", "lyft"),
            ("Deliveroo", "deliveroo"), ("DoorDash", "doordash"), ("Just Eat", "justeat"),
            ("Trustpilot", "trustpilot"), ("Eventbrite", "eventbrite"), ("Ticketmaster", "ticketmaster"),
        ]),
        BrandFamily(id: "work", symbol: "briefcase", label: tr("Travail et outils"), brands: [
            ("Gmail", "gmail"), ("Outlook", "microsoftoutlook"), ("Proton Mail", "protonmail"), ("Tuta", "tutanota"),
            ("iCloud", "icloud"), ("Yahoo", "yahoo"), ("Google", "google"), ("Google Maps", "googlemaps"),
            ("Google Drive", "googledrive"), ("Microsoft", "microsoft"), ("Apple", "apple"),
            ("BlackBerry", "blackberry"), ("Baidu", "baidu"), ("Dropbox", "dropbox"), ("MEGA", "mega"),
            ("Box", "box"), ("Nextcloud", "nextcloud"), ("Notion", "notion"), ("Trello", "trello"),
            ("Airtable", "airtable"), ("Evernote", "evernote"), ("Zoho", "zoho"), ("WordPress", "wordpress"),
            ("Blogger", "blogger"), ("Ghost", "ghost"), ("Wix", "wix"), ("Squarespace", "squarespace"),
            ("Gravatar", "gravatar"), ("Linktree", "linktree"), ("Carrd", "carrd"), ("about.me", "aboutdotme"),
            ("Xing", "xing"), ("Malt", "malt"), ("Fiverr", "fiverr"), ("Upwork", "upwork"),
            ("Freelancer", "freelancer"), ("Indeed", "indeed"), ("Glassdoor", "glassdoor"),
            ("Crunchbase", "crunchbase"), ("AngelList", "angellist"), ("ResearchGate", "researchgate"),
            ("Google Scholar", "googlescholar"), ("ORCID", "orcid"), ("Academia", "academia"), ("Zotero", "zotero"),
        ]),
        BrandFamily(id: "fun", symbol: "paintpalette", label: tr("Création et loisirs"), brands: [
            ("Behance", "behance"), ("Dribbble", "dribbble"), ("DeviantArt", "deviantart"),
            ("ArtStation", "artstation"), ("500px", "500px"), ("Unsplash", "unsplash"), ("Figma", "figma"),
            ("Canva", "canva"), ("Adobe", "adobe"), ("Strava", "strava"), ("Garmin", "garmin"), ("Fitbit", "fitbit"),
            ("Komoot", "komoot"), ("Geocaching", "geocaching"), ("Goodreads", "goodreads"), ("Wattpad", "wattpad"),
            ("Untappd", "untappd"), ("Duolingo", "duolingo"), ("Wikipedia", "wikipedia"),
            ("Internet Archive", "internetarchive"),
        ]),
    ]
}
