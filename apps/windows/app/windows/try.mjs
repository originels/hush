// Installs the app that was just built and uses it as a person would: a vault, a project, files, the window, then a
// second Hush that joins the first one through the real Tor network. Everything is told in try/result.txt, with
// pictures beside it. For the computers of GitHub only: it installs a program and turns the firewall on.
//   node try.mjs <folder with the installer>
import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync, appendFileSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

if (process.env.GITHUB_ACTIONS !== "true") throw new Error("only for GitHub Actions");
const OUT = resolve(process.argv[2]), HERE = dirname(fileURLToPath(import.meta.url)), WORK = join(process.env.RUNNER_TEMP, "hush-try");
mkdirSync(WORK, { recursive: true });
const wait = ms => new Promise(r => setTimeout(r, ms));
const say = t => { console.log(t); appendFileSync(join(OUT, "result.txt"), t + "\n"); };
const powershell = (...args) => execFileSync("powershell", ["-NoProfile", "-ExecutionPolicy", "Bypass", ...args], { encoding: "utf8", timeout: 120000 }).trim();
// only an error that stops it counts: PowerShell also fails when its last command found nothing
const ps = line => powershell("-Command", `$ErrorActionPreference = 'Stop'; ${line}; exit 0`);
const desk = (...a) => powershell("-File", join(HERE, "desk.ps1"), ...a.map(String));
/** These computers may open a terminal by themselves, over everything, to offer Linux. */
const clear = () => ps("Get-Process wsl -ErrorAction SilentlyContinue | Stop-Process -Force; Get-Process WindowsTerminal -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like '*wsl*' } | Stop-Process -Force");
const screen = name => { clear(); return desk("screen", join(OUT, name + ".png")); };

let failed = 0;
/** One thing to try. What fails is told, with a picture, and the rest goes on. */
async function check(name, f) {
  try { const r = await f(); say(`ok      ${name}${r === undefined ? "" : " · " + r}`); return r; } catch (e) {
    failed++;
    say(`FAILED  ${name} · ${String(e?.stderr || e?.message || e).trim().slice(0, 600)}`);
    try { screen("failed-" + failed); } catch { /* no screen */ }
  }
}
const must = (x, why) => { if (!x) throw new Error(why); return x; };
async function until(f, seconds, why) {
  const end = Date.now() + seconds * 1000;
  for (;;) {
    const r = await f();
    if (r) return r;
    if (Date.now() > end) throw new Error("too long: " + (typeof why === "function" ? why() : why));
    await wait(500);
  }
}

