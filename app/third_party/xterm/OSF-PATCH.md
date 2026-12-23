# xterm 4.0.0 · modifiche di OpenSessionForge

Copia di [xterm 4.0.0](https://pub.dev/packages/xterm) (licenza MIT, vedi `LICENSE`), ultimo rilascio febbraio 2024.

1. `lib/src/ui/custom_text_edit.dart`: `TextInputConfiguration` riceve `viewId: View.of(context).viewId`.
   Senza, su Windows con Flutter 3.50 l'embedder rifiuta il client di input
   («Could not set client, view ID is null») e i tasti non arrivano al terminale.
2. `lib/src/ui/gesture/gesture_handler.dart`: il tasto centrale non passa più per quello destro
   (ora il destro incolla) e al rilascio il server lo riceve come centrale.
3. `Terminal.wheelKeyInput`, usato da `lib/src/ui/scroll_handler.dart`: la rotella che simula le frecce si distingue dai
   tasti, così la digitazione in diretta non la ripete sulle altre sessioni.
4. `lib/src/utils/circular_buffer.dart`: dopo `clear`, o a scrollback pieno, cambiare la larghezza
   faceva ricomparire righe vecchie al posto di quelle nuove; `trimStart` lasciava indietro gli indici
   delle righe. Le righe tolte in testa ora si contano sempre e `absoluteStartIndex` è leggibile:
   serve a riprendere la lettura dello scrollback da dove si era arrivati. Prove in `app/test/mcp_test.dart`.

Da proporre a monte o sostituire con un fork mantenuto prima della fase 2.
