// Digitazione in diretta (R13): ciò che si scrive in una sessione dell'elenco va anche alle altre.
// Si ripetono i tasti, non i byte: ogni terminale li traduce secondo il programma che ha davanti
// (frecce di vim, incolla protetto della shell).

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/tema.dart';
import 'package:xterm/xterm.dart';

/// Un tasto, un testo o un incolla da ripetere su un altro terminale.
typedef Digitato = void Function(Terminal);

/// Terminale che racconta ciò che scrive l'utente. Mouse, rotella e risposte automatiche restano suoi.
class TerminaleSessione extends Terminal {
  TerminaleSessione({super.maxLines});

  void Function(Digitato)? onDigitato;

  /// Un metodo può chiamarne un altro: si racconta solo il primo.
  bool _dentro = false;

  T _digita<T>(T Function() scrivi, Digitato digitato) {
    if (_dentro) return scrivi();
    final T esito;
    _dentro = true;
    try {
      esito = scrivi();
    } finally {
      _dentro = false;
    }
    if (esito != false) onDigitato?.call(digitato);
    return esito;
  }

  /// Scrive senza raccontarlo.
  void soloQui(Digitato digitato) {
    final prima = _dentro;
    _dentro = true;
    try {
      digitato(this);
    } finally {
      _dentro = prima;
    }
  }

  @override
  bool keyInput(TerminalKey key, {bool shift = false, bool alt = false, bool ctrl = false}) => _digita(
    () => super.keyInput(key, shift: shift, alt: alt, ctrl: ctrl),
    (t) => t.keyInput(key, shift: shift, alt: alt, ctrl: ctrl),
  );

  @override
  bool charInput(int charCode, {bool alt = false, bool ctrl = false}) => _digita(
    () => super.charInput(charCode, alt: alt, ctrl: ctrl),
    (t) => t.charInput(charCode, alt: alt, ctrl: ctrl),
  );

  @override
  void textInput(String text) => _digita(() => super.textInput(text), (t) => t.textInput(text));

  @override
  void paste(String text) => _digita(() => super.paste(text), (t) => t.paste(text));

  @override
  bool wheelKeyInput(TerminalKey key) {
    var esito = false;
    soloQui((_) => esito = super.wheelKeyInput(key));
    return esito;
  }
}

/// Le sessioni che ricevono in diretta. Si toglie, non si aggiunge: per un elenco nuovo si riparte
/// dalla conferma.
class Diretta extends ChangeNotifier {
  Diretta({DateTime Function()? adesso}) : _adesso = adesso ?? DateTime.now;

  /// Dopo tanto senza tasti si spegne da sola.
  static const attesa = Duration(minutes: 5);

  final DateTime Function() _adesso;
  final _chiavi = <String>{};
  DateTime? _ultimo;
  Timer? _timer;

  /// Chiamata quando si spegne per inattività.
  VoidCallback? onScaduta;

  bool get attiva => _chiavi.isNotEmpty;
  bool riceve(String chiave) => _chiavi.contains(chiave);

  void avvia(Iterable<String> chiavi) {
    _chiavi
      ..clear()
      ..addAll(chiavi);
    _riparti();
    notifyListeners();
  }

  /// Un tasto: vero se si può ripetere, falso se il tempo era già scaduto, per esempio al risveglio
  /// del PC con i timer fermi.
  bool tocca() {
    if (!attiva) return false;
    if (_adesso().difference(_ultimo!) >= attesa) {
      _scaduta();
      return false;
    }
    _riparti();
    return true;
  }

  void togli(String chiave) {
    if (!_chiavi.remove(chiave)) return;
    if (!attiva) _timer?.cancel();
    notifyListeners();
  }

  void ferma() {
    if (!attiva) return;
    _chiavi.clear();
    _timer?.cancel();
    notifyListeners();
  }

  void _riparti() {
    _ultimo = _adesso();
    _timer?.cancel();
    _timer = Timer(attesa, _scaduta);
  }

  void _scaduta() {
    ferma();
    onScaduta?.call();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Striscia sempre in vista mentre si digita in diretta: chi riceve e come fermarsi.
class BarraDiretta extends StatelessWidget {
  const BarraDiretta({
    super.key,
    required this.nomi,
    required this.inPausa,
    required this.compone,
    required this.onFerma,
  });

  final List<String> nomi;

  /// La scheda attiva non è nell'elenco: ciò che si scrive resta lì.
  final bool inPausa;

  /// La tastiera è nel riquadro sotto i terminali: lì i tasti non si ripetono.
  final bool compone;
  final VoidCallback onFerma;

  static const _sfondo = Color(0xFF8E1519);

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('diretta'),
    height: 30,
    color: inPausa || compone ? Osf.rialzato : _sfondo,
    padding: const EdgeInsets.only(left: 10, right: 4),
    child: Row(
      children: [
        Icon(inPausa || compone ? Icons.pause : Icons.keyboard, size: 16, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(
          child: Tooltip(
            message: nomi.join('\n'),
            child: Text(
              compone
                  ? 'Diretta in pausa: stai scrivendo nel riquadro. Fai clic in un terminale per continuare'
                  : inPausa
                  ? 'Diretta in pausa: questa scheda non è nell\'elenco (${nomi.join(', ')})'
                  : 'Scrivi in diretta su ${nomi.length} sessioni: ${nomi.join(', ')}',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        TextButton(
          key: const Key('diretta:ferma'),
          style: TextButton.styleFrom(foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
          onPressed: onFerma,
          child: const Text('Ferma (Ctrl+Maiusc+I)'),
        ),
      ],
    ),
  );
}
