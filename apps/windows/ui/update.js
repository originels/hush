// A newer Hush (app/src/update.rs): looked for soon after the start, then four times a day. Left on, it is downloaded
// alone; turned off, Hush only says there is one. Updater.swift, on the Mac.

const updating = {
  /** « quit »: installed when Hush quits. « password »: the system asks for it. null: this copy cannot. */
  way: null,
  /** idle, looking, latest, available, downloading, fetched (Linux: to install), installing, ready, hand, failed */
  phase: "idle",
  found: null,
  got: 0,
  why: "",
  /** The settings, when they show it. */
  watch: null,
  auto: () => memory.get("updatesAutomatic", true),
  busy: () => ["looking", "downloading", "installing"].includes(updating.phase),

  to(phase, more) { Object.assign(updating, more, { phase }); updating.watch?.(); },

  said() {
    const u = updating, v = u.found?.version;
    return { idle: "", looking: tr("Recherche…"), latest: tr("À jour"), available: tr("Hush %@ est disponible.", v), downloading: tr("Téléchargement de Hush %@ : %lld %%", v, Math.floor(u.got * 100 / Math.max(u.found?.size ?? 1, 1))).replace("%%", "%"),
      fetched: tr("Hush %@ est téléchargé, prêt à être installé.", v), installing: tr("Installation de Hush %@…", v), ready: u.way === "quit" ? tr("Hush %@ est prêt : il s'installe quand tu quittes.", v) : tr("Hush %@ est prêt.", v),
      hand: tr("Hush %@ est disponible, mais ne peut pas s'installer tout seul ici.", v), failed: u.why }[u.phase];
  },

  /** What there is to do now: its name and what it does. */
  next() {
    const u = updating;
    return { available: [tr("Mettre à jour"), () => u.get()], fetched: [tr("Installer"), () => u.install()], ready: [tr("Relancer"), () => u.restart()], hand: [tr("Ouvrir le site"), () => invoke("open_link", { url: "https://originels.github.io/hush/" })] }[u.phase];
  },
  act() { const n = updating.next(); return n && action(n[0], "main", n[1]); },
  /** Said once: closing it is « later », and it stays in the settings. */
  tell() { const n = updating.next(); if (n) toast(updating.phase === "ready" ? tr("Hush %@ est prêt.", updating.found.version) : updating.said(), n[0], n[1], () => {}); },

  /** `asked`: by the person, who then sees that GitHub does not answer. */
  async look(asked) {
    const u = updating, before = u.phase;
    if (u.busy() || ["fetched", "ready"].includes(before)) return;
    if (asked) u.to("looking");
    try {
      const found = await invoke("update_look"), known = u.found?.version === found?.version;
      if (!found) return u.to("latest");
      u.to(before === "hand" && known ? "hand" : "available", { found });
      if (u.phase === "available" && u.auto()) await u.get(); else if (!asked && !known) u.tell();
    } catch (e) { if (asked || e?.code === "not_ours") u.fail(e); else u.to(before); }
  },
  async get() {
    const u = updating;
    u.to("downloading", { got: 0 });
    try { await invoke("update_fetch", { found: u.found }); } catch (e) { return u.fail(e); }
    u.to(u.way === "quit" ? "ready" : "fetched");
    u.tell();
  },
  async install() {
    const u = updating;
    u.to("installing");
    try { u.to(await invoke("update_install") ? "ready" : "fetched"); } catch (e) { if (e?.code === "by_hand") u.to("hand"); else return u.fail(e); }
    if (u.phase !== "fetched") u.tell();
  },
  async restart() {
    await pending;
    if (vault && await invoke("unsaved") && !await ask(tr("Des changements ne sont pas enregistrés"), tr("Ils seront perdus si tu continues."), tr("Relancer"))) return;
    invoke("update_restart");
  },
  fail(e) {
    updating.to("failed", { why: { unreachable: tr("GitHub ne répond pas pour l'instant."), not_ours: tr("Ce qui est arrivé n'est pas signé par Hush : rien n'a été installé.") }[e?.code] ?? tr("La mise à jour n'a pas pu être enregistrée sur ce disque.") });
  },
  turn(on) { memory.set("updatesAutomatic", on); if (on && updating.phase === "available") updating.get(); },
};

/** From the app, during a download. */
function arrived(n) { updating.got = n; updating.watch?.(); }

invoke("update_way").then(way => {
  updating.way = way;
  if (!way) return;
  setTimeout(updating.look, 5000);
  setInterval(updating.look, 6 * 3600e3);
}).catch(() => {});
