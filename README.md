<div align="center">

<img src="docs/assets/favicon.svg" width="96" alt="">

# Hush

**Your projects, sealed in one file.**

A free macOS app for open-source research. Your files, notes and leads sit on one graph,
in an encrypted file that remembers every version. Share it by file or over Tor.

[Website](https://originels.github.io/hush/) · [Download for Mac](https://github.com/originels/hush/releases/latest/download/Hush.dmg) · [Français](README.fr.md)

<img src="docs/assets/graph.png" width="860" alt="A project's graph: a username linked to its projects, a website and a file">

</div>

> [!WARNING]
> **Before you rely on it.** Hush is young, and its cryptography has not been checked by an external audit.
> Don't give it data whose leak could put someone in danger. To report a flaw, read [SECURITY.md](SECURITY.md).

Hush does no research for you: it stores, links, keeps track and protects what you find.

## Install

For macOS 15 or later, on a Mac with Apple silicon:

```bash
curl -fsSL https://originels.github.io/hush/install.sh | bash
```

The [script](docs/install.sh) downloads the latest version, checks its SHA-256 and puts Hush in Applications.

You can also download [Hush.dmg](https://github.com/originels/hush/releases/latest/download/Hush.dmg). Hush is not
signed with an Apple developer certificate, so macOS blocks it the first time: open **System Settings › Privacy &
Security**, then choose **Open Anyway**.

## What it does

- **One file.** A `.hush` file holds all your projects: files, folders, images, notes, links and people.
- **A graph.** Every item is a card you can link, move and fill with your own details.
- **A history.** Each change is a version. Compare two, go back, mark the ones that matter.
- **Encrypted by default.** XChaCha20-Poly1305 and Argon2id, with one key per project.
- **Sharing by file.** Send one or more projects, closed by a code. The other person gets their own copy.
- **Working together over Tor.** No server and no sign-up: members' copies talk to each other directly, with roles
  and signed decisions.
- **Ten languages** for the app. The `hush` command only speaks French for now.

The app only goes online for Tor, to sync with the members of a project. It is on by default, and you can turn it off.

### Not there yet

- Windows and Linux apps.
- Locking by itself after a while, Touch ID and hardware keys.
- A new project key when a member leaves. Someone excluded receives nothing more, but keeps what they had.

## Build it yourself

You need the Xcode command line tools and [Rust](https://rustup.rs).

```bash
git clone https://github.com/originels/hush.git
cd hush
bash scripts/build_app.sh
open apps/mac/build/Hush.app
```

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
| `i18n` | the app's translations |
| `docs` | the website and the documents below |

The documents are in French: [the file format](docs/FORMAT.md), so that anyone can review it or read it from another
program, [sharing and sync](docs/SYNC.md), [files and folders](docs/FICHIERS.md), [the app's design](docs/DESIGN.md)
and [ideas](docs/FEATURES.md).

## Responsible use

Hush is for journalism, research, fact checking and defending rights. It is not made to watch, track or harass
anyone. Follow the law where you live, and respect the privacy of the people who appear in your projects.

## Licence

[Apache-2.0](LICENSE). The libraries Hush is built with are in [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt).
The logos of services and brands belong to their owners, who do not endorse Hush.
