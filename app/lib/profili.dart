// Gestione dei profili di autenticazione: elenco, crea, modifica (anche rinomina), elimina.
// Un profilo non contiene segreti: password e passphrase si chiedono alla connessione.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/agente.dart';
import 'package:osf_app/chiave.dart';
import 'package:osf_app/dashlane.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/importa.dart';
import 'package:osf_app/sessioni_profilo.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';

const metodiProfilo = {
  'password': 'Password',
  'chiave': 'Chiave privata',
  'agente': 'Agente SSH',
  'dashlane': 'Chiave da Dashlane',
  'interattiva': 'Interattiva (MFA)',
};

/// Il metodo e, se la chiave sta in Dashlane, il titolo della nota.
String descriviMetodo(String metodo, String chiave) => [
  metodiProfilo[metodo] ?? metodo,
  if (metodo == 'dashlane' && chiave.isNotEmpty) 'nota «${titoloNota(chiave)}»',
].join(', ');

IconData iconaMetodo(String metodo) => switch (metodo) {
  'chiave' => Icons.key,
  'agente' => Icons.vpn_key,
  'dashlane' => Icons.cloud_outlined,
  'interattiva' => Icons.phonelink_lock,
  _ => Icons.password,
};

/// Utente, tipo di accesso e cosa manca, su una riga.
String descriviProfilo(ProfiloAuth p) => [
  if (p.utente.isNotEmpty) p.utente,
  descriviMetodo(p.metodo, p.chiave),
  if (p.manca.isNotEmpty) 'manca ${p.manca}',
].join(' · ');

/// Cambia a ogni profilo creato, modificato o eliminato: chi li mostra li rilegge.
final profiliCambiati = ValueNotifier<int>(0);

/// Chiede i dati di un profilo (nuovo se `p` e' null) e lo salva. Restituisce il nome salvato, o
/// null se annullato; se il salvataggio non riesce solleva l'errore di Rust.
Future<String?> modificaProfilo(
  BuildContext context,
  Archivio archivio,
  String? percorsoArchivio,
  ProfiloAuth? p,
) async {
  final r = await _chiediProfilo(context, p, percorsoArchivio);
  if (r == null) return null;
  archivio.salvaProfilo(
    archivio: percorsoArchivio,
    vecchio: p?.nome,
    nome: r.nome,
    utente: r.utente,
    metodo: r.metodo,
    chiave: r.chiave,
  );
  profiliCambiati.value++;
  return r.nome;
}

/// Finestra con l'elenco dei profili. `onVai` riceve il percorso di una sessione scelta tra quelle
/// che usano un profilo, a finestra chiusa. Restituisce true se qualcosa e' cambiato.
Future<bool> gestisciProfili(
  BuildContext context,
  Archivio archivio,
  String? percorsoArchivio, {
  required String cartellaXshell,
  required ValueChanged<String> onVai,
}) async {
  String? vai;
  final cambiato = await showDialog<bool>(
    context: context,
    builder: (_) => _GestioneProfili(
      archivio: archivio,
      percorsoArchivio: percorsoArchivio,
      cartellaXshell: cartellaXshell,
      onVai: (p) => vai = p,
    ),
  );
  if (vai case final p?) onVai(p);
  return cambiato ?? false;
}

class _GestioneProfili extends StatefulWidget {
  const _GestioneProfili({
    required this.archivio,
    required this.percorsoArchivio,
    required this.cartellaXshell,
    required this.onVai,
  });
  final ValueChanged<String> onVai;
  final String cartellaXshell;
  final Archivio archivio;
  final String? percorsoArchivio;

  @override
  State<_GestioneProfili> createState() => _GestioneProfiliState();
}

class _GestioneProfiliState extends State<_GestioneProfili> {
  List<ProfiloAuth> _profili = [];

  /// Titolo della voce di Dashlane, per nome del profilo. Vuoto a vault chiuso.
  Map<String, String> _daDashlane = const {};
  String? _errore;
  bool _cambiato = false;

  @override
  void initState() {
    super.initState();
    _ricarica();
  }

  void _ricarica() {
    try {
      _profili = widget.archivio.profili(archivio: widget.percorsoArchivio);
      _daDashlane = {
        for (final p in _profili)
          if (p.metodo == 'password') p.nome: ?voceCollegata(_riferimento(p)),
      };
      _errore = null;
    } catch (e) {
      _errore = '$e';
    }
  }

  Future<void> _modifica(ProfiloAuth? p) async {
    try {
      if (await modificaProfilo(context, widget.archivio, widget.percorsoArchivio, p) == null) return;
      _cambiato = true;
      setState(_ricarica);
    } catch (e) {
      setState(() => _errore = '$e');
    }
  }

