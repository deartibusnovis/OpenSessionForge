# Copia modificata di ironrdp-pdu 0.12.0

Sorgente: crate `ironrdp-pdu` 0.12.0 da crates.io (MIT o Apache-2.0, licenze incluse), senza
`Cargo.lock` e `Cargo.toml.orig`.

Unica modifica, in `src/crypto/rsa.rs` (`encrypt_le`, marcata `OSF-PATCH`):

- 0.12.0 rifiuta le chiavi RSA del certificato di licenza con meno di 512 bit significativi
  (protezione introdotta contro il panic su modulo zero).
- xrdp 0.9.x invia nella richiesta di licenza una chiave fissa da 64 byte il cui modulo ha 511
  bit significativi: la connessione fallisce con
  `[ClientNewLicenseRequest] ... RSA public key modulus is shorter than 512 bits`.
- La copia controlla invece la larghezza dichiarata (almeno 64 byte) e che il modulo sia piu'
  grande dei 48 byte del premaster secret. Il modulo zero resta rifiutato.

Impatto sulla sicurezza: nullo in pratica. Lo scambio di licenza viaggia gia' dentro TLS (con
l'impronta del certificato fissata da osf-rdp) e la licenza non protegge nulla del client.

Da fare: proporre la correzione upstream a Devolutions/IronRDP e togliere questa copia quando
esce una versione corretta.
