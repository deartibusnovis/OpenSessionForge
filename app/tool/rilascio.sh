#!/usr/bin/env bash
# Pacchetto di rilascio Linux: build release e .rpm per Fedora x86_64 in app/dist, con impronta SHA256.
# Uso, dalla cartella app/:  ./tool/rilascio.sh [rilascio]   (numero del pacchetto a parita' di versione, 1 se manca)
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

LAVORO=$(mktemp -d)
trap 'rm -rf "$LAVORO"' EXIT
RADICE=$LAVORO/radice
APP=$RADICE/usr/lib/opensessionforge
LICENZE=$RADICE/usr/share/licenses/opensessionforge
ICONE=$RADICE/usr/share/icons/hicolor
mkdir -p "$APP" "$LICENZE" "$RADICE/usr/bin"
cp -a build/linux/x64/release/bundle/. "$APP/"
mv "$APP/osf_app" "$APP/opensessionforge"
install -m 755 ../mcp/target/release/osf-mcp "$APP/"
ln -s ../lib/opensessionforge/opensessionforge "$RADICE/usr/bin/opensessionforge"
install -Dm 644 "linux/pacchetto/$ID.desktop" "$RADICE/usr/share/applications/$ID.desktop"
install -Dm 644 assets/icona/osf.svg "$ICONE/scalable/apps/$ID.svg"
for lato in 48 128 256; do
  mkdir -p "$ICONE/${lato}x$lato/apps"
  rsvg-convert -w "$lato" -h "$lato" assets/icona/osf.svg -o "$ICONE/${lato}x$lato/apps/$ID.png"
done
install -Dm 644 tool/LEGGIMI-linux.txt "$RADICE/usr/share/doc/opensessionforge/LEGGIMI.txt"
install -m 644 ../LICENSE assets/fonts/OFL-*.txt "$LICENZE/"
install -m 644 assets/licenze/rust.txt "$LICENZE/LICENZE-RUST.txt"
chmod -R u=rwX,go=rX "$RADICE"

mkdir -p dist
rpmbuild -bb --quiet --target x86_64 linux/pacchetto/opensessionforge.spec \
  --define "_topdir $LAVORO/rpm" --define "_rpmdir $LAVORO/fatto" \
  --define "_rpmfilename %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" \
  --define "radice $RADICE" --define "versione $VERSIONE" --define "rilascio $RILASCIO"
NOME=opensessionforge-$VERSIONE-$RILASCIO.x86_64.rpm
mv "$LAVORO/fatto/$NOME" dist/
(cd dist && sha256sum "$NOME" | tee "$NOME.sha256")
