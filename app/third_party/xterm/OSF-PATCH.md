# xterm 4.0.0 · modifiche di OpenSessionForge

Copia di [xterm 4.0.0](https://pub.dev/packages/xterm) (licenza MIT, vedi `LICENSE`), ultimo rilascio febbraio 2024.

1. `lib/src/ui/custom_text_edit.dart`: `TextInputConfiguration` riceve `viewId: View.of(context).viewId`.
   Senza, su Windows con Flutter 3.50 l'embedder rifiuta il client di input
   («Could not set client, view ID is null») e i tasti non arrivano al terminale.

Da proporre a monte o sostituire con un fork mantenuto prima della fase 2.
