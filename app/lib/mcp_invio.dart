// Ciò che un agente AI scrive in un terminale (R17): quando può farlo, e quando il comando è finito.

import 'dart:async';
import 'dart:ui';

import 'package:xterm/xterm.dart';

/// Chi ha lasciato qualcosa sulla riga di comando.
enum RigaAperta { nessuno, utente, agente }

typedef _Prompt = ({String testo, bool alternativo});

class InvioAgente {
  InvioAgente(this.terminal, {this.controller, this.colore = const Color(0x66F0883E), Duration Function()? orologio})
    : _orologio = orologio ?? _cronometro(Stopwatch()..start());

  static Duration Function() _cronometro(Stopwatch s) =>
      () => s.elapsed;

  final Terminal terminal;

  /// Per evidenziare i comandi dell'agente.
  final TerminalController? controller;
  final Color colore;
  final Duration Function() _orologio;

  static const _passo = Duration(milliseconds: 50);

  /// Il prompt è tornato uguale, o somiglia soltanto: nel secondo caso si aspetta di più.
  static const _quieteUguale = Duration(milliseconds: 150);
  static const _quieteSimile = Duration(milliseconds: 800);
  static const _quieteTasti = Duration(milliseconds: 300);

  /// Un tasto può non cambiare nulla sullo schermo.
  static const _attesaTasti = Duration(milliseconds: 1500);

  /// Quanti comandi restano evidenziati.
  static const _evidenziatiMassimi = 100;

  RigaAperta _riga = RigaAperta.nessuno;

  /// Com'era la riga prima che si cominciasse a scrivere, e l'ultimo tasto.
  (int, int, String)? _prima;
  int _ultimo = 0;

  /// L'ultimo prompt da cui è partito un comando.
  _Prompt? _prompt;

  /// Dopo l'ultimo invio il server è andato a capo o ha pulito lo schermo.
  bool _proseguito = false;
  Duration _arrivo = Duration.zero;
  int _arrivi = 0;

  final _evidenziati = <TerminalHighlight>[];

  RigaAperta get riga {
    if (_riga != RigaAperta.nessuno && _orologio() - _arrivo > _quieteTasti && _libera()) _riga = RigaAperta.nessuno;
    return _riga;
  }

  /// Cancellato tutto la riga torna com'era; un tasto letto da solo, come in `less`, porta a un prompt
  /// nuovo e vuoto. Dopo Tab la shell può ripetere la riga più sotto: lì non ci si fida.
  bool _libera() {
    final ora = _posto();
    if (_ultimo == 0x7f || _ultimo == 0x08 || _ultimo == 0x17) return ora == _prima;
    return _ultimo != 0x09 && ora.$1 != _prima?.$1 && _generico.hasMatch(_finoAlCursore());
  }

  (int, int, String) _posto() {
    final b = terminal.buffer;
    final y = b.absoluteCursorY;
    return (b.lines.absoluteStartIndex + y, b.cursorX, b.lines[y].getText().trimRight());
  }

  /// Focus e mouse: li manda il terminale, non sono testo sulla riga.
  static final _segnali = RegExp(r'\x1b\[(?:[IO]|<[\d;]*[Mm]|M[\s\S]{3})');

  /// Dati scritti verso il server, da chiunque.
  void scritto(String dati, {required bool agente}) {
    // Lì non c'è una riga di comando.
    if (terminal.isUsingAltBuffer) return;
    for (final c in dati.replaceAll(_segnali, '').codeUnits) {
      switch (c) {
        // Invio, Ctrl+C, Ctrl+U, Ctrl+Z.
        case 0x0d || 0x0a || 0x03 || 0x15 || 0x1a:
          _riga = RigaAperta.nessuno;
        case 0x04:
          break;
        default:
          if (_riga == RigaAperta.nessuno) _prima = _posto();
          if (_riga != RigaAperta.utente) _riga = agente ? RigaAperta.agente : RigaAperta.utente;
          _ultimo = c;
      }
    }
  }

  static final _avanti = RegExp(r'[\n\x0c]|\x1b\[[\d;]*[HJ]');

  /// Dati arrivati dal server, già sullo schermo.
  void ricevuto(String dati) {
    _arrivi++;
    _arrivo = _orologio();
    if (_avanti.hasMatch(dati)) _proseguito = true;
  }

  /// La connessione è finita.
  void azzera() {
    _riga = RigaAperta.nessuno;
    _prompt = null;
  }

  void chiudi() {
    while (_evidenziati.isNotEmpty) {
      _togli();
    }
  }

  String _finoAlCursore() {
    final b = terminal.buffer;
    return b.lines[b.absoluteCursorY].getText(0, b.cursorX);
  }

  static final _segreto = RegExp(
    r'(?:password|passwd|passphrase|passcode|pin|otp|token|codice|parola|contraseña|mot de passe|passwort)[^:]{0,80}[:：]\s*$',
    caseSensitive: false,
    unicode: true,
  );

