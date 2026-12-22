// Vault delle credenziali (R04): creazione, sblocco, scelta degli host, elenco delle voci.
// I segreti salvati non arrivano mai qui: le connessioni passano un riferimento e li legge Rust.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';

/// Cambia a ogni apertura, chiusura o creazione del vault: lo ascoltano barra e menu.
final vaultCambiato = ValueNotifier(0);

/// Dal runner Windows arriva `bloccato` quando si blocca la sessione di Windows (Win+L).
const _sistema = MethodChannel('osf/sistema');

void ascoltaBloccoDiSistema() => _sistema.setMethodCallHandler((c) async {
  if (c.method == 'bloccato') chiudiVault();
});

/// Chiude il vault e azzera la chiave. Le connessioni aperte restano.
void chiudiVault() {
  bloccaVault();
  vaultCambiato.value++;
}

/// Dove sta il segreto: la passphrase segue la chiave del profilo, la password l'utente, che puo'
/// essere proprio della sessione.
RiferimentoVault riferimento(DatiConnessione d, String? archivio, {required bool passphrase}) =>
    RiferimentoVault(archivio: archivio, profilo: passphrase ? d.profilo : d.profiloPassword, sessione: d.sessione);

HostVault hostDi(DatiConnessione d) =>
    HostVault(protocollo: d.suSsh ? 'SSH' : d.protocollo, host: d.host, porta: d.porta);

/// Come procedere quando serve un segreto.
enum UsoVault { usa, digita, annulla }

/// Prova a usare il segreto salvato: chiede lo sblocco se il vault e' chiuso e la conferma se
/// l'host non e' ancora approvato. Senza vault, o senza segreto salvato, si digita come sempre.
Future<UsoVault> segretoDalVault(
  BuildContext context,
  DatiConnessione d, {
  required String? archivio,
  required bool passphrase,
}) async {
  if (!statoVault(archivio: archivio).esiste) return UsoVault.digita;
  final rif = riferimento(d, archivio, passphrase: passphrase);
  EsitoVault cerca() => cercaNelVault(rif: rif, passphrase: passphrase, destinazione: hostDi(d));
  var esito = cerca();
  if (esito == EsitoVault.chiuso) {
    final uso = await chiediSblocco(context, archivio, conDigita: true);
    if (uso != UsoVault.usa) return uso;
    esito = cerca();
  }
  switch (esito) {
    case EsitoVault.pronto:
      return UsoVault.usa;
    case EsitoVault.assente || EsitoVault.chiuso:
      return UsoVault.digita;
    case EsitoVault.daApprovare:
      if (!context.mounted) return UsoVault.annulla;
      final uso = await chiediApprovazione(
        context,
        hostDi(d),
        rif.profilo.isEmpty
            ? 'Host, porta o protocollo di questa sessione sono cambiati da quando hai salvato la password.'
            : 'La password del profilo «${rif.profilo}» non è ancora stata approvata per questo host.',
      );
      if (uso != UsoVault.usa || !context.mounted) return uso;
      // Con la finestra aperta il vault può essersi chiuso.
      final aperto = await chiediSblocco(context, archivio, conDigita: true);
      if (aperto == UsoVault.usa) approvaNelVault(rif: rif, host: [hostDi(d)]);
      return aperto;
  }
}

/// Crea o sblocca il vault se serve. Falso se l'utente rinuncia.
Future<bool> apriVault(BuildContext context, String? archivio) async {
  final stato = statoVault(archivio: archivio);
  if (stato.aperto) return true;
  if (!stato.esiste) return chiediCreazione(context, archivio);
  return await chiediSblocco(context, archivio) == UsoVault.usa;
}

/// Salva il segreto di una connessione riuscita, creando o sbloccando il vault se serve.
/// Con `nelProfilo` i dati usati sono appena stati salvati nel profilo, che diventa il proprietario
/// anche della password. Restituisce il messaggio da mostrare.
Future<String> salvaSegreto(
  BuildContext context,
  DatiConnessione d, {
  required String? archivio,
  required bool passphrase,
  required String segreto,
  bool nelProfilo = false,
}) async {
  final rif = riferimento(d, archivio, passphrase: passphrase || nelProfilo);
  const no = 'Connesso. Il segreto non è stato salvato nel vault.';
  if (!await apriVault(context, archivio)) return no;
  if (!context.mounted) return no;
  final approvati = passphrase ? [hostDi(d)] : await hostDaApprovare(context, d, rif);
  // Nel frattempo il timer puo' averlo chiuso.
  if (approvati == null || !context.mounted || !await apriVault(context, archivio)) return no;
  await salvaNelVault(rif: rif, passphrase: passphrase, segreto: segreto, approvati: approvati);
  vaultCambiato.value++;
  return passphrase ? 'Passphrase salvata nel vault' : 'Password salvata nel vault';
}

