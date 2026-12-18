# Hush — design de l'app macOS

**Principe : la même fenêtre que le Hub de Nook, avec l'identité de Hush.**
On reprend la structure, les mesures et les composants du Hub (`apps/mac/Sources/Shell/Hub/FlowHub.swift`
dans Nook), et on change trois choses : le personnage (le chat de Hush au lieu des Mochis), une seule
couleur d'accent (le bleu du chat), et le tableau d'enquête, qui n'existe pas dans Nook.

---

## 1. Ce qu'on garde du Hub de Nook

| Élément | Mesure Nook | Hush |
|---|---|---|
| Fond fenêtre et barre latérale | noir pur `#000000` | identique |
| Barre latérale | 204 pt, marges 10, titre 16 gras | identique |
| Grande carte des pages | coins 20, bord blanc 7 %, marge 10 | identique |
| Bandeau de titre (`HubHero`) | 68 pt, coins 12, titre 20 gras, sous-titre 11,5 | identique, le chat à la place des Mochis |
| Élément de la barre latérale | 28 pt de haut, coins 7, icône 12,5, sélection blanc 9,5 % + bord 14 % | identique |
| Étiquette de section | 10,5 gras, majuscules, espacement 1,1, `#6B7079` | identique |
| Cartes (`HubCard`) | coins 10, bord blanc 9 % | identique |
| Bouton principal | blanc `#F5F6F8`, texte `#0A0B0E`, 28 pt, coins 8 | identique |
| Bouton secondaire | blanc 6 %, bord 10 % | identique |
| Onglets (`HubSegmentedTabs`) | pilules 28 pt, l'actif en blanc | identique |
| Champ de recherche en haut de la barre latérale | oui | recherche dans tout le coffre |
| Réglages derrière un bouton en bas de la barre latérale | oui, le menu glisse | identique |
| Animations | ressort 0,25 / 0,85 | identiques |

Textes : `#F5F6F8` (titres), `#E1E3E6` (corps), `#8E939C` (secondaire), `#6B7079` (discret).
Lignes : blanc 7–8 %. Danger : `#FF453A`. Police : SF Pro, SF Mono pour les valeurs techniques
(domaines, IP, empreintes).

## 2. Ce qui change : l'identité de Hush

### Le chat
- Le chat de CollectAndTrack **dans ses couleurs d'origine, bleu et blanc** : blanc brillant à contours
  bleus, clin d'œil, pièce-patte bleue au-dessus de la tête. On ne le recolore pas pour le fond noir :
  il garde exactement le même rendu partout. Pour Hush, il pose **une patte sur la bouche** (« chut »)
  dans le logo.
- Il remplace Mochi partout où Nook le met : à côté du nom en haut de la barre latérale (24 pt),
  et dans le bandeau de titre des pages, à 32 % d'opacité, où il se promène ou dort.
- États : il dort quand le coffre est verrouillé, se réveille à l'ouverture, cligne de l'œil quand
  un point d'étape est enregistré, dresse les oreilles quand un élément apparaît dans une autre enquête.

### Une couleur : le bleu du chat
- **Accent = le bleu du chat d'origine** (`#4C9BFF` en attendant de le relever sur l'image du chat),
  et seulement pour : la sélection sur le tableau, les liens entre éléments,
  le cadenas « chiffré », les nouveautés. Tout le reste reste blanc sur noir, comme Nook.
- Coffre **non chiffré** : cadenas ouvert ambre `#F59E0B` dans la barre latérale et le bandeau,
  toujours visible, pour qu'on ne l'oublie jamais.
- Gravité des constats : info gris, notable ambre, risque rouge `#FF453A`.

### Le tableau d'enquête
- Fond noir avec un **quadrillage très discret** (blanc 4 %, pas de 24 pt), clin d'œil au plan
  d'architecte, invisible quand on dézoome.
- Cartes : noir, coins 10, bord blanc 9 %, titre 12,5 en SF Mono pour les valeurs, type en 11 discret.
  Carte sélectionnée : bord bleu, fond bleu 8 %.
- Liens : traits fins gris, bleus quand l'un des deux éléments est sélectionné, avec leur étiquette
  (« résout vers », « hébergé par »).
- Les images apparaissent en vignette dans leur carte ; les dossiers en pile de cartes.

## 3. La fenêtre