  /// Il server chiede un segreto: lo deve digitare l'utente.
  bool get chiedeSegreto => _segreto.hasMatch(_finoAlCursore());

  /// L'ora nel prompt cambia a ogni comando.
  static String _fisso(String s) => s.replaceAll(RegExp(r'\d+'), '0');

  static String _coda(String s) => s.length < 2 ? s : s.substring(s.length - 2);

  static final _generico = RegExp(r'[$#>%]\s*$');

  bool _tornato(_Prompt? p) {
    if (terminal.isUsingAltBuffer != (p?.alternativo ?? false) || terminal.isUsingAltBuffer) return false;
    final quieto = _orologio() - _arrivo;
    final ora = _finoAlCursore();
    if (ora.trim().isEmpty) return false;
    if (p == null) return _generico.hasMatch(ora) && quieto >= _quieteSimile;
    if (_fisso(ora) == _fisso(p.testo)) return quieto >= _quieteUguale;
    // `cd` cambia il prompt ma non come finisce; una barra di avanzamento `###` non finisce con uno spazio.
    return _coda(ora) == _coda(p.testo) && ora.trimRight() != ora && quieto >= _quieteSimile;
  }

  Future<bool> _finche(bool Function() fatto, Duration massimo, bool Function() valido) async {
    final inizio = _orologio();
    while (valido()) {
      if (fatto()) return true;
      if (_orologio() - inizio >= massimo) return false;
      await Future<void>.delayed(_passo);
    }
    return false;
  }

  /// Scrive un comando con il suo Invio e aspetta che torni il prompt. Vero se è tornato.
  /// `valido` diventa falso quando la finestra non c'è più.
  Future<bool> comando(String testo, void Function(String) scrivi, Duration massimo, bool Function() valido) async {
    if (terminal.isUsingAltBuffer) return tasti(testo, scrivi, valido);
    final prompt = (testo: _finoAlCursore(), alternativo: false);
    // Durante un comando ancora in corso, come una domanda, il prompt da aspettare è quello di prima.
    if (_generico.hasMatch(prompt.testo) || _prompt == null) _prompt = prompt;
    final b = terminal.buffer;
    final da = b.createAnchor(b.cursorX, b.absoluteCursorY);
    _proseguito = false;
    scrivi(testo);
    scritto(testo, agente: true);
    final evidenza = _finche(() => _proseguito, const Duration(seconds: 2), valido).then((_) {
      if (valido()) _evidenzia(da, testo.trimRight());
    });
    // Se il server vuole una password inutile aspettare oltre: tocca all'utente.
    bool password() => chiedeSegreto && _orologio() - _arrivo >= _quieteTasti;
    final finito = await _finche(() => _proseguito && (_tornato(_prompt) || password()), massimo, valido);
    await evidenza;
    return finito && !chiedeSegreto;
  }

  /// Preme dei tasti e aspetta che lo schermo si fermi.
  Future<bool> tasti(String testo, void Function(String) scrivi, bool Function() valido) async {
    final prima = _arrivi;
    final inizio = _orologio();
    scrivi(terminal.cursorKeysMode ? testo.replaceAllMapped(RegExp(r'\x1b\[([A-DHF])'), (m) => '\x1bO${m[1]}') : testo);
    scritto(testo, agente: true);
    await _finche(
      () => _arrivi > prima ? _orologio() - _arrivo >= _quieteTasti : _orologio() - inizio >= _attesaTasti,
      const Duration(seconds: 5),
      valido,
    );
    return true;
  }

  /// Aspetta un testo, che `compare` cerca tra le righe leggibili, o il ritorno del prompt.
  Future<bool> attendi(Duration massimo, bool Function() valido, {bool Function()? compare}) {
    if (compare == null) return _finche(() => _tornato(_prompt), massimo, valido);
    // Si cerca solo quando è arrivato qualcosa.
    var visti = -1;
    return _finche(
      () {
        if (visti == _arrivi) return false;
        visti = _arrivi;
        return compare();
      },
      massimo,
      valido,
    );
  }

  void _evidenzia(CellAnchor da, String testo) {
    final c = controller;
    if (c == null || !da.attached) return da.dispose();
    final b = terminal.mainBuffer;
    final fine = da.offset.x + testo.runes.length;
    final y = da.offset.y + (fine - 1) ~/ b.viewWidth;
    if (y >= b.height) return da.dispose();
    final a = b.createAnchor((fine - 1) % b.viewWidth + 1, y);
    _evidenziati.add(c.highlight(p1: da, p2: a, color: colore));
    if (_evidenziati.length > _evidenziatiMassimi) _togli();
  }

  void _togli() {
    final e = _evidenziati.removeAt(0)..dispose();
    e.p1.dispose();
    e.p2.dispose();
  }
}
