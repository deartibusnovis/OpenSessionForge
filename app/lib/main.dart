// OpenSessionForge, verso la 0.1 Windows.
// All'avvio carica l'archivio locale (%APPDATA%\OpenSessionForge\archivio.json); l'import di una
// cartella Sessions di Xshell 8 passa da un'anteprima con i conteggi e si salva solo dopo conferma.
// L'albero mostra i valori risolti dal core Rust e permette modifiche con anteprima e conferma.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/desktop_rdp.dart';
import 'package:osf_app/terminale.dart';

/// Percorso del laboratorio sintetico, relativo alla cartella `app/` da cui si lancia
/// `flutter run`: proposto solo se la cartella Sessions di Xshell non esiste.
const percorsoLab = '../lab/xshell8-sintetico/Sessions';

/// Archivio alternativo (solo prove), da --dart-define=OSF_ARCHIVIO=...
const archivioDaAmbiente = String.fromEnvironment('OSF_ARCHIVIO');

Future<void> main() async {
  await RustLib.init();
  runApp(const OsfApp());
}

class OsfApp extends StatelessWidget {
  const OsfApp({super.key, this.percorsoIniziale, this.percorsoArchivio});

  /// Cartella proposta per l'import; `null` = Sessions di Xshell se esiste, altrimenti il laboratorio.
  final String? percorsoIniziale;

  /// File dell'archivio locale; `null` = predefinito.
  final String? percorsoArchivio;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OpenSessionForge',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: PaginaAlbero(
        percorsoIniziale: percorsoIniziale ?? cartellaXshellPredefinita() ?? percorsoLab,
        percorsoArchivio: percorsoArchivio ?? (archivioDaAmbiente.isEmpty ? null : archivioDaAmbiente),
      ),
    );
  }
}

class PaginaAlbero extends StatefulWidget {
  const PaginaAlbero({super.key, required this.percorsoIniziale, this.percorsoArchivio});

  final String percorsoIniziale;
  final String? percorsoArchivio;

  @override
  State<PaginaAlbero> createState() => _PaginaAlberoState();
}

class _PaginaAlberoState extends State<PaginaAlbero> {
  late final TextEditingController _percorso = TextEditingController(text: widget.percorsoIniziale);
  Archivio? _archivio;
  List<VoceAlbero> _voci = const [];
  List<String> _rapporto = const [];
  String? _errore;
  VoceAlbero? _selezionata;

  @override
  void initState() {
    super.initState();
    try {
      final a = Archivio.caricaLocale(percorso: widget.percorsoArchivio);
      if (a != null) _mostra(a);
    } catch (e) {
      _errore = 'Archivio locale non leggibile: $e';
    }
  }

  void _mostra(Archivio a) {
    _archivio = a;
    _voci = a.voci();
    _rapporto = a.rapporto();
    _errore = null;
    _selezionata = null;
  }

