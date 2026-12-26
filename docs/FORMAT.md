# Format du fichier `.hush` — v1 (brouillon, implémenté dans `core/crates/hush-core`)

Un fichier `.hush` est **un dossier compressé, versionné et chiffré par défaut** : il contient des
projets, leurs dossiers et tous leurs éléments (le contenu d'un dossier, images, fichiers, textes,
liens, tableaux…), **avec tout leur historique**, comme un dépôt Git tenant dans un seul fichier.
Ce n'est pas une archive zip : il se lit avec Hush ou tout programme qui suit ce document, publié pour
que le format puisse être audité et relu par d'autres programmes.

Deux modes, choisis à la création et notés dans l'en-tête (§3.1) :

| Mode | Par défaut | Ouverture | Ce qui est protégé |
|---|---|---|---|
| **Chiffré** | oui | mot de passe (+ fichier clé) | tout : contenu, noms, historique |
| **Non chiffré** | non, sur choix explicite | sans mot de passe | rien n'est secret ; l'intégrité reste vérifiée |

Le mode non chiffré garde tout le reste : compression, historique, objets, récupération après coupure.
Un coffre créé sans mot de passe peut en recevoir un plus tard : tout est réécrit chiffré dans un nouveau fichier,
relu en entier, puis mis à la place de l'ancien. Le coffre garde son identifiant, donc le compte y garde ses places.
On passe d'un mode à l'autre en réécrivant le fichier (§7).

Objectifs :

