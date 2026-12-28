#!/usr/bin/env bash
# Prova del pacchetto .rpm in un container Fedora pulito: installa, avvia, reinstalla, aggiorna e rimuove davvero.
# Uso, da root:  prova_rpm.sh pacchetto.rpm cartella-delle-schermate cartella-di-prova   (l'ultima da rilascio.sh)
# Solo in CI o in un container: aggiunge pacchetti e un utente al sistema.
set -euo pipefail
[ -n "${CI:-}" ] || { echo "Questa prova modifica il sistema: si esegue solo in CI." >&2; exit 1; }
RPM=$(realpath "$1")
mkdir -p "$2"
SCHERMATE=$(realpath "$2")
PROVA=$(realpath "$3")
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
if LD_LIBRARY_PATH=$APP/lib ldd "$APP/opensessionforge" "$APP"/osf-* "$APP"/lib/*.so | grep 'not found'; then
  echo 'NON RIUSCITA: librerie mancanti'
  exit 1
fi
echo 'ok  nessuna libreria mancante'

dnf install -y -q xorg-x11-server-Xvfb openbox dbus-daemon xdotool xprop ImageMagick desktop-file-utils \
  mesa-dri-drivers mesa-libEGL mesa-libGL weston util-linux procps-ng polkit
verifica 'voce di menu valida' desktop-file-validate "/usr/share/applications/$ID.desktop"

useradd -m lab-user
DATI=/home/lab-user/.config/opensessionforge
runuser -u lab-user -- mkdir -p "$DATI"
runuser -u lab-user -- sh -c "echo 'dati finti' > $DATI/segnaposto.txt"
chown lab-user "$SCHERMATE"

VERSIONE=$(rpm -q --qf '%{VERSION}' opensessionforge)
export VERSIONE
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
  finestra=$(xdotool search --onlyvisible --name "^OpenSessionForge ${VERSIONE//./\\.}\$" | head -1 || true)
  [ -n "$finestra" ] && break
  kill -0 $APP || { echo 'NON RIUSCITA: chiusa da sola'; cat "$1/app.log"; exit 1; }
  sleep 0.5
done
[ -n "$finestra" ] || { echo 'NON RIUSCITA: la finestra non compare'; cat "$1/app.log"; exit 1; }
echo 'ok  la finestra compare con nome e versione nel titolo'
xprop -id "$finestra" WM_CLASS | grep -q dev.opensessionforge.osf_app || { echo 'NON RIUSCITA: classe della finestra'; exit 1; }
echo 'ok  la finestra corrisponde alla voce di menu'
sleep 5
import -window root "$1/avvio.png"
# Una finestra vuota ha pochissimi colori.
colori=$(identify -format %k "$1/avvio.png")
[ "$colori" -gt 100 ] || { echo "NON RIUSCITA: finestra vuota ($colori colori)"; cat "$1/app.log"; exit 1; }
echo "ok  l'interfaccia si disegna"
kill -0 $APP || { echo 'NON RIUSCITA: chiusa da sola'; cat "$1/app.log"; exit 1; }
kill $APP
wait $APP 2>/dev/null || true

# La stessa app come finestra Wayland, che GTK sceglie da se' nei desktop di oggi.
export XDG_RUNTIME_DIR=/tmp/wayland-prova
mkdir -p -m 700 "$XDG_RUNTIME_DIR"
weston --backend=headless --renderer=gl --socket=wayland-prova --width=1600 --height=1000 >"$1/weston.log" 2>&1 &
for _ in $(seq 20); do [ -S "$XDG_RUNTIME_DIR/wayland-prova" ] && break; sleep 0.5; done
env -u DISPLAY GDK_BACKEND=wayland WAYLAND_DISPLAY=wayland-prova WAYLAND_DEBUG=client \
  opensessionforge >"$1/app-wayland.log" 2>&1 &
APP=$!
sleep 12
kill -0 $APP || { echo 'NON RIUSCITA: su Wayland si chiude da sola'; tail -40 "$1/app-wayland.log" "$1/weston.log"; exit 1; }
grep -q 'set_app_id("dev.opensessionforge.osf_app")' "$1/app-wayland.log" ||
  { echo 'NON RIUSCITA: su Wayland la finestra non corrisponde alla voce di menu'; tail -40 "$1/app-wayland.log"; exit 1; }
# I fotogrammi dell'interfaccia arrivano al compositore.
[ "$(grep -c 'wl_surface.*commit()' "$1/app-wayland.log")" -gt 3 ] ||
  { echo 'NON RIUSCITA: su Wayland non si disegna'; tail -40 "$1/app-wayland.log"; exit 1; }
echo 'ok  si avvia e si disegna su Wayland'
kill $APP
AVVIO
chmod 755 /tmp/avvio.sh
runuser -u lab-user -- dbus-run-session -- /tmp/avvio.sh "$SCHERMATE"

dnf reinstall -y -q "$RPM"
verifica 'reinstallato' rpm -V opensessionforge

# Aggiornamento come lo chiede l'app: un utente normale, pkexec e la richiesta di OpenSessionForge. Al posto
# della password una regola che autorizza solo quella azione: se pkexec ne usasse un'altra, fallirebbe.
ha_versione() { [ "$(rpm -q --qf '%{VERSION}' opensessionforge)" = "$1" ]; }
fallisce_con() { # testo comando...
  local testo=$1 uscita
  shift
  if uscita=$("$@" 2>&1); then return 1; fi
  grep -q "$testo" <<<"$uscita" || { echo "$uscita"; return 1; }
}
chiedi() { runuser -u lab-user -- pkexec --disable-internal-agent "$APP/osf-installa-rpm" "$1/versioni.json" "$1/pacchetto.rpm"; }
SCARICATI=/home/lab-user/scaricati
runuser -u lab-user -- mkdir -p "$SCARICATI"
runuser -u lab-user -- cp "$PROVA/versioni.json" "$SCARICATI/"
runuser -u lab-user -- cp "$PROVA/opensessionforge-9.9.9-1.x86_64.rpm" "$SCARICATI/pacchetto.rpm"
mkdir -p /run/dbus
[ -S /run/dbus/system_bus_socket ] || dbus-daemon --system --fork
/usr/lib/polkit-1/polkitd --no-debug >/tmp/polkitd.log 2>&1 &
sleep 2
verifica 'richiesta di password registrata' pkaction --action-id dev.opensessionforge.aggiorna
verifica 'senza autorizzazione non si installa' fallisce_con 'authentication agent\|Not authorized' chiedi "$SCARICATI"
cat >/etc/polkit-1/rules.d/00-prova.rules <<'REGOLA'
polkit.addRule(function(action, subject) {
  if (action.id == "dev.opensessionforge.aggiorna" && subject.user == "lab-user") return polkit.Result.YES;
});
REGOLA
sleep 2
verifica 'rifiutata la firma di prova' fallisce_con 'firma valida' chiedi "$SCARICATI"
verifica 'versione invariata' ha_versione "$VERSIONE"
# Da qui l'installatore che accetta la chiave di prova.
install -m 755 "$PROVA/osf-installa-rpm" "$APP/"
echo 'x' >>"$SCARICATI/pacchetto.rpm"
verifica 'rifiutato un pacchetto alterato' fallisce_con 'non corrisponde' chiedi "$SCARICATI"
runuser -u lab-user -- cp "$PROVA/opensessionforge-9.9.9-1.x86_64.rpm" "$SCARICATI/pacchetto.rpm"
verifica 'aggiornamento installato' chiedi "$SCARICATI"
verifica 'versione nuova' ha_versione 9.9.9
verifica 'file della versione nuova intatti' rpm -V opensessionforge
verifica 'nessun residuo' sh -c '! ls -d /run/opensessionforge-*'
install -m 755 "$PROVA/osf-installa-rpm" "$APP/"
verifica 'la stessa versione non si reinstalla' fallisce_con 'non è più recente' chiedi "$SCARICATI"
dnf remove -y -q opensessionforge
verifica 'cartella dell'\''app rimossa' test ! -e "$APP"
verifica 'comando rimosso' test ! -e /usr/bin/opensessionforge
verifica 'voce di menu rimossa' test ! -e "/usr/share/applications/$ID.desktop"
verifica 'dati dell'\''utente rimasti' grep -q 'dati finti' "$DATI/segnaposto.txt"
