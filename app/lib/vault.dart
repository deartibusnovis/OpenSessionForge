// Vault delle credenziali (R04): creazione, sblocco, scelta degli host, elenco delle voci.
// I segreti salvati non arrivano mai qui: le connessioni passano un riferimento e li legge Rust.

import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/avvio.dart';
import 'package:osf_app/src/rust/api/esporta.dart';
import 'package:osf_app/src/rust/api/hello.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';

/// Cambia a ogni apertura, chiusura o creazione del vault: lo ascoltano barra e menu.
final vaultCambiato = ValueNotifier(0);

/// Scelta dell'utente: dopo la password principale, Windows Hello riapre il vault fino alla chiusura
/// dell'app. La salva `main.dart`.
final helloAttivo = ValueNotifier(false);

/// Dopo un accesso con la password principale prepara Hello, se l'utente l'ha scelto: compare la sua
/// richiesta. Il vault resta aperto comunque; restituisce il problema da mostrare, se c'e'.
Future<String?> preparaSeAttivo(String? archivio) async {
  try {
    // La scelta puo' arrivare da un PC Windows con la cartella dei dati: dove Hello non c'e' non conta.
    if (!helloAttivo.value || (!Platform.isWindows && !await helloDisponibile())) {
      dimenticaHello();
    } else if (statoVault(archivio: archivio).aperto && !helloPronto(archivio: archivio)) {
      await preparaHello(archivio: archivio);
    }
    return null;
  } catch (e) {
    return 'Windows Hello non riaprirà il vault: ${testoErrore(e)}';
  }
}

/// Dal runner arriva `bloccato` quando si blocca lo schermo del PC, per esempio con Win+L.
const _sistema = MethodChannel('osf/sistema');

void ascoltaBloccoDiSistema() => _sistema.setMethodCallHandler((c) async {
  if (c.method != 'bloccato') return;
  bloccaVaultConLoSchermo();
  vaultCambiato.value++;
});

/// Chiude il vault e azzera la chiave: serve la password principale, anche al prossimo avvio. Le
/// connessioni aperte restano.
void chiudiVault() {
  bloccaVault();
  vaultCambiato.value++;
}

/// All'avvio dell'app apre il vault, se l'utente l'ha scelto. Intanto chi chiede lo sblocco aspetta.
/// Restituisce il problema da mostrare, se c'e'.
Future<String?> apriAllAvvio(String? archivio) async {
  try {
    if (!vaultDaSolo(archivio: archivio)) return null;
    final apertura = apriVaultDaSolo(archivio: archivio);
    _sbloccoInCorso = apertura.then<void>((_) {}, onError: (_) {});
    try {
      return switch (await apertura) {
        EsitoAvvio.nonQui =>
          'Il vault non si apre più da solo: la scelta valeva per un altro PC o utente. '
              'Si riaccende in Opzioni › Blocco e sicurezza.',
        EsitoAvvio.aperto || EsitoAvvio.chiuso => null,
      };
    } finally {
      _sbloccoInCorso = null;
      vaultCambiato.value++;
    }
  } catch (e) {
    return 'Il vault non si è aperto da solo: ${testoErrore(e)}';
  }
}

/// Applica la scelta di Opzioni. Per aprirlo da solo serve la password principale.
Future<void> scegliAvvio(BuildContext context, String? archivio, {required bool chiuso}) async {
  final messaggi = ScaffoldMessenger.maybeOf(context);
  if (chiuso) {
    try {
      await disattivaVaultDaSolo(archivio: archivio);
    } catch (e) {
      messaggi?.showSnackBar(SnackBar(content: Text('Scelta non salvata: ${testoErrore(e)}')));
    }
    return;
  }
  final esito = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'vault-avvio',
      titolo: 'Apri il vault da solo all\'avvio',
      altezza: 370,
      campi: const [('vault:principale', 'Password principale')],
      note: [
        'Dal prossimo avvio, su questo PC, il vault si apre senza password. La chiave la protegge il tuo account di '
            '${Platform.isWindows ? 'Windows' : 'sistema'}.',
        'Chi usa il tuo account, o un programma malevolo che ci gira, può usare le password salvate.',
        'Se chiudi il vault a mano, con il blocco dell\'app o a tempo, al prossimo avvio la password serve ancora.',
      ],
      conferma: 'Attiva',
      controlla: (v) => v[0].isEmpty ? 'Scrivi la password principale.' : null,
      esegui: (v) => attivaVaultDaSolo(archivio: archivio, principale: v[0]),
    ),
  );
  if (esito == UsoVault.usa) {
    messaggi?.showSnackBar(const SnackBar(content: Text('Dal prossimo avvio il vault si apre da solo')));
  }
}

/// Dove sta il segreto: la passphrase segue la chiave del profilo, la password l'utente, che puo'
/// essere proprio della sessione.
RiferimentoVault riferimento(DatiConnessione d, String? archivio, {required bool passphrase}) =>
    RiferimentoVault(archivio: archivio, profilo: passphrase ? d.profilo : d.profiloPassword, sessione: d.sessione);

