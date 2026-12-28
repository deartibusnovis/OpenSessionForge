// Sincronizzazione dei dati fra i PC dell'utente (R09): quando sincronizzare, stato nella barra in basso,
// configurazione guidata, conflitti e impostazioni. Unione, cifratura e GitHub stanno in Rust (sincronia/).

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/sincronia.dart' as rust;
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

part 'sincronia_chiave.dart';
part 'sincronia_versioni.dart';

/// Come si mostra lo stato: colore, testo della barra, spiegazione.
typedef StatoVisibile = ({Color colore, String testo, String spiegazione});

/// Decide quando sincronizzare e ricorda com'è andata. Il lavoro lo fa Rust.
class Sincronizzatore extends ChangeNotifier {
  Sincronizzatore({
    required this.percorsoArchivio,
    required this.archivio,
    required this.occupata,
    required this.cambiato,
  });

  /// Attesa dopo l'ultima modifica: più modifiche di seguito partono insieme. Sostituibile nelle prove.
  static Duration attesaModifica = const Duration(seconds: 10);
  static Duration periodo = const Duration(minutes: 5);

  /// Quanto si aspetta l'ultimo invio prima di chiudere l'app.
  static const attesaUscita = Duration(seconds: 15);

  final String? percorsoArchivio;
  final Archivio? Function() archivio;

  /// Vero se in questo momento i dati non si possono sostituire.
  final bool Function() occupata;
  final void Function(Archivio a) cambiato;

  Timer? _timer;
  bool _chiuso = false;
  bool _inFinestra = false;
  bool _vaultAperto = false;
  String _firma = '';

  /// Un salvataggio dell'ultimo giro è stato rimandato: l'interfaccia era occupata.
  bool _rimandato = false;

  /// Com'erano i file all'ultimo giro riuscito, con e senza il vault; `null` = in questo avvio nessuno.
  (String, String)? _inviata;
  DateTime? _modificata;
  DateTime? _provata;
  Future<rust.EsitoSincronia>? _giro;
  String _testoMostrato = '';

  rust.ConfigSincronia? get config => _config;
  rust.ConfigSincronia? _config;
  bool get attiva => _config != null;
  bool get inCorso => _giro != null;

  /// Problema dell'ultimo giro, `null` se è riuscito.
  rust.ProblemaSincronia? get problema => _problema;
  rust.ProblemaSincronia? _problema;
  String get testoProblema => _testoProblema;
  String _testoProblema = '';

  List<rust.ConflittoSincronia> get conflitti => _conflitti;
  List<rust.ConflittoSincronia> _conflitti = const [];

  /// La prima unione aspetta la conferma dell'utente.
  rust.PrimaUnione? get daConfermare => _daConfermare;
  rust.PrimaUnione? _daConfermare;

  /// Correzioni fatte dall'unione, da mostrare una volta.
  List<String> get avvisi => _avvisi;
  List<String> _avvisi = const [];
  String? get da => _da;
  String? _da;

  /// Voci non inviate, contate dopo un giro non riuscito.
  int get nonInviate => _nonInviate;
  int _nonInviate = 0;

