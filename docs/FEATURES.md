# Hush — fonctionnalités

Hush est un logiciel de recherche en sources ouvertes, libre (Apache-2.0), pour macOS d'abord.
**Un fichier `.hush` = un dossier compressé, chiffré par défaut** : on y range tout (le contenu
d'un dossier, des images, fichiers, textes, liens, graphes…), on le ferme, on le rouvre avec son mot
de passe, comme un coffre KeePassXC. Par exemple `projets.hush`.

Légende : **v0.1** = voulu pour les premières versions · *plus tard* = après.

> **Cette page est une liste d'idées, pas l'état de l'app.** Ce qui marche aujourd'hui est dans le
> [`README.fr.md`](../README.fr.md). Parmi les protections décrites ici, **n'existent pas encore** : Touch ID,
> la clé physique (YubiKey), le verrouillage automatique, le presse-papiers vidé tout seul, le raccourci
> panique, le coffre leurre et le ménage de l'historique.

---

## 1. Le fichier `.hush`, un dossier compressé et chiffré

- Un seul fichier contient tout : plusieurs projets, leurs dossiers et tous leurs éléments. **v0.1**
- Tout est compressé à l'intérieur ; les fichiers déjà compressés (photos, vidéos, zip) sont gardés
  tels quels. **v0.1**
- **Chiffré par défaut.** À la création, on peut choisir « sans chiffrement » (avertissement clair) :
  le fichier reste compressé et versionné, s'ouvre sans mot de passe, mais n'est plus protégé. **v0.1**
- Chiffrer plus tard un coffre non chiffré, ou retirer le chiffrement (avec confirmation). **v0.1**
- Ce n'est pas un zip : un `.hush` se lit avec Hush, la commande `hush`, ou tout programme qui suit
  le format, publié et libre (`docs/FORMAT.md`). **v0.1**
- Glisser un dossier entier dans Hush le range dedans avec son arborescence ; on peut le ressortir
  tel quel. **v0.1**
- Ouverture par mot de passe, plus un fichier clé facultatif. **v0.1**
- Chiffrement Argon2id + XChaCha20-Poly1305 ; toute modification du fichier est détectée. **v0.1**
- Les gros fichiers (images, vidéos) sont chiffrés par blocs : on ajoute 1 Go sans réécrire le coffre,
  et on ne déchiffre que ce qu'on ouvre. **v0.1**
- Déverrouillage par Touch ID (mot de passe gardé dans le Trousseau macOS). **v0.1**
- Verrouillage automatique : inactivité, veille, écran verrouillé. **v0.1**
- Récupérable : écriture sans risque de corruption, historique complet dans le fichier (voir §4),
  copie `.bak` au ménage. **v0.1**
- Alerte si un autre programme a modifié le fichier entre-temps. **v0.1**
- Changer le mot de passe sans tout rechiffrer. **v0.1**
- Copie chiffrée vers une clé USB ou un autre disque. **v0.1**
- Export en clair seulement à la demande, avec avertissement. **v0.1**
- Presse-papiers vidé 30 s après une copie ; rien en clair sur le disque (cache, aperçus, journaux). **v0.1**
- Partage d'un projet à plusieurs, sans compte, via Tor (voir §4 et `docs/SYNC.md`). *plus tard*
- À plusieurs : commentaires, questions attribuées, résumé des nouveautés, rôle lecture seule
  (voir `docs/SYNC.md` §5). *plus tard*

### Double authentification (A2F)

Le fichier est hors ligne : il n'y a pas de serveur pour vérifier un code à 6 chiffres reçu par SMS
ou affiché par une app (TOTP). Un tel code ne protégerait rien, car quelqu'un qui a copié le fichier
le contournerait. Dans Hush, **le second facteur participe à la clé** : sans lui, le fichier est
mathématiquement illisible.

- **Mot de passe + clé physique** (YubiKey ou clé FIDO2 compatible) : la clé physique calcule une
  partie de la clé de déchiffrement ; il faut la brancher et la toucher. **v0.1**
- **Mot de passe + fichier clé** : un fichier gardé ailleurs (clé USB). **v0.1**
- **Mot de passe + ce Mac** : une partie de la clé est gardée dans la puce de sécurité du Mac
  (Secure Enclave) ; le fichier copié sur une autre machine ne s'ouvre pas. Touch ID pour confirmer. *plus tard*
- Plusieurs facteurs peuvent se cumuler. Un écran « Sécurité » des Réglages montre lesquels sont actifs.
- Perdre un facteur ne doit pas tout perdre : d'où le **code de secours** ci-dessous.

### Résister au cassage du mot de passe

Quelqu'un qui copie le fichier peut essayer des mots de passe autant qu'il veut, chez lui : un
« 3 essais puis blocage » ou une autodestruction ne servent à rien, il garde des copies. La seule
défense est de rendre **chaque essai très coûteux** et **le nombre d'essais nécessaires gigantesque**.

- **Dérivation lente et gourmande** (Argon2id, 256 Mio de mémoire par essai) : quelques dixièmes de
  seconde pour toi, des siècles pour un attaquant face à un bon mot de passe ; niveau
  « paranoïaque » à 1 Gio en option. **v0.1**
- **Mot de passe fort imposé** : robustesse estimée en direct (temps de cassage affiché), refus des
  mots de passe trop faibles ou connus, générateur de phrases de passe (6 mots ou plus). **v0.1**
- **Second facteur** (ci-dessus) : avec une clé physique ou un fichier clé, même un mot de passe
  deviné ne suffit plus. **v0.1**
- **Rien à exploiter dans le fichier** : pas d'indice de mot de passe, pas de nom de projet ni de
  nom de fichier en clair, en-tête vérifié (on ne peut pas y affaiblir la dérivation). **v0.1**
- Avec une clé physique, c'est la clé elle-même qui bloque après quelques mauvais PIN. **v0.1**

### Autres protections

- **Code de secours partagé** : une clé de récupération découpée en 3 morceaux (partage de Shamir),
  confiés à 3 personnes de confiance ; 2 suffisent pour rouvrir le coffre, aucune seule ne peut le
  faire. Chaque morceau s'imprime en QR code ou en mots. **v0.1**
- **Clé matérielle** (YubiKey, FIDO2) à la place ou en plus du fichier clé (voir A2F). **v0.1**
- **Raccourci panique** : une touche verrouille tous les coffres, ferme les fenêtres, efface les clés
  de la mémoire et vide le presse-papiers. **v0.1**
- **Coffre leurre** : un second mot de passe ouvre un faux coffre crédible si on te force à ouvrir
  le fichier, sans que l'on puisse prouver qu'il en existe un autre. *plus tard*
- **Aucune trace dans macOS** : pas d'indexation Spotlight, pas d'aperçu Quick Look du contenu, pas
  d'entrée dans les fichiers récents, pas de miniatures ni de caches ; seule l'icône du fichier est
  visible. **v0.1**

## 2. Ce qu'on range dedans

Chaque élément vit dans un dossier, peut porter des étiquettes, être marqué en favori, relié à d'autres
et posé sur un tableau. Il garde sa date d'ajout, sa source et son empreinte SHA-256.

| Élément | Exemples | Ce que Hush en fait | |
|---|---|---|---|
| Dossier | Infrastructure, Personnes, Preuves | arborescence libre, glisser-déposer | **v0.1** |
| Image | capture, photo, logo | aperçu, zoom, annotations, EXIF et GPS | **v0.1** |
| Fichier | PDF, `.eml`, `.docx`, vidéo, archive | aperçu Quick Look, métadonnées | **v0.1** |
| Texte | note, transcription, hypothèse | éditeur Markdown, liens vers d'autres éléments | **v0.1** |
| Lien | URL d'un profil, d'une page | titre, date, et la capture que tu y joins | **v0.1** |
| Entité | domaine, IP, email, pseudo, téléphone, lieu, crypto | fiche avec tes notes, liens et preuves | **v0.1** |
| Tableau | mur de recherche | cartes et flèches (voir §6) | **v0.1** |
| Chronologie | frise d'événements | placement automatique des éléments datés | **v0.1** |
| Tableur | liste d'IP, de comptes | tri, filtres, export CSV | *plus tard* |
| Identité | personne, organisation | alias, comptes liés, photos, notes | *plus tard* |

- Glisser-déposer depuis le Finder vers le coffre, et du coffre vers un tableau. **v0.1**
- Recherche plein texte dans tout le coffre. **v0.1**

## 3. Le suivi des projets

- **Réglages** = les réglages du fichier ouvert : mot de passe, fichier clé, chiffrement oui/non,
  verrouillage automatique, ménage de l'historique. Rien d'autre. **v0.1**

- Étiquettes, résumé. **v0.1**
- Liste des projets avec recherche et filtres. **v0.1**
- Journal automatique horodaté de chaque action, chaîné (on voit s'il a été trafiqué). **v0.1**
- Questions ouvertes à cocher (voir §13). **v0.1**
- **Modèles de projet** : une structure prête à l'emploi (dossiers, questions de départ, tableaux),
  par exemple « Phishing », « Usurpation d'identité », « Infrastructure » ; on peut enregistrer
  un projet comme modèle. **v0.1**
- **Corbeille du coffre** : ce que tu supprimes reste récupérable jusqu'au ménage (§4), puis disparaît
  pour de bon. **v0.1**

### Faire entrer les choses dans le coffre

- **Capture rapide** : un raccourci global (⌘⇧H) ou le menu Partager de macOS envoie une capture
  d'écran, une URL, un texte ou un fichier dans le projet ouvert, sans quitter ce que tu fais ;
  une petite fenêtre permet de choisir le dossier et d'ajouter une note. **v0.1**
- **Archive de page web** : depuis le menu Partager de Safari, la page affichée est enregistrée en
  un seul fichier (HTML, images, styles), telle qu'elle était, avec son URL et la date ; elle reste
  consultable même si elle disparaît en ligne. Hush ne télécharge rien lui-même : il garde ce que
  ton navigateur a déjà chargé. **v0.1**
- **Annotation d'images** : flèches, cadres, texte, flou. L'image annotée devient une nouvelle pièce
  liée à l'originale, qui reste intacte (§10). **v0.1**

## 4. L'historique, comme Git

Tout le coffre est versionné à l'intérieur du fichier `.hush`, chiffré lui aussi.

- **Versions automatiques** : chaque modification est enregistrée (regroupées toutes les 30 s),
  rien ne se perd jamais. **v0.1**
- **Versions marquées** (l'équivalent d'un *commit*) : tu figes l'état du projet avec un message
  (« identification de l'hébergeur »), ton nom et la date. **v0.1**
- **Historique** : la liste de toutes les versions, automatiques et marquées, projet par projet ou pour un
  seul élément (« toutes les versions de cette note »). **v0.1**
- **Comparer deux versions** (*diff*) : éléments ajoutés, supprimés, modifiés ; texte ligne à ligne ;
  tableau avant / après avec les cartes et flèches qui ont bougé. **v0.1**
- **Revenir en arrière** : restaurer un élément, un dossier, un projet ou tout le coffre à une
  version donnée, sans effacer ce qui a été fait depuis (la restauration devient une nouvelle
  version). **v0.1**
- **Qui a écrit quoi** (*blame*) : pour chaque ligne d'une note, la version, l'auteur et la date. **v0.1**
- **Jalons** (*tags*) : marquer une version importante (« rapport envoyé au client le 12/01 »). **v0.1**
- **Pistes** (*branches*) : explorer une hypothèse à part sans toucher au projet principal,
  puis la garder ou l'abandonner. *plus tard*
- **Fusion** (*merge*) d'une piste dans le projet principal, avec résolution des conflits côte à
  côte. *plus tard*
- **Synchronisation** (*push / pull*) entre les copies du même coffre (deux Macs, ou une équipe),
  **sans compte et via Tor** : tu choisis juste un nom, tu invites par un code, et les copies se
  parlent de service onion à service onion, sans serveur ni IP exposée. Voir `docs/SYNC.md`. *plus tard*
- **Doublons évités** : un même fichier ajouté deux fois n'est stocké qu'une fois. **v0.1**
- **Ménage** (*gc*) : supprimer pour de bon les anciennes versions automatiques au-delà d'une durée
  choisie, en gardant les versions marquées et les jalons. **v0.1**

## 5. Ce que Hush n'est pas

Hush **ne cherche rien tout seul** et ne fournit aucune source. Il sert à **ranger, relier, suivre et protéger**
ce que tu trouves. Il ne fait aucune requête réseau sur ce que tu cherches, sauf si tu cliques : pour ouvrir un lien ou
compléter une adresse IP, seulement par Tor (§8), ou pour lancer une recherche sur une API que tu as branchée toi-même,
avec ta clé (Exploration, §18). Sinon, il ne se connecte que pour savoir
s'il existe une nouvelle version de lui-même (§17), pour les rues de la carte du monde si tu les actives (§8), la
synchronisation par Tor si tu l'actives (§4), et l'horodatage des preuves si tu le demandes (§10).

## 6. L'accueil : le graphe

La page d'accueil d'un projet, c'est son graphe.

- Tous les éléments du projet en cartes, reliés par des flèches légendées (« héberge », « même
  auteur », « a payé »…). **v0.1**
- Cartes déplaçables, couleurs, cadres de groupe, post-it. **v0.1**
- Plusieurs tableaux par projet : un par hypothèse. **v0.1**
- Zoom, mini-carte, alignement automatique. **v0.1**
- Les éléments présents dans plusieurs projets sont signalés (« vu aussi dans Phishing banque »). **v0.1**

## 7. Le cheminement

Le chemin parcouru pendant le projet, de la première trouvaille à la conclusion.

- Fil vertical : chaque étape est un élément ajouté ou relié, avec la raison (« trouvé dans le code
  source de la page »). **v0.1**
- Construit tout seul à partir de l'historique (§4) ; tu peux le réécrire, fusionner ou masquer des étapes. **v0.1**
- Cliquer sur une étape montre le graphe tel qu'il était à ce moment-là. **v0.1**
- **Rejouer** : le graphe se construit sous tes yeux, étape par étape. *plus tard*

## 8. La carte et le globe

- Globe 3D noir, pays en relief fin, atmosphère bleue ; les éléments qui ont un lieu (adresse, GPS
  d'une photo, IP localisée par toi) apparaissent en points. **v0.1**
- Survoler un pays : une carte s'y accroche par un trait et liste les éléments qui s'y trouvent. **v0.1**
- Les flèches du graphe deviennent des arcs sur le globe (un serveur en Allemagne, un paiement aux
  Pays-Bas…). **v0.1**
- Zoomer passe du globe à une carte plate, avec regroupement des points proches. **v0.1**
- Le globe et la carte prennent toute la fenêtre, comme le graphe, et ont le même dessin : fond noir, terres en points, traits blancs. **v0.4**
- Hors ligne par défaut : les pays et les villes sont fournis avec l'app. Les rues sont en option : Hush demande avant,
  les prend par petits morceaux sur le GitHub du projet au fil du zoom, et n'en garde rien. GitHub peut deviner la zone
  regardée. Sans connexion, la carte s'arrête aux villes. **v0.4**
- De près, les bâtiments, les quais et les pistes d'aéroport apparaissent avec les rues, et un bouton « 3D » donne leur
  hauteur aux bâtiments (trois étages quand OpenStreetMap ne la connaît pas). **v0.4**
- Une adresse dit ce qui l'empêche d'être placée : rue, ville, pays ou coordonnées. Quand les rues sont affichées, Hush
  cherche celle de l'adresse dans la carte de sa ville et y met le point ; l'adresse ne quitte pas l'ordinateur. **v0.4**
- Le point se met au numéro de la maison dans la quarantaine de pays qui publient leurs adresses, sur la rue ailleurs. Il
  porte le nom de sa carte. **v0.4**
- Un clic sur une carte ouvre ses détails, à l'opposé de la barre latérale. Si elle nomme un lieu (adresse, coordonnées,
  quartier, ville, commune, arrondissement, code postal, département, région, pays, continent, fuseau horaire), un trajet
  ou une adresse IP, une épingle ouvre sa carte dans un bloc au-dessus des détails, fermé au départ. Un clic l'ouvre en
  grand, où l'on reste autour du lieu. Un double clic modifie la carte.
- Une adresse IP est cherchée dans un annuaire gardé sur l'ordinateur. Sa zone est estimée : un cercle, jamais un point.
  « Compléter par Tor » demande aux registres publics à qui est la plage, sans jamais contacter l'adresse.
- Sur Mac, la flèche d'un lien montre le site par Tor au-dessus des détails. Rien n'est gardé une fois fermé. Sur Windows et
  Linux, elle ouvre encore le navigateur.

## 9. La chronologie

- Frise des éléments datés (date d'un fichier, d'une photo, d'un message, ou ajoutée à la main). **v0.1**
- Zoom de l'année à la minute, périodes et événements sur plusieurs pistes (une par personne ou lieu). **v0.1**
- Liée au graphe et à la carte : choisir une période ne montre que ce qui s'y passe. **v0.1**

## 10. Les preuves

La chaîne de garde, utile si le projet finit chez un avocat ou la police.

- Liste de toutes les pièces : empreinte SHA-256, date de capture, source (URL, appareil, personne),
  qui l'a ajoutée. **v0.1**
- Une pièce n'est jamais modifiée : une capture annotée devient une nouvelle pièce liée à l'originale. **v0.1**
- Export d'un bordereau des preuves (Markdown, PDF plus tard) que l'on peut vérifier fichier par fichier. **v0.1**
- **Horodatage vérifiable** : prouver qu'une pièce existait à une date donnée. Seule son empreinte
  part (jamais la pièce), vers un service d'horodatage indépendant (RFC 3161, ou OpenTimestamps
  ancré dans Bitcoin). Le reçu est gardé dans le coffre et vérifiable par n'importe qui. Optionnel,
  pièce par pièce, et envoyé par Tor si la synchronisation Tor est active. *plus tard*

## 11. La galerie

- Toutes les images du projet en grille, triées par date, lieu ou dossier. **v0.1**
- Métadonnées des photos (appareil, date, GPS) lues sur le fichier, sans connexion. **v0.1**
- Comparaison de deux images côte à côte, avec curseur avant / après. **v0.1**
- Doublons et images presque identiques repérés (empreinte perceptuelle, calculée sur ta machine). *plus tard*

## 12. Les hypothèses

- Chaque hypothèse avec ses preuves **pour** et **contre**, glissées depuis le graphe ou la galerie. **v0.1**
- Indicateur de solidité, calculé sur les preuves contre plutôt que pour, pour éviter de ne garder que
  ce qui confirme ce qu'on pense. *plus tard*
- Une hypothèse peut avoir son propre tableau (§6) et, plus tard, sa piste dans l'historique (§4). **v0.1**

## 13. Les questions ouvertes

- Ce qu'on ne sait pas encore, rattaché aux éléments concernés, avec une priorité. **v0.1**
- Cochée, une question garde sa réponse et l'élément qui l'a résolue. **v0.1**

## 14. Les autres vues

- **Horloge 24 h** : à quelles heures une cible agit (publications, messages, connexions notées) ;
  fait souvent apparaître un fuseau horaire. Construite à partir des éléments datés. *plus tard*
- **Liens entre projets** : sur l'accueil du coffre, les éléments communs à plusieurs projets, en
  petit graphe. **v0.1**
- **Comparaison** : deux éléments côte à côte (deux profils, deux sites, deux documents), ressemblances
  surlignées. *plus tard*
- **Mode présentation** : le cheminement (§7) en plein écran, étape par étape, avec le graphe qui se
  construit, pour présenter le projet à un client ou une équipe. *plus tard*

## 15. Les exports

- Export Markdown et JSON, avec sources, empreintes de preuve et journal. **v0.1**
- Export PDF. *plus tard*
- Caviardage des données sensibles avant partage. *plus tard*
- **Nettoyage à l'export** : métadonnées retirées des photos (EXIF, GPS, appareil) et des documents
  (auteur, logiciel, historique de révision) au moment où ils sortent du coffre ; les originaux
  restent intacts dedans. Activé par défaut, désactivable par export. **v0.1**
- **Rapport signé** : chaque export porte une signature Ed25519 et l'empreinte de chaque pièce ;
  `hush verifier rapport.md` (ou n'importe quel outil Ed25519) montre s'il a été modifié après coup.
  La clé publique peut être donnée au destinataire à l'avance. **v0.1**

## 16. Les interfaces

- App macOS, fond noir. **v0.1**
- Commande `hush` dans le terminal (ouvrir, lister, ajouter, exporter, récupérer). **v0.1**
- Linux et Windows, grâce au cœur en Rust. *plus tard*
- **iPhone et iPad** : lire ses projets, prendre des photos et des notes directement dans le coffre
  (rien ne passe par la pellicule), synchronisées par Tor avec le Mac. *plus tard*

## 17. Éthique et vie privée

- Aucune télémétrie. Aucune requête réseau, sauf les rues de la carte du monde et la synchronisation Tor si tu les actives,
  un lien ou une adresse IP que tu ouvres par Tor (§8), une recherche que tu lances dans Exploration (§18),
  et les mises à jour : au démarrage puis quatre fois par jour, Hush demande à GitHub le numéro de la dernière
  version. La demande ne dit rien de toi ni de tes projets, mais GitHub voit ton adresse IP. Hush n'installe
  que ce qui est signé par sa clé, qui n'est pas sur GitHub. Dans Réglages › L'app, tu peux couper le
  téléchargement automatique : Hush te prévient alors seulement.
- Rappel du cadre légal (RGPD) quand la cible est une personne physique.

## 18. L'Exploration

- **Connecter une API** avec son adresse et sa propre clé, dans un en-tête ou dans le lien, par Tor ou en direct.
- **Écrire ses recherches** : le lien ou le contenu envoyé, avec des cases entre accolades (`{domaine}`), et ce que devient
  chaque partie de la réponse (titre, détail, photo de profil, image, lien, position). Un essai lit la réponse et propose.
- **Voir ce qui part** avant chaque recherche : vers qui, quelles valeurs, si la clé part, si ton adresse IP se voit.
- **Choisir les résultats** avant de les ajouter. Hush dit lesquels sont déjà dans le projet, et propose de compléter la
  carte ou d'en créer une autre. L'ajout entier s'annule d'un coup.
- Un lieu va aussi dans la Cartographie, une date dans la Chronologie, une image dans la Médiathèque.
- **Photo de profil** sur une carte : trouvée, prise dans la Médiathèque ou choisie sur l'ordinateur. L'icône du type reste.
- Les réglages et les clés sont chiffrés avec la clé du coffre, dans un fichier de cet ordinateur : ni dans le projet, ni dans
  l'historique, ni dans les exports, ni chez les membres. Un coffre sans mot de passe ne peut pas garder de clé.
