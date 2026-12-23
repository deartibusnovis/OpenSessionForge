// Agenti AI (R17): cosa leggono di un terminale, e come si riconosce cio' che si digita senza eco.

import 'dart:math';

import 'package:xterm/xterm.dart';

/// Una riga dello schermo; `testo` arriva all'ultima colonna se la riga dopo la continua.
typedef RigaMcp = ({String testo, bool continua, bool piena});

/// Righe lette, ancora con i segreti dentro.
typedef LetturaTerminale = ({List<RigaMcp> righe, String segno, int restano, bool ripartito});

/// Segno per partire dalla riga più vecchia.
const segnoInizio = 'start';

/// Oltre una riga scritta fino in fondo un segreto può proseguire: si leggono anche queste vicine.
const _vicine = 20;

RigaMcp _riga(Buffer b, int i, {int da = 0}) {
  final riga = b.lines[i];
  final segue = i + 1 < b.lines.length && b.lines[i + 1].isWrapped;
  final larghezza = min(riga.length, b.viewWidth);
  final fine = segue ? larghezza : riga.getTrimmedLength(larghezza);
  final t = StringBuffer();
  for (var c = da; c < fine; c++) {
    final codice = riga.getCodePoint(c);
    if (codice != 0) {
      t.writeCharCode(codice);
    } else if (c == 0 || riga.getWidth(c - 1) != 2) {
      // Mai scritta: sullo schermo è uno spazio. Dopo un carattere largo è la sua seconda metà.
      t.write(' ');
    }
  }
  final testo = t.toString();
  return (
    testo: segue ? testo : testo.trimRight(),
    continua: riga.isWrapped,
    piena: riga.getTrimmedLength(larghezza) >= larghezza,
  );
}

int _inizioLogico(Buffer b, int i) {
  while (i > 0 && b.lines[i].isWrapped) {
    i--;
  }
  return i;
}

/// Prima della fine (esclusa) `i` non si taglia una riga mandata a capo.
int _fineLogica(Buffer b, int i) {
  while (i < b.lines.length && b.lines[i].isWrapped) {
    i++;
  }
  return i;
}

List<RigaMcp> _estrai(Buffer b, int da, int a) => [for (var i = da; i < a; i++) _riga(b, i)];

/// Un segreto stampato da un programma che va a capo da sé può cominciare qualche riga prima.
int _conVicine(Buffer b, int da) {
  var i = da;
  while (i > 0 && da - i < _vicine && _riga(b, i - 1).piena) {
    i--;
  }
  return _inizioLogico(b, i);
}

int _fino(Buffer b, int a) {
  var i = a;
  while (i < b.lines.length && i - a < _vicine && _riga(b, i - 1).piena) {
    i++;
  }
  return _fineLogica(b, i);
}

/// La parte visibile, compresa l'intera prima riga se è cominciata più su.
LetturaTerminale leggiSchermo(Terminal t) {
  final b = t.buffer;
  final da = _conVicine(b, b.scrollBack);
  return (righe: _estrai(b, da, b.height), segno: segnoAttuale(t), restano: 0, ripartito: false);
}

/// Lo scrollback con lo schermo in fondo, anche mentre un programma usa tutto lo schermo.
/// Senza `da` sono le ultime `massimo` righe.
LetturaTerminale leggiRighe(Terminal t, {String? da, required int massimo}) {
  final b = t.mainBuffer;
  final fine = _fineScritta(b);
  final (int inizio, bool ripartito) = switch (da) {
    null => (max(0, fine - massimo), false),
    segnoInizio => (0, false),
    _ => switch (_posto(b, da)) {
      final i? => (i, false),
      null => (max(0, fine - massimo), true),
    },
  };
  final a = min(fine, _fino(b, min(fine, max(inizio + massimo, inizio + 1))));
  return (
    righe: _estrai(b, _conVicine(b, inizio), a),
    segno: a < fine ? _segno(b, a) : segnoAttuale(t),
    restano: fine - a,
    ripartito: ripartito,
  );
}

/// Sotto il cursore di solito non c'è nulla: quelle righe vuote non si contano.
int _fineScritta(Buffer b) {
  var i = b.height;
  while (i > b.absoluteCursorY + 1 && b.lines[i - 1].getTrimmedLength() == 0) {
    i--;
  }
  return i;
}

/// Da dove riprendere: l'inizio della riga con il cursore, che può ancora crescere.
String segnoAttuale(Terminal t) {
  final b = t.mainBuffer;
  return _segno(b, _inizioLogico(b, b.absoluteCursorY));
}

