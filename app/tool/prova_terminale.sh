#!/usr/bin/env bash
# Avvia un sshd di laboratorio (solo Linux, root, utente lab-user, pacchetto xclip) ed esegue la prova del terminale.
# Password e chiave host sono generate a ogni esecuzione in una cartella temporanea.
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=$(mktemp -d)
trap 'kill "${PID:-0}" "${SSH_AGENT_PID:-0}" 2>/dev/null || true; rm -rf "$DIR"' EXIT
PASSWORD=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
echo "lab-user:$PASSWORD" | chpasswd
# Con sh alcune prove falliscono, e quella dei comandi su più righe passerebbe anche con il difetto.
usermod -s /bin/bash lab-user
ssh-keygen -q -t ed25519 -N "" -f "$DIR/host"
ssh-keygen -q -t ed25519 -N "" -f "$DIR/utente"
# Una seconda chiave sta solo nell'agente: il file privato sparisce appena caricato.
ssh-keygen -q -t ed25519 -N "" -C chiave-agente -f "$DIR/agente"
eval "$(ssh-agent -a "$DIR/agente.sock")" >/dev/null
ssh-add -q "$DIR/agente"
rm "$DIR/agente"
cat "$DIR/utente.pub" "$DIR/agente.pub" >"$DIR/autorizzate"
chmod 755 "$DIR"
IMPRONTA=$(ssh-keygen -l -E sha256 -f "$DIR/host.pub" | awk '{print $2}')
PORTA=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
mkdir -p /run/sshd
/usr/sbin/sshd -D -e -f /dev/null -o "HostKey=$DIR/host" -o ListenAddress=127.0.0.1 -o "Port=$PORTA" \
  -o PasswordAuthentication=yes -o 'AuthenticationMethods=publickey password' \
  -o "AuthorizedKeysFile=$DIR/autorizzate" -o StrictModes=no -o UsePAM=yes -o AllowUsers=lab-user \
  -o PermitRootLogin=no -o MaxSessions=3 -o 'Subsystem=sftp internal-sftp' 2>"$DIR/sshd.log" &
PID=$!
sleep 1
# Senza argomenti tutte le prove; altrimenti solo quelle indicate.
if [ $# -eq 0 ]; then
  set -- integration_test/terminale_test.dart integration_test/albero_ssh_test.dart integration_test/passi_ssh_test.dart \
    integration_test/viste_ssh_test.dart integration_test/blocco_ssh_test.dart integration_test/duplica_ssh_test.dart \
    integration_test/sftp_ssh_test.dart integration_test/agente_ssh_test.dart integration_test/dashlane_ssh_test.dart \
    integration_test/mcp_ssh_test.dart integration_test/comandi_ssh_test.dart \
    integration_test/scollegata_ssh_test.dart
fi
# Il ponte per gli agenti AI, usato da mcp_ssh_test.
cargo build --quiet --manifest-path ../mcp/Cargo.toml --bin osf-mcp
${XVFB:-xvfb-run -a} flutter test "$@" -d linux \
  --dart-define=OSF_SSH_PORTA="$PORTA" --dart-define=OSF_SSH_IMPRONTA="$IMPRONTA" \
  --dart-define=OSF_SSH_PASSWORD="$PASSWORD" --dart-define=OSF_SSH_CHIAVE="$DIR/utente" \
  --dart-define=OSF_SSH_PID="$PID" --dart-define=OSF_MCP_PONTE="$PWD/../mcp/target/debug/osf-mcp"