/// L'host della connessione e, se l'utente vuole, gli altri del profilo non ancora approvati.
/// `null` se la finestra non c'e' piu'. Richiede il vault aperto.
Future<List<HostVault>?> hostDaApprovare(BuildContext context, DatiConnessione d, RiferimentoVault rif) async {
  final archivio = rif.archivio;
  final approvati = [hostDi(d)];
  if (rif.profilo.isNotEmpty) {
    bool stesso(HostVault h) =>
        h.protocollo == hostDi(d).protocollo && h.host == d.host.trim().toLowerCase() && h.porta == d.porta;
    final gia = [
      for (final v in vociVault(archivio: archivio))
        if (v.ambito == 'profilo' && v.nome == rif.profilo && !v.passphrase) ...v.approvati.map(testoHost),
    ];
    final altri = [
      for (final h in hostDelProfilo(archivio: archivio, profilo: rif.profilo))
        if (!stesso(h) && !gia.contains(testoHost(h))) h,
    ];
    if (altri.isNotEmpty) {
      if (!context.mounted) return null;
      final tutti = await chiediAltriHost(
        context,
        altri,
        titolo: 'Usare la password anche per altri ${altri.length} host?',
        testo:
            'Sono gli altri host che usano il profilo «${rif.profilo}». Se scegli solo questo host, '
            'per ognuno arriverà una conferma alla prima connessione.',
      );
      if (tutti) approvati.addAll(altri);
    }
  }
  return approvati;
}

String testoHost(HostVault h) => '${h.protocollo} ${h.host}:${h.porta}';

Widget _nota(String t, {Key? key, Color colore = Osf.tenue}) => Align(
  alignment: Alignment.centerLeft,
  child: Text(
    t,
    key: key,
    style: TextStyle(color: colore, fontSize: 12),
  ),
);

/// Finestra con uno o piu' campi segreti e un'operazione che puo' fallire (Argon2id impiega
/// qualche decimo di secondo: intanto i pulsanti sono spenti). Vero se l'operazione riesce.
class FinestraPrincipale extends StatefulWidget {
  const FinestraPrincipale({
    super.key,
    required this.chiave,
    required this.titolo,
    required this.campi,
    required this.note,
    required this.conferma,
    required this.controlla,
    required this.esegui,
    this.altezza = 300,
    this.conDigita = false,
  });

  final String chiave;
  final String titolo;

  /// Chiave del widget ed etichetta di ogni campo.
  final List<(String, String)> campi;
  final List<String> note;
  final String conferma;

  /// Problema da mostrare prima di provare, `null` se va bene.
  final String? Function(List<String>) controlla;
  final Future<void> Function(List<String>) esegui;
  final double altezza;
  final bool conDigita;

  @override
  State<FinestraPrincipale> createState() => _FinestraPrincipaleState();
}

class _FinestraPrincipaleState extends State<FinestraPrincipale> {
  late final _campi = [for (final _ in widget.campi) TextEditingController()];
  String? _errore;
  bool _inCorso = false;

