// Scelta del profilo di autenticazione per una cartella o una sessione: elenco con ricerca, utente e
// tipo di accesso di ogni profilo, cosa si erediterebbe, e creazione o modifica senza uscire.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';

/// `valore`: `null` = eredita, `''` = nessun profilo, altrimenti il nome.
typedef SceltaProfilo = ({String? valore});

/// `null` = annullato. I profili creati o modificati qui restano salvati anche se si annulla.
Future<SceltaProfilo?> scegliProfilo(
  BuildContext context, {
  required Archivio archivio,
  required String? percorsoArchivio,
  required VoceAlbero voce,
}) => showDialog<SceltaProfilo>(
  context: context,
  builder: (_) => _SceltaProfilo(archivio: archivio, percorsoArchivio: percorsoArchivio, voce: voce),
);

class _SceltaProfilo extends StatefulWidget {
  const _SceltaProfilo({required this.archivio, required this.percorsoArchivio, required this.voce});
  final Archivio archivio;
  final String? percorsoArchivio;
  final VoceAlbero voce;

  @override
  State<_SceltaProfilo> createState() => _SceltaProfiloState();
}

class _SceltaProfiloState extends State<_SceltaProfilo> {
  final _cerca = TextEditingController();
  List<ProfiloAuth> _profili = const [];
  String? _errore;

  /// Cosa si erediterebbe togliendo il valore proprio, e da dove.
  ValoreRisolto? _ereditato;

  /// Segreti nel vault, per nome del profilo: password e passphrase. `null` se non si puo' sapere.
  Map<String, Set<bool>>? _nelVault;

  /// Profili la cui password si legge da Dashlane.
  Set<String> _daDashlane = const {};
  bool _vaultBloccato = false;

  late String? _scelta;

  @override
  void initState() {
    super.initState();
    final attuale = widget.voce.proprieta.firstWhere((p) => p.nome == 'profilo');
    _scelta = attuale.locale ? attuale.valore ?? '' : null;
    _ricarica();
  }

  @override
  void dispose() {
    _cerca.dispose();
    super.dispose();
  }

  void _ricarica() {
    try {
      _profili = widget.archivio.profili(archivio: widget.percorsoArchivio);
      _ereditato = _valoreSopra();
      _errore = null;
    } catch (e) {
      _errore = '$e';
    }
    try {
      final stato = statoVault(archivio: widget.percorsoArchivio);
      _vaultBloccato = stato.esiste && !stato.aperto;
      _nelVault = null;
      if (stato.esiste && stato.aperto) {
        final salvati = <String, Set<bool>>{};
        _daDashlane = {};
        for (final v in vociVault(archivio: widget.percorsoArchivio)) {
          if (v.ambito != 'profilo') continue;
          (salvati[v.nome] ??= {}).add(v.passphrase);
          if (v.esterno != null) _daDashlane.add(v.nome);
        }
        _nelVault = salvati;
      }
    } catch (_) {
      // Il vault qui da' solo un'informazione in piu': senza, l'elenco resta usabile.
    }
  }

  /// Il profilo risolto sulla cartella che contiene la voce; `null` se la voce e' in cima.
  ValoreRisolto? _valoreSopra() {
    VoceAlbero? sopra;
    for (final v in widget.archivio.voci()) {
      final contiene = v.cartella && widget.voce.percorso.startsWith('${v.percorso}/');
      if (contiene && v.livello < widget.voce.livello && v.livello >= (sopra?.livello ?? 0)) sopra = v;
    }
    return sopra?.proprieta.firstWhere((p) => p.nome == 'profilo');
  }

  Future<void> _modifica(ProfiloAuth? p) async {
    try {
      final nome = await modificaProfilo(context, widget.archivio, widget.percorsoArchivio, p);
      if (nome == null || !mounted) return;
      setState(() {
        // Il profilo nuovo diventa la scelta; quello rinominato lo resta con il nome nuovo.
        if (p == null || _scelta == p.nome) _scelta = nome;
        if (p == null) _cerca.clear();
        _ricarica();
      });
    } catch (e) {
      if (mounted) setState(() => _errore = '$e');
    }
  }

  String _testoEreditato() {
    final e = _ereditato;
    if (e == null || e.origine == 'predefinito') return 'Nessun profilo impostato nelle cartelle sopra';
    final nome = e.valore;
    if (nome == null) return 'Nessun profilo, da ${e.origine}';
    final p = _profili.where((p) => p.nome == nome).firstOrNull;
    return '$nome${p == null ? '' : ' (${descriviProfilo(p)})'}, da ${e.origine}';
  }

