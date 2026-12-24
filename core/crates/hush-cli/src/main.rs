//! `hush`: open, read and update `.hush` investigation files from the terminal.

use std::io::Write;
use std::sync::{Arc, Mutex};
use std::path::{Path, PathBuf};

use anyhow::{bail, Context, Result};
use clap::{Parser, Subcommand};
use hush_core::strength;
use hush_core::*;

#[derive(Parser)]
#[command(name = "hush", version, about = "Coffres de projet .hush : compressés, versionnés, chiffrés.")]
struct Cli {
    /// Fichier clé (second facteur).
    #[arg(long, global = true)]
    keyfile: Option<PathBuf>,
    /// Nom écrit dans l'historique.
    #[arg(long, global = true, env = "HUSH_AUTHOR", default_value = "moi")]
    author: String,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Crée un coffre.
    New {
        file: PathBuf,
        #[arg(long)]
        name: Option<String>,
        /// Sans chiffrement : compressé et versionné, mais lisible par tous.
        #[arg(long)]
        no_encrypt: bool,
        /// Dérivation à 1 Gio (plus lente, plus résistante).
        #[arg(long)]
        paranoid: bool,
        /// Accepte un mot de passe jugé faible.
        #[arg(long)]
        allow_weak: bool,
        #[arg(long, hide = true)]
        insecure_fast_kdf: bool,
    },
    /// Ce que l'en-tête dit, sans mot de passe.
    Info { file: PathBuf },
    /// Les projets du coffre.
    List { file: PathBuf },
    /// Crée un projet.
    Create { file: PathBuf, title: String },
    /// Le contenu d'un projet.
    Show {
        file: PathBuf,
        investigation: String,
        #[arg(long)]
        json: bool,
    },
    /// Ajoute un élément : texte, lien, entité, fichier ou dossier.
    Add {
        file: PathBuf,
        investigation: String,
        #[arg(long, conflicts_with_all = ["url", "entity", "path"])]
        text: Option<String>,
        #[arg(long)]
        title: Option<String>,
        #[arg(long, conflicts_with_all = ["entity", "path"])]
        url: Option<String>,
        /// type:valeur, par exemple domain:exemple.com
        #[arg(long, conflicts_with = "path")]
        entity: Option<String>,
        /// Un fichier ou un dossier entier.
        #[arg(long)]
        path: Option<PathBuf>,
        #[arg(long)]
        source: Option<String>,
        /// Un détail libre, nom=valeur ; répétable : --field Telegram=@x --field Pays=FR
        #[arg(long = "field", value_name = "NOM=VALEUR")]
        fields: Vec<String>,
    },
    /// Relie deux éléments par une flèche.
    Link { file: PathBuf, investigation: String, from: String, to: String, label: String },
    /// Met un élément à la corbeille.
    Rm { file: PathBuf, investigation: String, item: String },
    /// Sort le contenu d'un fichier rangé dans le coffre.
    Get {
        file: PathBuf,
        investigation: String,
        item: String,
        #[arg(short, long)]
        out: PathBuf,
    },
    /// Version marquée : fige le projet avec un message.
    Checkpoint {
        file: PathBuf,
        investigation: String,
        #[arg(short, long)]
        message: String,
    },
    /// L'historique d'un projet, ou d'un seul élément.
    Log {
        file: PathBuf,
        investigation: String,
        #[arg(long)]
        item: Option<String>,
    },
    /// Ce qui a changé depuis une version (ou entre deux).
    Diff { file: PathBuf, investigation: String, from: String, to: Option<String> },
    /// Remet le projet comme à une version (sans rien effacer).
    Restore { file: PathBuf, investigation: String, version: String },
    /// Pose un jalon sur la version actuelle.
    Tag { file: PathBuf, investigation: String, name: String },
    /// Change le mot de passe (et le fichier clé avec --new-keyfile / --drop-keyfile).
    Passwd {
        file: PathBuf,
        #[arg(long)]
        new_keyfile: Option<PathBuf>,
        #[arg(long)]
        drop_keyfile: bool,
        #[arg(long)]
        allow_weak: bool,
    },
    /// Crée le code de secours partagé : 3 morceaux, 2 suffisent.
    Recovery {
        file: PathBuf,
        #[arg(long, default_value_t = 2)]
        threshold: u8,
        #[arg(long, default_value_t = 3)]
        pieces: u8,
    },
    /// Ouvre avec le code de secours et choisit un nouveau mot de passe.
    Recover {
        file: PathBuf,
        #[arg(long = "piece", required = true)]
        pieces: Vec<String>,
    },
    /// Partage des projets, avec leur historique, dans un fichier fermé par un code.
    Share {
        file: PathBuf,
        #[arg(required = true)]
        investigations: Vec<String>,
        /// Le fichier de partage à créer.
        #[arg(short, long)]
        out: PathBuf,
        #[arg(long, hide = true)]
        insecure_fast_kdf: bool,
    },
    /// Sauvegarde des projets pour toi : le fichier garde aussi ta place dans chacun.
    Backup {
        file: PathBuf,
        /// Les projets à sauvegarder (aucun : tous).
        investigations: Vec<String>,
        /// Le fichier de sauvegarde à créer.
        #[arg(short, long)]
        out: PathBuf,
        #[arg(long, hide = true)]
        insecure_fast_kdf: bool,
    },
    /// Fusionne ta copie d'un projet dans l'original, si tu peux y écrire.
    Merge {
        file: PathBuf,
        copy: String,
        into: String,
        /// Montre seulement ce que ça changerait.
        #[arg(long)]
        preview: bool,
    },
    /// Reçoit un partage ou une sauvegarde. Un projet dont tu n'es pas membre devient ta copie.
    Receive {
        file: PathBuf,
        /// Le fichier de partage reçu.
        share: PathBuf,
        /// Le code donné avec le partage (demandé s'il manque).
        #[arg(long)]
        code: Option<String>,
    },
    /// Les conflits d'un projet, ou en tranche un.
    Conflicts {
        file: PathBuf,
        investigation: String,
        /// L'élément à trancher.
        #[arg(long)]
        item: Option<String>,
        /// Prend leur version (sinon : garde la tienne).
        #[arg(long, requires = "item")]
        theirs: bool,
        #[arg(long, requires = "item", conflicts_with = "theirs")]
        ours: bool,
    },
    /// Ton identité : celle du coffre, ou celle d'un projet (sa propre clé et son adresse Tor).
    Identity {
        file: PathBuf,
        /// Change le nom (la clé reste la même) : du coffre, ou du projet avec --investigation.
        #[arg(long)]
        name: Option<String>,
        /// L'identité dans ce projet.
        #[arg(long)]
        investigation: Option<String>,
    },
    /// Ton compte : sur cet appareil, jamais dans un coffre. Le même pour tous tes coffres.
    Account {
        /// Crée le compte de cet appareil, avec ce pseudo.
        #[arg(long, value_name = "PSEUDO")]
        create: Option<String>,
        /// Affiche la clé de récupération, qui recalcule le compte sur un autre appareil.
        #[arg(long)]
        key: bool,
        /// Récupère un compte avec sa clé (demandée, ou dans HUSH_ACCOUNT_KEY).
        #[arg(long)]
        restore: bool,
        /// Avec --restore : la sauvegarde du compte, pour ce que la clé ne recalcule pas.
        #[arg(long, value_name = "FICHIER", requires = "restore")]
        backup: Option<PathBuf>,
        /// Écrit une sauvegarde du compte, que seule ta clé de récupération ouvre.
        #[arg(long, value_name = "FICHIER")]
        save: Option<PathBuf>,
    },
    /// Les membres d'un projet : rôles, exclusions, successeur, demandes en attente.
    Members { file: PathBuf, investigation: String },
    /// Change le rôle d'un membre : lecteur, redacteur, admin.
    Role { file: PathBuf, investigation: String, who: String, role: String },
    /// Exclut un membre : il garde ce qu'il a reçu, il ne reçoit plus rien.
    Exclude { file: PathBuf, investigation: String, who: String },
    /// Accepte, comme second admin, une exclusion en attente (son id, ou le début de son id).
    Approve { file: PathBuf, investigation: String, decision: String },
    /// Quitte le projet (le propriétaire le transmet d'abord).
    Leave { file: PathBuf, investigation: String },
    /// Transmet le projet à un membre : tu deviens admin.
    Transfer { file: PathBuf, investigation: String, who: String },
    /// Fait entrer quelqu'un sans lien, avec sa clé pour ce projet.
    Admit {
        file: PathBuf,
        investigation: String,
        key: String,
        name: String,
        #[arg(long, default_value = "redacteur")]
        role: String,
    },
    /// Exiger deux admins (ou le propriétaire) pour exclure un rédacteur.
    TwoAdmins {
        file: PathBuf,
        investigation: String,
        #[arg(long, conflicts_with = "off")]
        on: bool,
        #[arg(long)]
        off: bool,
    },
    /// Désigne qui peut réclamer le projet si tu ne donnes plus de nouvelles.
    Successor {
        file: PathBuf,
        investigation: String,
        /// Le successeur (sans : plus de successeur).
        who: Option<String>,
        #[arg(long, default_value_t = 90)]
        days: u32,
    },
    /// Réclame le projet comme successeur : il est à toi dans 7 jours si le propriétaire ne dit rien.
    Claim { file: PathBuf, investigation: String },
    /// L'historique des décisions : entrées, rôles, exclusions…
    Decisions { file: PathBuf, investigation: String },
    /// Crée un lien d'invitation.
    Invite {
        file: PathBuf,
        investigation: String,
        #[arg(long, default_value = "Invitation")]
        name: String,
        /// lecteur, redacteur ou admin.
        #[arg(long, default_value = "redacteur")]
        role: String,
        /// Combien de personnes peuvent l'utiliser.
        #[arg(long, default_value_t = 1)]
        uses: u32,
        #[arg(long, default_value_t = 7)]
        days: u32,
        /// Demande un mot de passe (tapé ensuite, jamais en clair dans la commande).
        #[arg(long)]
        password: bool,
        /// Chaque personne attend qu'on la laisse entrer.
        #[arg(long)]
        waiting_room: bool,
    },
    /// Les liens d'invitation d'un projet ; en révoque ou en débloque un.
    Links {
        file: PathBuf,
        investigation: String,
        #[arg(long, conflicts_with = "unlock")]
        revoke: Option<String>,
        #[arg(long)]
        unlock: Option<String>,
    },
    /// Les personnes en salle d'attente ; en accepte ou en refuse une.
    Requests {
        file: PathBuf,
        investigation: String,
        #[arg(long, conflicts_with = "refuse")]
        accept: Option<String>,
        #[arg(long)]
        refuse: Option<String>,
    },
    /// Reste en ligne sur Tor pour que les autres membres puissent synchroniser (Ctrl-C pour arrêter).
    Serve {
        file: PathBuf,
        /// Affiche une invitation dans ce projet.
        #[arg(long)]
        invite: Option<String>,
    },
    /// Rejoint un projet avec une invitation reçue d'un membre.
    Join {
        file: PathBuf,
        code: String,
        /// Le lien a un mot de passe (tapé ensuite).
        #[arg(long)]
        password: bool,
    },
    /// Synchronise un projet avec les membres joignables par Tor.
    Sync { file: PathBuf, investigation: String },
    /// Choisit comment un projet se synchronise : tout seul, ou à la main (commit, push, pull).
    Manual {
        file: PathBuf,
        investigation: String,
        #[arg(long, conflicts_with = "off")]
        on: bool,
        #[arg(long)]
        off: bool,
    },
    /// Mode manuel : les brouillons, ce qui est à envoyer et ce qui est à récupérer.
    Status { file: PathBuf, investigation: String },
    /// Mode manuel : valide les brouillons avec un message.
    Commit {
        file: PathBuf,
        investigation: String,
        #[arg(short, long)]
        message: String,
    },
    /// Mode manuel : envoie ce qui est validé aux membres joignables ; les autres l'auront plus tard.
    Push { file: PathBuf, investigation: String },
    /// Mode manuel : cherche les nouveautés des membres et les récupère.
    Pull {
        file: PathBuf,
        investigation: String,
        /// Récupère seulement ce qui est déjà arrivé, sans passer par Tor.
        #[arg(long)]
        offline: bool,
    },
    /// Active ou désactive la synchronisation par Tor pour ce coffre.
    Tor {
        file: PathBuf,
        #[arg(long, conflicts_with = "off")]
        on: bool,
        #[arg(long)]
        off: bool,
    },
    /// Estime la robustesse d'un mot de passe.
    Strength,
}