  void avvia() {
    rileggi();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _batti());
  }

  @override
  void dispose() {
    _chiuso = true;
    _timer?.cancel();
    super.dispose();
  }

  void _avvisa() {
    if (_chiuso) return;
    _testoMostrato = stato.testo;
    notifyListeners();
  }

  /// Rilegge la configurazione, dopo averla cambiata.
  void rileggi() {
    try {
      _config = rust.configSincronia(archivio: percorsoArchivio);
    } catch (e) {
      _problema = rust.ProblemaSincronia.altro;
      _testoProblema = testoErrore(e);
    }
    _firma = attiva ? _leggiFirma() : '';
    _avvisa();
  }

  /// Dopo aver spento la sincronizzazione.
  void azzera() {
    _problema = null;
    _testoProblema = '';
    _conflitti = const [];
    _avvisi = const [];
    _daConfermare = null;
    _da = _inviata = _modificata = _provata = null;
    _nonInviate = 0;
    rileggi();
  }

  void avvisiLetti() => _avvisi = const [];

  /// Data e dimensione dei file sincronizzati: cambiano a ogni salvataggio, da qualunque parte dell'app arrivi. Del
  /// vault passano solo i collegamenti a Dashlane, ma da fuori non si vede cosa è cambiato.
  String _leggiFirma({bool conVault = true}) {
    final a = File(percorsoArchivioLocale(percorso: percorsoArchivio));
    return [
      for (final nome in [
        a.uri.pathSegments.last,
        'profili.json',
        'quick_commands.json',
        'known_hosts.json',
        if (conVault) 'vault.osf',
      ])
        if (File('${a.parent.path}${Platform.pathSeparator}$nome').statSync() case final s
            when s.type != FileSystemEntityType.notFound)
          '$nome ${s.modified.microsecondsSinceEpoch} ${s.size}',
    ].join(';');
  }

  /// Qualcosa può non essere ancora partito.
  bool get _inSospeso => attiva && _inviata != null && _leggiFirma() != _inviata!.$1;

  /// Qualcosa non è di certo partito.
  bool get _daInviare => attiva && _inviata != null && _leggiFirma(conVault: false) != _inviata!.$2;

  void _batti() {
    if (!attiva || inCorso) return;
    final adesso = DateTime.now();
    final firma = _leggiFirma();
    if (firma != _firma) {
      _firma = firma;
      _modificata = adesso;
    }
    if (stato.testo != _testoMostrato) _avvisa();
    // Solo a vault aperto si sa quali password sono collegate a Dashlane.
    final aperto = statoVault(archivio: percorsoArchivio).aperto;
    if (aperto && !_vaultAperto) _provata = null;
    _vaultAperto = aperto;
    if (_daConfermare != null || occupata()) return;
    final prima = _config!.pronta;
    if (!_prepara()) return;
    final daInviare = _modificata != null && adesso.difference(_modificata!) >= attesaModifica;
    final passato = _provata == null || adesso.difference(_provata!) >= periodo;
    if (!prima || daInviare || passato) sincronizza().ignore();
  }

  /// Prende chiave e token se il vault è aperto. Vero se si può sincronizzare.
  bool _prepara() {
    try {
      final pronta = rust.preparaSincronia(archivio: percorsoArchivio);
      if (pronta != _config!.pronta) {
        _config = rust.configSincronia(archivio: percorsoArchivio);
        if (_problema == rust.ProblemaSincronia.vaultChiuso) _problema = null;
        _avvisa();
      }
      return pronta;
    } catch (e) {
      if (_testoProblema != testoErrore(e)) {
        _problema = rust.ProblemaSincronia.altro;
        _testoProblema = testoErrore(e);
        _avvisa();
      }
      return false;
    }
  }

  /// Un giro completo; se ce n'è uno in corso lo aspetta, poi ne fa un altro solo se ci sono scelte o conferme.
  /// `daFinestra`: lo ha chiesto una finestra della sincronizzazione, che non conta come occupata.
  Future<rust.EsitoSincronia> sincronizza({
    bool confermato = false,
    List<rust.SceltaSincronia> scelte = const [],
    bool daFinestra = false,
  }) async {
    while (_giro != null) {
      final fatto = await _giro!;
      if (!confermato && scelte.isEmpty) return fatto;
    }
    _inFinestra = daFinestra;
    final giro = _esegui(confermato, scelte);
    _giro = giro;
    _avvisa();
    try {
      return await giro;
    } finally {
      _giro = null;
      _inFinestra = false;
      _avvisa();
    }
  }

  Future<rust.EsitoSincronia> _esegui(bool confermato, List<rust.SceltaSincronia> scelte) async {
    _provata = DateTime.now();
    _modificata = null;
    _firma = _leggiFirma();
    var inviata = (_firma, _leggiFirma(conVault: false));
    _rimandato = false;
    rust.EsitoSincronia e;
    try {
      _prepara();
      e = await rust.sincronizza(
        archivio: percorsoArchivio,
        confermato: confermato,
        scelte: scelte,
        applica: () async {
          if (_applica((a) => a.applicaSincronia())) inviata = (_firma, _leggiFirma(conVault: false));
        },
      );
    } catch (errore) {
      e = rust.EsitoSincronia(
        problema: rust.ProblemaSincronia.altro,
        testo: testoErrore(errore),
        conflitti: const [],
        avvisi: const [],
        ricevuto: false,
      );
    }
    if (_chiuso) return e;
    if (_rimandato && e.problema != null) {
      // Non è un guasto: si rifà appena la finestra aperta si chiude.
      _provata = null;
      return e;
    }
    _problema = e.problema;
    _testoProblema = e.testo;
    if (e.problema != null) {
      _nonInviate = await rust.daInviare(archivio: percorsoArchivio).catchError((_) => 0);
      return e;
    }
    _daConfermare = e.daConfermare;
    if (e.daConfermare == null) {
      _inviata = inviata;
      _nonInviate = 0;
      _conflitti = e.conflitti;
      _avvisi = [..._avvisi, ...e.avvisi];
      _da = e.da ?? _da;
      _config = rust.configSincronia(archivio: percorsoArchivio);
    }
    return e;
  }

  /// Fa scrivere i dati a Rust nel thread dell'interfaccia e aggiorna ciò che si vede. Vero se i file sono cambiati.
  bool _applica(void Function(Archivio a) scrivi) {
    if (_chiuso || (!_inFinestra && occupata())) {
      _rimandato = true;
      return false;
    }
    final a = archivio() ?? Archivio.vuoto();
    final (prima, dati) = (_leggiFirma(), _leggiFirma(conVault: false));
    scrivi(a);
    final dopo = _leggiFirma();
    if (prima == dopo) return false;
    _firma = dopo;
    if (_leggiFirma(conVault: false) != dati) cambiato(a);
    // Le password collegate possono venire da un'altra voce.
    vaultCambiato.value++;
    return true;
  }

  /// Pubblica i dati di questo PC al posto del file vecchio o mancante nel repo.
  Future<void> riparti() async {
    while (_giro != null) {
      await _giro;
    }
    _inFinestra = true;
    try {
      await rust.ripartiSincronia(
        archivio: percorsoArchivio,
        applica: () async => _applica((a) => a.applicaSincronia()),
      );
    } finally {
      _inFinestra = false;
    }
  }

  /// Rimette i dati di una versione già aperta, poi li manda agli altri PC.
  Future<void> ripristina(String commit) async {
    while (_giro != null) {
      await _giro;
    }
    _inFinestra = true;
    try {
      _applica((a) => a.ripristinaVersione(archivio: percorsoArchivio, commit: commit));
    } finally {
      _inFinestra = false;
    }
    await sincronizza(daFinestra: true);
  }

  /// Giorni alla scadenza del token, `null` se non scade o è già passata da rinnovare altrove.
  int? get giorniToken {
    final scade = DateTime.tryParse(_config?.scadenza ?? '');
    return scade?.difference(DateTime.now()).inDays;
  }

  String get _quando {
    final secondi = _config?.ultimo ?? 0;
    if (secondi == 0) return 'mai';
    final passati = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(secondi * 1000));
    if (passati.inMinutes < 1) return 'adesso';
    if (passati.inHours < 1) return '${passati.inMinutes} min fa';
    if (passati.inDays < 1) return passati.inHours == 1 ? '1 ora fa' : '${passati.inHours} ore fa';
    return passati.inDays == 1 ? 'ieri' : '${passati.inDays} giorni fa';
  }

  StatoVisibile get stato {
    if (inCorso) {
      return (colore: Osf.accento, testo: 'Sincronizzo…', spiegazione: 'Puoi continuare a lavorare.');
    }
    final p = _problema;
    if (p != null && p != rust.ProblemaSincronia.vaultChiuso) {
      final inviare = switch (_nonInviate) {
        0 => '',
        1 => ', 1 voce da inviare',
        final n => ', $n voci da inviare',
      };
      return switch (p) {
        rust.ProblemaSincronia.rete => (
          colore: Osf.sovrascritto,
          testo: 'Non sincronizzato$inviare',
          spiegazione: '$_testoProblema. Riprova da sola.',
        ),
        rust.ProblemaSincronia.token => (
          colore: Osf.errore,
          testo: 'Token rifiutato',
          spiegazione: '$_testoProblema. Creane uno nuovo.',
        ),
        rust.ProblemaSincronia.repoPubblico => (
          colore: Osf.errore,
          testo: 'Il repo è pubblico',
          spiegazione: 'Ferma: non legge e non scrive finché il repo non torna privato.',
        ),
        rust.ProblemaSincronia.repoAssente => (
          colore: Osf.errore,
          testo: 'Repo non trovato',
          spiegazione: 'Il repo non esiste più, o il token non lo comprende.',
        ),
        rust.ProblemaSincronia.superato => (
          colore: Osf.errore,
          testo: 'File vecchio o mancante nel repo',
          spiegazione: '$_testoProblema. Niente viene sostituito.',
        ),
        rust.ProblemaSincronia.nonApribile => (
          colore: Osf.errore,
          testo: 'La chiave è cambiata',
          spiegazione:
              'Il file nel repo non si apre con la chiave di questo PC. Se l\'hai cambiata da un altro PC, inserisci il '
              'codice nuovo.',
        ),
        _ => (colore: Osf.errore, testo: 'Sincronizzazione ferma', spiegazione: _testoProblema),
      };
    }
    if (_daConfermare != null) {
      return (
        colore: Osf.sovrascritto,
        testo: 'Prima unione da confermare',
        spiegazione: 'Niente è ancora cambiato, qui e nel repo.',
      );
    }
    if (!(_config?.pronta ?? false)) {
      return (
        colore: Osf.attenuato,
        testo: 'Sincronizzazione: vault chiuso',
        spiegazione: 'Riparte da sola quando apri il vault.',
      );
    }
    if (_conflitti.isNotEmpty) {
      final n = _conflitti.length;
      return (
        colore: Osf.sovrascritto,
        testo: n == 1 ? '1 conflitto' : '$n conflitti',
        spiegazione: 'Finché non scegli, ogni PC tiene la sua versione. Il resto continua a passare.',
      );
    }
    if (giorniToken case final g? when g <= 30) {
      return (
        colore: Osf.sovrascritto,
        testo: g < 0 ? 'Token scaduto' : 'Token in scadenza',
        spiegazione: g < 0
            ? 'Creane uno nuovo.'
            : g == 0
            ? 'Scade oggi. Creane uno nuovo.'
            : g == 1
            ? 'Scade tra 1 giorno. Creane uno nuovo.'
            : 'Scade tra $g giorni. Creane uno nuovo.',
      );
    }
    return (
      colore: Osf.verde,
      testo: _quando == 'mai' ? 'Mai sincronizzato' : 'Sincronizzato $_quando',
      spiegazione: _da == null || _da == _config?.dispositivo
          ? 'Tutto inviato e ricevuto.'
          : 'Tutto inviato e ricevuto. Ultima versione scritta da «$_da».',
    );
  }
}

