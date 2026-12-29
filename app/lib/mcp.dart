// Agenti AI collegati all'app (R17): consensi, abbinamento, conferma dei comandi, elenco, registro e revoca.
// Il server sta in Rust; qui ci sono gli schermi e le finestre di dialogo.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/mcp_testo.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/mcp.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';
import 'package:xterm/xterm.dart';

/// Proprietà ereditabile di cartelle e sessioni, con il suo unico valore (come nel core).
const proprietaAi = 'accesso AI';
const aiSolaLettura = 'sola lettura';
const aiApertura = 'può aprirle';

/// Cosa dice l'albero di una sessione.
enum ConsensoAi {
  mai,
  letture,

  /// Letture, e un agente può aprire la sessione da sé.
  aperture,
  nonDetto;

  /// Nelle sue schede si può permettere di scrivere.
  bool get siScrive => this == aperture || this == nonDetto;
}

ConsensoAi consensoDi(VoceAlbero? v) {
  final p = v?.proprieta.where((p) => p.nome == proprietaAi).firstOrNull;
  if (p == null || p.origine == 'predefinito') return ConsensoAi.nonDetto;
  return switch (p.valore) {
    aiSolaLettura => ConsensoAi.letture,
    aiApertura => ConsensoAi.aperture,
    _ => ConsensoAi.mai,
  };
}

/// Quanto dura «Consenti per 10 minuti» su una scheda.
const durataSenzaConferma = Duration(minutes: 10);

/// In una scheda l'utente ha sospeso le conferme.
class SenzaConferma {
  /// Fino a `fine` sull'orologio dell'app; `ora` è quella da mostrare. Un blocco o una disconnessione la chiudono.
  const SenzaConferma.finoA(Duration this.fine, String this.ora);

  /// Finché si chiude la scheda, anche dopo un blocco o una riconnessione.
  const SenzaConferma.sempre() : fine = null, ora = null;

  final Duration? fine;
  final String? ora;

  bool get aTempo => fine != null;
  bool vale(Duration adesso) => fine == null || adesso < fine!;
}

/// Una finestra può collegarsi da sé o staccarsi, ma non scavalca il «mai» dell'albero.
bool aiPuoLeggere(ConsensoAi albero, {required bool? scheda, required bool tutte}) =>
    albero != ConsensoAi.mai && (scheda ?? (tutte || albero != ConsensoAi.nonDetto));

/// Segreti di una scheda, tenuti in Rust.
class NascostiRust implements ElencoNascosti {
  NascostiRust(this.segreti);
  final SegretiNascosti segreti;

  @override
  void aggiungi(String testo) => segreti.aggiungi(testo: testo);

  @override
  void dubita(String testo) => segreti.dubita(testo: testo);

  @override
  void visto(String testo) => segreti.visto(testo: testo);
}

/// Ciò che un agente riceve di un terminale, senza i segreti.
TestoMcp leggiPerAgente(
  Terminal t,
  SegretiNascosti segreti,
  LetturaMcp cosa, {
  required String nome,
  required String stato,
  bool inCorso = false,
}) {
  final l = cosa.schermo ? leggiSchermo(t) : leggiRighe(t, da: cosa.da, massimo: cosa.massimo);
  return TestoMcp(
    nome: nome,
    stato: stato,
    righe: segreti.filtra(
      righe: [for (final r in l.righe) RigaTesto(testo: r.testo, continua: r.continua, piena: r.piena)],
    ),
    segno: l.segno,
    restano: l.restano,
    ripartito: l.ripartito,
    colonne: t.viewWidth,
    altezza: t.viewHeight,
    schermoIntero: t.isUsingAltBuffer,
    inCorso: inCorso,
  );
}

/// Cartella con il recapito dell'app per il ponte; sostituibile nelle prove.
String? cartellaMcp;

/// Il server dell'app. Avvisa quando cambiano scelte o abbinamenti.
class AgentiAi extends ChangeNotifier {
  static AgentiAi? _corrente;

  StatoMcp _stato = const StatoMcp(attivo: false, tutte: false, aperte: InvioMcp.no, aperteCompleto: false, client: []);
  String? _archivio;
  bool _smontato = false;

  bool get attivo => _stato.attivo;
  bool get tutte => _stato.tutte;

  /// Cosa si può scrivere nelle schede che un agente apre.
  InvioMcp get aperte => _stato.aperte;
  bool get aperteCompleto => _stato.aperteCompleto;
  List<ClientMcp> get client => _stato.client;
  String? get archivio => _archivio;

