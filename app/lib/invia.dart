// «Invia a» (R13): lo stesso testo a più sessioni dell'area che si vede, dal riquadro sotto i
// terminali. Chi riceve e chi resta fuori è sempre in vista; se l'elenco cambia si chiede conferma.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/aspetto.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/incolla.dart';
import 'package:osf_app/tema.dart';

/// A chi inviare. Ogni scelta riguarda solo le schede dell'area attiva.
enum Ambito { una, gruppo, colore, nome, tutte }

/// Una scheda dell'area attiva. `motivo` dice perché non può ricevere, `null` = può.
typedef Destinatario = ({String chiave, String titolo, String? colore, String? gruppo, String? motivo});

/// Testo confermato e schede (per chiave) che lo devono ricevere.
typedef Invio = ({String testo, bool conInvio, List<String> chiavi});

/// Vero se `nome` corrisponde per intero al filtro: `*` vale qualsiasi testo, `?` un carattere;
/// maiuscole e minuscole sono uguali. Un filtro vuoto non corrisponde a nulla.
bool corrisponde(String filtro, String nome) {
  final f = filtro.trim();
  if (f.isEmpty) return false;
  final schema = RegExp.escape(f).replaceAll(r'\*', '.*').replaceAll(r'\?', '.');
  return RegExp('^$schema\$', caseSensitive: false, unicode: true, dotAll: true).hasMatch(nome);
}

/// Le schede scelte da `ambito`; `valore` è la chiave, il gruppo, il colore o il filtro del nome.
List<Destinatario> scelte(List<Destinatario> schede, Ambito ambito, String? valore) => schede
    .where(
      (d) => switch (ambito) {
        Ambito.una => d.chiave == valore,
        Ambito.gruppo => valore != null && d.gruppo == valore,
        Ambito.colore => valore != null && d.colore == valore,
        Ambito.nome => corrisponde(valore ?? '', d.titolo),
        Ambito.tutte => true,
      },
    )
    .toList();

String _sessioni(int n) => n == 1 ? '1 sessione' : '$n sessioni';

/// Ciò che si sta componendo. Vive quanto l'app: chiudere il riquadro o cambiare scheda non perde
/// il testo, che non finisce mai su disco.
class Composizione {
  final testo = TextEditingController();
  final filtro = TextEditingController();
  final fuoco = FocusNode(debugLabel: 'componi');
  Ambito ambito = Ambito.una;
  String? gruppo;
  String? colore;
  bool conInvio = true;

  /// Destinatari dell'ultima conferma: finché restano questi non si richiede.
  Set<String> confermate = {};

  /// Esito dell'ultimo invio.
  String? esito;

  void dispose() {
    testo.dispose();
    filtro.dispose();
    fuoco.dispose();
  }
}

/// Riquadro sotto i terminali: testo su più righe, destinatari in vista, invio o digitazione in diretta.
class RiquadroComponi extends StatefulWidget {
  const RiquadroComponi({
    super.key,
    required this.composizione,
    required this.schede,
    required this.attiva,
    required this.area,
    required this.inDiretta,
    required this.onInvia,
    required this.onDiretta,
    required this.onFermaDiretta,
    required this.onChiudi,
  });

  final Composizione composizione;
  final List<Destinatario> schede;

  /// Chiave della scheda attiva: «Scheda attiva» segue lei.
  final String? attiva;

  /// Nome dell'area attiva, se ce n'è più di una.
  final String? area;
  final bool inDiretta;

  /// Manda il testo e dice com'è andata.
  final String Function(Invio) onInvia;
  final void Function(List<String> chiavi) onDiretta;
  final VoidCallback onFermaDiretta;
  final VoidCallback onChiudi;

  @override
  State<RiquadroComponi> createState() => _RiquadroComponiState();
}

class _RiquadroComponiState extends State<RiquadroComponi> {
  Composizione get _c => widget.composizione;
  bool _chiede = false;

  String? get _valore => switch (_c.ambito) {
    Ambito.una => widget.attiva,
    Ambito.gruppo => _c.gruppo,
    Ambito.colore => _c.colore,
    Ambito.nome => _c.filtro.text,
    Ambito.tutte => null,
  };

