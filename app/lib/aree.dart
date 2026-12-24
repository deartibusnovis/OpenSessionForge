// Aree di lavoro (R13): il selettore sopra la barra delle schede e le finestre di scelta.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/aspetto.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vista.dart';

/// Nome della prima area, quella che c'e' anche senza crearne.
const areaIniziale = 'Principale';

/// Un'area da scegliere tra `aree` o da creare scrivendone il nome.
Future<SceltaAspetto?> chiediArea(
  BuildContext context, {
  required String titolo,
  String iniziale = '',
  List<String> aree = const [],
}) => showDialog<SceltaAspetto>(
  context: context,
  builder: (_) => FinestraNome(
    chiave: 'area-di-lavoro',
    titolo: titolo,
    etichetta: 'Nome dell\'area',
    iniziale: iniziale,
    noti: aree,
    azioni: const [],
  ),
);

/// L'area in cui si aprono una cartella o una sessione dell'albero.
Future<SceltaAspetto?> scegliAreaAlbero(
  BuildContext context, {
  required String titolo,
  required String eredita,
  required String? attuale,
  required List<String> aree,
}) => showDialog<SceltaAspetto>(
  context: context,
  builder: (_) => FinestraNome(
    chiave: 'area-di-lavoro',
    titolo: titolo,
    etichetta: 'Nome dell\'area',
    iniziale: attuale ?? '',
    noti: aree,
    azioni: [
      (chiave: 'eredita', testo: eredita, valore: null),
      (chiave: 'nessuno', testo: 'Nessuna: si apre nell\'area che si vede', valore: ''),
    ],
  ),
);

/// Voce «Area di lavoro» del tasto destro sull'albero: `attuale` è la scelta propria (`null` = eredita,
/// `''` = nessuna), `effettivo` quella che vale adesso. `nuova` è ciò che restituisce «Nuova area...».
VoceTendina<T> voceAreaAlbero<T>({
  Key? key,
  required List<String> aree,
  required String? attuale,
  required String? effettivo,
  required T Function(SceltaAspetto scelta) valore,
  required T nuova,
  required double height,
}) {
  RigaTendina<T> riga(String chiave, String? area, String testo, {Widget? segno, bool stacco = false}) => RigaTendina(
    'area-albero:$chiave',
    testo,
    valore: valore((valore: area)),
    scelta: area == attuale,
    segno: segno,
    stacco: stacco,
  );
  return VoceTendina(
    key: key,
    testo: 'Area di lavoro',
    height: height,
    larghezza: 340,
    segno: effettivo == null || effettivo.isEmpty ? null : SegnoTendina(effettivo),
    righe: [
      riga(
        'eredita',
        null,
        'Eredita dalla cartella sopra',
        segno: const Icon(Icons.subdirectory_arrow_right, size: 16),
      ),
      riga('nessuna', '', 'Nessuna: si apre nell\'area che si vede', segno: const Icon(Icons.block, size: 16)),
      for (final (i, a) in aree.indexed) riga('nome:$a', a, a, stacco: i == 0),
      RigaTendina('area-albero:nuova', 'Nuova area...', valore: nuova, stacco: true),
    ],
  );
}

/// Le aree sopra la barra delle schede. Una scheda trascinata su un'area ci si sposta.
class SelettoreAree extends StatelessWidget {
  const SelettoreAree({
    super.key,
    required this.aree,
    required this.onScegli,
    required this.onMenu,
    required this.onNuova,
    required this.onRilascio,
  });

  /// `caduta`: una connessione dell'area e' caduta mentre era nascosta. `bloccata`: lo sono tutte le sue schede.
  final List<({String nome, int schede, bool attiva, bool caduta, bool bloccata})> aree;
  final ValueChanged<int> onScegli;
  final void Function(int area, Offset dove) onMenu;
  final VoidCallback onNuova;
  final void Function(String scheda, int area) onRilascio;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: const BoxDecoration(
      color: Osf.barra,
      border: Border(bottom: BorderSide(color: Osf.bordo)),
    ),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (i, a) in aree.indexed)
          DragTarget<SchedaTrascinata>(
            onAcceptWithDetails: (e) => onRilascio(e.data.chiave, i),
            builder: (context, sopra, _) => _voce(i, a, sopra.isNotEmpty),
          ),
        IconButton(
          key: const Key('nuova-area'),
          tooltip: 'Nuova area di lavoro',
          iconSize: 15,
          constraints: const BoxConstraints.tightFor(width: 26, height: 26),
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.add),
          onPressed: onNuova,
        ),
      ],
    ),
  );

  Widget _voce(int i, ({String nome, int schede, bool attiva, bool caduta, bool bloccata}) a, bool sopra) {
    final colore = a.attiva ? Osf.testo : Osf.attenuato;
    return Material(
      color: sopra || a.attiva ? Osf.selezione : Colors.transparent,
      child: InkWell(
        key: Key('area:${a.nome}'),
        onTap: () => onScegli(i),
        onSecondaryTapUp: (e) => onMenu(i, e.globalPosition),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: sopra || a.attiva ? Osf.accento : Colors.transparent, width: 2)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  a.nome,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: colore),
                ),
              ),
              if (a.schede > 0) Text('  ${a.schede}', style: const TextStyle(fontSize: 11.5, color: Osf.tenue)),
              if (a.bloccata)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(Icons.lock_outline, key: Key('area-bloccata:${a.nome}'), size: 13, color: colore),
                ),
              if (a.caduta)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Tooltip(
                    message: 'Una connessione di quest\'area è caduta',
                    child: Icon(Icons.warning_amber, key: Key('caduta:${a.nome}'), size: 15, color: Osf.errore),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