/// Voce di Strumenti.
VoceMenu menuSincronia(BuildContext context, Sincronizzatore s) => VoceMenu(
  'Sincronizzazione',
  id: 'sincronia',
  figli: [
    if (!s.attiva)
      VoceMenu('Attiva...', id: 'sincronia-attiva', azione: () => attivaSincronia(context, s))
    else ...[
      VoceMenu(
        'Sincronizza adesso',
        id: 'sincronia-adesso',
        scorciatoia: scSincronizza,
        azione: s.inCorso ? null : () => sincronizzaAdesso(context, s),
      ),
      VoceMenu(
        s.conflitti.isEmpty ? 'Conflitti' : 'Conflitti (${s.conflitti.length})...',
        id: 'sincronia-conflitti',
        azione: s.conflitti.isEmpty ? null : () => mostraConflitti(context, s),
      ),
      VoceMenu('Impostazioni...', id: 'sincronia-impostazioni', azione: () => impostazioniSincronia(context, s)),
    ],
  ],
);

/// Sincronizza su richiesta: apre il vault se serve e porta l'utente dove deve scegliere qualcosa.
Future<void> sincronizzaAdesso(BuildContext context, Sincronizzatore s) async {
  if (!(s.config?.pronta ?? false) && await chiediSblocco(context, s.percorsoArchivio) != UsoVault.usa) return;
  await s.sincronizza();
  if (!context.mounted) return;
  if (s.daConfermare != null) return confermaPrimaUnione(context, s);
  if (s.avvisi.isNotEmpty) await mostraAvvisi(context, s);
}