  bool get _selezione => _c.testo.selection.isValid && !_c.testo.selection.isCollapsed;

  /// Il testo, o la sola parte selezionata, senza l'a capo finale: l'ultimo Invio lo decide la casella.
  String get _pulito {
    final v = _c.testo.value;
    return testoDaIncollare(_selezione ? v.selection.textInside(v.text) : v.text).replaceFirst(RegExp(r'\r+$'), '');
  }

  List<Destinatario> get _ricevono => scelte(widget.schede, _c.ambito, _valore).where((d) => d.motivo == null).toList();

  void _scegli(Ambito a) => setState(() {
    final rif = widget.schede.where((d) => d.chiave == widget.attiva).firstOrNull;
    if (!widget.schede.any((d) => d.gruppo == _c.gruppo)) _c.gruppo = null;
    if (!widget.schede.any((d) => d.colore == _c.colore)) _c.colore = null;
    _c
      ..ambito = a
      ..esito = null
      ..gruppo ??= rif?.gruppo ?? widget.schede.map((d) => d.gruppo).nonNulls.firstOrNull
      ..colore ??= rif?.colore ?? widget.schede.map((d) => d.colore).nonNulls.firstOrNull;
  });

  /// Conferma al primo invio e ogni volta che cambia chi riceve; mai verso la sola scheda attiva.
  Future<void> _invia() async {
    final (testo, conInvio, chi) = (_pulito, _c.conInvio, _ricevono);
    if (_chiede || testo.isEmpty || chi.isEmpty) return;
    final chiavi = {for (final d in chi) d.chiave};
    if (_c.ambito != Ambito.una && !setEquals(chiavi, _c.confermate)) {
      _chiede = true;
      final si = await confermaInvio(context, testo: testo, conInvio: conInvio, chi: chi);
      _chiede = false;
      if (!si || !mounted) return;
      _c.confermate = chiavi;
    }
    final esito = widget.onInvia((testo: testo, conInvio: conInvio, chiavi: chiavi.toList()));
    setState(() => _c.esito = esito);
  }

