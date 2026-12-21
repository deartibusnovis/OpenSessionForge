#!/bin/sh
# Imposta la password di lab-user (variabile OSF_RDP_PASSWORD), genera il certificato TLS,
# stampa l'impronta SHA256 e avvia xrdp in primo piano.
set -eu
: "${OSF_RDP_PASSWORD:?manca OSF_RDP_PASSWORD}"
echo "lab-user:$OSF_RDP_PASSWORD" | chpasswd
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=xrdp-lab.example.invalid" \
  -keyout /etc/xrdp/key.pem -out /etc/xrdp/cert.pem 2>/dev/null
chown root:xrdp /etc/xrdp/key.pem 2>/dev/null || true
chmod 640 /etc/xrdp/key.pem
echo "IMPRONTA SHA256:$(openssl x509 -in /etc/xrdp/cert.pem -outform der | sha256sum | cut -d' ' -f1)"
xrdp-sesman
exec xrdp --nodaemon