/// Lo stato nella barra in basso; un clic apre il riquadro con spiegazione e pulsanti.
class SpiaSincronia extends StatelessWidget {
  const SpiaSincronia(this.sincronia, {super.key});
  final Sincronizzatore sincronia;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sincronia,
    builder: (context, _) {
      if (!sincronia.attiva) return const SizedBox.shrink();
      final stato = sincronia.stato;
      return MenuAnchor(
        style: const MenuStyle(
          backgroundColor: WidgetStatePropertyAll(Osf.pannello),
          side: WidgetStatePropertyAll(BorderSide(color: Osf.bordoMenu)),
        ),
        menuChildren: [_RiquadroStato(sincronia, contesto: context)],
        builder: (_, menu, _) => TextButton.icon(
          key: const Key('sincronia:stato'),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 22),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            foregroundColor: Osf.testo,
          ),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          icon: Icon(Icons.circle, size: 8, color: stato.colore),
          label: Text(stato.testo, style: const TextStyle(fontSize: 11.5)),
        ),
      );
    },
  );
}

class _RiquadroStato extends StatelessWidget {
  const _RiquadroStato(this.sincronia, {required this.contesto});
  final Sincronizzatore sincronia;

  /// Della barra: resta quando il riquadro si chiude.
  final BuildContext contesto;

