// I riquadri sullo schermo (R11): sessioni, divisori da trascinare, bersagli per le schede.
// Ogni sessione resta nello stesso posto dell'albero dei widget e cambia solo rettangolo: dividere,
// spostare o andare a schermo intero non tocca connessioni ne' cronologia.

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/lampo.dart';
import 'package:osf_app/riquadri.dart';
import 'package:osf_app/tema.dart';

/// La scheda che si sta trascinando.
class SchedaTrascinata {
  const SchedaTrascinata(this.chiave);
  final String chiave;
}

/// Rende `child` un appiglio per trascinare una scheda nella barra o su un riquadro.
class SchedaTrascinabile extends StatelessWidget {
  const SchedaTrascinabile({super.key, required this.chiave, required this.titolo, required this.child});

  final String chiave;
  final String titolo;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Draggable<SchedaTrascinata>(
      data: SchedaTrascinata(chiave),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      hitTestBehavior: HitTestBehavior.opaque,
      feedback: Transform.translate(
        offset: const Offset(12, 8),
        child: Material(
          color: Osf.rialzato,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: Osf.accento),
            borderRadius: BorderRadius.circular(Osf.raggio),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(titolo, style: const TextStyle(fontSize: 13)),
          ),
        ),
      ),
      child: child,
    );
  }
}

/// Contenuto di una sessione scollegata: tutto in grigio, ma ancora leggibile e copiabile.
class Spento extends StatelessWidget {
  const Spento({super.key, required this.attivo, required this.child});

  final bool attivo;
  final Widget child;

  /// Metà della luminosità, su un fondo più chiaro di quello delle sessioni collegate.
  static const _r = 0.5 * 0.2126, _g = 0.5 * 0.7152, _b = 0.5 * 0.0722, _fondo = 28.0;
  static const _grigio = ColorFilter.matrix([
    ...[_r, _g, _b, 0, _fondo],
    ...[_r, _g, _b, 0, _fondo],
    ...[_r, _g, _b, 0, _fondo],
    ...[0, 0, 0, 1, 0],
  ]);

  // Sempre nell'albero, acceso o no: così il contenuto non viene ricreato.
  @override
  Widget build(BuildContext context) => ImageFiltered(enabled: attivo, imageFilter: _grigio, child: child);
}

/// Come la pagina di una sessione disegna la sua intestazione, secondo il riquadro in cui sta.
class TestataRiquadro extends InheritedWidget {
  const TestataRiquadro({
    super.key,
    required this.attiva,
    required this.divisa,
    required this.nascosta,
    required this.spenta,
    required this.azioni,
    this.scorre = false,
    this.nome,
    this.trascina,
    required super.child,
  });

  /// Il riquadro riceve la tastiera.
  final bool attiva;

  /// Ci sono altri riquadri: intestazione bassa, evidenziata se attiva.
  final bool divisa;

  /// Schermo intero sulla sessione: niente intestazione.
  final bool nascosta;

  /// Sessione scollegata: intestazione e contenuto in grigio.
  final bool spenta;

  /// Si ridisegnano quando cambiano le loro chiavi: chi cambia aspetto deve cambiare chiave.
  final List<Widget> azioni;

  /// I riquadri non stanno tutti nella vista: Maiusc+rotella li scorre.
  final bool scorre;

  /// Nome dato alla scheda, al posto di quello della sessione.
  final String? nome;

  /// Scheda da spostare trascinando l'intestazione; `null` se le schede sono bloccate.
  final ({String chiave, String titolo})? trascina;

  static TestataRiquadro? of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<TestataRiquadro>();

  static bool spentaIn(BuildContext c) => of(c)?.spenta ?? false;

  /// Sfondo della pagina; `null` = quello del tema.
  static Color? sfondo(BuildContext c) => spentaIn(c) ? Osf.spento : null;

  /// Se la sessione puo' prendersi la tastiera: collegandosi non deve rubarla a un altro riquadro.
  static bool puoPrendereTastiera(BuildContext c) => c.getInheritedWidgetOfExactType<TestataRiquadro>()?.attiva ?? true;

