#!/usr/bin/env bash
# Prova con un portachiavi GNOME vero, su un bus e in una cartella suoi: non tocca quello dell'utente.
# Uso, dalla cartella app/:  ./tool/prova_portachiavi.sh      Servono gnome-keyring e dbus.
set -euo pipefail
cd "$(dirname "$0")/../rust"
if [ "${1:-}" != --dentro ]; then
  dati=$(mktemp -d)
  trap 'rm -rf "$dati"' EXIT
  XDG_DATA_HOME="$dati" XDG_RUNTIME_DIR="$dati" dbus-run-session -- "../tool/$(basename "$0")" --dentro
  exit
fi
printf 'portachiavi-di-prova' | gnome-keyring-daemon --unlock --components=secrets >/dev/null
cargo test --locked custode -- --ignored
