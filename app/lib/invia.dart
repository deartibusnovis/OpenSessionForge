// «Invia a» (R13): lo stesso testo a più sessioni dell'area che si vede. L'elenco di chi riceve e di
// chi resta fuori è sempre in vista, e prima dell'invio c'è una conferma.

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

/// Chiede testo e destinatari. `schede` si rilegge a ogni cambio di `stato`: una connessione può
/// cadere mentre si scrive. `riferimento` è la scheda di «Solo questa sessione».
Future<Invio?> chiediInvio(
  BuildContext context, {
  required List<Destinatario> Function() schede,
  required Listenable stato,
  required String riferimento,
  required Ambito ambito,
  String? area,
}) => showDialog<Invio>(
  context: context,
  builder: (_) => _FinestraInvio(schede: schede, stato: stato, riferimento: riferimento, ambito: ambito, area: area),
);

class _FinestraInvio extends StatefulWidget {
  const _FinestraInvio({
    required this.schede,
    required this.stato,
    required this.riferimento,
    required this.ambito,
    required this.area,
  });

  final List<Destinatario> Function() schede;
  final Listenable stato;
  final String riferimento;
  final Ambito ambito;

  /// Nome dell'area attiva, se ce n'è più di una.
  final String? area;

  @override
  State<_FinestraInvio> createState() => _FinestraInvioState();
}

class _FinestraInvioState extends State<_FinestraInvio> {
  final _testo = TextEditingController();
  final _filtro = TextEditingController();
  late Ambito _ambito = widget.ambito;
  late String? _gruppo;
  late String? _colore;
  bool _conInvio = true;

  @override
  void initState() {
    super.initState();
    final schede = widget.schede();
    final rif = schede.where((d) => d.chiave == widget.riferimento).firstOrNull;
    _gruppo = rif?.gruppo ?? schede.map((d) => d.gruppo).nonNulls.firstOrNull;
    _colore = rif?.colore ?? schede.map((d) => d.colore).nonNulls.firstOrNull;
  }

  @override
  void dispose() {
    _testo.dispose();
    _filtro.dispose();
    super.dispose();
  }

  String? get _valore => switch (_ambito) {
    Ambito.una => widget.riferimento,
    Ambito.gruppo => _gruppo,
    Ambito.colore => _colore,
    Ambito.nome => _filtro.text,
    Ambito.tutte => null,
  };

  /// Senza l'a capo finale: l'ultimo Invio lo decide la casella.
  String get _pulito => testoDaIncollare(_testo.text).replaceFirst(RegExp(r'\r+$'), '');

  Future<void> _continua() async {
    final (testo, conInvio) = (_pulito, _conInvio);
    final chi = scelte(widget.schede(), _ambito, _valore).where((d) => d.motivo == null).toList();
    if (testo.isEmpty || chi.isEmpty) return;
    final si = await _conferma(context, testo: testo, conInvio: conInvio, chi: chi);
    if (si && mounted) {
      Navigator.pop(context, (testo: testo, conInvio: conInvio, chiavi: [for (final d in chi) d.chiave]));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.stato, _testo, _filtro]),
    builder: (context, _) {
      final schede = widget.schede();
      final gruppi = {for (final d in schede) ?d.gruppo}.toList()..sort();
      final colori = [
        for (final c in tinte.keys)
          if (schede.any((d) => d.colore == c)) c,
      ];
      final chi = scelte(schede, _ambito, _valore);
      final riceve = chi.where((d) => d.motivo == null).length;
      final esclusi = chi.length - riceve;
      final una = schede.where((d) => d.chiave == widget.riferimento).firstOrNull;
      Widget ambito(Ambito a, String testo, {bool attivo = true}) => ChoiceChip(
        key: Key('invia:${a.name}'),
        label: Text(testo),
        selected: _ambito == a,
        onSelected: attivo ? (_) => setState(() => _ambito = a) : null,
      );
      return FinestraRidimensionabile(
        chiave: 'invia-a',
        larghezza: 620,
        altezza: 560,
        larghezzaMin: 420,
        altezzaMin: 440,
        titolo: Text(widget.area == null ? 'Invia a' : 'Invia a · area ${widget.area}'),
        contenuto: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 104,
              child: TextField(
                key: const Key('invia:testo'),
                controller: _testo,
                autofocus: true,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
                decoration: const InputDecoration(labelText: 'Testo o comando', alignLabelWithHint: true),
              ),
            ),
            CheckboxListTile(
              key: const Key('invia:con-invio'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _conInvio,
              onChanged: (v) => setState(() => _conInvio = v!),
              title: const Text('Premi Invio alla fine, cioè esegui il comando'),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ambito(Ambito.una, 'Solo ${una?.titolo ?? 'questa sessione'}', attivo: una != null),
                ambito(Ambito.gruppo, 'Gruppo', attivo: gruppi.isNotEmpty),
                ambito(Ambito.colore, 'Colore', attivo: colori.isNotEmpty),
                ambito(Ambito.nome, 'Nome'),
                ambito(Ambito.tutte, widget.area == null ? 'Tutte' : 'Tutte quelle dell\'area'),
              ],
            ),
            if (_ambito == Ambito.gruppo)
              _valori(gruppi, _gruppo, 'gruppo', (v) => _gruppo = v)
            else if (_ambito == Ambito.colore)
              _valori(colori, _colore, 'colore', (v) => _colore = v)
            else if (_ambito == Ambito.nome)
              TextField(
                key: const Key('invia:filtro'),
                controller: _filtro,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Nome della scheda',
                  helperText: '* vale qualsiasi testo, ? un carattere. Per esempio web-*',
                ),
              ),
            const SizedBox(height: 10),
            Text(
              [
                riceve == 0 ? 'Nessuna sessione riceve' : 'Ricevono: ${_sessioni(riceve)}',
                if (esclusi > 0) 'escluse: $esclusi',
              ].join(' · '),
              key: const Key('invia:conteggio'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Expanded(child: _Elenco(chi)),
          ],
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
          FilledButton(
            key: const Key('invia:continua'),
            onPressed: riceve == 0 || _pulito.isEmpty ? null : _continua,
            child: Text(riceve == 0 ? 'Invia...' : 'Invia a ${_sessioni(riceve)}...'),
          ),
        ],
      );
    },
  );

  Widget _valori(List<String> voci, String? scelta, String cosa, void Function(String) imposta) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final v in voci)
          ChoiceChip(
            key: Key('invia:$cosa:$v'),
            avatar: cosa == 'colore' ? Campione(v) : null,
            label: Text(v),
            selected: v == scelta,
            onSelected: (_) => setState(() => imposta(v)),
          ),
      ],
    ),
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

/// Ultimo sguardo a testo e destinatari. La tastiera parte da «Annulla»: un Invio di troppo non invia.
Future<bool> _conferma(
  BuildContext context, {
  required String testo,
  required bool conInvio,
  required List<Destinatario> chi,
}) async {
  final righe = '\r'.allMatches(testo).length + 1;
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'conferma-invio',
      larghezza: 520,
      altezza: 420,
      altezzaMin: 320,
      titolo: Text('Inviare a ${_sessioni(chi.length)}?'),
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
