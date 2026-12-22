// Finestra di dialogo ridimensionabile, riusata da tutti i dialoghi dell'app.
// Si trascina dai bordi e dagli angoli, ha una dimensione minima, il contenuto riempie lo spazio
// e l'ultima dimensione di ogni finestra si ricorda in finestre.json accanto all'archivio.
//
// Flutter non ha un dialogo ridimensionabile: il trascinamento è costruito qui con dei Listener
// sui bordi. Le dimensioni sono solo geometria dell'interfaccia, nessun dato riservato.

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Memoria delle dimensioni delle finestre, in finestre.json accanto all'archivio.
class MemoriaFinestre {
  MemoriaFinestre._();
  static final MemoriaFinestre istanza = MemoriaFinestre._();

  String? _file;
  Map<String, Size> _dim = {};

  /// Inizializza con lo stesso percorso usato per l'archivio (null = predefinito).
  void inizializza(String? percorsoArchivio) {
    try {
      final archivio = percorsoArchivioLocale(percorso: percorsoArchivio);
      _file = '${File(archivio).parent.path}${Platform.pathSeparator}finestre.json';
      final f = File(_file!);
      if (f.existsSync()) {
        final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        _dim = {
          for (final e in m.entries)
            if (e.value case {'w': final num w, 'h': final num h}) e.key: Size(w.toDouble(), h.toDouble()),
        };
      }
    } catch (_) {
      _file = null;
      _dim = {};
    }
  }

  Size? dimensione(String chiave) => _dim[chiave];

  void salva(String chiave, Size dim) {
    _dim[chiave] = dim;
    final f = _file;
    if (f == null) return;
    try {
      final m = {
        for (final e in _dim.entries) e.key: {'w': e.value.width.round(), 'h': e.value.height.round()},
      };
      File(f).writeAsStringSync(jsonEncode(m));
    } catch (_) {}
  }
}

class FinestraRidimensionabile extends StatefulWidget {
  const FinestraRidimensionabile({
    super.key,
    required this.chiave,
    required this.titolo,
    required this.contenuto,
    this.azioni = const [],
    this.larghezza = 460,
    this.altezza = 360,
    this.larghezzaMin = 320,
    this.altezzaMin = 220,
  });

  /// Identificatore per ricordare la dimensione (una voce per tipo di finestra).
  final String chiave;
  final Widget titolo;
  final Widget contenuto;
  final List<Widget> azioni;
  final double larghezza;
  final double altezza;
  final double larghezzaMin;
  final double altezzaMin;

  @override
  State<FinestraRidimensionabile> createState() => _FinestraRidimensionabileState();
}

class _FinestraRidimensionabileState extends State<FinestraRidimensionabile> {
  late Size _dim;

  @override
  void initState() {
    super.initState();
    final salvata = MemoriaFinestre.istanza.dimensione(widget.chiave);
    _dim = salvata ?? Size(widget.larghezza, widget.altezza);
  }

  void _ridimensiona(
    Offset delta, {
    required bool destra,
    required bool basso,
    required bool sinistra,
    required bool alto,
  }) {
    final schermo = MediaQuery.of(context).size;
    var w = _dim.width;
    var h = _dim.height;
    if (destra) w += delta.dx;
    if (sinistra) w -= delta.dx;
    if (basso) h += delta.dy;
    if (alto) h -= delta.dy;
    setState(() {
      _dim = Size(w.clamp(widget.larghezzaMin, schermo.width - 48), h.clamp(widget.altezzaMin, schermo.height - 48));
    });
  }

  void _fine() => MemoriaFinestre.istanza.salva(widget.chiave, _dim);