  @override
  Widget build(BuildContext context) {
    final s = sincronia;
    final stato = s.stato;
    void Function() poi(Future<void> Function() f) => () {
      MenuController.maybeOf(context)?.close();
      if (contesto.mounted) f();
    };
    final (String, Future<void> Function())? azione = switch (s.problema) {
      rust.ProblemaSincronia.token => ('Rinnova il token', () => rinnovaToken(contesto, s)),
      rust.ProblemaSincronia.repoPubblico || rust.ProblemaSincronia.repoAssente => (
        'Apri GitHub',
        () => _apri(contesto, 'https://github.com/${s.config!.repo}'),
      ),
      rust.ProblemaSincronia.superato => ('Riparti da questo PC...', () => ripartiDaQui(contesto, s)),
      rust.ProblemaSincronia.nonApribile => ('Inserisci il codice nuovo', () => inserisciCodice(contesto, s)),
      _ when s.daConfermare != null => ('Vedi e conferma', () => confermaPrimaUnione(contesto, s)),
      _ when s.conflitti.isNotEmpty => ('Vedi conflitti', () => mostraConflitti(contesto, s)),
      _ when (s.giorniToken ?? 99) <= 30 => ('Rinnova il token', () => rinnovaToken(contesto, s)),
      _ => null,
    };
    return SizedBox(
      key: const Key('sincronia:riquadro'),
      width: 340,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            const Text('Sincronizzazione', style: TextStyle(fontWeight: FontWeight.w600)),
            _riga(stato.colore, stato.testo),
            Text(stato.spiegazione, style: const TextStyle(color: Osf.attenuato, fontSize: 12.5)),
            Wrap(
              spacing: 6,
              children: [
                FilledButton(
                  key: const Key('sincronia:adesso'),
                  onPressed: s.inCorso ? null : poi(() => sincronizzaAdesso(contesto, s)),
                  child: Text(s.config?.pronta ?? false ? 'Sincronizza' : 'Apri il vault'),
                ),
                if (azione case (final testo, final f))
                  TextButton(key: const Key('sincronia:azione'), onPressed: poi(f), child: Text(testo)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _riga(Color colore, String testo, {Key? key}) => Row(
  key: key,
  crossAxisAlignment: CrossAxisAlignment.start,
  spacing: 8,
  children: [
    Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Icon(colore == Osf.verde ? Icons.check_circle_outline : Icons.info_outline, size: 17, color: colore),
    ),
    Expanded(child: Text(testo)),
  ],
);

Widget _nota(String t) => Text(t, style: const TextStyle(color: Osf.attenuato, fontSize: 13));

void _breve(BuildContext context, String testo) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(testo)));

/// Apre una pagina di GitHub. Sostituibile nelle prove.
Future<void> Function(String indirizzo) apriPagina = (i) => rust.apriPaginaGithub(indirizzo: i);

Future<void> _apri(BuildContext context, String indirizzo) async {
  try {
    await apriPagina(indirizzo);
  } catch (e) {
    if (context.mounted) _breve(context, testoErrore(e));
  }
}

// ---------------------------------------------------------------- configurazione

/// Configurazione guidata: repo, token, chiave. Poi il primo giro.
Future<void> attivaSincronia(BuildContext context, Sincronizzatore s) async {
  // Chiave e token vanno nel vault.
  if (!await apriVault(context, s.percorsoArchivio) || !context.mounted) return;
  vaultCambiato.value++;
  final fatto = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _Configurazione(s));
  if (fatto != true || !context.mounted) return;
  if (s.daConfermare != null) await confermaPrimaUnione(context, s);
}

class _Configurazione extends StatefulWidget {
  const _Configurazione(this.sincronia);
  final Sincronizzatore sincronia;

  @override
  State<_Configurazione> createState() => _ConfigurazioneState();
}

class _ConfigurazioneState extends State<_Configurazione> {
  final _repo = TextEditingController();
  final _nome = TextEditingController(text: Platform.isWindows ? 'windows' : 'linux');
  final _token = TextEditingController();
  final _codice = TextEditingController();
  int _passo = 0;

  /// Nel repo ci sono già dati: il codice lo scrive l'utente invece di crearlo qui.
  bool _conDati = false;
  String _nuovo = '';
  bool _salvato = false;
  bool _inCorso = false;
  String? _errore;

  @override
  void dispose() {
    for (final c in [_repo, _nome, _token, _codice]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _avanti() async {
    final repo = rust.nomeRepo(testo: _repo.text);
    final manca = switch (_passo) {
      0 when repo == null => 'Scrivi il repo come proprietario/nome, o incolla il suo indirizzo.',
      0 when _nome.text.trim().isEmpty => 'Scrivi un nome per questo PC.',
      1 when _token.text.trim().isEmpty => 'Incolla il token.',
      2 when _conDati && _codice.text.trim().isEmpty => 'Incolla il codice di recupero.',
      _ => null,
    };
    if (manca != null) return setState(() => _errore = manca);
    if (_passo == 0) {
      return setState(() {
        _repo.text = repo!;
        _errore = null;
        _passo = 1;
      });
    }
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      if (_passo == 1) {
        _conDati = await rust.provaRepo(repo: repo!, token: _token.text);
        // Tornando indietro il codice già mostrato resta quello.
        if (!_conDati && _nuovo.isEmpty) _nuovo = rust.nuovoCodice();
        _passo = 2;
      } else {
        final s = widget.sincronia;
        await rust.attivaSincronia(
          archivio: s.percorsoArchivio,
          repo: repo!,
          dispositivo: _nome.text,
          token: _token.text,
          codice: _conDati ? _codice.text : _nuovo,
        );
        s.azzera();
        await s.sincronizza(daFinestra: true);
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (mounted) setState(() => _inCorso = false);
  }

  List<Widget> _corpo() => switch (_passo) {
    0 => [
      _nota(
        'Serve un repo GitHub privato e vuoto, usato solo per questo. Dentro finisce un unico file, già cifrato da '
        'questo PC.',
      ),
      _versoGithub('Crea il repo su GitHub', rust.paginaNuovoRepo),
      TextField(
        key: const Key('sincronia:repo'),
        controller: _repo,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Indirizzo o nome del repo', hintText: 'proprietario/osf-dati'),
        onSubmitted: (_) => _avanti(),
      ),
      TextField(
        key: const Key('sincronia:nome'),
        controller: _nome,
        decoration: const InputDecoration(labelText: 'Nome di questo PC, visibile agli altri tuoi dispositivi'),
        onSubmitted: (_) => _avanti(),
      ),
      _nota('Un repo pubblico viene rifiutato, anche se lo diventa in seguito.'),
    ],
    1 => [
      _nota(
        'Ogni PC ha il suo token, valido solo per ${_repo.text}. Nella pagina di GitHub scegli «Only select '
        'repositories» e quel repo: permesso e scadenza di un anno sono già compilati.',
      ),
      _versoGithub('Crea il token su GitHub', () => rust.paginaNuovoToken(dispositivo: _nome.text)),
      CampoTesto(
        key: const Key('sincronia:token'),
        controller: _token,
        segreto: true,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Incolla qui il token'),
        onSubmitted: (_) => _avanti(),
      ),
      _nota('Resta nel vault. Un mese prima della scadenza l\'app ti avvisa.'),
    ],
    _ when _conDati => [
      _riga(Osf.verde, 'Repo trovato, privato'),
      _nota('Nel repo ci sono già dati, scritti da un altro PC. Incolla il codice di recupero salvato in Dashlane.'),
      CampoTesto(
        key: const Key('sincronia:codice'),
        controller: _codice,
        segreto: true,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Codice di recupero'),
        onSubmitted: (_) => _avanti(),
      ),
      _nota('Prima di unire salvo una copia dei dati di questo PC.'),
    ],
    _ => [
      _nota(
        'Questo è il primo PC: ho creato la chiave che cifra i dati. Il codice qui sotto serve per aggiungere gli '
        'altri e per recuperare tutto se li perdi.',
      ),
      ..._daSalvare(
        _nuovo,
        'Salvalo adesso in Dashlane, come nota sicura. Chi ha il codice e il file legge i tuoi dati; senza codice '
        'nessuno può recuperarli.',
        _salvato,
        _inCorso ? null : (v) => setState(() => _salvato = v),
      ),
    ],
  };

  Widget _versoGithub(String testo, String Function() pagina) => Row(
    spacing: 10,
    children: [
      OutlinedButton(key: const Key('sincronia:github'), onPressed: () => _apri(context, pagina()), child: Text(testo)),
      Expanded(child: _nota('Apre il browser')),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final attende = _passo == 2 && !_conDati && !_salvato;
    return FinestraRidimensionabile(
      chiave: 'sincronia-attiva',
      larghezza: 560,
      altezza: 500,
      larghezzaMin: 420,
      altezzaMin: 340,
      titolo: const Text('Attiva la sincronizzazione'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Row(
              spacing: 8,
              children: [
                for (final (i, nome) in ['Repo', 'Token', 'Chiave'].indexed)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Container(height: 4, color: i <= _passo ? Osf.focus : Osf.bordoForte),
                        Text(
                          '${i + 1}. $nome',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: i == _passo ? Osf.testo : Osf.attenuato,
                            fontWeight: i == _passo ? FontWeight.w600 : null,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            ..._corpo(),
            if (_errore case final e?) _riga(Osf.errore, e, key: const Key('sincronia:errore')),
            const SizedBox(height: 2),
          ],
        ),
      ),
      azioni: [
        if (_passo > 0)
          TextButton(
            key: const Key('sincronia:indietro'),
            onPressed: _inCorso
                ? null
                : () => setState(() {
                    _passo--;
                    _errore = null;
                  }),
            child: const Text('Indietro'),
          ),
        TextButton(
          key: const Key('sincronia:annulla'),
          onPressed: _inCorso ? null : () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('sincronia:avanti'),
          onPressed: _inCorso || attende ? null : _avanti,
          child: Text(_inCorso ? 'Attendi...' : (_passo == 2 && !_conDati ? 'Attiva' : 'Avanti')),
        ),
      ],
    );
  }
}

/// Copia il codice e lo toglie dagli appunti dopo mezzo minuto, se è ancora lì.
Future<void> _copiaCodice(String codice) async {
  await Clipboard.setData(ClipboardData(text: codice));
  Timer(const Duration(seconds: 30), () async {
    if ((await Clipboard.getData(Clipboard.kTextPlain))?.text == codice) {
      await Clipboard.setData(const ClipboardData(text: ''));
    }
  });
}

/// Un codice nuovo che l'utente deve salvare prima di andare avanti.
List<Widget> _daSalvare(String codice, String avviso, bool salvato, void Function(bool salvato)? cambia) => [
  RiquadroCodice(codice),
  Row(
    spacing: 10,
    children: [
      OutlinedButton(
        key: const Key('sincronia:copia'),
        onPressed: () => _copiaCodice(codice),
        child: const Text('Copia il codice'),
      ),
      Expanded(child: _nota('Gli appunti si svuotano dopo 30 secondi')),
    ],
  ),
  _riga(Osf.sovrascritto, avviso),
  CheckboxListTile(
    key: const Key('sincronia:salvato'),
    value: salvato,
    onChanged: cambia == null ? null : (v) => cambia(v ?? false),
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    title: const Text('L\'ho salvato in Dashlane'),
  ),
];

/// Il codice di recupero, a gruppi.
class RiquadroCodice extends StatelessWidget {
  const RiquadroCodice(this.codice, {super.key});
  final String codice;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Osf.centro,
      border: Border.all(color: Osf.bordoMenu),
      borderRadius: BorderRadius.circular(Osf.raggio),
    ),
    child: SelectableText(
      codice,
      key: const Key('sincronia:nuovo-codice'),
      textAlign: TextAlign.center,
      style: const TextStyle(fontFamily: Osf.mono, fontSize: 15, height: 1.7, wordSpacing: 6),
    ),
  );
}

// ---------------------------------------------------------------- prima unione

Future<void> confermaPrimaUnione(BuildContext context, Sincronizzatore s) async {
  final n = s.daConfermare;
  if (n == null) return;
  Widget riga(int quanti, String testo, {Color? colore}) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    spacing: 14,
    children: [
      SizedBox(
        width: 48,
        child: Text(
          '$quanti',
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: colore),
        ),
      ),
      Expanded(child: Text(testo)),
    ],
  );
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'sincronia-unione',
      larghezza: 560,
      altezza: 400,
      larghezzaMin: 400,
      altezzaMin: 300,
      titolo: const Text('Unire questo PC con i dati nel repo?'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            _nota('Niente è ancora cambiato. Conto cartelle, sessioni, profili, Quick Commands e impronte dei server.'),
            riga(n.uguali, 'uguali da tutte e due le parti'),
            riga(n.inArrivo, 'solo nel repo: arrivano qui'),
            riga(n.inPartenza, 'solo qui: vanno agli altri PC'),
            riga(n.diversi, 'diverse: scegli tu, una per una', colore: n.diversi == 0 ? null : Osf.sovrascritto),
            _nota('Una copia dei dati di questo PC è già nella cartella dell\'app.'),
          ],
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('sincronia:dopo'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Non adesso'),
        ),
        FilledButton(
          key: const Key('sincronia:unisci'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Unisci'),
        ),
      ],
    ),
  );
  if (si != true) return;
  await s.sincronizza(confermato: true);
  if (!context.mounted) return;
  if (s.avvisi.isNotEmpty) await mostraAvvisi(context, s);
  if (context.mounted && s.conflitti.isNotEmpty) await mostraConflitti(context, s);
}

/// Correzioni che l'unione ha fatto da sola.
Future<void> mostraAvvisi(BuildContext context, Sincronizzatore s) async {
  final avvisi = s.avvisi;
  s.avvisiLetti();
  await showDialog<void>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'sincronia-avvisi',
      larghezza: 520,
      titolo: const Text('Sincronizzato, con qualche correzione'),
      contenuto: ListView(
        children: [for (final a in avvisi) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(a))],
      ),
      azioni: [
        FilledButton(key: const Key('sincronia:ok'), onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
      ],
    ),
  );
}

