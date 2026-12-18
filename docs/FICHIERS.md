# Fichiers et dossiers dans Hush

Ce document décrit comment Hush range les choses : le fichier `.hush`, les enquêtes, les dossiers et
les fichiers qu'on y met. Il complète `FEATURES.md` (ce que Hush fait) et `FORMAT.md` (comment c'est
écrit sur le disque).

État : **brouillon à valider.** ✅ = déjà dans le code, 🔜 = à faire pour la v0.1, ⏳ = plus tard.

---

## 1. L'idée en une phrase

**Un fichier `.hush` se comporte comme un dossier du Finder** : on y crée des sous-dossiers, on y
glisse des fichiers, on les renomme, on les déplace, on les ressort. Sauf qu'il tient en un seul
fichier, qu'il est chiffré, et qu'il se souvient de tout ce qui s'y est passé.

```
Enquêtes.hush                        ← le coffre : un seul fichier sur le disque
├── Hébergeur suspect                ← une enquête
│   ├── 📁 Preuves
│   │   ├── 📁 Captures
│   │   │   └── 🖼 page-accueil.png
│   │   └── 📄 whois.txt
│   ├── 📁 Infrastructure
│   │   ├── ◆ exemple.com           ← entité
│   │   └── ◆ 93.184.215.14
│   ├── ¶ Hypothèses                 ← note
│   └── ↗ Mentions légales           ← lien web
└── Faux profils                     ← une autre enquête, avec sa propre clé
    └── …
```

## 2. Les quatre niveaux

| Niveau | Ce que c'est | Combien | Exemple |
|---|---|---|---|
| **Coffre** | le fichier `.hush`, ouvert avec le mot de passe | un par fichier | `Enquêtes.hush` |
| **Enquête** | un sujet, avec son graphe, sa chronologie, son historique et sa propre clé | autant qu'on veut | « Hébergeur suspect » |
| **Dossier** | un rangement à l'intérieur d'une enquête, imbricable | autant qu'on veut | `Preuves/Captures` |
| **Élément** | une chose rangée : fichier, image, note, lien, entité | autant qu'on veut | `whois.txt` |

- Un coffre peut contenir **une seule enquête** : c'est le cas le plus simple, pour qui veut « un
  fichier = une enquête ».
- Une enquête est l'unité que l'on **partage** (synchro Tor) ou que l'on **exporte seule** dans un
  autre `.hush` (`SYNC.md`). On ne partage jamais un dossier seul ni le coffre entier.

## 3. Les dossiers

### Ce qu'un dossier est

- Un dossier est **un élément comme un autre** (de type « dossier ») : il a un titre, une date, un
  auteur, une couleur, des notes, une source. Il a sa place dans l'historique. ✅
- Il appartient à **une seule enquête** et peut contenir d'autres dossiers, sans limite de profondeur. ✅
- Tout élément vit **à un seul endroit** : à la racine de l'enquête ou dans un dossier. ✅
  Pour classer une même chose de plusieurs façons, on utilise les **étiquettes** (ex. `#à-vérifier`,
  `#source-ouverte`), pas des copies.

### Ce qu'on peut faire avec

| Action | Comment | État |
|---|---|---|
| Créer un dossier | bouton « Nouveau dossier », ⇧⌘N, clic droit | 🔜 |
| Renommer | double-clic sur le nom, ou ↩ comme dans le Finder | 🔜 |
| Déplacer un élément ou un dossier | glisser-déposer dans la page Fichiers, ou « Déplacer vers… » | 🔜 |
| Ranger plusieurs éléments à la fois | sélection multiple (⌘-clic, ⇧-clic) puis glisser | 🔜 |
| Mettre à la corbeille | ⌫ ; un dossier part avec tout son contenu, et revient avec | 🔜 |
| Importer un dossier du Mac | glisser depuis le Finder : l'arborescence est gardée, les fichiers cachés (`.DS_Store`…) ignorés | ✅ |
| Exporter un dossier | « Exporter… » recrée un vrai dossier sur le Mac, avec tous ses fichiers | 🔜 |
| Modèle de dossiers | une enquête peut partir d'un modèle (`Preuves/`, `Personnes/`, `Infrastructure/`, `Sources/`) | ⏳ |

### Un dossier n'est pas une carte du graphe

Le graphe montre les **choses** (personnes, domaines, notes, preuves) et leurs liens ; les dossiers
sont du **rangement**. Donc :

- les dossiers n'apparaissent pas comme cartes sur le graphe ; 🔜 (aujourd'hui ils y sont)
- les éléments rangés dans un dossier apparaissent sur le graphe si on les y place ou s'ils sont
  reliés à quelque chose ; ✅ en partie
- plus tard, un dossier pourra s'afficher sur le graphe comme un **cadre** autour de ses éléments. ⏳

## 4. Les fichiers

### Ce qui se passe quand on ajoute un fichier

