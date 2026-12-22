// Disposizione dei riquadri (R11): quali schede si vedono e in che proporzioni.
// Qui c'e' solo la logica, senza widget: divisioni annidate, griglia, chiusura, geometria, JSON.

import 'dart:math';
import 'dart:ui';

/// Dove finisce una scheda rispetto a un riquadro.
enum Lato { sinistra, destra, sopra, sotto, centro }

/// Un riquadro o una divisione che ne contiene altri.
sealed class NodoVista {}

class Riquadro extends NodoVista {
  Riquadro([this.scheda]);

  /// Chiave della scheda mostrata; `null` se il riquadro e' vuoto.
  String? scheda;
}

/// Riquadri affiancati (`inRiga`) o uno sopra l'altro, ognuno con il suo peso. I pesi sommano a 1.
class Divisione extends NodoVista {
  Divisione(this.inRiga, this.figli, [List<double>? pesi])
    : assert(figli.length > 1),
      pesi = pesi ?? List.filled(figli.length, 1 / figli.length, growable: true);

  final bool inRiga;
  final List<NodoVista> figli;
  final List<double> pesi;
}

/// Il divisore tra i figli `indice` e `indice + 1` di una divisione.
typedef Divisore = ({Divisione divisione, int indice, Rect area, double spazio});

class Disposizione {
  Disposizione() : this._(Riquadro());
  Disposizione._(this._radice) : _attivo = _riquadri(_radice).first;

  /// Spessore dei divisori e misura minima di un riquadro, in pixel logici.
  static const spessore = 5.0;
  static const minimo = Size(200, 120);

  NodoVista _radice;
  Riquadro _attivo;

  /// Il riquadro che riceve la tastiera.
  Riquadro get attivo => _attivo;
  set attivo(Riquadro r) {
    assert(riquadri.contains(r));
    _attivo = r;
  }

  List<Riquadro> get riquadri => _riquadri(_radice).toList();
  bool get divisa => _radice is Divisione;
  Set<String> get visibili => {for (final r in riquadri) ?r.scheda};

  static Iterable<Riquadro> _riquadri(NodoVista n) sync* {
    switch (n) {
      case Riquadro():
        yield n;
      case Divisione():
        yield* n.figli.expand(_riquadri);
    }
  }

  Riquadro? riquadroDi(String scheda) => riquadri.where((r) => r.scheda == scheda).firstOrNull;

  /// Porta la scheda in primo piano: dove si vede gia', altrimenti nel riquadro attivo.
  void mostra(String scheda) {
    if (riquadroDi(scheda) case final r?) {
      _attivo = r;
    } else {
      _attivo.scheda = scheda;
    }
  }

  /// Divide un riquadro a meta' e rende attivo quello nuovo.
  Riquadro dividi(Riquadro r, Lato lato, [String? scheda]) {
    assert(lato != Lato.centro);
    final nuovo = Riquadro(scheda);
    final inRiga = lato == Lato.sinistra || lato == Lato.destra;
    final prima = lato == Lato.sinistra || lato == Lato.sopra;
    final padre = _padre(r);
    if (padre != null && padre.inRiga == inRiga) {
      final i = padre.figli.indexOf(r);
      final meta = padre.pesi[i] / 2;
      padre.pesi[i] = meta;
      padre.pesi.insert(i, meta);
      padre.figli.insert(prima ? i : i + 1, nuovo);
    } else {
      _sostituisci(r, Divisione(inRiga, prima ? [nuovo, r] : [r, nuovo]));
    }
    return _attivo = nuovo;
  }

  /// Toglie un riquadro: lo spazio va al vicino, che diventa attivo se lo era quello tolto.
  /// L'unico riquadro rimasto si svuota soltanto.
  void togli(Riquadro r) {
    final padre = _padre(r);
    if (padre == null) {
      r.scheda = null;
      return;
    }
    final i = padre.figli.indexOf(r);
    final vicino = i == 0 ? 1 : i - 1;
    if (_attivo == r) {
      _attivo = i == 0 ? _riquadri(padre.figli[1]).first : _riquadri(padre.figli[vicino]).last;
    }
    padre.pesi[vicino] += padre.pesi[i];
    padre.figli.removeAt(i);
    padre.pesi.removeAt(i);
    if (padre.figli.length == 1) _sostituisci(padre, padre.figli.single);
  }