/// La larghezza fa parte del segno: cambiandola le righe si dispongono in altro modo.
String _segno(Buffer b, int riga) => '${b.viewWidth}:${b.lines.absoluteStartIndex + riga}';

int? _posto(Buffer b, String segno) {
  final m = RegExp(r'^(\d{1,9}):(\d{1,15})$').firstMatch(segno);
  if (m == null || int.parse(m[1]!) != b.viewWidth) return null;
  final riga = int.parse(m[2]!) - b.lines.absoluteStartIndex;
  return riga >= 0 && riga < b.height ? _inizioLogico(b, riga) : null;
}

/// Dove finisce ciò che non deve arrivare a un agente.
abstract interface class ElencoNascosti {
  /// Un segreto.
  void aggiungi(String testo);

  /// Forse un segreto: si nasconde finché non se ne vede l'eco.
  void dubita(String testo);

  /// L'eco è arrivata.
  void visto(String testo);
}

/// Punto dello schermo in cui si è cominciato a scrivere, e com'era la riga.
typedef _Punto = ({bool alternativo, int larghezza, int riga, int colonna, String testo});

class _Tratto {
  _Tratto(this.inizio, this.quando);
  final _Punto inizio;
  final Duration quando;
  final _testo = StringBuffer();

  /// Inviato quando altri aspettavano già l'eco, come le righe di un incolla dopo la prima.
  bool accodato = false;

  String get testo => _testo.toString();
}

/// Riconosce ciò che si digita dove il server non lo mostra, come la password di `sudo`: un agente non
/// deve trovarlo nemmeno se un comando lo stampa più tardi. Nel dubbio nasconde.
class Digitazione {
  Digitazione(this.terminal, this.nascosti, {Duration Function()? orologio})
    : _orologio = orologio ?? _cronometro(Stopwatch()..start());

  static Duration Function() _cronometro(Stopwatch s) =>
      () => s.elapsed;

  final Terminal terminal;
  final ElencoNascosti nascosti;
  final Duration Function() _orologio;

  /// Come in `osf-mcp`: più corto coinciderebbe con troppo testo qualunque.
  static const _minimo = 4;

  /// Con questo tempo l'eco sarebbe arrivata anche su una linea lenta.
  static const _attesaEco = Duration(seconds: 1);

  /// Righe del server entro cui si cerca l'eco di un incolla su più righe.
  static const _righeAttesa = 50;

  /// Nello schermo alternativo non si va a capo: si contano gli arrivi.
  static const _arriviAttesa = 5;

  _Tratto? _tratto;
  final _chiusi = <_Tratto>[];

  /// Inviati senza averne ancora visto l'eco, in ordine.
  final _attesi = <_Tratto>[];

  /// Righe o arrivi dall'ultima eco vista.
  int _passati = 0;

  /// Sequenze di tasti speciali, mouse e incolla.
  static final _sequenza = RegExp(r'\x1b(?:\[M[\s\S]{3}|\[[0-?]*[ -/]*[@-~]|O[\s\S]|[\s\S]|$)');

  /// Testo inviato dall'utente.
  void digitato(String dati) {
    var i = 0;
    while (i < dati.length) {
      final c = dati.codeUnitAt(i);
      if (c == 0x1b) {
        final m = _sequenza.matchAsPrefix(dati, i)!;
        i = m.end;
        // I segni dell'incolla non spezzano ciò che si scrive.
        if (m[0] != '\x1b[200~' && m[0] != '\x1b[201~') _chiudi();
        continue;
      }
      i++;
      switch (c) {
        case 0x0d || 0x0a:
          _invio();
        case 0x7f || 0x08:
          _cancella();
        case 0x03 || 0x04 || 0x1a:
          _tratto = null;
          _chiusi.clear();
        case 0x15:
          _tratto = null;
        case < 0x20:
          _chiudi();
        default:
          (_tratto ??= _Tratto(_punto(), _orologio()))._testo.writeCharCode(c);
      }
    }
  }

  void _cancella() {
    final t = _tratto;
    if (t == null) return;
    // Fuori dal piano di base un carattere sono due unità.
    final rune = t.testo.runes.toList();
    if (rune.length < 2) {
      _tratto = null;
      return;
    }
    t._testo
      ..clear()
      ..write(String.fromCharCodes(rune..removeLast()));
  }