  Widget _bordo({
    required Key chiave,
    required MouseCursor cursore,
    required bool destra,
    required bool basso,
    required bool sinistra,
    required bool alto,
    double? larghezza,
    double? altezza,
  }) {
    return MouseRegion(
      cursor: cursore,
      child: GestureDetector(
        key: chiave,
        behavior: HitTestBehavior.opaque,
        // Il riconoscitore di pan cattura il puntatore per tutto il trascinamento, anche fuori dai
        // bordi della zona: così la finestra segue il mouse anche con movimenti ampi.
        onPanUpdate: (e) => _ridimensiona(e.delta, destra: destra, basso: basso, sinistra: sinistra, alto: alto),
        onPanEnd: (_) => _fine(),
        child: SizedBox(width: larghezza, height: altezza),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const sp = 8.0; // spessore delle zone di trascinamento
    final corpo = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DefaultTextStyle.merge(
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Osf.testo),
          child: Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 10), child: widget.titolo),
        ),
        Expanded(
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: widget.contenuto),
        ),
        if (widget.azioni.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: widget.azioni),
          ),
      ],
    );

    return Center(
      child: Material(
        color: Osf.pannello,
        borderRadius: BorderRadius.circular(Osf.raggio),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          key: const Key('finestra-corpo'),
          width: _dim.width,
          height: _dim.height,
          child: Stack(
            children: [
              Padding(padding: const EdgeInsets.all(sp / 2), child: corpo),
              // Bordi
              Positioned(
                left: sp,
                right: sp,
                top: 0,
                child: _bordo(
                  chiave: const Key('ridim:alto'),
                  cursore: SystemMouseCursors.resizeUpDown,
                  destra: false,
                  basso: false,
                  sinistra: false,
                  alto: true,
                  altezza: sp,
                ),
              ),
              Positioned(
                left: sp,
                right: sp,
                bottom: 0,
                child: _bordo(
                  chiave: const Key('ridim:basso'),
                  cursore: SystemMouseCursors.resizeUpDown,
                  destra: false,
                  basso: true,
                  sinistra: false,
                  alto: false,
                  altezza: sp,
                ),
              ),
              Positioned(
                top: sp,
                bottom: sp,
                left: 0,
                child: _bordo(
                  chiave: const Key('ridim:sinistra'),
                  cursore: SystemMouseCursors.resizeLeftRight,
                  destra: false,
                  basso: false,
                  sinistra: true,
                  alto: false,
                  larghezza: sp,
                ),
              ),
              Positioned(
                top: sp,
                bottom: sp,
                right: 0,
                child: _bordo(
                  chiave: const Key('ridim:destra'),
                  cursore: SystemMouseCursors.resizeLeftRight,
                  destra: true,
                  basso: false,
                  sinistra: false,
                  alto: false,
                  larghezza: sp,
                ),
              ),
              // Angoli
              Positioned(
                right: 0,
                bottom: 0,
                child: _bordo(
                  chiave: const Key('ridim:angolo-basso-destra'),
                  cursore: SystemMouseCursors.resizeDownRight,
                  destra: true,
                  basso: true,
                  sinistra: false,
                  alto: false,
                  larghezza: sp * 2,
                  altezza: sp * 2,
                ),
              ),
              Positioned(
                left: 0,
                bottom: 0,
                child: _bordo(
                  chiave: const Key('ridim:angolo-basso-sinistra'),
                  cursore: SystemMouseCursors.resizeDownLeft,
                  destra: false,
                  basso: true,
                  sinistra: true,
                  alto: false,
                  larghezza: sp * 2,
                  altezza: sp * 2,
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: _bordo(
                  chiave: const Key('ridim:angolo-alto-destra'),
                  cursore: SystemMouseCursors.resizeUpRight,
                  destra: true,
                  basso: false,
                  sinistra: false,
                  alto: true,
                  larghezza: sp * 2,
                  altezza: sp * 2,
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                child: _bordo(
                  chiave: const Key('ridim:angolo-alto-sinistra'),
                  cursore: SystemMouseCursors.resizeUpLeft,
                  destra: false,
                  basso: false,
                  sinistra: true,
                  alto: true,
                  larghezza: sp * 2,
                  altezza: sp * 2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Apre il selettore di file di sistema per scegliere una chiave privata e riempie [campo].
/// Nessun filtro per estensione: le chiavi OpenSSH spesso non ne hanno. Annullando non cambia nulla.
Future<void> scegliFileChiave(BuildContext context, TextEditingController campo) async {
  try {
    final f = await openFile(confirmButtonText: 'Scegli');
    if (f != null) campo.text = f.path;
  } catch (_) {
    // Selettore non disponibile su questa piattaforma: si continua a scrivere a mano.
  }
}