  /// Un errore in una delle funzioni arriverebbe a Rust come un guasto: vale come un no.
  Future<void> avvia({
    required String? archivio,
    required Future<bool> Function(String nome) abbina,
    required List<FinestraMcp> Function() finestre,
    required Future<TestoMcp?> Function(String chiave, LetturaMcp cosa) leggi,
    required Future<bool> Function(String chiave, ConfermaMcp cosa) conferma,
    required Future<EsitoMcp> Function(String chiave, ScritturaMcp cosa) scrivi,
    required List<String> Function() apribili,
    required Future<AperturaMcp> Function(String sessione, Duration attesa) apri,
  }) async {
    _corrente = this;
    _archivio = archivio;
    T prova<T>(T Function() f, T altrimenti) {
      if (_smontato) return altrimenti;
      try {
        return f();
      } catch (_) {
        return altrimenti;
      }
    }

    try {
      await avviaMcp(
        archivio: archivio,
        cartella: cartellaMcp,
        abbina: (nome) async {
          try {
            final si = !_smontato && await abbina(nome);
            // Rust salva subito dopo la risposta.
            Timer(const Duration(milliseconds: 300), aggiorna);
            return si;
          } catch (_) {
            return false;
          }
        },
        finestre: () => prova(finestre, const []),
        leggi: (chiave, cosa) async {
          try {
            return _smontato ? null : await leggi(chiave, cosa);
          } catch (_) {
            return null;
          }
        },
        conferma: (chiave, cosa) async {
          try {
            return !_smontato && await conferma(chiave, cosa);
          } catch (_) {
            return false;
          }
        },
        chiudiConferma: () async => _ConfermaState.chiudiAperta(),
        invia: (chiave, cosa) async {
          try {
            return _smontato ? const EsitoMcp(errore: 'L\'app si sta chiudendo.') : await scrivi(chiave, cosa);
          } catch (_) {
            return const EsitoMcp(errore: 'Invio non riuscito: leggi lo schermo prima di riprovare.');
          }
        },
        apribili: () => prova(apribili, const []),
        apri: (sessione, secondi) async {
          try {
            return _smontato
                ? const AperturaMcp(errore: 'L\'app si sta chiudendo.')
                : await apri(sessione, Duration(seconds: secondi));
          } catch (_) {
            return const AperturaMcp(errore: 'Apertura non riuscita: guarda list_sessions prima di riprovare.');
          }
        },
      );
      aggiorna();
      // Dopo un aggiornamento anche la copia del ponte va rinnovata.
      if (attivo) await ponteMcp();
    } finally {
      aggiorna();
    }
  }

  void aggiorna() {
    if (_smontato) return;
    _stato = statoMcp();
    notifyListeners();
  }

  Future<void> attiva(bool si) async {
    try {
      await attivaMcp(si: si);
    } finally {
      aggiorna();
    }
  }

  void _subito(void Function() f) {
    try {
      f();
    } finally {
      aggiorna();
    }
  }

  void revoca(String id) => _subito(() => revocaMcp(id: id));
  void togliTutte() => _subito(togliTutteMcp);
  void scegliAperte(InvioMcp i) => _subito(() => scegliAperteMcp(invio: i));
  void scegliAperteCompleto() => _subito(scegliAperteCompletoMcp);
  void scollegaTutto() => _subito(scollegaTuttoMcp);

  @override
  void dispose() {
    _smontato = true;
    if (_corrente == this) {
      _corrente = null;
      fermaMcp();
    }
    super.dispose();
  }
}

/// «AI» se un agente legge soltanto, «AI attiva» se può scrivere, su una scheda o un riquadro; un clic scollega subito.
class SegnoAgente extends StatelessWidget {
  const SegnoAgente({
    super.key,
    required this.onScollega,
    this.invio = InvioMcp.no,
    this.senzaConferma,
    this.completo = false,
  });

  final VoidCallback onScollega;

  /// Se può scrivere il segno cambia colore e testo.
  final InvioMcp invio;

  /// Se l'utente ha sospeso le conferme.
  final SenzaConferma? senzaConferma;

  /// Controllo completo: non chiede mai.
  final bool completo;