  /// Tolto il blocco (R15), se la pagina `c` può prendersi la tastiera: è nel riquadro attivo e
  /// senza finestre di dialogo sopra.
  static void dopoSblocco(BuildContext c, VoidCallback prendi) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (c.mounted && puoPrendereTastiera(c) && (ModalRoute.of(c)?.isCurrent ?? true)) prendi();
  });

  @override
  bool updateShouldNotify(TestataRiquadro old) =>
      attiva != old.attiva ||
      divisa != old.divisa ||
      nascosta != old.nascosta ||
      spenta != old.spenta ||
      scorre != old.scorre ||
      !listEquals([for (final a in azioni) a.key], [for (final a in old.azioni) a.key]) ||
      nome != old.nome ||
      trascina != old.trascina;
}

/// Altezza dell'intestazione quando ci sono altri riquadri.
const altezzaTestata = 30.0;

/// Spazio fra il bordo del riquadro e i caratteri del terminale.
const margineTerminale = 6.0;

/// Riga sopra il terminale con «Connetti» o «Disconnetti»; con i passi dopo il login e' alta cosi'.
const altezzaComandi = 28.0;

/// Intestazione della pagina di una sessione; `null` a schermo intero.
PreferredSizeWidget? testataPagina(
  BuildContext context, {
  required Widget titolo,
  bool indietro = false,
  List<Widget> azioni = const [],
}) {
  final t = TestataRiquadro.of(context);
  if (t?.nascosta ?? false) return null;
  final divisa = t?.divisa ?? false;
  final spenta = t?.spenta ?? false;
  return AppBar(
    title: switch (t?.trascina) {
      null => titolo,
      // Si afferra tutta la barra, non solo le parole.
      (:final chiave, titolo: final nome) => SchedaTrascinabile(
        key: Key('trascina-riquadro:$nome'),
        chiave: chiave,
        titolo: nome,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: SizedBox(
            width: double.infinity,
            height: divisa ? altezzaTestata : 40,
            child: Align(alignment: Alignment.centerLeft, child: titolo),
          ),
        ),
      ),
    },
    automaticallyImplyLeading: indietro,
    toolbarHeight: divisa ? altezzaTestata : null,
    titleSpacing: divisa ? 10 : null,
    backgroundColor: spenta
        ? (divisa && t!.attiva ? Osf.spentoAttivo : Osf.spento)
        : (divisa && t!.attiva ? Osf.selezione : null),
    titleTextStyle: spenta ? Theme.of(context).appBarTheme.titleTextStyle?.copyWith(color: Osf.grigio) : null,
    actions: [...azioni, ...?t?.azioni],
  );
}

/// Pulsante piccolo per l'intestazione di un riquadro.
Widget pulsanteRiquadro(Key chiave, IconData icona, String aiuto, VoidCallback premi) => IconButton(
  key: chiave,
  tooltip: aiuto,
  iconSize: 15,
  constraints: const BoxConstraints.tightFor(width: 28, height: 28),
  padding: EdgeInsets.zero,
  icon: Icon(icona),
  onPressed: premi,
);

class VistaRiquadri extends StatefulWidget {
  const VistaRiquadri({
    super.key,
    required this.disposizione,
    required this.minima,
    required this.sessioni,
    required this.trascinabili,
    required this.lampo,
    required this.aSchermoIntero,
    required this.vuoto,
    required this.onAttiva,
    required this.onTogli,
    required this.onChiudi,
    required this.onSchermoIntero,
    required this.onRilascio,
    required this.onProporzioni,
    required this.onArea,
  });

  final Disposizione disposizione;

  /// Misura minima di un riquadro della griglia.
  final Size minima;

  /// Tutte le sessioni aperte, per chiave della scheda.
  /// `azioni` si aggiungono ai pulsanti dell'intestazione, per primi.
  /// `nome` solo se la scheda ne ha uno proprio, `colore` colora il bordo del riquadro, `spenta` lo ingrigisce.
  final Map<String, ({String titolo, String? nome, Color? colore, bool spenta, Widget corpo, List<Widget> azioni})>
  sessioni;

  /// Scheda raggiunta dall'elenco: il bordo del suo riquadro lampeggia con lei.
  final Lampo lampo;

  /// Un riquadro si sposta trascinandone l'intestazione.
  final bool trascinabili;

  /// Scheda che occupa da sola tutta l'area.
  final String? aSchermoIntero;