/// Da dove arriva la password, in breve; `null` se non si puo' leggere.
String? testoOrigine(RiferimentoVault rif) {
  try {
    final o = originePassword(rif: rif);
    return switch (o.stato) {
      StatoOrigine.dashlane => 'Password da Dashlane, voce «${o.voce}»',
      StatoOrigine.nelVault => 'Password nel vault di OSF',
      StatoOrigine.chiesta => 'Password chiesta a ogni connessione',
      StatoOrigine.vaultChiuso => 'Password: vault chiuso, aprilo per vedere da dove arriva',
    };
  } catch (_) {
    return null;
  }
}

HostVault hostDi(DatiConnessione d) =>
    HostVault(protocollo: d.suSsh ? 'SSH' : d.protocollo, host: d.host, porta: d.porta);

/// La sessione è stata disattivata nell'elenco: non ci si collega.
class SessioneDisattivata implements Exception {
  const SessioneDisattivata();

  @override
  String toString() => 'Host disattivato: per collegarti attivalo dall\'elenco, tasto destro › Attiva host';
}

/// Per aprire la sessione deve rispondere l'utente, ma l'ha aperta un agente AI e non si mostrano finestre:
/// chi sta scrivendo altrove non deve trovarsi a rispondere a una domanda che non ha fatto.
class ServeUtente implements Exception {
  const ServeUtente(this.motivo);
  final String motivo;

  @override
  String toString() => 'Serve l\'utente: $motivo';
}

const _vaultChiuso = ServeUtente('il vault è chiuso');

/// Come procedere quando serve un segreto.
enum UsoVault { usa, digita, annulla }

