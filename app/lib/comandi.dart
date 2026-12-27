// Quick Commands (R07): la barra sotto i terminali con l'insieme della scheda attiva, la scelta
// dell'insieme per una cartella o sessione e la finestra per modificare gli insiemi.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/aspetto.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/invia.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/comandi.dart';
import 'package:osf_app/linguette.dart';
import 'package:osf_app/tema.dart';

/// Proprietà dell'albero con il nome dell'insieme da mostrare.
const proprietaComandi = 'quick commands';

/// Tasti funzione usati, con Ctrl, per i primi comandi dell'insieme.
const tastiComandi = [
  LogicalKeyboardKey.f1,
  LogicalKeyboardKey.f2,
  LogicalKeyboardKey.f3,
  LogicalKeyboardKey.f4,
  LogicalKeyboardKey.f5,
  LogicalKeyboardKey.f6,
  LogicalKeyboardKey.f7,
  LogicalKeyboardKey.f8,
  LogicalKeyboardKey.f9,
  LogicalKeyboardKey.f10,
  LogicalKeyboardKey.f11,
  LogicalKeyboardKey.f12,
];

/// Destinazione di un comando: come si sceglie, come si legge sul pulsante, a quale ambito di «Invia a» equivale.
const destinazioni = {
  'attiva': (scelta: 'Solo la scheda attiva', nota: '', ambito: Ambito.una),
  'gruppo': (scelta: 'Gruppo della scheda attiva', nota: 'al gruppo', ambito: Ambito.gruppo),
  'colore': (scelta: 'Schede dello stesso colore', nota: 'al colore', ambito: Ambito.colore),
  'area': (scelta: 'Tutte quelle dell\'area', nota: 'a tutte', ambito: Ambito.tutte),
};

/// Barra con i comandi dell'insieme della scheda attiva. Alta sempre uguale: cambiando scheda i
/// terminali non cambiano misura. I comandi che non ci stanno si raggiungono con la rotella.
class BarraComandi extends StatelessWidget {
  const BarraComandi({
    super.key,
    required this.insieme,
    required this.comandi,
    required this.motivo,
    required this.scorciatoie,
    required this.onInsieme,
    required this.onComando,
    required this.onMenu,
    required this.onNuovo,
    required this.fissa,
    required this.onFissa,
    this.onCrea,
    this.onImporta,
  });

  static const altezza = 36.0;

  /// Nome dell'insieme, `null` se la scheda non ne ha uno.
  final String? insieme;

  /// `null` se l'insieme indicato non esiste più.
  final List<ComandoRapido>? comandi;

  /// Perché adesso i comandi sono spenti; `null` = accesi.
  final String? motivo;
  final bool scorciatoie;
  final ValueChanged<Offset> onInsieme;
  final ValueChanged<ComandoRapido> onComando;
  final void Function(int, Offset) onMenu;
  final VoidCallback? onNuovo;

  /// La puntina: fissata sta sotto i terminali, altrimenti si apre sopra e si richiude da sola.
  final bool fissa;
  final VoidCallback onFissa;

