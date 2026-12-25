import 'dart:async';
import 'dart:collection';

/// Manda un testo su più righe una riga alla volta, quando il terminale è di nuovo pronto.
///
/// Tutto insieme non va: se una riga fa una domanda (`read`), quella dopo arriva mentre la shell tiene ancora
/// il terminale per sé, il suo Invio non vale e il comando resta in attesa. Una pausa fissa dipenderebbe dalla
/// rete, quindi si guarda cosa risponde il server: dopo l'a capo della riga deve comparire un prompt o una domanda.
class InvioRighe {
  InvioRighe({required this.scrivi, required this.subito, required this.finito});

  final void Function(String) scrivi;

  /// Vero se non si aspetta, per esempio con un programma a schermo intero.
  final bool Function() subito;

  /// Partita l'ultima riga.
  final void Function() finito;

  /// Il prompt può arrivare in più pezzi: ci si fida dopo questa quiete.
  static const quiete = Duration(milliseconds: 30);

  /// Senza un prompt si prosegue comunque, per esempio in `cat > file`: la prima volta con pazienza, poi svelti.
  static const attesa = Duration(milliseconds: 1500);
  static const attesaBreve = Duration(milliseconds: 150);

  /// Un comando che scrive di continuo non ferma il resto oltre questo tempo.
  static const massimo = Duration(seconds: 5);

  final _righe = Queue<String>();
  Timer? _timer;
  Timer? _limite;
  var _breve = false;
  var _aCapo = false;
  var _coda = '';

  bool get attivo => _limite != null;

  /// `testo` separa le righe con `\r`; se si sta già mandando altro, va in fondo.
  void aggiungi(String testo) {
    _righe.addAll(RegExp(r'[^\r]*\r|[^\r]+$').allMatches(testo).map((m) => m[0]!));
    if (!attivo) {
      _breve = false;
      _prossima();
    }
  }

  /// Da chiamare con tutto ciò che arriva dal server.
  void uscita(String testo) {
    if (!attivo) return;
    _coda += testo;
    final capo = _coda.lastIndexOf('\n');
    if (capo >= 0) {
      _aCapo = true;
      _coda = _coda.substring(capo + 1);
    }
    if (_aCapo && _coda.replaceAll(_sequenze, '').trim().isNotEmpty) {
      _aspetta(quiete, breve: false);
    } else {
      _aspetta(_breve ? attesaBreve : attesa, breve: true);
    }
  }

  /// Lascia perdere le righe non ancora partite.
  void ferma() {
    _righe.clear();
    _timer?.cancel();
    _limite?.cancel();
    _limite = null;
  }

  void _aspetta(Duration quanto, {required bool breve}) {
    _timer?.cancel();
    _timer = Timer(quanto, () {
      _breve = breve;
      _prossima();
    });
  }

  void _prossima() {
    _timer?.cancel();
    _limite?.cancel();
    _limite = null;
    while (_righe.isNotEmpty) {
      final riga = _righe.removeFirst();
      _aCapo = false;
      _coda = '';
      if (_righe.isNotEmpty && !subito()) {
        _limite = Timer(massimo, _prossima);
        _aspetta(_breve ? attesaBreve : attesa, breve: true);
        return scrivi(riga);
      }
      scrivi(riga);
    }
    finito();
  }

  /// Colori, titolo della finestra e altre sequenze che non si vedono.
  static final _sequenze = RegExp(
    '\x1b(?:\\[[0-?]*[ -/]*[@-~]|\\][^\x07\x1b]*(?:\x07|\x1b\\\\)?|[ -/]*[0-~])|[\x00-\x1f]',
  );
}