/** The page of a running Hush, through the inspector of WebView2. */
class Page {
  static async of(port) {
    const target = await until(async () => {
      try { return (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.type === "page"); } catch { return null; }
    }, 60, () => "the page cannot be inspected; running: " + ps("(Get-CimInstance Win32_Process | Where-Object { $_.Name -in 'Hush.exe','msedgewebview2.exe' } | ForEach-Object { $_.Name + ' ' + [regex]::Match($_.CommandLine, '--remote-debugging-port=[0-9]+').Value }) -join '; '").slice(0, 400));
    const p = new Page();
    p.socket = new WebSocket(target.webSocketDebuggerUrl);
    p.asked = new Map();
    p.n = 0;
    await new Promise((ok, no) => { p.socket.onopen = ok; p.socket.onerror = () => no(new Error("no inspector")); });
    p.said = [];
    p.socket.onmessage = m => {
      const d = JSON.parse(m.data);
      if (d.method === "Log.entryAdded") p.said.push(`${d.params.entry.level}: ${d.params.entry.text}`);
      p.asked.get(d.id)?.(d);
      p.asked.delete(d.id);
    };
    p.socket.onclose = () => { for (const f of p.asked.values()) f({ error: { message: "the page is gone" } }); };
    await p.send("Log.enable");
    await p.ready();
    return p;
  }
  send(method, params = {}) {
    const id = ++this.n;
    return new Promise((ok, no) => {
      const t = setTimeout(() => no(new Error("no answer: " + method)), 150000);
      this.asked.set(id, d => { clearTimeout(t); d.error ? no(new Error(d.error.message)) : ok(d.result); });
      this.socket.send(JSON.stringify({ id, method, params }));
    });
  }
  /** Its scripts have all run. */
  ready() { return until(() => this.run("return document.readyState === 'complete' && typeof tick === 'function' && $('welcome').childElementCount + $('home').childElementCount > 0").catch(() => false), 60, "nothing on the page"); }
  /** Loads the page again, with or without its rules on what it may load, and comes back to the first project. */
  async again(free) {
    await this.send("Page.enable");
    await this.send("Page.setBypassCSP", { enabled: free });
    await this.run("sessionStorage.setItem('back', JSON.stringify({ vault: true }))");
    await this.send("Page.reload");
    await wait(2500);
    await this.ready();
    await this.run("document.querySelector('dialog[open]')?.close(); await project(shelf[0])");
  }
  /** Runs `code` as the body of an async function of the page. */
  async run(code) {
    const r = await this.send("Runtime.evaluate", { expression: `(async () => { try { ${code} } catch (e) { throw new Error(e?.code ? e.code + ": " + e.message : String(e?.message ?? e)); } })()`, awaitPromise: true, returnByValue: true, userGesture: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description?.split("\n")[0] ?? r.exceptionDetails.text);
    return r.result.value;
  }
  async picture(name) {
    const { data } = await this.send("Page.captureScreenshot", { format: "png" });
    writeFileSync(join(OUT, name + ".png"), Buffer.from(data, "base64"));
  }
}
/** Before a Hush starts: how WebView2 is told to let its page be inspected, and where to keep its files. By its policies,
 *  as it ignores the variables of the environment when the app runs as an administrator, which is so on these computers. */
function inspected(port, folder) {
  // the first three are what Tauri gives by itself
  const policy = "HKLM:\\Software\\Policies\\Microsoft\\Edge\\WebView2";
  const set = (name, value) => `New-Item -Force '${policy}\\${name}' | Out-Null; Set-ItemProperty '${policy}\\${name}' 'Hush.exe' '${value}'`;
  ps(`${set("AdditionalBrowserArguments", `--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection --remote-debugging-port=${port} --remote-allow-origins=*`)}; ${set("UserDataFolder", folder)}`);
}

/** The menu of Windows, or whatever else took the keyboard, is closed, and Hush comes to the front. */
async function front(pid, ...place) {
  clear();
  if (/^(Search|Start)/.test(desk("front"))) { desk("keys", "{ESC}"); await wait(800); }
  desk("place", pid, ...place.length ? place : [0, 0, 1024, 720]);
  await wait(800);
}

// ── The installer ──
// the first questions of a new Windows 11 cover the whole screen
ps("Get-Process WWAHost, UserOOBEBroker -ErrorAction SilentlyContinue | Stop-Process -Force");
say(ps("(Get-CimInstance Win32_OperatingSystem | ForEach-Object { $_.Caption + ' ' + $_.Version + ' ' + $_.OSArchitecture })"));
const setup = join(OUT, must(readdirSync(OUT).find(f => f.endsWith("-setup.exe")), "no installer"));
const home = join(process.env.LOCALAPPDATA, "Hush"), exe = join(home, "Hush.exe");
await check("the installer asks for no administrator rights", () => {
  const all = readFileSync(setup).toString("latin1"), level = all.match(/requestedExecutionLevel level="(\w+)"/)?.[1];
  must(level === "asInvoker", "it asks for: " + level);
});
await check("Windows Defender finds nothing in it", () => {
  const on = ps("$s = Get-MpComputerStatus; \"real time: $($s.RealTimeProtectionEnabled), signatures: $($s.AntivirusSignatureVersion)\"");
  try { execFileSync(join(process.env.ProgramFiles, "Windows Defender", "MpCmdRun.exe"), ["-Scan", "-ScanType", "3", "-File", setup, "-DisableRemediation"], { encoding: "utf8", timeout: 300000 }); } catch (e) { throw new Error(`${on} · ${e.stdout || e.message}`); }
  return on;
});
await check("the firewall is on, as on a new PC", () => ps("Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True -DefaultOutboundAction Allow -NotifyOnListen True; (Get-NetFirewallProfile | ForEach-Object { \"$($_.Name) $($_.Enabled)\" }) -join ', '"));
await check("it installs for this user", async () => {
  execFileSync(setup, ["/S"], { timeout: 300000 });
  await until(() => existsSync(exe), 60, "no Hush.exe in " + home);
  return `${Math.round(statSync(exe).size / 1048576)} MB`;
});
await check(".hush files belong to it", () => must(ps("$k = (Get-ItemProperty 'HKCU:\\Software\\Classes\\.hush').'(default)'; (Get-ItemProperty \"HKCU:\\Software\\Classes\\$k\\shell\\open\\command\").'(default)'"), "nothing opens them"));

// ── One person ──
const vault = join(WORK, "Projets.hush"), q = JSON.stringify;
let a = null, app = null;
await check("the app opens", async () => {
  inspected(9222, join(WORK, "web"));
  app = spawn(exe, [], { stdio: "ignore" });
  a = await Page.of(9222);
  await wait(2000);
  await front(app.pid);
  return "screen " + screen("1-welcome");
});
if (!a) { say("the app did not open: nothing else can be tried"); process.exit(1); }
await check("the window has the frame of Windows", () => a.run("return JSON.stringify(await invoke('frame')) + ' · ' + devicePixelRatio + ' · ' + navigator.userAgent.match(/Edg.[\\d.]+/)?.[0]"));
await check("an account and a sealed vault", () => a.run(`
  account = await invoke("create_account", { name: "renard" });
  const v = await invoke("create", { path: ${q(vault)}, name: "Projets", password: "essai-hush", paranoid: false });
  remember(${q(vault)}); entered(v);
  const inv = await invoke("create_project", { title: "originels" });
  home(await invoke("projects"));
  await project({ uuid: inv, title: "originels" });`));

const pdf = (() => {
  const page = "BT /F1 40 Tf 40 100 Td (Hush) Tj ET", o = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>", "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>", `<</Length ${page.length}>>stream\n${page}\nendstream`, "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>"];
  let s = "%PDF-1.4\n", t = "0000000000 65535 f \n";
  o.forEach((x, n) => { t += String(s.length).padStart(10, "0") + " 00000 n \n"; s += `${n + 1} 0 obj${x}endobj\n`; });
  return s + `xref\n0 6\n${t}trailer<</Size 6/Root 1 0 R>>\nstartxref\n${s.length}\n%%EOF\n`;
})();
writeFileSync(join(WORK, "page.pdf"), pdf);
writeFileSync(join(WORK, "guide.md"), "# Guide\n\nUn *texte* **mis en forme**.\n");
await check("cards, links and files", () => a.run(`
  const [x, y] = await change([{ op: "add", kind: "entity", x: 0, y: 0, patch: { title: "originels", entity_type: "GitHub" } }, { op: "add", kind: "link", x: 380, y: 0, patch: { title: "Hush", url: "https://github.com/originels/hush" } }]);
  await change([{ op: "link", from: x, to: y }]);
  await change([{ op: "add_file", path: ${q(join(WORK, "page.pdf"))}, x: 0, y: 260 }, { op: "add_file", path: ${q(join(WORK, "guide.md"))}, x: 380, y: 260 }]);
  fit();
  if (items.length !== 4) throw new Error(items.length + " cards instead of 4");
  return items.length + " cards";`));
let secret = "essai-hush", cards = 4;
await check("the password of the vault changes", async () => {
  const next = "sept girafes traversent lentement un pont rouge";
  await a.run(`await invoke("change_password", { password: ${q(next)} })`);
  secret = next;
});
await wait(1500);
await check("the project on the screen", () => screen("2-graph"));
await check("a PDF is shown", async () => {
  await a.run("if (!navigator.pdfViewerEnabled) throw new Error('no PDF viewer')");
  const look = async (name, more = "") => {
    a.said = [];
    await a.run(`look_(items.find(i => i.file?.name === 'page.pdf')); await new Promise(r => setTimeout(r, 1000)); ${more}`);
    let white = 0;
    for (let i = 0; i < 4 && white < 5; i++) { await wait(2500); screen(name); white = Number(desk("white", join(OUT, name + ".png"))); }
    const seen = (await (await fetch("http://127.0.0.1:9222/json")).json()).map(t => `${t.type} ${t.url.slice(0, 60)}`).join(", ");
    await a.run("document.querySelector('dialog[open]')?.close()");
    say(`        ${name}: ${white} % white · ${seen} · ${a.said.join(" / ").slice(0, 900) || "nothing in the console"}`);
    return white >= 5;
  };
  if (await look("3-pdf")) return;
  // why not: each of these takes one thing away
  await look("3-pdf-plain", "const f = document.querySelector('dialog iframe'); f.src = f.src.split('#')[0];");
  await a.again(true);
  const free = await look("3-pdf-free");
  await a.again(false);
  throw new Error("the page of the PDF does not show; without the rules of the page: " + (free ? "it does" : "neither"));
});
await check("a file is exported with the dialog of Windows", async () => {
  const to = join(WORK, "exported.pdf");
  await front(app.pid);
  const done = a.run("return await invoke('export', { inv: current, item: items.find(i => i.file?.name === 'page.pdf').uuid })");
  let answered = false;
  done.catch(() => {}).finally(() => { answered = true; });
  await wait(4000);
  screen("4-export");
  try {
    // another name, without its ending: Hush gives it back
    desk("paste", to.replace(/\.pdf$/, ""));
    await wait(500);
    desk("keys", "{ENTER}");
    must(await Promise.race([done, wait(20000).then(() => { throw new Error("the dialog did not answer, in front: " + desk("front")); })]), "nothing was exported");
  } catch (e) {
    screen("4-export-stuck");
    // left open, it would keep the window from everything that follows
    for (let i = 0; i < 3 && !answered; i++) { desk("keys", "{ESC}"); await wait(700); }
    throw e;
  }
  must(readFileSync(to).equals(Buffer.from(pdf)), "the file is not the same");
});
/** The middle of a button of the frame, in pixels of the screen. */
const spot = async name => {
  const [x, y] = desk("origin", app.pid).split(" ").map(Number), [dx, dy] = JSON.parse(await a.run(`const r = document.querySelector('#frame .${name}').getBoundingClientRect(), k = devicePixelRatio; return JSON.stringify([(r.left + r.width / 2) * k, (r.top + r.height / 2) * k])`));
  return [Math.round(x + dx), Math.round(y + dy)];
};
await check("the maximize button, and its menu of layouts", async () => {
  // the window may be larger than this screen
  await front(app.pid, 40, 30, 900, 640);
  const at = await spot("maximize");
  desk("move", ...at);
  await wait(2500);
  screen("5-layouts");
  desk("click", ...at);
  await until(() => a.run("return (await invoke('frame')).maximized"), 8, "a click did not enlarge the window");
  await wait(800);
  screen("6-maximized");
  desk("click", ...await spot("maximize"));
  await until(() => a.run("return !(await invoke('frame')).maximized"), 8, "a second click did not bring it back");
});

// ── Two people, through Tor ──
await check("Tor connects", async () => {
  const from = Date.now();
  await until(async () => { const s = JSON.parse(await a.run("return JSON.stringify((await invoke('sync_info', { inv: null })).tor)")); if (s.state === "failed") throw new Error(s.message); return s.state === "online"; }, 240, "not online");
  return Math.round((Date.now() - from) / 1000) + " s more";
});
await check("the firewall did not step in", () => {
  const rules = ps(`@(Get-NetFirewallApplicationFilter | Where-Object { $_.Program -like '*Hush.exe' }).Count`), open = ps(`@(Get-NetTCPConnection -State Listen -OwningProcess ${app.pid} -ErrorAction SilentlyContinue | Where-Object { $_.LocalAddress -notin '127.0.0.1','::1' }).Count`);
  must(rules === "0" && open === "0", `${rules} rules about Hush, ${open} open ports`);
  return "no rule about Hush, no port open to others";
});
let b = null, other = null;
let code = null;
await check("an invitation", async () => { code = await a.run("openPanel('tor'); return (await invoke('create_link', { inv: current, options: { name: 'Essai', role: 'writer', password: 'essai-lien', max_uses: 1, days: 1, waiting_room: false } })).code"); });
await check("a second Hush opens", async () => {
  inspected(9223, join(WORK, "other-web"));
  other = spawn(exe, [], { env: { ...process.env, HUSH_HOME: join(WORK, "other") }, stdio: "ignore" });
  b = await Page.of(9223);
  await b.run(`account = await invoke("create_account", { name: "martre" });
    entered(await invoke("create", { path: ${q(join(WORK, "Autre.hush"))}, name: "Autre", password: "essai-hush", paranoid: false }));`);
});
if (b && code) {
  let joined = false;
  await check("it joins the project through Tor", async () => {
    await until(async () => (await b.run("return (await invoke('sync_info', { inv: null })).tor.state")) === "online", 240, "not online");
    // a new address takes a moment to be known by the network
    const end = Date.now() + 300000, from = Date.now();
    for (;;) {
      try { await b.run(`await invoke("join", { code: ${q(code)}, password: "essai-lien" })`); break; } catch (e) { if (Date.now() > end) throw e; await wait(5000); }
    }
    await b.run("home(await invoke('projects')); await project(shelf.find(p => p.title === 'originels'));");
    const n = await b.run("return items.length");
    must(n === 4, n + " cards instead of 4");
    joined = true;
    return Math.round((Date.now() - from) / 1000) + " s";
  });
  if (joined) await check("what one adds reaches the other", async () => {
    await b.run("await change([{ op: 'add', kind: 'text', x: 0, y: -260, patch: { title: 'De martre' } }]); await invoke('sync', { inv: current });");
    await until(() => a.run("return items.some(i => i.title === 'De martre')"), 60, "it did not arrive");
    cards = 5;
  });
  await check("the members on the screen", async () => { await a.run("openPanel('members')"); await wait(1500); await a.picture("7-members"); await a.run("openPanel('tor')"); await wait(1500); await a.picture("8-tor"); await b.picture("9-other"); });
}

// ── An update, from this computer in the place of GitHub ──
const first = readFileSync(exe);
await check("a new version arrives by itself", async () => {
  createServer((q, r) => { try { r.end(readFileSync(join(OUT, "update", basename(q.url)))); } catch { r.writeHead(404).end(); } }).listen(8799, "127.0.0.1").unref();
  await a.run("await updating.look()");
  const phase = await a.run("return updating.phase + ' ' + updating.why");
  must(phase === "ready ", phase);
  await wait(500);
  await a.picture("9-update");
  must(readFileSync(exe).equals(first), "installed while Hush is open");
});

// ── Leaving, and coming back by a double-click ──
await check("both close by their own button", async () => {
  await b?.run("own.close()").catch(() => {});
  await a.run("own.close()").catch(() => {});
  await until(() => app.exitCode !== null && (!other || other.exitCode !== null), 20, "still running");
  await wait(4000); // the browser behind them leaves a little later
  return `codes ${app.exitCode}, ${other?.exitCode}`;
});
await check("the new version took the place of the first", async () => {
  let seen = false;
  const changed = () => { try { return !readFileSync(exe).equals(first); } catch { return false; } };
  try { await until(() => { seen ||= ps("@(Get-Process Hush-Windows* -ErrorAction SilentlyContinue).Count") !== "0"; return changed(); }, 60, "still the first one"); } catch (e) {
    // why not: what runs, what was kept, and whether the same installer does it when asked by hand
    const kept = join(process.env.LOCALAPPDATA, "io.github.originels.hush", "update", "9.0.0", "Hush-Windows.exe");
    const runs = ps("(Get-Process Hush*, msedgewebview2 -ErrorAction SilentlyContinue | ForEach-Object { $_.Name + ' ' + $_.Id }) -join ', '");
    let hand = "not kept";
    if (existsSync(kept)) try { execFileSync(kept, ["/S", "/UPDATE"], { timeout: 120000 }); hand = changed() ? "it works" : "nothing changes"; } catch (x) { hand = String(x.message).slice(0, 200); }
    throw new Error(`${e.message} · running: ${runs || "nothing"} · the installer was ${seen ? "" : "not "}seen · by hand: ${hand}`);
  }
  await wait(3000);
  must(ps("@(Get-Process Hush -ErrorAction SilentlyContinue).Count") === "0", "Hush started again, though nobody asked");
});
await check("a double-click on the vault opens it", async () => {
  inspected(9224, join(WORK, "web-again"));
  ps(`Invoke-Item '${vault}'`);
  const p = await Page.of(9224);
  await until(() => p.run("return !!$('password')"), 60, "it does not ask for the password");
  await p.run("$('password').value = " + q(secret) + "; $('password').form.requestSubmit();");
  await until(() => p.run("return shelf.length === 1"), 30, "the password did not open it");
  await p.run("await project(shelf[0])");
  const n = await p.run("return items.length");
  must(n === cards, `${n} cards instead of ${cards}`);
  await wait(1000);
  screen("10-again");
  await p.run("own.close()").catch(() => {});
  await wait(3000);
});
await check("it uninstalls, and leaves the vault", async () => {
  ps("Get-Process Hush -ErrorAction SilentlyContinue | Stop-Process -Force");
  execFileSync(join(home, "uninstall.exe"), ["/S"], { timeout: 120000 });
  await until(() => !existsSync(exe), 60, "Hush.exe is still there");
  must(existsSync(vault), "the vault is gone");
});
say(failed ? `${failed} failed` : "all good");
process.exit(failed ? 1 : 0);
