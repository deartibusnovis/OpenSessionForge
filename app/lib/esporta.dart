// Esportazione delle password in un CSV per Dashlane (R04): scelta voce per voce, password principale,
// istruzioni per l'importazione ed eliminazione del file. Le password le scrive Rust: qui non arrivano.

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/esporta.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

const _nota = TextStyle(color: Osf.tenue, fontSize: 12);

Future<void> esportaPerDashlane(BuildContext context, String? archivio) async {
  if (!await apriVault(context, archivio) || !context.mounted) return;
  final file = await showDialog<String>(
    context: context,
    builder: (_) => _Scelta(archivio: archivio),
  );
  if (file == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Fatto(archivio: archivio, file: file),
  );
}

class _Scelta extends StatefulWidget {
  const _Scelta({required this.archivio});
  final String? archivio;

  @override
  State<_Scelta> createState() => _SceltaState();
}

class _SceltaState extends State<_Scelta> {
  final _principale = TextEditingController();
  final _scelte = <String>{};
  List<VoceEsportabile> _voci = const [];
  String? _errore;
  bool _inCorso = false;

  @override
  void initState() {
    super.initState();
    try {
      _voci = vociEsportabili(archivio: widget.archivio);
    } catch (e) {
      _errore = testoErrore(e);
    }
  }

  @override
  void dispose() {
    _principale.dispose();
    super.dispose();
  }

  Future<void> _esporta() async {
    if (_inCorso || _scelte.isEmpty) return;
    if (_principale.text.isEmpty) return setState(() => _errore = 'Scrivi la password principale di OSF.');
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      final dove = await getSaveLocation(
        suggestedName: 'osf-per-dashlane.csv',
        acceptedTypeGroups: const [
          XTypeGroup(label: 'CSV', extensions: ['csv']),
        ],
      );
      if (dove != null) {
        final file = await scriviCsvDashlane(
          archivio: widget.archivio,
          principale: _principale.text,
          voci: _scelte.toList(),
          percorso: dove.path,
        );
        if (mounted) Navigator.pop(context, file);
        return;
      }
    } catch (e) {
      _principale.clear();
      _errore = testoErrore(e);
    }
    if (mounted) setState(() => _inCorso = false);
  }

  Widget _riga(VoceEsportabile v) => CheckboxListTile(
    key: Key('esporta-voce:${v.nome}'),
    dense: true,
    controlAffinity: ListTileControlAffinity.leading,
    value: _scelte.contains(v.id),
    onChanged: _inCorso ? null : (si) => setState(() => si! ? _scelte.add(v.id) : _scelte.remove(v.id)),
    title: Text(v.nome),
    subtitle: Text(
      [
        v.ambito,
        if (v.utente.isNotEmpty) v.utente,
        if (v.host.length == 1) testoHost(v.host.single) else '${v.host.length} host approvati',
      ].join(' · '),
      style: _nota,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tutte = _scelte.length == _voci.length;
    return FinestraRidimensionabile(
      chiave: 'esporta-dashlane',
      larghezza: 580,
      altezza: 540,
      larghezzaMin: 420,
      altezzaMin: 400,
      titolo: const Text('Esporta per Dashlane'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          const Text(
            'Il file CSV contiene password, utenti e host in chiaro: chi lo apre li legge. Salvalo su un disco '
            'protetto da BitLocker, non in una cartella sincronizzata, ed eliminalo appena importato.',
            key: Key('esporta:avviso'),
            style: TextStyle(color: Osf.sovrascritto, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('${_scelte.length} di ${_voci.length} scelte', style: _nota)),
              TextButton(
                key: const Key('esporta:tutte'),
                onPressed: _inCorso || _voci.isEmpty
                    ? null
                    : () => setState(() => tutte ? _scelte.clear() : _scelte.addAll(_voci.map((v) => v.id))),
                child: Text(tutte && _voci.isNotEmpty ? 'Nessuna' : 'Tutte'),
              ),
            ],
          ),
          Expanded(
            child: _voci.isEmpty
                ? const Center(
                    child: Text(
                      'Nessuna password da esportare. Quelle già in Dashlane, le passphrase\n'
                      'e le risposte dei passi dopo il login restano fuori.',
                      textAlign: TextAlign.center,
                      style: _nota,
                    ),
                  )
                : Material(
                    type: MaterialType.transparency,
                    child: ListView(children: [for (final v in _voci) _riga(v)]),
                  ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('esporta:principale'),
            controller: _principale,
            enabled: !_inCorso && _voci.isNotEmpty,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _esporta(),
            decoration: const InputDecoration(labelText: 'Password principale di OSF'),
          ),
          if (_errore case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                e,
                key: const Key('esporta:errore'),
                style: const TextStyle(color: Osf.errore, fontSize: 12),
              ),
            ),
        ],
      ),
      azioni: [
        TextButton(
          key: const Key('esporta:annulla'),
          onPressed: _inCorso ? null : () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('esporta:conferma'),
          onPressed: _inCorso || _scelte.isEmpty ? null : _esporta,
          child: Text(_inCorso ? 'Esporto...' : 'Esporta...'),
        ),
      ],
    );
  }
}

class _Fatto extends StatefulWidget {
  const _Fatto({required this.archivio, required this.file});
  final String? archivio;
  final String file;

  @override
  State<_Fatto> createState() => _FattoState();
}

class _FattoState extends State<_Fatto> {
  String? _errore;

  void _elimina() {
    try {
      eliminaEsportazione(archivio: widget.archivio, percorso: widget.file);
      Navigator.pop(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('File CSV eliminato')));
    } catch (e) {
      setState(() => _errore = testoErrore(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FinestraRidimensionabile(
      chiave: 'esporta-fatto',
      larghezza: 560,
      altezza: 380,
      larghezzaMin: 420,
      altezzaMin: 300,
      titolo: const Text('Ora importa il file in Dashlane'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            SelectableText(
              widget.file,
              key: const Key('esporta:file'),
              style: const TextStyle(fontFamily: Osf.mono, fontSize: 12),
            ),
            const SizedBox(height: 10),
            const Text(
              '1. Apri Dashlane nel browser e scegli Import data. Se non c\'è, sta in Vault › Settings.\n'
              '2. Scegli Other CSV e carica il file.\n'
              '3. Controlla l\'anteprima e conferma con Import items.\n'
              '4. Torna qui ed elimina il file.',
            ),
            const SizedBox(height: 10),
            const Text(
              'Le password restano anche nel vault di OSF. Per leggerle da Dashlane, collegale con la nuvola in '
              'Profili di autenticazione. Eliminare il file non garantisce che un SSD ne cancelli subito il contenuto.',
              style: _nota,
            ),
            if (_errore case final e?)
              Text(
                e,
                key: const Key('esporta:errore'),
                style: const TextStyle(color: Osf.errore, fontSize: 12),
              ),
          ],
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('esporta:lascia'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Lascialo per ora'),
        ),
        FilledButton(key: const Key('esporta:elimina'), onPressed: _elimina, child: const Text('Elimina il file')),
      ],
    );
  }
}
