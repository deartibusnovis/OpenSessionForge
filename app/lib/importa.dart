// Import da Xshell (menu File › Importa): sessioni e profili di autenticazione. Ogni finestra ha la
// cartella, il selettore di sistema e l'anteprima; i file di Xshell si leggono soltanto e nell'app
// non cambia nulla prima della conferma.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Cartella da proporre: l'ultima importata, se esiste ancora, altrimenti quella indicata
/// all'avvio o quella di Xshell nei Documenti. Vuota se non se ne trova nessuna.
String cartellaProposta(Archivio? archivio, String? iniziale) {
  final ultima = archivio?.sorgente() ?? '';
  if (ultima.isNotEmpty && Directory(ultima).existsSync()) return ultima;
  return iniziale ?? cartellaXshellPredefinita() ?? ultima;
}

/// Restituisce l'archivio nuovo, gia' salvato; `null` se si annulla.
Future<Archivio?> importaSessioni(
  BuildContext context, {
  required Archivio? attuale,
  required String cartella,
  required String? percorsoArchivio,
}) => showDialog<Archivio>(
  context: context,
  builder: (_) => _ImportaSessioni(attuale: attuale, cartella: cartella, percorsoArchivio: percorsoArchivio),
);

/// Vero se i profili sono stati importati.
Future<bool> importaProfili(
  BuildContext context, {
  required Archivio archivio,
  required String cartella,
  required String? percorsoArchivio,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _ImportaProfili(archivio: archivio, cartella: cartella, percorsoArchivio: percorsoArchivio),
    ) ??
    false;

/// Campo con il percorso di una cartella; l'icona apre il selettore di sistema.
class CampoCartella extends StatelessWidget {
  const CampoCartella({super.key, required this.controller, required this.onScelta, required this.etichetta});

  final TextEditingController controller;

  /// Cartella scelta dal selettore o confermata con Invio.
  final VoidCallback onScelta;
  final String etichetta;

  /// Percorso assoluto senza `..`, che il selettore di Windows non accetta.
  static String _assoluto(Directory d) => d.absolute.uri.normalizePath().toFilePath();

  Future<void> _scegli(BuildContext context) async {
    final attuale = Directory(controller.text.trim());
    try {
      final scelta = await getDirectoryPath(
        initialDirectory: attuale.path.isNotEmpty && attuale.existsSync() ? _assoluto(attuale) : null,
        confirmButtonText: 'Scegli',
      );
      if (scelta == null || !context.mounted) return;
      controller.text = scelta;
      onScelta();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Selettore di cartelle non disponibile: $e')));
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('cartella-sessions'),
    controller: controller,
    style: const TextStyle(fontSize: 12.5, fontFamily: Osf.mono),
    decoration: InputDecoration(
      labelText: etichetta,
      prefixIcon: IconButton(
        key: const Key('scegli-cartella'),
        icon: const Icon(Icons.folder_outlined, size: 18, color: Osf.cartella),
        tooltip: 'Scegli la cartella',
        onPressed: () => _scegli(context),
      ),
      suffixIcon: IconButton(
        key: const Key('leggi-cartella'),
        icon: const Icon(Icons.refresh, size: 18),
        tooltip: 'Leggi la cartella (Invio)',
        onPressed: onScelta,
      ),
    ),
    onSubmitted: (_) => onScelta(),
  );
}

class _ImportaSessioni extends StatefulWidget {
  const _ImportaSessioni({required this.attuale, required this.cartella, required this.percorsoArchivio});
  final Archivio? attuale;
  final String cartella;
  final String? percorsoArchivio;

  @override
  State<_ImportaSessioni> createState() => _ImportaSessioniState();
}

class _ImportaSessioniState extends State<_ImportaSessioni> {
  late final _campo = TextEditingController(text: widget.cartella);
  Archivio? _letto;
  ConfrontoImport? _confronto;
  String? _errore;
  bool _sostituisci = false;

  /// Identificatori delle sessioni archiviate o eliminate da riportare.
  final Set<String> _riprendi = {};

  @override
  void initState() {
    super.initState();
    _campo.addListener(_scaduta);
    if (widget.cartella.isNotEmpty) _leggi();
  }

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  /// Cartella dell'anteprima mostrata: se il campo cambia, l'anteprima non vale piu'.
  String? _letta;

  void _scaduta() {
    if (_letta != null && _campo.text.trim() != _letta) {
      setState(() {
        _letta = null;
        _letto = null;
        _errore = null;
      });
    }
  }

  void _leggi() {
    final cartella = _campo.text.trim();
    setState(() {
      _letto = null;
      _confronto = null;
      _riprendi.clear();
      _errore = null;
      _letta = cartella;
      try {
        final a = Archivio.importa(percorso: cartella);
        _confronto = widget.attuale?.confronta(letto: a);
        _letto = a;
      } catch (e) {
        _errore = 'Cartella non leggibile: ${testoErrore(e)}';
      }
    });
  }

  /// Copia dell'archivio prima di sostituirlo, accanto all'originale.
  String _copiaDiSicurezza() {
    final file = File(percorsoArchivioLocale(percorso: widget.percorsoArchivio));
    final ora = DateTime.now().toIso8601String().split('.').first.replaceAll(':', '-');
    final cartella = Directory('${file.parent.path}${Platform.pathSeparator}copie')..createSync();
    return file.copySync('${cartella.path}${Platform.pathSeparator}archivio-$ora.json').path;
  }

  void _conferma() {
    final (letto, attuale) = (_letto!, widget.attuale);
    try {
      String? copia;
      final Archivio nuovo;
      if (attuale == null) {
        nuovo = letto;
      } else if (_sostituisci) {
        copia = _copiaDiSicurezza();
        nuovo = attuale.sostituisci(letto: letto);
      } else {
        nuovo = attuale.unisci(letto: letto, riprendi: _riprendi.toList());
      }
      nuovo.salvaLocale(percorso: widget.percorsoArchivio);
      // Profili di Xshell (senza segreti): se la cartella non c'e', si va avanti.
      try {
        nuovo.importaProfiliXshell(archivio: widget.percorsoArchivio, anteprima: false);
      } catch (_) {}
      if (copia != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Archivio sostituito. Copia di quello precedente: $copia')));
      }
      Navigator.pop(context, nuovo);
    } catch (e) {
      setState(() => _errore = 'Import non riuscito: ${testoErrore(e)}');
    }
  }

  List<Widget> _anteprima(Archivio letto) {
    final c = letto.conteggi();
    final confronto = _confronto;
    return [
      Text(
        '${letto.sessioni()} sessioni · importate ${c.importate} · parziali ${c.parziali} · escluse ${c.escluse}',
        key: const Key('conteggi-import'),
      ),
      if (confronto != null) ...[
        if (confronto.estranea)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Nessuna sessione in comune con l\'archivio: controlla che sia la cartella giusta.',
              key: Key('import-estraneo'),
              style: TextStyle(color: Osf.sovrascritto),
            ),
          ),
        RadioGroup<bool>(
          groupValue: _sostituisci,
          onChanged: (v) => setState(() => _sostituisci = v ?? false),
          child: Column(
            children: [
              for (final (valore, chiave, titolo, nota) in [
                (
                  false,
                  'import:unisci',
                  'Aggiungi ciò che manca',
                  '${confronto.nuove.length} sessioni nuove. Le ${confronto.presenti} già presenti restano come sono, '
                      'e non si toglie nulla.',
                ),
                (
                  true,
                  'import:sostituisci',
                  'Sostituisci tutto l\'archivio',
                  'Si perdono le modifiche fatte nell\'app (proprietà e passi)'
                      '${confronto.assenti.isEmpty ? '' : ' e ${confronto.assenti.length} sessioni assenti da questa cartella'}. '
                      '${confronto.messeVia.isEmpty ? '' : 'Tornano anche le ${confronto.messeVia.length} archiviate o eliminate. '}'
                      'Prima si salva una copia.',
                ),
              ])
                RadioListTile<bool>(
                  key: Key(chiave),
                  value: valore,
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: EdgeInsets.zero,
                  title: Text(titolo),
                  subtitle: Text(nota),
                ),
            ],
          ),
        ),
        if (!_sostituisci && confronto.messeVia.isNotEmpty) ..._messeVia(confronto.messeVia),
      ],
      const SizedBox(height: 4),
      const Text(
        'I file di Xshell non vengono modificati. Password e passphrase non si importano. '
        'I Login Prompts si importano dopo, da File › Importa.',
        style: TextStyle(color: Osf.tenue, fontSize: 12),
      ),
      const SizedBox(height: 8),
      for (final r in letto.rapporto().where((r) => !r.startsWith('importata:')))
        Text(r, style: Theme.of(context).textTheme.bodySmall),
    ];
  }

  /// Le sessioni archiviate o eliminate nell'app che la cartella contiene ancora: tornano solo quelle spuntate.
  List<Widget> _messeVia(List<SessioneMessaVia> voci) {
    Widget casella(String chiave, String titolo, String? nota, bool? valore, void Function(bool) cambia) =>
        CheckboxListTile(
          key: Key(chiave),
          value: valore,
          tristate: valore == null,
          dense: true,
          visualDensity: VisualDensity.compact,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text(titolo),
          subtitle: nota == null ? null : Text(nota),
          onChanged: (v) => setState(() => cambia(v ?? false)),
        );
    final tutte = {for (final e in voci) e.id};
    return [
      const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text('Archiviate o eliminate nell\'app: non tornano da sole. Spunta quelle da riportare.'),
      ),
      if (voci.length > 1)
        casella(
          'riprendi-tutte',
          'Tutte le ${voci.length}',
          null,
          _riprendi.isEmpty ? false : (_riprendi.length == tutte.length ? true : null),
          (v) => v ? _riprendi.addAll(tutte) : _riprendi.clear(),
        ),
      for (final e in voci)
        casella(
          'riprendi:${e.percorso}',
          e.percorso,
          e.archiviata
              ? 'Torna dall\'archivio, com\'era nell\'app'
              : (e.nelCestino ? 'Torna dal Cestino, com\'era nell\'app' : 'Torna come in Xshell'),
          _riprendi.contains(e.id),
          (v) => v ? _riprendi.add(e.id) : _riprendi.remove(e.id),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final letto = _letto;
    final nullaDaFare =
        letto == null ||
        letto.sessioni() == 0 ||
        (!_sostituisci && _riprendi.isEmpty && _confronto?.nuove.isEmpty == true);
    return FinestraRidimensionabile(
      chiave: 'importa-sessioni',
      larghezza: 680,
      altezza: 500,
      larghezzaMin: 420,
      altezzaMin: 320,
      titolo: const Text('Importa sessioni da Xshell'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          CampoCartella(controller: _campo, onScelta: _leggi, etichetta: 'Cartella Sessions di Xshell (sola lettura)'),
          const SizedBox(height: 10),
          if (_errore case final e?)
            Text(
              e,
              key: const Key('import-errore'),
              style: const TextStyle(color: Osf.errore),
            ),
          Expanded(
            child: letto == null
                ? const SizedBox.shrink()
                : Material(
                    type: MaterialType.transparency,
                    child: ListView(children: _anteprima(letto)),
                  ),
          ),
        ],
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
        FilledButton(
          key: const Key('conferma-import'),
          onPressed: nullaDaFare ? null : _conferma,
          child: Text(_sostituisci ? 'Sostituisci' : 'Importa'),
        ),
      ],
    );
  }
}

