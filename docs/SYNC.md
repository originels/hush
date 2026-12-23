# Synchronisation sans compte, via Tor — brouillon

**Principe : un `git push / pull` entre les copies d'une même enquête, sans serveur, sans compte,
sans adresse IP exposée.** Chaque appareil qui synchronise devient un *service onion* Tor ; les copies
se parlent directement à travers le réseau Tor. Personne, pas même nous, ne voit qui synchronise
avec qui.

Statut : **faits** — le partage par fichier (§0 bis), les identités signées et les membres (§5),
la synchronisation directe par Tor et par un autre membre (§8 bis). **Plus tard** : le relais (§6),
les ponts Tor, la synchronisation des seules versions manquantes.

---

## 0. Qui stocke quoi

**Il n'y a pas de fichier central.** Chacun garde **son propre fichier `.hush`**, sur son Mac, avec son
propre mot de passe. La synchronisation recopie des objets chiffrés d'un fichier à l'autre, comme
`git clone` puis `git pull` : chaque copie est complète et marche hors ligne.

On ne partage pas un coffre, on partage **une enquête**. Exemple :

```
 enquete.hush de user1 (son mot de passe)        coffre.hush de user2 (son mot de passe)
 ┌───────────────────────────────┐               ┌───────────────────────────────┐
 │ Phishing banque   (privée)    │               │ Ses propres enquêtes (privées)│
 │ Faux profils      (privée)    │               │                               │
 │ Hébergeur suspect (partagée) ◄├──── Tor ──────┤► Hébergeur suspect (partagée) │
 └───────────────────────────────┘               └───────────────────────────────┘
```

- user1 **n'envoie jamais son fichier**. Pour se connecter, il suffit d'un **code d'invitation**.
- user2 reçoit **seulement l'enquête partagée**, qu'il range dans un nouveau fichier ou dans un
  coffre qu'il a déjà. Il ne voit ni les autres enquêtes de user1, ni leur nombre, ni leurs noms.
- S'ils ne veulent pas passer par Internet du tout, user1 peut aussi **exporter l'enquête seule** dans
  un petit `.hush` (avec un mot de passe à usage unique) et le donner sur une clé USB ; user2
  l'importe, puis ils peuvent synchroniser par Tor plus tard s'ils le souhaitent.

### Les mots de passe et les clés

Il y a deux étages, et c'est ce qui répond à « est-ce le même code pour déchiffrer » :

| Étage | Pareil pour les deux ? | Rôle |
|---|---|---|
| **Mot de passe** | **non**, chacun le sien | ouvre son propre fichier `.hush` |
| **Clé du coffre (DEK)** | **non**, chacun la sienne | protège son coffre et la liste de ses enquêtes |
| **Clé de l'enquête (EK)** | **oui**, la même | chiffre les objets de l'enquête partagée |

- La clé de l'enquête est tirée au hasard par Hush ; personne ne la tape ni ne la voit.
- À l'invitation, elle est transmise une seule fois dans le canal protégé, puis rangée chez user2
  dans **son** trousseau, protégé par **son** mot de passe (`FORMAT.md` §2.2).
- Les objets de l'enquête sont donc identiques dans les deux fichiers et passent tels quels d'un
  fichier à l'autre, sans jamais être déchiffrés en route.
