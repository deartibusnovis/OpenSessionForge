// Copia automatica della selezione del terminale, come in Xshell e PuTTY: al rilascio del mouse il
// testo evidenziato va negli appunti. Doppio clic seleziona la parola, triplo clic la riga.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm/xterm.dart';

class CopiaSelezione extends StatefulWidget {
  const CopiaSelezione({
    super.key,
    required this.terminal,
    required this.selezione,
    required this.vista,
    required this.attiva,
    required this.child,
  });

  final Terminal terminal;
  final TerminalController selezione;
  final GlobalKey<TerminalViewState> vista;

  /// Letta a ogni rilascio: l'opzione vale subito anche per le schede gia' aperte.
  final bool Function() attiva;
  final Widget child;

  @override
  State<CopiaSelezione> createState() => _CopiaSelezioneState();
}

class _CopiaSelezioneState extends State<CopiaSelezione> {
  /// Sotto questa distanza un clic con la mano che trema non e' una selezione.
  static const _tremolio = 4.0;

  PointerDownEvent? _premuto;
  PointerUpEvent? _rilasciato;
  int _clic = 0;
  bool _cambiata = false;

  @override
  void initState() {
    super.initState();
    widget.selezione.addListener(_segna);
  }

  @override
  void dispose() {
    widget.selezione.removeListener(_segna);
    super.dispose();
  }

  void _segna() => _cambiata = true;

  void _giu(PointerDownEvent e) {
    _premuto = e.buttons == kPrimaryButton ? e : null;
    final r = _rilasciato;
    final ravvicinato =
        r != null &&
        e.timeStamp - r.timeStamp <= kDoubleTapTimeout &&
        (e.position - r.position).distance <= kDoubleTapSlop;
    _clic = _premuto == null ? 0 : (ravvicinato && _clic < 3 ? _clic + 1 : 1);
    _cambiata = false;
  }

  void _su(PointerUpEvent e) {
    final giu = _premuto;
    if (giu == null || giu.pointer != e.pointer) return;
    _premuto = null;
    _rilasciato = e;
    final fermo = (e.position - giu.position).distance < _tremolio;
    final clic = _clic;
    // Un trascinamento non conta per il doppio e il triplo clic.
    if (!fermo) _clic = 0;
    // I gesti del terminale si concludono dopo questo evento: la selezione si legge a cose fatte.
    scheduleMicrotask(() {
      if (!mounted) return;
      if (fermo && clic == 3) _selezionaRiga(e.position);
      if (_cambiata && widget.attiva() && !(fermo && clic == 1)) _copia();
    });
  }

  /// La riga intera, comprese le parti andate a capo solo per la larghezza della finestra.
  void _selezionaRiga(Offset dove) {
    final vista = widget.vista.currentState?.renderTerminal;
    if (vista == null) return;
    final b = widget.terminal.buffer;
    var prima = vista.getCellOffset(vista.globalToLocal(dove)).y;
    var ultima = prima;
    while (prima > 0 && b.lines[prima].isWrapped) {
      prima--;
    }
    while (ultima + 1 < b.height && b.lines[ultima + 1].isWrapped) {
      ultima++;
    }
    widget.selezione.setSelection(
      b.createAnchor(0, prima),
      b.createAnchor(widget.terminal.viewWidth, ultima),
      mode: SelectionMode.line,
    );
  }

  void _copia() {
    final s = widget.selezione.selection;
    if (s == null) return;
    final testo = widget.terminal.buffer.getText(s);
    // Una zona vuota non deve cancellare cio' che c'era negli appunti.
    if (testo.trim().isEmpty) return;
    // Su Windows gli appunti possono essere occupati da un altro programma: la selezione resta.
    Clipboard.setData(ClipboardData(text: testo)).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) => Listener(onPointerDown: _giu, onPointerUp: _su, child: widget.child);
}
