# Synchronisation sans compte, via Tor — brouillon

**Principe : un `git push / pull` entre les copies d'un même projet, sans serveur, sans compte,
sans adresse IP exposée.** Chaque appareil qui synchronise devient un *service onion* Tor ; les copies
se parlent directement à travers le réseau Tor. Personne, pas même nous, ne voit qui synchronise
avec qui.

> **À lire d'abord.** Les parties 2 à 6 décrivent le but. Ce qui existe est en §0 bis, §1 bis, §4 bis et
> §8 bis. Il manque notamment : cacher l'adresse Tor aux non-membres, et changer la clé d'un projet quand
> un membre en sort.

Statut : **faits** — le partage par fichier (§0 bis), les identités signées et les membres (§5),
la synchronisation directe par Tor et par un autre membre (§8 bis). **Plus tard** : le relais (§6),
les ponts Tor, la synchronisation des seules versions manquantes.

---

## 0. Qui stocke quoi

**Il n'y a pas de fichier central.** Chacun garde **son propre fichier `.hush`**, sur son Mac, avec son
propre mot de passe. La synchronisation recopie des objets chiffrés d'un fichier à l'autre, comme
`git clone` puis `git pull` : chaque copie est complète et marche hors ligne.

On ne partage pas un coffre, on partage **un projet**. Exemple :

```
 projets.hush de user1 (son mot de passe)        coffre.hush de user2 (son mot de passe)
 ┌───────────────────────────────┐               ┌───────────────────────────────┐
 │ Phishing banque   (privée)    │               │ Ses propres projets (privés)  │
 │ Faux profils      (privée)    │               │                               │
 │ Hébergeur suspect (partagée) ◄├──── Tor ──────┤► Hébergeur suspect (partagée) │
 └───────────────────────────────┘               └───────────────────────────────┘
```

- user1 **n'envoie jamais son fichier**. Pour se connecter, il suffit d'un **code d'invitation**.
- user2 reçoit **seulement le projet partagé**, qu'il range dans un nouveau fichier ou dans un
  coffre qu'il a déjà. Il ne voit ni les autres projets de user1, ni leur nombre, ni leurs noms.
- S'ils ne veulent pas passer par Internet du tout, user1 peut aussi **exporter le projet seul** dans
  un petit `.hush` (avec un mot de passe à usage unique) et le donner sur une clé USB ; user2
  l'importe, puis ils peuvent synchroniser par Tor plus tard s'ils le souhaitent.

### Les mots de passe et les clés

Il y a deux étages, et c'est ce qui répond à « est-ce le même code pour déchiffrer » :

| Étage | Pareil pour les deux ? | Rôle |
|---|---|---|
| **Mot de passe** | **non**, chacun le sien | ouvre son propre fichier `.hush` |
| **Clé du coffre (DEK)** | **non**, chacun la sienne | protège son coffre et la liste de ses projets |
| **Clé du projet (EK)** | **oui**, la même | chiffre les objets du projet partagé |

- La clé du projet est tirée au hasard par Hush ; personne ne la tape ni ne la voit.
- À l'invitation, elle est transmise une seule fois dans le canal protégé, puis rangée chez user2
  dans **son** trousseau, protégé par **son** mot de passe (`FORMAT.md` §2.2).
- Les objets du projet sont donc identiques dans les deux fichiers et passent tels quels d'un
  fichier à l'autre, sans jamais être déchiffrés en route.
- user1 change son mot de passe : rien ne change pour user2. user2 oublie le sien : user1 n'est pas
  touché (mais user2 doit récupérer le projet à nouveau, par une nouvelle invitation).

## 0 bis. Partager par fichier (fait)

Les rôles ne concernent **que la synchro**. Qui a un fichier et son code fait ce qu'il veut de ce qu'il
contient, dans son coffre à lui (`vault/share.rs`, `vault/copy.rs`).

