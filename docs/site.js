// The Hush site: the .hush drawing builds as you scroll, the commands type themselves,
// and the version comes from GitHub. Without this script everything simply shows, finished.
const calm = matchMedia("(prefers-reduced-motion: reduce)");
const wide = matchMedia("(min-width: 900px)");

// Inside a .hush file: how far down its section we are picks the step.
const tour = document.getElementById("inside");
const parts = [...tour.querySelectorAll("[data-k]")];
const steps = [...tour.querySelectorAll(".steps li")];
let waiting = false;

function follow() {
  waiting = false;
  const moving = !calm.matches && wide.matches;
  tour.classList.toggle("scrolls", moving);
  let step = 4;
  if (moving) {
    const box = tour.getBoundingClientRect();
    const run = box.height - innerHeight;
    step = Math.max(0, Math.min(4, Math.floor((run > 0 ? -box.top / run : 1) * 5.4)));
  }
  parts.forEach(part => { part.dataset.on = Number(part.dataset.k) <= step ? "on" : "off"; });
  steps.forEach((item, i) => { item.dataset.state = i === step ? "now" : i < step ? "done" : "next"; });
}
const ask = () => { if (!waiting) { waiting = true; requestAnimationFrame(follow); } };
addEventListener("scroll", ask, { passive: true });
addEventListener("resize", ask);
calm.addEventListener("change", ask);
follow();

// The commands type themselves once the terminal is in sight.
const term = document.getElementById("term");
new IntersectionObserver(([seen], watch) => {
  if (!seen.isIntersecting) return;
  watch.disconnect();
  if (!calm.matches) term.classList.add("run");
}, { threshold: 0.4 }).observe(term);

// The language menu closes when you click elsewhere.
document.addEventListener("pointerdown", event => {
  const menu = document.querySelector(".lang");
  if (menu && !menu.contains(event.target)) menu.open = false;
});

// The latest version, read from GitHub. If GitHub doesn't answer, the line stays hidden.
(async () => {
  const KEY = "hush-version";
  let version = null;
  try { version = JSON.parse(sessionStorage.getItem(KEY)); } catch {}
  if (!version || Date.now() - version.at > 600000) {
    const answer = await fetch("https://api.github.com/repos/originels/hush/releases/latest");
    if (!answer.ok) return;
    version = { at: Date.now(), tag: (await answer.json()).tag_name || "" };
    try { sessionStorage.setItem(KEY, JSON.stringify(version)); } catch {}
  }
  const line = document.getElementById("version");
  if (version.tag) { line.textContent = version.tag; line.hidden = false; }
})().catch(() => {});