// ---------------------------------------------------------------- conflitti

Future<void> mostraConflitti(BuildContext context, Sincronizzatore s) =>
    showDialog<void>(context: context, builder: (_) => _Conflitti(s));

class _Conflitti extends StatefulWidget {
  const _Conflitti(this.sincronia);
  final Sincronizzatore sincronia;

  @override
  State<_Conflitti> createState() => _ConflittiState();
}

class _ConflittiState extends State<_Conflitti> {
  /// Scelte per identificativo: vero = vale questo PC.
  final _scelte = <String, bool>{};
  late List<rust.ConflittoSincronia> _conflitti = widget.sincronia.conflitti;
  bool _inCorso = false;
  String? _errore;

  void _tutti(bool qui) => setState(() {
    for (final c in _conflitti.where((c) => !c.impronta)) {
      _scelte[c.id] = qui;
    }
  });

  Future<void> _applica() async {
    final s = widget.sincronia;
    // La voce di Dashlane sta nel vault, che nel frattempo può essersi chiuso.
    if (_conflitti.any((c) => c.collegamento && _scelte.containsKey(c.id)) &&
        await chiediSblocco(context, s.percorsoArchivio) != UsoVault.usa) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    final e = await s.sincronizza(
      daFinestra: true,
      scelte: [for (final MapEntry(:key, :value) in _scelte.entries) rust.SceltaSincronia(id: key, qui: value)],
    );
    if (!mounted) return;
    if (e.problema == null && s.conflitti.isEmpty) return Navigator.pop(context);
    setState(() {
      _inCorso = false;
      if (e.problema != null) {
        _errore = s.stato.spiegazione;
        return;
      }
      _conflitti = s.conflitti;
      _scelte.removeWhere((id, _) => !_conflitti.any((c) => c.id == id));
      // Applicata ma ancora aperta: intanto un valore è cambiato, e la scelta non vale più.
      if (_scelte.isNotEmpty) _scelte.clear();
    });
  }

