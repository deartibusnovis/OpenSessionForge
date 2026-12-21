// OpenSessionForge, verso la 0.1 Windows.
// All'avvio carica l'archivio locale (%APPDATA%\OpenSessionForge\archivio.json); l'import di una
// cartella Sessions di Xshell 8 passa da un'anteprima con i conteggi e si salva solo dopo conferma.
// L'albero mostra i valori risolti dal core Rust e permette modifiche con anteprima e conferma.

import 'dart:convert';
import 'dart:io';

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

  /// Cartelle aperte nell'albero, ricordate in `ui.json` accanto all'archivio.
  Set<String> _aperte = {};

  /// Schede delle sessioni aperte; la scheda 0 e' sempre Proprieta'.
  final List<_Scheda> _schede = [];
  int _attiva = 0;
  int _contatore = 0;

  /// Apre la sessione in una nuova scheda (doppio clic o pulsante nell'albero).
  void _apri(VoceAlbero v) {
    final a = _archivio;
    if (a == null || v.cartella) return;
    final DatiConnessione d;
    try {
      d = a.connessione(percorso: v.percorso);
    } catch (e) {
      _mostraErrore('$e');
      return;
    }
    if (d.host.isEmpty) {
      _mostraErrore('${v.percorso}: host mancante');
      return;
    }
    final Widget corpo = switch (d.protocollo) {
      'SSH' => PaginaTerminale(dati: d, archivio: widget.percorsoArchivio),
      'RDP' => PaginaDesktopRdp(dati: d, archivio: widget.percorsoArchivio),
      _ => Center(child: Text('Protocollo ${d.protocollo} non ancora supportato')),
    };
    setState(() {
      _schede.add(_Scheda('scheda-${_contatore++}', d.nome, d.protocollo, corpo));
      _attiva = _schede.length;
    });
  }

  void _chiudiScheda(int i) {
    setState(() {
      _schede.removeAt(i);
      if (_attiva > i + 1 || _attiva > _schede.length) _attiva--;
    });
  }

  Widget _barraSchede() {
    Widget scheda(int indice, String titolo, {IconData? icona, VoidCallback? chiudi, Key? chiave}) {
      final attiva = indice == _attiva;
      return Padding(
        padding: const EdgeInsets.only(right: 4),
        child: InputChip(
          key: chiave,
          selected: attiva,
          showCheckmark: false,
          avatar: icona == null ? null : Icon(icona, size: 16),
          label: Text(titolo),
          onPressed: () => setState(() => _attiva = indice),
          onDeleted: chiudi,
          deleteIcon: chiudi == null ? null : Icon(Icons.close, size: 16, key: Key('chiudi:$titolo')),
          deleteButtonTooltipMessage: 'Chiudi',
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          scheda(0, 'Proprietà', icona: Icons.tune, chiave: const Key('scheda:proprieta')),
          for (var i = 0; i < _schede.length; i++)
            scheda(
              i + 1,
              _schede[i].titolo,
              icona: _schede[i].protocollo == 'RDP' ? Icons.desktop_windows : Icons.terminal,
              chiudi: () => _chiudiScheda(i),
              chiave: Key('scheda:${_schede[i].titolo}'),
            ),
        ],
      ),
    );
  }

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

  File get _fileUi {
    final archivio = File(percorsoArchivioLocale(percorso: widget.percorsoArchivio));
    return File('${archivio.parent.path}${Platform.pathSeparator}ui.json');
  }

  void _caricaUi() {
    try {
      final dati = jsonDecode(_fileUi.readAsStringSync()) as Map<String, dynamic>;
      _aperte = {for (final p in dati['aperte'] as List<dynamic>) p as String};
    } catch (_) {
      // Primo avvio o file illeggibile: aperte solo le cartelle radice.
      _aperte = {
        for (final v in _voci)
          if (v.cartella && v.livello == 0) v.percorso,
      };
    }
  }

  void _salvaUi() {
    try {
      _fileUi.writeAsStringSync(jsonEncode({'aperte': _aperte.toList()..sort()}));
    } catch (_) {
      // Lo stato dell'albero e' solo comodita': un errore non blocca l'app.
    }
  }

  void _apriChiudi(VoceAlbero v, {bool? apri}) {
    setState(() {
      final aperta = _aperte.contains(v.percorso);
      if (apri ?? !aperta) {
        _aperte.add(v.percorso);
      } else {
        _aperte.remove(v.percorso);
      }
    });
    _salvaUi();
  }

  /// Voci con tutte le cartelle antenate aperte.
  List<VoceAlbero> get _visibili {
    return [
      for (final v in _voci)
        if (_antenati(v.percorso).every(_aperte.contains)) v,
    ];
  }

  static Iterable<String> _antenati(String percorso) sync* {
    final parti = percorso.split('/');
    for (var i = 1; i < parti.length; i++) {
      yield parti.sublist(0, i).join('/');
    }
  }

  void _mostra(Archivio a) {
    _archivio = a;
    _voci = a.voci();
    _caricaUi();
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
                Expanded(
                  flex: 3,
                  child: Column(
                    children: [
                      _barraSchede(),
                      const Divider(height: 1),
                      Expanded(
                        child: IndexedStack(
                          index: _attiva,
                          children: [
                            _dettaglio(),
                            for (final sc in _schede) KeyedSubtree(key: ValueKey(sc.chiave), child: sc.corpo),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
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
    final voci = _visibili;
    return ListView.builder(
      itemCount: voci.length,
      itemBuilder: (context, i) {
        final v = voci[i];
        final aperta = _aperte.contains(v.percorso);
        final riga = ListTile(
          key: Key('nodo:${v.percorso}'),
          dense: true,
          selected: _selezionata?.percorso == v.percorso,
          contentPadding: EdgeInsets.only(left: 4.0 + 16 * v.livello, right: 8),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 28,
                child: v.cartella
                    ? IconButton(
                        key: Key('espandi:${v.percorso}'),
                        padding: EdgeInsets.zero,
                        iconSize: 20,
                        tooltip: aperta ? 'Comprimi' : 'Espandi',
                        icon: Icon(aperta ? Icons.expand_more : Icons.chevron_right),
                        onPressed: () => _apriChiudi(v),
                      )
                    : null,
              ),
              Icon(v.cartella ? (aperta ? Icons.folder_open : Icons.folder) : Icons.terminal),
            ],
          ),
          title: Text(v.nome),
          subtitle: v.cartella ? null : Text(v.protocollo),
          trailing: v.cartella
              ? null
              : IconButton(
                  key: Key('apri:${v.percorso}'),
                  icon: const Icon(Icons.play_arrow),
                  tooltip: 'Apri sessione (o doppio clic)',
                  onPressed: () => _apri(v),
                ),
          onTap: () {
            setState(() {
              _selezionata = v;
              _attiva = 0;
            });
            // Un clic su una cartella chiusa la apre; per chiuderla si usa la freccia.
            if (v.cartella && !aperta) _apriChiudi(v, apri: true);
          },
        );
        return v.cartella ? riga : GestureDetector(onDoubleTap: () => _apri(v), child: riga);
      },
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

class _Scheda {
  _Scheda(this.chiave, this.titolo, this.protocollo, this.corpo);
  final String chiave;
  final String titolo;
  final String protocollo;
  final Widget corpo;
}

class _Scelta {
  const _Scelta(this.valore);
  final String? valore;
}