  /// Solo quando non c'è ancora nessun insieme: la barra, aperta dalla linguetta, dice da dove si comincia.
  final VoidCallback? onCrea;
  final VoidCallback? onImporta;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('quick-commands'),
    height: altezza,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: const BoxDecoration(
      color: Osf.pannello,
      border: Border(top: BorderSide(color: Osf.bordo)),
    ),
    child: Row(
      children: [
        Expanded(child: onCrea != null ? _inizio() : _conInsiemi()),
        Puntina(key: const Key('fissa-comandi'), fissa: fissa, premi: onFissa),
      ],
    ),
  );

  /// Scorre come i comandi: in una finestra stretta non ci sta tutto.
  Widget _inizio() => _Scorrevole(
    children: [
      const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 6),
          child: Text('Quick Commands', style: TextStyle(color: Osf.tenue, fontSize: 12.5)),
        ),
      ),
      for (final (chiave, testo, azione) in [
        ('quick-crea', 'Crea...', onCrea),
        ('quick-importa', 'Importa da Xshell...', onImporta),
      ])
        Padding(
          padding: const EdgeInsets.only(right: 5),
          child: Center(
            child: TextButton(
              key: Key(chiave),
              style: _stile(Osf.rialzato, Osf.bordoForte, Osf.testo),
              onPressed: azione,
              child: Text(testo),
            ),
          ),
        ),
      const Center(
        child: Text('Pulsanti con i comandi che usi spesso.', style: TextStyle(color: Osf.attenuato, fontSize: 12)),
      ),
    ],
  );

  Widget _conInsiemi() => Row(
    children: [
      Builder(
        builder: (ctx) => Tooltip(
          message: 'Quick Commands: scegli il gruppo di comandi per questa scheda',
          child: TextButton(
            key: const Key('quick-insieme'),
            style: _stile(Osf.bluSfondo, Osf.bordoForte, Osf.accento),
            onPressed: () {
              final r = ctx.findRenderObject()! as RenderBox;
              onInsieme(r.localToGlobal(Offset.zero));
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(insieme ?? 'Nessun gruppo', overflow: TextOverflow.ellipsis),
                ),
                const Icon(Icons.arrow_drop_up, size: 18),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(width: 6),
      Expanded(child: _comandi()),
      IconButton(
        key: const Key('quick-nuovo'),
        tooltip: 'Aggiungi un comando',
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        onPressed: onNuovo,
        icon: const Icon(Icons.add),
      ),
    ],
  );

  Widget _comandi() {
    final voci = comandi;
    if (voci == null || voci.isEmpty) {
      return Text(
        voci == null
            ? 'Il gruppo di comandi «$insieme» non esiste più: scegline un altro.'
            : insieme == null && motivo != null
            ? motivo!
            : insieme == null
            ? 'Scegli un gruppo di comandi, o impostalo su cartella o sessione in Proprietà › quick commands.'
            : 'Nessun comando: aggiungine uno con +.',
        key: const Key('quick-vuoto'),
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Osf.tenue, fontSize: 12),
      );
    }
    return _Scorrevole(
      children: [
        for (final (i, c) in voci.indexed)
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: Center(child: _pulsante(i, c)),
          ),
      ],
    );
  }

  Widget _pulsante(int i, ComandoRapido c) {
    final nota = [
      if (destinazioni[c.inviaA]?.nota case final n? when n.isNotEmpty) n,
      if (c.conferma) 'chiede',
      if (scorciatoie && i < tastiComandi.length) 'Ctrl+F${i + 1}',
    ].join(' · ');
    return GestureDetector(
      onSecondaryTapUp: (e) => onMenu(i, e.globalPosition),
      child: Tooltip(
        message: motivo ?? anteprimaComando(c.testo),
        child: TextButton(
          key: Key('quick:${c.nome}'),
          style: _stile(Osf.rialzato, c.inviaA == 'attiva' ? Osf.bordoForte : Osf.sovrascritto, Osf.testo),
          onPressed: motivo == null ? () => onComando(c) : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(c.nome),
              if (nota.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  nota,
                  style: const TextStyle(fontSize: 11, color: Osf.attenuato, fontWeight: FontWeight.w400),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static ButtonStyle _stile(Color sfondo, Color bordo, Color testo) => TextButton.styleFrom(
    backgroundColor: sfondo,
    foregroundColor: testo,
    side: BorderSide(color: bordo),
    minimumSize: const Size(0, 26),
    padding: const EdgeInsets.symmetric(horizontal: 9),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 12.5, fontWeight: FontWeight.w500),
  );
}

/// Le prime righe del testo, per il suggerimento sul pulsante.
String anteprimaComando(String testo) {
  final righe = testo.trimRight().split('\n');
  final prime = [for (final r in righe.take(8)) r.length > 100 ? '${r.substring(0, 100)}…' : r];
  return [...prime, if (righe.length > 8) '… altre ${righe.length - 8} righe'].join('\n');
}

/// Riga che scorre in orizzontale anche con la rotella verticale.
class _Scorrevole extends StatefulWidget {
  const _Scorrevole({required this.children});
  final List<Widget> children;

  @override
  State<_Scorrevole> createState() => _ScorrevoleState();
}

class _ScorrevoleState extends State<_Scorrevole> {
  final _scorri = ScrollController();

  @override
  void dispose() {
    _scorri.dispose();
    super.dispose();
  }

  void _rotella(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_scorri.hasClients) return;
    final delta = e.scrollDelta.dy != 0 ? e.scrollDelta.dy : e.scrollDelta.dx;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      final p = _scorri.position;
      _scorri.jumpTo((p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _rotella,
    child: ListView(
      key: const Key('quick-elenco'),
      controller: _scorri,
      scrollDirection: Axis.horizontal,
      children: widget.children,
    ),
  );
}

/// Sceglie l'insieme di una cartella o sessione: `valore` `null` = eredita, `''` = nessuno.
Future<SceltaAspetto?> scegliInsieme(
  BuildContext context, {
  required String titolo,
  required String? attuale,
  required List<InsiemeComandi> insiemi,
}) {
  Widget voce(BuildContext ctx, String chiave, String? valore, String testo, {String? nota}) => ListTile(
    key: Key('insieme:$chiave'),
    dense: true,
    selected: valore == attuale,
    selectedTileColor: Osf.selezione,
    selectedColor: Osf.testo,
    title: Text(testo),
    subtitle: nota == null ? null : Text(nota),
    trailing: valore == attuale ? const Icon(Icons.check, size: 16, color: Osf.accento) : null,
    onTap: () => Navigator.pop(ctx, (valore: valore)),
  );
  return showDialog<SceltaAspetto>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'scegli-insieme',
      larghezza: 420,
      altezza: 400,
      altezzaMin: 240,
      titolo: Text(titolo),
      contenuto: Material(
        type: MaterialType.transparency,
        child: ListView(
          children: [
            voce(ctx, 'eredita', null, 'Eredita dalla cartella sopra'),
            voce(ctx, 'nessuno', '', 'Nessun gruppo di comandi'),
            for (final i in insiemi) voce(ctx, 'nome:${i.nome}', i.nome, i.nome, nota: quantiComandi(i.comandi.length)),
            if (insiemi.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Non c\'è ancora un gruppo di comandi: crealo in Strumenti › Quick Commands.',
                  style: TextStyle(color: Osf.tenue),
                ),
              ),
          ],
        ),
      ),
      azioni: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla'))],
    ),
  );
}

String quantiComandi(int n) => n == 1 ? '1 comando' : '$n comandi';

/// Come si chiude la finestra degli insiemi.
enum EsitoInsiemi { annullato, salvato, importa }

/// Finestra con tutti gli insiemi. `salva` li scrive e solleva l'errore da mostrare. Si apre su
/// `insieme` e sul comando `indice`, uno nuovo con `nuovo`. «Importa da Xshell» prima salva.
Future<EsitoInsiemi> modificaInsiemi(
  BuildContext context, {
  required List<InsiemeComandi> insiemi,
  required LuoghiComandi luoghi,
  required void Function(List<InsiemeDaSalvare>) salva,
  String? insieme,
  int? indice,
  bool nuovo = false,
}) async =>
    await showDialog<EsitoInsiemi>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ModificaInsiemi(
        insiemi: insiemi,
        luoghi: luoghi,
        salva: salva,
        insieme: insieme,
        indice: indice,
        nuovo: nuovo,
      ),
    ) ??
    EsitoInsiemi.annullato;

/// Import degli insiemi di Xshell, con anteprima. Vero se è cambiato qualcosa.
Future<bool> importaComandiXshell(
  BuildContext context,
  Archivio archivio, {
  required String cartella,
  required String? percorsoArchivio,
}) async {
  final AnteprimaComandi anteprima;
  try {
    anteprima = archivio.anteprimaComandiXshell(archivio: percorsoArchivio, cartella: cartella);
  } catch (e) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testoErrore(e))));
    return false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (_) => _ImportaComandi(
          anteprima: anteprima,
          importa: (assegna) =>
              archivio.importaComandiXshell(archivio: percorsoArchivio, cartella: cartella, assegna: assegna),
        ),
      ) ??
      false;
}

