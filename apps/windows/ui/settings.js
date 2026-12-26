// The settings, in one window: the open project, one's account, the vault, the app (AccountViews.swift, on the Mac).
// Only what works here is shown.

const LANGUAGES = { fr: "Français", en: "English", es: "Español", "pt-BR": "Português (Brasil)", ru: "Русский", ar: "العربية", fa: "فارسی", "zh-Hans": "简体中文", de: "Deutsch", tr: "Türkçe" };

function settings(first) {
  if (document.querySelector(".settings")) return;
  const all = [
    ...current ? [["project", "network", tr("Ce projet"), tr("Son nom, ton pseudo, son partage et sa suppression."), projectPart]] : [],
    ["account", "person.crop.circle", tr("Mon compte"), tr("Le même dans tous tes coffres, gardé sur cet ordinateur."), accountPart],
    ...vault ? [["vault", "box", tr("Ce coffre"), tr("Son fichier et sa protection."), vaultPart]] : [],
    ["app", "grid", tr("L'app"), tr("La langue, l'affichage et les mises à jour de Hush."), appPart],
  ];
  let now = all.find(s => s[0] === first) ?? all[0], clean = [];
  const list = el("nav", ""), right = el("div", "right");
  const group = (title, ...rows) => el("section", "", heading(title), el("div", "box", ...rows));
  /** `more`: shown under the line. */
  const row = (symbol, title, detail, act, ...more) => { const e = el("div", "row_", icon(symbol, 16), el("div", "words", el("strong", "", title), detail && el("small", "", detail), ...more), act); e.querySelector("strong").dir = "auto"; return e; };
  const switched = (on, label, act) => { const i = el("input", "switch"); i.type = "checkbox"; i.setAttribute("role", "switch"); i.setAttribute("aria-label", label); i.checked = on; i.onchange = () => act(i.checked); return i; };
  const said = e => { toastIn(wrong(e)); };
  const note = el("p", "wrong");
  note.setAttribute("role", "alert");
  function toastIn(t) { note.textContent = t; }

  /** A name changed in place. */
  function nameRow(symbol, name, detail, label, max, save) {
    const change_ = action(tr("Renommer…"), "", () => { const open = f.hidden; f.hidden = !open; change_.textContent = open ? tr("Annuler") : tr("Renommer…"); box.value = name; check(); if (open) { box.focus(); box.select(); } });
    const box = titleBox(label), ok = el("button", "button main", tr("Enregistrer")), f = el("form", "row", box, ok);
    const check = () => { ok.disabled = !box.value.trim(); };
    box.maxLength = max;
    box.oninput = check;
    f.hidden = true;
    f.onsubmit = async e => {
      e.preventDefault();
      const t = box.value.trim();
      if (!t || t === name) return draw();
      ok.disabled = true;
      try { await save(t); draw(); } catch (x) { said(x); check(); }
    };
    return row(symbol, name, detail, change_, f);
  }
  const here = () => shelf.find(p => p.uuid === current) ?? { uuid: current, title: called };

  function projectPart() {
    const mine_ = me && nameRow("person.crop.circle", me.name, tr("Ce pseudo ne change que dans ce projet. S'il est différent de celui de ton compte, ta photo n'y est pas partagée."), tr("Ton pseudo"), 32, async name => {
      await pending;
      // the account's own name: this project follows it again
      await invoke("set_name_here", { inv: current, name: name === account.name ? "" : name });
      await refresh(current);
    });
    if (mine_) mine_.querySelector("strong").replaceChildren(handle(me));
    return [
      group(tr("Nom"), !writable ? row("pencil", called, tr("Lecture seule")) : nameRow("pencil", called, tr("Le nouveau nom est gardé dans l'historique et arrive chez les autres membres à la prochaine synchro."), tr("Titre du projet"), 120, async title => {
        await pending;
        home(await invoke("rename_project", { inv: current, title }).catch(e => { throw e?.code === "refused" ? { message: NOT_YOURS } : e; }), true);
        called = title;
        await refresh(current);
      })),
      mine_ ? group(tr("Ton pseudo dans ce projet"), mine_) : "",
      group(tr("Partage et sauvegarde"),
        row("share", tr("Partager"), tr("Une copie du projet dans un fichier, à donner à quelqu'un."), action(tr("Partager…"), "", () => pending.then(() => pack("share", here())))),
        row("disk", tr("Sauvegarde"), tr("Le projet dans un fichier, avec ta place dedans."), action(tr("Sauvegarder…"), "", () => pending.then(() => pack("backup", here()))))),
      group(tr("Suppression"), row("trash", tr("Supprimer le projet"), tr("Il disparaît de ce coffre. Les autres membres gardent leur copie."), action(tr("Supprimer…"), "danger", async () => { const was = current; await dropProject(here()); if (current !== was) d.close(); }))),
    ];
  }

  function accountPart() {
    const who = me ?? account, photo = portrait(96, 22), pick_ = el("input"), box = titleBox(tr("Ton pseudo")), ok = el("button", "button main", tr("Enregistrer")), f = el("form", "row", box, ok);
    const pencil = tool("pencil", tr("Changer le pseudo"), () => { f.hidden = !f.hidden; box.value = account.name; if (!f.hidden) { box.focus(); box.select(); } }, 13);
    const after = async a => { account = a; if (current) await refresh(current); if (vault) home(vault, true); draw(); };
    pick_.type = "file";
    pick_.accept = "image/*";
    pick_.hidden = true;
    pick_.onchange = async () => {
      try {
        // drawn again, so that nothing else of the file comes along (place, camera, date)
        const b = await createImageBitmap(pick_.files[0]), c = el("canvas"), n = Math.min(b.width, b.height);
        c.width = c.height = 256;
        c.getContext("2d").drawImage(b, (b.width - n) / 2, (b.height - n) / 2, n, n, 0, 0, 256, 256);
        const blob = await new Promise(done => c.toBlob(done, "image/jpeg", 0.85));
        const a = await invoke("set_photo", { photo: [...new Uint8Array(await blob.arrayBuffer())] });
        await readFace();
        await after(a);
      } catch (e) { toastIn(e?.code ? wrong(e) : tr("photo illisible")); }
    };
    box.maxLength = 32;
    f.hidden = true;
    f.onsubmit = async e => { e.preventDefault(); const name = box.value.trim(); if (!name) return; try { await after(await invoke("set_name", { name })); } catch (x) { said(x); } };
    const long = el("code", "", who.fingerprint_long);
    return [
      el("div", "identity", photo, el("div", "words", el("div", "row", handle(who), pencil), f, long, el("small", "", me ? tr("Ta clé dans le projet « %@ »", called) : tr("Ta clé de compte. Dans chaque projet, tu en as une autre.")),
        el("div", "row", action(face ? tr("Changer la photo") : tr("Choisir une photo"), "", () => pick_.click()), face ? action(tr("Retirer la photo"), "", async () => { try { const a = await invoke("set_photo", { photo: [] }); await readFace(); await after(a); } catch (e) { said(e); } }) : "", pick_))),
      ...face ? [group(tr("Visible par les membres"), row("person.2", tr("Partager ma photo"), tr("Les membres de tes projets la voient, et reçoivent la nouvelle quand tu la changes. Quelqu'un présent dans deux de tes projets peut te reconnaître."),
        switched(account.photo_shared, tr("Partager ma photo"), async on => { try { account = await invoke("share_photo", { on }); } catch (e) { said(e); draw(); } })))] : [],
      group(tr("Bon à savoir"),
        row("pencil", tr("Ton pseudo"), tr("Changer de pseudo garde la même clé : les 4 caractères ne changent pas et tes anciennes versions restent à toi.")),
        row("shield", tr("Tes 4 caractères"), tr("Pour être sûr que c'est la bonne personne, comparez de vive voix ses 4 caractères. Sa clé n'est valable que dans ce projet."))),
    ];
  }

  let changed = "";
  function vaultPart() {
    const h = vault.header, has = vault.encrypted, does = has ? tr("Changer le mot de passe…") : tr("Ajouter un mot de passe…"), yes = has ? tr("Changer") : tr("Chiffrer le coffre");
    const l = newPassword(has ? tr("Nouveau mot de passe") : tr("Une phrase de 6 mots ou plus"), () => { ok.disabled = !l.good(); }), ok = el("button", "button main", yes);
    const f = el("form", "column", ...l.boxes, has ? "" : el("small", "soft", tr("Il n'existe aucun moyen de récupérer un mot de passe oublié. Garde aussi une sauvegarde de tes projets.")), ok);
    const open = action(does, "", () => { const on = f.hidden; f.hidden = !on; l.clear(); open.textContent = on ? tr("Annuler") : does; if (on) l.boxes[0].focus(); });
    clean.push(l.clear);
    ok.disabled = f.hidden = true;
    f.onsubmit = async e => {
      e.preventDefault();
      if (!l.good()) return;
      ok.disabled = true;
      ok.textContent = tr("Enregistrement…");
      try {
        await pending;
        home(await invoke("change_password", { password: l.value() }), !!current);
        // the versions have other numbers in an encrypted file
        if (current) await refresh(current);
        changed = has ? tr("Mot de passe changé. L'ancien fichier est gardé à côté en .hush.bak.") : tr("Coffre chiffré. Les copies faites avant (sauvegarde de l'ordinateur, clé USB…) restent lisibles sans mot de passe.");
        draw();
        changed = "";
      } catch (x) { said(x); ok.textContent = yes; ok.disabled = !l.good(); }
    };
    return [group(tr("Fichier"),
      nameRow("box", vault.name, `${vault.folder}${/\\/.test(vault.folder) ? "\\" : "/"}${vault.path.split(/[\\/]/).pop()}`, tr("Nom du coffre"), 80, async name => home(await invoke("rename_vault", { name }), !!current)),
      row(vault.encrypted ? "lock" : "unlock", vault.encrypted ? tr("Chiffré") : tr("Non chiffré"),
        vault.encrypted ? tr("XChaCha20-Poly1305 · Argon2id %lld Mio, %lld passes · fichier clé : %@", h.kdf_mem_kib / 1024 | 0, h.kdf_passes, h.keyfile ? tr("oui") : tr("non")) : tr("Le coffre est compressé et versionné, mais toute personne qui a le fichier peut le lire."),
        open, changed ? el("small", "green", changed) : "", f),
      row("sync", tr("Synchronisation par Tor"), tr("Entre les membres de tes projets, d'ordinateur à ordinateur et sans serveur."), switched(!!net?.enabled, tr("Synchronisation par Tor"), async on => { await setTor(on); if (d.isConnected) draw(); })),
      row("disk", tr("Sauvegarde"), tr("Tous les projets du coffre dans un fichier, avec ta place dans chacun."), shelf.length ? action(tr("Sauvegarder…"), "", () => pending.then(() => pack("backup", null))) : ""))];
  }

  function appPart() {
    const own = memory.get("lang"), choice = el("select", "button"), sides = el("div", "pair", ...[["left", tr("À gauche")], ["right", tr("À droite")]].map(([k, t]) => action(t, sideNow() === k ? "on" : "", () => { setSide("sidebarSide", k); draw(); })));
    for (const [k, t] of [["", tr("Langue du système")], ...Object.entries(LANGUAGES)]) { const o = el("option", "", t); o.value = k; o.selected = (own ?? "") === k; choice.append(o); }
    choice.setAttribute("aria-label", tr("Langue"));
    // every text is written once, when the page loads: it loads again, on what was open
    choice.onchange = async () => { await pending; memory.set("lang", choice.value || null); sessionStorage.setItem("back", JSON.stringify({ vault: !!vault, current, called, page })); location.reload(); };
    const pin = tr("Garder la barre dépliée");
    return [group(tr("Affichage"), row("globe", tr("Langue"), tr("Hush suit la langue de l'ordinateur, sauf si tu en choisis une ici."), choice),
      row("sidebar", tr("Barre latérale"), tr("Repliée, elle ne montre que ses icônes et s'ouvre quand la souris passe dessus."), sides, el("label", "pin", switched(memory.get("sidebarPinned", false), pin, on => setSide("sidebarPinned", on)), pin))),
      streets.there() ? group(tr("Cartographie"), row("mappin", tr("Afficher les rues"), tr("Elles viennent du GitHub de Hush, par petits morceaux quand tu zoomes, et rien n'est gardé sur ton ordinateur. GitHub voit ton adresse IP et peut deviner la zone que tu regardes."),
        switched(!!streets.said(), tr("Afficher les rues"), on => streets.choose(on)))) : "", updating.way ? updates() : ""];
  }

  /** The new versions (update.js). */
  function updates() {
    const auto = tr("Mettre à jour tout seul"), u = updating, line = el("small", "state"), say = () => { line.textContent = u.said(); line.dataset.state = u.phase; };
    const act = el("span", "");
    const show = () => { say(); act.replaceChildren(u.act() ?? action(tr("Vérifier"), "", () => u.look(true))); act.firstChild.disabled = u.busy(); };
    show();
    u.watch = show;
    clean.push(() => { u.watch = null; });
    return group(tr("Mises à jour"),
      row("arrow.down.circle", auto, u.way === "quit" ? tr("Hush télécharge la nouvelle version et l'installe quand tu le quittes. Sinon, il te prévient seulement.") : tr("Hush télécharge la nouvelle version, puis ton système te demande ton mot de passe pour l'installer. Sinon, il te prévient seulement."), switched(u.auto(), auto, on => u.turn(on))),
      row("checkmark.seal", "Hush " + DATA.version, tr("Hush demande à GitHub s'il existe une nouvelle version : GitHub voit ton adresse IP, rien de tes projets."), act, line));
  }

  function draw() {
    clean.forEach(f => f());
    clean = [];
    note.textContent = "";
    list.replaceChildren(el("strong", "", tr("Réglages")), ...all.map(s => { const b = el("button", s === now ? "on" : "", icon(s[1], 15), el("span", "", s[2])); b.setAttribute("aria-current", s === now); b.onclick = () => { now = s; draw(); list.querySelector(".on").focus({ focusVisible: false }); }; return b; }), el("span", "gap"), el("small", "", "Hush " + DATA.version));
    const top = right.querySelector(".body")?.scrollTop ?? 0, again = right.dataset.at === now[0], close = closer(() => d.close());
    right.dataset.at = now[0];
    right.replaceChildren(el("header", "", el("div", "words", el("h2", "", now[2]), el("p", "soft", now[3])), close), el("div", "body", note, ...now[4]()));
    if (again) right.lastChild.scrollTop = top;
  }
  draw();
  const d = sheet("settings", () => { clean.forEach(f => f()); if (current) board.focus(); }, list, right);
  list.querySelector(".on").focus({ focusVisible: false });
}
