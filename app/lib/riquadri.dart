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

  /// Non si vede e il suo spazio va agli altri, ma tiene posto e misure per quando la scheda torna.
  bool _nascosto = false;

  /// Aperto perche' tutti gli altri sono nascosti: appena ne torna uno sparisce.
  bool _provvisorio = false;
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

/// Il divisore tra due figli vicini di una divisione: `altro` segue `indice`, a meno di riquadri nascosti in
/// mezzo. `spazio` sono i pixel di un peso intero, `misure` quelli di ogni figlio che si vede.
typedef Divisore = ({Divisione divisione, int indice, int altro, Rect area, double spazio, Map<int, double> misure});

class Disposizione {
  Disposizione() : this._(Riquadro());
  Disposizione._(this._radice) : _attivo = _riquadri(_radice).first;

  /// Spessore dei divisori e misura minima di un riquadro, in pixel logici.
  static const spessore = 5.0;
  static const minimo = Size(200, 120);

  /// Larghezza lasciata alla barra di scorrimento della griglia.
  static const barra = 12.0;

  NodoVista _radice;
  Riquadro _attivo;

  /// Il riquadro che riceve la tastiera.
  Riquadro get attivo => _attivo;
  set attivo(Riquadro r) {
    assert(riquadri.contains(r));
    _attivo = r;
  }

  List<Riquadro> get riquadri => _riquadri(_radice).toList();
  bool get divisa => riquadri.length > 1;
  Set<String> get visibili => {for (final r in riquadri) ?r.scheda};

  /// Schede tolte con [nascondi] il cui posto non c'e' piu': tornano di fianco al riquadro attivo.
  final Set<String> _senzaPosto = {};

  /// Griglia: le schede nuove si aggiungono in fondo con [accoda] e le righe si rifanno da sole. Finisce quando
  /// l'utente divide o sposta i riquadri, o ne resta uno solo.
  bool get viva => _viva;
  bool _viva = false;

  /// Se la griglia e' di un solo gruppo di schede, quale.
  String? gruppo;

  /// Nata come griglia: i riquadri non scendono sotto [_minima] e, se non ci stanno, si scorre in verticale. Resta
  /// cosi' anche dopo una modifica a mano, altrimenti si schiaccerebbero tutti insieme.
  bool _scorrevole = false;
  Size _minima = minimo;

  /// Riquadri per riga dell'ultima griglia; 0 = da rifare.
  int _colonne = 0;

  /// Quanto e' scorsa la vista, per ritrovarla tornando su quest'area.
  double scorrimento = 0;

  /// I riquadri che si vedono.
  static Iterable<Riquadro> _riquadri(NodoVista n) => _tutti(n).where((r) => !r._nascosto);

  static Iterable<Riquadro> _tutti(NodoVista n) sync* {
    switch (n) {
      case Riquadro():
        yield n;
      case Divisione():
        yield* n.figli.expand(_tutti);
    }
  }

  static bool _siVede(NodoVista n) => _riquadri(n).isNotEmpty;

  Riquadro? riquadroDi(String scheda) => riquadri.where((r) => r.scheda == scheda).firstOrNull;

  Riquadro? _nascostoDi(String scheda) => _tutti(_radice).where((r) => r._nascosto && r.scheda == scheda).firstOrNull;

  /// Porta la scheda in primo piano: dove si vede gia', dov'era se il suo riquadro e' stato nascosto,
  /// altrimenti nel riquadro attivo.
  void mostra(String scheda, [Size? area]) {
    if (riquadroDi(scheda) case final r?) {
      _attivo = r;
    } else if (!riporta(scheda, area)) {
      // Prende il posto di un'altra: da qui la disposizione e' dell'utente.
      if (_attivo.scheda != null) _viva = false;
      _attivo.scheda = scheda;
    }
  }

  /// Nasconde il riquadro di una scheda: gli altri ne prendono lo spazio, in proporzione. Il posto resta suo.
  void nascondi(String scheda) {
    final r = riquadroDi(scheda);
    if (r == null) return;
    if (r._provvisorio) {
      r.scheda = null;
      return;
    }
    final vicino = _vicino(r);
    r._nascosto = true;
    if (vicino == null) {
      _provvisorio();
    } else if (_attivo == r) {
      _attivo = vicino;
    }
  }