class _ImportaComandi extends StatefulWidget {
  const _ImportaComandi({required this.anteprima, required this.importa});
  final AnteprimaComandi anteprima;
  final void Function(bool assegna) importa;

  @override
  State<_ImportaComandi> createState() => _ImportaComandiState();
}

class _ImportaComandiState extends State<_ImportaComandi> {
  late bool _assegna = widget.anteprima.assegnazioni.isNotEmpty;
  String? _errore;

  void _importa() {
    try {
      widget.importa(_assegna);
    } catch (e) {
      return setState(() => _errore = testoErrore(e));
    }
    Navigator.pop(context, true);
  }

  Widget _titolo(String t) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
  );

  @override
  Widget build(BuildContext context) {
    final a = widget.anteprima;
    const piccolo = TextStyle(fontSize: 12, color: Osf.attenuato);
    return FinestraRidimensionabile(
      chiave: 'importa-comandi',
      larghezza: 600,
      altezza: 520,
      larghezzaMin: 420,
      altezzaMin: 320,
      titolo: const Text('Importa i Quick Commands di Xshell'),
      contenuto: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'I file di Xshell non vengono modificati. I testi restano in chiaro: '
              'se un comando contiene una password, toglila dopo l\'import.',
              style: TextStyle(fontSize: 12, color: Osf.tenue),
            ),
            Expanded(
              child: ListView(
                children: [
                  _titolo('Gruppi di comandi'),
                  if (a.insiemi.isEmpty) const Text('Nessun gruppo di comandi da importare.', style: piccolo),
                  for (final i in a.insiemi)
                    Text(
                      '${i.nome} · ${i.presente ? 'già presente' : quantiComandi(i.comandi.length)}: ${i.comandi.join(', ')}',
                      key: Key('importa-insieme:${i.nome}'),
                      style: const TextStyle(fontSize: 13),
                    ),
                  if (a.assegnazioni.isNotEmpty) ...[
                    CheckboxListTile(
                      key: const Key('importa-comandi:assegna'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _assegna,
                      title: const Text('Impostali dove li usa Xshell'),
                      subtitle: const Text('Sulla cartella, se tutte le sue sessioni SSH hanno lo stesso.'),
                      onChanged: (v) => setState(() => _assegna = v!),
                    ),
                    if (_assegna)
                      for (final v in a.assegnazioni) Text(v, style: piccolo),
                  ],
                  if (a.note.isNotEmpty) ...[
                    _titolo('Da controllare'),
                    for (final n in a.note) Text(n, style: piccolo),
                  ],
                ],
              ),
            ),
            if (_errore case final e?) Text(e, style: const TextStyle(color: Osf.errore)),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
        FilledButton(
          key: const Key('importa-comandi:importa'),
          onPressed: a.insiemi.any((i) => !i.presente) || _assegna ? _importa : null,
          child: const Text('Importa'),
        ),
      ],
    );
  }
}