  /// Contenuto di un riquadro senza scheda.
  final Widget Function(Riquadro) vuoto;
  final ValueChanged<Riquadro> onAttiva;
  final ValueChanged<Riquadro> onTogli;

  /// Chiude la scheda con questa chiave, come la X nella barra delle schede.
  final ValueChanged<String> onChiudi;
  final ValueChanged<Riquadro> onSchermoIntero;
  final void Function(String scheda, Riquadro su, Lato lato) onRilascio;

  /// Un divisore e' stato lasciato in una posizione nuova.
  final VoidCallback onProporzioni;
  final ValueChanged<Size> onArea;

  @override
  State<VistaRiquadri> createState() => VistaRiquadriState();
}

class VistaRiquadriState extends State<VistaRiquadri> {
  /// Ultima posizione di ogni sessione: una nascosta conserva la misura, cosi' il server non
  /// riceve cambi di dimensione per una finestra che non si vede.
  final Map<String, Rect> _ultime = {};
  Rect? _zona;
  Size _area = Size.zero;

  /// I riquadri non stanno tutti nella vista.
  bool _scorre = false;
  final _scorri = ScrollController();

  /// Da fare dopo il prossimo layout: rimettere lo scorrimento di un'area, poi mostrare un riquadro.
  double? _ripristina;
  String? _daMostrare;

  @override
  void initState() {
    super.initState();
    _scorri.addListener(() {
      if (widget.aSchermoIntero == null && _ripristina == null) widget.disposizione.scorrimento = _scorri.offset;
    });
  }

  @override
  void didUpdateWidget(VistaRiquadri oldWidget) {
    super.didUpdateWidget(oldWidget);
    final uscita = oldWidget.aSchermoIntero != null && widget.aSchermoIntero == null;
    if (oldWidget.disposizione != widget.disposizione || uscita) {
      _ripristina = widget.disposizione.scorrimento;
      WidgetsBinding.instance.addPostFrameCallback((_) => _dopoLayout());
    }
  }

  @override
  void dispose() {
    _scorri.dispose();
    super.dispose();
  }

  /// Scorre fin dove il riquadro della scheda si vede per intero; se si vede gia', resta ferma.
  void portaInVista(String chiave) {
    _daMostrare = chiave;
    WidgetsBinding.instance.addPostFrameCallback((_) => _dopoLayout());
  }