class _ImportaProfili extends StatefulWidget {
  const _ImportaProfili({required this.archivio, required this.cartella, required this.percorsoArchivio});
  final Archivio archivio;
  final String cartella;
  final String? percorsoArchivio;

  @override
  State<_ImportaProfili> createState() => _ImportaProfiliState();
}

class _ImportaProfiliState extends State<_ImportaProfili> {
  late final _campo = TextEditingController(text: widget.cartella);
  List<String>? _righe;
  String? _letta;
  String? _errore;

  @override
  void initState() {
    super.initState();
    _campo.addListener(() {
      if (_letta != null && _campo.text.trim() != _letta) setState(() => _righe = _letta = _errore = null);
    });
    if (widget.cartella.isNotEmpty) _leggi();
  }

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  List<String> _importa({required bool anteprima}) => widget.archivio.importaProfiliXshell(
    archivio: widget.percorsoArchivio,
    cartella: _campo.text.trim(),
    anteprima: anteprima,
  );

  void _leggi() => setState(() {
    _righe = _errore = null;
    _letta = _campo.text.trim();
    try {
      _righe = _importa(anteprima: true);
    } catch (e) {
      _errore = testoErrore(e);
    }
  });

  void _conferma() {
    try {
      _importa(anteprima: false);
      Navigator.pop(context, true);
    } catch (e) {
      setState(() => _errore = 'Import non riuscito: ${testoErrore(e)}');
    }
  }

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: 'importa-profili',
    larghezza: 640,
    altezza: 400,
    larghezzaMin: 420,
    altezzaMin: 280,
    titolo: const Text('Importa profili da Xshell'),
    contenuto: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        CampoCartella(controller: _campo, onScelta: _leggi, etichetta: 'Cartella di Xshell (sola lettura)'),
        const SizedBox(height: 10),
        const Text(
          'I profili già compilati nell\'app non cambiano. Password e passphrase non si importano.',
          style: TextStyle(color: Osf.tenue, fontSize: 12),
        ),
        const SizedBox(height: 8),
        if (_errore case final e?)
          Text(
            e,
            key: const Key('import-errore'),
            style: const TextStyle(color: Osf.errore),
          ),
        Expanded(
          child: ListView(
            key: const Key('profili-note'),
            children: [for (final r in _righe ?? const <String>[]) Text(r, style: const TextStyle(fontSize: 12.5))],
          ),
        ),
      ],
    ),
    azioni: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
      FilledButton(
        key: const Key('conferma-import-profili'),
        onPressed: _righe == null ? null : _conferma,
        child: const Text('Importa'),
      ),
    ],
  );
}
