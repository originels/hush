//! `hush`: open, read and update `.hush` investigation files from the terminal.

use std::io::Write;
use std::sync::{Arc, Mutex};
use std::path::{Path, PathBuf};

use anyhow::{bail, Context, Result};
use clap::{Parser, Subcommand};
use hush_core::strength;
use hush_core::*;

#[derive(Parser)]
#[command(name = "hush", version, about = "Coffres d'enquête .hush : compressés, versionnés, chiffrés.")]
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
    /// Les enquêtes du coffre.
    List { file: PathBuf },
    /// Crée une enquête.
    Create { file: PathBuf, title: String },
    /// Le contenu d'une enquête.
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
    /// Point d'étape : fige l'enquête avec un message.
    Checkpoint {
        file: PathBuf,
        investigation: String,
        #[arg(short, long)]
        message: String,
    },
    /// L'historique d'une enquête, ou d'un seul élément.
    Log {
        file: PathBuf,
        investigation: String,
        #[arg(long)]
        item: Option<String>,
    },
    /// Ce qui a changé depuis une version (ou entre deux).
    Diff { file: PathBuf, investigation: String, from: String, to: Option<String> },
    /// Remet l'enquête comme à une version (sans rien effacer).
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
    /// Partage une enquête : l'écrit seule, avec son historique, dans un fichier fermé par un code.
    Share {
        file: PathBuf,
        investigation: String,
        /// Le fichier de partage à créer.
        #[arg(short, long)]
        out: PathBuf,
        #[arg(long, hide = true)]
        insecure_fast_kdf: bool,
    },
    /// Reçoit un partage : ajoute l'enquête, ou fusionne avec celle qui est déjà là.
    Receive {
        file: PathBuf,
        /// Le fichier de partage reçu.
        share: PathBuf,
        /// Le code donné avec le partage (demandé s'il manque).
        #[arg(long)]
        code: Option<String>,
    },
    /// Les conflits d'une enquête, ou en tranche un.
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
    /// Ton identité dans ce coffre : le nom et la clé qui signent tes versions.
    Identity {
        file: PathBuf,
        /// Change le nom (la clé reste la même).
        #[arg(long)]
        name: Option<String>,
    },
    /// Les membres d'une enquête : qui y a écrit, avec sa clé.
    Members { file: PathBuf, investigation: String },
    /// Reste en ligne sur Tor pour que les autres membres puissent synchroniser (Ctrl-C pour arrêter).
    Serve {
        file: PathBuf,
        /// Affiche une invitation dans cette enquête.
        #[arg(long)]
        invite: Option<String>,
    },
    /// Rejoint une enquête avec une invitation reçue d'un membre.
    Join { file: PathBuf, code: String },
    /// Synchronise une enquête avec les membres joignables par Tor.
    Sync { file: PathBuf, investigation: String },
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
            Vault::create(&file, CreateOptions { name, credentials, kdf, author })?;
            println!("Coffre créé : {}", file.display());
        }
        Cmd::Share { file, investigation, out, insecure_fast_kdf } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let kdf = if insecure_fast_kdf { KdfParams::insecure_fast() } else { KdfParams::default() };
            let code = v.share(inv, &out, kdf)?;
            println!("Partage écrit : {}", out.display());
            println!("Code : {code}");
            println!("Donne le fichier et le code par deux chemins différents (le fichier par clé USB, le code de vive voix).");
        }
        Cmd::Receive { file, share, code } => {
            let mut v = open(&file, keyfile, &author)?;
            let code = match code {
                Some(c) => c,
                None => rpassword::prompt_password("Code du partage : ")?,
            };
            for r in v.receive(&share, &code)? {
                let what = match r.outcome {
                    Outcome::New => format!("nouvelle enquête, {} élément(s)", r.added),
                    Outcome::UpToDate => "déjà à jour".into(),
                    Outcome::FastForward => format!("mise à jour : {} ajouté(s), {} modifié(s)", r.added, r.changed),
                    Outcome::Merged => format!("fusionnée : {} ajouté(s), {} modifié(s)", r.added, r.changed),
                };
                println!("{} — {what}", r.title);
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
            loop {
                std::thread::sleep(std::time::Duration::from_secs(1));
                for e in net.take_events() {
                    match (e.received, e.error) {
                        (Some(r), _) => println!("{} — {}", r.title, outcome(&r)),
                        (None, Some(err)) => println!("session refusée ou coupée : {err}"),
                        (None, None) => println!("un membre est passé, rien de nouveau"),
                    }
                }
            }
        }
        Cmd::Join { file, code } => {
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            v.lock().unwrap().set_sync_enabled(true)?;
            let net = start_tor(&v)?;
            println!("Connexion à l'autre coffre…");
            match net.join(&code).map_err(anyhow::Error::msg)? {
                Some(r) => println!("{} — {}", r.title, outcome(&r)),
                None => println!("rien reçu"),
            }
        }
        Cmd::Sync { file, investigation } => {
            let v = Arc::new(Mutex::new(open(&file, keyfile, &author)?));
            let inv = v.lock().unwrap().resolve_investigation(&investigation)?;
            let net = start_tor(&v)?;
            let results = net.sync(inv).map_err(anyhow::Error::msg)?;
            if results.is_empty() {
                println!("Aucun autre membre joignable par Tor dans cette enquête.");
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
        Cmd::Identity { file, name } => {
            let mut v = open(&file, keyfile, &author)?;
            if let Some(n) = name {
                v.set_identity_name(n)?;
            }
            let id = v.identity()?;
            println!("{} · {}", id.name, id.fingerprint);
            println!("Empreinte : {}", id.fingerprint_long);
            println!("La clé du coffre. Chaque enquête a en plus sa propre clé et sa propre adresse Tor (voir « hush members »), pour qu'on ne puisse pas relier tes enquêtes entre elles.");
        }
        Cmd::Members { file, investigation } => {
            let mut v = open(&file, keyfile, &author)?;
            let inv = v.resolve_investigation(&investigation)?;
            let me = v.identity()?.key;
            for m in v.investigation(inv)?.members {
                let you = if m.key == me { "  (toi)" } else { "" };
                println!("{} · {}  depuis le {}{you}", m.name, fingerprint(&m.key), m.since.format("%d/%m/%Y"));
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
            println!("Enquête créée : {title} ({})", &u.to_string()[..8]);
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
        Cmd::Add { file, investigation, text, title, url, entity, path, source } => {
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
            println!("Point d'étape {}", id.short());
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
                        Some(k) => format!("{} · {}", ver.author, fingerprint(k)),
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
            println!("Enquête restaurée (nouvelle version {}). Rien n'a été effacé.", id.short());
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
            let mut v = Vault::open(&file, Unlock::Recovery(pieces), &author)?;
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

fn outcome(r: &Received) -> String {
    let mut s = match r.outcome {
        Outcome::New => format!("nouvelle enquête, {} élément(s)", r.added),
        Outcome::UpToDate => "déjà à jour".into(),
        Outcome::FastForward => format!("mise à jour : {} ajouté(s), {} modifié(s)", r.added, r.changed),
        Outcome::Merged => format!("fusionnée : {} ajouté(s), {} modifié(s)", r.added, r.changed),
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
    Ok(Vault::open(file, unlock, author)?)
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

fn yes(b: bool) -> &'static str {
    if b { "oui" } else { "non" }
}