  /// Rimette e rende attivo il riquadro di una scheda nascosta: dov'era, con le stesse misure. Se nel frattempo la
  /// disposizione e' stata rifatta, di fianco a quello attivo; falso se non ci sta o se la scheda non era nascosta.
  bool riporta(String scheda, [Size? area]) {
    if (_nascostoDi(scheda) case final r?) {
      r._nascosto = false;
      _attivo = r;
      for (final p in riquadri.where((r) => r._provvisorio).toList()) {
        togli(p);
      }
      return true;
    }
    if (!_senzaPosto.remove(scheda) || area == null) return false;
    if (_viva) {
      accoda(scheda);
      _attivo = riquadroDi(scheda)!;
      return true;
    }
    final qui = _attivo;
    if (qui.scheda == null) return false;
    final m = geometria(area).riquadri[qui]!;
    final lato = m.width >= m.height ? Lato.destra : Lato.sotto;
    if (!divisibile(qui, lato, area)) return false;
    dividi(qui, lato, scheda);
    return true;
  }

  /// Un riquadro vuoto al posto di tutti gli altri, che sono nascosti.
  void _provvisorio() {
    final r = Riquadro().._provvisorio = true;
    _radice = Divisione(true, [_radice, r]);
    _attivo = r;
  }

  /// Il riquadro visibile che prende il posto di `r` come attivo: prima nella stessa divisione, poi piu' in fuori.
  Riquadro? _vicino(NodoVista r) {
    for (Divisione? p = _padre(r); p != null; r = p, p = _padre(p)) {
      final i = p.figli.indexOf(r);
      final prima = p.figli.take(i).expand(_riquadri).lastOrNull;
      if (prima ?? p.figli.skip(i + 1).expand(_riquadri).firstOrNull case final v?) return v;
    }
    return null;
  }

  /// Divide un riquadro a meta' e rende attivo quello nuovo.
  Riquadro dividi(Riquadro r, Lato lato, [String? scheda]) {
    assert(lato != Lato.centro);
    _viva = false;
    r._provvisorio = false;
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
    _colonne = 0;
    if (padre == null || _tutti(_radice).length == 2) _viva = _scorrevole = false;
    if (padre == null) {
      r
        ..scheda = null
        .._nascosto = false;
      _attivo = r;
      return;
    }
    if (_attivo == r) _attivo = _vicino(r) ?? r;
    final i = padre.figli.indexOf(r);
    final peso = padre.pesi[i];
    if (_siVede(r)) {
      bool siVede(int i) => _siVede(padre.figli[i]);
      final prima = [for (var j = i - 1; j >= 0; j--) j].where(siVede).firstOrNull;
      final dopo = [for (var j = i + 1; j < padre.figli.length; j++) j].where(siVede).firstOrNull;
      padre.pesi[prima ?? dopo ?? (i == 0 ? 1 : i - 1)] += peso;
    } else {
      // Uno nascosto non occupava spazio: le proporzioni degli altri restano.
      for (var j = 0; j < padre.pesi.length; j++) {
        padre.pesi[j] /= 1 - peso;
      }
    }
    padre.figli.removeAt(i);
    padre.pesi.removeAt(i);
    if (padre.figli.length == 1) _sostituisci(padre, padre.figli.single);
    if (!_siVede(_radice)) _provvisorio();
  }

  /// La scheda si e' chiusa: il suo riquadro sparisce, anche se era nascosto.
  void chiusa(String scheda) {
    _senzaPosto.remove(scheda);
    if (riquadroDi(scheda) ?? _nascostoDi(scheda) case final r?) togli(r);
  }

