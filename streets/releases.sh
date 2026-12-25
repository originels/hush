#!/bin/bash
# Makes the releases that are not there yet: releases.sh <release>… Never as the latest one, which is a version of Hush.
set -euo pipefail
there=$(gh release list --limit 1000 --json tagName --jq '.[].tagName')
for r in "$@"; do
  grep -qx "$r" <<< "$there" && continue
  case $r in
    map-streets-*) what="The streets of the map" ;;
    map-buildings-*) what="The buildings of the map" ;;
    map-addresses-*) what="The addresses of the map" ;;
    map-lists) what="The lists of the map" ;;
    *) exit 1 ;;
  esac
  case $r in
    map-addresses-*) who="Who made them, and their licences: https://github.com/$GH_REPO/blob/main/streets/ADDRESSES.md" ;;
    *) who="© OpenStreetMap contributors, Open Database License: https://www.openstreetmap.org/copyright" ;;
  esac
  day=${r##*-}; [[ $day =~ ^[0-9]{8}$ ]] && what="$what, ${day:0:4}-${day:4:2}-${day:6:2}"
  gh release create "$r" --title "$what" --latest=false \
    --notes "This is not a version of Hush: it is what Hush reads to draw its map. There is nothing to download here. $who"
done
