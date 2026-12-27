#!/usr/bin/env bash
# Prove dell'interfaccia su Linux, una alla volta, su schermo virtuale con un gestore di finestre e un bus di sessione suoi.
# Uso, dalla cartella app/:  ./tool/prova_linux.sh integration_test/linux_test.dart [altre prove...]
# Servono xvfb, openbox, dbus-x11, xclip e python3-gi.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" != --dentro ]; then
  exec xvfb-run -a -s '-screen 0 1600x1000x24' dbus-run-session -- "$0" --dentro "$@"
fi
shift
openbox &
FINESTRE=$!
trap 'kill $FINESTRE 2>/dev/null || true' EXIT
non_riuscite=()
for prova in "$@"; do
  # Senza ${OSF_DEFINE:-} fra virgolette: puo' contenere piu' opzioni.
  flutter test "$prova" -d linux ${OSF_DEFINE:-} || non_riuscite+=("$prova")
done
if [ ${#non_riuscite[@]} -gt 0 ]; then
  echo "NON RIUSCITE: ${non_riuscite[*]}"
  exit 1
fi
