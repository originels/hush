# Hush — design de l'app macOS

**Principe : le graphe prend toute la fenêtre, et le reste flotte dessus.** Fond noir, contours clairs, du
blanc et des gris.

## 1. Couleurs et formes

Tout est dans `apps/mac/Sources/DesignSystem/Theme.swift`.

| Rôle | Valeur |
|---|---|
| Fond | noir pur `#000000` |
| Titres, corps | `#F5F6F8`, `#E1E3E6` |
| Texte secondaire, discret | `#8E939C`, `#6B7079` |
| Sélection, élément actif | blanc `#F5F6F8`, avec du texte `#0A0B0E` dessus |
| Interrupteur allumé | gris `#8E939C`, son bouton est blanc |
| Entités et dossiers, liens | gris `#C9CCD2`, `#9AA1AC` |
| Synchronisation : connectée, en cours, arrêtée | `#F5F6F8`, `#B0B3B9`, `#6B7079` |
| Attention, danger, réussite | `#F59E0B`, `#FF453A`, `#34D399` |
| Contour de ce qui flotte | blanc à 26 % |
| Coins des cartes, panneaux et menus | 18 pt, ou une capsule |
| Animations | ressort 0,25 / 0,85 |

- **Pas de bleu** : la sélection et ce qui est actif sont blancs. Les couleurs ne servent qu'aux alertes, aux types de
  fichiers et aux cartes que l'on colore soi-même.
- Un coffre **non chiffré** le dit toujours, en toutes lettres.
- Police du système ; chasse fixe pour les valeurs techniques (domaines, adresses, empreintes).
- Pas de dégradé ni de flou.

## 2. Le logo

Un **H fait de deux cartes et de leurs liens**, comme sur le graphe. Il est dessiné dans le code
(`HushLogo.swift`), sans image.

## 3. La fenêtre

- **Accueil** : les projets du coffre, et de quoi en créer, en ajouter ou en rejoindre un.
- **Un projet** s'ouvre sur son **graphe**. La **Médiathèque** montre les mêmes pièces, rangées.
- **Barre latérale** : une capsule qui flotte à gauche ou à droite, repliée en icônes ou dépliée. Topologie
  (le graphe), Cartographie, Chronologie, Médiathèque, Journal, Corbeille, Membres, l'état de la synchronisation, puis « Sortir du projet ».
- **Panneaux** : Journal et changements, Corbeille, Membres et Tor s'ouvrent à côté de la barre, sans
  quitter le graphe.
- **Réglages** : une seule fenêtre, pour l'app, le coffre et le projet ouvert.

## 4. Le graphe

- Une carte par élément : son logo ou son icône, son titre, son type, puis ses détails, dans l'ordre choisi.
- Des liens qui partent des prises de la carte, avec leur étiquette.
- Une barre d'outils flottante : sélection, main, flèche, trait, texte, note, cadre, ajouter.
- Clic : sélectionne. Double-clic : ouvre. Clic droit : tout le reste.
- La même fenêtre sert à ajouter et à modifier une carte.

## 5. Règles

- Les logos des services sont dans l'app : les afficher n'envoie **aucune requête**.
- Ils sont en une seule couleur, celle du texte.
- Une action qui supprime, exclut ou partage dit ce qu'elle fait avant de le faire.
- Le français est la langue du code ; chaque texte est traduit dans `i18n/`.
