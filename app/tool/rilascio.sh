#!/usr/bin/env bash
# Pacchetto di rilascio Linux: build release e .rpm per Fedora x86_64 in app/dist, con impronta SHA256.
# Uso, dalla cartella app/:  ./tool/rilascio.sh [rilascio] [cartella-di-prova]
#   rilascio           numero del pacchetto a parita' di versione, 1 se manca
#   cartella-di-prova  se c'e', ci mette anche cio' che serve a prova_rpm.sh per provare l'aggiornamento:
#                      la stessa app come 9.9.9, con un catalogo firmato da una chiave di prova
# Servono i pacchetti di Flutter per Linux, rpm e rsvg-convert. La glibc del sistema che compila e' la minima
# richiesta dal pacchetto: su Ubuntu 24.04 e' la 2.39.
set -euo pipefail
cd "$(dirname "$0")/.."
RILASCIO=${1:-1}
VERSIONE=$(sed -nE 's/^version: *([0-9.]+).*/\1/p' pubspec.yaml)
ID=dev.opensessionforge.osf_app

flutter build linux --release
# Il programma con cui i client MCP parlano all'app: lo cerca accanto a se'.
cargo build --release --locked --manifest-path ../mcp/Cargo.toml --bin osf-mcp
# Installa le versioni nuove e riapre l'app (crate aggiornamento/).
cargo build --release --locked --manifest-path ../aggiornamento/Cargo.toml --bin osf-installa-rpm --bin osf-aggiorna

LAVORO=$(mktemp -d)
trap 'rm -rf "$LAVORO"' EXIT
RADICE=$LAVORO/radice
APP=$RADICE/usr/lib/opensessionforge
LICENZE=$RADICE/usr/share/licenses/opensessionforge
ICONE=$RADICE/usr/share/icons/hicolor
mkdir -p "$APP" "$LICENZE" "$RADICE/usr/bin"
cp -a build/linux/x64/release/bundle/. "$APP/"
mv "$APP/osf_app" "$APP/opensessionforge"
install -m 755 ../mcp/target/release/osf-mcp ../aggiornamento/target/release/osf-{installa-rpm,aggiorna} "$APP/"
ln -s ../lib/opensessionforge/opensessionforge "$RADICE/usr/bin/opensessionforge"
install -Dm 644 "linux/pacchetto/$ID.desktop" "$RADICE/usr/share/applications/$ID.desktop"
POLITICA=dev.opensessionforge.aggiorna.policy
install -Dm 644 "linux/pacchetto/$POLITICA" "$RADICE/usr/share/polkit-1/actions/$POLITICA"
install -Dm 644 assets/icona/osf.svg "$ICONE/scalable/apps/$ID.svg"
for lato in 48 128 256; do
  mkdir -p "$ICONE/${lato}x$lato/apps"
  rsvg-convert -w "$lato" -h "$lato" assets/icona/osf.svg -o "$ICONE/${lato}x$lato/apps/$ID.png"
done
install -Dm 644 tool/LEGGIMI-linux.txt "$RADICE/usr/share/doc/opensessionforge/LEGGIMI.txt"
install -m 644 ../LICENSE assets/fonts/OFL-*.txt "$LICENZE/"
install -m 644 assets/licenze/rust.txt "$LICENZE/LICENZE-RUST.txt"
chmod -R u=rwX,go=rX "$RADICE"

impacchetta() { # versione rilascio destinazione
  mkdir -p "$3"
  rpmbuild -bb --quiet --target x86_64 linux/pacchetto/opensessionforge.spec \
    --define "_topdir $LAVORO/rpm" --define "_rpmdir $LAVORO/fatto" \
    --define "_rpmfilename %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" \
    --define "radice $RADICE" --define "versione $1" --define "rilascio $2"
  mv "$LAVORO/fatto/opensessionforge-$1-$2.x86_64.rpm" "$3/"
}
impacchetta "$VERSIONE" "$RILASCIO" dist
NOME=opensessionforge-$VERSIONE-$RILASCIO.x86_64.rpm
(cd dist && sha256sum "$NOME" | tee "$NOME.sha256")

[ -n "${2:-}" ] || exit 0
# La build con la chiave di prova sta in una cartella sua: non deve finire nel pacchetto vero.
PROVA=$2
impacchetta 9.9.9 1 "$PROVA"
cargo build --release --locked --manifest-path ../aggiornamento/Cargo.toml --target-dir "$LAVORO/prova" \
  --features pubblica,prova --bin osf-pubblica --bin osf-installa-rpm
cp "$LAVORO/prova/release/osf-installa-rpm" "$PROVA/"
printf '## 9.9.9 · 2026-01-31\n\n- Versione finta\n' >"$LAVORO/novita.md"
echo 'zip finto' >"$LAVORO/OpenSessionForge-9.9.9-windows-x64.zip"
# Il seme della chiave di prova: 32 byte 42, noti a tutti.
OSF_CHIAVE_FIRMA=$(head -c 32 /dev/zero | tr '\0' '*' | base64) "$LAVORO/prova/release/osf-pubblica" prepara 9.9.9 \
  "$LAVORO/OpenSessionForge-9.9.9-windows-x64.zip" "$LAVORO/novita.md" "$PROVA/versioni.json" \
  "$PROVA/opensessionforge-9.9.9-1.x86_64.rpm"