- user1 change son mot de passe : rien ne change pour user2. user2 oublie le sien : user1 n'est pas
  touché (mais user2 doit récupérer l'enquête à nouveau, par une nouvelle invitation).

## 0 bis. Partager par fichier (fait)

Le cœur de la synchronisation, sans réseau :

- **Partager** (bouton dans l'enquête, ou clic droit sur sa carte, ou `hush share`) écrit l'enquête
  seule, avec tout son historique, dans un nouveau fichier `.hush` fermé par un **code** de
  20 caractères (`K7QF-2M9X-HD4R-PW8N-Z3TA`, 100 bits). Les autres enquêtes ne partent pas.
- **Recevoir un partage** (accueil, ou `hush receive`) : une enquête inconnue est ajoutée ; une
  enquête déjà là est **fusionnée** comme `git merge` : si une seule copie a changé, l'autre avance ;
  si les deux ont changé, une version de fusion réunit les deux, champ par champ.
- Un même champ changé des deux côtés devient un **conflit** : ta version reste en place, l'autre est
  rangée à côté, et l'app les montre côte à côte (« Garder la mienne » / « Prendre la sienne »).
  Deux ajouts à la fin d'une même note sont gardés tous les deux. Un élément mis à la corbeille d'un
  côté et modifié de l'autre revient : rien n'est perdu.
- L'enquête garde sa clé (EK) dans le partage : les objets sont identiques d'une copie à l'autre.
  Entre un coffre chiffré et un coffre non chiffré, les objets sont recodés à la volée ; le partage,
  lui, est toujours chiffré.

## 1. Ce que voit l'utilisateur

1. **Il choisit un pseudo**, par exemple `renard`. Pas d'email, pas de compte, pas d'inscription.
   Hush crée en même temps, sur l'appareil, une clé secrète qui est la vraie identité. Le pseudo
   est affiché avec 4 caractères tirés de cette clé (`renard#7F3A`) : deux personnes peuvent choisir
   le même pseudo, mais pas la même clé. Hush calcule ces 4 caractères lui-même et retire les « # »
   des noms reçus. Ils servent à se reconnaître vite ; 4 caractères se retrouvent en essayant beaucoup
   de clés, donc pour être sûr de quelqu'un, on compare l'empreinte complète de vive voix.
2. **Il active la synchronisation** dans les Réglages du coffre. Hush démarre Tor intégré
   (rien à installer).
3. **Il invite** sur une enquête (clic droit → « Partager… ») un autre appareil ou une autre personne :
   Hush affiche un **code d'invitation**
   (QR code, ou 6 mots à dicter au téléphone), valable 10 minutes et une seule fois.
4. **L'invité** ouvre Hush, choisit « Rejoindre une enquête », saisit le code, puis choisit où la
   ranger : un **nouveau fichier** (avec **son propre mot de passe**) ou un coffre qu'il a déjà ouvert.
   L'enquête arrive chez lui par Tor.
5. Ensuite, ça synchronise tout seul quand les deux sont allumés, ou à la demande (bouton
   « Synchroniser »). Le chat agite la queue pendant l'échange.

## 1 bis. Le compte et les fichiers sont séparés

| | Le compte | Un fichier `.hush` |
|---|---|---|
| Ce que c'est | toi : tes clés, ton pseudo, ta photo | des enquêtes, rien d'autre |
| Où | sur l'appareil, à part | où tu veux |
| Combien | un seul, pour tous les coffres | autant que tu veux |
| Pour le retrouver | la clé de récupération | une copie, ou les autres membres |

**Un secret, et tout se calcule.** Le compte est un nombre de 160 bits tiré au hasard. Écrit en
lettres, c'est la **clé de récupération** : `HUSHKEY-` et 9 groupes de 4 caractères (Crockford base32),
les derniers servant à repérer une faute de frappe. Chaque clé en sort par HKDF-SHA-256, avec
`maître = SHA-256(secret)` et une étiquette :

| Étiquette | Donne |
|---|---|
| `hush v2 compte` | la clé Ed25519 montrée dans « Mon compte » ; elle ne signe rien dans les enquêtes |
| `hush v2 enquete <uuid> signature` | la clé de signature dans cette enquête, donc les 4 caractères |
| `hush v2 enquete <uuid> tor` | l'adresse `.onion` dans cette enquête |
| `hush v2 coffre <id> tor` | l'ancienne adresse du coffre |
| `hush v2 sauvegarde` | la clé qui scelle la sauvegarde |

Ces étiquettes ne changent jamais : un test compare le résultat à un calcul fait à part. Une clé ne dit
rien des autres, donc deux enquêtes ne se relient pas.

- **Sur l'appareil** : `~/Library/Application Support/Hush/comptes` sur macOS (ailleurs avec `HUSH_HOME`),
  lisible par l'utilisateur seul. On y trouve le compte, et par coffre : les visages, les réglages Tor,
  les liens d'invitation. Rien de tout cela n'est dans le `.hush`.
- **Envoyer le fichier** donne les enquêtes à qui a le mot de passe. Il les lit avec son propre compte,
  qui n'en est pas membre.
- **Récupérer** : la clé suffit, sans fichier ni serveur. En ouvrant une copie d'une enquête, Hush
  recalcule la clé qu'on y a, et la trouve parmi les membres. Sans copie, un lien d'un autre membre
  suffit : le lien porte le numéro de l'enquête, donc on arrive avec la même clé, et on garde son rôle.
- **La sauvegarde** (`.hushcompte`) garde ce qui ne se calcule pas : la photo, les liens d'invitation, et
  les clés tirées au hasard par les versions d'avant. Seule la clé de récupération l'ouvre.
- **Un coffre d'avant** a le compte dans le fichier, en clair ou scellé. À l'ouverture, il passe sur
  l'appareil, puis toutes ses copies dans le fichier sont écrasées. Les fichiers déjà envoyés, et un
  `.hush.bak` d'avant, contiennent toujours l'ancien compte.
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
- L'adresse `.onion` d'un appareil est **protégée par autorisation** : seuls les membres invités
  ont la clé qui permet de trouver le service. Pour tous les autres, il n'existe pas.
- Dans le tunnel Tor, une **seconde poignée de main** (Noise, clés des appareils) vérifie que l'on
  parle bien à un membre de l'enquête, et pas seulement à quelqu'un qui connaît l'adresse.
- Et les données qui passent sont **déjà chiffrées** par la clé de l'enquête : ce sont les objets du
  fichier `.hush` tels quels. Même un relais malveillant ou un membre retiré ne lirait rien de neuf.

Trois couches : Tor (qui parle à qui), Noise (qui est membre), la clé de l'enquête (le contenu).

## 3. L'invitation, en détail

Le code d'invitation contient : l'adresse `.onion` de l'invitant, une clé d'autorisation à usage
unique, l'identifiant de l'enquête et un secret court. Le secret sert à un échange **PAKE** (SPAKE2) :
les deux appareils prouvent qu'ils connaissent le même code sans jamais l'envoyer, ce qui empêche
quelqu'un qui intercepte d'essayer des codes. Une fois l'échange fait :

- l'invitant envoie la **clé de l'enquête** (EK, `FORMAT.md` §2.2), jamais la clé de son coffre ;
- l'invité la range dans le trousseau de son propre coffre, protégé par son propre mot de passe ;
- l'invité est ajouté à la **liste des membres de l'enquête**, signée, et reçoit les adresses des
  autres appareils.

## 4. Comment ça synchronise (comme Git)

1. Les deux appareils échangent les têtes de branches **de l'enquête partagée** seulement.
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

Chaque enquête se synchronise **toute seule** (par défaut) ou **à la main**. Le choix est propre à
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

- **Liste des membres** de chaque enquête partagée : nom, empreinte de clé, appareils, date d'entrée, signée par
  celui qui l'a modifiée.
- **Retirer un membre** : sa clé est révoquée, ses appareils ne sont plus acceptés, et Hush tire une
  **nouvelle clé d'enquête** (époque suivante) pour tout ce qui sera écrit ensuite. Ce qu'il avait déjà reçu, il l'a gardé :
  aucun système ne peut le reprendre.
- **Rôles** : *écriture* ou *lecture seule* (un client, un relecteur). Un lecteur a la clé de
  l'enquête, donc il peut lire et même modifier sa propre copie ; mais les autres appareils
  **refusent toute version qui n'est pas signée par un membre en écriture**. Ses changements restent
  chez lui. *plus tard*

### Travailler à plusieurs

Tout ce qui suit est stocké comme des éléments de l'enquête : chiffré avec sa clé, versionné,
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
suffit). C'est un service onion de plus, qui garde les objets chiffrés **sans avoir la clé de l'enquête** :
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
  éphémère), cache dans un dossier temporaire effacé à la fermeture. L'adresse `.onion` vient d'une
  clé gardée **dans le coffre** : elle ne change pas d'une ouverture à l'autre.