class _Comando {
  _Comando([ComandoRapido? c])
    : nome = TextEditingController(text: c?.nome ?? ''),
      testo = TextEditingController(text: c?.testo ?? ''),
      inviaA = c?.inviaA ?? 'attiva',
      invio = c?.invio ?? true,
      conferma = c?.conferma ?? false;

  final TextEditingController nome;
  final TextEditingController testo;
  String inviaA;
  bool invio;
  bool conferma;

  ComandoRapido get dati =>
      ComandoRapido(nome: nome.text, testo: testo.text, inviaA: inviaA, invio: invio, conferma: conferma);

  void dispose() {
    nome.dispose();
    testo.dispose();
  }
}

/// Cartelle e sessioni (per percorso), gruppi di schede e aree che usano un insieme.
typedef _Uso = ({Set<String> nodi, Set<String> gruppi, Set<String> aree});

class _Insieme {
  _Insieme(
    String iniziale, {
    this.vecchio,
    Iterable<String> nodi = const [],
    Iterable<String> gruppi = const [],
    Iterable<String> aree = const [],
    List<ComandoRapido> da = const [],
  }) : uso = (nodi: {...nodi}, gruppi: {...gruppi}, aree: {...aree}),
       nome = TextEditingController(text: iniziale),
       comandi = [for (final c in da) _Comando(c)];