fn main() {
    let cli = Cli::parse();
    if let Err(e) = run(cli) {
        eprintln!("hush : {e:#}");
        std::process::exit(1);
    }
}

fn run(cli: Cli) -> Result<()> {
    let keyfile = cli.keyfile.as_deref().map(std::fs::read).transpose().context("lecture du fichier clé")?;
    let author = cli.author.clone();
    match cli.cmd {
        Cmd::New { file, name, no_encrypt, paranoid, allow_weak, insecure_fast_kdf } => {
            let credentials = if no_encrypt {
                eprintln!("Attention : ce coffre ne sera pas chiffré. Toute personne qui a le fichier peut le lire.");
                None
            } else {
                let pw = new_password(allow_weak)?;
                let mut c = Credentials::password(pw);
                if let Some(k) = keyfile {
                    c = c.with_keyfile(k);
                }
                Some(c)
            };
            let kdf = if insecure_fast_kdf {
                KdfParams::insecure_fast()
            } else if paranoid {
                KdfParams::paranoid()
            } else {
                KdfParams::default()
            };
            let name = name.unwrap_or_else(|| file.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
            Vault::create_on(&file, CreateOptions { name, credentials, kdf, author }, Device::standard()?)?;
            println!("Coffre créé : {}", file.display());
        }
        Cmd::Share { file, investigations, out, insecure_fast_kdf } => {
            let mut v = open(&file, keyfile, &author)?;
            let invs = investigations.iter().map(|i| v.resolve_investigation(i)).collect::<Result<Vec<_>, _>>()?;
            let kdf = if insecure_fast_kdf { KdfParams::insecure_fast() } else { KdfParams::default() };
            let code = v.share_many(&invs, &out, kdf)?;
            println!("Partage écrit : {}", out.display());
            println!("Code : {code}");
            println!("Donne le fichier et le code par deux chemins différents (le fichier par clé USB, le code de vive voix).");
        }
        Cmd::Backup { file, investigations, out, insecure_fast_kdf } => {
            let mut v = open(&file, keyfile, &author)?;
            let invs = investigations.iter().map(|i| v.resolve_investigation(i)).collect::<Result<Vec<_>, _>>()?;
            let kdf = if insecure_fast_kdf { KdfParams::insecure_fast() } else { KdfParams::default() };
            let password = rpassword::prompt_password("Mot de passe de la sauvegarde : ")?;
            if !hush_core::strength::estimate(&password).acceptable {
                anyhow::bail!("ce mot de passe est trop faible");
            }
            if rpassword::prompt_password("Encore une fois : ")? != password {
                anyhow::bail!("les deux mots de passe sont différents");
            }
            let n = v.back_up(&invs, &out, &password, kdf)?;
            println!("{n} projet(s) sauvegardé(s) : {}", out.display());
            println!("Sans ce mot de passe, la sauvegarde est perdue. Celui qui a le fichier et le mot de passe peut prendre ta place.");
        }
        Cmd::Merge { file, copy, into, preview } => {
            let mut v = open(&file, keyfile, &author)?;
            let (copy, into) = (v.resolve_investigation(&copy)?, v.resolve_investigation(&into)?);
            let r = if preview { v.preview_merge(copy, into)? } else { v.merge_copy(copy, into)? };
            println!("{} — {}, {} retiré(s)", r.title, outcome(&r), r.removed);
        }
        Cmd::Receive { file, share, code } => {
            let mut v = open(&file, keyfile, &author)?;
            let code = match code {
                Some(c) => c,
                None => rpassword::prompt_password("Code du partage, ou mot de passe de la sauvegarde : ")?,
            };
            for r in v.receive(&share, &code)? {
                let what = match r.outcome {
                    Outcome::New => format!("nouveau projet, {} élément(s)", r.added),
                    Outcome::UpToDate => "déjà à jour".into(),
                    Outcome::FastForward => format!("mise à jour : {} ajouté(s), {} modifié(s)", r.added, r.changed),
                    Outcome::Merged => format!("fusionnée : {} ajouté(s), {} modifié(s)", r.added, r.changed),
                    // a file is taken in at once; only sync makes things wait
                    Outcome::Held => "à récupérer".into(),
                };
                println!("{} — {what}", r.title);
                if r.restored {
                    println!("  Ta sauvegarde : tu reprends ta place.");
                }
                if r.copy {
                    println!("  Ta copie, à part de l'original.");
                }
                if r.conflicts > 0 {
                    println!("  {} conflit(s) à trancher : hush conflicts {} \"{}\"", r.conflicts, file.display(), r.title);
                }
            }
        }
        Cmd::Tor { file, on, off } => {
            let mut v = open(&file, keyfile, &author)?;
            if on || off {
                v.set_sync_enabled(on)?;
            }
            let i = v.sync_info();
            println!("Synchronisation par Tor : {}", if i.enabled { "activée" } else { "désactivée" });
            if let Some(a) = i.address.filter(|_| i.enabled) {
                println!("Adresse : {a}");
            }
        }
        Cmd::Serve { file, invite } => {
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            let net = start_tor(&v)?;
            if let Some(q) = invite {
                let code = {
                    let mut g = v.lock().unwrap();
                    let inv = g.resolve_investigation(&q)?;
                    g.invite(inv)?
                };
                net.refresh().map_err(anyhow::Error::msg)?;
                println!("Invitation (une personne, 7 jours) :\n\n  {code}\n");
            }
            println!("En ligne. Ctrl-C pour arrêter.");
            let mut seen_requests = std::collections::HashSet::new();
            let mut seen_alerts = 0;
            loop {
                std::thread::sleep(std::time::Duration::from_secs(1));
                {
                    let g = v.lock().unwrap();
                    for i in g.investigations() {
                        for r in g.requests(i.uuid) {
                            if seen_requests.insert((r.link.clone(), r.key.clone())) {
                                println!("{} attend en salle d'attente de « {} » : hush requests --accept {}", r.name, i.title, fingerprint(&r.key));
                            }
                        }
                    }
                    let alerts = g.alerts();
                    for a in alerts.iter().skip(seen_alerts) {
                        println!("Alerte : {}", a.message);
                    }
                    seen_alerts = alerts.len();
                }
                for e in net.take_events() {
                    match (e.received, e.error) {
                        (Some(r), _) => println!("{} — {}", r.title, outcome(&r)),
                        (None, Some(err)) => println!("session refusée ou coupée : {err}"),
                        (None, None) => println!("un membre est passé, rien de nouveau"),
                    }
                }
            }
        }
        Cmd::Join { file, code, password } => {
            parse_invite(&code)?;
            let pw = if password { Some(read_password("Mot de passe du lien : ")?) } else { None };
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            v.lock().unwrap().set_sync_enabled(true)?;
            let net = start_tor(&v)?;
            println!("Connexion à l'autre coffre…");
            match net.join_with(&code, pw).map_err(anyhow::Error::msg)? {
                hush_net::Joined::In { received: Some(r) } => println!("{} — {}", r.title, outcome(&r)),
                hush_net::Joined::In { received: None } => println!("rien reçu"),
                hush_net::Joined::Waiting { message } => {
                    println!("{message}");
                    println!("Relance la même commande une fois qu'on t'a laissé entrer.");
                }
            }
        }
        Cmd::Sync { file, investigation } => {
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            let inv = v.lock().unwrap().resolve_investigation(&investigation)?;
            let net = start_tor(&v)?;
            let results = net.sync(inv).map_err(anyhow::Error::msg)?;
            if results.is_empty() {
                println!("Aucun autre membre joignable par Tor dans ce projet.");
            }
            for p in results {
                match (p.received, p.error) {
                    (_, Some(err)) => println!("{} : {err}", p.name),
                    // our copy always goes out first, so "up to date" only describes what came back
                    (Some(r), None) if matches!(r.outcome, Outcome::UpToDate) => println!("{} : synchronisé, rien de nouveau de son côté", p.name),
                    (Some(r), None) => println!("{} : {}", p.name, outcome(&r)),
                    (None, None) => println!("{} : synchronisé, rien de nouveau de son côté", p.name),
                }
            }
            for r in net.routes().iter().rev() {
                let hops: Vec<String> = r.hops.iter().map(|h| match &h.country {
                    Some(c) => format!("{} ({})", h.nickname, c.to_uppercase()),
                    None => h.nickname.clone(),
                }).collect();
                println!("  chemin vers {} : toi → {} → [relais cachés de l'autre côté] → {}",
                    r.peer.as_deref().unwrap_or("?"), hops.join(" → "), r.peer.as_deref().unwrap_or("?"));
            }
        }
        Cmd::Manual { file, investigation, on, off } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            if on || off {
                v.set_manual(inv, on)?;
            }
            println!("Synchronisation {}", if v.manual_status(inv)?.manual { "manuelle : commit, push, pull" } else { "automatique" });
        }
        Cmd::Status { file, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let s = v.manual_status(inv)?;
            if !s.manual {
                bail!("ce projet se synchronise tout seul (hush manual --on pour changer)");
            }
            println!("Brouillons : {}", s.pending);
            print_diff(&s.drafts);
            if s.info_changed {
                println!("  ~ titre, statut, résumé ou étiquettes");
            }
            if s.board_changed {
                println!("  ~ cartes déplacées ou dessins");
            }
            println!("À envoyer : {}", s.to_send.len());
            for c in &s.to_send {
                println!("  ↑ {}  {}", c.id.short(), c.message);
            }
            println!("À récupérer : {}", s.incoming.len());
            for i in &s.incoming {
                for c in &i.versions {
                    println!("  ↓ {}  {}  {}", c.id.short(), c.author, c.message);
                }
                print_diff(&i.diff);
                if i.conflicts > 0 {
                    println!("  {} conflit(s) à trancher ensuite", i.conflicts);
                }
            }
        }
        Cmd::Commit { file, investigation, message } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let id = v.validate(inv, &message)?;
            println!("Validé {}", id.short());
        }
        Cmd::Push { file, investigation } => {
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            let inv = v.lock().unwrap().resolve_investigation(&investigation)?;
            let n = v.lock().unwrap().publish(inv)?;
            println!("{n} validation(s) à envoyer");
            for p in start_tor(&v)?.sync(inv).map_err(anyhow::Error::msg)? {
                println!("{} : {}", p.name, p.error.unwrap_or_else(|| "envoyé".into()));
            }
        }
        Cmd::Pull { file, investigation, offline } => {
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            let inv = v.lock().unwrap().resolve_investigation(&investigation)?;
            if !offline {
                for p in start_tor(&v)?.sync(inv).map_err(anyhow::Error::msg)? {
                    if let Some(e) = p.error {
                        println!("{} : {e}", p.name);
                    }
                }
            }
            let got = v.lock().unwrap().accept_incoming(inv)?;
            if got.is_empty() {
                println!("Rien à récupérer.");
            }
            for r in &got {
                println!("{}", outcome(r));
            }
        }
        Cmd::Conflicts { file, investigation, item, theirs, ours } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            match item {
                Some(q) => {
                    if !theirs && !ours {
                        bail!("indique --theirs (leur version) ou --ours (la tienne)");
                    }
                    let u = v.resolve_item(inv, &q)?;
                    v.resolve_conflict(inv, u, theirs)?;
                    v.save()?;
                    println!("Conflit tranché.");
                }
                None => {
                    let tree = v.investigation(inv)?;
                    if tree.conflicts.is_empty() {
                        println!("Aucun conflit.");
                    }
                    for c in &tree.conflicts {
                        let (o, t) = v.conflict_items(inv, c.item)?;
                        println!("{} ({})", o.title, &c.item.to_string()[..8]);
                        for f in &c.fields {
                            let field = |i: &Item| serde_json::to_value(i).ok().and_then(|x| x.get(f).cloned()).unwrap_or_default();
                            println!("  {f} : toi {}  ·  {} {}", field(&o), c.theirs_author, field(&t));
                        }
                    }
                }
            }
        }
        Cmd::Identity { file, name, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            match investigation {
                Some(q) => {
                    let inv = v.resolve_investigation(&q)?;
                    if name.is_some() {
                        v.set_persona_name(inv, name)?;
                    }
                    let id = v.identity_for(inv)?;
                    println!("{}", id.handle);
                    println!("Empreinte : {}", id.fingerprint_long);
                    println!("Ta clé dans ce projet seulement : on ne peut pas la relier à tes autres projets.");
                }
                None => {
                    if let Some(n) = name {
                        v.set_identity_name(n)?;
                    }
                    let id = v.identity()?;
                    println!("{}", id.handle);
                    println!("Empreinte : {}", id.fingerprint_long);
                    println!("La clé de ton compte. Chaque projet a sa propre clé et sa propre adresse Tor (voir « hush identity --investigation »), pour qu'on ne puisse pas relier tes projets entre eux.");
                }
            }
        }
        Cmd::Account { create, key, restore, backup, save } => {
            let d = Device::standard()?;
            if let Some(name) = create {
                d.create_account(&name)?;
            }
            if restore {
                let k = match std::env::var("HUSH_ACCOUNT_KEY") {
                    Ok(k) => k,
                    Err(_) => rpassword::prompt_password("Clé de récupération : ")?,
                };
                d.restore_account(&k, backup.as_deref(), &author)?;
            }
            if let Some(path) = save {
                d.save_backup(&path)?;
                println!("Sauvegarde écrite dans {}. Seule ta clé de récupération l'ouvre.", path.display());
            }
            if key {
                println!("{}", d.account_key()?.as_str());
                println!("Garde-la hors de cet appareil et ne la donne à personne : avec elle, on devient toi.");
                return Ok(());
            }
            match d.account()? {
                Some(a) => {
                    println!("{}", a.identity.handle);
                    if a.needs_backup && !a.saved {
                        println!("Tes anciens projets ont des clés que la clé de récupération ne recalcule pas : hush account --save FICHIER");
                    }
                }
                None => println!("Pas de compte sur cet appareil : hush account --create PSEUDO, ou --restore."),
            }
        }
        Cmd::Members { file, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let m = v.members_view(inv)?;
            if m.open {
                println!("Projet d'avant les signatures : les droits ne sont pas vérifiés.");
            }
            for x in &m.members {
                let what = match (x.role, x.status) {
                    (Some(r), _) => r.label().to_string(),
                    (None, "excluded") => "exclu".into(),
                    _ => "parti".into(),
                };
                let you = if x.me { "  (toi)" } else { "" };
                println!("{:<30} {what}{you}", handle(&x.name, &x.key));
            }
            if m.two_admins {
                println!("\nExclure un rédacteur demande deux admins.");
            }
            for p in &m.pending {
                println!("En attente d'un second admin : {} veut exclure {} ({})", p.by, p.name, &p.decision[..12]);
            }
            if let Some(s) = &m.successor {
                println!("Successeur : {} après {} jours sans nouvelles du propriétaire", s.name, s.days);
            }
            if let Some(c) = &m.claim {
                println!("Réclamée par {} : effective le {} si le propriétaire ne dit rien", fingerprint(&c.key), c.effective.format("%d/%m/%Y"));
            }
            let waiting = v.requests(inv);
            if !waiting.is_empty() {
                println!("\n{} personne(s) en salle d'attente : « hush requests »", waiting.len());
            }
        }
        Cmd::Role { file, investigation, who, role } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let key = v.resolve_member(inv, &who)?;
            let r = parse_role(&role)?;
            v.set_role(inv, &key, r)?;
            println!("{who} : {}", r.label());
        }
        Cmd::Exclude { file, investigation, who } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let key = v.resolve_member(inv, &who)?;
            v.exclude(inv, &key)?;
            if v.members_view(inv)?.pending.iter().any(|p| p.key == key) {
                println!("Exclusion demandée : elle attend l'accord d'un second admin.");
            } else {
                println!("{who} est exclu : il garde ce qu'il a reçu, il ne recevra plus rien.");
            }
        }
        Cmd::Approve { file, investigation, decision } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let pending = v.members_view(inv)?.pending;
            let hits: Vec<_> = pending.iter().filter(|p| p.decision.starts_with(&decision)).collect();
            let [p] = hits.as_slice() else { bail!("aucune exclusion en attente ne commence par « {decision} » (ou plusieurs)") };
            v.approve(inv, &p.decision)?;
            println!("{} est exclu.", p.name);
        }
        Cmd::Leave { file, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            v.leave(inv)?;
            println!("Tu as quitté le projet. Ta copie reste ici, en lecture ; elle ne sera plus synchronisée.");
        }
        Cmd::Transfer { file, investigation, who } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let key = v.resolve_member(inv, &who)?;
            v.transfer(inv, &key)?;
            println!("Le projet est à {who}. Tu restes admin.");
        }
        Cmd::Admit { file, investigation, key, name, role } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let r = parse_role(&role)?;
            v.admit_member(inv, key.trim(), &name, r)?;
            println!("{name} entre comme {}. Envoie-lui le projet (hush share) ou synchronise.", r.label());
        }
        Cmd::TwoAdmins { file, investigation, on, off } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            if !on && !off {
                bail!("indique --on ou --off");
            }
            v.set_two_admins(inv, on)?;
            println!("Deux admins pour exclure un rédacteur : {}", yes(on));
        }
        Cmd::Successor { file, investigation, who, days } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let key = who.as_deref().map(|w| v.resolve_member(inv, w)).transpose()?;
            v.set_successor(inv, key.as_deref(), days)?;
            match who {
                Some(w) => println!("{w} pourra réclamer le projet après {days} jours sans nouvelles de toi."),
                None => println!("Plus de successeur."),
            }
        }
        Cmd::Claim { file, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            v.claim(inv)?;
            let c = v.members_view(inv)?.claim;
            match c {
                Some(c) => println!("Réclamation faite : le projet est à toi le {} si le propriétaire ne dit rien d'ici là.", c.effective.format("%d/%m/%Y")),
                None => println!("Réclamation faite."),
            }
        }
        Cmd::Decisions { file, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let view = v.members_view(inv)?;
            let name = |k: &str| view.members.iter().find(|m| m.key == k).map(|m| m.name.clone()).unwrap_or_else(|| fingerprint(k));
            for d in v.decision_log(inv)? {
                let what = match &d.act {
                    Act::Genesis { .. } => "crée le projet".to_string(),
                    Act::Admit { name: n, role, .. } => format!("fait entrer {n} comme {}", role.label()),
                    Act::SetRole { key, role } => format!("{} devient {}", name(key), role.label()),
                    Act::Exclude { key } => format!("exclut {}", name(key)),
                    Act::Approve { .. } => "accepte une exclusion".into(),
                    Act::Leave => "quitte le projet".into(),
                    Act::Transfer { key } => format!("transmet le projet à {}", name(key)),
                    Act::Policy { two_admins } => format!("deux admins pour exclure : {}", yes(*two_admins)),
                    Act::Successor { key: Some(k), days } => format!("désigne {} comme successeur ({days} jours)", name(k)),
                    Act::Successor { key: None, .. } => "retire le successeur".into(),
                    Act::Alive => "toujours là".into(),
                    Act::Claim => "réclame le projet".into(),
                    Act::Rekey { .. } => "passe à une clé propre au projet".into(),
                };
                let state = match d.state {
                    "applied" => "",
                    "pending" => "  [attend un second admin]",
                    "waiting" => "  [attend une décision pas encore reçue]",
                    _ => "  [refusée]",
                };
                println!("{}  {}  {} {what}{state}", &d.id[..8], d.date.format("%d/%m/%Y %H:%M"), d.signer_name);
            }
        }
        Cmd::Invite { file, investigation, name, role, uses, days, password, waiting_room } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            if !v.sync_info().enabled {
                v.set_sync_enabled(true)?;
            }
            let pw = if password { Some(read_password("Mot de passe du lien : ")?) } else { None };
            let o = LinkOptions { name, role: parse_role(&role)?, password: pw, max_uses: uses, days, waiting_room };
            let id = v.create_link(inv, o)?;
            let l = v.links(inv).into_iter().find(|l| l.id == id).unwrap();
            println!("Lien « {} » : {}, {} personne(s), jusqu'au {}{}{}", l.name, l.role.label(), l.max_uses, l.expires.format("%d/%m/%Y"),
                if l.has_password { ", avec mot de passe" } else { "" }, if l.waiting_room { ", salle d'attente" } else { "" });
            println!("\n  {}\n", l.code.unwrap_or_default());
            println!("Il ne marche que pendant que ce coffre est en ligne (hush serve).");
        }
        Cmd::Links { file, investigation, revoke, unlock } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let pick = |q: &str, v: &Vault| -> Result<String> {
                let hits: Vec<_> = v.links(inv).into_iter().filter(|l| l.id.starts_with(q) || l.name.eq_ignore_ascii_case(q)).collect();
                match hits.as_slice() {
                    [l] => Ok(l.id.clone()),
                    [] => bail!("aucun lien « {q} »"),
                    _ => bail!("plusieurs liens « {q} » : donne son id"),
                }
            };
            if let Some(q) = revoke {
                let id = pick(&q, &v)?;
                v.revoke_link(&id)?;
                println!("Lien révoqué.");
            } else if let Some(q) = unlock {
                let id = pick(&q, &v)?;
                v.unlock_link(&id)?;
                println!("Lien débloqué.");
            }
            let links = v.links(inv);
            if links.is_empty() {
                println!("Aucun lien. « hush invite » en crée un.");
            }
            for l in links {
                let state = if l.revoked { "révoqué" } else if l.locked { "bloqué (mots de passe faux)" } else if !l.valid { "plus valable" } else { "valable" };
                println!("{}  {:<16} {:<10} {}/{}  jusqu'au {}  {state}", &l.id[..8], l.name, l.role.label(), l.uses, l.max_uses, l.expires.format("%d/%m/%Y"));
            }
            for a in v.alerts().into_iter().filter(|a| a.investigation == inv) {
                println!("Alerte du {} : {}", a.at.format("%d/%m/%Y %H:%M"), a.message);
            }
        }
        Cmd::Requests { file, investigation, accept, refuse } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let find = |q: &str, v: &Vault| -> Result<JoinRequest> {
                let hits: Vec<_> = v.requests(inv).into_iter().filter(|r| r.name.eq_ignore_ascii_case(q) || handle(&r.name, &r.key).eq_ignore_ascii_case(q) || fingerprint(&r.key).eq_ignore_ascii_case(q)).collect();
                match hits.as_slice() {
                    [r] => Ok(r.clone()),
                    [] => bail!("personne « {q} » en salle d'attente"),
                    _ => bail!("plusieurs « {q} » : donne leur empreinte"),
                }
            };
            if let Some(q) = accept {
                let r = find(&q, &v)?;
                v.accept_request(&r.link, &r.key)?;
                println!("{} peut entrer : le projet lui arrive à son prochain essai.", r.name);
            } else if let Some(q) = refuse {
                let r = find(&q, &v)?;
                v.refuse_request(&r.link, &r.key)?;
                println!("Demande de {} refusée.", r.name);
            }
            let waiting = v.requests(inv);
            if waiting.is_empty() {
                println!("Personne en salle d'attente.");
            }
            for r in waiting {
                println!("{}  depuis le {}", handle(&r.name, &r.key), r.at.format("%d/%m/%Y %H:%M"));
            }
        }
        Cmd::Info { file } => {
            let i = info(&file)?;
            println!("Format         : v{}", i.version);
            println!("Chiffré        : {}", yes(i.encrypted));
            if i.encrypted {
                println!("Fichier clé    : {}", yes(i.keyfile));
                println!("Clé physique   : {}", yes(i.hardware_key));
                println!("Dérivation     : Argon2id, {} Kio, {} passes, {} voies", i.kdf_mem_kib, i.kdf_passes, i.kdf_lanes);
            }
        }
        Cmd::List { file } => {
            let v = open(&file, keyfile, &author)?;
            println!("{}", v.name());
            for i in v.investigations() {
                println!("  {}  {:<40} {}", &i.uuid.to_string()[..8], i.title, i.status.label());
            }
        }
        Cmd::Create { file, title } => {
            let mut v = open(&file, keyfile, &author)?;
            let u = v.create_investigation(&title)?;
            v.save()?;
            println!("Projet créé : {title} ({})", &u.to_string()[..8]);
        }
        Cmd::Show { file, investigation, json } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let tree = v.investigation(inv)?;
            let items = v.items(inv)?;
            if json {
                let out = serde_json::json!({ "investigation": tree, "items": items });
                println!("{}", serde_json::to_string_pretty(&out)?);
                return Ok(());
            }
            println!("{} — {}", tree.title, tree.status.label());
            if !tree.summary.is_empty() {
                println!("{}", tree.summary);
            }
            print_items(&items, None, 1);
            if !tree.links.is_empty() {
                println!("\nLiens");
                let title = |u: &uuid::Uuid| items.iter().find(|i| &i.uuid == u).map(|i| i.title.as_str()).unwrap_or("?");
                for l in &tree.links {
                    println!("  {} ── {} ──▶ {}", title(&l.from), l.label, title(&l.to));
                }
            }
        }
        Cmd::Add { file, investigation, text, title, url, entity, path, source, fields } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let mut new = if let Some(t) = text {
                NewItem::text(title.clone().unwrap_or_else(|| first_line(&t)), t)
            } else if let Some(u) = url {
                let mut n = NewItem::link(u);
                if let Some(t) = &title {
                    n.title = t.clone();
                }
                n
            } else if let Some(e) = entity {
                let (kind, value) = e.split_once(':').context("--entity attend type:valeur")?;
                NewItem::entity(kind, value)
            } else if let Some(p) = path {
                let u = v.add_path(inv, &p, None)?;
                v.save()?;
                println!("Ajouté : {} ({})", p.display(), &u.to_string()[..8]);
                return Ok(());
            } else {
                bail!("indique --text, --url, --entity ou --path");
            };
            new.source = source;
            for f in fields {
                let (name, value) = f.split_once('=').context("--field attend nom=valeur")?;
                new.fields.push(Field::new(name, value));
            }
            let label = new.title.clone();
            let u = v.add_item(inv, new)?;
            v.save()?;
            println!("Ajouté : {label} ({})", &u.to_string()[..8]);
        }
        Cmd::Link { file, investigation, from, to, label } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let (a, b) = (v.resolve_item(inv, &from)?, v.resolve_item(inv, &to)?);
            v.link(inv, a, b, label)?;
            v.save()?;
        }
        Cmd::Rm { file, investigation, item } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let u = v.resolve_item(inv, &item)?;
            v.delete_item(inv, u)?;
            v.save()?;
            println!("Mis à la corbeille (récupérable jusqu'au ménage).");
        }
        Cmd::Get { file, investigation, item, out } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let u = v.resolve_item(inv, &item)?;
            let mut f = std::fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&out)
                .with_context(|| format!("impossible de créer {}", out.display()))?;
            let n = v.read_file(inv, u, &mut f)?;
            f.flush()?;
            println!("{} octets écrits dans {}", n, out.display());
        }
        Cmd::Checkpoint { file, investigation, message } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let id = v.checkpoint(inv, message)?;
            println!("Version marquée {}", id.short());
        }
        Cmd::Log { file, investigation, item } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            if let Some(q) = item {
                let u = v.resolve_item(inv, &q)?;
                for (ver, state) in v.item_history(inv, u)? {
                    let what = match state {
                        Some(i) => format!("« {} »", i.title),
                        None => "supprimé".into(),
                    };
                    println!("{}  {}  {:<10} {}", ver.id.short(), ver.date.format("%d/%m/%Y %H:%M"), ver.author, what);
                }
            } else {
                for ver in v.history(inv)? {
                    let kind = match ver.kind {
                        VersionKind::Checkpoint => "●",
                        VersionKind::Restore => "↺",
                        VersionKind::Merge => "⑂",
                        VersionKind::Auto => "·",
                    };
                    let what = if ver.message.is_empty() {
                        ver.actions
                            .iter()
                            .map(|a| format!("{} {}", a.op, a.detail).trim().to_string())
                            .collect::<Vec<_>>()
                            .join(", ")
                    } else {
                        ver.message.clone()
                    };
                    let seal = match ver.trust {
                        Trust::Verified => "✓",
                        Trust::Unsigned => " ",
                        Trust::Invalid => "✗",
                    };
                    let who = match &ver.signer {
                        Some(k) => handle(&ver.author, k),
                        None => ver.author.clone(),
                    };
                    println!("{} {} {}  {}  {:<16} {}", kind, seal, ver.id.short(), ver.date.format("%d/%m/%Y %H:%M"), who, what);
                }
            }
        }
        Cmd::Diff { file, investigation, from, to } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let a = v.resolve_version(inv, &from)?;
            let b = to.map(|t| v.resolve_version(inv, &t)).transpose()?;
            let d = v.diff(inv, a, b)?;
            if d.is_empty() {
                println!("Aucun changement.");
            }
            for i in &d.added {
                println!("+ {}", i.title);
            }
            for i in &d.removed {
                println!("- {}", i.title);
            }
            for c in &d.changed {
                println!("~ {}", c.after.title);
                for l in c.text.iter().filter(|l| l.tag != ' ') {
                    println!("    {} {}", l.tag, l.text);
                }
            }
            for l in &d.links_added {
                println!("+ lien « {} »", l.label);
            }
            for l in &d.links_removed {
                println!("- lien « {} »", l.label);
            }
        }
        Cmd::Restore { file, investigation, version } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let ver = v.resolve_version(inv, &version)?;
            let id = v.restore(inv, ver)?;
            println!("Projet restauré (nouvelle version {}). Rien n'a été effacé.", id.short());
        }
        Cmd::Tag { file, investigation, name } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            v.tag(inv, &name, None)?;
            v.save()?;
            println!("Jalon « {name} » posé.");
        }
        Cmd::Passwd { file, new_keyfile, drop_keyfile, allow_weak } => {
            let mut v = open(&file, keyfile.clone(), &author)?;
            let pw = new_password(allow_weak)?;
            let mut c = Credentials::password(pw);
            let kf = match (new_keyfile, drop_keyfile) {
                (Some(p), _) => Some(std::fs::read(p)?),
                (None, true) => None,
                (None, false) => keyfile,
            };
            if let Some(k) = kf {
                c = c.with_keyfile(k);
            }
            v.change_credentials(&c, current_kdf(&file)?)?;
            println!("Mot de passe changé. L'ancien fichier est gardé en {}.", file.with_extension("hush.bak").display());
        }
        Cmd::Recovery { file, threshold, pieces } => {
            let mut v = open(&file, keyfile, &author)?;
            let shares = v.create_recovery(threshold, pieces)?;
            println!("Code de secours : {pieces} morceaux, {threshold} suffisent pour rouvrir le coffre.");
            println!("Donne chaque morceau à une personne différente. Ils ne seront plus jamais affichés.\n");
            for s in shares {
                println!("  {s}");
            }
        }
        Cmd::Recover { file, pieces } => {
            let mut v = Vault::open_on(&file, Unlock::Recovery(pieces), &author, Device::standard()?)?;
            println!("Coffre ouvert avec le code de secours. Choisis un nouveau mot de passe.");
            let pw = new_password(false)?;
            let kdf = current_kdf(&file)?;
            v.change_credentials(&Credentials::password(pw), kdf)?;
            println!("Nouveau mot de passe enregistré.");
        }
        Cmd::Strength => {
            let pw = read_password("Mot de passe à évaluer : ")?;
            let s = strength::estimate(&pw);
            println!("{} ({} bits) — cassage estimé : {}", s.label, s.bits, s.crack_time);
        }
    }
    Ok(())
}

