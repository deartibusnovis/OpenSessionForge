// Appunti condivisi con un desktop RDP: quando annunciarli al server, quando rispondere, e la scelta
// della proprieta' «appunti». Il contenuto si legge solo se il server lo chiede.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/incolla.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Tiene d'accordo gli appunti del PC e una sessione RDP.
class AppuntiCondivisi {
  AppuntiCondivisi({
    required this._sequenza,
    required void Function(bool) attiva,
    required this._offri,
    required this._rispondi,
  }) : _segnala = attiva;

  final int Function() _sequenza;
  final void Function(bool) _segnala;
  final VoidCallback _offri;
  final void Function(String?) _rispondi;
  bool _attiva = false;

  /// Gli appunti che il server conosce gia': annunciati da qui o copiati li'.
  Object? _noti;

  /// Cosa distingue gli appunti di adesso; `null` se non c'e' testo. Dove il sistema non li numera
  /// (Linux) vale il testo stesso.
  Future<Object?> _adesso() async {
    final n = _sequenza();
    if (n != 0) return await conAppunti(Clipboard.hasStrings) ? n : null;
    final testo = await leggiAppunti();
    return testo.isEmpty ? null : testo;
  }

  void attiva(bool si) {
    if (si == _attiva) return;
    _attiva = si;
    _segnala(si);
    controlla();
  }

  /// Se sul PC c'e' del testo nuovo lo annuncia, senza mandarlo. Si chiama quando la scheda diventa
  /// attiva e prima di ogni tasto o clic, cosi' l'annuncio precede l'incolla.
  Future<void> controlla() async {
    if (!_attiva) return;
    try {
      final adesso = await _adesso();
      if (adesso == null || adesso == _noti || !_attiva) return;
      _noti = adesso;
      _offri();
    } on PlatformException {
      // Appunti occupati da un altro programma: ci si riprova al prossimo tasto.
    }
  }

  /// Il server vuole il testo. La scheda attiva manda quello di adesso, che annuncerebbe comunque: in
  /// Windows il numero puo' cambiare anche solo perche' un programma ha letto gli appunti. Una scheda
  /// appena lasciata manda solo quello gia' annunciato.
  Future<void> richiesti() async {
    String? testo;
    try {
      final adesso = await _adesso();
      if (adesso != null && (_attiva || adesso == _noti)) {
        testo = await leggiAppunti();
        _noti = adesso;
      }
    } on PlatformException {
      // Il server riceve un rifiuto e l'incolla non fa nulla.
    }
    // In Windows gli appunti svuotati contengono un testo vuoto: riannunciarlo farebbe ripartire subito
    // un'altra richiesta, all'infinito, e il desktop remoto smette di chiedere anche i testi veri.
    if (testo != null && testo.isEmpty) {
      _rispondi(null);
      return;
    }
    if (testo == null) _noti = null;
    _rispondi(testo);
    // Dopo un rifiuto serve un annuncio nuovo, altrimenti il server non richiede piu'.
    if (testo == null) await controlla();
  }

  /// Il server vuole il testo ma la scheda e' bloccata (R15): un rifiuto. Sbloccata, si annuncia di nuovo.
  void rifiuta() {
    _noti = null;
    _rispondi(null);
  }

  /// Testo copiato sul desktop remoto.
  Future<void> ricevuti(String testo) async {
    if (testo.isEmpty) return;
    try {
      await conAppunti(() => Clipboard.setData(ClipboardData(text: testo)));
      _noti = await _adesso();
    } on PlatformException {
      // Appunti occupati: la copia si perde, come capita tra due programmi di Windows.
    }
  }
}

/// Scelta della proprieta' «appunti»: `valore` `null` = eredita, `''` = spenti.
Future<({String? valore})?> scegliAppunti(BuildContext context, String percorso, ValoreRisolto attuale) {
  final scelta = attuale.locale ? attuale.valore ?? '' : null;
  Widget voce(BuildContext ctx, String chiave, String? valore, String titolo, String nota) => ListTile(
    key: Key('appunti:$chiave'),
    selected: valore == scelta,
    leading: Icon(valore == scelta ? Icons.radio_button_checked : Icons.radio_button_off, size: 18),
    title: Text(titolo),
    subtitle: Text(nota),
    onTap: () => Navigator.pop(ctx, (valore: valore)),
  );
  return showDialog<({String? valore})>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'appunti',
      larghezza: 520,
      altezza: 440,
      larghezzaMin: 380,
      altezzaMin: 280,
      titolo: Text('appunti su $percorso'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            voce(ctx, 'eredita', null, 'Eredita', 'Vale la cartella sopra; se nessuna dice nulla, due versi'),
            voce(ctx, 'due versi', 'due versi', 'Due versi', 'Copi da una parte e incolli dall\'altra'),
            voce(
              ctx,
              'solo dal PC al server',
              'solo dal PC al server',
              'Solo dal PC al server',
              'Ciò che copi sul server resta lì',
            ),
            voce(ctx, 'spenti', '', 'Spenti', 'Il server non vede nulla'),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Mentre la scheda è attiva il server può leggere il testo che copi, password comprese. '
                'Vale dalla prossima connessione.',
                style: TextStyle(color: Osf.attenuato, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
      azioni: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla'))],
    ),
  );
}