  Widget _lato(rust.ConflittoSincronia c, bool qui) {
    final scelto = _scelte[c.id] == qui;
    return Expanded(
      child: InkWell(
        key: Key('sincronia:${qui ? 'qui' : 'altrove'}:${c.titolo}'),
        borderRadius: BorderRadius.circular(Osf.raggio),
        onTap: _inCorso ? null : () => setState(() => _scelte[c.id] = qui),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: scelto ? Osf.bluSfondo : Osf.centro,
            border: Border.all(color: scelto ? Osf.focus : Osf.bordoMenu),
            borderRadius: BorderRadius.circular(Osf.raggio),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Icon(
                scelto ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 17,
                color: scelto ? Osf.accento : Osf.attenuato,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(qui ? 'Questo PC' : 'Altro PC', style: const TextStyle(color: Osf.attenuato, fontSize: 12)),
                    Text(
                      qui ? c.qui : c.altrove,
                      style: c.impronta ? const TextStyle(fontFamily: Osf.mono, fontSize: 12) : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = _conflitti.length;
    final fatte = _scelte.length;
    return FinestraRidimensionabile(
      chiave: 'sincronia-conflitti',
      larghezza: 760,
      altezza: 600,
      larghezzaMin: 460,
      altezzaMin: 320,
      titolo: Text(n == 1 ? '1 conflitto da risolvere' : '$n conflitti da risolvere'),
      contenuto: ListView(
        children: [
          _nota(
            'Le stesse voci sono cambiate su due PC. Finché non scegli, ognuno tiene la sua versione e il resto '
            'continua a sincronizzarsi.',
          ),
          const SizedBox(height: 12),
          if (_conflitti.where((c) => !c.impronta).length > 1)
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  key: const Key('sincronia:tutto-qui'),
                  onPressed: _inCorso ? null : () => _tutti(true),
                  child: const Text('Tutto da questo PC'),
                ),
                OutlinedButton(
                  key: const Key('sincronia:tutto-altrove'),
                  onPressed: _inCorso ? null : () => _tutti(false),
                  child: const Text('Tutto dall\'altro PC'),
                ),
                if (_conflitti.any((c) => c.impronta)) _nota('Escluse le impronte dei server'),
              ],
            ),
          for (final c in _conflitti) ...[
            const Divider(height: 26),
            Text.rich(
              TextSpan(
                text: c.titolo,
                style: const TextStyle(fontWeight: FontWeight.w600),
                children: [
                  TextSpan(
                    text: '  ${c.dettaglio}',
                    style: const TextStyle(color: Osf.attenuato, fontWeight: FontWeight.normal),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [_lato(c, true), _lato(c, false)]),
            if (c.impronta) ...[
              const SizedBox(height: 8),
              _riga(
                Osf.sovrascritto,
                'Se non hai reinstallato il server, non scegliere quella nuova: qualcuno potrebbe essersi messo in '
                'mezzo.',
              ),
            ],
          ],
          if (_errore case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: _riga(Osf.errore, e, key: const Key('sincronia:errore')),
            ),
          const SizedBox(height: 8),
        ],
      ),
      azioni: [
        if (fatte > 0 && fatte < n)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
            child: _nota('$fatte su $n, il resto può aspettare'),
          ),
        TextButton(
          key: const Key('sincronia:annulla'),
          onPressed: _inCorso ? null : () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('sincronia:applica'),
          onPressed: _inCorso || fatte == 0 ? null : _applica,
          child: Text(_inCorso ? 'Attendi...' : (fatte == 1 ? 'Applica 1 scelta' : 'Applica $fatte scelte')),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- impostazioni

Future<void> rinnovaToken(BuildContext context, Sincronizzatore s) async {
  if (await chiediSblocco(context, s.percorsoArchivio) != UsoVault.usa || !context.mounted) return;
  final c = s.config!;
  _apri(context, rust.paginaNuovoToken(dispositivo: c.dispositivo));
  final fatto = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'sincronia-token',
      titolo: 'Rinnova il token',
      altezza: 320,
      campi: const [('sincronia:token', 'Incolla qui il token nuovo')],
      note: [
        'Nella pagina di GitHub scegli «Only select repositories» e il repo ${c.repo}.',
        'Il token vecchio si può poi cancellare da GitHub.',
      ],
      conferma: 'Salva',
      controlla: (v) => v[0].trim().isEmpty ? 'Incolla il token.' : null,
      esegui: (v) => rust.rinnovaToken(archivio: s.percorsoArchivio, token: v[0]),
    ),
  );
  if (fatto != UsoVault.usa) return;
  s.rileggi();
  await s.sincronizza();
}

Future<void> _mostraCodice(BuildContext context, Sincronizzatore s) async {
  var codice = '';
  final fatto = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'sincronia-codice-chiedi',
      titolo: 'Mostra il codice di recupero',
      altezza: 280,
      campi: const [('vault:principale', 'Password principale')],
      note: const ['Chi ha il codice e il file nel repo legge i tuoi dati.'],
      conferma: 'Mostra',
      controlla: (v) => v[0].isEmpty ? 'Scrivi la password principale.' : null,
      esegui: (v) async => codice = await rust.codiceDiRecupero(archivio: s.percorsoArchivio, principale: v[0]),
    ),
  );
  if (fatto != UsoVault.usa || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'sincronia-codice',
      larghezza: 560,
      altezza: 260,
      titolo: const Text('Codice di recupero'),
      contenuto: SingleChildScrollView(child: RiquadroCodice(codice)),
      azioni: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
    ),
  );
}

Future<void> _disattiva(BuildContext context, Sincronizzatore s) async {
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'sincronia-disattiva',
      altezza: 260,
      titolo: const Text('Disattivare la sincronizzazione su questo PC?'),
      contenuto: _nota(
        'I dati di questo PC e quelli nel repo restano. Per riattivarla servono un token e il codice di recupero.',
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          key: const Key('sincronia:conferma-disattiva'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Disattiva'),
        ),
      ],
    ),
  );
  if (si != true || !context.mounted) return;
  if (await chiediSblocco(context, s.percorsoArchivio) != UsoVault.usa) return;
  try {
    rust.disattivaSincronia(archivio: s.percorsoArchivio);
  } catch (e) {
    if (context.mounted) _breve(context, testoErrore(e));
  }
  s.azzera();
}

Future<void> impostazioniSincronia(BuildContext context, Sincronizzatore s) => showDialog<void>(
  context: context,
  builder: (ctx) => ListenableBuilder(
    listenable: s,
    builder: (ctx, _) {
      final c = s.config;
      Widget dato(String nome, String valore) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 130, child: _nota(nome)),
            Expanded(child: Text(valore)),
          ],
        ),
      );
      return FinestraRidimensionabile(
        chiave: 'sincronia-impostazioni',
        larghezza: 540,
        altezza: 460,
        larghezzaMin: 400,
        altezzaMin: 280,
        titolo: const Text('Sincronizzazione'),
        contenuto: c == null
            ? _nota('Non è attiva.')
            : ListView(
                children: [
                  dato('Repo', c.repo),
                  dato('Questo PC', c.dispositivo),
                  dato('Token', switch (c.scadenza) {
                    final g? => 'scade il ${g.split('-').reversed.join('/')}',
                    null => 'senza scadenza nota',
                  }),
                  const SizedBox(height: 6),
                  _riga(s.stato.colore, s.stato.testo),
                  Padding(padding: const EdgeInsets.only(left: 25), child: _nota(s.stato.spiegazione)),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        key: const Key('sincronia:versioni'),
                        onPressed: () => mostraVersioni(ctx, s),
                        child: const Text('Versioni precedenti...'),
                      ),
                      OutlinedButton(
                        key: const Key('sincronia:cambia-chiave'),
                        onPressed: () => cambiaChiave(ctx, s),
                        child: const Text('Cambia la chiave...'),
                      ),
                      OutlinedButton(
                        key: const Key('sincronia:rinnova'),
                        onPressed: () => rinnovaToken(ctx, s),
                        child: const Text('Rinnova il token'),
                      ),
                      OutlinedButton(
                        key: const Key('sincronia:mostra-codice'),
                        onPressed: () => _mostraCodice(ctx, s),
                        child: const Text('Mostra il codice di recupero'),
                      ),
                      OutlinedButton(
                        key: const Key('sincronia:disattiva'),
                        onPressed: () => _disattiva(ctx, s),
                        child: const Text('Disattiva'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _nota(
                    'Password collegate a Dashlane: passa solo il collegamento alla voce, mai la password. Sull\'altro '
                    'PC servono Dashlane attivo e il tuo ok la prima volta che si usa con un server.',
                  ),
                ],
              ),
        azioni: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
      );
    },
  ),
);