fn current_kdf(file: &Path) -> Result<KdfParams> {
    let i = info(file)?;
    Ok(KdfParams { mem_kib: i.kdf_mem_kib, passes: i.kdf_passes, lanes: i.kdf_lanes })
}

fn start_tor(v: &Arc<Mutex<Vault>>) -> Result<hush_net::Net> {
    println!("Connexion au réseau Tor…");
    let net = hush_net::Net::start(v.clone()).map_err(anyhow::Error::msg)?;
    let address = net.wait_online(std::time::Duration::from_secs(120)).map_err(anyhow::Error::msg)?;
    println!("Adresse de ce coffre : {address}");
    Ok(net)
}

fn print_diff(d: &hush_core::Diff) {
    for i in &d.added {
        println!("  + {}", i.title);
    }
    for i in &d.removed {
        println!("  - {}", i.title);
    }
    for c in &d.changed {
        println!("  ~ {}", c.after.title);
    }
    for l in &d.links_added {
        println!("  + lien {}", l.label);
    }
    for l in &d.links_removed {
        println!("  - lien {}", l.label);
    }
}

fn outcome(r: &Received) -> String {
    let mut s = match r.outcome {
        Outcome::New => format!("nouveau projet, {} élément(s)", r.added),
        Outcome::UpToDate => "déjà à jour".into(),
        Outcome::FastForward => format!("mise à jour : {} ajouté(s), {} modifié(s)", r.added, r.changed),
        Outcome::Merged => format!("fusionnée : {} ajouté(s), {} modifié(s)", r.added, r.changed),
        Outcome::Held => format!("à récupérer : {} ajouté(s), {} modifié(s)", r.added, r.changed),
    };
    if r.conflicts > 0 {
        s += &format!(", {} conflit(s) à trancher", r.conflicts);
    }
    s
}