```
┌──────────────┬──────────────────────────────────────────────────────────┐
│ (chat) Hush  │ ┌──────────────────────────────────────────────────────┐ │
│ [Rechercher] │ │ Hébergeur suspect     (chat) [Présenter] [Point d'étape]│ │ bandeau
│              │ │ 4 éléments · enregistré il y a 2 min                  │ │
│  Accueil     │ ├──────────────────────────────────────────────────────┤ │
│ ENQUÊTES     │ │ [Graphe] [Cheminement] [Carte] [Chronologie]          │ │ vues
│ • Hébergeur  │ │                                                      │ │
│ • Faux prof. │ │        exemple.com ──── 93.184.215.14 ──── AS15133   │ │
│ • Phishing   │ │                              │                       │ │
│ + Nouvelle   │ │                         capture.png                  │ │
│ ENQUÊTE      │ │                                                      │ │
│  Hypothèses  │ │                                                      │ │
│  Questions 3 │ │                                                      │ │
│  Preuves     │ │                                                      │ │
│  Galerie     │ │                                                      │ │
│  Fichiers    │ │                                                      │ │
│  Historique  │ └──────────────────────────────────────────────────────┘ │
│ (cadenas) enquete.hush                                                  │
│ Réglages     │                                                          │
└──────────────┴──────────────────────────────────────────────────────────┘
```

- **Pas de section Outils** : Hush ne recherche rien, il range, relie et protège.
- **Barre latérale** : le chat et « Hush », la recherche dans le coffre, *Accueil* (le coffre entier :
  enquêtes récentes et **liens entre enquêtes** en petit graphe), la liste des *Enquêtes* (pastille
  d'état, « + Nouvelle »), puis les pages de l'enquête ouverte :
  - *Hypothèses* : une colonne par hypothèse, preuves pour en haut, contre en bas ;
  - *Questions* : liste à cocher, le nombre de questions ouvertes en badge ;
  - *Preuves* : tableau dense (pièce, empreinte en SF Mono, date, source), bouton « Bordereau » ;
  - *Galerie* : grille de vignettes, comparaison avant / après en sélectionnant deux images ;
  - *Fichiers* : l'arborescence du dossier rangé dans le `.hush`, façon Finder ;
  - *Historique* : versions, points d'étape, jalons, comparaison.
  En bas : le nom du fichier avec son cadenas (clic = verrouiller), puis Réglages.
- **Réglages** : seulement ceux du fichier ouvert (mot de passe, fichier clé, chiffrement, verrouillage
  automatique, ménage de l'historique). Le menu glisse comme dans Nook.
- **Page d'une enquête** : le bandeau, puis quatre vues des mêmes éléments, en onglets :
  - *Graphe* (l'accueil) : cartes et flèches sur le quadrillage discret ;
  - *Cheminement* : fil vertical des étapes, de la première trouvaille à la conclusion ;
  - *Carte* : le globe noir de CollectAndTrack, pays en relief fin, points et arcs bleus, carte de pays
    accrochée par un trait au survol ; zoomer passe à la carte plate ;
  - *Chronologie* : frise horizontale, pistes par personne ou lieu ; bascule *Frise / Horloge 24 h*
    (cadran circulaire, activité par heure, fuseau probable en dessous).
  Choisir un élément dans une vue le sélectionne dans les trois autres.
- **Comparer** : sélectionner deux éléments (⌘-clic) puis « Comparer » ouvre une feuille côte à côte,
  ressemblances surlignées en bleu.
- **Présenter** (bouton du bandeau) : plein écran noir, le cheminement étape par étape, flèches ← →,
  le graphe se construit au fil des étapes, le chat en bas à droite.
- **Inspecteur** : à droite, sur demande (⌘I), le détail de l'élément choisi, ses notes, ses preuves
  et son historique.

## 4. Les écrans hors fenêtre principale

- **Ouvrir un coffre** : noir, le chat endormi au centre, le nom du fichier, le champ mot de passe,
  Touch ID, « Fichier clé… ». Erreur : le chat secoue la tête, texte rouge sous le champ.
- **Nouveau coffre** : nom, emplacement, mot de passe avec jauge de robustesse, fichier clé facultatif,
  et la case « Chiffrer ce coffre » cochée par défaut ; la décocher affiche l'avertissement ambre.
- **Icône du fichier `.hush` dans le Finder** : un document noir avec la patte bleue ; cadenas ouvert
  ambre en coin si le coffre n'est pas chiffré.
- **Icône de l'app** : le chat, patte sur la bouche, sur fond noir arrondi macOS.

## 5. Règles

- Noir pur partout, comme Nook. Pas de dégradé ni de flou, sauf le reflet du bandeau repris de Nook.
- Le bleu est rare : s'il est partout, il ne signale plus rien.
- Le chat ne gêne jamais : jamais par-dessus le contenu, toujours derrière le texte du bandeau.
- Valeurs techniques en SF Mono, copiables d'un clic.
- Tout l'interface en français et en anglais dès la v0.1.