// ---------------------------------------------------------------- uscita

/// Prima di chiudere l'app manda le ultime modifiche. Falso se l'utente preferisce restare.
Future<bool> inviaPrimaDiUscire(
  BuildContext context,
  Sincronizzatore s, {
  Future<void> Function()? primaDiChiedere,
}) async {
  if (!s._inSospeso) return true;
  if (s.config!.pronta) {
    final attesa = ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Invio le ultime modifiche…'), duration: Sincronizzatore.attesaUscita),
    );
    try {
      await s.sincronizza(daFinestra: true).timeout(Sincronizzatore.attesaUscita);
      // Con un giro già in corso l'ultima modifica può essere rimasta fuori.
      if (s._inSospeso) await s.sincronizza(daFinestra: true).timeout(Sincronizzatore.attesaUscita);
    } on TimeoutException {
      // Lo dice la domanda qui sotto.
    }
    attesa?.close();
  }
  if (!s._daInviare) return true;
  await primaDiChiedere?.call();
  if (!context.mounted) return true;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => FinestraRidimensionabile(
          chiave: 'sincronia-uscita',
          altezza: 260,
          titolo: const Text('Chiudere senza inviare le ultime modifiche?'),
          contenuto: _nota(
            'Su questo PC sono salvate. Agli altri PC arriveranno la prossima volta che apri l\'app e il vault qui.',
          ),
          azioni: [
            TextButton(
              key: const Key('sincronia:resta'),
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Resta'),
            ),
            FilledButton(
              key: const Key('sincronia:chiudi'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Chiudi lo stesso'),
            ),
          ],
        ),
      ) ??
      false;
}