  void _chiudi() {
    if (_tratto case final t? when t.testo.trim().length >= _minimo) _chiusi.add(t);
    _tratto = null;
  }

  void _invio() {
    _chiudi();
    for (final t in _chiusi) {
      final testo = t.testo;
      // Le ultime lettere possono essere ancora in viaggio.
      if (_mostrato(t.inizio, testo.substring(0, (testo.length * 3 / 4).ceil()))) continue;
      if (_intatto(t.inizio) && _orologio() - t.quando >= _attesaEco) {
        nascosti.aggiungi(testo);
        continue;
      }
      nascosti.dubita(testo);
      t.accodato = _attesi.isNotEmpty;
      if (_attesi.isEmpty) _passati = 0;
      _attesi.add(t);
    }
    _chiusi.clear();
  }

  /// Scrive sullo schermo ciò che arriva dal server, cercando l'eco prima che ogni riga finisca.
  void scrivi(String dati) {
    var resto = dati;
    while (_attesi.isNotEmpty && !terminal.isUsingAltBuffer) {
      final i = resto.indexOf('\n');
      if (i < 0) break;
      terminal.write(resto.substring(0, i));
      _cerca();
      terminal.write('\n');
      resto = resto.substring(i + 1);
    }
    terminal.write(resto);
    if (_attesi.isNotEmpty && terminal.isUsingAltBuffer) _cerca();
  }

  void _cerca() {
    final riga = _daRiga(_b.absoluteCursorY);
    // L'eco arriva nell'ordine in cui si è scritto: chi viene prima di uno visto non l'avrà più.
    final visto = _attesi.indexWhere(
      (t) => t.accodato ? riga.endsWith(t.testo.trimRight()) : _mostrato(t.inizio, t.testo),
    );
    if (visto >= 0) {
      nascosti.visto(_attesi[visto].testo);
      _attesi.removeRange(0, visto + 1);
      _passati = 0;
      return;
    }
    _passati++;
    final primo = _attesi.first;
    if (!primo.accodato && (!primo.inizio.alternativo || _passati >= _arriviAttesa)) {
      // Il server è andato a capo senza scrivere nulla: è il modo di chiedere una password.
      if (!primo.inizio.alternativo && _intatto(primo.inizio)) nascosti.aggiungi(primo.testo);
      _attesi.removeAt(0);
    } else if (_passati >= _righeAttesa) {
      _attesi.clear();
    }
  }

  /// La connessione è finita: ciò che era in attesa resta nascosto.
  void azzera() {
    _tratto = null;
    _chiusi.clear();
    _attesi.clear();
  }

  Buffer get _b => terminal.buffer;

  _Punto _punto() => (
    alternativo: terminal.isUsingAltBuffer,
    larghezza: _b.viewWidth,
    riga: _b.lines.absoluteStartIndex + _b.absoluteCursorY,
    colonna: _b.cursorX,
    testo: _riga(_b, _b.absoluteCursorY).testo,
  );

  bool _intatto(_Punto p) {
    final ora = _punto();
    return ora.alternativo == p.alternativo &&
        ora.larghezza == p.larghezza &&
        ora.riga == p.riga &&
        ora.testo.trimRight() == p.testo.trimRight();
  }

  /// Dalla riga `da` a quella del cursore; quelle mandate a capo dal terminale tornano intere.
  String _daRiga(int da, {int colonna = 0}) {
    final t = StringBuffer();
    final fine = _fineLogica(_b, _b.absoluteCursorY + 1);
    for (var i = da; i < fine; i++) {
      final r = _riga(_b, i, da: i == da ? colonna : 0);
      if (i > da && !r.continua) t.write('\n');
      t.write(r.testo);
    }
    return t.toString();
  }

  /// Vero se `testo` si vede da dove si è cominciato a scriverlo in poi.
  bool _mostrato(_Punto p, String testo) {
    final cercato = testo.trimRight();
    if (p.alternativo != terminal.isUsingAltBuffer || p.larghezza != _b.viewWidth) return false;
    final riga = p.riga - _b.lines.absoluteStartIndex;
    if (p.alternativo) {
      // Editor e simili mostrano i comandi anche nell'ultima riga.
      final righe = {riga, _b.absoluteCursorY, _b.height - 1}.where((i) => i >= 0 && i < _b.height);
      return righe.any((i) => _riga(_b, i).testo.contains(cercato));
    }
    return _daRiga(max(0, riga), colonna: riga < 0 ? 0 : p.colonna).contains(cercato);
  }
}
