// Nome, colore e gruppo delle schede (R13): tinte, raggruppamento nella barra e finestre di scelta.
// Colore e gruppo si ereditano dall'albero come le altre proprietà; una scheda può averne di suoi.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Le tinte dei colori ammessi dal core (`dati::COLORI`), leggibili sul tema scuro.
const tinte = {
  'rosso': Color(0xFFF85149),
  'arancio': Color(0xFFF0883E),
  'giallo': Color(0xFFE3B341),
  'verde': Color(0xFF3FB950),
  'turchese': Color(0xFF39C5CF),
  'blu': Color(0xFF58A6FF),
  'viola': Color(0xFFC39BFF),
  'rosa': Color(0xFFF778BA),
};

/// Proprietà dell'albero che riguardano le schede e non la connessione.
const proprietaScheda = {'colore', 'gruppo', 'area', proprietaBlocco, proprietaAi, proprietaStato, 'quick commands'};

/// Proprietà che dice se una sessione, o una cartella con il contenuto, si può collegare.
const proprietaStato = 'stato';

bool disattivata(VoceAlbero? v) =>
    v?.proprieta.any((p) => p.nome == proprietaStato && p.valore == 'disattivato') ?? false;

/// Lunghezza massima del nome di un gruppo, di un'area o di una scheda, come nel core.
const nomeMax = 40;

/// Le schede con quelle dello stesso gruppo una accanto all'altra: ogni gruppo sta dove si trova la
/// sua prima scheda, le altre conservano l'ordine.
List<T> affiancaGruppi<T>(List<T> schede, String? Function(T) gruppo) {
  final perGruppo = <String, List<T>>{};
  for (final s in schede) {
    if (gruppo(s) case final g?) (perGruppo[g] ??= []).add(s);
  }
  return [
    for (final s in schede)
      if (gruppo(s) case final g?) ...?perGruppo.remove(g) else s,
  ];
}

/// `null` = eredita, `''` = nessuno, altrimenti il valore.
typedef SceltaAspetto = ({String? valore});

/// Quadratino con la tinta; barrato se `nome` non ne ha una.
class Campione extends StatelessWidget {
  const Campione(this.nome, {super.key, this.lato = 14});
  final String? nome;
  final double lato;

  @override
  Widget build(BuildContext context) => tinte[nome] == null
      ? Icon(Icons.block, size: lato, color: Osf.tenue)
      : Container(
          width: lato,
          height: lato,
          decoration: BoxDecoration(color: tinte[nome], borderRadius: BorderRadius.circular(3)),
        );
}

/// Sceglie un colore con un clic. `eredita` descrive cosa vale senza una scelta propria.
Future<SceltaAspetto?> scegliColore(
  BuildContext context, {
  required String titolo,
  required String eredita,
  required String? attuale,
}) {
  Widget voce(BuildContext ctx, String chiave, String? valore, Widget segno, String testo) => ListTile(
    key: Key('colore:$chiave'),
    dense: true,
    selected: valore == attuale,
    selectedTileColor: Osf.selezione,
    leading: SizedBox(width: 18, child: Center(child: segno)),
    title: Text(testo),
    trailing: valore == attuale ? const Icon(Icons.check, size: 16, color: Osf.accento) : null,
    onTap: () => Navigator.pop(ctx, (valore: valore)),
  );
  return showDialog<SceltaAspetto>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'scegli-colore',
      larghezza: 380,
      altezza: 520,
      larghezzaMin: 300,
      altezzaMin: 260,
      titolo: Text(titolo),
      contenuto: Material(
        type: MaterialType.transparency,
        child: ListView(
          children: [
            voce(ctx, 'eredita', null, const Icon(Icons.subdirectory_arrow_right, size: 16), eredita),
            voce(ctx, 'nessuno', '', const Campione(null), 'Nessun colore'),
            for (final c in tinte.keys) voce(ctx, c, c, Campione(c), '${c[0].toUpperCase()}${c.substring(1)}'),
          ],
        ),
      ),
      azioni: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla'))],
    ),
  );
}