  @override
  Widget build(BuildContext context) {
    final scrive = invio != InvioMcp.no;
    final pieno = scrive && completo;
    final libera = scrive ? senzaConferma : null;
    final colore = pieno ? Osf.errore : (scrive ? Osf.sovrascritto : Osf.accento);
    final cosa = switch (invio) {
      _ when pieno =>
        'scrive senza chiedere mai, nemmeno per cancellare o riavviare. Per toglierle il controllo completo: '
            'tasto destro sulla scheda',
      _ when libera != null =>
        '${libera.aTempo ? 'fino alle ${libera.ora}' : 'finché chiudi la scheda'} scrive senza conferme, '
            'salvo cancellazioni, dischi e spegnimenti. Per tornare a confermare: tasto destro sulla scheda',
      InvioMcp.no => 'può leggere schermo e scrollback',
      InvioMcp.conferma => 'legge, e scrive ciò che confermi',
      InvioMcp.rischio => 'legge e scrive; confermi solo i comandi a rischio',
    };
    return Tooltip(
      message: '${scrive ? 'AI attiva' : 'AI collegata, sola lettura'}: $cosa. Clic per scollegare',
      child: InkWell(
        onTap: onScollega,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: pieno ? Osf.rossoPieno : (scrive ? colore.withValues(alpha: 0.15) : Osf.bluSfondo),
            border: Border.all(color: colore),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            pieno
                ? 'AI · controllo completo'
                : '${scrive ? 'AI attiva' : 'AI'}${switch (libera) {
                    null => '',
                    SenzaConferma(:final ora?) => ' · libera fino alle $ora',
                    _ => ' · senza conferme',
                  }}',
            style: TextStyle(
              fontSize: 11,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: pieno ? Colors.white : colore,
            ),
          ),
        ),
      ),
    );
  }
}

/// Quanto resta aperta la richiesta di abbinamento, come in `osf-mcp`.
const attesaAbbinamento = Duration(seconds: 45);

/// Il nome da mostrare per un programma. Claude Desktop si presenta ai server della sua configurazione come
/// `local-agent-mode-` più il nome che il server ha lì. Abbinamento e registro tengono il nome dichiarato.
String nomeProgramma(String dichiarato) {
  if (dichiarato.isEmpty) return 'Programma senza nome';
  return dichiarato.startsWith('local-agent-mode-') ? 'Claude Desktop' : dichiarato;
}

/// Chiede se abbinare un programma. Senza risposta si chiude da sé e vale come un no.
Future<bool> chiediAbbinamento(BuildContext context, String nome) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _Abbinamento(nome)) ?? false;

class _Abbinamento extends StatefulWidget {
  const _Abbinamento(this.nome);
  final String nome;

  @override
  State<_Abbinamento> createState() => _AbbinamentoState();
}

/// Una domanda che arriva da sé, a cui si risponde entro un tempo.
mixin _Domanda<W extends StatefulWidget, R> on State<W> {
  /// Vale anche per chi non risponde.
  R get _rifiuto;

  /// Compare mentre si sta facendo altro: un clic già partito non deve accettare.
  bool _pronto = false;
  late final Timer _attesa = Timer(const Duration(seconds: 1), () => setState(() => _pronto = true));
  late final Timer _scadenza = Timer(attesaAbbinamento, () => _chiudi(_rifiuto));

  @override
  void initState() {
    super.initState();
    _attesa;
    _scadenza;
  }

  @override
  void dispose() {
    _attesa.cancel();
    _scadenza.cancel();
    super.dispose();
  }

  void _chiudi(R risposta) {
    final rotta = ModalRoute.of(context);
    if (rotta == null || !rotta.isActive) return;
    // Sopra può esserci un'altra finestra: si chiude questa, non quella.
    rotta.isCurrent ? Navigator.pop(context, risposta) : Navigator.of(context).removeRoute(rotta, risposta);
  }
}

class _AbbinamentoState extends State<_Abbinamento> with _Domanda<_Abbinamento, bool> {
  @override
  bool get _rifiuto => false;

  @override
  Widget build(BuildContext context) => PopScope(
    // Esc premuto in vim non deve rispondere qui.
    canPop: false,
    child: FinestraRidimensionabile(
      chiave: 'ai-abbina',
      larghezza: 480,
      altezza: 300,
      larghezzaMin: 380,
      altezzaMin: 240,
      titolo: const Text('Un agente AI chiede di collegarsi'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              nomeProgramma(widget.nome),
              key: const Key('ai:nome-client'),
              style: const TextStyle(fontFamily: Osf.mono, fontSize: 15, fontWeight: FontWeight.w600),
            ),
            if (widget.nome.isNotEmpty && nomeProgramma(widget.nome) != widget.nome)
              Text(
                'Si presenta come «${widget.nome}».',
                key: const Key('ai:nome-dichiarato'),
                style: const TextStyle(color: Osf.attenuato, fontSize: 12.5),
              ),
            const Text(
              'Accetta solo se l\'hai avviato tu adesso: il nome lo dichiara il programma e l\'app non può verificarlo.',
            ),
            const Text(
              'Leggerà soltanto le finestre che colleghi. Scriverà e aprirà sessioni solo dove glielo permetti.',
              style: TextStyle(color: Osf.attenuato, fontSize: 12.5),
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(key: const Key('ai:rifiuta'), onPressed: () => _chiudi(false), child: const Text('Rifiuta')),
        FilledButton(
          key: const Key('ai:accetta'),
          onPressed: _pronto ? () => _chiudi(true) : null,
          child: const Text('Accetta'),
        ),
      ],
    ),
  );
}