  @override
  void dispose() {
    for (final c in _campi) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _conferma() async {
    if (_inCorso) return;
    final valori = [for (final c in _campi) c.text];
    final problema = widget.controlla(valori);
    if (problema != null) {
      setState(() => _errore = problema);
      return;
    }
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      await widget.esegui(valori);
      vaultCambiato.value++;
      if (mounted) Navigator.pop(context, UsoVault.usa);
    } catch (e) {
      if (!mounted) return;
      _campi.first.clear();
      setState(() {
        _inCorso = false;
        _errore = testoErrore(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FinestraRidimensionabile(
      chiave: widget.chiave,
      larghezza: 460,
      altezza: widget.altezza,
      larghezzaMin: 360,
      altezzaMin: 220,
      titolo: Text(widget.titolo),
      contenuto: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: campiSpaziati([
            const SizedBox(height: 4),
            for (final n in widget.note) _nota(n),
            for (final (i, (chiave, etichetta)) in widget.campi.indexed)
              CampoTesto(
                key: Key(chiave),
                controller: _campi[i],
                segreto: true,
                autofocus: i == 0,
                decoration: InputDecoration(labelText: etichetta),
                onSubmitted: (_) => _conferma(),
              ),
            // Dopo i campi: se comparisse prima, i campi verrebbero ricreati perdendo la tastiera.
            if (_errore case final e?) _nota(e, key: const Key('vault:errore'), colore: Osf.errore),
          ]),
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('vault:annulla'),
          onPressed: _inCorso ? null : () => Navigator.pop(context, UsoVault.annulla),
          child: const Text('Annulla'),
        ),
        if (widget.conDigita)
          TextButton(
            key: const Key('vault:digita'),
            onPressed: _inCorso ? null : () => Navigator.pop(context, UsoVault.digita),
            child: const Text('Digita a mano'),
          ),
        FilledButton(
          key: const Key('vault:conferma'),
          onPressed: _inCorso ? null : _conferma,
          child: Text(_inCorso ? 'Attendi...' : widget.conferma),
        ),
      ],
    );
  }
}

Future<UsoVault> mostraFinestra(BuildContext context, Widget finestra) async {
  if (!context.mounted) return UsoVault.annulla;
  final r = await showDialog<UsoVault>(context: context, barrierDismissible: false, builder: (_) => finestra);
  return r ?? UsoVault.annulla;
}

/// Una sola richiesta di sblocco alla volta: con piu' schede in connessione le altre attendono.
Future<void>? _sbloccoInCorso;

Future<UsoVault> chiediSblocco(BuildContext context, String? archivio, {bool conDigita = false}) async {
  while (_sbloccoInCorso != null) {
    await _sbloccoInCorso;
  }
  if (statoVault(archivio: archivio).aperto) return UsoVault.usa;
  if (!context.mounted) return UsoVault.annulla;
  final richiesta = mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'vault-sblocca',
      titolo: 'Sblocca il vault',
      altezza: 250,
      campi: const [('vault:principale', 'Password principale')],
      note: const [],
      conferma: 'Sblocca',
      conDigita: conDigita,
      controlla: (v) => v[0].isEmpty ? 'Scrivi la password principale.' : null,
      esegui: (v) => sbloccaVault(archivio: archivio, principale: v[0]),
    ),
  );
  _sbloccoInCorso = richiesta;
  try {
    return await richiesta;
  } finally {
    _sbloccoInCorso = null;
  }
}

String? _controllaNuova(String nuova, String ripetuta) {
  final minimo = minimoPrincipale();
  if (nuova.runes.length < minimo) return 'Servono almeno $minimo caratteri.';
  if (nuova != ripetuta) return 'Le due password non coincidono.';
  return null;
}

const _avvisoPersa =
    'Non si può recuperare: se la dimentichi, i segreti salvati vanno reinseriti. Sessioni e profili restano.';

/// Vero se il vault e' stato creato.
Future<bool> chiediCreazione(BuildContext context, String? archivio) async =>
    await mostraFinestra(
      context,
      FinestraPrincipale(
        chiave: 'vault-crea',
        titolo: 'Crea il vault',
        altezza: 350,
        campi: const [('vault:nuova', 'Password principale'), ('vault:ripeti', 'Ripeti la password')],
        note: [
          'Scegli la password principale che protegge le credenziali salvate, di almeno ${minimoPrincipale()} caratteri.',
          _avvisoPersa,
        ],
        conferma: 'Crea',
        controlla: (v) => _controllaNuova(v[0], v[1]),
        esegui: (v) => creaVault(archivio: archivio, principale: v[0]),
      ),
    ) ==
    UsoVault.usa;

Future<void> chiediCambio(BuildContext context, String? archivio) async {
  final esito = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'vault-cambia',
      titolo: 'Cambia la password principale',
      altezza: 380,
      campi: const [
        ('vault:attuale', 'Password attuale'),
        ('vault:nuova', 'Password nuova'),
        ('vault:ripeti', 'Ripeti la password nuova'),
      ],
      note: const [_avvisoPersa],
      conferma: 'Cambia',
      controlla: (v) => _controllaNuova(v[1], v[2]),
      esegui: (v) => cambiaPrincipaleVault(archivio: archivio, vecchia: v[0], nuova: v[1]),
    ),
  );
  if (esito == UsoVault.usa && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password principale cambiata')));
  }
}