/// Sceglie un gruppo tra quelli già usati o ne scrive uno nuovo.
Future<SceltaAspetto?> scegliGruppo(
  BuildContext context, {
  required String titolo,
  required String eredita,
  required String? attuale,
  required List<String> noti,
}) => showDialog<SceltaAspetto>(
  context: context,
  builder: (_) => FinestraNome(
    chiave: 'scegli-gruppo',
    titolo: titolo,
    etichetta: 'Nome del gruppo',
    iniziale: attuale ?? '',
    noti: noti,
    azioni: [
      (chiave: 'eredita', testo: eredita, valore: null),
      (chiave: 'nessuno', testo: 'Nessun gruppo', valore: ''),
    ],
  ),
);

/// Chiede il nome di un gruppo nuovo per una sola scheda.
Future<SceltaAspetto?> nuovoGruppo(BuildContext context, {required String titolo}) => showDialog<SceltaAspetto>(
  context: context,
  builder: (_) => FinestraNome(
    chiave: 'nuovo-gruppo',
    titolo: titolo,
    etichetta: 'Nome del gruppo',
    iniziale: '',
    noti: const [],
    azioni: const [],
  ),
);

/// Nome di una scheda. `valore` `null` = quello della sessione.
Future<SceltaAspetto?> chiediNome(BuildContext context, {required String attuale, required String sessione}) =>
    showDialog<SceltaAspetto>(
      context: context,
      builder: (_) => FinestraNome(
        chiave: 'nome-scheda',
        titolo: 'Nome della scheda',
        etichetta: 'Nome',
        iniziale: attuale,
        noti: const [],
        azioni: [(chiave: 'eredita', testo: 'Come la sessione: $sessione', valore: null)],
      ),
    );

/// Un nome da scrivere, o da scegliere tra quelli `noti` e le `azioni`.
class FinestraNome extends StatefulWidget {
  const FinestraNome({
    super.key,
    required this.chiave,
    required this.titolo,
    required this.etichetta,
    required this.iniziale,
    required this.noti,
    required this.azioni,
  });

  final String chiave;
  final String titolo;
  final String etichetta;
  final String iniziale;
  final List<String> noti;
  final List<({String chiave, String testo, String? valore})> azioni;

  @override
  State<FinestraNome> createState() => FinestraNomeState();
}

class FinestraNomeState extends State<FinestraNome> {
  late final _campo = TextEditingController(text: widget.iniziale)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.iniziale.length);

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  void _conferma() {
    final nome = _campo.text.trim();
    if (nome.isNotEmpty) Navigator.pop(context, (valore: nome));
  }

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: widget.chiave,
    larghezza: 420,
    altezza: widget.noti.isEmpty ? 270 : 420,
    larghezzaMin: 320,
    altezzaMin: 240,
    titolo: Text(widget.titolo),
    contenuto: Material(
      type: MaterialType.transparency,
      child: ListView(
        children: [
          const SizedBox(height: 6),
          TextField(
            key: const Key('campo-nome'),
            controller: _campo,
            autofocus: true,
            inputFormatters: [LengthLimitingTextInputFormatter(nomeMax)],
            decoration: InputDecoration(labelText: widget.etichetta),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _conferma(),
          ),
          const SizedBox(height: 8),
          for (final a in widget.azioni)
            ListTile(
              key: Key('nome:${a.chiave}'),
              dense: true,
              leading: Icon(a.valore == null ? Icons.subdirectory_arrow_right : Icons.block, size: 16),
              title: Text(a.testo),
              onTap: () => Navigator.pop(context, (valore: a.valore)),
            ),
          for (final n in widget.noti)
            ListTile(
              key: Key('noto:$n'),
              dense: true,
              leading: const Icon(Icons.folder_copy_outlined, size: 16),
              title: Text(n),
              selected: n == widget.iniziale,
              onTap: () => Navigator.pop(context, (valore: n)),
            ),
        ],
      ),
    ),
    azioni: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
      FilledButton(
        key: const Key('conferma-nome'),
        onPressed: _campo.text.trim().isEmpty ? null : _conferma,
        child: const Text('Conferma'),
      ),
    ],
  );
}