  Widget _riga({
    required Key chiave,
    required String? valore,
    required IconData icona,
    required String titolo,
    required String nota,
    Color coloreNota = Osf.tenue,
    Widget? azione,
  }) {
    final scelta = _scelta == valore;
    return ListTile(
      key: chiave,
      dense: true,
      selected: scelta,
      selectedTileColor: Osf.bluSfondo,
      selectedColor: Osf.testo,
      leading: Icon(icona, size: 18, color: scelta ? Osf.accento : Osf.attenuato),
      title: Text(titolo),
      subtitle: Text(nota, style: TextStyle(color: coloreNota, fontSize: 12)),
      trailing: azione,
      onTap: () => setState(() => _scelta = valore),
    );
  }

  Widget _rigaProfilo(ProfiloAuth p) {
    final segreti = _nelVault?[p.nome] ?? const <bool>{};
    final salvato = switch (p.metodo) {
      'password' when segreti.contains(false) && _daDashlane.contains(p.nome) => 'password da Dashlane',
      'password' when segreti.contains(false) => 'password nel vault',
      'chiave' || 'dashlane' when segreti.contains(true) => 'passphrase nel vault',
      _ => null,
    };
    return _riga(
      chiave: Key('scelta-profilo:${p.nome}'),
      valore: p.nome,
      icona: iconaMetodo(p.metodo),
      titolo: p.nome,
      nota: [descriviProfilo(p), ?salvato].join(' · '),
      coloreNota: p.manca.isNotEmpty ? Osf.sovrascritto : Osf.tenue,
      azione: IconButton(
        key: Key('scelta-profilo-modifica:${p.nome}'),
        iconSize: 16,
        icon: const Icon(Icons.edit_outlined),
        tooltip: 'Modifica il profilo',
        onPressed: () => _modifica(p),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtro = _cerca.text.trim().toLowerCase();
    final trovati = [
      for (final p in _profili)
        if ('${p.nome} ${descriviProfilo(p)}'.toLowerCase().contains(filtro)) p,
    ];
    return FinestraRidimensionabile(
      chiave: 'scelta-profilo',
      larghezza: 560,
      altezza: 520,
      larghezzaMin: 400,
      altezzaMin: 340,
      titolo: Text('Profilo di ${widget.voce.percorso}'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          TextField(
            key: const Key('cerca-profilo'),
            controller: _cerca,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 18),
              labelText: 'Cerca per nome, utente o tipo di accesso',
            ),
          ),
          if (_errore case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(e, style: const TextStyle(color: Osf.errore)),
            ),
          if (_vaultBloccato)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Vault bloccato: sbloccalo per vedere quali password sono salvate.',
                style: TextStyle(color: Osf.tenue, fontSize: 12),
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            // Il colore della riga scelta ha bisogno di un Material sotto.
            child: Material(
              type: MaterialType.transparency,
              child: ListView(
                children: [
                  if (filtro.isEmpty) ...[
                    _riga(
                      chiave: const Key('scelta-profilo-eredita'),
                      valore: null,
                      icona: Icons.subdirectory_arrow_right,
                      titolo: 'Eredita',
                      nota: _testoEreditato(),
                    ),
                    _riga(
                      chiave: const Key('scelta-profilo-nessuno'),
                      valore: '',
                      icona: Icons.block,
                      titolo: 'Nessun profilo',
                      nota: 'Qui non vale nemmeno quello ereditato: le credenziali si chiedono alla connessione',
                    ),
                    const Divider(height: 12),
                  ],
                  for (final p in trovati) _rigaProfilo(p),
                  if (trovati.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _profili.isEmpty ? 'Ancora nessun profilo: creane uno qui sotto.' : 'Nessun profilo trovato.',
                        style: const TextStyle(color: Osf.tenue),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
      azioni: [
        TextButton.icon(
          key: const Key('scelta-profilo-nuovo'),
          onPressed: () => _modifica(null),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Nuovo profilo'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
        FilledButton(
          key: const Key('vai-anteprima'),
          onPressed: () => Navigator.pop(context, (valore: _scelta)),
          child: const Text('Anteprima'),
        ),
      ],
    );
  }
}