  /// Scheda trascinata su un riquadro: su un bordo lo divide, al centro prende il suo posto
  /// (se si vedeva altrove, le due si scambiano).
  void sposta(String scheda, Riquadro su, Lato lato) {
    // Il posto lo sceglie l'utente: quello che aveva da nascosta non serve piu'.
    _senzaPosto.remove(scheda);
    if (_nascostoDi(scheda) case final r?) togli(r);
    final da = riquadroDi(scheda);
    if (da == su) {
      _attivo = su;
      return;
    }
    if (lato == Lato.centro) {
      // Uno scambio lascia la griglia com'e'.
      if (da?.scheda == null || su.scheda == null) _viva = false;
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

  /// Un solo riquadro, con la scheda attiva. Si torna alla vista a schede: i posti si dimenticano.
  void singolo() {
    _radice = _attivo.._provvisorio = false;
    _senzaPosto.clear();
    _viva = _scorrevole = false;
  }

  /// Tutte le schede affiancate in righe quasi quadrate, o piu' larghe se cosi' si evita di scorrere.
  void griglia(List<String> schede, Size area, {String? gruppo, Size? minima}) {
    if (schede.isEmpty) return;
    final attiva = schede.contains(_attivo.scheda) ? _attivo.scheda! : schede.first;
    _senzaPosto
      ..addAll([
        for (final r in _tutti(_radice))
          if (r._nascosto) ?r.scheda,
      ])
      ..removeAll(schede);
    _radice = _unisci(false, [for (final s in schede) Riquadro(s)]);
    _attivo = riquadroDi(attiva)!;
    this.gruppo = gruppo;
    _viva = _scorrevole = schede.length > 1;
    _colonne = 0;
    adatta(area, minima ?? _minima);
  }

  /// Aggiunge una scheda in fondo alla griglia, senza cambiare il riquadro attivo.
  void accoda(String scheda) {
    assert(_viva && !contiene(scheda));
    _senzaPosto.remove(scheda);
    if (_tutti(_radice).where((r) => r.scheda == null).firstOrNull case final vuoto?) {
      vuoto
        ..scheda = scheda
        .._provvisorio = false;
    } else {
      final nuovo = Riquadro(scheda);
      _radice = switch (_radice) {
        Divisione(inRiga: false, :final figli) => Divisione(false, [...figli, nuovo]),
        final sola => Divisione(false, [sola, nuovo]),
      };
    }
    _colonne = 0;
  }

  /// Se la scheda ha un riquadro, anche nascosto.
  bool contiene(String scheda) => _tutti(_radice).any((r) => r.scheda == scheda);

  /// Prima di disegnare: rifa' le righe della griglia se sono cambiati i riquadri, o se nell'area ne sta un numero
  /// diverso per riga. Contano anche i nascosti, cosi' chi torna ritrova il suo posto.
  void adatta(Size area, Size minima) {
    _minima = minima;
    if (!_viva || area.isEmpty) return;
    final tutti = _tutti(_radice).toList();
    if (tutti.any((r) => r._provvisorio)) return;
    final colonne = _perRiga(tutti.length, area);
    if (colonne == _colonne) return;
    _colonne = colonne;
    final (vecchie, pesi) = switch (_radice) {
      Divisione(inRiga: false, :final figli, :final pesi) => (figli, pesi),
      final sola => ([sola], <double>[1]),
    };
    // Le righe rimaste uguali tengono le proporzioni date a mano.
    final righe = <NodoVista>[];
    for (var i = 0; i < tutti.length; i += colonne) {
      final suoi = tutti.sublist(i, min(i + colonne, tutti.length));
      final uguale = vecchie.where((v) {
        final prima = _tutti(v).toList();
        return prima.length == suoi.length && suoi.indexed.every((x) => prima[x.$1] == x.$2);
      }).firstOrNull;
      righe.add(uguale ?? _unisci(true, suoi));
    }
    _radice = righe.length == 1
        ? righe.single
        : Divisione(false, righe, righe.length == vecchie.length ? [...pesi] : null);
  }

  static NodoVista _unisci(bool inRiga, List<NodoVista> figli) =>
      figli.length == 1 ? figli.single : Divisione(inRiga, [...figli]);

  int _perRiga(int n, Size area) {
    int entrano(double spazio, double misura) => max(1, ((spazio + spessore) / (misura + spessore)).floor());
    final massimo = min(n, entrano(area.width, _minima.width));
    final righe = entrano(area.height, _minima.height);
    for (var c = min(sqrt(n).ceil(), massimo); c <= massimo; c++) {
      if ((n / c).ceil() <= righe) return c;
    }
    return min(n, entrano(area.width - barra, _minima.width));
  }

  /// Quanto spazio serve a un nodo perche' ogni riquadro abbia la misura minima.
  Size _serve(NodoVista n) {
    if (n is! Divisione) return _minima;
    final figli = n.figli.where(_siVede).map(_serve).toList();
    final fra = spessore * (figli.length - 1);
    double somma(double Function(Size) m) => figli.fold(fra, (t, s) => t + m(s));
    double massimo(double Function(Size) m) => figli.map(m).reduce(max);
    return n.inRiga
        ? Size(somma((s) => s.width), massimo((s) => s.height))
        : Size(massimo((s) => s.width), somma((s) => s.height));
  }

  /// Misura di tutta la disposizione vista in `area`: piu' alta se la griglia non ci sta, e allora si scorre.
  Size contenuto(Size area) {
    if (!_scorrevole || area.isEmpty) return area;
    final alta = _serve(_radice).height;
    return alta > area.height + 0.5 ? Size(max(0, area.width - barra), alta) : area;
  }

  /// Divide `spazio` secondo i pesi, senza dare a nessuno meno del suo minimo finche' c'e' posto per tutti.
  static List<double> _misure(double spazio, List<double> pesi, List<double> minimi) {
    final somma = pesi.fold(0.0, (t, p) => t + p);
    final misure = [for (final p in pesi) spazio * p / somma];
    if (minimi.fold(0.0, (t, m) => t + m) > spazio + 0.5) return misure;
    final fermi = <int>{};
    while (true) {
      final liberi = [
        for (var i = 0; i < pesi.length; i++)
          if (!fermi.contains(i)) i,
      ];
      final resto = spazio - fermi.fold(0.0, (t, i) => t + misure[i]);
      final quota = liberi.fold(0.0, (t, i) => t + pesi[i]);
      for (final i in liberi) {
        misure[i] = resto * pesi[i] / quota;
      }
      final stretti = liberi.where((i) => misure[i] < minimi[i] - 1e-6).toList();
      if (stretti.isEmpty || stretti.length == liberi.length) return misure;
      for (final i in stretti) {
        misure[i] = minimi[i];
      }
      fermi.addAll(stretti);
    }
  }

  /// Se il riquadro si puo' dividere senza scendere sotto la misura minima.
  bool divisibile(Riquadro r, Lato lato, Size area) {
    final m = geometria(area).riquadri[r]!;
    return switch (lato) {
      Lato.sinistra || Lato.destra => (m.width - spessore) / 2 >= (_scorrevole ? _minima : minimo).width,
      // Dove si scorre lo spazio sotto si allunga.
      Lato.sopra || Lato.sotto => _scorrevole || (m.height - spessore) / 2 >= minimo.height,
      Lato.centro => true,
    };
  }

  /// Posizione di ogni riquadro e di ogni divisore dentro [contenuto].
  ({Map<Riquadro, Rect> riquadri, List<Divisore> divisori}) geometria(Size area) {
    final riquadri = <Riquadro, Rect>{};
    final divisori = <Divisore>[];
    void disponi(NodoVista n, Rect r) {
      switch (n) {
        case Riquadro():
          riquadri[n] = r;
        case Divisione(:final inRiga, :final figli, :final pesi):
          final visti = [
            for (final (i, f) in figli.indexed)
              if (_siVede(f)) i,
          ];
          // I pesi dei nascosti si ripartiscono tra gli altri.
          final somma = visti.fold(0.0, (t, i) => t + pesi[i]);
          final spazio = max(0.0, (inRiga ? r.width : r.height) - spessore * (visti.length - 1)) / somma;
          final misure = _misure(
            spazio * somma,
            [for (final i in visti) pesi[i]],
            [
              for (final i in visti)
                if (!_scorrevole) 0 else inRiga ? _serve(figli[i]).width : _serve(figli[i]).height,
            ],
          );
          var da = inRiga ? r.left : r.top;
          for (final (n0, i) in visti.indexed) {
            final misura = misure[n0];
            disponi(
              figli[i],
              inRiga ? Rect.fromLTWH(da, r.top, misura, r.height) : Rect.fromLTWH(r.left, da, r.width, misura),
            );
            da += misura;
            if (n0 == visti.length - 1) break;
            divisori.add((
              divisione: n,
              indice: i,
              altro: visti[n0 + 1],
              area: inRiga
                  ? Rect.fromLTWH(da, r.top, spessore, r.height)
                  : Rect.fromLTWH(r.left, da, r.width, spessore),
              spazio: spazio,
              misure: {for (final (k, j) in visti.indexed) j: misure[k]},
            ));
            da += spessore;
          }
      }
    }

    disponi(_radice, Offset.zero & contenuto(area));
    return (riquadri: riquadri, divisori: divisori);
  }

  /// Sposta un divisore di `delta` pixel; i due vicini non scendono sotto la misura minima.
  void trascina(Divisore d, double delta) {
    if (d.spazio <= 0) return;
    final (n, i, j) = (d.divisione, d.indice, d.altro);
    _pesiVeri(d);
    final somma = n.pesi[i] + n.pesi[j];
    // In uno spazio troppo stretto il minimo si riduce, altrimenti il divisore resterebbe fermo.
    final minima = _scorrevole ? _minima : minimo;
    final m = min((n.inRiga ? minima.width : minima.height) / d.spazio, somma / 2);
    n.pesi[i] = (n.pesi[i] + delta / d.spazio).clamp(m, somma - m);
    n.pesi[j] = somma - n.pesi[i];
  }

  /// Con la misura minima un riquadro puo' essere piu' grande di quanto dice il suo peso: prima di spostare un
  /// divisore i pesi si allineano a cio' che si vede.
  void _pesiVeri(Divisore d) {
    for (final MapEntry(key: i, value: m) in d.misure.entries) {
      d.divisione.pesi[i] = m / d.spazio;
    }
  }

  /// Riporta a meta' i due vicini di un divisore.
  void pareggia(Divisore d) {
    _pesiVeri(d);
    final p = d.divisione.pesi;
    p[d.indice] = p[d.altro] = (p[d.indice] + p[d.altro]) / 2;
  }

  /// Sposta da tastiera il divisore piu' vicino al riquadro attivo nella direzione della freccia.
  bool ridimensiona(Lato verso, Size area, {double passo = 24}) {
    final inRiga = verso == Lato.sinistra || verso == Lato.destra;
    NodoVista n = _attivo;
    for (Divisione? p = _padre(n); p != null; n = p, p = _padre(n)) {
      if (p.inRiga != inRiga) continue;
      final i = p.figli.indexOf(n);
      final suoi = geometria(area).divisori.where((d) => d.divisione == p);
      final d = suoi.where((d) => d.indice == i).firstOrNull ?? suoi.where((d) => d.altro == i).firstOrNull;
      // Tutti gli altri di questa divisione sono nascosti.
      if (d == null) continue;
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

  /// Per `ui.json`: `nome` traduce la chiave della scheda in qualcosa che valga al prossimo avvio. Solo cio' che si
  /// vede.
  Map<String, dynamic> toJson(String? Function(String scheda) nome) {
    Map<String, dynamic> j(NodoVista n) => switch (n) {
      Riquadro(:final scheda) => {'sessione': scheda == null ? null : nome(scheda)},
      Divisione(:final inRiga, :final figli, :final pesi) => switch ([
        for (final (i, f) in figli.indexed)
          if (_siVede(f)) (f, pesi[i]),
      ]) {
        [(final solo, _)] => j(solo),
        final visti => {
          'inRiga': inRiga,
          'pesi': [for (final (_, p) in visti) (p / visti.fold(0.0, (t, v) => t + v.$2) * 10000).round() / 10000],
          'figli': [for (final (f, _) in visti) j(f)],
        },
      },
    };
    return {
      ...j(_radice),
      // Le versioni prima della 0.1.63 le ignorano.
      if (_scorrevole) 'scorrevole': true,
      if (_viva) 'griglia': true,
      if (_viva) 'gruppoGriglia': ?gruppo,
    };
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
    if (n == null) return null;
    final d = Disposizione._(n);
    if (n is Divisione) {
      d
        .._scorrevole = json['scorrevole'] == true
        .._viva = json['griglia'] == true
        ..gruppo = json['gruppoGriglia'] as String?;
    }
    return d;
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