  final String? vecchio;
  final TextEditingController nome;
  final List<_Comando> comandi;
  final _Uso uso;

  bool get inUso => uso.nodi.isNotEmpty || uso.gruppi.isNotEmpty || uso.aree.isNotEmpty;

  void dispose() {
    nome.dispose();
    for (final c in comandi) {
      c.dispose();
    }
  }
}

class _ModificaInsiemi extends StatefulWidget {
  const _ModificaInsiemi({
    required this.insiemi,
    required this.luoghi,
    required this.salva,
    required this.insieme,
    required this.indice,
    required this.nuovo,
  });

  final List<InsiemeComandi> insiemi;
  final LuoghiComandi luoghi;
  final void Function(List<InsiemeDaSalvare>) salva;
  final String? insieme;
  final int? indice;
  final bool nuovo;

  @override
  State<_ModificaInsiemi> createState() => _ModificaInsiemiState();
}

class _ModificaInsiemiState extends State<_ModificaInsiemi> {
  late final _insiemi = [
    for (final i in widget.insiemi)
      _Insieme(i.nome, vecchio: i.nome, nodi: i.impostatoSu, gruppi: i.gruppi, aree: i.aree, da: i.comandi),
  ];

  /// Tolti dall'elenco: i campi si liberano alla chiusura, quando nessuno li mostra più.
  final _toltiInsiemi = <_Insieme>[];
  final _toltiComandi = <_Comando>[];
  _Insieme? _insieme;
  _Comando? _comando;
  String? _errore;

  @override
  void initState() {
    super.initState();
    if (_insiemi.isEmpty) _insiemi.add(_Insieme('Generale'));
    final i = _insiemi.where((i) => i.vecchio == widget.insieme).firstOrNull ?? _insiemi.first;
    if (widget.nuovo) i.comandi.add(_Comando());
    _insieme = i;
    _comando = widget.nuovo ? i.comandi.last : i.comandi.elementAtOrNull(widget.indice ?? 0);
  }

  @override
  void dispose() {
    for (final i in [..._insiemi, ..._toltiInsiemi]) {
      i.dispose();
    }
    for (final c in _toltiComandi) {
      c.dispose();
    }
    super.dispose();
  }

  void _scegli(_Insieme? i) => setState(() {
    _insieme = i;
    _comando = i?.comandi.firstOrNull;
  });

  void _nuovoInsieme() {
    final presi = {for (final i in _insiemi) i.nome.text.trim()};
    var nome = 'Nuovo gruppo';
    for (var n = 2; presi.contains(nome); n++) {
      nome = 'Nuovo gruppo ($n)';
    }
    final i = _Insieme(nome);
    _insiemi.add(i);
    _scegli(i);
  }

  void _togliInsieme(_Insieme i) {
    _insiemi.remove(i);
    _toltiInsiemi.add(i);
    _scegli(_insiemi.firstOrNull);
  }

  String _dove(_Insieme i) {
    final dove = [
      ...i.uso.nodi,
      for (final g in i.uso.gruppi) 'gruppo di schede «$g»',
      for (final a in i.uso.aree) 'area «$a»',
    ];
    if (dove.isEmpty) return 'Non si apre da solo da nessuna parte: scegli dove con «Usa in...».';
    return 'Usato in: ${dove.take(4).join(', ')}${dove.length > 4 ? ' e altri ${dove.length - 4}' : ''}.';
  }