/// Prova a usare il segreto salvato: chiede lo sblocco se il vault e' chiuso e la conferma se
/// l'host non e' ancora approvato. Senza vault, o senza segreto salvato, si digita come sempre.
/// Con `daSola` non chiede nulla: lancia [ServeUtente].
Future<UsoVault> segretoDalVault(
  BuildContext context,
  DatiConnessione d, {
  required String? archivio,
  required bool passphrase,
  bool daSola = false,
}) async {
  if (!statoVault(archivio: archivio).esiste) return UsoVault.digita;
  final rif = riferimento(d, archivio, passphrase: passphrase);
  EsitoVault cerca() => cercaNelVault(rif: rif, passphrase: passphrase, destinazione: hostDi(d));
  var esito = cerca();
  if (esito == EsitoVault.chiuso) {
    if (daSola) throw _vaultChiuso;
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
      if (daSola) throw const ServeUtente('la password salvata non è ancora approvata per questo host');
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

/// Crea o sblocca il vault se serve. Falso se l'utente rinuncia. Con `daSola` non chiede nulla: lancia [ServeUtente].
Future<bool> apriVault(BuildContext context, String? archivio, {bool daSola = false}) async {
  final stato = statoVault(archivio: archivio);
  if (stato.aperto) return true;
  if (daSola) throw _vaultChiuso;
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
    this.conHello,
    this.sceltaHello = false,
    this.errore,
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

  /// Al posto della password: vero se riesce, falso se l'utente annulla Hello.
  final Future<bool> Function()? conHello;

  /// Mostra la casella per usare Hello le prossime volte.
  final bool sceltaHello;

  /// Problema da mostrare già all'apertura.
  final String? errore;

  @override
  State<FinestraPrincipale> createState() => _FinestraPrincipaleState();
}

class _FinestraPrincipaleState extends State<FinestraPrincipale> {
  late final _campi = [for (final _ in widget.campi) TextEditingController()];
  late String? _errore = widget.errore;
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
    await _prova(() async {
      await widget.esegui(valori);
      return true;
    });
  }

  Future<void> _usaHello() async {
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    await _prova(widget.conHello!);
  }

  Future<void> _prova(Future<bool> Function() azione) async {
    try {
      final riuscita = await azione();
      vaultCambiato.value++;
      if (!mounted) return;
      if (riuscita) return Navigator.pop(context, UsoVault.usa);
      setState(() => _inCorso = false);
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
            if (widget.sceltaHello)
              ValueListenableBuilder(
                valueListenable: helloAttivo,
                builder: (_, attivo, _) => CheckboxListTile(
                  key: const Key('vault:hello-scelta'),
                  value: attivo,
                  onChanged: _inCorso ? null : (v) => helloAttivo.value = v ?? false,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Poi riapri con Windows Hello'),
                  subtitle: const Text('Vale fino alla chiusura dell\'app. Hello chiede subito una conferma.'),
                ),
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
        if (widget.conHello != null)
          TextButton(
            key: const Key('vault:hello'),
            onPressed: _inCorso ? null : _usaHello,
            child: const Text('Windows Hello'),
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
  final richiesta = _sblocco(context, archivio, conDigita: conDigita);
  _sbloccoInCorso = richiesta;
  try {
    return await richiesta;
  } finally {
    _sbloccoInCorso = null;
  }
}

/// Prima Hello, se puo'; se l'utente annulla, o qualcosa non va, la password principale.
Future<UsoVault> _sblocco(BuildContext context, String? archivio, {required bool conDigita}) async {
  String? errore;
  if (helloPronto(archivio: archivio)) {
    try {
      if (await apriConHello(archivio: archivio)) {
        vaultCambiato.value++;
        return UsoVault.usa;
      }
    } catch (e) {
      errore = 'Windows Hello: ${testoErrore(e)}';
    }
  }
  final disponibile = await helloDisponibile();
  if (!context.mounted) return UsoVault.annulla;
  final messaggi = ScaffoldMessenger.maybeOf(context);
  String? problema;
  final esito = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'vault-sblocca',
      titolo: 'Sblocca il vault',
      altezza: disponibile ? 310 : 250,
      campi: const [('vault:principale', 'Password principale')],
      note: const [],
      conferma: 'Sblocca',
      conDigita: conDigita,
      conHello: helloPronto(archivio: archivio) ? () => apriConHello(archivio: archivio) : null,
      sceltaHello: disponibile,
      errore: errore,
      controlla: (v) => v[0].isEmpty ? 'Scrivi la password principale.' : null,
      esegui: (v) async {
        await sbloccaVault(archivio: archivio, principale: v[0]);
        problema = await preparaSeAttivo(archivio);
      },
    ),
  );
  if (problema case final p?) messaggi?.showSnackBar(SnackBar(content: Text(p)));
  return esito;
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
      esegui: (v) async {
        await cambiaPrincipaleVault(archivio: archivio, vecchia: v[0], nuova: v[1]);
        await preparaSeAttivo(archivio);
      },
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

/// Il cestino di una riga toglie tutto cio' che il vault ha per quel profilo o sessione.
String _cosaElimina(VoceVault v, List<VoceVault> voci) {
  final sue = voci.where((x) => x.ambito == v.ambito && x.id == v.id);
  if (!sue.any((x) => x.esterno != null)) return 'Elimina i segreti di questa voce';
  final conPassphrase = sue.any((x) => x.passphrase);
  return [
    'Toglie collegamento e host approvati${conPassphrase ? ', e la passphrase della chiave' : ''}.',
    'La voce in Dashlane resta.',
  ].join('\n');
}

/// Elenco dei segreti salvati (mai i valori) e dei collegamenti a Dashlane, con eliminazione.
Future<void> mostraVoci(BuildContext context, String? archivio) async {
  if (await chiediSblocco(context, archivio) != UsoVault.usa || !context.mounted) return;
  String? errore;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) {
        var voci = const <VoceVault>[];
        var inChiaro = const <String>[];
        try {
          voci = vociVault(archivio: archivio);
          inChiaro = esportazioniInChiaro(archivio: archivio);
        } catch (e) {
          errore = testoErrore(e);
        }
        return FinestraRidimensionabile(
          chiave: 'vault-voci',
          larghezza: 560,
          altezza: 420,
          larghezzaMin: 380,
          altezzaMin: 260,
          titolo: const Text('Segreti e collegamenti'),
          contenuto: Column(
            children: [
              if (errore case final e?) _nota(e, key: const Key('vault:errore'), colore: Osf.errore),
              for (final f in inChiaro)
                Row(
                  children: [
                    Expanded(
                      child: _nota(
                        'File con password in chiaro ancora sul disco: $f',
                        key: const Key('vault:in-chiaro'),
                        colore: Osf.sovrascritto,
                      ),
                    ),
                    TextButton(
                      key: const Key('vault:elimina-in-chiaro'),
                      onPressed: () => aggiorna(() {
                        try {
                          eliminaEsportazione(archivio: archivio, percorso: f);
                          errore = null;
                        } catch (e) {
                          errore = testoErrore(e);
                        }
                      }),
                      child: const Text('Elimina il file'),
                    ),
                  ],
                ),
              Expanded(
                child: voci.isEmpty
                    ? const Center(
                        child: Text('Nessun segreto o collegamento', style: TextStyle(color: Osf.tenue)),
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
                                      'collegamento alla voce «$titolo», la password resta in Dashlane'
                                    else
                                      'password',
                                    if (!v.passphrase) '${v.approvati.length} host approvati',
                                  ].join(' · '),
                                  style: const TextStyle(color: Osf.tenue, fontSize: 12),
                                ),
                              ),
                              trailing: IconButton(
                                key: Key('vault-elimina:${v.nome}'),
                                tooltip: _cosaElimina(v, voci),
                                icon: const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => aggiorna(() {
                                  try {
                                    eliminaDalVault(archivio: archivio, ambito: v.ambito, id: v.id);
                                    vaultCambiato.value++;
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
