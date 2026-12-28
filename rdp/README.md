# osf-rdp · RDP con IronRDP (spike fase 1, passo 4)

Connessione RDP dietro un'interfaccia propria di OpenSessionForge:

- `cattura`: si connette e restituisce il desktop come immagine RGBA.
- `avvia`: sessione con thread dedicato; consegna fotogrammi (al massimo ~15/s) e riceve mouse,
  rotella, testo Unicode e tasti per scancode.
- Il certificato TLS del server è accettato solo se la sua impronta SHA256 coincide con quella attesa
  (`CertificatoNonAttendibile` riporta l'impronta ricevuta). Backend crittografico: rustls con ring.
- `Appunti` condivide il testo degli appunti (canale CLIPRDR) nei due versi o solo verso il server; spento, il canale
  non si apre. Risponde solo la sessione dichiarata attiva con `attiva`.
- `Dimensioni` riporta misure e scala nei limiti del protocollo. `ridimensiona` cambia risoluzione a sessione aperta
  (canale Display Control); quando il server sospende la sessione la riattivazione tiene i dati dei canali, scarta la
  grafica vecchia e chiede di ridisegnare.
- `nla: true` attiva CredSSP (NTLM, senza accesso a un KDC Kerberos).

Limite aperto: se il desktop remoto legge gli appunti proprio mentre cambia la risoluzione, a volte la richiesta o la
risposta si perde e lì gli appunti restano bloccati fino alla riconnessione. Visto in CI con Windows Server, con un
programma che li legge ogni secondo durante tre cambi di risoluzione: 7 volte su 24. Causa non ancora trovata.

`third_party/ironrdp-pdu` è una copia di ironrdp-pdu 0.12.0 con una correzione per la chiave di
licenza di xrdp (vedi `OSF-PATCH.md`).

## Test

```
cargo test                    # unit test; i test di laboratorio si saltano senza OSF_RDP_*
sudo tool/laboratorio.sh      # Linux, root: xrdp di laboratorio con password e certificato generati
```

Variabili dei test di laboratorio: `OSF_RDP_HOST`, `OSF_RDP_PORTA`, `OSF_RDP_UTENTE`, `OSF_RDP_PASSWORD`,
`OSF_RDP_IMPRONTA`, opzionale `OSF_RDP_PPM` per salvare le schermate.