  /// Ogni cartella, gruppo di schede o area ha un insieme solo: chi si aggiunge qui si toglie dagli altri.
  Future<void> _usaIn(_Insieme i) async {
    final altri = _insiemi.where((x) => x != i);
    Map<String, String> presi(Set<String> Function(_Uso) quali) => {
      for (final x in altri)
        for (final d in quali(x.uso)) d: x.nome.text,
    };
    final scelti = await showDialog<_Uso>(
      context: context,
      builder: (_) => _UsaIn(
        nome: i.nome.text,
        luoghi: widget.luoghi,
        uso: i.uso,
        presi: (nodi: presi((u) => u.nodi), gruppi: presi((u) => u.gruppi), aree: presi((u) => u.aree)),
      ),
    );
    if (scelti == null || !mounted) return;
    setState(() {
      for (final quali in [(_Uso u) => u.nodi, (_Uso u) => u.gruppi, (_Uso u) => u.aree]) {
        for (final x in altri) {
          quali(x.uso).removeAll(quali(scelti));
        }
        quali(i.uso)
          ..clear()
          ..addAll(quali(scelti));
      }
    });
  }

  void _nuovoComando(_Insieme i) => setState(() => i.comandi.add(_comando = _Comando()));

  void _togliComando(_Insieme i, _Comando c) => setState(() {
    final n = i.comandi.indexOf(c);
    i.comandi.remove(c);
    _toltiComandi.add(c);
    _comando = i.comandi.isEmpty ? null : i.comandi[n.clamp(0, i.comandi.length - 1)];
  });

  void _salva([EsitoInsiemi esito = EsitoInsiemi.salvato]) {
    // Quello proposto a finestra vuota non serve a chi importa.
    final vuoto = esito == EsitoInsiemi.importa && widget.insiemi.isEmpty;
    final insiemi = _insiemi.where((i) => !vuoto || i.comandi.isNotEmpty);
    try {
      widget.salva([
        for (final i in insiemi)
          InsiemeDaSalvare(
            vecchio: i.vecchio,
            nome: i.nome.text,
            comandi: [for (final c in i.comandi) c.dati],
            impostatoSu: [...i.uso.nodi],
            gruppi: [...i.uso.gruppi],
            aree: [...i.uso.aree],
          ),
      ]);
    } catch (e) {
      return setState(() => _errore = testoErrore(e));
    }
    Navigator.pop(context, esito);
  }

  Widget _titolo(String testo, String chiave, String tooltip, VoidCallback? aggiungi) => Row(
    children: [
      Expanded(
        child: Text(
          testo,
          style: const TextStyle(color: Osf.attenuato, fontWeight: FontWeight.w600),
        ),
      ),
      IconButton(
        key: Key(chiave),
        tooltip: tooltip,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        onPressed: aggiungi,
        icon: const Icon(Icons.add),
      ),
    ],
  );

