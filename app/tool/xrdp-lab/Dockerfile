# Server xrdp di laboratorio per la prova RDP (solo dati sintetici).
# Utente lab-user con password passata a runtime; certificato TLS generato a ogni avvio.
FROM ubuntu:24.04
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      xrdp xorgxrdp xclip xterm x11-xserver-utils openssl \
 && rm -rf /var/lib/apt/lists/* \
 && useradd -m -s /bin/sh lab-user
COPY xsession /home/lab-user/.xsession
COPY avvio.sh /avvio.sh
RUN chmod 755 /home/lab-user/.xsession /avvio.sh && chown lab-user: /home/lab-user/.xsession
EXPOSE 3389
ENTRYPOINT ["/avvio.sh"]