  Future<void> _importa() async {
    final fatto = await importaProfili(
      context,
      archivio: widget.archivio,
      cartella: widget.cartellaXshell,
      percorsoArchivio: widget.percorsoArchivio,
    );
    if (!fatto || !mounted) return;
    _cambiato = true;
    setState(_ricarica);
  }

  Future<void> _sessioni(ProfiloAuth p) async {
    final percorso = await mostraSessioniProfilo(context, widget.archivio, p.nome);
    if (percorso == null || !mounted) return;
    widget.onVai(percorso);
    Navigator.pop(context, _cambiato);
  }

  Future<void> _dashlane(ProfiloAuth p) async {
    try {
      await collegaProfilo(context, p.nome, widget.percorsoArchivio);
      if (mounted) setState(_ricarica);
    } catch (e) {
      if (mounted) setState(() => _errore = testoErrore(e));
    }
  }

  /// Da dove arriva la password, se il vault aperto lo dice.
  String _descrivi(ProfiloAuth p) =>
      [descriviProfilo(p), if (_daDashlane[p.nome] case final voce?) 'da Dashlane, voce «$voce»'].join(' · ');

  RiferimentoVault _riferimento(ProfiloAuth p) =>
      RiferimentoVault(archivio: widget.percorsoArchivio, profilo: p.nome, sessione: '');