  Widget _riga(Key chiave, TextEditingController nome, String vuoto, bool scelta, VoidCallback onTap) =>
      ListenableBuilder(
        key: chiave,
        listenable: nome,
        builder: (_, _) => ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          selected: scelta,
          selectedTileColor: Osf.selezione,
          selectedColor: Osf.testo,
          title: Text(nome.text.trim().isEmpty ? vuoto : nome.text, overflow: TextOverflow.ellipsis),
          onTap: onTap,
        ),
      );

  Widget _colonnaInsiemi() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _titolo('Gruppi di comandi', 'insiemi:nuovo', 'Nuovo gruppo', _nuovoInsieme),
      Expanded(
        child: ListView(
          children: [
            for (final i in _insiemi)
              _riga(Key('insiemi:${i.nome.text}'), i.nome, 'Senza nome', i == _insieme, () => _scegli(i)),
          ],
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: 'Prima salva le modifiche di questa finestra',
          child: TextButton(
            key: const Key('insiemi:importa'),
            onPressed: () => _salva(EsitoInsiemi.importa),
            child: const Text('Importa da Xshell'),
          ),
        ),
      ),
    ],
  );

  Widget _colonnaComandi(_Insieme i) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 6),
      TextField(
        key: const Key('insieme:nome'),
        controller: i.nome,
        inputFormatters: [LengthLimitingTextInputFormatter(nomeMax)],
        decoration: const InputDecoration(labelText: 'Nome del gruppo di comandi'),
      ),
      const SizedBox(height: 4),
      _titolo('Comandi', 'comandi:nuovo', 'Nuovo comando', () => _nuovoComando(i)),
      Expanded(
        child: i.comandi.isEmpty
            ? const Text('Nessun comando', style: TextStyle(color: Osf.tenue))
            : ReorderableListView(
                buildDefaultDragHandles: false,
                onReorderItem: (da, a) => setState(() => i.comandi.insert(a, i.comandi.removeAt(da))),
                children: [
                  for (final (n, c) in i.comandi.indexed)
                    ReorderableDragStartListener(
                      key: ObjectKey(c),
                      index: n,
                      child: _riga(
                        Key('comandi:$n'),
                        c.nome,
                        'Nuovo comando',
                        c == _comando,
                        () => setState(() => _comando = c),
                      ),
                    ),
                ],
              ),
      ),
      Text(
        _dove(i),
        key: const Key('insieme:uso'),
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Osf.tenue, fontSize: 12),
      ),
      Wrap(
        children: [
          TextButton(key: const Key('insieme:usa-in'), onPressed: () => _usaIn(i), child: const Text('Usa in...')),
          Tooltip(
            message: i.inUso ? 'È in uso: prima toglilo da «Usa in...»' : '',
            child: TextButton(
              key: const Key('insieme:elimina'),
              onPressed: i.inUso ? null : () => _togliInsieme(i),
              child: const Text('Elimina gruppo'),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _campi(_Insieme i, _Comando c) => ListView(
    key: ObjectKey(c),
    children: [
      const SizedBox(height: 6),
      TextField(
        key: const Key('comando:nome'),
        controller: c.nome,
        autofocus: true,
        inputFormatters: [LengthLimitingTextInputFormatter(nomeMax)],
        decoration: const InputDecoration(labelText: 'Nome'),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('comando:testo'),
        controller: c.testo,
        minLines: 4,
        maxLines: 10,
        style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
        decoration: const InputDecoration(labelText: 'Testo da inviare, anche su più righe', alignLabelWithHint: true),
      ),
      const SizedBox(height: 6),
      const Text(
        'Il testo resta in chiaro sul disco: non scrivere password.',
        style: TextStyle(color: Osf.sovrascritto, fontSize: 12),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: const Key('comando:invia-a'),
        initialValue: c.inviaA,
        isExpanded: true,
        style: const TextStyle(fontFamily: Osf.ui, fontSize: 13, color: Osf.testo),
        decoration: const InputDecoration(labelText: 'Invia a'),
        items: [
          for (final MapEntry(:key, :value) in destinazioni.entries)
            DropdownMenuItem(value: key, child: Text(value.scelta)),
        ],
        onChanged: (v) => setState(() => c.inviaA = v!),
      ),
      const SizedBox(height: 4),
      _spunta('comando:invio', 'Premi Invio alla fine', c.invio, (v) => c.invio = v),
      _spunta('comando:conferma', 'Chiedi conferma ogni volta', c.conferma, (v) => c.conferma = v),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const Key('comando:elimina'),
          onPressed: () => _togliComando(i, c),
          child: const Text('Elimina comando'),
        ),
      ),
    ],
  );

  Widget _spunta(String chiave, String testo, bool valore, ValueChanged<bool> cambia) => CheckboxListTile(
    key: Key(chiave),
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    value: valore,
    title: Text(testo),
    onChanged: (v) => setState(() => cambia(v!)),
  );

  @override
  Widget build(BuildContext context) {
    final (i, c) = (_insieme, _comando);
    const riga = VerticalDivider(width: 21);
    return FinestraRidimensionabile(
      chiave: 'quick-commands',
      larghezza: 900,
      altezza: 600,
      larghezzaMin: 660,
      altezzaMin: 420,
      titolo: const Text('Quick Commands'),
      contenuto: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 160, child: _colonnaInsiemi()),
                  riga,
                  SizedBox(width: 230, child: i == null ? null : _colonnaComandi(i)),
                  riga,
                  Expanded(child: i == null || c == null ? const SizedBox() : _campi(i, c)),
                ],
              ),
            ),
            if (_errore case final e?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  e,
                  key: const Key('insiemi:errore'),
                  style: const TextStyle(color: Osf.errore),
                ),
              ),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
        FilledButton(key: const Key('insiemi:salva'), onPressed: () => _salva(), child: const Text('Salva')),
      ],
    );
  }
}

