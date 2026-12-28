<div align="center">

<img src="docs/assets/favicon.svg" width="96" alt="">

# Hush

<img src="https://raw.githubusercontent.com/originels/hush/counters/downloads.svg" alt="Downloads of the app"> <a href="https://hits.sh/github.com/originels/hush/"><img src="https://hits.sh/github.com/originels/hush.svg?label=GitHub%20views&color=6e7681&labelColor=30363d" alt="Views of the project on GitHub"></a>

**Your projects, sealed in one file.**

A free app for open-source research, on macOS, Windows and Linux. Your files, notes and leads sit on
one graph, in an encrypted file that remembers every version. Share it by file or over Tor.

[Website](https://originels.github.io/hush/) · [Mac](https://github.com/originels/hush/releases/latest/download/Hush.dmg) · [Windows](https://github.com/originels/hush/releases/latest/download/Hush-Windows.exe) · [Linux](#linux) · [Français](README.fr.md)

<img src="docs/assets/graph.png" width="860" alt="A project's graph: a username linked to its projects, a website and a file">

</div>

> [!WARNING]
> **Before you rely on it.** Hush is young, and its cryptography has not been checked by an external audit.
> Don't give it data whose leak could put someone in danger. To report a flaw, read [SECURITY.md](SECURITY.md).

Hush stores, links, keeps track of and protects what you find. It never searches on its own: only if you connect an API and
click.

## Install

### Mac

For macOS 15 or later, with Apple silicon:

```bash
curl -fsSL https://originels.github.io/hush/install.sh | bash
```

The [script](docs/install.sh) downloads the latest version, checks its SHA-256 and puts Hush in Applications.

You can also download [Hush.dmg](https://github.com/originels/hush/releases/latest/download/Hush.dmg). Hush is not
signed with an Apple developer certificate, so macOS blocks it the first time: open **System Settings › Privacy &
Security**, then choose **Open Anyway**.

### Windows

For Windows 10 or 11: [Hush-Windows.exe](https://github.com/originels/hush/releases/latest/download/Hush-Windows.exe). It installs for you only, without administrator
rights. Hush is not signed, so Windows may say that it protected your PC: choose **More info**, then **Run anyway**.

### Linux

For Ubuntu 22.04 or later, and other systems with WebKitGTK 4.1:

| | Intel or AMD | ARM |
|---|---|---|
| Debian, Ubuntu | [Hush-Linux-x64.deb](https://github.com/originels/hush/releases/latest/download/Hush-Linux-x64.deb) | [Hush-Linux-arm64.deb](https://github.com/originels/hush/releases/latest/download/Hush-Linux-arm64.deb) |
| Fedora, openSUSE | [Hush-Linux-x64.rpm](https://github.com/originels/hush/releases/latest/download/Hush-Linux-x64.rpm) | [Hush-Linux-arm64.rpm](https://github.com/originels/hush/releases/latest/download/Hush-Linux-arm64.rpm) |

The SHA-256 of every file is in [checksums.txt](https://github.com/originels/hush/releases/latest/download/checksums.txt).

### Updates

Hush asks GitHub for the number of the latest version, downloads it, checks that it is signed with Hush's own key and
installs it when you quit (Linux asks for your password). GitHub sees your IP address, nothing of your projects. You can
turn this off in **Settings › The app**: Hush then only tells you that there is a new version.

## What it does

- **One file.** A `.hush` file holds all your projects: files, folders, images, notes, links and people.
- **A graph.** Every item is a card you can link, move and fill with your own details.
- **A timeline.** The dates of your cards, in order, and the events you add to them.
- **A map.** A globe that becomes a map as you zoom in, down to the street and the door.
- **Places and trips.** Next to an address, a city, a country or a trip on a card, a pin opens its map over the details.
- **A history.** Each change is a version. Compare two, go back, mark the ones that matter.
- **Encrypted by default.** XChaCha20-Poly1305 and Argon2id, with one key per project.
- **Sharing by file.** Send one or more projects, closed by a code. The other person gets their own copy.
- **Working together over Tor.** No server and no sign-up: members' copies talk to each other directly, with roles
  and signed decisions.
- **Ten languages** for the app. The `hush` command only speaks French for now.

Unless you click, the app goes online for three things only: Tor, to sync with the members of a project, and [updates](#updates), both on
by default; and the streets of the map, which come from GitHub if you say yes. You can turn each of them off.

Two more happen only when you click, and only through Tor:

- **Opening a link inside Hush** (Mac only for now). The site sees a Tor relay instead of your IP address, trackers are
  blocked, and nothing is kept once you close it. This is not Tor Browser: some sites break or refuse Tor, and a site
  may still tell that you use Hush. For high risks, use Tor Browser.
- **Completing an IP address.** The public registers are asked who owns the range. The address itself is never contacted.

And one last thing, only if you set it up:

- **Exploration.** You connect an API you use, with your own key, and write your own searches: the link, the boxes to fill
  in, what each part of the answer becomes. Before each search, Hush shows what leaves and to whom. Results only enter the
  project if you pick them, and Hush tells you what is already there. The request goes through Tor, unless you choose a
  direct connection for that service. Your key stays encrypted on your computer: the members of the project do not receive
  it. Hush is not tied to any of these services: follow their rules and the law.

Where an IP address is comes from a directory kept on your computer, without asking anyone. It is an estimate.

<div align="center">

<img src="docs/assets/map.png" width="860" alt="Cartography: a place of the project on the streets of Gibraltar">

<img src="docs/assets/timeline.png" width="860" alt="Chronology: the dates of the project in order, from November to December 1872">

</div>

### Not there yet

- Locking by itself after a while, Touch ID and hardware keys.
- A new project key when a member leaves. Someone excluded receives nothing more, but keeps what they had.

## Build it yourself

On a Mac, you need the Xcode command line tools and [Rust](https://rustup.rs).

```bash
git clone https://github.com/originels/hush.git
cd hush
bash scripts/build_app.sh
open apps/mac/build/Hush.app
```

On Windows 10 or 11, [download the code](https://github.com/originels/hush/archive/refs/heads/main.zip), extract it, then double-click
`builder.bat`. It makes the installer. If a tool is missing (Rust, Node.js, Python or the C++ tools of Visual Studio), it says how to get it.

The first time, the script takes the directory of IP addresses (27 MB) from the releases of this project.

There is also a command, for the terminal:

```bash
cd core
cargo build --release
./target/release/hush new research.hush
./target/release/hush create research.hush "Suspicious host"
./target/release/hush add research.hush "Suspicious host" --entity domain:example.com
./target/release/hush checkpoint research.hush "Suspicious host" -m "first lead"
./target/release/hush log research.hush "Suspicious host"
```

`hush --help` lists the rest, and `cargo test` runs the tests.

## How it is made

| Folder | What is in it |
|---|---|
| `core/crates/hush-core` | the file, its encryption, history, sharing and members, in Rust |
| `core/crates/hush-net` | Tor, with [Arti](https://gitlab.torproject.org/tpo/core/arti) |
| `core/crates/hush-cli` | the `hush` command |
| `core/crates/hush-ffi` | what links the core to the app |
| `apps/mac` | the macOS app, in SwiftUI |
| `apps/windows` | the Windows and Linux app, with [Tauri](https://tauri.app) |
| `streets` | what makes the streets, buildings and addresses of the map |
| `i18n` | the app's translations |
| `docs` | the website and the documents below |

The documents are in French: [the file format](docs/FORMAT.md), so that anyone can review it or read it from another
program, [sharing and sync](docs/SYNC.md), [files and folders](docs/FICHIERS.md), [the app's design](docs/DESIGN.md)
and [ideas](docs/FEATURES.md).

The streets and buildings of the map are in the releases whose name starts with « map », and come from
[OpenStreetMap](https://www.openstreetmap.org/copyright) (ODbL). [streets](streets) makes them.
[IP Geolocation by DB-IP](https://db-ip.com) (CC BY 4.0).

## Responsible use

Hush is for journalism, research, fact checking and defending rights. It is not made to watch, track or harass
anyone. Follow the law where you live, and respect the privacy of the people who appear in your projects.

## Licence

[Apache-2.0](LICENSE). The libraries Hush is built with are in [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt).
The logos of services and brands belong to their owners, who do not endorse Hush.