enum RispostaComando {
  no,
  si,

  /// Sì, e per [durataSenzaConferma] in questa scheda non si chiede più.
  siPerUnPo,

  /// Sì, e finché si chiude la scheda non si chiede più.
  siSempre,
}

/// Chiede se un comando può partire. Senza risposta si chiude da sé e vale come un no.
Future<RispostaComando> confermaComando(
  BuildContext context,
  ConfermaMcp cosa, {
  required String finestra,
  required String sessione,
}) async =>
    await showDialog<RispostaComando>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Conferma(cosa, finestra: finestra, sessione: sessione),
    ) ??
    RispostaComando.no;

class _Conferma extends StatefulWidget {
  const _Conferma(this.cosa, {required this.finestra, required this.sessione});
  final ConfermaMcp cosa;
  final String finestra;
  final String sessione;

  @override
  State<_Conferma> createState() => _ConfermaState();
}

class _ConfermaState extends State<_Conferma> with _Domanda<_Conferma, RispostaComando> {
  @override
  RispostaComando get _rifiuto => RispostaComando.no;

  /// Rust ne apre una alla volta.
  static _ConfermaState? _aperta;

  /// L'agente non aspetta più: la domanda non ha più senso.
  static void chiudiAperta() => _aperta?._chiudi(RispostaComando.no);

  @override
  void initState() {
    super.initState();
    _aperta = this;
  }

  @override
  void dispose() {
    if (_aperta == this) _aperta = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: FinestraRidimensionabile(
      chiave: 'ai-conferma',
      larghezza: 560,
      altezza: 370,
      larghezzaMin: 400,
      altezzaMin: 260,
      titolo: Text('L\'agente AI vuole scrivere in ${widget.finestra}'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              '${nomeProgramma(widget.cosa.client)} · ${widget.sessione}',
              style: const TextStyle(color: Osf.attenuato, fontSize: 12.5),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              color: Osf.centro,
              child: SelectableText(
                widget.cosa.azione,
                key: const Key('ai:comando'),
                style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
              ),
            ),
            if (widget.cosa.motivo case final m?)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 18, color: Osf.sovrascritto),
                  Expanded(
                    child: Text(
                      'Da controllare: $m.',
                      key: const Key('ai:motivo'),
                      style: const TextStyle(color: Osf.sovrascritto),
                    ),
                  ),
                ],
              ),
            Text(
              widget.cosa.sempre
                  ? 'Un comando così si conferma ogni volta.'
                  : '«Per 10 minuti» e «Consenti sempre» fanno partire questo e poi, solo in questa scheda, anche i prossimi. '
                        '«Sempre» vale finché chiudi la scheda o l\'app. '
                        'Cancellazioni, dischi e spegnimenti li confermi comunque.',
              key: const Key('ai:nota-tempo'),
              style: const TextStyle(color: Osf.attenuato, fontSize: 12.5),
            ),
            const Text(
              'Senza risposta entro 45 secondi non parte nulla.',
              style: TextStyle(color: Osf.attenuato, fontSize: 12.5),
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('ai:non-inviare'),
          onPressed: () => _chiudi(RispostaComando.no),
          child: const Text('Non inviare'),
        ),
        if (!widget.cosa.sempre) ...[
          TextButton(
            key: const Key('ai:invia-dieci'),
            onPressed: _pronto ? () => _chiudi(RispostaComando.siPerUnPo) : null,
            child: const Text('Consenti per 10 minuti'),
          ),
          TextButton(
            key: const Key('ai:invia-sempre'),
            onPressed: _pronto ? () => _chiudi(RispostaComando.siSempre) : null,
            child: const Text('Consenti sempre'),
          ),
        ],
        FilledButton(
          key: const Key('ai:invia'),
          onPressed: _pronto ? () => _chiudi(RispostaComando.si) : null,
          child: const Text('Invia'),
        ),
      ],
    ),
  );
}