/// Dove si può usare un insieme: percorsi delle cartelle, gruppi di schede e aree che ci sono.
typedef LuoghiComandi = ({List<String> nodi, List<String> gruppi, List<String> aree});

class _UsaIn extends StatefulWidget {
  const _UsaIn({required this.nome, required this.luoghi, required this.uso, required this.presi});

  final String nome;
  final LuoghiComandi luoghi;
  final _Uso uso;

  /// Chi usa già un altro insieme, e quale.
  final ({Map<String, String> nodi, Map<String, String> gruppi, Map<String, String> aree}) presi;

  @override
  State<_UsaIn> createState() => _UsaInState();
}

class _UsaInState extends State<_UsaIn> {
  late final _Uso _scelti = (nodi: {...widget.uso.nodi}, gruppi: {...widget.uso.gruppi}, aree: {...widget.uso.aree});
  var _filtro = '';

  /// Anche ciò che non c'è più, o le singole sessioni: se è scelto si deve poter togliere.
  List<Widget> _sezione(
    String titolo,
    String chiave,
    List<String> ci,
    Set<String> scelti,
    Set<String> prima,
    Map<String, String> presi,
    String vuoto,
  ) {
    final voci = {...ci, ...prima}.where((v) => v.toLowerCase().contains(_filtro)).toList();
    return [
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 2),
        child: Text(
          titolo,
          style: const TextStyle(color: Osf.attenuato, fontWeight: FontWeight.w600),
        ),
      ),
      if (voci.isEmpty)
        Text(_filtro.isEmpty ? vuoto : 'Nessun risultato.', style: const TextStyle(color: Osf.tenue, fontSize: 12)),
      for (final v in voci)
        CheckboxListTile(
          key: Key('usa-in:$chiave:$v'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: scelti.contains(v),
          title: Text(v),
          subtitle: switch (presi[v]) {
            final altro? => Text(scelti.contains(v) ? 'Prende il posto di «$altro»' : 'Ora usa «$altro»'),
            null => null,
          },
          onChanged: (si) => setState(() => si! ? scelti.add(v) : scelti.remove(v)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final (l, u, p) = (widget.luoghi, widget.uso, widget.presi);
    return FinestraRidimensionabile(
      chiave: 'usa-comandi-in',
      larghezza: 480,
      altezza: 560,
      larghezzaMin: 360,
      altezzaMin: 320,
      titolo: Text('Usa «${widget.nome}» in'),
      contenuto: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Se una scheda ne ha più d\'uno vince quello scelto a mano nella barra, poi il gruppo di schede, '
              'la sessione o la cartella, e per ultima l\'area.',
              style: TextStyle(color: Osf.tenue, fontSize: 12),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('usa-in:cerca'),
              decoration: const InputDecoration(labelText: 'Cerca', prefixIcon: Icon(Icons.search, size: 16)),
              onChanged: (v) => setState(() => _filtro = v.trim().toLowerCase()),
            ),
            Expanded(
              child: ListView(
                children: [
                  ..._sezione('Aree', 'area', l.aree, _scelti.aree, u.aree, p.aree, 'Nessuna area.'),
                  ..._sezione(
                    'Gruppi di schede',
                    'gruppo',
                    l.gruppi,
                    _scelti.gruppi,
                    u.gruppi,
                    p.gruppi,
                    'Nessuno: si creano con il tasto destro su una scheda.',
                  ),
                  ..._sezione(
                    'Cartelle, con tutto ciò che contengono',
                    'nodo',
                    l.nodi,
                    _scelti.nodi,
                    u.nodi,
                    p.nodi,
                    'Nessuna cartella.',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
        FilledButton(
          key: const Key('usa-in:ok'),
          onPressed: () => Navigator.pop(context, _scelti),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
