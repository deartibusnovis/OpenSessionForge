// Digitazione in diretta (R13): ciò che si scrive in una sessione dell'elenco va anche alle altre.
// Si ripetono i tasti, non i byte: ogni terminale li traduce secondo il programma che ha davanti
// (frecce di vim, incolla protetto della shell).

import 'dart:async';

import 'package:flutter/services.dart';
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

/// Striscia sempre in vista mentre si digita in diretta: quante sessioni ricevono, quali e come fermarsi.
class BarraDiretta extends StatefulWidget {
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

  @override
  State<BarraDiretta> createState() => _BarraDirettaState();
}

class _BarraDirettaState extends State<BarraDiretta> {
  static const _sfondo = Color(0xFF8E1519);

  final _menu = MenuController();

  bool _escUsato = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_esc);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_esc);
    super.dispose();
  }

  /// La tastiera è nel terminale: Esc deve chiudere l'elenco, non arrivare a tutte le sessioni.
  KeyEventResult _esc(KeyEvent e) {
    if (e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (e is KeyDownEvent) {
      _escUsato = _menu.isOpen;
      if (_escUsato) _menu.close();
    }
    return _escUsato ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Senza prendere la tastiera, che resta al terminale. Un TextButton la prenderebbe comunque al clic.
  Widget _pulsante(Widget contenuto) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      key: const Key('diretta:elenco'),
      canRequestFocus: false,
      borderRadius: BorderRadius.circular(Osf.raggio),
      onTap: () => _menu.isOpen ? _menu.close() : _menu.open(),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4), child: contenuto),
    ),
  );

  /// I nomi sotto la barra, in un riquadro che scorre.
  Widget _elenco(BuildContext context, RawMenuOverlayInfo info) {
    final sotto = info.anchorRect.bottom + 4;
    return Positioned(
      left: info.anchorRect.left,
      top: sotto,
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: Material(
          color: Osf.pannello,
          elevation: 8,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Osf.raggio),
            side: const BorderSide(color: Osf.bordoMenu),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 220,
              maxWidth: 420,
              maxHeight: (info.overlaySize.height - sotto - 8).clamp(0, 360),
            ),
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, nome) in widget.nomi.indexed)
                    Padding(
                      key: Key('diretta:riceve:$i'),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      child: Text(nome, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ferma = widget.inPausa || widget.compone;
    final sessioni = '${widget.nomi.length} sessioni';
    return Container(
      key: const Key('diretta'),
      height: 36,
      color: ferma ? Osf.rialzato : _sfondo,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              // Non MenuAnchor: aprendosi porterebbe via la tastiera al terminale.
              child: RawMenuAnchor(
                controller: _menu,
                onOpen: () => setState(() {}),
                onClose: () {
                  if (mounted) setState(() {});
                },
                overlayBuilder: _elenco,
                child: Tooltip(
                  message: _menu.isOpen ? '' : 'Mostra le sessioni che ricevono',
                  child: _pulsante(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(ferma ? Icons.pause : Icons.keyboard, size: 16, color: Colors.white),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            widget.compone
                                ? 'Diretta su $sessioni in pausa: stai scrivendo nel riquadro. '
                                      'Fai clic in un terminale per continuare'
                                : widget.inPausa
                                ? 'Diretta su $sessioni in pausa: questa scheda non è nell\'elenco'
                                : 'Scrivi in diretta su $sessioni',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          _menu.isOpen ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                          size: 20,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            key: const Key('diretta:ferma'),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: _sfondo,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 13, fontWeight: FontWeight.w700),
            ),
            onPressed: widget.onFerma,
            icon: const Icon(Icons.stop, size: 18),
            label: const Text('Ferma invio (Ctrl+Maiusc+I)'),
          ),
        ],
      ),
    );
  }
}
