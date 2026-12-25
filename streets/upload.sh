#!/bin/bash
# Sends files to a release, and waits when GitHub asks to: upload.sh <release> <file>…
set -u
release=$1; shift
for wait in 0 30 120 600 1200 1800 1800; do
  sleep "$wait"
  gh release upload "$release" "$@" --clobber && exit 0
done
exit 1