  /// Importa in memoria, mostra l'anteprima e salva l'archivio solo dopo conferma.
  Future<void> _importa() async {
    final Archivio nuovo;
    try {
      nuovo = Archivio.importa(percorso: _percorso.text.trim());
    } catch (e) {
      setState(() => _errore = '$e');
      return;
    }
    final c = nuovo.conteggi();
    final rapporto = nuovo.rapporto();
    final conferma = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Anteprima import'),
        content: SizedBox(
          width: 620,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${nuovo.sessioni()} sessioni · importate ${c.importate} · parziali ${c.parziali} · escluse ${c.escluse}',
                key: const Key('conteggi-import'),
              ),
              const SizedBox(height: 4),
              Text(
                _archivio == null
                    ? 'Verra\' creato l\'archivio locale. I file di Xshell non vengono modificati.'
                    : 'L\'archivio locale verra\' sostituito. I file di Xshell non vengono modificati.',
              ),
              const Text('Password, passphrase e righe Expect/Send non vengono salvate.'),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in rapporto.where((r) => !r.startsWith('importata:')))
                      Text(r, style: Theme.of(ctx).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          FilledButton(
            key: const Key('conferma-import'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salva archivio'),
          ),
        ],
      ),
    );
    if (conferma != true || !mounted) return;
    try {
      nuovo.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      setState(() => _errore = 'Salvataggio non riuscito: $e');
      return;
    }
    setState(() => _mostra(nuovo));
  }

  Future<void> _modifica(VoceAlbero voce, String proprieta) async {
    final a = _archivio;
    if (a == null) return;
    final attuale = voce.proprieta.firstWhere((p) => p.nome == proprieta);
    final campo = TextEditingController(text: attuale.locale ? attuale.valore ?? '' : '');
    // null = eredita; '' = disattiva; altro = valore
    final scelta = await showDialog<_Scelta>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$proprieta su ${voce.percorso}'),
        content: TextField(
          key: const Key('campo-valore'),
          controller: campo,
          decoration: const InputDecoration(labelText: 'Nuovo valore', helperText: 'Vuoto = disattiva esplicitamente'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(ctx, const _Scelta(null)), child: const Text('Eredita')),
          FilledButton(
            key: const Key('vai-anteprima'),
            onPressed: () => Navigator.pop(ctx, _Scelta(campo.text)),
            child: const Text('Anteprima'),
          ),
        ],
      ),
    );
    if (scelta == null || !mounted) return;

    List<String> variazioni;
    try {
      variazioni = a.anteprima(percorso: voce.percorso, proprieta: proprieta, valore: scelta.valore);
    } catch (e) {
      _mostraErrore('$e');
      return;
    }
    if (!mounted) return;
    final conferma = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Anteprima: ${variazioni.length} variazioni'),
        content: SizedBox(
          width: 520,
          child: variazioni.isEmpty
              ? const Text('Nessun valore effettivo cambia.')
              : ListView(shrinkWrap: true, children: [for (final v in variazioni) Text(v)]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          FilledButton(
            key: const Key('applica'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Applica'),
          ),
        ],
      ),
    );
    if (conferma != true) return;
    try {
      a.applica(percorso: voce.percorso, proprieta: proprieta, valore: scelta.valore);
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore('$e');
      return;
    }
    setState(() {
      _voci = a.voci();
      _selezionata = _voci.firstWhere((v) => v.percorso == voce.percorso);
    });
  }

  void _mostraErrore(String testo) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _archivio == null
              ? 'OpenSessionForge'
              : 'OpenSessionForge · ${_archivio!.sessioni()} sessioni da ${_archivio!.sorgente()}',
          key: const Key('titolo-archivio'),
        ),
        actions: [
          IconButton(
            key: const Key('apri-terminale'),
            icon: const Icon(Icons.terminal),
            tooltip: 'Terminale SSH',
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PaginaTerminale())),
          ),
          IconButton(
            key: const Key('apri-rdp'),
            icon: const Icon(Icons.desktop_windows),
            tooltip: 'Desktop RDP',
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PaginaDesktopRdp())),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _percorso,
                    decoration: const InputDecoration(labelText: 'Cartella Sessions (sola lettura)'),
                    onSubmitted: (_) => _importa(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('importa'),
                  onPressed: _importa,
                  child: Text(_archivio == null ? 'Importa' : 'Reimporta'),
                ),
              ],
            ),
          ),
          if (_errore != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_errore!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 2, child: _albero()),
                const VerticalDivider(width: 1),
                Expanded(flex: 3, child: _dettaglio()),
              ],
            ),
          ),
          if (_rapporto.isNotEmpty)
            ExpansionTile(
              title: Text('Rapporto import (${_rapporto.length} file)'),
              children: [for (final r in _rapporto) ListTile(dense: true, title: Text(r))],
            ),
        ],
      ),
    );
  }

  Widget _albero() {
    if (_archivio == null) {
      return const Center(child: Text('Nessun archivio: scegli la cartella Sessions di Xshell e premi Importa.'));
    }
    return ListView(
      children: [
        for (final v in _voci)
          ListTile(
            key: Key('nodo:${v.percorso}'),
            dense: true,
            selected: _selezionata?.percorso == v.percorso,
            contentPadding: EdgeInsets.only(left: 12.0 + 16 * v.livello, right: 8),
            leading: Icon(v.cartella ? Icons.folder : Icons.terminal),
            title: Text(v.nome),
            subtitle: v.cartella ? null : Text(v.protocollo),
            onTap: () => setState(() => _selezionata = v),
          ),
      ],
    );
  }

  Widget _dettaglio() {
    final v = _selezionata;
    if (v == null) return const Center(child: Text('Seleziona una cartella o una sessione'));
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(v.percorso, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final p in v.proprieta)
          ListTile(
            key: Key('prop:${v.percorso}:${p.nome}'),
            title: Text('${p.nome}: ${p.valore ?? '—'}'),
            subtitle: Text(p.locale ? 'locale' : 'da ${p.origine}'),
            trailing: p.origine == 'non applicabile'
                ? null
                : IconButton(
                    key: Key('modifica:${p.nome}'),
                    icon: const Icon(Icons.edit),
                    tooltip: 'Modifica con anteprima',
                    onPressed: () => _modifica(v, p.nome),
                  ),
          ),
      ],
    );
  }
}

class _Scelta {
  const _Scelta(this.valore);
  final String? valore;
}