  /// La scheda si e' chiusa: se si vedeva, il suo riquadro sparisce.
  void chiusa(String scheda) {
    if (riquadroDi(scheda) case final r?) togli(r);
  }

  /// Scheda trascinata su un riquadro: su un bordo lo divide, al centro prende il suo posto
  /// (se si vedeva altrove, le due si scambiano).
  void sposta(String scheda, Riquadro su, Lato lato) {
    final da = riquadroDi(scheda);
    if (da == su) {
      _attivo = su;
      return;
    }
    if (lato == Lato.centro) {
      da?.scheda = su.scheda;
      su.scheda = scheda;
      _attivo = su;
      if (da != null && da.scheda == null) togli(da);
      return;
    }
    // Un riquadro vuoto si riempie, non si divide.
    if (su.scheda == null) return sposta(scheda, su, Lato.centro);
    dividi(su, lato, scheda);
    if (da != null) togli(da);
  }

  /// Un solo riquadro, con la scheda attiva.
  void singolo() {
    _radice = _attivo;
  }

  /// Tutte le schede affiancate in righe quasi quadrate. Entrano solo quelle che nell'area restano
  /// leggibili: l'attiva sempre, poi le altre in ordine.
  void griglia(List<String> schede, Size area) {
    if (schede.isEmpty) return;
    final attiva = _attivo.scheda ?? schede.first;
    var n = schede.length;
    while (n > 1 && !_entra(n, area)) {
      n--;
    }
    final altre = schede.where((s) => s != attiva).take(n - 1).toSet();
    final scelte = [
      for (final s in schede)
        if (s == attiva || altre.contains(s)) Riquadro(s),
    ];
    final colonne = _colonne(n);
    final righe = [for (var i = 0; i < n; i += colonne) _unisci(true, scelte.sublist(i, min(i + colonne, n)))];
    _radice = _unisci(false, righe);
    _attivo = riquadroDi(attiva)!;
  }

  static NodoVista _unisci(bool inRiga, List<NodoVista> figli) =>
      figli.length == 1 ? figli.single : Divisione(inRiga, [...figli]);

  static int _colonne(int n) => sqrt(n).ceil();

  static bool _entra(int n, Size area) {
    final colonne = _colonne(n);
    final righe = (n / colonne).ceil();
    return (area.width - spessore * (colonne - 1)) / colonne >= minimo.width &&
        (area.height - spessore * (righe - 1)) / righe >= minimo.height;
  }

  /// Se il riquadro si puo' dividere senza scendere sotto la misura minima.
  bool divisibile(Riquadro r, Lato lato, Size area) {
    final m = geometria(area).riquadri[r]!;
    return switch (lato) {
      Lato.sinistra || Lato.destra => (m.width - spessore) / 2 >= minimo.width,
      Lato.sopra || Lato.sotto => (m.height - spessore) / 2 >= minimo.height,
      Lato.centro => true,
    };
  }

  /// Posizione di ogni riquadro e di ogni divisore nell'area.
  ({Map<Riquadro, Rect> riquadri, List<Divisore> divisori}) geometria(Size area) {
    final riquadri = <Riquadro, Rect>{};
    final divisori = <Divisore>[];
    void disponi(NodoVista n, Rect r) {
      switch (n) {
        case Riquadro():
          riquadri[n] = r;
        case Divisione(:final inRiga, :final figli, :final pesi):
          final spazio = max(0.0, (inRiga ? r.width : r.height) - spessore * (figli.length - 1));
          var da = inRiga ? r.left : r.top;
          for (final (i, f) in figli.indexed) {
            final misura = spazio * pesi[i];
            disponi(
              f,
              inRiga ? Rect.fromLTWH(da, r.top, misura, r.height) : Rect.fromLTWH(r.left, da, r.width, misura),
            );
            da += misura;
            if (i == figli.length - 1) break;
            divisori.add((
              divisione: n,
              indice: i,
              area: inRiga
                  ? Rect.fromLTWH(da, r.top, spessore, r.height)
                  : Rect.fromLTWH(r.left, da, r.width, spessore),
              spazio: spazio,
            ));
            da += spessore;
          }
      }
    }

    disponi(_radice, Offset.zero & area);
    return (riquadri: riquadri, divisori: divisori);
  }