- **Partager…** (menu « … » d'un projet, ou `hush share`) écrit **un ou plusieurs projets** dans un seul
  `.hush`, fermé par **un code** de 20 caractères tiré au hasard et gardé nulle part. Ni le coffre, ni son
  mot de passe, ni la place de celui qui partage n'y sont ; les projets non cochés non plus, même leur nom.
- Un partage **ne se reprend pas** : la personne garde sa copie et peut la donner. Il contient tout le
  passé : anciennes versions, corbeille, pseudos des membres. L'app le dit avant d'écrire le fichier.
- **L'ouvrir** : double-clic, ou « Ajouter un projet » sur l'accueil (`hush receive`). Hush montre les
  projets du fichier (`look_into`), on coche ceux qu'on veut. Sans coffre ouvert, le fichier attend.
  - **Membre** (une clé du compte a un rôle dans le projet) : c'est le même projet, il reçoit ce qui lui
    manque.
  - **Pas membre**, ou exclu depuis : il devient **son propre projet**, avec un nouvel identifiant et une
    nouvelle clé. Il en est propriétaire, seul membre, et il ne se synchronise jamais avec l'original.
    Les anciennes versions gardent leurs auteurs et leurs signatures. Cette règle ne joue que pour un
    fichier ouvert à la main : la synchro ne crée jamais de copie.
- **Mettre à jour sa copie** : avec un partage plus récent, on ajoute les nouveautés à la copie, ou on en
  crée une autre.
- **Fusionner dans l'original** (`hush merge`) : qui a la copie et peut écrire dans l'original y met ses
  changements, en **une seule version** signée par lui. Le point de départ est la dernière version commune,
  ou la dernière fusion (`InvRef.copy_of`). Aperçu avant, conflits à trancher comme d'habitude, le titre et
  les membres de l'original ne changent pas. La copie reste, à garder ou à supprimer.
- **Le type du fichier se lit sans mot de passe** (drapeaux `SHARE` et `BACKUP` de l'en-tête) pour demander
  le code ou le mot de passe. Qui trouve le fichier peut donc savoir ce que c'est, rien de son contenu.
  Une version de Hush d'avant ces drapeaux refuse d'ouvrir ces fichiers.

### Sauvegarder (fait)

Un partage est pour quelqu'un d'autre, une **sauvegarde** est pour soi (`vault/backup.rs`).

- **Sauvegarder…** (menu « … » d'un projet, Réglages › Ce coffre, ou `hush backup`) écrit les
  projets cochés dans un `.hush` fermé par un **mot de passe choisi**. Il contient l'historique, les brouillons
  du mode manuel, et la **place** : la clé qu'on a dans chaque projet (`Root.places`). Le fichier est
  relu en entier avant de remplacer celui qui avait ce nom.
- **Ajouter un projet** (accueil, double-clic, ou `hush receive`) la rouvre : l'appareil signe désormais avec la clé retrouvée : même rôle, versions d'avant toujours à
  soi. **Le profil ne voyage pas** : on apparaît sous le pseudo de l'appareil.
- La place n'est pas prise si l'appareil a déjà un rôle dans le projet, ou si cette clé n'en fait plus
  partie. La synchro ne prend jamais de place : seul un fichier ouvert à la main le peut.
- Un projet déjà là reçoit ce qui lui manque, rien n'est effacé.
- **Limites** : qui a le fichier et son mot de passe peut prendre la place. La même place sur deux
  appareils allumés à la fois donne deux fois la même adresse Tor. Une sauvegarde ne se met pas à jour.
  Les liens d'invitation n'y sont pas.

## 1. Ce que voit l'utilisateur

1. **Il choisit un pseudo**, par exemple `renard`. Pas d'email, pas de compte, pas d'inscription.
   Hush crée en même temps, sur l'appareil, une clé secrète qui est la vraie identité. Le pseudo
   est affiché avec 4 caractères tirés de cette clé (`renard#7F3A`) : deux personnes peuvent choisir
   le même pseudo, mais pas la même clé. Hush calcule ces 4 caractères lui-même et retire les « # »
   des noms reçus. Ils servent à se reconnaître vite ; 4 caractères se retrouvent en essayant beaucoup
   de clés, donc pour être sûr de quelqu'un, on compare l'empreinte complète de vive voix.
2. **La synchronisation par Tor** est intégrée, il n'y a rien à installer. Elle se coupe dans les Réglages.
3. **Il invite** depuis la page Membres : Hush crée un **lien d'invitation**, valable 7 jours et pour une
   personne si on ne change rien. On peut y ajouter un mot de passe et une salle d'attente, et le révoquer.
4. **L'invité** choisit « Rejoindre un projet », colle le lien, et le projet arrive par Tor dans son coffre,
   protégé par **son propre mot de passe**.
5. Ensuite, ça synchronise tout seul quand les deux sont allumés, ou à la demande.

## 1 bis. Le compte et les fichiers sont séparés

| | Le compte | Un fichier `.hush` |
|---|---|---|
| Ce que c'est | toi : tes clés, ton pseudo, ta photo | des projets, rien d'autre |
| Où | sur l'appareil, à part | où tu veux |
| Combien | un seul, pour tous les coffres | autant que tu veux |
| Pour le retrouver | la clé de récupération | une copie, ou les autres membres |

**Un secret, et tout se calcule.** Le compte est un nombre de 160 bits tiré au hasard. Écrit en
lettres, c'est la **clé de récupération** : `HUSHKEY-` et 9 groupes de 4 caractères (Crockford base32),
les derniers servant à repérer une faute de frappe. Chaque clé en sort par HKDF-SHA-256, avec
`maître = SHA-256(secret)` et une étiquette :

| Étiquette | Donne |
|---|---|
| `hush v2 compte` | la clé Ed25519 montrée dans « Mon compte » ; elle ne signe rien dans les projets |
| `hush v2 enquete <uuid> signature` | la clé de signature dans ce projet, donc les 4 caractères |
| `hush v2 enquete <uuid> tor` | l'adresse `.onion` dans ce projet |
| `hush v2 coffre <id> tor` | l'ancienne adresse du coffre |
| `hush v2 sauvegarde` | la clé qui scelle la sauvegarde |

Ces étiquettes ne changent jamais : un test compare le résultat à un calcul fait à part. Une clé ne dit
rien des autres, donc deux projets ne se relient pas par leurs clés.

- **Sur l'appareil** : `~/Library/Application Support/Hush/comptes` sur macOS (ailleurs avec `HUSH_HOME`),
  lisible par l'utilisateur seul. On y trouve le compte, et par coffre : les visages, les réglages Tor,
  les liens d'invitation. Rien de tout cela n'est dans le `.hush`.
- **Envoyer le fichier** donne les projets à qui a le mot de passe. Il les lit avec son propre compte,
  qui n'en est pas membre.
- **Récupérer** : la clé suffit, sans fichier ni serveur. En ouvrant une copie d'un projet, Hush
  recalcule la clé qu'on y a, et la trouve parmi les membres. Sans copie, un lien d'un autre membre
  suffit : le lien porte le numéro du projet, donc on arrive avec la même clé, et on garde son rôle.
- **La sauvegarde** (`.hushcompte`) garde ce qui ne se calcule pas : la photo, les liens d'invitation, et
  les clés tirées au hasard par les versions d'avant. Seule la clé de récupération l'ouvre.
- **Un coffre d'avant** a le compte dans le fichier, en clair ou scellé. À l'ouverture, il passe sur
  l'appareil, puis toutes ses copies dans le fichier sont écrasées. Les fichiers déjà envoyés, et un
  `.hush.bak` d'avant, contiennent toujours l'ancien compte.
- **La photo et le pseudo** voyagent par synchronisation, dans une petite fiche par membre et par projet :
  clé, date, pseudo, photo réduite (128 Kio au plus), signée avec la clé qu'on a dans ce projet. Elle part
  une fois l'autre reconnu comme membre, et la plus récente remplace l'ancienne. Elle n'est ni dans
  l'historique, ni dans un partage par fichier, ni dans une sauvegarde de projet. Quand on retire sa
  photo ou qu'on coupe « Partager ma photo », une fiche sans photo part à la place. Un pseudo propre à un
  projet y garde la photo pour soi. La même photo dans deux projets permet de se faire reconnaître par
  qui est dans les deux.
- **Limites** : la même clé sur deux appareils à la fois donne deux fois la même adresse Tor ; et une clé
  de récupération vue par quelqu'un ne se change pas encore. Le compte n'est pas chiffré sur
  l'appareil : un Mac compromis le donne.

CLI : `hush account`, `--create`, `--key`, `--save`, `--restore [--backup]`.

## 2. Pourquoi Tor protège l'IP et l'auteur

```
 Mac de renard                                                 Mac de hibou
 ┌────────┐   3 relais choisis     point de       3 relais choisis   ┌────────┐
 │ Hush   │──▶ par renard ─────▶  rendez-vous  ◀───── par hibou ◀────│ Hush   │
 └────────┘                                                          └────────┘
```

- Connexion **onion à onion** : 6 relais Tor entre les deux, aucun « nœud de sortie » vers Internet.
  Aucun relais ne connaît à la fois l'IP de renard et celle de hibou ; hibou ne voit pas l'IP de
  renard, et inversement.
- *Pas encore fait* : protéger l'adresse `.onion` par autorisation, pour que seuls les membres puissent
  trouver le service. Aujourd'hui, qui connaît l'adresse peut frapper à la porte ; sans clé de membre ni
  lien valable, elle reste fermée.
- Dans le tunnel Tor, une **seconde vérification** (chacun signe un défi de l'autre avec sa clé Ed25519) montre que l'on
  parle bien à un membre du projet, et pas seulement à quelqu'un qui connaît l'adresse.
- Et les données qui passent sont **déjà chiffrées** par la clé du projet : ce sont les objets du
  fichier `.hush` tels quels. Un relais Tor malveillant ne lirait rien. Un membre exclu ne reçoit plus
  rien, mais la clé du projet ne change pas encore quand il sort.

Trois couches : Tor (qui parle à qui), les signatures (qui est membre), la clé du projet (le contenu).

## 3. L'invitation, en détail (prévu)

Ce qui suit est prévu, pas fait : aujourd'hui le secret du lien passe dans le tunnel Tor, et chaque coffre
n'en garde que l'empreinte (§8 bis).

Le code d'invitation contient : l'adresse `.onion` de l'invitant, une clé d'autorisation à usage
unique, l'identifiant du projet et un secret court. Le secret sert à un échange **PAKE** (SPAKE2) :
les deux appareils prouvent qu'ils connaissent le même code sans jamais l'envoyer, ce qui empêche
quelqu'un qui intercepte d'essayer des codes. Une fois l'échange fait :

- l'invitant envoie la **clé du projet** (EK, `FORMAT.md` §2.2), jamais la clé de son coffre ;
- l'invité la range dans le trousseau de son propre coffre, protégé par son propre mot de passe ;
- l'invité est ajouté à la **liste des membres du projet**, signée, et reçoit les adresses des
  autres appareils.

## 4. Comment ça synchronise (comme Git)

1. Les deux appareils échangent les têtes de branches **du projet partagé** seulement.
2. Chacun calcule les versions qui manquent à l'autre, comme `git fetch` (*want / have*).
3. Les objets manquants passent tels quels, chiffrés ; le récepteur vérifie chaque identifiant et
   chaque étiquette avant de les écrire. Un objet de 1 Mio interrompu reprend où il s'était arrêté.
4. Chaque appareil a sa branche (`appareils/renard`). Hush **fusionne automatiquement** :
   - deux éléments différents modifiés : fusion sans question ;
   - le même texte modifié à deux endroits : fusion ligne à ligne ;
   - la même ligne ou la même carte modifiée des deux côtés : **conflit**, les deux versions côte à
     côte, l'utilisateur choisit. Rien n'est jamais perdu : les deux restent dans l'historique.
5. Chaque version est **signée** par la clé de l'appareil qui l'a faite : le *blame* (« qui a écrit
   quoi ») devient une preuve, plus seulement une déclaration.

## 4 bis. À la main : valider, envoyer, récupérer

Chaque projet se synchronise **tout seul** (par défaut) ou **à la main**. Le choix est propre à
chaque coffre : les autres membres ne voient pas la différence.

| Git | Hush | Ce que ça fait |
|---|---|---|
| `commit` | Valider | réunit les brouillons en **une** version, avec un message |
| `push` | Envoyer | donne aux membres ce qui est validé ; un membre absent l'aura à sa prochaine connexion |
| `pull` | Récupérer | prend ce que les membres ont envoyé, sous les brouillons |

Trois repères dans l'historique (`lines`, dans la racine du coffre, jamais partagés) :
`published` ⊂ `ready` ⊂ la tête (les brouillons), et `inbox`, ce qui attend d'être récupéré.

- **Un brouillon ne part jamais**, ni par Tor, ni dans un fichier de partage, ni vers un nouveau
  membre. Une version validée a pour parent la dernière validée : ce qui a été écrit puis effacé
  entre les deux n'est ni dans son historique ni dans sa corbeille.
- **Les membres, leurs rôles et leurs adresses** ne sont pas des brouillons : ils circulent seuls.
- Un conflit entre un brouillon et ce qui arrive se tranche avant de valider.
- Repasser en automatique récupère ce qui attendait et envoie le reste, brouillons compris.
- Une version de Hush d'avant ce mode ne connaît pas ces repères : ouvrir le coffre avec elle
  l'enverrait en entier.

CLI : `hush manual --on`, `status`, `commit -m`, `push`, `pull`.

## 5. Membres

- **Liste des membres** de chaque projet partagé : nom, empreinte de clé, appareils, date d'entrée, signée par
  celui qui l'a modifiée.
- **Retirer un membre** : sa clé est révoquée, ses appareils ne sont plus acceptés, il ne reçoit plus rien.
  *Plus tard* : une **nouvelle clé de projet** (époque suivante) pour tout ce qui sera écrit ensuite. Ce qu'il avait déjà reçu, il l'a gardé :
  aucun système ne peut le reprendre.
- **Rôles** : *écriture* ou *lecture seule* (un client, un relecteur). Un lecteur a la clé du
  projet, donc il peut lire et même modifier sa propre copie ; mais les autres appareils
  **refusent toute version qui n'est pas signée par un membre en écriture**. Ses changements restent
  chez lui. *plus tard*

### Travailler à plusieurs

Tout ce qui suit est stocké comme des éléments du projet : chiffré avec sa clé, versionné,
signé par son auteur, synchronisé comme le reste.

- **Commentaires** : un fil de discussion sur chaque élément, carte ou ligne de note ; mentions
  (`@hibou`), résolu / non résolu. *plus tard*
- **Questions attribuées** : une question ouverte (FEATURES §13) peut être confiée à un membre, qui
  la voit en tête de sa liste. *plus tard*
- **Résumé des nouveautés** : à l'ouverture, « hibou a ajouté 3 éléments, renard a résolu une
  question depuis ta dernière visite », calculé sur ta propre copie à partir de l'historique ;
  les éléments nouveaux sont marqués d'un point bleu jusqu'à ce que tu les voies. *plus tard*

## 6. Quand les deux ne sont pas allumés en même temps

En direct, il faut que les deux appareils soient en ligne. Pour s'en passer : un **relais** que
n'importe quel membre peut lancer sur une machine toujours allumée (`hush relais`, un Raspberry Pi
suffit). C'est un service onion de plus, qui garde les objets chiffrés **sans avoir la clé du projet** :
il ne lit rien, il transmet. *plus tard*

## 7. Limites, honnêtement

- **Lent** : Tor débite en général de quelques centaines de Ko/s à quelques Mo/s. Les notes et
  le graphe passent vite ; une vidéo de 2 Go prendra longtemps. Hush synchronise d'abord le texte,
  puis les gros fichiers en arrière-plan.
- **Ton fournisseur d'accès voit que tu utilises Tor**, pas avec qui ni quoi. Pour le cacher :
  ponts Tor (obfs4, Snowflake) dans les Réglages.
- Un adversaire capable de surveiller une grande partie d'Internet peut tenter de corréler les
  horaires d'activité : Tor rend ça difficile, pas impossible.
- Un **membre** reste un humain : il peut copier ou divulguer ce qu'il a reçu.
- Le premier démarrage de Tor prend quelques secondes à une minute.

## 8 bis. Ce qui est fait (décembre 2026)

- **Arti 0.49** (crate `hush-net`) : client et service onion, clés en mémoire seulement (keystore
  éphémère), cache dans un dossier temporaire effacé à la fermeture. L'adresse `.onion` est
  calculée depuis le compte, une par projet (§1 bis) : elle ne change pas d'une ouverture à l'autre.
- **Invitation** : `hush:<adresse onion>:<secret><numéro du projet>`, 7 jours et une personne par défaut. Seule l'empreinte du
  secret est gardée. L'adresse dans l'invitation authentifie l'autre coffre (c'est sa clé publique).
- **Séance** (`hush-core/src/vault/sync.rs`, testée sans réseau) : chacun prouve sa clé Ed25519
  en signant le défi de l'autre ; le serveur vérifie que la clé est dans les membres (ou que
  l'invitation est valable). Puis le client envoie sa copie, le serveur fusionne et renvoie la sienne :
  le client avance jusqu'à elle. Les deux copies finissent identiques, sans fusions vides en boucle.
- **Membres** : chacun avec son adresse onion, synchronisée avec le projet. Synchroniser = essayer
  chaque membre joignable ; comme chaque copie contient tout, les changements d'un membre
  éteint arrivent par un autre (§6, option « par un autre membre »), toujours signés par leur auteur.
- **App** : réglage « Synchronisation par Tor », Inviter / Synchroniser dans Membres, Rejoindre sur
  l'accueil ; synchronisation automatique à l'ouverture puis toutes les 5 minutes.
- **CLI** : `hush tor`, `hush serve [--invite]`, `hush join`, `hush sync`.
- **Pas encore** : seules les versions manquantes (aujourd'hui tout le projet passe à chaque
  séance, les objets déjà présents ne sont pas réécrits), restricted discovery (l'adresse suffit
  pour frapper à la porte ; sans clé de membre, la porte reste fermée), nouvelle clé du projet
  quand un membre en sort.