  Future<void> _inDiretta() async {
    final chi = _ricevono;
    if (_chiede || chi.length < 2) return;
    _chiede = true;
    final si = await _confermaDiretta(context, chi, conTesto: _pulito.isNotEmpty);
    _chiede = false;
    if (!mounted) return;
    if (si) return widget.onDiretta([for (final d in chi) d.chiave]);
    setState(() => _c.esito = 'Diretta non avviata.');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c.testo, _c.filtro]),
    builder: (context, _) => LayoutBuilder(builder: _riquadro),
  );

  Widget _riquadro(BuildContext context, BoxConstraints spazio) {
    final schede = widget.schede;
    final gruppi = {for (final d in schede) ?d.gruppo}.toList()..sort();
    final colori = [
      for (final c in tinte.keys)
        if (schede.any((d) => d.colore == c)) c,
    ];
    final chi = scelte(schede, _c.ambito, _valore);
    final ricevono = [
      for (final d in chi)
        if (d.motivo == null) d.titolo,
    ];
    final escluse = [
      for (final d in chi)
        if (d.motivo case final m?) '${d.titolo} ($m)',
    ];
    final una = schede.where((d) => d.chiave == widget.attiva).firstOrNull;
    final largo = spazio.maxWidth >= 620;
    Widget ambito(Ambito a, String testo, {bool attivo = true}) => ChoiceChip(
      key: Key('invia:${a.name}'),
      visualDensity: VisualDensity.compact,
      label: Text(testo),
      selected: _c.ambito == a,
      onSelected: attivo ? (_) => _scegli(a) : null,
    );
    Iterable<Widget> valori(List<String> voci, String? scelta, String cosa, void Function(String) imposta) => [
      for (final v in voci)
        ChoiceChip(
          key: Key('invia:$cosa:$v'),
          visualDensity: VisualDensity.compact,
          avatar: cosa == 'colore' ? Campione(v) : null,
          label: Text(v),
          selected: v == scelta,
          onSelected: (_) => setState(() => imposta(v)),
        ),
    ];
    return Container(
      key: const Key('componi'),
      color: Osf.pannello,
      padding: const EdgeInsets.fromLTRB(10, 4, 6, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Con tante scelte e poco spazio le scelte scorrono: testo e pulsanti restano in vista.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: spazio.maxHeight * 0.4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('Invia a', style: TextStyle(fontWeight: FontWeight.w600)),
                        ambito(
                          Ambito.una,
                          una == null ? 'Scheda attiva' : 'Scheda attiva: ${una.titolo}',
                          attivo: una != null,
                        ),
                        ambito(Ambito.tutte, widget.area == null ? 'Tutte' : 'Area ${widget.area}'),
                        // Senza gruppi o colori non servono, ma ciò che è scelto si vede sempre.
                        if (gruppi.isNotEmpty || _c.ambito == Ambito.gruppo) ambito(Ambito.gruppo, 'Gruppo'),
                        if (colori.isNotEmpty || _c.ambito == Ambito.colore) ambito(Ambito.colore, 'Colore'),
                        ambito(Ambito.nome, 'Nome'),
                        if (_c.ambito == Ambito.gruppo) ...[
                          const Text('›'),
                          ...valori(gruppi, _c.gruppo, 'gruppo', (v) => _c.gruppo = v),
                        ] else if (_c.ambito == Ambito.colore) ...[
                          const Text('›'),
                          ...valori(colori, _c.colore, 'colore', (v) => _c.colore = v),
                        ] else if (_c.ambito == Ambito.nome)
                          SizedBox(
                            width: 200,
                            child: Tooltip(
                              message: '* vale qualsiasi testo, ? un carattere',
                              child: TextField(
                                key: const Key('invia:filtro'),
                                controller: _c.filtro,
                                decoration: const InputDecoration(isDense: true, hintText: 'per esempio web-*'),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('componi:chiudi'),
                  tooltip: 'Chiudi (Ctrl+Maiusc+I)',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onChiudi,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          _riga(
            const Key('invia:conteggio'),
            ricevono.isEmpty
                ? 'Nessuna sessione riceve'
                : '${ricevono.length == 1 ? 'Riceve 1' : 'Ricevono ${ricevono.length}'}: ${ricevono.join(', ')}',
            ricevono,
            const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (escluse.isNotEmpty)
            _riga(
              const Key('invia:escluse'),
              'Escluse ${escluse.length}: ${escluse.join(', ')}',
              escluse,
              const TextStyle(color: Osf.tenue),
            ),
          const SizedBox(height: 4),
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter, control: true, includeRepeats: false): _invia,
                const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true, includeRepeats: false): _invia,
              },
              child: TextField(
                key: const Key('invia:testo'),
                controller: _c.testo,
                focusNode: _c.fuoco,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Scrivi o incolla qui. Invio va a capo, Ctrl+Invio invia.',
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Checkbox(
                key: const Key('invia:con-invio'),
                visualDensity: VisualDensity.compact,
                value: _c.conInvio,
                onChanged: (v) => setState(() => _c.conInvio = v!),
              ),
              Tooltip(
                message: 'Preme Invio dopo l\'ultima riga, cioè esegue il comando',
                child: Text(largo ? 'Premi Invio alla fine' : 'Invio'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Tooltip(
                  message: _c.esito ?? '',
                  child: Text(
                    _c.esito ?? '',
                    key: const Key('invia:esito'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Osf.attenuato),
                  ),
                ),
              ),
              Tooltip(
                message: 'Ogni tasto va subito a tutte le sessioni che ricevono',
                child: OutlinedButton(
                  key: const Key('invia:diretta'),
                  onPressed: widget.inDiretta ? widget.onFermaDiretta : (ricevono.length < 2 ? null : _inDiretta),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.inDiretta ? Icons.stop : Icons.keyboard, size: 16),
                      if (largo) ...[
                        const SizedBox(width: 6),
                        Text(widget.inDiretta ? 'Ferma la diretta' : 'Digita in diretta...'),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: largo ? 260 : 140),
                child: FilledButton(
                  key: const Key('invia:continua'),
                  onPressed: ricevono.isEmpty || _pulito.isEmpty ? null : _invia,
                  child: Text(
                    overflow: TextOverflow.ellipsis,
                    [
                      'Invia',
                      if (_selezione) 'la selezione',
                      if (ricevono.isNotEmpty) 'a ${ricevono.length}',
                    ].join(' '),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Una riga sola, con l'elenco intero passandoci sopra.
  Widget _riga(Key chiave, String testo, List<String> tutte, TextStyle stile) => Tooltip(
    message: tutte.join('\n'),
    child: Text(testo, key: chiave, maxLines: 1, overflow: TextOverflow.ellipsis, style: stile),
  );
}

/// Chi riceve e chi no, con il motivo.
class _Elenco extends StatelessWidget {
  const _Elenco(this.schede);
  final List<Destinatario> schede;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: BoxDecoration(border: Border.all(color: Osf.bordo)),
    child: ListView(
      children: [
        for (final d in schede)
          Padding(
            key: Key('riceve:${d.titolo}'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                Icon(
                  d.motivo == null ? Icons.check : Icons.block,
                  size: 16,
                  color: d.motivo == null ? Osf.verde : Osf.tenue,
                ),
                const SizedBox(width: 8),
                if (d.colore != null) ...[Campione(d.colore, lato: 10), const SizedBox(width: 6)],
                Expanded(
                  child: Text(
                    d.titolo,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: d.motivo == null ? Osf.testo : Osf.tenue),
                  ),
                ),
                if (d.motivo case final m?) Text(m, style: const TextStyle(color: Osf.tenue)),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Conferma prima di digitare in diretta, con i rischi. Anche qui la tastiera parte da «Annulla».
Future<bool> _confermaDiretta(BuildContext context, List<Destinatario> chi, {required bool conTesto}) async {
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'conferma-diretta',
      larghezza: 560,
      altezza: 480,
      altezzaMin: 400,
      titolo: Text('Digitare in diretta su ${chi.length} sessioni?'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Ogni tasto e ogni incolla va subito a tutte, finché non fermi la diretta.'),
          const SizedBox(height: 6),
          Text(
            'Questo riquadro si chiude e scrivi in uno dei terminali.'
            '${conTesto ? ' Il testo già scritto non parte: fermata la diretta, lo ritrovi con Ctrl+Maiusc+I.' : ''}',
          ),
          const SizedBox(height: 6),
          const Text(
            'Anche le password: chi non è alla richiesta della password la mostra in chiaro.',
            style: TextStyle(color: Osf.errore, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          const Text('Si ferma da sola cambiando area, bloccando l\'app o dopo 5 minuti senza tasti.'),
          const SizedBox(height: 8),
          Expanded(child: _Elenco(chi)),
        ],
      ),
      azioni: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          key: const Key('conferma-diretta'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Digita in diretta'),
        ),
      ],
    ),
  );
  return si ?? false;
}

/// Ultimo sguardo a testo e destinatari, anche di un Quick Command (`comando`); chi ha un motivo non riceve.
/// La tastiera parte da «Annulla»: un Invio di troppo non invia.
Future<bool> confermaInvio(
  BuildContext context, {
  required String testo,
  required bool conInvio,
  required List<Destinatario> chi,
  String? comando,
}) async {
  final righe = '\r'.allMatches(testo).length + 1;
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'conferma-invio',
      larghezza: 520,
      altezza: 420,
      altezzaMin: 320,
      titolo: Text(
        'Inviare ${comando == null ? '' : '«$comando» '}a ${_sessioni(chi.where((d) => d.motivo == null).length)}?',
      ),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch ((righe, conInvio)) {
            (1, true) => 'Il comando viene eseguito subito.',
            (1, false) => 'Il testo resta sulla riga, senza Invio.',
            (_, true) => '$righe righe: ogni a capo vale come Invio, anche alla fine.',
            (_, false) => '$righe righe: ogni a capo può eseguire un comando. L\'ultima resta senza Invio.',
          }),
          const SizedBox(height: 8),
          Expanded(child: AnteprimaTesto(testo, chiaveTesto: const Key('conferma-invio:testo'))),
          const SizedBox(height: 8),
          Expanded(child: _Elenco(chi)),
        ],
      ),
      azioni: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          key: const Key('conferma-invio'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Invia'),
        ),
      ],
    ),
  );
  return si ?? false;
}