  /// Sposta un divisore di `delta` pixel; i due vicini non scendono sotto la misura minima.
  void trascina(Divisore d, double delta) {
    if (d.spazio <= 0) return;
    final (n, i) = (d.divisione, d.indice);
    final somma = n.pesi[i] + n.pesi[i + 1];
    // In uno spazio troppo stretto il minimo si riduce, altrimenti il divisore resterebbe fermo.
    final m = min((n.inRiga ? minimo.width : minimo.height) / d.spazio, somma / 2);
    n.pesi[i] = (n.pesi[i] + delta / d.spazio).clamp(m, somma - m);
    n.pesi[i + 1] = somma - n.pesi[i];
  }

  /// Riporta a meta' i due vicini di un divisore.
  void pareggia(Divisore d) {
    final p = d.divisione.pesi;
    p[d.indice] = p[d.indice + 1] = (p[d.indice] + p[d.indice + 1]) / 2;
  }

  /// Sposta da tastiera il divisore piu' vicino al riquadro attivo nella direzione della freccia.
  bool ridimensiona(Lato verso, Size area, {double passo = 24}) {
    final inRiga = verso == Lato.sinistra || verso == Lato.destra;
    NodoVista n = _attivo;
    for (Divisione? p = _padre(n); p != null; n = p, p = _padre(n)) {
      if (p.inRiga != inRiga) continue;
      final i = p.figli.indexOf(n);
      final quale = i < p.figli.length - 1 ? i : i - 1;
      final d = geometria(area).divisori.firstWhere((d) => d.divisione == p && d.indice == quale);
      trascina(d, verso == Lato.destra || verso == Lato.sotto ? passo : -passo);
      return true;
    }
    return false;
  }

  /// Il riquadro accanto a quello attivo; `null` se da quel lato non c'e' nulla.
  Riquadro? accanto(Lato verso, Size area) {
    final tutti = geometria(area).riquadri;
    final qui = tutti[_attivo]!;
    Riquadro? scelto;
    var migliore = double.infinity;
    for (final MapEntry(key: r, value: m) in tutti.entries) {
      final (distanza, comune) = switch (verso) {
        Lato.sinistra => (qui.left - m.right, min(qui.bottom, m.bottom) - max(qui.top, m.top)),
        Lato.destra => (m.left - qui.right, min(qui.bottom, m.bottom) - max(qui.top, m.top)),
        Lato.sopra => (qui.top - m.bottom, min(qui.right, m.right) - max(qui.left, m.left)),
        Lato.sotto => (m.top - qui.bottom, min(qui.right, m.right) - max(qui.left, m.left)),
        Lato.centro => (-1.0, 0.0),
      };
      if (r == _attivo || distanza < 0 || comune <= 0) continue;
      // Prima il piu' vicino, a parita' quello con il bordo in comune piu' lungo.
      final voto = distanza - comune / 1e6;
      if (voto < migliore) (scelto, migliore) = (r, voto);
    }
    return scelto;
  }

  /// Riquadro e lato sotto un punto: vicino a un bordo il lato, altrimenti il centro.
  ({Riquadro riquadro, Lato lato, Rect zona})? bersaglio(Offset p, Size area) {
    for (final MapEntry(key: r, value: m) in geometria(area).riquadri.entries) {
      if (!m.contains(p) || m.isEmpty) continue;
      final (x, y) = ((p.dx - m.left) / m.width, (p.dy - m.top) / m.height);
      final (lato, quanto) = [
        (Lato.sinistra, x),
        (Lato.destra, 1 - x),
        (Lato.sopra, y),
        (Lato.sotto, 1 - y),
      ].reduce((a, b) => b.$2 < a.$2 ? b : a);
      if (quanto > 0.3 || r.scheda == null || !divisibile(r, lato, area)) {
        return (riquadro: r, lato: Lato.centro, zona: m);
      }
      final zona = switch (lato) {
        Lato.sinistra => Rect.fromLTWH(m.left, m.top, m.width / 2, m.height),
        Lato.destra => Rect.fromLTWH(m.center.dx, m.top, m.width / 2, m.height),
        Lato.sopra => Rect.fromLTWH(m.left, m.top, m.width, m.height / 2),
        _ => Rect.fromLTWH(m.left, m.center.dy, m.width, m.height / 2),
      };
      return (riquadro: r, lato: lato, zona: zona);
    }
    return null;
  }

  Divisione? _padre(NodoVista figlio, [NodoVista? da]) {
    final n = da ?? _radice;
    if (n is! Divisione) return null;
    if (n.figli.contains(figlio)) return n;
    for (final f in n.figli) {
      if (_padre(figlio, f) case final p?) return p;
    }
    return null;
  }