1. Hush lit le fichier, calcule son **empreinte SHA-256** (preuve qu'il n'a pas changé). ✅
2. Il le découpe en **morceaux de 1 Mio**, compresse ceux qui y gagnent, chiffre chacun. ✅
3. Un morceau déjà présent dans l'enquête n'est **pas stocké deux fois** (même fichier ajouté deux
   fois, ou deux versions d'un document qui se ressemblent). ✅
4. L'élément garde : le nom d'origine, le type (PDF, image…), la taille, l'empreinte, la date d'ajout,
   qui l'a ajouté, et la source si on la donne. ✅
5. **Le fichier d'origine n'est jamais modifié ni supprimé.** Hush propose seulement, une fois l'ajout
   terminé, de le mettre à la corbeille du Mac pour ne pas laisser de copie en clair. 🔜

### Renommer, remplacer, retrouver

- **Renommer** l'élément ne change pas l'empreinte : on sait toujours de quel fichier il s'agit. 🔜
- **Remplacer** par une nouvelle version (ex. capture mise à jour) : l'ancienne reste dans
  l'historique, on peut comparer les deux. 🔜
- **Fichier en double** : si on ajoute un fichier dont l'empreinte existe déjà dans l'enquête, Hush le
  dit et propose d'ouvrir l'existant. 🔜

### Ouvrir un fichier sans le laisser traîner

- **Aperçu dans Hush** (images, PDF, texte) : le fichier est déchiffré en mémoire seulement. 🔜
- **Ouvrir avec une autre app** (double-clic) : Hush le déchiffre dans un dossier temporaire privé
  (accès réservé à ton compte), et l'efface à la fermeture du coffre ou de Hush. ✅
  Si on modifie le fichier dans l'autre app, Hush propose de **reprendre la nouvelle version**. ⏳
- **Exporter** : écrit une copie en clair là où tu choisis ; c'est un choix conscient, Hush le dit. ✅
  Option « nettoyer les métadonnées » (EXIF, GPS, auteur PDF) à l'export. ⏳

### Limites

- Pas de limite de taille par fichier : une vidéo de 4 Go s'ajoute sans réécrire le coffre. ✅
- Un coffre peut grossir sans limite ; le **ménage** (après suppression définitive) récupère la place. ⏳

## 5. La page « Fichiers » de l'app

Aujourd'hui c'est une grille de tous les fichiers à plat. Elle devient **un vrai navigateur**, dans le
style du Hub :

```
┌───────────────────────────────────────────────────────────────────────────┐
│  Fichiers                                       [Nouveau dossier] [Ajouter]│
│  Hébergeur suspect › Preuves › Captures                         ▦  ☰      │
├───────────────────────────────────────────────────────────────────────────┤
│  📁 Captures        3 éléments        18 déc. 17:08                        │
│  📄 whois.txt       26 o · TXT        18 déc. 17:08     a1b2c3…            │
│  🖼 accueil.png     412 Ko · PNG      18 déc. 17:10     9f8e7d…            │
└───────────────────────────────────────────────────────────────────────────┘
```

- **Fil d'Ariane** pour remonter ; double-clic sur un dossier pour entrer dedans. 🔜
- **Deux affichages** : liste (nom, taille, type, date, empreinte courte) ou grille avec miniatures
  (générées en mémoire, jamais écrites sur le disque). 🔜
- **Glisser-déposer** : depuis le Finder pour ajouter là où l'on est ; entre dossiers pour ranger ;
  vers le Finder pour exporter. 🔜
- **Tri** par nom, date, taille, type ; **recherche** dans les noms. 🔜
- Le panneau de droite (le même que dans le graphe) montre le fichier sélectionné : aperçu,
  empreinte complète, source, notes, liens, historique. 🔜
- Les notes, liens web et entités apparaissent aussi ici, à leur place dans les dossiers : la page
  Fichiers montre **tout le contenu de l'enquête**, rangé ; le graphe montre **les relations**. 🔜

## 6. Historique

- Créer, renommer, déplacer, supprimer un dossier ou un fichier : chaque action est enregistrée,
  avec qui et quand. ✅ (création, suppression) 🔜 (renommer, déplacer)
- On peut revoir un dossier tel qu'il était à une date, et récupérer un fichier supprimé, même après
  avoir vidé la corbeille, tant que le ménage n'est pas passé. ✅

## 7. Questions à trancher

1. **Un élément dans plusieurs dossiers ?** Proposé : non, un seul endroit + des étiquettes.
2. **Dossiers au niveau du coffre** (une « bibliothèque » partagée entre enquêtes) ? Proposé : non ;
   un fichier peut être ajouté à deux enquêtes (chaque enquête a sa clé, donc deux copies chiffrées).
3. **Dossiers sur le graphe** ? Proposé : absents d'abord, puis en cadres.
4. **Proposer de supprimer l'original** après import ? Proposé : oui, en le mettant dans la
   corbeille du Mac, jamais sans demander.
