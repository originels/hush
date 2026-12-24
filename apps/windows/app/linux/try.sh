#!/usr/bin/env bash
# Installs the .deb that was just built, opens a trial vault with it as a double-click would, types its password
# and takes pictures. For the computers of GitHub only: it installs a package on the system.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == "true" ]] || { echo "only for GitHub Actions" >&2; exit 1; }
cd "$(dirname "$0")/../.."
OUT="$PWD/target/try"
mkdir -p "$OUT"
export TMPDIR="$(mktemp -d)" HUSH_HOME="$(mktemp -d)"

sudo apt-get install -y xcompmgr x11-xserver-utils ./target/release/bundle/deb/*.deb
desktop-file-validate /usr/share/applications/Hush.desktop

# the vault of the tests, on public things only (password: essai-hush)
cargo run --locked -p hush-view --example serve &
SERVE=$!
for _ in $(seq 120); do VAULT="$(find "$TMPDIR" -name Essai.hush | head -1)"; [[ -n "$VAULT" ]] && curl -fs localhost:8792 >/dev/null && break; sleep 1; done
cp "$VAULT" "$HOME/Essai.hush"
kill "$SERVE"
gio info -a standard::content-type "$HOME/Essai.hush" | grep "application/x-hush"
[[ "$(xdg-mime query default application/x-hush)" == "Hush.desktop" ]]

export DISPLAY=:9 LANG=en_US.UTF-8
Xvfb :9 -screen 0 1280x860x24 & sleep 2
openbox & sleep 1
Hush "$HOME/Essai.hush" &
APP=$!
WINDOW="$(timeout 60 xdotool search --sync --onlyvisible --name '^Hush$' | head -1)"
sleep 6
import -window root "$OUT/0-account.png"
xdotool windowfocus "$WINDOW" type --delay 60 renard
xdotool key Return
sleep 3
import -window root "$OUT/1-password.png"
xdotool type --delay 60 essai-hush
xdotool key Return
sleep 5
import -window root "$OUT/2-projects.png"
xdotool mousemove 180 200 click 1
sleep 4
import -window root "$OUT/3-graph.png"
# until here nothing on this screen can show a see-through window: the corners were square. With this, they get round
xsetroot -solid "#7a4a2a"
xcompmgr & sleep 3
import -window root "$OUT/4-round.png"
kill -0 "$APP" # still running
kill "$APP"