/// Pallino su un gruppo o un'area: almeno una sua scheda è in controllo completo.
class PallinoCompleto extends StatelessWidget {
  const PallinoCompleto({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(left: 6),
    child: Tooltip(
      message: 'Un agente AI ha il controllo completo di almeno una scheda',
      child: Icon(Icons.circle, size: 9, color: Osf.errore),
    ),
  );
}

/// Come un agente può scrivere in una scheda.
enum SceltaInvio { conferma, rischio, completo }

/// Chiede come un agente può scrivere; `null` se si rinuncia. `dove` è la scheda, il gruppo o l'area.
/// `completabili`: le schede a cui si può dare il controllo completo adesso. `escluse` ed `escluseCompleto`:
/// quelle che restano com'erano, con il motivo.
Future<SceltaInvio?> scegliInvio(
  BuildContext context,
  String dove, {
  bool insieme = false,
  required List<String> completabili,
  List<String> escluse = const [],
  List<String> escluseCompleto = const [],
}) {
  var scelta = SceltaInvio.conferma;
  return showDialog<SceltaInvio>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) {
        Widget voce(SceltaInvio v, String titolo, String nota, {bool rossa = false, bool attiva = true}) => ListTile(
          key: Key('ai:invio:${v.name}'),
          selected: v == scelta,
          enabled: attiva,
          selectedColor: rossa ? Osf.errore : null,
          iconColor: rossa && attiva ? Osf.errore : null,
          textColor: rossa && attiva ? Osf.errore : null,
          leading: Icon(v == scelta ? Icons.radio_button_checked : Icons.radio_button_off, size: 18),
          title: Text(titolo),
          subtitle: Text(nota),
          onTap: () => aggiorna(() => scelta = v),
        );
        return FinestraRidimensionabile(
          chiave: 'ai-invio',
          larghezza: 560,
          altezza: 500,
          larghezzaMin: 400,
          altezzaMin: 300,
          titolo: Text('Lascia scrivere l\'agente AI in $dove'),
          contenuto: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  voce(SceltaInvio.conferma, 'Confermo ogni comando', 'Nulla parte senza il tuo clic. Consigliato.'),
                  voce(
                    SceltaInvio.rischio,
                    'Confermo solo quelli a rischio',
                    'Cancellazioni, riavvii, servizi, pacchetti, permessi, dischi, scritture su file, script. '
                        'Gli altri partono da soli.',
                  ),
                  voce(
                    SceltaInvio.completo,
                    'Controllo completo',
                    completabili.isEmpty
                        ? 'Serve una sessione collegata e non bloccata.'
                        : 'Pericoloso: non chiede mai, nemmeno per cancellazioni, dischi e riavvii.',
                    rossa: true,
                    attiva: completabili.isNotEmpty,
                  ),
                  if (escluse.isNotEmpty) _restano(escluse),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'L\'app non può riconoscere tutto: un alias o uno script dal nome innocuo può fare danni. '
                      'I comandi partono con il tuo utente su quel server.\n\n'
                      'Vale per tutti i client abbinati, '
                      '${insieme ? 'nelle schede aperte adesso, ognuna' : 'solo in questa scheda e'} finché non la '
                      'chiudi. Ogni invio finisce nel registro.',
                      style: const TextStyle(color: Osf.attenuato, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
          azioni: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(
              key: const Key('ai:permetti'),
              onPressed: () async {
                if (scelta == SceltaInvio.completo) {
                  final si = await _avvisoCompleto(ctx, completabili.join(', '), escluse: escluseCompleto);
                  if (!si || !ctx.mounted) return;
                }
                Navigator.pop(ctx, scelta);
              },
              child: const Text('Permetti'),
            ),
          ],
        );
      },
    ),
  );
}

Widget _restano(List<String> escluse) => Padding(
  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
  child: Text(
    'Restano com\'erano: ${escluse.join(', ')}.',
    key: const Key('ai:escluse'),
    style: const TextStyle(color: Osf.attenuato, fontSize: 12.5),
  ),
);

/// Il secondo avviso: `dove` dice in quali schede. Invio annulla.
Future<bool> _avvisoCompleto(BuildContext context, String dove, {List<String> escluse = const []}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber, color: Osf.errore),
        title: const Text('Dare all\'agente AI il controllo completo?'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dove,
                  key: const Key('ai:completo-schede'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Ogni comando parte subito, con il tuo utente: anche ciò che cancella, formatta i dischi o spegne. '
                  'Se un server stampa istruzioni ostili e l\'agente ci casca, nessuna conferma lo ferma.\n\n'
                  'Finisce se blocchi la scheda, se la connessione cade o se la chiudi. '
                  'Un clic sul segno rosso scollega l\'agente.',
                ),
                if (escluse.isNotEmpty) _restano(escluse),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('ai:completo-annulla'),
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            key: const Key('ai:completo-si'),
            style: FilledButton.styleFrom(backgroundColor: Osf.rossoPieno, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Dai il controllo completo'),
          ),
        ],
      ),
    ) ??
    false;