/// Conferma prima di inviare un segreto salvato a un host nuovo; `perche` spiega cosa e' cambiato.
Future<UsoVault> chiediApprovazione(BuildContext context, HostVault host, String perche) => mostraFinestra(
  context,
  Builder(
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'vault-approva',
      larghezza: 480,
      altezza: 260,
      larghezzaMin: 360,
      altezzaMin: 220,
      titolo: const Text('Inviare la password salvata a questo host?'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text(
              testoHost(host),
              key: const Key('vault:host'),
              style: const TextStyle(fontFamily: Osf.mono),
            ),
            const SizedBox(height: 8),
            Text(perche),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(ctx, UsoVault.annulla), child: const Text('Annulla')),
        TextButton(
          key: const Key('vault:digita'),
          onPressed: () => Navigator.pop(ctx, UsoVault.digita),
          child: const Text('Digita a mano'),
        ),
        FilledButton(
          key: const Key('vault:approva'),
          onPressed: () => Navigator.pop(ctx, UsoVault.usa),
          child: const Text('Approva'),
        ),
      ],
    ),
  ),
);

/// Vero = approva gli host elencati.
Future<bool> chiediAltriHost(
  BuildContext context,
  List<HostVault> altri, {
  required String titolo,
  required String testo,
  String rifiuto = 'Solo questo host',
}) async =>
    await mostraFinestra(
      context,
      Builder(
        builder: (ctx) => FinestraRidimensionabile(
          chiave: 'vault-altri-host',
          larghezza: 520,
          altezza: 420,
          larghezzaMin: 380,
          altezzaMin: 260,
          titolo: Text(titolo),
          contenuto: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text(testo),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  children: [
                    for (final h in altri)
                      Text(testoHost(h), style: const TextStyle(fontFamily: Osf.mono, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          azioni: [
            TextButton(
              key: const Key('vault:solo-questo'),
              onPressed: () => Navigator.pop(ctx, UsoVault.digita),
              child: Text(rifiuto),
            ),
            FilledButton(
              key: const Key('vault:tutti'),
              onPressed: () => Navigator.pop(ctx, UsoVault.usa),
              child: const Text('Approva tutti'),
            ),
          ],
        ),
      ),
    ) ==
    UsoVault.usa;

/// Elenco dei segreti salvati (mai i valori), con eliminazione.
Future<void> mostraVoci(BuildContext context, String? archivio) async {
  if (await chiediSblocco(context, archivio) != UsoVault.usa || !context.mounted) return;
  String? errore;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) {
        var voci = const <VoceVault>[];
        try {
          voci = vociVault(archivio: archivio);
        } catch (e) {
          errore = testoErrore(e);
        }
        return FinestraRidimensionabile(
          chiave: 'vault-voci',
          larghezza: 560,
          altezza: 420,
          larghezzaMin: 380,
          altezzaMin: 260,
          titolo: const Text('Segreti salvati'),
          contenuto: Column(
            children: [
              if (errore case final e?) _nota(e, key: const Key('vault:errore'), colore: Osf.errore),
              Expanded(
                child: voci.isEmpty
                    ? const Center(
                        child: Text('Nessun segreto salvato', style: TextStyle(color: Osf.tenue)),
                      )
                    : ListView(
                        children: [
                          for (final v in voci)
                            ListTile(
                              key: Key('vault-voce:${v.nome}:${v.passphrase ? 'passphrase' : 'password'}'),
                              dense: true,
                              title: Text(v.nome.isEmpty ? 'Non più in uso' : v.nome),
                              subtitle: Tooltip(
                                message: v.approvati.take(20).map(testoHost).join('\n'),
                                child: Text(
                                  [
                                    v.ambito,
                                    if (v.passphrase)
                                      'passphrase della chiave'
                                    else if (v.esterno case final titolo?)
                                      'password da Dashlane, voce «$titolo»'
                                    else
                                      'password',
                                    if (!v.passphrase) '${v.approvati.length} host approvati',
                                  ].join(' · '),
                                  style: const TextStyle(color: Osf.tenue, fontSize: 12),
                                ),
                              ),
                              trailing: IconButton(
                                key: Key('vault-elimina:${v.nome}'),
                                tooltip: 'Elimina i segreti di questa voce',
                                icon: const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => aggiorna(() {
                                  try {
                                    eliminaDalVault(archivio: archivio, ambito: v.ambito, id: v.id);
                                    errore = null;
                                  } catch (e) {
                                    errore = testoErrore(e);
                                  }
                                }),
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
          azioni: [
            FilledButton(
              key: const Key('vault:chiudi-voci'),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Chiudi'),
            ),
          ],
        );
      },
    ),
  );
}