fn open(file: &Path, keyfile: Option<Vec<u8>>, author: &str) -> Result<Vault> {
    let i = info(file)?;
    let unlock = if !i.encrypted {
        Unlock::None
    } else {
        let mut c = Credentials::password(read_password("Mot de passe : ")?);
        if let Some(k) = keyfile {
            c = c.with_keyfile(k);
        }
        Unlock::Credentials(c)
    };
    Ok(Vault::open_on(file, unlock, author, Device::standard()?)?)
}

fn read_password(prompt: &str) -> Result<String> {
    if let Ok(p) = std::env::var("HUSH_PASSWORD") {
        return Ok(p);
    }
    Ok(rpassword::prompt_password(prompt)?)
}

fn new_password(allow_weak: bool) -> Result<String> {
    let pw = if let Ok(p) = std::env::var("HUSH_NEW_PASSWORD") {
        p
    } else {
        let a = rpassword::prompt_password("Nouveau mot de passe : ")?;
        let b = rpassword::prompt_password("Encore une fois : ")?;
        if a != b {
            bail!("les deux mots de passe sont différents");
        }
        a
    };
    let s = strength::estimate(&pw);
    eprintln!("Robustesse : {} — cassage estimé : {}", s.label, s.crack_time);
    if !s.acceptable && !allow_weak {
        bail!("mot de passe trop faible. Une phrase de 6 mots ou plus au hasard est une bonne option (--allow-weak pour passer outre)");
    }
    Ok(pw)
}