  /// Mette `nuovo` al posto di `vecchio`. Una divisione dentro un'altra dello stesso verso si
  /// scioglie nel genitore, cosi' ogni divisore separa sempre due vicini diretti.
  void _sostituisci(NodoVista vecchio, NodoVista nuovo) {
    final padre = _padre(vecchio);
    if (padre == null) {
      _radice = nuovo;
      return;
    }
    final i = padre.figli.indexOf(vecchio);
    if (nuovo is Divisione && nuovo.inRiga == padre.inRiga) {
      final peso = padre.pesi[i];
      padre.figli.replaceRange(i, i + 1, nuovo.figli);
      padre.pesi.replaceRange(i, i + 1, [for (final p in nuovo.pesi) p * peso]);
    } else {
      padre.figli[i] = nuovo;
    }
  }

  /// Per `ui.json`: `nome` traduce la chiave della scheda in qualcosa che valga al prossimo avvio.
  Map<String, dynamic> toJson(String? Function(String scheda) nome) {
    Map<String, dynamic> j(NodoVista n) => switch (n) {
      Riquadro(:final scheda) => {'sessione': scheda == null ? null : nome(scheda)},
      Divisione(:final inRiga, :final figli, :final pesi) => {
        'inRiga': inRiga,
        'pesi': [for (final p in pesi) (p * 10000).round() / 10000],
        'figli': [for (final f in figli) j(f)],
      },
    };
    return j(_radice);
  }

  /// Le sessioni di una disposizione salvata, nell'ordine dei riquadri.
  static List<String> sessioni(Map<String, dynamic> json) => [
    for (final r in _riquadri(_leggi(json, (s) => s) ?? Riquadro())) ?r.scheda,
  ];

  /// La stessa disposizione salvata, con i nuovi percorsi delle sessioni; `null` se non si legge.
  static Map<String, dynamic>? rinomina(Map<String, dynamic> json, String Function(String sessione) nuovo) {
    try {
      return daJson(json, (s) => s)?.toJson(nuovo);
    } catch (_) {
      return null;
    }
  }

  /// Ricostruisce una disposizione salvata. I riquadri per cui `scheda` da' `null` si omettono;
  /// `null` se non ne resta nessuno. Lancia se il JSON non e' valido.
  static Disposizione? daJson(Map<String, dynamic> json, String? Function(String sessione) scheda) {
    final n = _leggi(json, scheda);
    return n == null ? null : Disposizione._(n);
  }

  static NodoVista? _leggi(Map<String, dynamic> j, String? Function(String) scheda) {
    if (j['figli'] case final List<dynamic> salvati) {
      final salvatiPesi = [for (final p in j['pesi'] as List<dynamic>) (p as num).toDouble()];
      if (salvatiPesi.length != salvati.length || salvatiPesi.any((p) => !(p > 0 && p.isFinite))) {
        throw const FormatException('pesi della disposizione non validi');
      }
      final figli = <NodoVista>[];
      final pesi = <double>[];
      for (final (i, f) in salvati.indexed) {
        if (_leggi(f as Map<String, dynamic>, scheda) case final n?) {
          figli.add(n);
          pesi.add(salvatiPesi[i]);
        }
      }
      if (figli.length < 2) return figli.firstOrNull;
      final somma = pesi.reduce((a, b) => a + b);
      return Divisione(j['inRiga'] as bool, figli, [for (final p in pesi) p / somma]);
    }
    final sessione = j['sessione'] as String?;
    final s = sessione == null ? null : scheda(sessione);
    return s == null ? null : Riquadro(s);
  }
}

/// Posto in cui inserire una scheda lasciata nel punto `p` della barra, dati i rettangoli delle
/// schede anche su piu' righe. Va da 0 a `schede.length`.
int postoNellaBarra(Offset p, List<Rect> schede) {
  if (schede.isEmpty) return 0;
  // La riga piu' vicina in verticale, poi la prima scheda di quella riga col centro oltre il punto.
  double distanza(Rect r) => p.dy < r.top ? r.top - p.dy : max(0, p.dy - r.bottom);
  final riga = schede.reduce((a, b) => distanza(b) < distanza(a) ? b : a).center.dy;
  var ultima = 0;
  for (final (i, r) in schede.indexed) {
    if ((r.center.dy - riga).abs() > r.height / 2) continue;
    if (p.dx < r.center.dx) return i;
    ultima = i + 1;
  }
  return ultima;
}