1. **Confidentialité** (mode chiffré) : sans le mot de passe (et le fichier clé s'il y en a un), on ne
   lit rien, ni les noms de fichiers, ni le nombre de projets, ni l'historique.
2. **Intégrité** : toute modification, coupure ou interversion de données est détectée.
3. **Historique façon Git** : versions automatiques et marquées, comparaison, restauration, jalons, pistes.
4. **Gros fichiers** : ajouter une vidéo ne réécrit pas le coffre ; on ne déchiffre que ce qu'on ouvre ;
   un même fichier n'est stocké qu'une fois.
5. **Récupérable** : une coupure pendant un enregistrement ne perd rien de ce qui était déjà enregistré.
6. **Changer de mot de passe** sans rechiffrer les données.

---

## 1. Le modèle, emprunté à Git

| Git | Hush | Contenu |
|---|---|---|
| blob | `chunk` | jusqu'à 1 Mio de données d'un fichier |
| — | `file` | la liste des `chunk` d'une pièce, sa taille, son type MIME |
| — | `item` | un élément : image, texte, lien, entité, tableau… (métadonnées + `file` éventuel) |
| tree | `tree` | un projet à un instant donné : ses dossiers et ses `item` |
| tree racine | `root` | le coffre à un instant donné : nom, réglages, liste des `tree` |
| commit | `version` | l'état d'un projet (son `tree`), ses parents, auteur, date, message, actions (§2.2) |
| refs | `refs` | branches (pistes), jalons (tags), `HEAD` |

Chaque objet est **immuable** et désigné par son identifiant :

```
id = HMAC-SHA256(K_id, type ‖ contenu en clair)
```

- Deux contenus identiques ont le même id : stockés une seule fois (une image ajoutée deux fois, un
  `tree` inchangé d'une version à l'autre ne coûtent rien).
- L'id est **à clé** : sans le mot de passe, on ne peut pas tester si un fichier connu est dans le
  coffre (contrairement au SHA-1 de Git).
- Modifier un élément crée un nouvel `item`, un nouveau `tree`, un nouveau `root` et une nouvelle
  `version` ; tout le reste est partagé avec la version précédente.

```
version v42 ──parent──► version v41 ──parent──► …
   │                       │
  root                    root
   ├─ tree « Phishing »    ├─ tree « Phishing » (ancien)
   │   ├─ item capture.png ◄── partagé ──┤
   │   └─ item note (v2)   │   └─ item note (v1)
   └─ tree « Fraude »  ◄────── partagé ──┘
```

## 2. Clés

```
mot de passe ────────SHA-256──┐
fichier clé ─────────SHA-256──┤ (facultatif)
clé physique(sel) ───SHA-256──┤ (facultatif : réponse HMAC de la YubiKey / hmac-secret FIDO2)
puce du Mac(sel) ────SHA-256──┴─► clé composite ──Argon2id(sel)──► KEK (32 octets)
                                  (facultatif, plus tard : Secure Enclave)

DEK = 32 octets aléatoires, tirés à la création du coffre
DEK enveloppée = XChaCha20-Poly1305(KEK, DEK), stockée dans l'en-tête

HKDF-SHA256(DEK, "hush v1 …") ─► K_obj    chiffre les objets
                              ─► K_id     calcule les identifiants d'objets
                              ─► K_refs   chiffre les enregistrements REFS
```

- La **KEK** ne sert qu'à envelopper la **DEK**. Changer de mot de passe = nouveau sel, nouvelle KEK,
  réenveloppement de la DEK : les objets ne sont pas rechiffrés.
- Argon2id par défaut : 256 Mio, 3 passes, 4 voies. Bornes acceptées à l'ouverture : 8 Kio à 4 Gio,
  1 à 64 passes, 1 à 64 voies (un en-tête piégé ne peut pas bloquer la machine).
- Les clés en mémoire sont effacées au verrouillage (`zeroize`).

### 2.0 Seconds facteurs

Chaque facteur ajoute une part à la clé composite : sans lui, la KEK est fausse et rien ne s'ouvre.
Il n'y a pas de code TOTP : sans serveur, il ne protégerait rien. Les drapeaux de l'en-tête disent
seulement **quels** facteurs demander, pas leur valeur. Avec une clé physique, c'est elle qui limite
les essais (PIN bloqué après quelques erreurs) ; sans elle, Argon2id rend chaque essai coûteux.

### 2.1 Mode non chiffré

Pas de mot de passe, pas de KEK ni de DEK. Les champs de dérivation et d'enveloppe de l'en-tête sont à
zéro. Les identifiants d'objets deviennent `SHA-256(type ‖ contenu)` (comme Git), et chaque
enregistrement porte une empreinte au lieu d'une étiquette de chiffrement (§3.2). L'intégrité contre
les accidents (disque, copie interrompue) est donc vérifiée, mais pas contre quelqu'un qui modifie le
fichier exprès : sans clé, il peut recalculer les empreintes.

### 2.2 Une clé par projet

Pour pouvoir **partager un seul projet** sans donner accès au reste du coffre (`SYNC.md`), chaque
projet a sa propre clé, tirée au hasard à sa création :

```
EK (32 octets aléatoires, un par projet)
HKDF-SHA256(EK, "hush v1 enquete …") ─► K_obj_e   chiffre les objets du projet
                                     ─► K_id_e    calcule leurs identifiants
```

- Les objets d'un projet (`chunk`, `file`, `item`, `tree`, et ses `version`) sont chiffrés avec ses
  clés à lui. Le niveau coffre (`root`, liste des projets, réglages, `REFS`) reste chiffré avec la DEK.
- Les clés des projets sont rangées dans un objet `trousseau`, chiffré avec la DEK et désigné par le
  `root`. Ouvrir le coffre donne donc accès à tous ses projets, comme avant.
- **Chaque projet a son propre historique** (ses versions et ses branches) ; l'historique du coffre
  ne garde que la liste des projets (créé, renommé, supprimé) et la tête de chacun. C'est ce qui
  permet de synchroniser un projet seul.
- Données associées d'un objet de projet : `id du projet ‖ id de l'objet` (et non l'id du coffre),
  pour qu'un objet puisse passer **tel quel** d'un fichier `.hush` à un autre. La table du `REFS`
  indique pour chaque objet sa position **et son projet** : rien, en dehors du chiffré, ne révèle
  combien il y a de projets.
- Un même fichier ajouté dans deux projets différents est stocké deux fois (clés différentes) :
  c'est le prix du cloisonnement. Dans un même projet, il n'est stocké qu'une fois.
- **Époques** : retirer un membre d'un projet partagé tirera une nouvelle EK pour la suite
  (`époque` + 1). Le `trousseau` est prêt à garder les anciennes pour relire
  l'historique. **Pas encore fait** : aujourd'hui un membre exclu ne reçoit plus rien, mais la clé ne change pas.

### 2.3 Emplacements de clé

La même DEK peut être enveloppée plusieurs fois, dans les 8 emplacements de l'en-tête (§3.1) :

| Emplacement | Enveloppe la DEK avec | Usage |
|---|---|---|
| principal | la KEK (mot de passe + facteurs) | ouverture normale |
| secours | une clé de secours R de 32 octets aléatoires | mot de passe ou facteur perdu |
| leurre | la KEK d'un second mot de passe, vers une **autre** DEK | coffre leurre, *plus tard* |

- **Code de secours partagé** : R est découpée par partage de Shamir en 3 morceaux, 2 suffisant à la
  reconstituer. R n'est jamais écrite sur le disque ; chaque morceau est imprimé en QR code ou en mots.
  Ouvrir par le secours oblige à choisir un nouveau mot de passe.
- À l'ouverture, Hush dérive la KEK une seule fois puis essaie les 8 emplacements (8 déchiffrements
  rapides) : l'ordre et le nombre d'emplacements utilisés ne se voient pas.
- **Leurre** : le second mot de passe ouvre une autre DEK, dont les objets sont mêlés aux vrais dans
  le fichier ; sans la bonne KEK, rien ne permet de dire qu'il existe deux coffres. Demande de bien
  traiter la taille du fichier et l'historique : prévu *plus tard*.

## 3. Disposition du fichier

```
┌──────────────────────────┐
│ En-tête (clair, signé)   │  1024 octets
├──────────────────────────┤
│ OBJET                    │  chunk, file, item, tree, root, version…
│ OBJET                    │
│ REFS                     │  « l'état valide est celui-ci »
│ OBJET                    │  ← ajoutés à l'enregistrement suivant
│ REFS                     │  ← le dernier REFS valide fait foi
└──────────────────────────┘
```

Le fichier ne fait que **grandir** pendant l'utilisation. Le **ménage** (§7) réécrit un fichier propre.

### 3.1 En-tête (taille fixe, 1024 octets)

| Off | Taille | Champ |
|---:|---:|---|
| 0 | 8 | magique `HUSHVLT\0` |
| 8 | 2 | version du format (u16 LE) = 1 |
| 10 | 2 | drapeaux : bit 0 = fichier clé · bit 1 = **non chiffré** · bit 2 = clé physique · bit 3 = puce du Mac |
| 12 | 16 | identifiant du coffre (aléatoire) |
| 28 | 1 | KDF = 1 (Argon2id v0x13) |
| 29 | 4 | mémoire Kio (u32 LE) |
| 33 | 4 | passes (u32 LE) |
| 37 | 4 | voies (u32 LE) |
| 41 | 32 | sel (aussi le défi envoyé à la clé physique) |
| 73 | 4 | réservé (zéros) |
| 77 | 8 × 72 | **8 emplacements de clé** : nonce (24) ‖ DEK enveloppée (32 + étiquette 16) |
| 653 | 371 | réservé (aléatoire) |

Les octets 0..77 plus le numéro d'emplacement sont les **données associées** de chaque enveloppe :
modifier un paramètre de l'en-tête (dérivation plus faible, autre sel, drapeau) fait échouer
l'ouverture comme un mauvais mot de passe. En particulier, mettre le bit « non chiffré » sur un coffre
chiffré ne permet pas de le lire : les objets restent chiffrés et l'ouverture échoue.

Les emplacements inutilisés sont remplis d'octets aléatoires : on ne peut pas savoir combien sont
utilisés, ni s'il existe un code de secours ou un coffre leurre (§2.3).

En mode non chiffré (bit 1), les octets 28..1024 sont à zéro, sauf les octets 77..93 qui portent une
empreinte `SHA-256(octets 0..77)` tronquée à 16 octets, qui détecte un en-tête abîmé.

### 3.2 Enregistrements

```
type        u8      1 = OBJET, 2 = REFS
réservé     u8[3]
nonce       u8[24]  aléatoire, unique
longueur    u64     taille du chiffré (étiquette comprise)
chiffré     …       XChaCha20-Poly1305
```

**OBJET** — clair = `type d'objet (u8) ‖ drapeaux (u8, bit 0 = deflate) ‖ id (32) ‖ longueur (u32 LE) ‖
contenu ‖ remplissage`. Le contenu est compressé (deflate) quand ça le réduit d'au moins 5 % ; les
fichiers déjà compressés (photos, vidéos, zip) restent tels quels. Données associées :
`portée (16) ‖ id de l'objet (32)`, où la portée est l'uuid du projet pour ses objets, ou l'id du
coffre pour le niveau coffre (§2.2). À la lecture, l'id est recalculé sur le contenu décompressé :
un objet substitué ou modifié est rejeté. Chaque `chunk` est complété à un multiple de 4 Kio pour ne
pas révéler la taille exacte des pièces.

En mode non chiffré, le même enregistrement garde sa forme : `nonce` est à zéro, et le clair est
suivi de 16 octets `SHA-256(données associées ‖ clair)` tronqués à la place de l'étiquette. Pas de
remplissage à 4 Kio : il n'y a rien à cacher.

**REFS** — clair (JSON), chiffré avec la clé `refs` du coffre :

```json
{
  "seq": 1287,
  "prev": 7340032,
  "root": "<id root>",
  "objects": [["<id>", 7341120, "<uuid projet>"], ["<id>", 7342208, null]],
  "full": false
}
```

- `root` : l'état du coffre ; les têtes et jalons de chaque projet sont dans le `root` (§4).
- `objects` : (objet, position, portée) des objets ajoutés **depuis le REFS précédent** (`prev`).
  Tous les 64 enregistrements, un REFS `full: true` reprend la table complète, pour ouvrir vite.
- Données associées : `"refs" ‖ id du coffre ‖ position du REFS (u64 LE)` : un REFS déplacé ou
  recopié ailleurs dans le fichier ne s'ouvre plus.
- Un seul programme écrit à la fois : le fichier est verrouillé (`flock`) tant qu'il est ouvert.

## 4. Objets (contenu en clair)

```jsonc
// file
{ "size": 482113, "mime": "image/png", "chunks": ["<id>", "<id>"] }

// item — un élément du coffre
{ "id": "<uuid stable>", "type": "image", "name": "capture.png", "parent": "<uuid dossier>",
  "file": "<id file>", "sha256": "…", "source": "https://…", "added": "…",
  "tags": ["page"], "starred": false }
{ "id": "…", "type": "text",   "name": "Hypothèses", "body": "…markdown…" }
{ "id": "…", "type": "link",   "url": "https://…", "title": "…", "snapshot": "<id file>" }
{ "id": "…", "type": "entity", "kind": "domain", "value": "secure-banq.com", "findings": [ … ],
  "fields": [{ "name": "Registrar", "value": "OVH" }, { "name": "Telegram", "value": "@exemple" }] }
{ "id": "…", "type": "board",  "name": "Tableau principal",
  "cards": [{ "item": "…", "x": 40, "y": 44, "w": 160, "h": 60 },
            { "sticky": "À relier ?", "x": 350, "y": 164, "color": "yellow" }],
  "links": [{ "from": 0, "to": 1, "label": "héberge" }] }

// photo — l'uuid d'une image du même projet, montrée à la place de l'icône de l'élément. Absent s'il n'y en a pas ;
// si l'image n'est plus là, l'icône revient.

// fields — détails libres d'un élément, dans l'ordre où ils ont été ajoutés. Un seul détail par
// nom (sans tenir compte de la casse), sans espaces autour, jamais vide. Absent s'il n'y en a pas,
// donc un ancien fichier se lit tel quel. À la fusion, un nom changé d'un seul côté prend ce côté ;
// un nom changé différemment des deux côtés est un conflit qui porte ce nom.

// tree — un projet
{ "id": "<uuid projet>", "title": "Phishing banque", "status": "open", "tags": [],
  "items": { "<uuid>": "<id item>", "<uuid>": "<id item>" } }

// root — le coffre (chiffré avec la DEK)
{ "name": "Mes projets", "settings": { "auto_lock_minutes": 10, "keep_auto_versions_days": 90 },
  "keyring": "<id trousseau>",
  "investigations": { "<uuid>": { "head": "<id version>", "shared": false } } }

// trousseau — les clés des projets (chiffré avec la DEK)
{ "<uuid projet>": [ { "epoch": 0, "key": "<EK en base64>" } ] }

// version — l'équivalent d'un commit, propre à un projet (chiffrée avec ses clés)
{ "investigation": "<uuid>", "tree": "<id tree>", "parents": ["<id version>"],
  "author": "Seth", "date": "2027-01-12T14:03:11Z",
  "kind": "auto",                 // auto | checkpoint | restore | merge
  "message": "",                  // rempli pour une version marquée
  "actions": [ { "op": "add", "item": "<uuid>", "detail": "capture.png" },
               { "op": "edit", "item": "<uuid>", "detail": "note Hypothèses" } ] }
```

Chaque élément garde un **uuid stable** à travers les versions : c'est ce qui permet l'historique d'un
seul élément, la comparaison et le *blame*. Types d'éléments v1 : `folder`, `image`, `file`, `text`,
`link`, `entity`, `board`, `timeline`.

### 4.1 Champs inconnus

Un champ inconnu vient d'une version plus récente de Hush. On le **garde tel quel** et on le réécrit :

- **Fusion** : champ par champ, comme les autres. Dans un `tree`, un champ qui est une table se fusionne
  entrée par entrée. Changé des deux côtés : conflit pour un `item`, notre côté gardé ailleurs.
- **Signature** : elle couvre aussi ces champs. L'empreinte se calcule sur le JSON dans l'ordre des champs
  d'origine ; dès qu'un champ ajouté depuis est présent, sur `hush-sorted-1\n` suivi du JSON aux clés
  triées, pour que toutes les versions trouvent la même. La liste des champs d'origine est **figée**
  (`unknown.rs`) : ne jamais y ajouter un nouveau champ.
- **Copie entre coffres** : seuls les identifiants d'objets sont remplacés dans le JSON d'origine. Un objet
  cité par un champ inconnu est copié aussi.
- **Ajouter un champ** : facultatif, absent quand il est vide. Une valeur inconnue (type d'élément, rôle,
  décision) n'est pas gardée : la lecture échoue. Un tel ajout, ou un champ qui contient un identifiant
  d'objet, demande une nouvelle version du format.

Les versions de Hush d'avant cette règle perdent les champs qu'elles ne connaissent pas.

### 4.2 Comptes

Le fichier ne contient **aucun compte** : il est sur l'appareil (`SYNC.md` §1 bis). `root.identity` et
`root.sync` (types 8 et 9, en clair dans le coffre) et `root.accounts` (objets de type 11 :
`nonce (24) · XChaCha20-Poly1305(JSON)`) viennent des versions d'avant. À l'ouverture, le compte passe sur
l'appareil, puis le contenu de ces enregistrements est remplacé par des zéros. Un compte scellé par
quelqu'un d'autre est laissé tel quel.

## 5. Ouvrir et enregistrer

**Ouvrir** : lire l'en-tête → demander les facteurs indiqués → dériver la KEK → essayer les 8 emplacements
(aucun ne s'ouvre = mauvais identifiants) →
trouver le **dernier REFS valide** en partant de la fin → reconstituer la table des objets (en remontant
jusqu'au dernier REFS `full`) → lire la `version` désignée par `head` → son `root` → les `tree` utiles.
Les octets après le dernier REFS valide (enregistrement interrompu) sont ignorés, puis tronqués au
prochain enregistrement.

**Enregistrer** (une version automatique toutes les 30 s au plus, ou une version marquée) : vérifier que le
dernier REFS du fichier est toujours celui qu'on a lu (sinon : conflit) → ajouter les nouveaux objets →
`fsync` → ajouter le REFS → `fsync`. Tant que le REFS n'est pas écrit, l'ancienne version fait foi.

## 6. Opérations d'historique

| Opération | Comment |
|---|---|
| Historique | parcourir les `version` depuis `head` par leurs `parents` |
| Historique d'un élément | garder les versions où l'id de son `item` change |
| Comparer (*diff*) | comparer deux `root` puis `tree` puis `item` ; on ne descend que là où les id diffèrent |
| Restaurer | nouvelle `version` (`kind: restore`) dont le contenu reprend l'ancien ; rien n'est effacé |
| *Blame* d'une note | remonter les versions de l'`item` et attribuer chaque ligne à la version qui l'a introduite |
| Jalon | ajouter un nom dans `tags` |
| Piste (branche) | ajouter un nom dans `branches` ; `head` pointe la piste courante |
| Fusion | `version` à deux parents ; fusion à trois voies élément par élément, conflits montrés côte à côte ; les détails libres (`fields`) se fusionnent nom par nom |
| Synchronisation | échanger les objets manquants entre deux fichiers du même coffre (même id, même DEK), par Tor : `SYNC.md` |

## 7. Ménage, compactage, mot de passe

- **Ménage** (*gc*), **pas encore fait** : on garde tout ce qui est atteignable depuis les branches, les jalons et les
  versions marquées ; les versions automatiques plus vieilles que `keep_auto_versions_days` sont fusionnées
  dans la version marquée suivante. Le reste est supprimé pour de bon.
- **Compactage** : écrit un nouveau fichier avec seulement les objets gardés (copiés tels quels, sans
  rechiffrer), `fsync`, garde l'ancien en `.hush.bak`, puis le remplace par renommage atomique.
- **Changer de mot de passe** : même procédé avec un nouvel en-tête ; les objets ne sont pas rechiffrés.
- **Chiffrer / retirer le chiffrement** : réécriture complète du fichier comme pour le ménage, chaque
  objet étant relu puis réécrit dans l'autre mode (les identifiants changent, l'historique est gardé).
  Retirer le chiffrement demande le mot de passe et une confirmation explicite.

## 8. Ce que le format ne protège pas

- Un Mac compromis pendant que le coffre est ouvert (logiciel espion, enregistreur de frappe).
- La **taille approximative** du coffre et le **rythme des enregistrements** restent visibles.
- Les dates et auteurs des versions sont chiffrés, mais l'auteur est déclaratif (pas de signature
  personnelle en v1 ; versions signées par la clé de l'appareil avec la synchronisation, voir `SYNC.md`).
- Un mot de passe faible : l'app impose une longueur minimale et affiche sa robustesse.

## 9. Implémentation

- Rust : `hush-core` avec `argon2`, `chacha20poly1305`, `hkdf`, `hmac`, `sha2`, `zeroize`,
  `miniz_oxide`, `similar` (comparaison de texte), `vsss-rs` ou `sharks` (partage de Shamir),
  `yubikey` / `ctap-hid-fido2` (clés physiques, **pas encore fait**).
- Vecteurs de test (coffre d'exemple + mot de passe) publiés dans `core/tests/vectors/`.