String _quando(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String due(int n) => '$n'.padLeft(2, '0');
  return '${due(d.day)}/${due(d.month)} ${due(d.hour)}:${due(d.minute)}';
}

/// Gli ultimi comandi degli agenti, dal più recente.
Future<void> mostraRegistro(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => FinestraRidimensionabile(
    chiave: 'ai-registro',
    larghezza: 760,
    altezza: 520,
    larghezzaMin: 460,
    altezzaMin: 260,
    titolo: const Text('Registro degli agenti AI'),
    contenuto: FutureBuilder(
      future: registroMcp(massimo: 500),
      builder: (_, s) {
        if (s.hasError) return Text('Registro non leggibile: ${testoErrore(s.error!)}');
        final eventi = s.data;
        if (eventi == null) return const SizedBox();
        if (eventi.isEmpty) return const Text('Nessun comando, per ora.', key: Key('ai:registro-vuoto'));
        return SelectionArea(
          child: ListView.separated(
            key: const Key('ai:registro-elenco'),
            itemCount: eventi.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final e = eventi[i];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(e.azione, style: const TextStyle(fontFamily: Osf.mono, fontSize: 12.5)),
                    Text(
                      '${_quando(e.quando)} · ${e.finestra} (${e.sessione}) · ${nomeProgramma(e.client)} · ${e.esito}',
                      style: TextStyle(
                        fontSize: 12,
                        color: e.esito.endsWith('inviato') && !e.esito.startsWith('non')
                            ? Osf.attenuato
                            : Osf.sovrascritto,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    ),
    azioni: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
  ),
);

/// Strumenti › Agenti AI. `collegate` sono le finestre leggibili adesso.
Future<void> mostraAgenti(
  BuildContext context,
  AgentiAi agenti, {
  required List<String> Function() collegate,
  required VoidCallback onScollegaTutto,
}) {
  // Per la data dell'ultima richiesta di ogni client.
  agenti.aggiorna();
  return showDialog<void>(context: context, builder: (_) => _FinestraAgenti(agenti, collegate, onScollegaTutto));
}

class _FinestraAgenti extends StatefulWidget {
  const _FinestraAgenti(this.agenti, this.collegate, this.onScollegaTutto);
  final AgentiAi agenti;
  final List<String> Function() collegate;
  final VoidCallback onScollegaTutto;

  @override
  State<_FinestraAgenti> createState() => _FinestraAgentiState();
}

class _FinestraAgentiState extends State<_FinestraAgenti> {
  String? _ponte;
  String? _errore;
  bool _inCorso = false;

  AgentiAi get _agenti => widget.agenti;

  @override
  void initState() {
    super.initState();
    _trovaPonte();
  }

  Future<void> _trovaPonte() async {
    try {
      final p = await ponteMcp();
      if (mounted) setState(() => _ponte = p);
    } catch (e) {
      if (mounted) setState(() => _errore = 'Ponte per i client non trovato: ${testoErrore(e)}');
    }
  }

  Future<void> _prova(FutureOr<void> Function() f) async {
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      await f();
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (mounted) setState(() => _inCorso = false);
  }

  Future<void> _tutte(bool si) async {
    if (!si) return _prova(_agenti.togliTutte);
    await mostraFinestra(
      context,
      FinestraPrincipale(
        chiave: 'ai-tutte',
        titolo: 'Collega tutte le sessioni SSH',
        altezza: 300,
        campi: const [('ai:principale', 'Password principale del vault')],
        note: const [
          'Gli agenti abbinati leggeranno ogni finestra SSH, anche quelle che apri dopo. '
              'Restano escluse le sessioni con «accesso AI» su «mai».',
        ],
        conferma: 'Collega tutte',
        controlla: (v) => v[0].isEmpty ? 'Scrivi la password principale.' : null,
        esegui: (v) => consentiTutteMcp(archivio: _agenti.archivio, password: v[0]),
      ),
    );
    _agenti.aggiorna();
  }

  Future<void> _aperteCompleto() async {
    const dove = 'Ogni scheda che un agente aprirà da ora in poi, anche dopo un riavvio dell\'app';
    if (await _avvisoCompleto(context, dove) && mounted) await _prova(_agenti.scegliAperteCompleto);
  }

  Widget _titolo(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Text(
      t,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Osf.accento),
    ),
  );

  Widget _nota(String t, {Key? key, Color colore = Osf.attenuato}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
    child: Text(
      t,
      key: key,
      style: TextStyle(fontSize: 12.5, color: colore),
    ),
  );

  Widget _daCopiare(String chiave, String nome, String testo) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(nome, style: const TextStyle(fontSize: 12.5)),
        const SizedBox(height: 4),
        Container(
          color: Osf.centro,
          padding: const EdgeInsets.only(left: 10),
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  testo,
                  key: Key('ai:$chiave'),
                  style: const TextStyle(fontFamily: Osf.mono, fontSize: 12),
                ),
              ),
              IconButton(
                key: Key('ai:copia-$chiave'),
                tooltip: 'Copia',
                iconSize: 16,
                icon: const Icon(Icons.copy),
                onPressed: () => Clipboard.setData(ClipboardData(text: testo)),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  List<Widget> _contenuto() {
    final vault = statoVault(archivio: _agenti.archivio).esiste;
    final collegate = widget.collegate();
    return [
      SwitchListTile(
        key: const Key('ai:attivo'),
        value: _agenti.attivo,
        onChanged: _inCorso ? null : (si) => _prova(() => _agenti.attiva(si)),
        title: const Text('Accetta agenti AI'),
        subtitle: const Text(
          'Programmi su questo PC, come Claude Code, leggono le finestre SSH che colleghi. Scrivono solo dove lo permetti.',
        ),
      ),
      if (_errore case final e?) _nota(e, key: const Key('ai:errore'), colore: Osf.errore),
      if (_agenti.attivo) ...[
        if (_ponte case final ponte?) ...[
          _titolo('COLLEGA UN CLIENT'),
          _daCopiare('claude-code', 'Claude Code, da un terminale:', comandoClaudeCode(ponte)),
          _daCopiare('claude-desktop', 'Claude Desktop, in claude_desktop_config.json:', configClaudeDesktop(ponte)),
          _nota('Alla prima richiesta l\'app ti chiede se accettare il programma.'),
        ],
        _titolo('CLIENT ABBINATI'),
        if (_agenti.client.isEmpty) _nota('Nessuno.'),
        for (final c in _agenti.client)
          ListTile(
            key: Key('ai:client:${c.nome}'),
            dense: true,
            leading: const Icon(Icons.smart_toy_outlined, size: 18),
            title: Text(nomeProgramma(c.nome)),
            subtitle: Text(
              'abbinato il ${_quando(c.dal)}'
              '${c.ultimo == null ? '' : ', ultima richiesta ${_quando(c.ultimo!)}'}',
            ),
            trailing: TextButton(
              key: Key('ai:revoca:${c.nome}'),
              onPressed: () => _prova(() => _agenti.revoca(c.id)),
              child: const Text('Revoca'),
            ),
          ),
        _titolo('FINESTRE COLLEGATE'),
        _nota(
          collegate.isEmpty
              ? 'Nessuna. Tasto destro su una scheda SSH › Collega agente AI.'
              : '${collegate.join(', ')}. Di queste si legge anche lo scrollback già sullo schermo.',
          key: const Key('ai:collegate'),
        ),
        _nota('Per una cartella intera: Proprietà › accesso AI.'),
        SwitchListTile(
          key: const Key('ai:tutte'),
          value: _agenti.tutte,
          onChanged: _inCorso || !vault && !_agenti.tutte ? null : _tutte,
          title: const Text('Tutte le sessioni SSH'),
          subtitle: Text(
            vault ? 'Anche quelle che apri dopo. Chiede la password principale.' : 'Prima serve un vault.',
          ),
        ),
        _titolo('SESSIONI APERTE DA UN AGENTE'),
        _nota(
          'Un agente apre da sé, senza chiedere, solo le sessioni con Proprietà › accesso AI › «Può aprirle». '
          'Nelle schede che apre da ora in poi:',
        ),
        for (final (i, titolo, nota) in const [
          (InvioMcp.no, 'Sola lettura', 'Per scrivere glielo permetti tu, scheda per scheda'),
          (InvioMcp.conferma, 'Scrive, e confermi ogni comando', 'Consigliato sui server che contano'),
          (InvioMcp.rischio, 'Scrive, e confermi solo i comandi a rischio', 'Per esempio cancellazioni e riavvii'),
        ])
          ListTile(
            key: Key('ai:aperte:${i.name}'),
            dense: true,
            selected: !_agenti.aperteCompleto && i == _agenti.aperte,
            leading: Icon(
              !_agenti.aperteCompleto && i == _agenti.aperte ? Icons.radio_button_checked : Icons.radio_button_off,
              size: 18,
            ),
            title: Text(titolo),
            subtitle: Text(nota),
            onTap: _inCorso ? null : () => _prova(() => _agenti.scegliAperte(i)),
          ),
        ListTile(
          key: const Key('ai:aperte:completo'),
          dense: true,
          selected: _agenti.aperteCompleto,
          selectedColor: Osf.errore,
          iconColor: Osf.errore,
          textColor: Osf.errore,
          leading: Icon(_agenti.aperteCompleto ? Icons.radio_button_checked : Icons.radio_button_off, size: 18),
          title: const Text('Controllo completo'),
          subtitle: const Text('Pericoloso: non chiede mai, nemmeno per cancellazioni, dischi e riavvii'),
          onTap: _inCorso || _agenti.aperteCompleto ? null : _aperteCompleto,
        ),
        _titolo('COMANDI'),
        _nota(
          'Per far scrivere un agente: tasto destro sulla scheda › Lascia scrivere l\'agente AI. Vale solo per quella '
          'scheda. Nel terminale i suoi comandi sono evidenziati.',
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton(
              key: const Key('ai:registro'),
              onPressed: () => mostraRegistro(context),
              child: const Text('Apri il registro'),
            ),
          ),
        ),
        _titolo('COSA NON SI LEGGE'),
        _nota(
          'Le finestre bloccate, le password usate per entrare e ciò che digiti dove il server non lo mostra. '
          'Il resto dello schermo va al servizio AI del client così com\'è: chiavi o password stampate da un '
          'comando comprese.',
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _agenti,
    builder: (context, _) => FinestraRidimensionabile(
      chiave: 'agenti-ai',
      larghezza: 620,
      altezza: _agenti.attivo ? 620 : 260,
      larghezzaMin: 420,
      altezzaMin: 240,
      titolo: const Text('Agenti AI'),
      contenuto: Material(
        type: MaterialType.transparency,
        child: ListView(key: const Key('ai:elenco'), children: _contenuto()),
      ),
      azioni: [
        if (_agenti.attivo)
          TextButton(
            key: const Key('ai:scollega-tutto'),
            style: TextButton.styleFrom(foregroundColor: Osf.errore),
            onPressed: () => _prova(widget.onScollegaTutto),
            child: const Text('Scollega tutto'),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Chiudi')),
      ],
    ),
  );
}

String comandoClaudeCode(String ponte) => 'claude mcp add -s user opensessionforge -- "$ponte"';

String configClaudeDesktop(String ponte) => jsonEncode({
  'mcpServers': {
    'opensessionforge': {'command': ponte},
  },
});

/// Scelta della proprietà «accesso AI»: `valore` `null` = eredita, `''` = mai.
Future<({String? valore})?> scegliAccessoAi(BuildContext context, String percorso, ValoreRisolto attuale) {
  final scelta = attuale.locale ? attuale.valore ?? '' : null;
  Widget voce(BuildContext ctx, String chiave, String? valore, String titolo, String nota) => ListTile(
    key: Key('ai:$chiave'),
    selected: valore == scelta,
    leading: Icon(valore == scelta ? Icons.radio_button_checked : Icons.radio_button_off, size: 18),
    title: Text(titolo),
    subtitle: Text(nota),
    onTap: () => Navigator.pop(ctx, (valore: valore)),
  );
  return showDialog<({String? valore})>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'accesso-ai',
      larghezza: 520,
      altezza: 470,
      larghezzaMin: 380,
      altezzaMin: 280,
      titolo: Text('$proprietaAi su $percorso'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            voce(ctx, 'eredita', null, 'Eredita', 'Vale la cartella sopra; se nessuna dice nulla, decidi per finestra'),
            voce(
              ctx,
              'letture',
              aiSolaLettura,
              'Sola lettura',
              'Gli agenti abbinati leggono schermo e scrollback di ogni finestra SSH',
            ),
            voce(
              ctx,
              'apertura',
              aiApertura,
              'Può aprirle',
              'Come sopra, e gli agenti vedono i nomi delle sessioni SSH e le aprono da sé, senza chiedere conferma',
            ),
            voce(ctx, 'mai', '', 'Mai', 'Nemmeno collegando la finestra o tutte le sessioni'),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Vale subito, anche per le finestre aperte, se in Strumenti › Agenti AI l\'accesso è acceso.',
                style: TextStyle(color: Osf.attenuato, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
      azioni: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla'))],
    ),
  );
}
