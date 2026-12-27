#!/usr/bin/env bash
# Prova del pacchetto .rpm in un container Fedora pulito: installa, avvia, reinstalla e rimuove davvero.
# Uso, da root:  prova_rpm.sh pacchetto.rpm cartella-delle-schermate
# Solo in CI o in un container: aggiunge pacchetti e un utente al sistema.
set -euo pipefail
[ -n "${CI:-}" ] || { echo "Questa prova modifica il sistema: si esegue solo in CI." >&2; exit 1; }
RPM=$(realpath "$1")
mkdir -p "$2"
SCHERMATE=$(realpath "$2")
APP=/usr/lib/opensessionforge
ID=dev.opensessionforge.osf_app

verifica() {
  local testo=$1
  shift
  "$@" || { echo "NON RIUSCITA: $testo"; exit 1; }
  echo "ok  $testo"
}

dnf install -y -q "$RPM"
verifica 'installato' rpm -q opensessionforge
verifica 'file intatti' rpm -V opensessionforge
# Solo adesso cio' che serve alla prova, cosi' una dipendenza dimenticata si nota.
# I plugin trovano quella di Flutter perche' l'app l'ha gia' caricata: da soli va indicata.
if LD_LIBRARY_PATH=$APP/lib ldd "$APP/opensessionforge" "$APP/osf-mcp" "$APP"/lib/*.so | grep 'not found'; then
  echo 'NON RIUSCITA: librerie mancanti'
  exit 1
fi
echo 'ok  nessuna libreria mancante'

dnf install -y -q xorg-x11-server-Xvfb openbox dbus-daemon xdotool xprop ImageMagick desktop-file-utils \
  mesa-dri-drivers mesa-libEGL mesa-libGL util-linux procps-ng
verifica 'voce di menu valida' desktop-file-validate "/usr/share/applications/$ID.desktop"

useradd -m lab-user
DATI=/home/lab-user/.config/opensessionforge
runuser -u lab-user -- mkdir -p "$DATI"
runuser -u lab-user -- sh -c "echo 'dati finti' > $DATI/segnaposto.txt"
chown lab-user "$SCHERMATE"

cat >/tmp/avvio.sh <<'AVVIO'
#!/usr/bin/env bash
set -euo pipefail
export HOME=/home/lab-user DISPLAY=:77 GDK_BACKEND=x11
cd "$HOME"
Xvfb :77 -screen 0 1600x1000x24 >/dev/null 2>&1 &
sleep 2
openbox >/dev/null 2>&1 &
opensessionforge >"$1/app.log" 2>&1 &
APP=$!
finestra=
for _ in $(seq 60); do
  finestra=$(xdotool search --onlyvisible --name '^OpenSessionForge$' | head -1 || true)
  [ -n "$finestra" ] && break
  kill -0 $APP || { echo 'NON RIUSCITA: chiusa da sola'; cat "$1/app.log"; exit 1; }
  sleep 0.5
done
[ -n "$finestra" ] || { echo 'NON RIUSCITA: la finestra non compare'; cat "$1/app.log"; exit 1; }
echo 'ok  la finestra compare con il suo titolo'
xprop -id "$finestra" WM_CLASS | grep -q dev.opensessionforge.osf_app || { echo 'NON RIUSCITA: classe della finestra'; exit 1; }
echo 'ok  la finestra corrisponde alla voce di menu'
sleep 5
import -window root "$1/avvio.png"
# Una finestra vuota ha pochissimi colori.
colori=$(identify -format %k "$1/avvio.png")
[ "$colori" -gt 100 ] || { echo "NON RIUSCITA: finestra vuota ($colori colori)"; cat "$1/app.log"; exit 1; }
echo "ok  l'interfaccia si disegna"
kill -0 $APP || { echo 'NON RIUSCITA: chiusa da sola'; cat "$1/app.log"; exit 1; }
xdotool windowclose "$finestra" || true
AVVIO
chmod 755 /tmp/avvio.sh
runuser -u lab-user -- dbus-run-session -- /tmp/avvio.sh "$SCHERMATE"

dnf reinstall -y -q "$RPM"
verifica 'reinstallato' rpm -V opensessionforge
dnf remove -y -q opensessionforge
verifica 'cartella dell'\''app rimossa' test ! -e "$APP"
verifica 'comando rimosso' test ! -e /usr/bin/opensessionforge
verifica 'voce di menu rimossa' test ! -e "/usr/share/applications/$ID.desktop"
verifica 'dati dell'\''utente rimasti' grep -q 'dati finti' "$DATI/segnaposto.txt"