fn print_items(items: &[Item], folder: Option<uuid::Uuid>, depth: usize) {
    for i in items.iter().filter(|i| i.folder == folder) {
        let icon = match i.kind {
            ItemKind::Folder => "▸",
            ItemKind::Image => "▣",
            ItemKind::File => "▤",
            ItemKind::Text => "¶",
            ItemKind::Link => "↗",
            ItemKind::Entity => "◆",
        };
        let extra = match (&i.entity_type, &i.file) {
            (Some(t), _) => format!("  [{t}]"),
            (_, Some(f)) => format!("  {} · {}", human_size(f.size), &f.sha256[..12]),
            _ => String::new(),
        };
        println!("{}{} {}{}  ({})", "  ".repeat(depth), icon, i.title, extra, &i.uuid.to_string()[..8]);
        for f in &i.fields {
            println!("{}  {} : {}", "  ".repeat(depth + 1), f.name, f.value);
        }
        if i.kind == ItemKind::Folder {
            print_items(items, Some(i.uuid), depth + 1);
        }
    }
}

fn human_size(n: u64) -> String {
    match n {
        n if n < 1024 => format!("{n} o"),
        n if n < 1 << 20 => format!("{:.1} Kio", n as f64 / 1024.0),
        n if n < 1 << 30 => format!("{:.1} Mio", n as f64 / (1u64 << 20) as f64),
        n => format!("{:.1} Gio", n as f64 / (1u64 << 30) as f64),
    }
}

fn first_line(t: &str) -> String {
    t.lines().next().unwrap_or("").chars().take(60).collect()
}

/// lecteur, rédacteur, admin (en français ou en anglais).
fn parse_role(s: &str) -> Result<Role> {
    Ok(match s.trim().to_lowercase().as_str() {
        "lecteur" | "reader" => Role::Reader,
        "redacteur" | "rédacteur" | "writer" => Role::Writer,
        "admin" => Role::Admin,
        "proprietaire" | "propriétaire" | "owner" => bail!("on devient propriétaire par « hush transfer »"),
        other => bail!("rôle inconnu : {other} (lecteur, redacteur ou admin)"),
    })
}

fn yes(b: bool) -> &'static str {
    if b { "oui" } else { "non" }
}