/// Etichetta di un gruppo nella barra delle schede: un clic lo comprime o lo riapre.
class EtichettaGruppo extends StatelessWidget {
  const EtichettaGruppo({
    super.key,
    required this.nome,
    required this.colore,
    required this.quante,
    required this.compresso,
    required this.attiva,
    required this.bloccato,
    required this.onTap,
    required this.onMenu,
  });

  final String nome;
  final String? colore;
  final int quante;
  final bool compresso;

  /// La scheda attiva, se sta nel gruppo compresso: nella barra lo dice solo l'etichetta.
  final String? attiva;

  /// Tutte le schede del gruppo sono bloccate.
  final bool bloccato;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final tinta = tinte[colore] ?? Osf.attenuato;
    return Tooltip(
      message: compresso
          ? 'Mostra le schede del gruppo${attiva == null ? '' : ' · davanti c\'è $attiva'}'
          : 'Comprimi il gruppo',
      child: InkWell(
        onTap: onTap,
        onSecondaryTapUp: (e) => onMenu(e.globalPosition),
        child: SizedBox(
          height: 34,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Center(
              widthFactor: 1,
              child: Container(
                padding: const EdgeInsets.fromLTRB(4, 2, 8, 2),
                decoration: BoxDecoration(
                  color: tinta.withValues(alpha: attiva == null ? 0.18 : 0.38),
                  border: Border.all(color: attiva == null ? tinta.withValues(alpha: 0.7) : Osf.accento),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(compresso ? Icons.chevron_right : Icons.expand_more, size: 14, color: tinta),
                    const SizedBox(width: 2),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Text(
                        nome,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tinta),
                      ),
                    ),
                    if (compresso) Text(' · $quante', style: TextStyle(fontSize: 12, color: tinta)),
                    if (attiva case final scheda?)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Text(
                          '  $scheda',
                          key: Key('gruppo-attiva:$nome'),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: Osf.testo),
                        ),
                      ),
                    if (bloccato)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Icon(Icons.lock_outline, key: Key('gruppo-bloccato:$nome'), size: 12, color: tinta),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Riga di una [VoceTendina]; senza `valore` non si può scegliere.
class RigaTendina<T> {
  const RigaTendina(this.chiave, this.testo, {this.valore, this.scelta = false, this.segno, this.stacco = false});
  final String chiave;
  final String testo;
  final T? valore;
  final bool scelta;
  final Widget? segno;

  /// Una linea la separa dalle righe sopra.
  final bool stacco;
}

/// Il valore di adesso, a destra del testo di una [VoceTendina].
class SegnoTendina extends StatelessWidget {
  const SegnoTendina(this.testo, {super.key});
  final String testo;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 110),
    child: Text(
      testo,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Osf.tenue, fontSize: 12),
    ),
  );
}

/// Voce di un menu del tasto destro con la freccia a destra: apre lì accanto le sue righe, e un clic
/// su una chiude tutto e restituisce il suo valore.
class VoceTendina<T> extends PopupMenuEntry<T> {
  const VoceTendina({
    super.key,
    required this.testo,
    required this.righe,
    this.segno,
    this.larghezza = 260,
    this.height = kMinInteractiveDimension,
  });

  final String testo;
  final List<RigaTendina<T>> righe;

  /// Cosa vale adesso, a destra del testo.
  final Widget? segno;
  final double larghezza;

  @override
  final double height;

  @override
  bool represents(T? value) => false;

  @override
  State<VoceTendina<T>> createState() => _VoceTendinaState<T>();
}