- **Invitation** : `hush:<adresse onion>:<secret><numéro de l'enquête>`, à usage unique, 2 jours. Seule l'empreinte du
  secret est gardée. L'adresse dans l'invitation authentifie l'autre coffre (c'est sa clé publique).
- **Séance** (`hush-core/src/vault/sync.rs`, testée sans réseau) : chacun prouve sa clé Ed25519
  en signant le défi de l'autre ; le serveur vérifie que la clé est dans les membres (ou que
  l'invitation est valable). Puis le client envoie sa copie, le serveur fusionne et renvoie la sienne :
  le client avance jusqu'à elle. Les deux copies finissent identiques, sans fusions vides en boucle.
- **Membres** : chacun avec son adresse onion, synchronisée avec l'enquête. Synchroniser = essayer
  chaque membre joignable ; comme chaque copie contient tout, les changements d'un membre
  éteint arrivent par un autre (§6, option « par un autre membre »), toujours signés par leur auteur.
- **App** : réglage « Synchronisation par Tor », Inviter / Synchroniser dans Membres, Rejoindre sur
  l'accueil ; synchronisation automatique à l'ouverture puis toutes les 5 minutes.
- **CLI** : `hush tor`, `hush serve [--invite]`, `hush join`, `hush sync`.
- **Pas encore** : seules les versions manquantes (aujourd'hui toute l'enquête passe à chaque
  séance, les objets déjà présents ne sont pas réécrits), restricted discovery (l'adresse suffit
  pour frapper à la porte ; sans clé de membre, la porte reste fermée), retrait d'un membre.

## 8. Implémentation prévue

- **Arti**, l'implémentation officielle de Tor en Rust, intégrée au cœur : client et service onion,
  autorisation des clients. *À vérifier au moment du code : le niveau de maturité des services onion
  dans la version d'Arti disponible.*
- Noise (`snow`), SPAKE2 (`spake2`), signatures Ed25519 (`ed25519-dalek`).
- Côté format : un objet `membres`, un champ `signature` dans `version`, une `époque` de clé d'enquête dans les
  objets (`FORMAT.md` sera complété au moment venu).
