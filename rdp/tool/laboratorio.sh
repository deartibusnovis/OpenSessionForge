#!/usr/bin/env bash
# Avvia xrdp di laboratorio (Linux, root, pacchetti xrdp xorgxrdp xterm x11-xserver-utils xclip,
# utente lab-user) ed esegue i test di osf-rdp. Password e certificato generati a ogni esecuzione.
set -euo pipefail
cd "$(dirname "$0")/.."
trap 'pkill -x xrdp || true; pkill -x xrdp-sesman || true; pkill -u lab-user || true' EXIT
PASSWORD=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
echo "lab-user:$PASSWORD" | chpasswd
install -m 755 -o lab-user ../app/tool/xrdp-lab/xsession ~lab-user/.xsession
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=xrdp-lab.example.invalid" \
  -keyout /etc/xrdp/key.pem -out /etc/xrdp/cert.pem 2>/dev/null
chmod 644 /etc/xrdp/key.pem
systemctl stop xrdp xrdp-sesman 2>/dev/null || true
pkill -x xrdp || true; pkill -x xrdp-sesman || true; sleep 1
xrdp-sesman && xrdp
# Attende che xrdp accetti connessioni (sui runner CI puo' servire qualche secondo).
for _ in $(seq 1 30); do (exec 3<>/dev/tcp/127.0.0.1/3389) 2>/dev/null && break; sleep 1; done
OSF_RDP_HOST=127.0.0.1 OSF_RDP_UTENTE=lab-user OSF_RDP_PASSWORD="$PASSWORD" \
  OSF_RDP_IMPRONTA="SHA256:$(openssl x509 -in /etc/xrdp/cert.pem -outform der | sha256sum | cut -d' ' -f1)" \
  cargo test -- --test-threads 1
