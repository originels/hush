<div align="center">

<img src="docs/assets/favicon.svg" width="96" alt="">

# Hush

<img src="https://raw.githubusercontent.com/originels/hush/counters/downloads-fr.svg" alt="Téléchargements de l'app"> <a href="https://hits.sh/github.com/originels/hush/"><img src="https://hits.sh/github.com/originels/hush.svg?label=vues%20sur%20GitHub&color=6e7681&labelColor=30363d" alt="Vues du projet sur GitHub"></a>

**Tes projets, scellés dans un seul fichier.**

Un logiciel libre de recherche en sources ouvertes, pour macOS, Windows et Linux. Tes fichiers, tes notes et tes pistes tiennent
sur un seul graphe, dans un fichier chiffré qui se souvient de chaque version. Partage-le par fichier ou par Tor.

[Site](https://originels.github.io/hush/fr/) · [Mac](https://github.com/originels/hush/releases/latest/download/Hush.dmg) · [Windows](https://github.com/originels/hush/releases/latest/download/Hush-Windows.exe) · [Linux](#linux) · [English](README.md)

<img src="docs/assets/graph-fr.png" width="860" alt="Le graphe d'un projet : un pseudo relié à ses projets, un site et un fichier">

</div>

> [!WARNING]
> **Avant de t'y fier.** Hush est jeune et sa cryptographie n'a pas été vérifiée par un audit externe. Ne lui
> confie pas de données dont la fuite mettrait quelqu'un en danger. Pour signaler une faille, lis
> [SECURITY.md](SECURITY.md).

Hush range, relie, suit et protège ce que tu trouves. Il ne cherche rien tout seul : seulement si tu branches une API et que
tu cliques.

## Installer

### Mac

Pour macOS 15 ou plus récent, avec une puce Apple :

```bash
curl -fsSL https://originels.github.io/hush/install.sh | bash
```

Le [script](docs/install.sh) télécharge la dernière version, vérifie son SHA-256 et met Hush dans Applications.

Tu peux aussi télécharger [Hush.dmg](https://github.com/originels/hush/releases/latest/download/Hush.dmg). Hush n'est
pas signé avec un certificat de développeur Apple, donc macOS le bloque la première fois : ouvre **Réglages Système ›
Confidentialité et sécurité**, puis choisis **Ouvrir quand même**.

### Windows

Pour Windows 10 ou 11 : [Hush-Windows.exe](https://github.com/originels/hush/releases/latest/download/Hush-Windows.exe). Il s'installe pour toi seulement, sans droits
d'administrateur. Hush n'est pas signé, donc Windows peut dire qu'il a protégé ton ordinateur : choisis
**Informations complémentaires**, puis **Exécuter quand même**.

### Linux

Pour Ubuntu 22.04 ou plus récent, et les autres systèmes qui ont WebKitGTK 4.1 :

| | Intel ou AMD | ARM |
|---|---|---|
| Debian, Ubuntu | [Hush-Linux-x64.deb](https://github.com/originels/hush/releases/latest/download/Hush-Linux-x64.deb) | [Hush-Linux-arm64.deb](https://github.com/originels/hush/releases/latest/download/Hush-Linux-arm64.deb) |
| Fedora, openSUSE | [Hush-Linux-x64.rpm](https://github.com/originels/hush/releases/latest/download/Hush-Linux-x64.rpm) | [Hush-Linux-arm64.rpm](https://github.com/originels/hush/releases/latest/download/Hush-Linux-arm64.rpm) |

Le SHA-256 de chaque fichier est dans [checksums.txt](https://github.com/originels/hush/releases/latest/download/checksums.txt).

## Ce qu'il fait

- **Un seul fichier.** Un `.hush` contient tous tes projets : fichiers, dossiers, images, notes, liens et personnes.
- **Un graphe.** Chaque élément est une carte que tu relies, déplaces et remplis avec tes propres détails.
- **Une chronologie.** Les dates de tes cartes, dans l'ordre, et les événements que tu y ajoutes.
- **Une cartographie.** Un globe qui devient une carte quand tu zoomes, jusqu'à la rue et au numéro.
- **Des lieux et des trajets.** À côté d'une adresse, d'une ville, d'un pays ou d'un trajet, une épingle ouvre sa carte.
- **Un historique.** Chaque changement est une version. Compare, reviens en arrière, marque celles qui comptent.
- **Chiffré par défaut.** XChaCha20-Poly1305 et Argon2id, avec une clé par projet.
- **Le partage par fichier.** Envoie un ou plusieurs projets, fermés par un code. L'autre reçoit sa propre copie.
- **Le travail à plusieurs par Tor.** Ni serveur ni inscription : les copies des membres se parlent directement, avec
  des rôles et des décisions signées.
- **Dix langues** pour l'app. La commande `hush` est seulement en français pour l'instant.

Sans que tu cliques, l'app ne va en ligne que pour trois choses : Tor, afin de synchroniser avec les membres d'un projet, et les mises à
jour, activés au départ ; et les rues de la carte, qui viennent de GitHub si tu dis oui. Chacune se coupe.

Deux autres ne se font que si tu cliques, et seulement par Tor :

- **Ouvrir un lien dans Hush** (sur Mac seulement pour l'instant). Le site voit un relais Tor au lieu de ton adresse IP,
  les pisteurs sont bloqués, et rien n'est gardé une fois fermé. Ce n'est pas Tor Browser : certains sites marchent mal
  ou refusent Tor, et un site peut deviner que tu utilises Hush. Pour de gros risques, prends Tor Browser.
- **Compléter une adresse IP.** Hush demande aux registres publics à qui est la plage. L'adresse n'est jamais contactée.

Et une dernière, seulement si tu la mets en place :

- **Exploration.** Tu connectes une API que tu utilises, avec ta propre clé, et tu écris tes recherches : le lien, les cases à
  remplir, ce que devient chaque réponse. Avant chaque recherche, Hush montre ce qui part et vers qui. Les résultats
  n'entrent dans le projet que si tu les choisis, et Hush dit ce qui y est déjà. La demande passe par Tor, sauf si tu
  choisis une connexion directe pour ce service. Ta clé reste chiffrée sur ton ordinateur : les membres du projet ne la
  reçoivent pas. Hush n'est lié à aucun de ces services : respecte leurs règles et la loi.

Le lieu d'une adresse IP vient d'un annuaire gardé sur ton ordinateur, sans rien demander à personne. Il est estimé.

<div align="center">

<img src="docs/assets/map-fr.png" width="860" alt="La Cartographie : un lieu du projet dans les rues de Gibraltar">

<img src="docs/assets/timeline-fr.png" width="860" alt="La Chronologie : les dates du projet dans l'ordre, de novembre à décembre 1872">

</div>

### Pas encore là

- Le verrouillage automatique, Touch ID et les clés physiques.
- Une nouvelle clé de projet quand un membre en sort. Un exclu ne reçoit plus rien, mais garde ce qu'il avait.

## Le construire toi-même

Sur un Mac, il faut les outils en ligne de commande de Xcode et [Rust](https://rustup.rs).

```bash
git clone https://github.com/originels/hush.git
cd hush
bash scripts/build_app.sh
open apps/mac/build/Hush.app
```

Sur Windows 10 ou 11, [télécharge le code](https://github.com/originels/hush/archive/refs/heads/main.zip), extrais-le, puis double-clique sur
`builder.bat`. Il fabrique l'installateur. S'il manque un outil (Rust, Node.js, Python ou les outils C++ de Visual Studio), il dit comment l'obtenir.

La première fois, le script prend l'annuaire des adresses IP (27 Mo) dans les publications de ce projet.

Il y a aussi une commande, pour le terminal :

```bash
cd core
cargo build --release
./target/release/hush new recherche.hush
./target/release/hush create recherche.hush "Hébergeur suspect"
./target/release/hush add recherche.hush "Hébergeur suspect" --entity domain:exemple.com
./target/release/hush checkpoint recherche.hush "Hébergeur suspect" -m "première piste"
./target/release/hush log recherche.hush "Hébergeur suspect"
```

`hush --help` liste le reste, et `cargo test` lance les tests.

## Comment c'est fait

| Dossier | Ce qu'il contient |
|---|---|
| `core/crates/hush-core` | le fichier, son chiffrement, l'historique, le partage et les membres, en Rust |
| `core/crates/hush-net` | Tor, avec [Arti](https://gitlab.torproject.org/tpo/core/arti) |
| `core/crates/hush-cli` | la commande `hush` |
| `core/crates/hush-ffi` | ce qui relie le cœur à l'app |
| `apps/mac` | l'app macOS, en SwiftUI |
| `apps/windows` | l'app Windows et Linux, avec [Tauri](https://tauri.app) |
| `streets` | ce qui fabrique les rues, les immeubles et les adresses de la carte |
| `i18n` | les traductions de l'app |
| `docs` | le site et les documents ci-dessous |

Les documents : [le format du fichier](docs/FORMAT.md), pour que chacun puisse le relire ou l'ouvrir avec un autre
programme, [le partage et la synchronisation](docs/SYNC.md), [les fichiers et dossiers](docs/FICHIERS.md),
[le design de l'app](docs/DESIGN.md) et [les idées](docs/FEATURES.md).

Les rues et les immeubles de la carte sont dans les publications dont le nom commence par « map », et viennent
d'[OpenStreetMap](https://www.openstreetmap.org/copyright) (ODbL). Le dossier [streets](streets) les fabrique.
[IP Geolocation by DB-IP](https://db-ip.com) (CC BY 4.0).

## Usage responsable

Hush sert au journalisme, à la recherche, à la vérification des faits et à la défense des droits. Il n'est pas fait
pour surveiller, traquer ou harceler une personne. Respecte la loi de ton pays et la vie privée des gens qui
apparaissent dans tes projets.

## Licence

[Apache-2.0](LICENSE). Les bibliothèques utilisées sont dans [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt).
Les logos des services et des marques appartiennent à leurs propriétaires, qui ne soutiennent pas Hush.
