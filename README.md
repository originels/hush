# Hush

Un logiciel d'enquête libre pour macOS. Un fichier `.hush` est un dossier compressé, versionné comme
Git, et chiffré par défaut : on y range tout ce qu'on trouve (fichiers, dossiers, images, notes, liens,
entités, graphe), on le ferme, on le rouvre avec son mot de passe.

Hush ne fait aucune recherche à ta place : il range, relie, suit et protège.

> **Avant de t'y fier.** Hush est jeune et sa cryptographie n'a pas encore été vérifiée par un audit
> externe. Ne lui confie pas encore des données dont la fuite mettrait quelqu'un en danger. Pour
> signaler une faille, lis [`SECURITY.md`](SECURITY.md).

## Où en est le projet

| Partie | État |
|---|---|
| Format `.hush` (`docs/FORMAT.md`) | écrit et implémenté |
| Cœur Rust `core/crates/hush-core` | coffre chiffré ou non, enquêtes avec leur propre clé, fichiers et dossiers, liens, corbeille, historique (versions, points d'étape, comparaison, restauration, jalons), fichier clé, code de secours partagé, changement de mot de passe |
| Commande `hush` `core/crates/hush-cli` | utilisable |
| App macOS `apps/mac` (`docs/DESIGN.md`) | première version : ouverture, création, déverrouillage (mot de passe, fichier clé, code de secours), graphe, liste, chronologie, fichiers, historique avec comparaison et retour arrière, corbeille, réglages du coffre |
| Synchronisation par Tor (`docs/SYNC.md`) | une adresse onion par enquête partagée, liens d'invitation, salle d'attente |
| Membres et rôles | lecteur, rédacteur, admin, propriétaire ; décisions signées, exclusion à deux admins, successeur |

## Essayer

L'app Mac :

```bash
bash scripts/build_app.sh
open apps/mac/build/Hush.app
```

La commande :

```bash
cd core
cargo build --release
./target/release/hush new enquete.hush
./target/release/hush create enquete.hush "Hébergeur suspect"
./target/release/hush add enquete.hush hébergeur --entity domain:exemple.com
./target/release/hush add enquete.hush hébergeur --path ~/Desktop/Preuves
./target/release/hush checkpoint enquete.hush hébergeur -m "première piste"
./target/release/hush show enquete.hush hébergeur
./target/release/hush log enquete.hush hébergeur
```

`hush --help` liste toutes les commandes.

## Documents

- `docs/FEATURES.md` : toutes les fonctionnalités prévues
- `docs/FICHIERS.md` : le fichier `.hush`, les enquêtes, les dossiers et les fichiers qu'on y range
- `docs/FORMAT.md` : le format du fichier, pour l'auditer ou l'implémenter ailleurs
- `docs/DESIGN.md` : l'app macOS
- `docs/SYNC.md` : la synchronisation sans compte via Tor

## Usage responsable

Hush sert à l'enquête en sources ouvertes : journalisme, recherche, vérification des faits, défense
des droits. Il n'est pas fait pour surveiller, traquer ou harceler une personne. Respecte la loi de
ton pays et la vie privée des gens qui apparaissent dans tes enquêtes.

## Licence

Apache-2.0, voir [`LICENSE`](LICENSE).