  void _dopoLayout() {
    if (!mounted || !_scorri.hasClients) return;
    final p = _scorri.position;
    if (_ripristina case final v?) {
      _scorri.jumpTo(v.clamp(0, p.maxScrollExtent));
      _ripristina = null;
    }
    final m = _daMostrare == null || widget.aSchermoIntero != null
        ? null
        : widget.disposizione.geometria(_area).riquadri[widget.disposizione.riquadroDi(_daMostrare!)];
    _daMostrare = null;
    if (m == null) return;
    // Piu' alto della vista: se ne mostra l'inizio.
    final a = min(m.top, max(p.pixels, m.bottom - p.viewportDimension)).clamp(0.0, p.maxScrollExtent);
    if ((a - p.pixels).abs() < 1) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scorri.jumpTo(a);
    } else {
      _scorri.animateTo(a, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
  }

  /// Maiusc+rotella scorre la griglia ovunque si trovi il mouse. Senza Maiusc ci pensa la vista stessa, dove i
  /// terminali non se la prendono.
  void _rotella(PointerSignalEvent e) {
    if (!_scorre || e is! PointerScrollEvent || !HardwareKeyboard.instance.isShiftPressed) return;
    // Alcuni sistemi con Maiusc la danno gia' in orizzontale.
    final passo = e.scrollDelta.dy != 0 ? e.scrollDelta.dy : e.scrollDelta.dx;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) => _scorri.position.pointerScroll(passo));
  }

  /// Sopra una sessione la rotella e' sua, anche quando il terminale e' gia' in fondo: la griglia non deve partire
  /// di colpo. L'intestazione invece la lascia passare.
  void _trattieni(PointerSignalEvent e) {
    if (!_scorre || e is! PointerScrollEvent || HardwareKeyboard.instance.isShiftPressed) return;
    if (e.localPosition.dy > altezzaTestata) GestureBinding.instance.pointerSignalResolver.register(e, (_) {});
  }

  ({Riquadro riquadro, Lato lato, Rect zona})? _bersaglio(Offset globale) {
    if (widget.aSchermoIntero != null) return null;
    final p = (context.findRenderObject()! as RenderBox).globalToLocal(globale);
    return widget.disposizione.bersaglio(p + Offset(0, _scorri.hasClients ? _scorri.offset : 0), _area);
  }

  Widget _sessione(
    String chiave,
    String titolo,
    String? nome,
    bool spenta,
    Widget corpo,
    List<Widget> azioni,
    Riquadro? r,
    Rect area,
  ) {
    final intera = widget.aSchermoIntero == chiave;
    final visibile = intera || (r != null && widget.aSchermoIntero == null);
    return Positioned.fromRect(
      key: ValueKey(chiave),
      rect: area,
      child: Offstage(
        offstage: !visibile,
        child: TickerMode(
          enabled: visibile,
          child: Listener(
            onPointerDown: r == null ? null : (_) => _attiva(r),
            onPointerSignal: _trattieni,
            child: ClipRect(
              child: TestataRiquadro(
                attiva: r != null && r == widget.disposizione.attivo,
                divisa: widget.disposizione.divisa,
                nascosta: intera,
                spenta: spenta,
                scorre: _scorre && !intera,
                nome: nome,
                trascina: r != null && widget.trascinabili ? (chiave: chiave, titolo: titolo) : null,
                azioni: [
                  if (r != null) ...[
                    ...azioni,
                    pulsanteRiquadro(
                      Key('intero:$titolo'),
                      Icons.fullscreen,
                      'Schermo intero (Ctrl+Maiusc+Invio)',
                      () => widget.onSchermoIntero(r),
                    ),
                    if (widget.disposizione.divisa)
                      pulsanteRiquadro(
                        Key('togli:$titolo'),
                        Icons.remove,
                        'Nascondi il riquadro: la sessione resta collegata, un clic sulla scheda lo riporta qui',
                        () => widget.onTogli(r),
                      ),
                    pulsanteRiquadro(
                      Key('chiudi-riquadro:$titolo'),
                      Icons.close,
                      'Chiudi la sessione',
                      () => widget.onChiudi(chiave),
                    ),
                  ],
                ],
                child: corpo,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _attiva(Riquadro r) {
    if (r != widget.disposizione.attivo) widget.onAttiva(r);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.disposizione;
    return LayoutBuilder(
      builder: (context, vincoli) {
        _area = vincoli.biggest;
        widget.onArea(_area);
        d.adatta(_area, widget.minima);
        final g = d.geometria(_area);
        _ultime.removeWhere((k, _) => !widget.sessioni.containsKey(k));
        for (final MapEntry(key: r, value: m) in g.riquadri.entries) {
          if (r.scheda case final s?) _ultime[s] = m;
        }
        if (widget.aSchermoIntero case final s?) _ultime[s] = Offset.zero & _area;
        final intero = widget.aSchermoIntero != null;
        final contenuto = intero ? _area : d.contenuto(_area);
        _scorre = contenuto.height > _area.height;
        final barre = ScrollConfiguration.of(context);
        return DragTarget<SchedaTrascinata>(
          onMove: (e) {
            final b = _bersaglio(e.offset);
            final zona = b == null || b.riquadro.scheda == e.data.chiave ? null : b.zona;
            if (zona != _zona) setState(() => _zona = zona);
          },
          onLeave: (_) => setState(() => _zona = null),
          onAcceptWithDetails: (e) {
            setState(() => _zona = null);
            if (_bersaglio(e.offset) case final b?) widget.onRilascio(e.data.chiave, b.riquadro, b.lato);
          },
          // Sempre gli stessi widget, si scorra o no: cosi' le sessioni non vengono ricreate.
          builder: (context, _, _) => Listener(
            onPointerSignal: _rotella,
            child: ColoredBox(
              color: Osf.centro,
              child: Scrollbar(
                key: const Key('barra-griglia'),
                controller: _scorri,
                thumbVisibility: _scorre,
                trackVisibility: _scorre,
                child: ScrollConfiguration(
                  behavior: barre.copyWith(scrollbars: false),
                  child: SingleChildScrollView(
                    controller: _scorri,
                    physics: const ClampingScrollPhysics(),
                    child: ScrollConfiguration(
                      behavior: barre,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: SizedBox.fromSize(
                          size: contenuto,
                          child: Stack(
                            children: [
                              for (final MapEntry(key: k, value: (:titolo, :nome, colore: _, :spenta, :corpo, :azioni))
                                  in widget.sessioni.entries)
                                _sessione(
                                  k,
                                  titolo,
                                  nome,
                                  spenta,
                                  corpo,
                                  azioni,
                                  d.riquadroDi(k),
                                  _ultime[k] ?? Offset.zero & _area,
                                ),
                              for (final MapEntry(
                                    key: k,
                                    value: (:titolo, nome: _, :colore, spenta: _, corpo: _, azioni: _),
                                  )
                                  in widget.sessioni.entries)
                                if (colore != null && (intero ? widget.aSchermoIntero == k : d.riquadroDi(k) != null))
                                  Positioned.fromRect(
                                    key: ValueKey(('colore', k)),
                                    rect: _ultime[k]!,
                                    child: IgnorePointer(
                                      child: DecoratedBox(
                                        key: Key('bordo-colore:$titolo'),
                                        decoration: BoxDecoration(border: Border.all(color: colore, width: 3)),
                                      ),
                                    ),
                                  ),
                              if (!intero) ...[
                                for (final MapEntry(key: r, value: m) in g.riquadri.entries)
                                  if (r.scheda == null)
                                    Positioned.fromRect(
                                      key: ObjectKey(r),
                                      rect: m,
                                      child: Listener(onPointerDown: (_) => _attiva(r), child: widget.vuoto(r)),
                                    ),
                                for (final (i, x) in g.divisori.indexed)
                                  Positioned.fromRect(
                                    key: ValueKey(('divisore', i)),
                                    rect: x.area,
                                    child: _DivisoreTrascinabile(
                                      key: Key('divisore:$i'),
                                      inRiga: x.divisione.inRiga,
                                      quota:
                                          x.divisione.pesi[x.indice] /
                                          (x.divisione.pesi[x.indice] + x.divisione.pesi[x.altro]),
                                      onTrascina: (delta) => setState(() => d.trascina(x, delta)),
                                      onPareggia: () {
                                        setState(() => d.pareggia(x));
                                        widget.onProporzioni();
                                      },
                                      onFine: widget.onProporzioni,
                                    ),
                                  ),
                                if (d.divisa)
                                  Positioned.fromRect(
                                    // Dentro il bordo colorato, se c'e': sovrapposti, i due colori si mescolerebbero.
                                    rect: g.riquadri[d.attivo]!.deflate(
                                      widget.sessioni[d.attivo.scheda]?.colore == null ? 0 : 3,
                                    ),
                                    child: IgnorePointer(
                                      child: DecoratedBox(
                                        key: const Key('riquadro-attivo'),
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: widget.sessioni[d.attivo.scheda]?.spenta ?? false
                                                ? Osf.grigio
                                                : Osf.focus,
                                            width: 1.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                // Sopra al contenuto: il terminale non cambia misura.
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: ValueListenableBuilder(
                                      valueListenable: widget.lampo,
                                      builder: (context, l, _) =>
                                          switch (l == null ? null : g.riquadri[d.riquadroDi(l.chiave)]) {
                                            final m? => Stack(
                                              children: [
                                                Positioned.fromRect(
                                                  rect: m,
                                                  child: DecoratedBox(
                                                    key: const Key('lampo-riquadro'),
                                                    decoration: BoxDecoration(
                                                      border: Border.all(
                                                        color: Osf.accento.withValues(alpha: l!.acceso ? 1 : 0.35),
                                                        width: 4,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            null => const SizedBox.shrink(),
                                          },
                                    ),
                                  ),
                                ),
                                if (_zona case final z?)
                                  Positioned.fromRect(
                                    rect: z.deflate(3),
                                    child: IgnorePointer(
                                      child: DecoratedBox(
                                        key: const Key('zona-rilascio'),
                                        decoration: BoxDecoration(
                                          color: Osf.focus.withValues(alpha: 0.25),
                                          border: Border.all(color: Osf.accento, width: 2),
                                          borderRadius: BorderRadius.circular(Osf.raggio),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Divisore tra due riquadri: si trascina, il doppio clic lo riporta a meta'. Mentre si muove
/// mostra le proporzioni dei due vicini.
class _DivisoreTrascinabile extends StatefulWidget {
  const _DivisoreTrascinabile({
    super.key,
    required this.inRiga,
    required this.quota,
    required this.onTrascina,
    required this.onPareggia,
    required this.onFine,
  });

  final bool inRiga;
  final double quota;
  final ValueChanged<double> onTrascina;
  final VoidCallback onPareggia;
  final VoidCallback onFine;

  @override
  State<_DivisoreTrascinabile> createState() => _DivisoreTrascinabileState();
}

class _DivisoreTrascinabileState extends State<_DivisoreTrascinabile> {
  bool _sopra = false;
  bool _mosso = false;

  void _fine() {
    setState(() => _mosso = false);
    widget.onFine();
  }

  @override
  Widget build(BuildContext context) {
    final riga = widget.inRiga;
    final acceso = _sopra || _mosso;
    final primo = (widget.quota * 100).round();
    return MouseRegion(
      cursor: riga ? SystemMouseCursors.resizeColumn : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _sopra = true),
      onExit: (_) => setState(() => _sopra = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onPareggia,
        onPanStart: (_) => setState(() => _mosso = true),
        onPanUpdate: (e) => widget.onTrascina(riga ? e.delta.dx : e.delta.dy),
        onPanEnd: (_) => _fine(),
        onPanCancel: () => _mosso ? _fine() : null,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned.fill(child: ColoredBox(color: acceso ? Osf.focus : Osf.bordo)),
            if (_mosso)
              OverflowBox(
                maxWidth: 100,
                maxHeight: 40,
                child: Container(
                  key: const Key('proporzioni'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: Osf.primario, borderRadius: BorderRadius.circular(Osf.raggio)),
                  child: Text(
                    '$primo : ${100 - primo}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Barra delle schede: va a capo quando non bastano, e si riordina trascinando una scheda lungo
/// la riga o da una riga all'altra.
class BarraSchede extends StatefulWidget {
  const BarraSchede({super.key, required this.schede, required this.onSposta});

  final List<({String chiave, Widget vista})> schede;

  /// La scheda va inserita prima di quella che ora sta al posto indicato.
  final void Function(String chiave, int posto) onSposta;

  @override
  State<BarraSchede> createState() => _BarraSchedeState();
}

class _BarraSchedeState extends State<BarraSchede> {
  final _righe = GlobalKey();
  int? _posto;

  /// Posizione delle schede nella barra, nell'ordine in cui si vedono.
  List<Rect> _aree() {
    final w = _righe.currentContext!.findRenderObject()! as RenderWrap;
    return [for (final f in w.getChildrenAsList()) (f.parentData! as WrapParentData).offset & f.size];
  }

  int _postoIn(Offset globale) =>
      postoNellaBarra((_righe.currentContext!.findRenderObject()! as RenderBox).globalToLocal(globale), _aree());

  /// Il segno tra due schede: davanti a quella che si sposterebbe, o in fondo.
  Rect _segno(int posto) {
    final aree = _aree();
    final r = posto < aree.length ? aree[posto] : aree.last;
    return Rect.fromLTWH(max(0, (posto < aree.length ? r.left : r.right) - 1), r.top, 3, r.height);
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<SchedaTrascinata>(
      onMove: (e) {
        final p = _postoIn(e.offset);
        if (p != _posto) setState(() => _posto = p);
      },
      onLeave: (_) => setState(() => _posto = null),
      onAcceptWithDetails: (e) {
        setState(() => _posto = null);
        widget.onSposta(e.data.chiave, _postoIn(e.offset));
      },
      builder: (context, _, _) => Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          color: Osf.pannello,
          border: Border(bottom: BorderSide(color: Osf.bordo)),
        ),
        child: Stack(
          children: [
            Wrap(key: _righe, children: [for (final s in widget.schede) s.vista]),
            if (_posto case final p?)
              Positioned.fromRect(
                rect: _segno(p),
                child: const IgnorePointer(
                  child: ColoredBox(key: Key('segno-scheda'), color: Osf.focus),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