  void _elimina(ProfiloAuth p) {
    try {
      widget.archivio.eliminaProfilo(archivio: widget.percorsoArchivio, nome: p.nome);
      _cambiato = true;
      setState(_ricarica);
    } catch (e) {
      setState(() => _errore = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return FinestraRidimensionabile(
      chiave: 'profili',
      larghezza: 640,
      altezza: 460,
      larghezzaMin: 420,
      altezzaMin: 300,
      titolo: const Text('Profili di autenticazione'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          const Text(
            'Utente, metodo e chiave riusabili. Si assegnano con la proprietà «profilo» di una cartella '
            'o sessione e si ereditano lungo l\'albero. Qui nessun segreto: password e passphrase stanno nel vault o si chiedono alla connessione.',
            style: TextStyle(color: Osf.tenue, fontSize: 12),
          ),
          if (_errore case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                e,
                key: const Key('profili-errore'),
                style: const TextStyle(color: Osf.errore),
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: _profili.isEmpty
                ? const Center(
                    child: Text('Nessun profilo', style: TextStyle(color: Osf.tenue)),
                  )
                : ListView(
                    children: [
                      for (final p in _profili)
                        ListTile(
                          key: Key('profilo:${p.nome}'),
                          dense: true,
                          title: Text(p.nome),
                          subtitle: Text(
                            _descrivi(p),
                            style: TextStyle(color: p.manca.isNotEmpty ? Osf.sovrascritto : Osf.tenue, fontSize: 12),
                          ),
                          onTap: () => _modifica(p),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                key: Key('sessioni-profilo:${p.nome}'),
                                onPressed: p.sessioni == 0 ? null : () => _sessioni(p),
                                child: Text(
                                  p.sessioni == 1 ? '1 sessione' : '${p.sessioni} sessioni',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              if (p.metodo == 'password')
                                IconButton(
                                  key: Key('dashlane-profilo:${p.nome}'),
                                  iconSize: 16,
                                  icon: const Icon(Icons.cloud_outlined),
                                  tooltip: 'Leggi la password da Dashlane',
                                  onPressed: () => _dashlane(p),
                                ),
                              IconButton(
                                key: Key('modifica-profilo:${p.nome}'),
                                iconSize: 16,
                                icon: const Icon(Icons.edit_outlined),
                                tooltip: 'Modifica',
                                onPressed: () => _modifica(p),
                              ),
                              IconButton(
                                key: Key('elimina-profilo:${p.nome}'),
                                iconSize: 16,
                                icon: const Icon(Icons.delete_outline),
                                tooltip: p.sessioni > 0 ? 'In uso: non eliminabile' : 'Elimina',
                                onPressed: p.sessioni > 0 ? null : () => _elimina(p),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
      azioni: [
        TextButton.icon(
          key: const Key('importa-profili'),
          onPressed: _importa,
          icon: const Icon(Icons.download, size: 16),
          label: const Text('Importa da Xshell...'),
        ),
        TextButton.icon(
          key: const Key('nuovo-profilo'),
          onPressed: () => _modifica(null),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Nuovo profilo'),
        ),
        FilledButton(
          key: const Key('chiudi-profili'),
          onPressed: () => Navigator.pop(context, _cambiato),
          child: const Text('Chiudi'),
        ),
      ],
    );
  }
}

class _DatiProfilo {
  const _DatiProfilo(this.nome, this.utente, this.metodo, this.chiave);
  final String nome;
  final String utente;
  final String metodo;
  final String chiave;
}

Future<_DatiProfilo?> _chiediProfilo(BuildContext context, ProfiloAuth? p, String? archivio) {
  final note = chiaviProposte(archivio);
  final nome = TextEditingController(text: p?.nome ?? '');
  final utente = TextEditingController(text: p?.utente ?? '');
  var metodo = p?.metodo ?? 'password';
  final chiave = TextEditingController(text: metodo == 'agente' || metodo == 'dashlane' ? '' : p?.chiave ?? '');
  var agente = metodo == 'agente' ? p?.chiave ?? '' : '';
  var nota = metodo == 'dashlane' ? p?.chiave ?? '' : '';
  // Avviso sul file della chiave: il primo Salva lo mostra, il secondo salva comunque (la chiave
  // può stare su un disco non collegato in questo momento).
  String? avviso;
  void conferma(BuildContext ctx, StateSetter aggiorna) {
    if (metodo == 'chiave' && chiave.text.trim().isNotEmpty && avviso == null) {
      final a = avvisoChiave(percorso: chiave.text);
      if (a != null) {
        aggiorna(() => avviso = a);
        return;
      }
    }
    final quale = switch (metodo) {
      'agente' => agente,
      'dashlane' => nota,
      _ => chiave.text.trim(),
    };
    Navigator.pop(ctx, _DatiProfilo(nome.text.trim(), utente.text.trim(), metodo, quale));
  }

  return showDialog<_DatiProfilo>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        chiave: 'profilo-modifica',
        larghezza: 460,
        altezza: 400,
        larghezzaMin: 360,
        altezzaMin: 280,
        titolo: Text(p == null ? 'Nuovo profilo' : 'Profilo ${p.nome}'),
        contenuto: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: campiSpaziati([
              const SizedBox(height: 4),
              TextField(
                key: const Key('profilo:nome'),
                controller: nome,
                autofocus: p == null,
                onSubmitted: (_) => conferma(ctx, aggiorna),
                decoration: InputDecoration(
                  labelText: 'Nome',
                  helperText: p != null && p.sessioni > 0
                      ? 'Rinominando si aggiornano le ${p.sessioni} sessioni'
                      : null,
                ),
              ),
              TextField(
                key: const Key('profilo:utente'),
                controller: utente,
                autofocus: p != null,
                onSubmitted: (_) => conferma(ctx, aggiorna),
                onChanged: (_) => aggiorna(() {}),
                decoration: InputDecoration(
                  labelText: 'Utente (per RDP anche DOMINIO\\utente)',
                  helperText: utente.text.trim().isEmpty ? 'Vuoto: vale l\'utente della sessione, se c\'è' : null,
                  helperStyle: const TextStyle(color: Osf.sovrascritto),
                ),
              ),
              DropdownButtonFormField<String>(
                key: const Key('profilo:metodo'),
                initialValue: metodo,
                decoration: const InputDecoration(labelText: 'Metodo'),
                items: [for (final m in metodiProfilo.entries) DropdownMenuItem(value: m.key, child: Text(m.value))],
                onChanged: (v) => aggiorna(() {
                  metodo = v ?? metodo;
                  avviso = null;
                }),
              ),
              if (metodo == 'chiave')
                CampoChiave(
                  prefisso: 'profilo',
                  controller: chiave,
                  note: note,
                  avviso: avviso,
                  onCambiato: () => aggiorna(() => avviso = null),
                  onSubmitted: (_) => conferma(ctx, aggiorna),
                ),
              if (metodo == 'agente')
                CampoAgente(prefisso: 'profilo', impronta: agente, onScelta: (v) => aggiorna(() => agente = v)),
              if (metodo == 'dashlane')
                CampoNota(
                  prefisso: 'profilo',
                  nota: nota,
                  archivio: archivio,
                  onScelta: (v) => aggiorna(() => nota = v),
                ),
              const Text('Il profilo non salva password né passphrase.', style: TextStyle(color: Osf.tenue)),
            ]),
          ),
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            key: const Key('profilo:salva'),
            onPressed: () => conferma(ctx, aggiorna),
            child: Text(avviso == null ? 'Salva' : 'Salva comunque'),
          ),
        ],
      ),
    ),
  );
}