/// Voce «Colore»: `attuale` è la scelta propria (`null` = eredita, `''` = nessuno), `effettivo` ciò
/// che si vede adesso.
VoceTendina<T> voceColore<T>({
  Key? key,
  required String eredita,
  required String? attuale,
  required String? effettivo,
  required T Function(SceltaAspetto scelta) valore,
  required double height,
}) {
  RigaTendina<T> riga(String chiave, String? colore, Widget segno, String testo) =>
      RigaTendina('colore:$chiave', testo, valore: valore((valore: colore)), scelta: colore == attuale, segno: segno);
  return VoceTendina(
    key: key,
    testo: 'Colore',
    height: height,
    segno: effettivo == null ? null : Campione(effettivo, lato: 12),
    righe: [
      riga('eredita', null, const Icon(Icons.subdirectory_arrow_right, size: 16), eredita),
      riga('nessuno', '', const Campione(null), 'Nessun colore'),
      for (final c in tinte.keys) riga(c, c, Campione(c), '${c[0].toUpperCase()}${c.substring(1)}'),
    ],
  );
}

class _VoceTendinaState<T> extends State<VoceTendina<T>> {
  double get _larghezza => widget.larghezza;
  final _menu = MenuController();
  final _fuoco = FocusNode(debugLabel: 'voce con tendina');
  Offset _scarto = Offset.zero;

  @override
  void dispose() {
    _fuoco.dispose();
    super.dispose();
  }

  void _apri() {
    final voce = context.findRenderObject()! as RenderBox;
    final destra = voce.localToGlobal(Offset(voce.size.width, 0)).dx;
    // Senza spazio a destra la tendina va a sinistra, per non coprire il menu.
    final entra = destra + _larghezza <= MediaQuery.sizeOf(context).width;
    setState(() => _scarto = Offset(entra ? 0 : -voce.size.width - _larghezza, -8));
    _menu.open();
  }

  Widget _riga(RigaTendina<T> r) => MenuItemButton(
    key: Key(r.chiave),
    autofocus: r.scelta,
    leadingIcon: SizedBox(width: 18, child: Center(child: r.segno)),
    trailingIcon: r.scelta ? const Icon(Icons.check, size: 16, color: Osf.accento) : null,
    onPressed: r.valore == null ? null : () => Navigator.pop(context, r.valore),
    child: SizedBox(
      width: _larghezza - 90,
      child: Text(r.testo, overflow: TextOverflow.ellipsis),
    ),
  );

  @override
  Widget build(BuildContext context) => MenuAnchor(
    controller: _menu,
    childFocusNode: _fuoco,
    alignmentOffset: _scarto,
    style: MenuStyle(
      alignment: AlignmentDirectional.topEnd,
      minimumSize: WidgetStatePropertyAll(Size(_larghezza, 0)),
      maximumSize: WidgetStatePropertyAll(Size(_larghezza, double.infinity)),
      side: const WidgetStatePropertyAll(BorderSide(color: Osf.bordoMenu)),
    ),
    onOpen: () => setState(() {}),
    onClose: () {
      if (mounted) setState(() {});
    },
    menuChildren: [
      for (final r in widget.righe) ...[if (r.stacco) const Divider(height: 9), _riga(r)],
    ],
    child: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.arrowRight): _apri},
      child: InkWell(
        focusNode: _fuoco,
        onTap: () => _menu.isOpen ? _menu.close() : _apri(),
        child: Container(
          height: widget.height,
          color: _menu.isOpen ? Osf.hover : null,
          padding: const EdgeInsetsDirectional.only(start: 12, end: 6),
          child: Row(
            children: [
              Expanded(child: Text(widget.testo, style: stileCarattere(caratteri.value.menu))),
              ?widget.segno,
              const SizedBox(width: 8),
              const Icon(Icons.arrow_right, size: 20, color: Osf.attenuato),
            ],
          ),
        ),
      ),
    ),
  );
}
