// OpenSessionForge, verso la 0.1 Windows.
// All'avvio carica l'archivio locale (%APPDATA%\OpenSessionForge\archivio.json); l'import di una
// cartella Sessions di Xshell 8 passa da un'anteprima con i conteggi e si salva solo dopo conferma.
// L'albero mostra i valori risolti dal core Rust e permette modifiche con anteprima e conferma.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/appunti_rdp.dart';
import 'package:osf_app/src/rust/api/aggiornamento.dart' show appAvviata;
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/avvio.dart';
import 'package:osf_app/src/rust/api/blocco.dart' show bloccaConPrincipale, dimenticaBlocco;
import 'package:osf_app/src/rust/api/comandi.dart';
import 'package:osf_app/src/rust/api/mcp.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/alla_x.dart';
import 'package:osf_app/altro.dart';
import 'package:osf_app/anteprima.dart';
import 'package:osf_app/aree.dart';
import 'package:osf_app/aspetto.dart';
import 'package:osf_app/aggiornamento.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/comandi.dart';
import 'package:osf_app/dashlane.dart';
import 'package:osf_app/desktop_rdp.dart';
import 'package:osf_app/diretta.dart';
import 'package:osf_app/esporta.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/importa.dart';
import 'package:osf_app/incolla.dart';
import 'package:osf_app/invia.dart';
import 'package:osf_app/lampo.dart';
import 'package:osf_app/licenze.dart';
import 'package:osf_app/linguette.dart';
import 'package:osf_app/login_prompts.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/ordina.dart';
import 'package:osf_app/passi.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/riepilogo.dart';
import 'package:osf_app/riquadri.dart';
import 'package:osf_app/scelta_profilo.dart';
import 'package:osf_app/schermo_intero.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/src/rust/api/rdp.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/sftp.dart';
import 'package:osf_app/sincronia.dart';
import 'package:osf_app/struttura.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/trascina.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/vault.dart';
import 'package:osf_app/vista.dart';

/// Percorso del laboratorio sintetico, relativo alla cartella `app/` da cui si lancia
/// `flutter run`: proposto solo se la cartella Sessions di Xshell non esiste.
const percorsoLab = '../lab/xshell8-sintetico/Sessions';

/// Archivio alternativo (solo prove), da --dart-define=OSF_ARCHIVIO=...
const archivioDaAmbiente = String.fromEnvironment('OSF_ARCHIVIO');

Future<void> main() async {
  registraLicenze();
  await RustLib.init();
  runApp(const OsfApp());
}

/// Chiude l'app. Sostituibile nelle prove.
Future<void> Function() esciApp = () => ServicesBinding.instance.exitApplication(AppExitType.required);

class OsfApp extends StatefulWidget {
  const OsfApp({super.key, this.percorsoIniziale, this.percorsoArchivio});

  /// Cartella proposta per l'import; `null` = Sessions di Xshell se esiste, altrimenti il laboratorio.
  final String? percorsoIniziale;

  /// File dell'archivio locale; `null` = predefinito.
  final String? percorsoArchivio;

  @override
  State<OsfApp> createState() => _OsfAppState();
}

class _OsfAppState extends State<OsfApp> {
  final _blocco = BloccoApp();

  @override
  void initState() {
    super.initState();
    caratteri.addListener(_cambiatiCaratteri);
  }

  /// All'avvio li legge la pagina mentre si costruisce: il tema si rifa' appena finito.
  void _cambiatiCaratteri() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) setState(() {});
      })
      ..scheduleFrame();
  }

  @override
  void dispose() {
    caratteri.removeListener(_cambiatiCaratteri);
    dimenticaBlocco(chiave: BloccoApp.chiave);
    _blocco.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OpenSessionForge',
      debugShowCheckedModeBanner: false,
      theme: temaOsf(),
      // Sopra il navigatore: il blocco copre anche le finestre di dialogo.
      builder: (_, pagine) => SchermoBlocco(blocco: _blocco, child: pagine!),
      home: PaginaAlbero(
        blocco: _blocco,
        percorsoIniziale: widget.percorsoIniziale,
        percorsoArchivio: widget.percorsoArchivio ?? (archivioDaAmbiente.isEmpty ? null : archivioDaAmbiente),
      ),
    );
  }
}

class PaginaAlbero extends StatefulWidget {
  const PaginaAlbero({super.key, required this.blocco, this.percorsoIniziale, this.percorsoArchivio});

  final BloccoApp blocco;

  final String? percorsoIniziale;
  final String? percorsoArchivio;

  @override
  State<PaginaAlbero> createState() => _PaginaAlberoState();
}

class _PaginaAlberoState extends State<PaginaAlbero> {
  Archivio? _archivio;
  List<VoceAlbero> _voci = const [];

  /// Profili per nome, per mostrarne utente e tipo di accesso nelle proprietà.
  Map<String, ProfiloAuth> _noti = const {};
  List<String> _rapporto = const [];
  String? _errore;
  VoceAlbero? _selezionata;

  /// Cartelle aperte nell'albero, ricordate in `ui.json` accanto all'archivio.
  Set<String> _aperte = {};

  /// Aree di lavoro (R13) e quella che si vede. Ce n'e' sempre almeno una; con una sola il
  /// selettore non compare.
  final List<_Area> _aree = [_Area(areaIniziale)];
  late _Area _area = _aree.first;

  /// Vero da quando si usano le aree: il selettore resta anche se poi ne rimane una sola.
  bool _mostraAree = false;

  /// Le schede di tutte le aree: anche quelle nascoste restano collegate.
  Iterable<_Scheda> get _tutte => _aree.expand((a) => a.schede);

  /// Da qui in giu', cio' che riguarda schede e riquadri e' dell'area che si vede.
  /// Schede aperte, nell'ordine della barra.
  List<_Scheda> get _schede => _area.schede;

  /// Quali schede si vedono e dove; l'area e' l'ultima misurata.
  Disposizione get _vista => _area.vista;
  Size _areaVista = const Size(800, 600);
  final _chiaveVista = GlobalKey<VistaRiquadriState>();
  final _chiaveComandi = GlobalKey();

  Map<String, dynamic>? get _ultimaVista => _area.ultimaVista;
  Map<String, ({List<String> riquadri, String? attiva})> get _compressi => _area.compressi;

  /// Le schede non si trascinano.
  bool _schedeBloccate = false;
  SchermoIntero? _intero;

  /// Pannelli mostrati prima dello schermo intero dell'app, che li nasconde.
  ({bool albero, bool proprieta})? _pannelliPrima;

  /// Ha la tastiera quando nessuna scheda deve riceverla.
  final FocusNode _nessunaScheda = FocusNode(debugLabel: 'nessuna scheda', skipTraversal: true);

  /// Tasti gia' usati per una scorciatoia: ripetizioni e rilascio non arrivano alla sessione.
  final Set<PhysicalKeyboardKey> _tastiUsati = {};

  /// Scheda nel riquadro attivo; `null` se non ce ne sono o il riquadro e' vuoto.
  _Scheda? get _schedaAttiva => _schede.where((s) => s.chiave == _vista.attivo.scheda).firstOrNull;
  int get _attiva => _schede.indexWhere((s) => s.chiave == _vista.attivo.scheda);

  /// Ultime sessioni aperte (percorsi, la piu' recente prima), ricordate in `ui.json`.
  List<String> _recenti = [];
  bool _mostraRecenti = true;
  static const _maxRecenti = 10;

  /// Pannelli laterali (mostrati, fissati e larghezze), ricordati in `ui.json`. Un pannello fissato
  /// sta accanto alle sessioni; gli altri si aprono sopra e si richiudono da soli.
  bool _mostraAlbero = true;
  bool _fissoAlbero = true;
  bool _fissoProprieta = true;

  /// Passando da fissati a no i pannelli conservano scorrimento e modifiche aperte.
  final _chiaveAlbero = GlobalKey();
  final _chiaveProprieta = GlobalKey();

  /// Opzione: che cosa fa la x della finestra.
  AllaX _allaX = AllaX.chiudi;

  /// Opzione: da che parte sta la x sulle schede.
  LatoX _latoX = LatoX.sinistra;

  /// L'avviso «è ancora aperta» si mostra solo la prima volta che la finestra si nasconde.
  bool _avvisatoNascosta = false;

  /// Opzione: chiusa l'ultima scheda si chiude anche l'app.
  bool _chiudiConUltima = false;

  /// Opzione: effetto del doppio clic su una scheda.
  DoppioClic _doppioClic = DoppioClic.chiedi;

  /// Avviso di nuova versione; `null` nelle build che non si aggiornano.
  ControlloVersione? _versioni;
  Timer? _controlloDcli;
  bool _avvisaVersioni = true;
  String? _versioneSaltata;

  /// Il testo selezionato nel terminale va subito negli appunti.
  bool _copiaSelezione = true;
  bool _incollaDestro = true;

  /// Opzione: minuti di inattività prima di bloccare l'app, 0 = mai.
  int _bloccoDopo = 0;

  /// Lo stesso per le sessioni senza un tempo loro o della cartella.
  int _sessioniDopo = 0;

  /// Minuti dall'ultimo uso prima di chiudere il vault, 0 = mai.
  int _vaultDopo = 0;
  int _usiVault = 0;

  /// La scelta su Windows Hello come sta nel file.
  bool _helloSalvato = false;
  final _orologio = creaOrologio();
  final _inattivita = Inattivita();
  final _diretta = Diretta();
  final _composizione = Composizione();

  /// Quick Commands (R07): gli insiemi, la barra, e per ogni comando a più schede chi lo ha già avuto con
  /// una conferma.
  List<InsiemeComandi> _insiemi = const [];

  /// Barra dei Quick Commands aperta o chiusa dall'utente; `null` = aperta quando c'è almeno un insieme.
  bool? _mostraComandi;
  bool _fissoComandi = true;
  bool _tastiComandi = true;
  final _comandiConfermati = <ComandoRapido, Set<String>>{};
  final _agenti = AgentiAi();
  late final _sincronia = Sincronizzatore(
    percorsoArchivio: widget.percorsoArchivio,
    archivio: () => _archivio,
    // Con una finestra aperta l'utente sta modificando una copia dei dati, che al salvataggio vincerebbe.
    occupata: () => !mounted || widget.blocco.bloccata || !(ModalRoute.of(context)?.isCurrent ?? true),
    cambiato: _datiSincronizzati,
  );
  final _lampo = Lampo();
  RiquadroMinimo _riquadroMinimo = riquadroMinimoPredefinito;

  /// A che punto è «Apri tutti gli hosts», per la barra di stato; `null` = ferma.
  String? _apertura;

  /// Conta gli usi delle schede, per ordinarle dalla più recente.
  int _usi = 0;
  String? _ultimaUsata;
  bool _mostraComponi = false;
  double _altezzaComponi = 240;
  Timer? _controlloBlocco;

  /// Già detto che senza vault il blocco per inattività non si attiva.
  bool _avvisatoSenzaVault = false;

  /// Ultimo clic su una scheda. Il doppio clic si riconosce qui e non con `onDoubleTap`, che
  /// ritarderebbe ogni cambio di scheda in attesa del secondo clic.
  (_Scheda, Duration)? _ultimoClic;

  /// Istante del sistema in cui si e' premuto il mouse: se l'app e' lenta a ridisegnare, due clic
  /// ravvicinati restano ravvicinati.
  Duration _premuto = Duration.zero;
  late final AppLifecycleListener _cicloVita;
  bool _mostraProprieta = true;
  double _larghezzaAlbero = 300;

  final _scorriAlbero = ScrollController();
  final _trascina = ControlloTrascina();

  /// Riepilogo sotto l'albero (linguetta «Dettagli»).
  bool _mostraRiepilogo = true;

  /// Il riepilogo aperto da solo, con l'albero chiuso.
  bool _soloRiepilogo = false;

  late final _richiusura = Richiusura(
    occupata: () =>
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        widget.blocco.bloccata ||
        _trascina.attivo ||
        PannelloSopra.conTastiera() && primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null,
    chiudi: () => PannelloSopra.conTastiera() ? _abbandonaPannelli() : setState(_chiudiSopra),
  );
  List<RigaRiepilogo> _righe = const [];
  (VoceAlbero?, List<VoceAlbero>, Map<String, ProfiloAuth>, int)? _righeDi;

  /// Da dove arriva la password della selezione; `null` se non ne usa una.
  String? _originePassword;
  double _larghezzaProprieta = 340;

  /// Le righe senza un valore, in fondo alle proprietà sotto «Altro».
  bool _altroAperto = false;
  int _contatore = 0;

  /// Apre la sessione in una nuova scheda (doppio clic o pulsante nell'albero).
  /// Con `altre` chiede subito tutte le credenziali, anche se il profilo basterebbe.
  /// Restituisce la chiave della scheda, `null` se non si e' aperta.
  /// La scheda va in `area`; se manca, in quella della sessione o, senza, in quella che si vede.
  /// Con `copiaDi` una sessione SSH usa la connessione di quella scheda, se si puo'.
  /// Con `file` di una sessione SSH si aprono i file (SFTP) invece del terminale.
  /// Con `inSecondoPiano` si apre senza cambiare ciò che si vede, ma può chiedere le credenziali.
  /// Con `daAgente` la apre un agente AI: resta in secondo piano e non chiede nulla all'utente.
  String? _apri(
    VoceAlbero v, {
    bool altre = false,
    bool senzaPassi = false,
    bool file = false,
    _Area? area,
    ComandiTerminale? copiaDi,
    bool daAgente = false,
    bool inSecondoPiano = false,
  }) {
    final a = _archivio;
    if (a == null || v.cartella) return null;
    // La voce può venire da un menu aperto prima: vale lo stato di adesso.
    if (disattivata(_voci.where((x) => x.id == v.id).firstOrNull)) {
      _mostraErrore('${v.nome} è disattivato: tasto destro › Attiva host per collegarsi.');
      return null;
    }
    final DatiConnessione d;
    try {
      d = a.connessione(percorso: v.percorso, archivio: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore('$e');
      return null;
    }
    if (d.host.isEmpty) {
      _mostraErrore('${v.percorso}: host mancante');
      return null;
    }
    DatiConnessione rileggi() {
      if (disattivata(_voci.where((x) => x.id == v.id).firstOrNull)) throw const SessioneDisattivata();
      try {
        // Per identificativo: nel frattempo la sessione puo' aver cambiato nome.
        final ora = _voci.firstWhere((x) => x.id == v.id);
        final dati = _archivio!.connessione(percorso: ora.percorso, archivio: widget.percorsoArchivio);
        // Una scheda parla un solo protocollo: se e' cambiato, quello nuovo vale per una scheda nuova.
        return dati.protocollo == d.protocollo ? dati : d;
      } catch (_) {
        return d; // la sessione non c'e' piu' nell'albero: valgono i dati dell'apertura
      }
    }

    final id = 'scheda-${_contatore++}';
    final fileDiSsh = file && d.protocollo == 'SSH';
    final protocollo = fileDiSsh ? 'SFTP' : d.protocollo;
    final comandi = protocollo == 'SSH' ? ComandiTerminale() : null;
    final inCopia = ValueNotifier(false);
    final registratore = comandi ?? (const {'RDP', 'SFTP'}.contains(protocollo) ? ComandiRegistrazione() : null);
    final connessa = ValueNotifier(false);
    final chiusa = ValueNotifier(false);
    // Menu e pallino di registrazione seguono lo stato della scheda.
    void aggiornaMenu() {
      if (!mounted) return;
      setState(() {});
      _controllaDiretta();
    }

    connessa.addListener(() {
      final s = _tutte.where((s) => s.chiave == id).firstOrNull;
      s?.caduta = !connessa.value && !_schede.contains(s);
      if (!connessa.value) s?.fineSenzaConferma();
      if (connessa.value) {
        s?.haContenuto = true;
        _inattivita.tocca(id, _orologio.adesso());
      }
      aggiornaMenu();
    });
    registratore?.registrazione.addListener(aggiornaMenu);
    registratore?.inAvvio.addListener(aggiornaMenu);
    comandi?.passi.addListener(aggiornaMenu);
    comandi
      ?..digitato = ((d) => _ripeti(id, d))
      ..notaIncolla = () => _diretta.riceve(id) ? 'In diretta: va a ${_schedeInDiretta.length} sessioni.' : null;
    inCopia.addListener(aggiornaMenu);
    final Widget corpo = switch (protocollo) {
      'SSH' => PaginaTerminale(
        dati: d,
        archivio: widget.percorsoArchivio,
        rileggi: rileggi,
        altre: altre,
        senzaPassi: senzaPassi,
        copiaDi: copiaDi,
        daSola: daAgente,
        comandi: comandi,
        copiaSelezione: () => _copiaSelezione,
        incollaDestro: () => _incollaDestro,
        connessa: connessa,
        chiusa: chiusa,
        onTerminata: () {
          final s = _tutte.where((s) => s.chiave == id).firstOrNull;
          if (mounted && s != null) _schede.contains(s) ? _chiudiScheda(_schede.indexOf(s)) : _chiudiNascosta(s);
        },
      ),
      'RDP' => PaginaDesktopRdp(
        dati: d,
        archivio: widget.percorsoArchivio,
        rileggi: rileggi,
        altre: altre,
        connessa: connessa,
        chiusa: chiusa,
        registratore: registratore,
      ),
      'SFTP' => PaginaSftp(
        dati: d,
        archivio: widget.percorsoArchivio,
        rileggi: rileggi,
        altre: altre,
        copiaDi: copiaDi,
        connessa: connessa,
        chiusa: chiusa,
        inCopia: inCopia,
        comandi: registratore,
      ),
      _ => Center(child: Text('Protocollo ${d.protocollo} non ancora supportato')),
    };
    // Stessa sessione aperta piu' volte: titoli (e chiavi) distinti, "nome (2)", "nome (3)"...
    final titolo = _titoloLibero(fileDiSsh ? '${d.nome} · SFTP' : d.nome);
    final assegnata = _aspettoDi(v, 'area');
    final dove = area ?? (assegnata == null ? _area : _areaDiNome(assegnata));
    final nuova = _Scheda(
      id,
      titolo,
      protocollo,
      corpo,
      v.percorso,
      registratore,
      connessa,
      chiusa,
      inCopia,
      fileDiSsh,
    );
    nuova.usata = ++_usi;
    // Duplicata o riaperta dove la sua sessione non porterebbe: e' l'utente che la tiene li'.
    nuova.areaPropria = assegnata != null && dove.nome != assegnata;
    if (daAgente || inSecondoPiano) {
      // L'utente può star scrivendo altrove: né vista né tastiera si spostano.
      setState(() {
        if (daAgente) nuova.invioAi = _agenti.aperte;
        dove.schede.add(nuova);
        dove.vista.attivo.scheda ??= id;
        _affiancaGruppi();
      });
      if (dove == _area) _salvaVista();
      _salvaUi();
      return id;
    }
    if (dove != _area) _vaiAArea(dove);
    setState(() {
      _schede.add(nuova);
      _affiancaGruppi();
      _recenti
        ..remove(v.percorso)
        ..insert(0, v.percorso);
      if (_recenti.length > _maxRecenti) _recenti = _recenti.sublist(0, _maxRecenti);
      _selezionata = v;
      _riapriGruppo(_gruppoDi(nuova));
      _vista.mostra(id, _areaVista);
      _chiudiSopra();
    });
    _chiaveVista.currentState?.portaInVista(id);
    _tastieraAllaScheda();
    _salvaVista();
    _salvaUi();
    return id;
  }

  String _titoloLibero(String nome, [_Scheda? di]) {
    var titolo = nome;
    for (var n = 2; _tutte.any((s) => s != di && s.titolo == titolo); n++) {
      titolo = '$nome ($n)';
    }
    return titolo;
  }

  /// Valore effettivo di «colore» o «gruppo» di una voce dell'albero.
  static String? _aspettoDi(VoceAlbero? v, String proprieta) =>
      v?.proprieta.where((p) => p.nome == proprieta).firstOrNull?.valore;

  VoceAlbero? _voceDi(_Scheda s) => _voci.where((v) => v.percorso == s.percorso).firstOrNull;

  /// Il valore proprio della scheda vince su quello della sessione; vuoto = nessuno.
  String? _effettivo(_Scheda s, String? proprio, String proprieta) {
    final v = proprio ?? _aspettoDi(_voceDi(s), proprieta);
    return v == null || v.isEmpty ? null : v;
  }

  String? _coloreDi(_Scheda s) => _effettivo(s, s.colore, 'colore');
  String? _gruppoDi(_Scheda s) => _effettivo(s, s.gruppo, 'gruppo');

  /// Da chiamare quando cambiano schede o gruppi: chi sta insieme resta vicino nella barra.
  void _affiancaGruppi() {
    for (final a in _aree) {
      final gruppi = {for (final s in a.schede) s: _gruppoDi(s)};
      final ordinate = affiancaGruppi(a.schede, (s) => gruppi[s]);
      a.schede
        ..clear()
        ..addAll(ordinate);
      // Nella griglia le schede nuove entrano da sole, in fondo.
      for (final s in a.schede) {
        final v = a.vista;
        final sua = v.gruppo == null || v.gruppo == gruppi[s];
        if (v.viva && sua && !v.contiene(s.chiave)) v.accoda(s.chiave);
      }
      a.compressi.removeWhere((g, _) => !gruppi.containsValue(g));
      for (final MapEntry(key: s, value: g) in gruppi.entries) {
        if (a.compressi.containsKey(g) && a.vista.riquadroDi(s.chiave) != null) {
          _nascondiGruppo(a, g!);
          if (a == _area) _riempiVista(0);
        }
      }
    }
  }

  /// L'area con quel nome, creata se manca.
  _Area _areaDiNome(String nome) {
    final trovata = _aree.where((a) => a.nome == nome).firstOrNull;
    if (trovata != null) return trovata;
    final nuova = _Area(nome);
    _aree.add(nuova);
    return nuova;
  }

  /// Le aree a cui l'albero assegna qualche sessione esistono sempre, anche se ancora vuote.
  void _allineaAree() {
    for (final v in _voci) {
      if (_aspettoDi(v, 'area') case final a?) _areaDiNome(a);
    }
  }

  void _vaiAArea(_Area a) {
    if (a == _area) return;
    _fermaDiretta('area cambiata');
    if (_intero == SchermoIntero.sessione) _schermoIntero(null);
    setState(() {
      _area = a;
      for (final s in a.schede) {
        s.caduta = false;
      }
      _riempiVista(0);
      if (_schedaAttiva case final s?) _selezionaSessioneDi(s);
    });
    _tastieraAllaScheda();
    _salvaUi();
  }

  /// Sposta le schede ognuna nella sua area: le connessioni restano come sono. Restituisce quante si sono mosse.
  int _spostaSchede(Map<_Scheda, _Area> dove) {
    var mosse = 0;
    setState(() {
      for (final MapEntry(key: s, value: a) in dove.entries) {
        final da = _aree.where((x) => x.schede.contains(s)).firstOrNull;
        if (da == null || da == a) continue;
        final i = da.schede.indexOf(s);
        da.togli(s);
        a.schede.add(s);
        a.vista.attivo.scheda ??= s.chiave;
        if (da == _area) _riempiVista(i);
        if (a == _area) s.caduta = false;
        mosse++;
      }
      _affiancaGruppi();
    });
    return mosse;
  }

  /// L'utente sposta una scheda, senza seguirla. Da qui la scheda non segue piu' l'area della sua sessione,
  /// a meno che non la riporti proprio li'.
  void _spostaInArea(_Scheda s, _Area a) {
    if (_spostaSchede({s: a}) == 0) return;
    s.areaPropria = _aspettoDi(_voceDi(s), 'area') != a.nome;
    _controllaDiretta();
    _tastieraAllaScheda();
    _salvaVista();
    _salvaUi();
  }

  /// Dopo una modifica all'albero: le schede a cui e' cambiata l'area ci passano, tranne quelle messe altrove
  /// a mano. `prima` e' l'area che aveva la sessione di ogni scheda. Tolto il collegamento restano dove sono;
  /// con `annulla` tornano dov'erano prima di averlo.
  void _seguiAree(Map<_Scheda, String?> prima, {required bool annulla}) {
    final dove = <_Scheda, _Area>{};
    for (final MapEntry(key: s, value: vecchia) in prima.entries) {
      final voce = _voceDi(s);
      final nuova = _aspettoDi(voce, 'area');
      if (voce == null || nuova == vecchia || s.areaPropria) continue;
      final qui = _aree.firstWhere((a) => a.schede.contains(s));
      if (vecchia == null) s.areaLibera = qui;
      final a = nuova != null ? _areaDiNome(nuova) : (annulla ? s.areaLibera : null);
      if (a != null && a != qui && _aree.contains(a)) dove[s] = a;
    }
    if (dove.isEmpty) return;
    final davanti = _schedaAttiva;
    final inDiretta = _schedeInDiretta.length;
    final selezionata = _selezionata;
    _spostaSchede(dove);
    if (dove[davanti] case final a?) {
      // Chi guarda e scrive resta sulla stessa sessione: un'altra al suo posto riceverebbe i suoi tasti.
      _vaiAArea(a);
      _riapriGruppo(_gruppoDi(davanti!));
      a.vista.mostra(davanti.chiave, _areaVista);
      _selezionata = selezionata;
    }
    _controllaDiretta();
    _tastieraSeNonCompone();
    _salvaVista();
    _salvaUi();

    final aree = {for (final a in dove.values) a.nome};
    final n = dove.length;
    final testo = [
      '${n == 1 ? '«${dove.keys.first.titolo}» spostata' : '$n schede spostate'} '
          '${aree.length == 1 ? 'nell\'area «${aree.first}»' : 'nelle loro aree'}, senza scollegare nulla.',
      if (inDiretta > 0 && !_diretta.attiva)
        'Digitazione in diretta fermata.'
      else if (_schedeInDiretta.length < inDiretta)
        'Le schede spostate non ricevono più la digitazione in diretta.',
    ].join(' ');
    final a = _archivio;
    final fatto = a?.annullabile();
    if (a == null || annulla || fatto == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      return _mostraErrore(testo);
    }
    _mostraAnnullabile(testo, () {
      if (_archivio != a || a.annullabile() != fatto) {
        return _mostraErrore('Nel frattempo hai fatto altre modifiche: sposta le schede dal tasto destro.');
      }
      _annullaModifica(a);
    });
  }

  /// Sottomenu «Area di lavoro» del tasto destro su una scheda: dove sta e dove spostarla.
  PopupMenuEntry<VoceMenu> _voceArea(_Scheda s) => VoceTendina(
    key: const Key('scheda-menu:area'),
    testo: 'Area di lavoro',
    height: altezzaVoceMenu(),
    segno: SegnoTendina(_area.nome),
    righe: [
      for (final a in _aree)
        RigaTendina(
          'scheda-menu:area:nome:${a.nome}',
          a.nome,
          scelta: a == _area,
          valore: VoceMenu(a.nome, azione: () => _spostaInArea(s, a)),
        ),
      RigaTendina(
        'scheda-menu:area:nuova',
        'Nuova area...',
        stacco: true,
        valore: VoceMenu('Nuova area...', azione: () => _spostaInAreaNuova(s)),
      ),
    ],
  );

  Future<void> _spostaInAreaNuova(_Scheda s) async {
    final scelta = await chiediArea(context, titolo: 'Nuova area per ${s.titolo}');
    if (scelta?.valore case final nome? when mounted && _schede.contains(s)) _spostaInArea(s, _areaDiNome(nome));
  }

  Future<void> _nuovaArea() async {
    final scelta = await chiediArea(context, titolo: 'Nuova area di lavoro');
    if (scelta?.valore case final nome? when mounted) {
      _mostraAree = true;
      _vaiAArea(_areaDiNome(nome));
    }
  }

  Future<void> _rinominaArea(_Area area) async {
    final scelta = await chiediArea(context, titolo: 'Rinomina l\'area', iniziale: area.nome);
    final nome = scelta?.valore;
    if (nome == null || nome == area.nome || !mounted) return;
    if (_aree.any((a) => a.nome == nome)) return _mostraErrore('C\'è già un\'area che si chiama «$nome».');
    try {
      final a = _archivio;
      if (a != null && a.rinominaArea(vecchio: area.nome, nuovo: nome) > 0) {
        a.salvaLocale(percorso: widget.percorsoArchivio);
      }
      a?.rinominaAreaComandi(archivio: widget.percorsoArchivio, vecchio: area.nome, nuovo: nome);
    } catch (e) {
      return _mostraErrore(testoErrore(e));
    }
    setState(() {
      area.nome = nome;
      if (_archivio case final a?) {
        _leggiInsiemi(a);
        _rileggiVoci(a, spostaSchede: false);
      }
    });
    _salvaUi();
  }

  /// Le voci per eliminare un'area. Senza schede non c'e' nulla da scegliere.
  List<VoceMenu> _vociElimina(_Area area) => [
    VoceMenu('Lascia schede aperte', id: 'lascia', azione: () => _eliminaArea(area)),
    VoceMenu('Chiudi anche le schede', id: 'chiudi', azione: () => _eliminaArea(area, chiudi: true)),
  ];

  /// Elimina un'area, e il collegamento di cartelle e sessioni che vi si aprono. Le sue schede passano alla prima
  /// area che resta o, con `chiudi`, si chiudono. Chi resta si vede ancora, anche se è sola e vuota.
  Future<void> _eliminaArea(_Area area, {bool chiudi = false}) async {
    if (_aree.length < 2) return;
    final collegate = [
      for (final v in _voci)
        if (v.proprieta.any((p) => p.nome == 'area' && p.locale && p.valore == area.nome)) v,
    ];
    final attive = area.schede.where((s) => s.connessa.value).length;
    if ((collegate.isNotEmpty || (chiudi && attive > 0)) &&
        !await confermaEliminaArea(
          context,
          nome: area.nome,
          collegate: [for (final v in collegate) v.nome],
          schede: area.schede.length,
          attive: attive,
          erede: chiudi ? null : _aree.firstWhere((a) => a != area).nome,
          copie: area.schede.any((s) => s.inCopia.value),
        )) {
      return;
    }
    // Durante la conferma possono essere cambiate schede e aree.
    if (!mounted || !_aree.contains(area) || _aree.length < 2) return;
    final a = _archivio;
    var scollegate = 0;
    try {
      if (a != null && (scollegate = a.scollegaArea(nome: area.nome)) > 0) {
        a.salvaLocale(percorso: widget.percorsoArchivio);
      }
    } catch (e) {
      return _mostraErrore(testoErrore(e));
    }
    if (a != null && scollegate > 0) setState(() => _rileggiVoci(a, spostaSchede: false));

    final erede = _aree.firstWhere((x) => x != area);
    if (_area == area) _vaiAArea(erede);
    if (chiudi) {
      _togliSchede([...area.schede]);
    } else {
      _spostaSchede({
        for (final s in area.schede)
          s: switch (_aspettoDi(_voceDi(s), 'area')) {
            final nome? => _areaDiNome(nome),
            null => erede,
          },
      });
      for (final s in _tutte) {
        if (s.areaLibera == area) s.areaLibera = null;
      }
    }
    setState(() {
      _aree.remove(area);
      _mostraAree = true;
    });
    _controllaDiretta();
    _tastieraAllaScheda();
    _salvaVista();
    _salvaUi();
    if (chiudi && _tutte.isEmpty && _chiudiConUltima) return esciApp();
    if (a == null || scollegate == 0) return;
    final fatto = a.annullabile();
    _mostraAnnullabile('Area «${area.nome}» eliminata.', () {
      if (_archivio != a || a.annullabile() != fatto) {
        return _mostraErrore('Nel frattempo hai fatto altre modifiche: ricollega l\'area dal tasto destro.');
      }
      _annullaModifica(a);
    });
  }

  Future<void> _menuArea(_Area area, Offset dove) async {
    final scelta = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        PopupMenuItem(
          key: const Key('area-menu:blocca'),
          height: altezzaVoceMenu(),
          enabled: area.schede.any((s) => !s.bloccata),
          value: () => _bloccaSchede('l\'area «${area.nome}»', () => area.schede),
          child: const Text('Blocca area...'),
        ),
        if (area.schede.any((s) => s.bloccata))
          PopupMenuItem(
            key: const Key('area-menu:sblocca'),
            height: altezzaVoceMenu(),
            value: () => _sbloccaInsieme('l\'area «${area.nome}»', area.schede),
            child: const Text('Sblocca area...'),
          ),
        for (final v in _vociInvioAi('«${area.nome}»', area.schede))
          PopupMenuItem(
            key: Key('area-menu:${v.id}'),
            height: altezzaVoceMenu(),
            enabled: v.azione != null,
            value: v.azione,
            child: Text(v.testo),
          ),
        PopupMenuItem(
          key: const Key('area-menu:rinomina'),
          height: altezzaVoceMenu(),
          value: () => _rinominaArea(area),
          child: const Text('Rinomina...'),
        ),
        // L'area resta, con i suoi collegamenti: per togliere anche lei c'è «Elimina».
        PopupMenuItem(
          key: const Key('area-menu:chiudi-schede'),
          height: altezzaVoceMenu(),
          enabled: area.schede.isNotEmpty,
          value: () => _chiudiSchede([...area.schede], area: area.nome),
          child: const Text('Chiudi tutte le schede'),
        ),
        if (_aree.length > 1)
          area.schede.isEmpty
              ? PopupMenuItem(
                  key: const Key('area-menu:elimina'),
                  height: altezzaVoceMenu(),
                  value: () => _eliminaArea(area),
                  child: const Text('Elimina'),
                )
              : VoceTendina(
                  key: const Key('area-menu:elimina'),
                  testo: 'Elimina',
                  height: altezzaVoceMenu(),
                  righe: [
                    for (final v in _vociElimina(area)) RigaTendina('area-menu:${v.id}', v.testo, valore: v.azione),
                  ],
                )
        else
          PopupMenuItem(
            key: const Key('area-menu:nascondi'),
            height: altezzaVoceMenu(),
            value: () {
              setState(() => _mostraAree = false);
              _salvaUi();
            },
            child: const Text('Nascondi il selettore delle aree'),
          ),
      ],
    );
    if (mounted) scelta?.call();
  }

  /// La sessione di una scheda che non si vede e' terminata: la scheda si chiude e l'area resta com'e'.
  void _chiudiNascosta(_Scheda s) {
    s.registratore?.fermaRegistrazione?.call();
    setState(() => _aree.firstWhere((a) => a.schede.contains(s)).togli(s));
    _dimentica(s);
    WidgetsBinding.instance.addPostFrameCallback((_) => s.fuoco.dispose());
    if (_tutte.isEmpty && _chiudiConUltima) esciApp();
  }

  List<_Scheda> _schedeDelGruppo(String g) => [
    for (final s in _schede)
      if (_gruppoDi(s) == g) s,
  ];

  /// Colore dell'etichetta di un gruppo: quello delle sue schede, se e' uno solo.
  String? _coloreDelGruppo(String g) {
    final colori = {for (final s in _schedeDelGruppo(g)) _coloreDi(s)};
    return colori.length == 1 ? colori.single : null;
  }

  /// Gruppi gia' usati nell'albero o dalle schede aperte.
  List<String> _gruppiNoti() =>
      {for (final v in _voci) ?_aspettoDi(v, 'gruppo'), for (final s in _tutte) ?_gruppoDi(s)}.toList()..sort();

  Future<void> _cambiaNome(_Scheda s) async {
    final nome = _voceDi(s)?.nome ?? s.titolo;
    final scelta = await chiediNome(context, attuale: s.titolo, sessione: nome);
    _cambiaAspetto(s, scelta, (v) {
      s.nome = v;
      s.titolo = _titoloLibero(v ?? nome, s);
    });
  }

  /// Voce «Colore» del menu di una scheda, con i colori a cascata.
  PopupMenuEntry<VoceMenu> _voceColore(_Scheda s) => voceColore(
    key: const Key('scheda-menu:colore'),
    height: altezzaVoceMenu(),
    eredita: 'Come la sessione: ${_aspettoDi(_voceDi(s), 'colore') ?? 'nessun colore'}',
    attuale: s.colore,
    effettivo: _coloreDi(s),
    valore: (scelta) => VoceMenu('Colore', azione: () => _cambiaAspetto(s, scelta, (v) => s.colore = v)),
  );

  List<_Scheda> _inOrdine(CriterioSchede criterio, bool diretto) => ordinaSchede(
    _schede,
    criterio,
    diretto: diretto,
    titolo: (s) => s.titolo,
    usata: (s) => s.usata,
    affianca: (l) => affiancaGruppi(l, _gruppoDi),
  );

  /// Voce «Ordinamento» per le schede dell'area che si vede. La freccia dice com'è l'ordine adesso, o quale
  /// si avrebbe; se le schede sono già così, un altro clic le mette al contrario.
  PopupMenuEntry<VoceMenu> _voceOrdinamento() {
    RigaTendina<VoceMenu> riga(CriterioSchede criterio, String testo) {
      final diretto = _inOrdine(criterio, true);
      final giaDiretto = listEquals(diretto, _schede);
      final gia = giaDiretto || listEquals(_inOrdine(criterio, false), _schede);
      final possibile = _schede.length > 1 && !_schedeBloccate;
      return RigaTendina(
        'ordina:${criterio.name}',
        testo,
        segno: Icon(
          gia && !giaDiretto ? Icons.arrow_downward : Icons.arrow_upward,
          key: Key('verso:${criterio.name}:${gia && !giaDiretto ? 'inverso' : 'diretto'}'),
          size: 14,
          color: gia && possibile ? Osf.accento : Osf.tenue,
        ),
        valore: possibile ? VoceMenu(testo, azione: () => _ordina(criterio, !giaDiretto)) : null,
      );
    }

    return VoceTendina(
      key: const Key('scheda-menu:ordinamento'),
      testo: 'Ordinamento',
      height: altezzaVoceMenu(),
      larghezza: 200,
      righe: [riga(CriterioSchede.alfabetico, 'Alfabetico'), riga(CriterioSchede.recente, 'Recente')],
    );
  }

  void _ordina(CriterioSchede criterio, bool diretto) {
    final ordinate = _inOrdine(criterio, diretto);
    setState(
      () => _schede
        ..clear()
        ..addAll(ordinate),
    );
    _tastieraAllaScheda();
    _salvaVista();
  }

  /// Voce «Blocco per inattività»: un tempo per la sola scheda, che si può poi salvare sulla sessione.
  VoceMenu _voceTempo(_Scheda s) {
    const testo = 'Blocco per inattività';
    // Da bloccata chi passa di lì potrebbe spegnerlo.
    if (s.bloccata) return const VoceMenu(testo, id: 'tempo');
    final voce = _voceDi(s);
    final attuale = _tempoDi(s);
    final eredita = tempoBlocco(voce: voce, predefinito: _sessioniDopo);
    RigaTendina<VoceMenu> riga(int? minuti, String testo) => RigaTendina(
      'tempo:${minuti ?? 'eredita'}',
      testo,
      scelta: s.minuti == minuti,
      valore: VoceMenu(testo, azione: () => _cambiaTempo(s, minuti)),
    );
    return VoceMenu(
      testo,
      voce: VoceTendina(
        key: const Key('scheda-menu:tempo'),
        testo: testo,
        height: altezzaVoceMenu(),
        larghezza: 360,
        segno: Text(testoTempo(attuale.minuti), style: const TextStyle(color: Osf.tenue, fontSize: 12)),
        righe: [
          riga(null, 'Come la sessione: ${testoTempo(eredita.minuti)}, ${testoFonte(eredita)}'),
          for (final m in minutiBlocco) riga(m, '${testoMinuti(m)}, solo questa scheda'),
          riga(0, 'Mai, solo questa scheda'),
          RigaTendina(
            'tempo:salva',
            s.minuti == null ? 'Salva sulla sessione' : 'Salva sulla sessione: ${testoTempo(s.minuti!)}',
            stacco: true,
            valore: s.minuti == null || voce == null
                ? null
                : VoceMenu('Salva sulla sessione', azione: () => _salvaTempo(s)),
          ),
        ],
      ),
    );
  }

  TempoBlocco _tempoDi(_Scheda s) => tempoBlocco(scheda: s.minuti, voce: _voceDi(s), predefinito: _sessioniDopo);

  void _cambiaTempo(_Scheda s, int? minuti) {
    setState(() => s.minuti = minuti);
    // Il tempo nuovo si conta da adesso, non da quando la scheda era ferma.
    _inattivita.tocca(s.chiave, _orologio.adesso());
    if (_tempoDi(s).minuti > 0) {
      _avvisatoSenzaVault = false;
      _bloccoAutomaticoPossibile();
    }
    _tastieraAllaScheda();
  }

  /// Il tempo della scheda diventa quello della sessione, come da Proprietà.
  void _salvaTempo(_Scheda s) {
    final (a, voce, minuti) = (_archivio, _voceDi(s), s.minuti);
    if (a == null || voce == null || minuti == null) return;
    try {
      a.applica(
        percorso: voce.percorso,
        proprieta: proprietaBlocco,
        valore: minuti == 0 ? '' : '$minuti',
        portata: 'cartella',
      );
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore(testoErrore(e));
      return;
    }
    setState(() {
      s.minuti = null;
      _rileggiVoci(a);
    });
    _inattivita.tocca(s.chiave, _orologio.adesso());
    _mostraErrore('Blocco per inattività di «${voce.nome}»: ${testoTempo(minuti)}.');
    _tastieraAllaScheda();
  }

  Future<void> _nuovoGruppo(_Scheda s) async {
    final scelta = await nuovoGruppo(context, titolo: 'Nuovo gruppo per ${s.titolo}');
    if (scelta == null || !mounted) return _tastieraAllaScheda();
    _salvaGruppo(s, scelta.valore);
  }

  /// Il gruppo scelto da una scheda si salva sulla sua sessione, così torna a ogni apertura; con «Annulla».
  /// `null` = quello della cartella, `''` = nessuno. Senza più la sessione nell'albero vale per la sola scheda.
  void _salvaGruppo(_Scheda s, String? valore) {
    final (a, voce, proprio) = (_archivio, _voceDi(s), s.gruppo);
    if (a == null || voce == null) return _cambiaAspetto(s, (valore: valore), (v) => s.gruppo = v);
    final salvato = voce.proprieta.where((p) => p.nome == 'gruppo' && p.locale).firstOrNull;
    if (valore == null ? salvato == null : salvato != null && (salvato.valore ?? '') == valore) {
      return _cambiaAspetto(s, (valore: null), (v) => s.gruppo = v);
    }
    try {
      a.applica(percorso: voce.percorso, proprieta: 'gruppo', valore: valore, portata: 'cartella');
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore(testoErrore(e));
      return;
    }
    setState(() {
      s.gruppo = null;
      _rileggiVoci(a);
      // Messa in un gruppo nascosto, sparirebbe sotto il mouse.
      if (_schede.contains(s)) _riapriGruppo(_gruppoDi(s));
    });
    _salvaVista();
    _tastieraAllaScheda();
    final fatto = a.annullabile();
    _mostraAnnullabile(
      switch (_gruppoDi(s)) {
        final g? => '«${voce.nome}» è nel gruppo «$g», anche alle prossime aperture.',
        null => '«${voce.nome}» non è più in un gruppo.',
      },
      () {
        if (_archivio != a || a.annullabile() != fatto) {
          return _mostraErrore('Nel frattempo hai fatto altre modifiche: cambia il gruppo dal tasto destro.');
        }
        s.gruppo = proprio;
        _annullaModifica(a);
        _salvaVista();
      },
    );
  }

  /// Mentre la finestra era aperta la scheda puo' essersi chiusa.
  void _cambiaAspetto(_Scheda s, SceltaAspetto? scelta, void Function(String?) cambia) {
    if (!mounted) return;
    if (scelta != null && _schede.contains(s)) {
      setState(() {
        cambia(scelta.valore);
        // Messa in un gruppo nascosto, sparirebbe sotto il mouse.
        _riapriGruppo(_gruppoDi(s));
        _affiancaGruppi();
      });
      _salvaVista();
    }
    _tastieraAllaScheda();
  }

  /// Menu del tasto destro sull'etichetta di un gruppo.
  Future<void> _menuGruppo(String g, Offset dove) => _mostraVoci(_schedeDelGruppo(g).first, dove, _azioniGruppo(g));

  /// Ciò che si può fare con tutte le schede di un gruppo dell'area che si vede.
  List<VoceMenu> _azioniGruppo(String g) {
    final schede = _schedeDelGruppo(g);
    return [
      VoceMenu(_compressi.containsKey(g) ? 'Mostra il gruppo' : 'Nascondi il gruppo', azione: () => _comprimi(g)),
      VoceMenu('Griglia del gruppo', azione: schede.length < 2 ? null : () => _grigliaGruppo(g)),
      VoceMenu(
        'Invia al gruppo...',
        id: 'invia-gruppo',
        azione: () => _apriComponi(s: schede.first, ambito: Ambito.gruppo),
      ),
      VoceMenu(
        'Blocca gruppo...',
        id: 'blocca-gruppo',
        azione: schede.every((s) => s.bloccata)
            ? null
            : () => _bloccaSchede('il gruppo «$g»', () => _schedeDelGruppo(g)),
      ),
      if (schede.any((s) => s.bloccata))
        VoceMenu('Sblocca gruppo...', id: 'sblocca-gruppo', azione: () => _sbloccaInsieme('il gruppo «$g»', schede)),
      ..._vociInvioAi('«$g»', schede),
      VoceMenu('Chiudi il gruppo', azione: () => _chiudiSchede(_schedeDelGruppo(g))),
    ];
  }

  /// Le voci del sottomenu «Gruppo» di una scheda, per il tasto destro o per un menu in alto: dove sta, in quale
  /// metterla e, se è in un gruppo, cosa fare con tutto il gruppo.
  List<VoceMenu> _vociGruppo(_Scheda? s) {
    if (s == null) return const [VoceMenu('Nessuna scheda aperta', id: 'gruppo:vuoto')];
    void metti(String? g) => _salvaGruppo(s, g);
    final voce = _voceDi(s);
    final salvato = voce?.proprieta.where((p) => p.nome == 'gruppo' && p.locale).firstOrNull;
    final suo = s.gruppo ?? (salvato == null ? null : salvato.valore ?? '');
    final sopra = voce == null || !voce.percorso.contains('/')
        ? null
        : _voci.where((v) => v.percorso == voce.percorso.substring(0, voce.percorso.lastIndexOf('/'))).firstOrNull;
    final ereditato = _aspettoDi(sopra, 'gruppo') ?? '';
    return [
      VoceMenu(
        'Come la cartella: ${ereditato.isEmpty ? 'nessun gruppo' : ereditato}',
        id: 'gruppo:eredita',
        spunta: suo == null,
        azione: () => metti(null),
      ),
      VoceMenu('Nessun gruppo', id: 'gruppo:nessuno', spunta: suo == '', azione: () => metti('')),
      for (final g in _gruppiNoti()) VoceMenu(g, id: 'gruppo:nome:$g', spunta: suo == g, azione: () => metti(g)),
      VoceMenu('Nuovo gruppo...', id: 'gruppo:nuovo', azione: () => _nuovoGruppo(s)),
      if (_gruppoDi(s) case final g?) ..._azioniGruppo(g),
    ];
  }

  /// [_vociGruppo] come sottomenu del tasto destro.
  PopupMenuEntry<VoceMenu> _voceGruppo(_Scheda s) {
    final voci = _vociGruppo(s);
    final nuovo = voci.indexWhere((v) => v.id == 'gruppo:nuovo');
    return VoceTendina(
      key: const Key('scheda-menu:gruppo'),
      testo: 'Gruppo',
      height: altezzaVoceMenu(),
      larghezza: 320,
      segno: switch (_gruppoDi(s)) {
        final g? => SegnoTendina(g),
        null => null,
      },
      righe: [
        for (final (i, v) in voci.indexed)
          RigaTendina(
            'scheda-menu:${v.id ?? v.testo}',
            v.testo,
            scelta: v.spunta ?? false,
            stacco: i == 2 || i == nuovo + 1,
            valore: v.azione == null ? null : v,
          ),
      ],
    );
  }

  /// Le schede che si vedono nella barra: senza quelle dei gruppi nascosti.
  List<_Scheda> get _inBarra => [
    for (final s in _schede)
      if (!_compressi.containsKey(_gruppoDi(s))) s,
  ];

  /// Clic sull'etichetta di un gruppo: nasconde linguette e riquadri, o rimette tutto dov'era.
  void _comprimi(String g) {
    setState(() {
      if (!_riapriGruppo(g)) {
        _nascondiGruppo(_area, g);
        // Come cambiando scheda: si torna all'ultima usata tra quelle che restano.
        if (!_vista.divisa && _vista.attivo.scheda == null) {
          final altre = _inBarra..sort((a, b) => b.usata.compareTo(a.usata));
          if (altre.firstOrNull case final s?) _vista.mostra(s.chiave, _areaVista);
        }
      }
      if (_schedaAttiva case final s?) _selezionaSessioneDi(s);
    });
    _tastieraSeNonCompone();
  }

  /// Nasconde un gruppo in un'area e ricorda quali riquadri aveva.
  void _nascondiGruppo(_Area a, String g) {
    final prima = a.compressi[g];
    final sue = {
      for (final s in a.schede)
        if (_gruppoDi(s) == g) s.chiave,
    };
    final attiva = a.vista.attivo.scheda;
    final riquadri = a.vista.visibili.where(sue.contains).toList();
    a.compressi[g] = (
      riquadri: [...?prima?.riquadri, ...riquadri],
      attiva: sue.contains(attiva) ? attiva : prima?.attiva,
    );
    riquadri.forEach(a.vista.nascondi);
  }

  /// Riapre un gruppo nascosto dell'area che si vede; falso se non lo era.
  bool _riapriGruppo(String? g) {
    final c = _compressi.remove(g);
    if (c == null) return false;
    final davanti = _vista.attivo.scheda;
    for (final k in c.riquadri) {
      if (_schede.any((s) => s.chiave == k)) _vista.riporta(k, _areaVista);
    }
    // La tastiera torna a chi l'aveva quando si è nascosto; altrimenti resta dov'è.
    if (_vista.riquadroDi(c.attiva ?? '') ?? _vista.riquadroDi(davanti ?? '') case final r?) _vista.attivo = r;
    return true;
  }

  void _grigliaGruppo(String g) {
    final schede = _schedeDelGruppo(g);
    if (schede.isEmpty) return;
    setState(() => _riapriGruppo(g));
    _griglia(schede, g);
  }

  /// Perche' una scheda non puo' ricevere un testo inviato a piu' sessioni; `null` = puo'.
  String? _nonRiceve(_Scheda s) {
    final c = s.comandi;
    if (c == null) return s.protocollo == 'SFTP' ? 'file SFTP' : 'desktop ${s.protocollo}';
    if (!s.connessa.value) return 'non collegata';
    if (s.chiusa.value) return 'bloccata';
    // Il testo finirebbe tra le risposte dei passi, per esempio in una richiesta di password.
    if (c.passi.value) return 'passi dopo il login in corso';
    return null;
  }

  /// Ctrl+Maiusc+I: ferma la diretta se c'è, altrimenti apre il riquadro, ci porta la tastiera o lo chiude.
  void _commutaComponi() {
    if (_diretta.attiva) return _fermaDiretta();
    _mostraComponi && _intero != SchermoIntero.sessione && _composizione.fuoco.hasFocus
        ? _chiudiComponi()
        : _apriComponi();
  }

  /// Apre il riquadro per comporre, per la scheda `s` o per il suo gruppo.
  void _apriComponi({_Scheda? s, Ambito? ambito}) {
    if (_intero == SchermoIntero.sessione) _schermoIntero(null);
    if (s != null && ambito == Ambito.una && s != _schedaAttiva) _vaiAScheda(_schede.indexOf(s));
    setState(() {
      _mostraComponi = true;
      if (ambito != null) _composizione.ambito = ambito;
      if (ambito == Ambito.gruppo && s != null) _composizione.gruppo = _gruppoDi(s);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mostraComponi) _composizione.fuoco.requestFocus();
    });
  }

  void _chiudiComponi() {
    setState(() => _mostraComponi = false);
    // Riaperto, il primo invio a più sessioni si conferma di nuovo.
    _composizione
      ..confermate = {}
      ..esito = null;
    _tastieraAllaScheda();
  }

  void _leggiInsiemi(Archivio a) {
    try {
      _insiemi = a.insiemiComandi(archivio: widget.percorsoArchivio);
    } catch (e) {
      _insiemi = const [];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _mostraErrore(testoErrore(e));
      });
    }
  }

  /// L'insieme scelto a mano per la scheda vince su quello automatico; vuoto = nessuno.
  String? _insiemeDi(_Scheda s) => switch (s.insieme) {
    null => _insiemeAutomatico(s)?.nome,
    '' => null,
    final nome => nome,
  };

  /// Vince il più specifico: gruppo di schede, poi sessione o cartella, poi area. `da` dice da dove arriva.
  ({String nome, String da})? _insiemeAutomatico(_Scheda s) {
    final suo = _voceDi(s)?.proprieta.where((p) => p.nome == proprietaComandi).firstOrNull;
    if (suo?.origine == 'non applicabile') return null;
    if (_gruppoDi(s) case final g?) {
      final i = _insiemi.where((i) => i.gruppi.contains(g)).firstOrNull;
      if (i != null) return (nome: i.nome, da: 'dal gruppo «$g»');
    }
    if (suo?.valore case final nome? when nome.isNotEmpty) return (nome: nome, da: 'dalla sessione');
    // «Nessuno» scelto su sessione o cartella ferma anche l'area.
    if (suo != null && suo.origine != 'predefinito') return null;
    final area = _aree.where((a) => a.schede.contains(s)).firstOrNull?.nome;
    final i = _insiemi.where((i) => i.aree.contains(area)).firstOrNull;
    return i == null ? null : (nome: i.nome, da: 'dall\'area «$area»');
  }

  /// I comandi della scheda attiva: vuoti senza un insieme, `null` se quello indicato non esiste più.
  List<ComandoRapido>? get _comandiInVista {
    final s = _schedaAttiva;
    final nome = s == null ? null : _insiemeDi(s);
    if (nome == null) return const [];
    return _insiemi.where((i) => i.nome == nome).firstOrNull?.comandi;
  }

  bool get _comandiAperti => _mostraComandi ?? _insiemi.isNotEmpty;

  bool get _barraComandiInVista => _comandiAperti && _intero != SchermoIntero.sessione;

  /// Manda un Quick Command. Come in «Invia a», verso più schede si conferma la prima volta e quando cambia chi
  /// riceve. Verso la scheda attiva, con la digitazione in diretta accesa, va a chi è in diretta.
  Future<void> _mandaComando(ComandoRapido c) async {
    final s = _schedaAttiva;
    if (s == null || s.bloccata || widget.blocco.bloccata) return;
    final d = destinazioni[c.inviaA] ?? destinazioni['attiva']!;
    final inDiretta = d.ambito == Ambito.una && _diretta.riceve(s.chiave) && _diretta.tocca();
    final scelti = inDiretta
        ? _destinatari.where((x) => _diretta.riceve(x.chiave)).toList()
        : scelte(_destinatari, d.ambito, switch (d.ambito) {
            Ambito.gruppo => _gruppoDi(s),
            Ambito.colore => _coloreDi(s),
            _ => s.chiave,
          });
    final chi = scelti.where((x) => x.motivo == null).toList();
    if (chi.isEmpty) {
      return _esitoComando(switch (d.ambito) {
        Ambito.gruppo when scelti.isEmpty => '«${c.nome}» va al gruppo, ma ${s.titolo} non è in un gruppo.',
        Ambito.colore when scelti.isEmpty =>
          '«${c.nome}» va alle schede dello stesso colore, ma ${s.titolo} non ne ha uno.',
        _ => '«${c.nome}» non inviato: ${scelti.map((x) => '${x.titolo} (${x.motivo})').join(', ')}.',
      });
    }
    final testo = testoDaIncollare(c.testo).replaceFirst(RegExp(r'\r+$'), '');
    final chiavi = {for (final x in chi) x.chiave};
    final aPiu = d.ambito != Ambito.una;
    if (c.conferma || aPiu && !setEquals(_comandiConfermati[c], chiavi)) {
      final si = await confermaInvio(context, testo: testo, conInvio: c.invio, chi: scelti, comando: c.nome);
      if (!mounted) return;
      if (!si) return _tastieraAllaScheda();
      if (aPiu) _comandiConfermati[c] = chiavi;
    }
    final esito = _inviaTesto((testo: testo, conInvio: c.invio, chiavi: chiavi.toList()), digitato: true);
    // Verso una scheda sola il risultato si vede nel terminale.
    if (aPiu || esito != 'Inviato a 1 sessione.' && !inDiretta) _esitoComando('«${c.nome}»: $esito');
    _tastieraAllaScheda();
  }

  /// Sopra la barra dei comandi e quella di stato, così il comando dopo resta a portata di clic.
  void _esitoComando(String testo) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(testo),
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          (_chiaveComandi.currentContext?.size?.height ?? BarraComandi.altezza) + 34,
        ),
      ),
    );

  /// Con un insieme che non c'è più si apre il primo.
  void _nuovoComando() {
    final s = _schedaAttiva;
    _modificaComandi(insieme: s == null ? null : _insiemeDi(s), nuovo: true);
  }

  /// Dalla barra ancora vuota: il primo insieme creato si vede subito nella scheda attiva.
  Future<void> _primoInsieme() async {
    final s = _schedaAttiva;
    await _modificaComandi(nuovo: true);
    // Più di uno, per esempio importati da lì: non si indovina quale.
    if (!mounted || s == null || _insiemi.length != 1) return;
    if (_insiemeDi(s) == null) setState(() => s.insieme = _insiemi.single.nome);
  }

  Future<void> _modificaComandi({String? insieme, int? indice, bool nuovo = false}) async {
    final a = _archivio;
    if (a == null) return;
    // Riletti adesso: l'uso degli insiemi segue le modifiche all'albero.
    _leggiInsiemi(a);
    final esito = await modificaInsiemi(
      context,
      insiemi: _insiemi,
      luoghi: (
        nodi: [
          for (final v in _voci)
            if (v.cartella) v.percorso,
        ],
        gruppi: _gruppiNoti(),
        aree: [for (final x in _aree) x.nome],
      ),
      insieme: insieme,
      indice: indice,
      nuovo: nuovo,
      salva: (insiemi) {
        a.salvaInsiemiComandi(archivio: widget.percorsoArchivio, insiemi: insiemi);
        // Anche la scelta fatta per una sola scheda segue il nome nuovo; quella di un insieme eliminato cade.
        final nomi = {for (final i in insiemi) ?i.vecchio: i.nome.trim()};
        for (final s in _tutte) {
          if (s.insieme case final n? when n.isNotEmpty) s.insieme = nomi[n];
        }
      },
    );
    if (esito == EsitoInsiemi.annullato || !mounted) return;
    setState(() {
      _leggiInsiemi(a);
      _rileggiVoci(a);
    });
    if (esito == EsitoInsiemi.importa) await _importaComandi(a);
  }

  Future<void> _importaComandi(Archivio a) async {
    final fatto = await importaComandiXshell(
      context,
      a,
      cartella: _cartellaXshell,
      percorsoArchivio: widget.percorsoArchivio,
    );
    if (!fatto || !mounted) return;
    _leggiInsiemi(a);
    _rileggi();
  }

  /// Menu della barra: l'insieme solo per questa scheda, la finestra di modifica, la barra stessa.
  Future<void> _menuInsieme(Offset dove) async {
    final s = _schedaAttiva;
    if (s == null) return;
    final auto = _insiemeAutomatico(s);
    final presente = s.insieme;
    PopupMenuEntry<VoidCallback> voce(String chiave, String testo, bool scelta, VoidCallback azione) =>
        CheckedPopupMenuItem(key: Key('quick-scelta:$chiave'), value: azione, checked: scelta, child: Text(testo));
    final scelta = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromLTRB(dove.dx, dove.dy, dove.dx, 0),
      items: [
        voce(
          'sessione',
          'Automatico: ${auto == null ? 'nessun gruppo' : '${auto.nome}, ${auto.da}'}',
          presente == null,
          () => s.insieme = null,
        ),
        for (final i in _insiemi) voce('nome:${i.nome}', i.nome, presente == i.nome, () => s.insieme = i.nome),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const Key('quick-modifica'),
          value: () => _modificaComandi(insieme: _insiemeDi(s)),
          child: const Text('Modifica i gruppi di comandi...'),
        ),
        PopupMenuItem(value: _commutaBarraComandi, child: const Text('Nascondi la barra')),
      ],
    );
    if (scelta == null || !mounted) return;
    scelta();
    setState(() {});
  }

  Future<void> _menuComando(int i, Offset dove) async {
    final s = _schedaAttiva;
    final insieme = s == null ? null : _insiemeDi(s);
    if (insieme == null) return;
    final si = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromLTRB(dove.dx, dove.dy, dove.dx, 0),
      items: const [PopupMenuItem(key: Key('quick-modifica-comando'), value: true, child: Text('Modifica...'))],
    );
    if (si == true && mounted) await _modificaComandi(insieme: insieme, indice: i);
  }

  void _commutaBarraComandi() {
    setState(() => _mostraComandi = !_comandiAperti);
    _salvaUi();
  }

  /// Le schede dell'area attiva come destinatarie di un invio.
  List<Destinatario> get _destinatari => [
    for (final x in _schede)
      (chiave: x.chiave, titolo: x.titolo, colore: _coloreDi(x), gruppo: _gruppoDi(x), motivo: _nonRiceve(x)),
  ];

  /// Manda il testo a chi era in vista; chi nel frattempo non può più ricevere resta fuori e si dice.
  String _inviaTesto(Invio invio, {bool digitato = false}) {
    final fuori = <String>[];
    var ricevuto = 0;
    for (final x in _schede.where((x) => invio.chiavi.contains(x.chiave))) {
      final motivo = _nonRiceve(x);
      final invia = x.comandi?.invia;
      if (motivo != null || invia == null) {
        fuori.add('${x.titolo} (${motivo ?? 'non collegata'})');
        continue;
      }
      invia(invio.testo, conInvio: invio.conInvio, digitato: digitato);
      ricevuto++;
    }
    final chiuse = invio.chiavi.length - ricevuto - fuori.length;
    return [
      ricevuto == 1 ? 'Inviato a 1 sessione.' : 'Inviato a $ricevuto sessioni.',
      if (fuori.isNotEmpty) 'Non hanno ricevuto: ${fuori.join(', ')}.',
      if (chiuse > 0) 'Chiuse nel frattempo: $chiuse.',
    ].join(' ');
  }

  List<_Scheda> get _schedeInDiretta => [
    for (final s in _schede)
      if (_diretta.riceve(s.chiave)) s,
  ];

  /// La scheda attiva è fuori elenco: ciò che si scrive resta lì.
  bool get _direttaInPausa => !_diretta.riceve(_schedaAttiva?.chiave ?? '');

  void _avviaDiretta(List<String> chiavi) {
    final chi = [
      for (final s in _schede)
        if (chiavi.contains(s.chiave) && _nonRiceve(s) == null) s,
    ];
    if (chi.length < 2) return _mostraErrore('Per la diretta servono almeno due sessioni collegate.');
    _diretta.avvia([for (final s in chi) s.chiave]);
    // Si scrive nei terminali: il riquadro si chiude e non torna da solo. Il testo resta per quando si riapre.
    if (_mostraComponi) _chiudiComponi();
    _direttaInPausa ? _vaiAScheda(_schede.indexOf(chi.first)) : _tastieraAllaScheda();
  }

  /// Vero se la tastiera è nel riquadro e non in un terminale.
  bool get _staComponendo => _mostraComponi && _composizione.fuoco.hasFocus;

  void _fermaDiretta([String? perche]) {
    if (!_diretta.attiva) return;
    _diretta.ferma();
    if (perche != null) _mostraErrore('Digitazione in diretta fermata: $perche.');
    if (!widget.blocco.bloccata) _tastieraSeNonCompone();
  }

  /// Chi non può più ricevere esce e non rientra da solo; con una sola sessione la diretta finisce.
  void _controllaDiretta() {
    if (!_diretta.attiva) return;
    final uscite = <String>[];
    for (final s in _tutte.where((s) => _diretta.riceve(s.chiave)).toList()) {
      final motivo = _schede.contains(s) ? _nonRiceve(s) : 'in un\'altra area';
      if (motivo == null) continue;
      _diretta.togli(s.chiave);
      uscite.add('${s.titolo} ($motivo)');
    }
    if (_schedeInDiretta.length < 2) {
      _fermaDiretta(uscite.isEmpty ? 'resta una sola sessione' : 'esce ${uscite.join(', ')}');
    } else if (uscite.isNotEmpty) {
      _mostraErrore('Fuori dalla diretta: ${uscite.join(', ')}.');
    }
  }

  /// Ripete sulle altre ciò che si è scritto nella scheda `da`.
  void _ripeti(String da, Digitato digitato) {
    if (!_diretta.riceve(da) || !_diretta.tocca()) return;
    _controllaDiretta();
    if (!_diretta.riceve(da)) return;
    final ora = _orologio.adesso();
    for (final s in _schedeInDiretta.where((s) => s.chiave != da)) {
      _inattivita.tocca(s.chiave, ora);
      s.comandi?.ripeti?.call(digitato);
    }
  }

  /// Menu del tasto destro su una cartella.
  Future<void> _menuCartella(VoceAlbero v, Offset dove) async {
    final quante = _daAprire(v).length;
    final scelta = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        PopupMenuItem(
          key: const Key('menu:apri-tutti'),
          height: altezzaVoceMenu(),
          value: _apriTutti,
          enabled: quante > 0 && _apertura == null,
          child: Text('Apri tutti gli hosts ($quante)'),
        ),
        const PopupMenuDivider(),
        _voceStruttura(_Struttura.nuovaSessione),
        _voceStruttura(_Struttura.nuovaCartella),
        _voceStruttura(_Struttura.rinomina),
        _voceStruttura(_Struttura.archivia),
        _voceStruttura(_Struttura.elimina),
        const PopupMenuDivider(),
        _voceStato(v),
        const PopupMenuDivider(),
        ..._vociAspetto(v),
      ],
    );
    if (scelta == _apriTutti) return mounted ? _apriTutti(v) : null;
    if (scelta != null && mounted) await _cambiaDaMenu(v, scelta);
  }

  PopupMenuEntry<Object> _voceStato(VoceAlbero v) {
    final s = disattivata(v) ? _Struttura.attiva : _Struttura.disattiva;
    return _voceStruttura(s);
  }

  /// Attiva o disattiva una sessione, o una cartella con tutto il contenuto. Le schede aperte restano collegate.
  void _cambiaStato(VoceAlbero v, bool attivo) {
    if (_cambiaAlbero((a) => a.cambiaStato(id: v.id, attivo: attivo)) case final errore?) return _mostraErrore(errore);
    if (attivo) return;
    final aperte = _tutte.where((s) => s.connessa.value && _sotto(v, s.percorso)).length;
    if (aperte > 0) {
      _mostraErrore(
        '${v.nome} è disattivato. ${aperte == 1 ? 'La scheda aperta resta collegata' : 'Le $aperte schede aperte restano collegate'}.',
      );
    }
  }

  /// Vero se `percorso` è la voce o sta al suo interno.
  static bool _sotto(VoceAlbero v, String percorso) => percorso == v.percorso || percorso.startsWith('${v.percorso}/');

  /// Le sessioni di una cartella, sottocartelle comprese, che «Apri tutti gli hosts» aprirebbe.
  List<VoceAlbero> _daAprire(VoceAlbero cartella) {
    final aperte = {for (final s in _tutte) s.percorso};
    return [
      for (final v in _voci)
        if (!v.cartella &&
            _sotto(cartella, v.percorso) &&
            const {'SSH', 'RDP', 'SFTP'}.contains(v.protocollo) &&
            !disattivata(v) &&
            !aperte.contains(v.percorso))
          v,
    ];
  }

  /// Oltre queste sessioni «Apri tutti gli hosts» chiede conferma.
  static const _tantiHost = 10;

  /// Apre una alla volta le sessioni di una cartella: la successiva parte quando questa è collegata, ha
  /// rinunciato o è stata chiusa. La prima va in primo piano, le altre non spostano né vista né tastiera.
  Future<void> _apriTutti(VoceAlbero cartella) async {
    final voci = _daAprire(cartella);
    if (voci.isEmpty || _apertura != null) return;
    if (voci.length > _tantiHost) {
      final si = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Aprire ${voci.length} host?'),
          content: Text('Si aprono uno alla volta tutti gli host attivi di «${cartella.percorso}» non ancora aperti.'),
          actions: [
            TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(
              key: const Key('conferma-apri-tutti'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apri'),
            ),
          ],
        ),
      );
      if (si != true || !mounted || _apertura != null) return;
    }
    var (aperti, collegati) = (0, 0);
    setState(() => _apertura = cartella.nome);
    for (final (i, v) in voci.indexed) {
      if (_apertura == null || widget.blocco.bloccata) break;
      // Intanto può essere stata aperta, disattivata, spostata o tolta.
      final ora = _voci.where((x) => x.id == v.id).firstOrNull;
      if (ora == null || disattivata(ora) || _tutte.any((s) => s.percorso == ora.percorso)) continue;
      setState(() => _apertura = '${cartella.nome}: apro ${ora.nome}, ${i + 1} di ${voci.length}');
      final chiave = _apri(ora, inSecondoPiano: aperti > 0);
      final s = _tutte.where((s) => s.chiave == chiave).firstOrNull;
      if (s == null) continue;
      aperti++;
      await _fineAvvio(s);
      if (!mounted) return;
      if (s.connessa.value) collegati++;
    }
    final fermata = _apertura == null;
    setState(() => _apertura = null);
    if (aperti == 0) return;
    _mostraErrore('${cartella.nome}: ${fermata ? 'apertura fermata, ' : ''}host aperti $aperti, collegati $collegati.');
  }

  /// Aspetta che il primo collegamento di una scheda finisca, in un modo o nell'altro.
  Future<void> _fineAvvio(_Scheda s) async {
    final avvio = s.registratore!.inAvvio;
    final finita = Completer<void>();
    void guarda() {
      if (!finita.isCompleted && !avvio.value) finita.complete();
    }

    avvio.addListener(guarda);
    // Chiudendo la scheda, fermando o bloccando l'app nessun segnale arriva da lì.
    final giro = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final basta = !mounted || !_tutte.contains(s) || _apertura == null || widget.blocco.bloccata;
      if (basta && !finita.isCompleted) finita.complete();
    });
    await finita.future;
    giro.cancel();
    if (mounted && _tutte.contains(s)) avvio.removeListener(guarda);
  }

  /// Clic su una sessione dell'elenco: porta alla sua scheda e la fa lampeggiare; se ne ha più di una, ogni
  /// clic passa alla successiva, anche in un'altra area.
  void _vaiAlleSchedeDi(VoceAlbero v) {
    final sue = _tutte.where((s) => s.percorso == v.percorso).toList();
    if (sue.isEmpty) return;
    final attiva = _schedaAttiva;
    // Da un'altra sessione si parte da una scheda che si vede già o, almeno, della stessa area.
    final qui = sue.where((s) => _schede.contains(s));
    final s = attiva != null && sue.contains(attiva)
        ? sue[(sue.indexOf(attiva) + 1) % sue.length]
        : qui.where((s) => _vista.visibili.contains(s.chiave)).firstOrNull ?? qui.firstOrNull ?? sue.first;
    _vaiAArea(_aree.firstWhere((a) => a.schede.contains(s)));
    _vaiAScheda(_schede.indexOf(s));
    _lampo.avvia(s.chiave, lampeggia: !MediaQuery.disableAnimationsOf(context));
  }

  static PopupMenuEntry<Object> _voceStruttura(_Struttura s) =>
      PopupMenuItem(key: Key('menu:${s.name}'), height: altezzaVoceMenu(), value: s, child: Text(s.testo));

  /// Menu del tasto destro nello spazio vuoto sotto l'albero.
  Future<void> _menuSfondo(Offset dove) async {
    final scelta = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        PopupMenuItem(
          key: const Key('menu:nuovaCartella'),
          height: altezzaVoceMenu(),
          value: _nuovaCartella,
          child: Text(_Struttura.nuovaCartella.testo),
        ),
        PopupMenuItem(
          key: const Key('menu:cestino'),
          height: altezzaVoceMenu(),
          value: _apriCestino,
          child: const Text('Cestino...'),
        ),
      ],
    );
    if (mounted) scelta?.call();
  }

  List<VoceAlbero> get _cartelle => [
    for (final v in _voci)
      if (v.cartella) v,
  ];

  /// La cartella di una voce: lei stessa, o quella che contiene la sessione.
  VoceAlbero? _cartellaDi(VoceAlbero? v) {
    if (v == null || v.cartella) return v;
    final sopra = _antenati(v.percorso).lastOrNull;
    return _cartelle.where((c) => c.percorso == sopra).firstOrNull;
  }

  /// Cambia la struttura dell'albero, salva e rilegge. Restituisce il motivo se non riesce.
  String? _cambiaAlbero(void Function(Archivio a) cambia) {
    final a = _archivio;
    if (a == null) return null;
    try {
      cambia(a);
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      return testoErrore(e);
    }
    _rileggi();
    return null;
  }

  /// Come [_cambiaAlbero] per un'operazione che crea una voce: poi la seleziona.
  String? _creaVoce(String Function(Archivio a) crea) {
    String? id;
    final errore = _cambiaAlbero((a) => id = crea(a));
    final nuova = _voci.where((v) => v.id == id).firstOrNull;
    if (nuova != null) _vaiAVoce(nuova.percorso);
    return errore;
  }

  Future<void> _nuovaCartella([VoceAlbero? dentro]) => chiediNomeVoce(
    context,
    titolo: dentro == null ? 'Nuova cartella' : 'Nuova cartella in ${dentro.percorso}',
    conferma: 'Crea',
    esegui: (nome) {
      // Senza un import la prima cartella fa nascere l'archivio.
      if (_archivio == null) {
        final vuoto = Archivio.vuoto();
        try {
          vuoto.creaCartella(nome: nome);
          vuoto.salvaLocale(percorso: widget.percorsoArchivio);
        } catch (e) {
          return testoErrore(e);
        }
        setState(() => _mostra(vuoto));
        return null;
      }
      return _creaVoce((a) => a.creaCartella(genitore: dentro?.id, nome: nome));
    },
  );

  Future<void> _nuovaSessione(Archivio a, VoceAlbero cartella) => chiediSessione(
    context,
    archivio: a,
    cartelle: _cartelle,
    cartella: cartella.id,
    esegui: (d) => _creaVoce(
      (a) => a.creaSessione(
        cartella: d.cartella,
        nome: d.nome,
        protocollo: d.protocollo,
        host: d.host,
        porta: d.porta,
        utente: d.utente,
      ),
    ),
  );

  Future<void> _spostaSessione(Archivio a, VoceAlbero v, {String? iniziale}) {
    final ora = _cartellaDi(v)?.id;
    return chiediSpostamento(
      context,
      archivio: a,
      voce: v,
      cartelle: [
        for (final c in _cartelle)
          if (c.id != ora) c,
      ],
      iniziale: iniziale,
      esegui: (cartella) => _spostaIn(v, cartella),
    );
  }

  String? _spostaIn(VoceAlbero v, String cartella) => _creaVoce((a) {
    a.spostaSessione(id: v.id, cartella: cartella);
    return v.id;
  });

  /// Sessione trascinata su una cartella. Se un valore ereditato cambia si conferma prima: potrebbe
  /// collegarsi con altre credenziali.
  Future<void> _rilasciaSessione(VoceAlbero v, VoceAlbero cartella) async {
    final a = _archivio;
    if (a == null || widget.blocco.bloccata) return;
    try {
      if (a.anteprimaSpostamento(id: v.id, cartella: cartella.id).isNotEmpty) {
        return await _spostaSessione(a, v, iniziale: cartella.id);
      }
    } catch (e) {
      return _mostraErrore('«${v.nome}» non spostata. ${testoErrore(e)}');
    }
    if (_spostaIn(v, cartella.id) case final errore?) return _mostraErrore(errore);
    final fatto = a.annullabile();
    _mostraAnnullabile('«${v.nome}» è in ${cartella.percorso}.', () {
      if (_archivio != a || a.annullabile() != fatto) {
        return _mostraErrore('Nel frattempo hai fatto altre modifiche: usa «Sposta in...».');
      }
      _annullaModifica(a);
    });
  }

  Future<void> _elimina(VoceAlbero v) async {
    final aperte = _tutte.where((s) => s.percorso == v.percorso || s.percorso.startsWith('${v.percorso}/')).length;
    if (!await confermaEliminazione(context, v, _voci, aperte: aperte) || !mounted) return;
    _mostraErrore(
      _cambiaAlbero((a) => a.elimina(id: v.id)) ?? '«${v.nome}» è nel Cestino. Si ripristina da File › Cestino.',
    );
  }

  /// Non chiede conferma: si torna indietro con «Annulla» o da Schede › Archivio.
  void _archivia(VoceAlbero v) {
    if (_cambiaAlbero((a) => a.archivia(id: v.id)) case final errore?) return _mostraErrore(errore);
    _mostraAnnullabile('«${v.nome}» è in archivio. Si ripristina da Schede › Archivio.', () {
      if (_cambiaAlbero((a) => a.ripristinaArchiviata(id: v.id)) case final errore?) _mostraErrore(errore);
    });
  }

  Future<void> _apriArchivio() async {
    final a = _archivio;
    if (a == null) return;
    await mostraArchivio(context, archivio: a, percorsoArchivio: widget.percorsoArchivio, cambiato: _rileggi);
  }

  Future<void> _apriCestino() async {
    final a = _archivio;
    if (a == null) return;
    await mostraCestino(context, archivio: a, percorsoArchivio: widget.percorsoArchivio, cambiato: _rileggi);
  }

  Future<void> _cambiaStruttura(VoceAlbero v, _Struttura scelta) async {
    final a = _archivio;
    if (a == null) return;
    switch (scelta) {
      case _Struttura.nuovaSessione:
        if (_cartellaDi(v) case final c?) await _nuovaSessione(a, c);
      case _Struttura.nuovaCartella:
        await _nuovaCartella(_cartellaDi(v));
      case _Struttura.duplica:
        if (_creaVoce((a) => a.duplicaSessione(id: v.id)) case final errore?) _mostraErrore(errore);
      case _Struttura.rinomina:
        await chiediNomeVoce(
          context,
          titolo: 'Rinomina «${v.nome}»',
          conferma: 'Rinomina',
          iniziale: v.nome,
          esegui: (nome) => _modificaDato(v, 'nome', nome),
        );
      case _Struttura.sposta:
        await _spostaSessione(a, v);
      case _Struttura.attiva || _Struttura.disattiva:
        _cambiaStato(v, scelta == _Struttura.attiva);
      case _Struttura.archivia:
        _archivia(v);
      case _Struttura.elimina:
        await _elimina(v);
    }
  }

  List<PopupMenuEntry<Object>> _vociAspetto(VoceAlbero v) {
    final colore = v.proprieta.firstWhere((p) => p.nome == 'colore');
    final area = v.proprieta.firstWhere((p) => p.nome == 'area');
    return [
      voceColore(
        key: const Key('menu:colore'),
        eredita: 'Eredita dalla cartella sopra',
        height: altezzaVoceMenu(),
        attuale: colore.locale ? colore.valore ?? '' : null,
        effettivo: colore.valore,
        valore: (scelta) => ('colore', _Scelta(scelta.valore)),
      ),
      PopupMenuItem(
        key: const Key('menu:gruppo'),
        height: altezzaVoceMenu(),
        value: 'gruppo',
        child: const Text('Gruppo...'),
      ),
      voceAreaAlbero(
        key: const Key('menu:area'),
        height: altezzaVoceMenu(),
        aree: [for (final a in _aree) a.nome],
        attuale: area.locale ? area.valore ?? '' : null,
        effettivo: area.valore,
        valore: (scelta) => ('area', _Scelta(scelta.valore)),
        nuova: _areaNuova,
      ),
    ];
  }

  static const _areaNuova = Object();

  Future<void> _collegaAreaNuova(VoceAlbero v) async {
    final scelta = await chiediArea(context, titolo: 'Nuova area per ${v.nome}');
    if (scelta?.valore case final nome? when mounted) await _modifica(v, 'area', gia: _Scelta(nome));
  }

  /// Una coppia e' una proprieta' con il valore gia' scelto, una stringa il nome di quella da chiedere.
  Future<void> _cambiaDaMenu(VoceAlbero v, Object scelta) => switch (scelta) {
    final _Struttura s => _cambiaStruttura(v, s),
    (final String proprieta, final _Scelta valore) => _modifica(v, proprieta, gia: valore),
    _areaNuova => _collegaAreaNuova(v),
    _ => _modifica(v, scelta as String),
  };

  /// Menu del tasto destro su una sessione.
  Future<void> _menuSessione(VoceAlbero v, Offset dove) async {
    final schermo = Offset.zero & MediaQuery.of(context).size;
    final spenta = disattivata(v);
    final scelta = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, schermo),
      items: [
        PopupMenuItem(
          key: const Key('menu:connetti'),
          height: altezzaVoceMenu(),
          value: _Apertura.normale,
          enabled: !spenta,
          child: const Text('Connetti'),
        ),
        PopupMenuItem(
          key: const Key('menu:altre'),
          height: altezzaVoceMenu(),
          value: _Apertura.altre,
          enabled: !spenta,
          child: const Text('Connetti con altre credenziali...'),
        ),
        if (v.protocollo == 'SSH')
          PopupMenuItem(
            key: const Key('menu:sftp'),
            height: altezzaVoceMenu(),
            value: _Apertura.file,
            enabled: !spenta,
            child: const Text('Apri SFTP'),
          ),
        if (_haPassi(v))
          PopupMenuItem(
            key: const Key('menu:senza-passi'),
            height: altezzaVoceMenu(),
            value: _Apertura.senzaPassi,
            enabled: !spenta,
            child: const Text('Connetti senza eseguire i passi'),
          ),
        const PopupMenuDivider(),
        for (final s in _Struttura.values)
          if (!const {_Struttura.nuovaCartella, _Struttura.attiva, _Struttura.disattiva}.contains(s)) _voceStruttura(s),
        const PopupMenuDivider(),
        _voceStato(v),
        const PopupMenuDivider(),
        ..._vociAspetto(v),
      ],
    );
    if (scelta == null || !mounted) return;
    if (scelta is! _Apertura) return _cambiaDaMenu(v, scelta);
    _apri(
      v,
      altre: scelta == _Apertura.altre,
      senzaPassi: scelta == _Apertura.senzaPassi,
      file: scelta == _Apertura.file,
    );
  }

  bool _haPassi(VoceAlbero v) {
    try {
      return _archivio?.passi(percorso: v.percorso).passi.isNotEmpty ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Avvia la registrazione di una scheda (testo per SSH, video per RDP), o la ferma se e' in corso.
  Future<void> _registra(_Scheda s) async {
    final c = s.registratore;
    if (c == null) return;
    final video = s.protocollo == 'RDP';
    final attuale = c.registrazione.value;
    if (attuale != null) {
      if (c.fermaRegistrazione?.call() ?? true) _mostraErrore('Registrazione salvata in $attuale');
      return;
    }
    try {
      final dove = await getSaveLocation(
        suggestedName: nomeRegistrazione(s.titolo, DateTime.now(), estensione: video ? 'mp4' : 'log'),
      );
      // Nel frattempo la scheda puo' essersi chiusa o scollegata.
      if (dove == null || !mounted || !_schede.contains(s) || !s.connessa.value || s.chiusa.value) return;
      await c.registra?.call(dove.path);
      if (!mounted) return;
      _mostraErrore(
        video
            ? 'Registrazione avviata. Il video mostra tutto ciò che passa sul desktop remoto: ${dove.path}'
            : 'Registrazione avviata. Il file è in chiaro e può contenere dati sensibili: ${dove.path}',
      );
    } catch (e) {
      if (mounted) _mostraErrore('Registrazione non avviata: $e');
    }
    _tastieraAllaScheda();
  }

  VoceMenu _voceRegistra(_Scheda? s) {
    final inCorso = s?.registratore?.registrazione.value != null;
    // Una registrazione già avviata continua, ma a scheda bloccata non si avvia né si ferma.
    final possibile = s?.registratore?.registra != null && s!.connessa.value && !s.bloccata;
    final avvia = s?.protocollo != 'RDP'
        ? 'Registra output...'
        : (videoDisponibile() ? 'Registra video...' : 'Registra video (solo Windows)');
    return VoceMenu(
      inCorso ? 'Ferma registrazione' : avvia,
      id: 'registra',
      azione: possibile ? () => _registra(s) : null,
    );
  }

  VoceMenu _voceRiesegui(_Scheda? s) => VoceMenu(
    'Riesegui i passi dopo il login',
    id: 'riesegui-passi',
    azione: s?.comandi != null && s!.connessa.value && !s.bloccata && !s.comandi!.passi.value
        ? () {
            _vaiAScheda(_schede.indexOf(s));
            s.comandi!.rieseguiPassi?.call();
          }
        : null,
  );

  /// Connessione non riuscita, annullata o caduta.
  bool _riconnettibile(_Scheda? s) =>
      s?.registratore?.riconnetti != null &&
      !s!.connessa.value &&
      !s.bloccata &&
      !s.registratore!.inAvvio.value &&
      !disattivata(_voceDi(s));

  /// Nella stessa scheda: posizione, nome, colore e gruppo restano.
  VoceMenu _voceRiconnetti(_Scheda? s) => VoceMenu(
    'Riconnetti',
    id: 'riconnetti',
    azione: !_riconnettibile(s)
        ? null
        : () {
            _vaiAScheda(_schede.indexOf(s!));
            s.registratore?.riconnetti?.call();
          },
  );

  /// I file del server di una scheda SSH, sulla sua connessione se e' collegata.
  VoceMenu _voceSftp(_Scheda? s) => VoceMenu(
    'Apri SFTP',
    id: 'sftp',
    azione: s?.comandi == null || s!.bloccata || disattivata(_voceDi(s))
        ? null
        : () {
            final voce = _voceDi(s);
            if (voce == null) return _mostraErrore('Sessione non più presente nell\'albero: non si può aprire SFTP.');
            final file = _apri(voce, area: _area, file: true, copiaDi: s.comandi);
            _schede.where((x) => x.chiave == file).firstOrNull?.areaPropria = s.areaPropria;
          },
  );

  VoceMenu _voceBlocca(_Scheda? s) => VoceMenu(
    'Blocca sessione...',
    id: 'blocca-sessione',
    scorciatoia: scBlocca,
    azione: s != null && s.haContenuto && !s.bloccata ? () => _bloccaScheda(s) : null,
  );

  Future<void> _bloccaScheda(_Scheda s) => _bloccaSchede('«${s.titolo}»', () => [s]);

  /// Chiede una password temporanea e copre le schede, quelle già bloccate escluse.
  Future<void> _bloccaSchede(String cosa, List<_Scheda> Function() quali) async {
    final blocco = await chiediBlocco(
      context,
      chiavi: () => [
        for (final s in quali())
          if (!s.bloccata && _tutte.contains(s)) s.chiave,
      ],
      cosa: cosa,
      archivio: widget.percorsoArchivio,
    );
    if (!mounted) return;
    for (final chiave in blocco?.chiavi ?? const <String>[]) {
      final s = _tutte.where((s) => s.chiave == chiave).firstOrNull;
      if (s == null) {
        dimenticaBlocco(chiave: chiave);
      } else if (!s.bloccata) {
        _copri(s, conTemporanea: blocco!.conTemporanea);
      }
    }
    _tastieraAllaScheda();
  }

  /// Sblocca insieme le schede, di un gruppo o di un'area, che hanno la password scritta.
  Future<void> _sbloccaInsieme(String cosa, List<_Scheda> schede) async {
    final bloccate = schede.where((s) => s.bloccata).toList();
    final aperte = await chiediSbloccoInsieme(
      context,
      chiavi: [for (final s in bloccate) s.chiave],
      cosa: cosa,
      archivio: widget.percorsoArchivio,
    );
    if (!mounted) return;
    _sbloccateSchede(bloccate.where((s) => aperte.contains(s.chiave)));
    final restano = bloccate.where((s) => s.bloccata && _tutte.contains(s)).map((s) => s.titolo);
    if (aperte.isEmpty || restano.isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Restano bloccate con la loro password: ${restano.join(', ')}.')));
  }

  void _copri(_Scheda s, {required bool conTemporanea}) {
    setState(() {
      s.bloccata = true;
      s.conTemporanea = conTemporanea;
    });
    _aggiornaChiuse();
  }

  void _sbloccateSchede(Iterable<_Scheda> schede) {
    setState(() {
      for (final s in schede) {
        s.bloccata = false;
        _inattivita.tocca(s.chiave, _orologio.adesso());
      }
    });
    _aggiornaChiuse();
    _tastieraAllaScheda();
  }

  /// Blocca tutta l'app: con il vault subito, altrimenti chiede una password temporanea.
  Future<void> _bloccaApp() async {
    final f = widget.percorsoArchivio;
    if (_vault.esiste) return _bloccaConPrincipale(() => widget.blocco.conPrincipale(f));
    final blocco = await chiediBlocco(context, chiavi: () => const [BloccoApp.chiave], cosa: 'l\'app', archivio: f);
    if (blocco != null && mounted) widget.blocco.conTemporanea(f);
  }

  void _bloccaConPrincipale(VoidCallback blocca) {
    try {
      blocca();
    } catch (e) {
      _mostraErrore('Blocco non riuscito: ${testoErrore(e)}');
    }
  }

  /// A scheda o app bloccata nessun input dell'utente arriva al server: lo scarta Rust.
  void _aggiornaChiuse() {
    // Anche quelle delle altre aree, che restano collegate.
    for (final s in _tutte) {
      s.chiusa.value = s.bloccata || widget.blocco.bloccata;
      // Chi blocca se ne va: al ritorno i 10 minuti non valgono più.
      if (s.chiusa.value) s.fineSenzaConferma();
    }
    widget.blocco.bloccata ? _fermaDiretta('app bloccata') : _controllaDiretta();
  }

  void _cambiatoBloccoApp() {
    _aggiornaChiuse();
    if (widget.blocco.bloccata) return;
    // Il tempo passato a app bloccata non conta: non si chiede subito un'altra password.
    _inattivita.toccaTutte(_orologio.adesso());
    _tastieraAllaScheda();
  }

  /// Mouse o tastiera nell'app, e se indicata in una scheda. Prima si guarda se il tempo era già
  /// scaduto, ad esempio al risveglio del PC. Vero se l'app o la scheda si sono appena bloccate.
  bool _attivita([_Scheda? s]) {
    if (widget.blocco.bloccata) return false;
    final gia = s?.bloccata ?? false;
    final ora = _orologio.adesso();
    _bloccaScadute(ora);
    if (widget.blocco.bloccata || (!gia && (s?.bloccata ?? false))) return true;
    _inattivita.tocca(s?.chiave ?? BloccoApp.chiave, ora);
    return false;
  }

  /// Blocca app e schede senza attività da troppo tempo.
  void _bloccaScadute(Duration ora) {
    if (widget.blocco.bloccata) return;
    _chiudiVaultScaduto(ora);
    final f = widget.percorsoArchivio;
    if (_bloccoDopo > 0 && _inattivita.scaduta(BloccoApp.chiave, Duration(minutes: _bloccoDopo), ora)) {
      if (_bloccoAutomaticoPossibile()) return _bloccaConPrincipale(() => widget.blocco.conPrincipale(f));
    }
    // Le schede che ereditano i minuti dalla stessa cartella, o da Opzioni, hanno il cronometro in
    // comune: finché si lavora in una restano aperte tutte, poi si bloccano insieme.
    final insieme = <Object, ({int minuti, List<_Scheda> schede})>{};
    for (final s in _tutte.where((s) => !s.bloccata)) {
      final tempo = _tempoDi(s);
      if (tempo.minuti == 0) continue;
      final cronometro = switch (tempo.fonte) {
        FonteBlocco.scheda || FonteBlocco.sessione => s,
        FonteBlocco.cartella || FonteBlocco.opzioni => (tempo.fonte, tempo.cartella),
      };
      (insieme[cronometro] ??= (minuti: tempo.minuti, schede: [])).schede.add(s);
    }
    final scadute = [
      for (final g in insieme.values)
        if (_inattivita.scaduteInsieme(g.schede.map((s) => s.chiave), Duration(minutes: g.minuti), ora)) ...g.schede,
    ];
    for (final s in scadute.where((s) => s.haContenuto)) {
      if (!_bloccoAutomaticoPossibile()) return;
      _bloccaConPrincipale(() {
        bloccaConPrincipale(archivio: f, chiavi: [s.chiave]);
        _copri(s, conTemporanea: false);
      });
    }
  }

  /// Chiude il vault dopo il tempo scelto dall'ultimo uso, anche se l'utente sta lavorando.
  void _chiudiVaultScaduto(Duration ora) {
    const chiave = 'vault';
    final usi = usiVault();
    // I passi dopo il login leggono le risposte dal vault solo al loro turno.
    if (usi != _usiVault || _tutte.any((s) => s.comandi?.passi.value ?? false)) {
      _usiVault = usi;
      _inattivita.tocca(chiave, ora);
    }
    if (_vaultDopo == 0 || !_inattivita.scaduta(chiave, Duration(minutes: _vaultDopo), ora)) return;
    if (_vault.aperto) chiudiVault();
  }

  /// Nessuno è lì a scegliere una password temporanea: il blocco automatico richiede il vault.
  bool _bloccoAutomaticoPossibile() {
    if (_vault.esiste) return true;
    if (!_avvisatoSenzaVault) {
      _avvisatoSenzaVault = true;
      _mostraErrore('Blocco per inattività non attivo: serve una password principale (Strumenti › Vault › Crea).');
    }
    return false;
  }

  /// Pagina di una sessione, coperta se bloccata. L'intestazione del riquadro resta.
  Widget _corpoScheda(_Scheda s) => Copertura(
    bloccata: s.bloccata,
    onAttivita: () => _attivita(s),
    copertura: Builder(
      builder: (context) => Scaffold(
        appBar: testataPagina(context, titolo: Text('${s.titolo} · Bloccata')),
        body: ModuloSblocco(
          chiave: s.chiave,
          titolo: 'Sessione bloccata',
          nota: s.connessa.value ? 'Resta collegata e i comandi in corso continuano.' : 'La connessione è chiusa.',
          conTemporanea: s.conTemporanea,
          archivio: widget.percorsoArchivio,
          onSbloccato: () => _sbloccateSchede([s]),
        ),
      ),
    ),
    child: s.corpo,
  );

  /// Menu del tasto destro su una scheda.
  Future<void> _menuScheda(_Scheda s, Offset dove) => _mostraVoci(s, dove, [
    if (_riconnettibile(s)) _voceRiconnetti(s),
    if (s.protocollo != 'SFTP') _voceRegistra(s),
    if (s.protocollo == 'SSH') ...[_voceSftp(s), _voceRiesegui(s)],
    _voceBlocca(s),
    _voceTempo(s),
    if (s.comandi != null) ...[
      _voceAgente(s),
      _voceInvioAi(s),
      if (_senzaConferma(s) != null)
        VoceMenu(
          'Torna a confermare i comandi dell\'agente AI',
          id: 'ai-conferma',
          azione: () => setState(() => s.senzaConferma = null),
        ),
      if (_completoAi(s))
        VoceMenu(
          'Togli il controllo completo all\'agente AI',
          id: 'ai-completo',
          azione: () => setState(() => s.completoAi = false),
        ),
    ],
    VoceMenu(
      'Invia a...',
      id: 'invia',
      azione: () => _apriComponi(s: s, ambito: Ambito.una),
    ),
    VoceMenu('Affianca a destra', azione: s == _schedaAttiva ? null : () => _affianca(s, Lato.destra)),
    VoceMenu('Affianca sotto', azione: s == _schedaAttiva ? null : () => _affianca(s, Lato.sotto)),
    VoceMenu('Rinomina...', azione: () => _cambiaNome(s)),
    VoceMenu('Ordinamento', voce: _voceOrdinamento()),
    VoceMenu('Colore', voce: _voceColore(s)),
    VoceMenu('Gruppo', voce: _voceGruppo(s)),
    VoceMenu('Area di lavoro', voce: _voceArea(s)),
    ..._vociDuplica(s),
    VoceMenu('Chiudi', azione: () => _chiudiScheda(_schede.indexOf(s))),
    VoceMenu('Chiudi le altre', azione: _schede.length < 2 ? null : () => _chiudiSchede([..._schede]..remove(s))),
    VoceMenu('Chiudi tutte', azione: () => _chiudiSchede([..._schede])),
  ]);

  /// Un agente AI può leggere questa scheda adesso, blocco a parte (R17).
  bool _collegataAi(_Scheda s) =>
      _agenti.attivo && s.comandi != null && aiPuoLeggere(consensoDi(_voceDi(s)), scheda: s.ai, tutte: _agenti.tutte);

  VoceMenu _voceAgente(_Scheda s) {
    if (_collegataAi(s)) {
      return VoceMenu('Scollega agente AI', id: 'ai', azione: () => _scollegaAi(s));
    }
    final mai = consensoDi(_voceDi(s)) == ConsensoAi.mai;
    return VoceMenu(
      mai ? 'Agente AI: mai per questa sessione' : 'Collega agente AI (sola lettura)',
      id: 'ai',
      azione: mai ? null : () => _collegaAi(s),
    );
  }

  Future<void> _collegaAi(_Scheda s) async {
    // Da spento la scelta varrebbe più tardi, senza che si veda: prima si accende.
    if (!_agenti.attivo) await _apriAgenti();
    if (!mounted || !_agenti.attivo || !_tutte.contains(s)) return;
    setState(() => s.ai = true);
    if (_collegataAi(s)) {
      _mostraErrore('${s.titolo}: gli agenti AI abbinati leggono lo schermo e anche lo scrollback che c\'è già.');
    }
  }

  void _scollegaAi(_Scheda s) => setState(() {
    s.ai = false;
    s.invioAi = InvioMcp.no;
  });

  /// Cosa può scrivere un agente in questa scheda adesso. La scheda non va oltre ciò che dice l'albero:
  /// dove c'è «sola lettura» o «mai» non si scrive.
  InvioMcp _invioAi(_Scheda s) => _collegataAi(s) && consensoDi(_voceDi(s)).siScrive ? s.invioAi : InvioMcp.no;

  /// Se in questa scheda le conferme sono sospese adesso.
  SenzaConferma? _senzaConferma(_Scheda s) {
    final t = s.senzaConferma;
    return t != null && _invioAi(s) != InvioMcp.no && t.vale(_orologio.adesso()) ? t : null;
  }

  /// Se in questa scheda un agente non chiede mai.
  bool _completoAi(_Scheda s) => s.completoAi && _invioAi(s) != InvioMcp.no;

  void _finisciSenzaConferma(Duration ora) {
    final finite = _tutte.where((s) => !(s.senzaConferma?.vale(ora) ?? true)).toList();
    if (finite.isEmpty || !mounted) return;
    setState(() {
      for (final s in finite) {
        s.senzaConferma = null;
      }
    });
  }

  VoceMenu _voceInvioAi(_Scheda s) {
    if (_invioAi(s) != InvioMcp.no) {
      return VoceMenu(
        'Non lasciare più scrivere l\'agente AI',
        id: 'ai-invio',
        azione: () => setState(() => s.invioAi = InvioMcp.no),
      );
    }
    final si = consensoDi(_voceDi(s)).siScrive;
    return VoceMenu(
      si ? 'Lascia scrivere l\'agente AI...' : 'Agente AI: qui non può scrivere',
      id: 'ai-invio',
      azione: si ? () => _permettiInvioAi(s.titolo, [s]) : null,
    );
  }

  /// Perché un agente non può scrivere in una scheda, se è così.
  String? _nienteInvioAi(_Scheda s) {
    if (s.comandi == null) return s.protocollo;
    final consenso = consensoDi(_voceDi(s));
    if (!consenso.siScrive) return consenso == ConsensoAi.mai ? 'accesso AI «mai»' : 'sola lettura';
    return s.bloccata ? 'bloccata' : null;
  }

  /// Il controllo completo finisce con la connessione: senza non comincia nemmeno.
  String? _nienteCompletoAi(_Scheda s) => _nienteInvioAi(s) ?? (s.connessa.value ? null : 'non collegata');

  /// Le voci del menu di un gruppo o di un'area. Valgono per le schede aperte in quel momento.
  List<VoceMenu> _vociInvioAi(String dove, List<_Scheda> schede) => [
    VoceMenu(
      'Lascia scrivere l\'agente AI...',
      id: 'ai-invio-insieme',
      azione: schede.every((s) => _nienteInvioAi(s) != null)
          ? null
          : () => _permettiInvioAi(dove, [...schede], insieme: true),
    ),
    if (schede.any((s) => _invioAi(s) != InvioMcp.no))
      VoceMenu(
        'Non lasciare più scrivere l\'agente AI',
        id: 'ai-basta-insieme',
        azione: () => setState(() {
          for (final s in schede) {
            s.invioAi = InvioMcp.no;
          }
        }),
      ),
  ];

  Future<void> _permettiInvioAi(String dove, List<_Scheda> schede, {bool insieme = false}) async {
    if (!_agenti.attivo) await _apriAgenti();
    if (!mounted || !_agenti.attivo) return;
    List<String> escluse(String? Function(_Scheda) perche) => [
      for (final s in schede)
        if (perche(s) case final p?) '${s.titolo} ($p)',
    ];
    final scelta = await scegliInvio(
      context,
      dove,
      insieme: insieme,
      completabili: [
        for (final s in schede)
          if (_nienteCompletoAi(s) == null) s.titolo,
      ],
      escluse: insieme ? escluse(_nienteInvioAi) : const [],
      escluseCompleto: insieme ? escluse(_nienteCompletoAi) : const [],
    );
    if (scelta == null || !mounted || !_agenti.attivo) return;
    // Mentre si decideva una scheda può essersi chiusa, bloccata o scollegata.
    final perche = switch (scelta) {
      SceltaInvio.completo => _nienteCompletoAi,
      _ when insieme => _nienteInvioAi,
      _ => (_) => null,
    };
    setState(() {
      for (final s in schede) {
        if (!_tutte.contains(s) || perche(s) != null) continue;
        s
          ..ai = true
          ..invioAi = scelta == SceltaInvio.conferma ? InvioMcp.conferma : InvioMcp.rischio
          ..completoAi = scelta == SceltaInvio.completo;
      }
    });
  }

  Future<bool> _confermaAi(String chiave, ConfermaMcp cosa) async {
    final s = _tutte.where((s) => s.chiave == chiave).firstOrNull;
    if (!mounted || s == null || widget.blocco.bloccata || _invioAi(s) == InvioMcp.no) return false;
    final r = await confermaComando(context, cosa, finestra: s.titolo, sessione: s.percorso);
    // Mentre si decideva la scheda può essersi chiusa, scollegata o bloccata.
    if (r == RispostaComando.siPerUnPo && mounted && _tutte.contains(s) && !s.chiusa.value && s.connessa.value) {
      final fine = DateTime.now().add(durataSenzaConferma);
      String due(int n) => '$n'.padLeft(2, '0');
      setState(
        () => s.senzaConferma = SenzaConferma.finoA(
          _orologio.adesso() + durataSenzaConferma,
          '${due(fine.hour)}:${due(fine.minute)}',
        ),
      );
    }
    if (r == RispostaComando.siSempre && mounted && _tutte.contains(s) && _invioAi(s) != InvioMcp.no) {
      setState(() => s.senzaConferma = const SenzaConferma.sempre());
    }
    return r != RispostaComando.no;
  }

  Future<EsitoMcp> _scriviAi(String chiave, ScritturaMcp cosa) async {
    final s = _tutte.where((s) => s.chiave == chiave).firstOrNull;
    bool puo() => s != null && _tutte.contains(s) && !s.bloccata && !widget.blocco.bloccata && _collegataAi(s);
    final scrivi = s?.comandi?.scrivi;
    if (scrivi == null || !puo() || _invioAi(s!) == InvioMcp.no) {
      return const EsitoMcp(errore: 'La finestra non permette più di scrivere.');
    }
    return scrivi(cosa, s.titolo, puo);
  }

  Future<void> _apriAgenti() => mostraAgenti(
    context,
    _agenti,
    collegate: () => [for (final s in _tutte.where(_collegataAi)) s.titolo],
    onScollegaTutto: () {
      for (final s in _tutte) {
        s.ai = null;
        s.invioAi = InvioMcp.no;
      }
      _agenti.scollegaTutto();
    },
  );

  List<FinestraMcp> _finestreAi() => [
    for (final s in _tutte)
      if (s.comandi case final c?)
        FinestraMcp(
          chiave: s.chiave,
          nome: s.titolo,
          sessione: s.percorso,
          stato: c.stato?.call() ?? '',
          leggibile: _collegataAi(s),
          invio: _invioAi(s),
          senzaConferma: _senzaConferma(s) != null,
          completo: _completoAi(s),
          impedimento: c.scrivibile?.call().impedimento,
          rigaAMeta: c.scrivibile?.call().rigaAMeta ?? false,
          schermoIntero: c.scrivibile?.call().schermoIntero ?? false,
        ),
  ];

  Future<TestoMcp?> _leggiAi(String chiave, LetturaMcp cosa) async {
    final s = _tutte.where((s) => s.chiave == chiave).firstOrNull;
    bool puo() => s != null && _tutte.contains(s) && !s.bloccata && !widget.blocco.bloccata && _collegataAi(s);
    if (!puo()) return null;
    final t = await s!.comandi?.leggi?.call(cosa, s.titolo, puo);
    // Dopo un'attesa il consenso può essere finito.
    return puo() ? t : null;
  }

  Iterable<VoceAlbero> get _apribiliAi => _voci.where(
    (v) => !v.cartella && v.protocollo == 'SSH' && consensoDi(v) == ConsensoAi.aperture && !disattivata(v),
  );

  /// Un agente AI apre una sessione. Si risponde quando è collegata, quando l'accesso si ferma o a tempo
  /// scaduto: lo stato della scheda dice com'è andata.
  Future<AperturaMcp> _apriPerAi(String percorso, Duration attesa) async {
    final v = _apribiliAi.where((v) => v.percorso == percorso).firstOrNull;
    if (!mounted || widget.blocco.bloccata || !_agenti.attivo || v == null) {
      return const AperturaMcp(errore: 'Questa sessione non si può più aprire.');
    }
    final completo = _agenti.aperteCompleto;
    final chiave = _apri(v, daAgente: true);
    final s = _tutte.where((s) => s.chiave == chiave).firstOrNull;
    if (s == null) {
      return const AperturaMcp(errore: 'La sessione non si apre: l\'app ha mostrato il motivo all\'utente.');
    }
    _mostraErrore('Un agente AI ha aperto ${s.titolo}');
    // Tutto il tentativo può durare meno di un fotogramma: si segue il segnale, non si guarda ogni tanto.
    final finita = Completer<void>();
    void guarda() {
      if (!finita.isCompleted && !s.registratore!.inAvvio.value) finita.complete();
    }

    s.registratore!.inAvvio.addListener(guarda);
    await finita.future.timeout(attesa, onTimeout: () {});
    s.registratore!.inAvvio.removeListener(guarda);
    if (!mounted || !_tutte.contains(s)) return const AperturaMcp(errore: 'La scheda si è chiusa.');
    // Solo ora: il controllo completo non esiste senza connessione, e intanto l'utente può aver cambiato idea.
    if (completo && _agenti.aperteCompleto && s.invioAi == InvioMcp.rischio && _nienteCompletoAi(s) == null) {
      setState(() => s.completoAi = true);
    }
    return AperturaMcp(chiave: s.chiave);
  }

  /// Clic su una scheda: la porta in primo piano; il secondo clic ravvicinato e' un doppio clic.
  void _clicScheda(_Scheda s, Offset dove) {
    final (ora, prima) = (_premuto, _ultimoClic);
    _vaiAScheda(_schede.indexOf(s));
    if (prima == null || prima.$1 != s || ora - prima.$2 > kDoubleTapTimeout) {
      _ultimoClic = (s, ora);
      return;
    }
    _ultimoClic = null;
    void chiudi() => _chiudiScheda(_schede.indexOf(s));
    switch (_doppioClic) {
      case DoppioClic.duplica:
        _duplicaScheda(s);
      case DoppioClic.chiudi:
        chiudi();
      case DoppioClic.chiedi:
        _mostraVoci(s, dove, [..._vociDuplica(s), VoceMenu('Chiudi', azione: chiudi)]);
    }
  }

  /// Menu a comparsa su una scheda; la scelta vale solo se la scheda e' ancora aperta.
  Future<void> _mostraVoci(_Scheda s, Offset dove, List<VoceMenu> voci) async {
    final scelta = await showMenu<VoceMenu>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        for (final v in voci)
          v.voce ??
              PopupMenuItem(
                key: Key('scheda-menu:${v.id ?? v.testo}'),
                height: altezzaVoceMenu(),
                value: v,
                enabled: v.azione != null,
                child: Text(v.testo),
              ),
      ],
    );
    if (scelta != null && mounted && _schede.contains(s)) scelta.azione?.call();
  }

  /// Chiude l'app dopo aver chiuso i file delle registrazioni in corso.
  Future<void> _esci() async {
    // Dall'icona vicino all'orologio la finestra è nascosta: torna solo se c'è una domanda.
    if (!await inviaPrimaDiUscire(context, _sincronia, primaDiChiedere: riportaFinestra)) return;
    _fermaRegistrazioni();
    esciApp();
  }

  /// La x della finestra quando non deve chiudere l'app. Falso se invece si esce.
  Future<bool> _togliFinestra() async {
    final avvisa = _allaX == AllaX.orologio && !_avvisatoNascosta;
    if (!await togliFinestra(_allaX, avvisa: avvisa)) return false;
    if (avvisa) {
      _avvisatoNascosta = true;
      _salvaUi();
    }
    return true;
  }

  void _fermaRegistrazioni() {
    for (final s in _tutte) {
      s.registratore?.fermaRegistrazione?.call();
    }
  }

  void _chiudiScheda(int i) {
    final chiusa = _schede[i];
    // Bloccata e collegata: un clic distratto fermerebbe un lavoro che chi è lì non può vedere.
    // E una copia di file a meta' andrebbe persa.
    if (chiusa.connessa.value && (chiusa.bloccata || chiusa.inCopia.value)) {
      _chiudiSchede([chiusa]);
      return;
    }
    final inPrimoPiano = chiusa == _schedaAttiva;
    if (inPrimoPiano && _intero == SchermoIntero.sessione) _schermoIntero(null);
    // Subito, non quando la pagina si smonta: con l'ultima scheda puo' chiudersi anche l'app.
    chiusa.registratore?.fermaRegistrazione?.call();
    setState(() {
      _schede.removeAt(i);
      _vista.chiusa(chiusa.chiave);
      _riempiVista(i);
    });
    _dimentica(chiusa);
    _controllaDiretta();
    WidgetsBinding.instance.addPostFrameCallback((_) => chiusa.fuoco.dispose());
    if (_tutte.isEmpty) {
      if (_chiudiConUltima) esciApp();
    } else {
      inPrimoPiano && _schedaAttiva != null ? _vaiAScheda(_attiva) : _tastieraSeNonCompone();
    }
  }

  void _dimentica(_Scheda s) {
    dimenticaBlocco(chiave: s.chiave);
    _inattivita.togli(s.chiave);
    _diretta.togli(s.chiave);
  }

  /// Chiude più schede insieme; se qualcuna è collegata chiede prima conferma. `area` è il nome da mostrare
  /// quando sono quelle di un'area, che può non essere quella che si vede.
  Future<void> _chiudiSchede(List<_Scheda> daChiudere, {String? area}) async {
    final attive = daChiudere.where((s) => s.connessa.value).length;
    final copie = daChiudere.any((s) => s.inCopia.value);
    if (attive > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => FinestraRidimensionabile(
          chiave: 'chiudi-schede',
          larghezza: 420,
          altezza: 200,
          altezzaMin: 180,
          titolo: Text(
            'Chiudere ${daChiudere.length == 1 ? '1 scheda' : '${daChiudere.length} schede'}'
            '${area == null ? '' : ' dell\'area «$area»'}?',
          ),
          contenuto: Text(
            '${attive == 1 ? 'Una connessione è attiva e verrà chiusa.' : '$attive connessioni sono attive e verranno chiuse.'}'
            '${copie ? ' C\'è una copia di file in corso: si ferma dov\'è.' : ''}',
          ),
          azioni: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
            FilledButton(
              key: const Key('conferma-chiudi-schede'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Chiudi'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final chiuse = _togliSchede(daChiudere);
    if (_tutte.isEmpty && chiuse > 0 && _chiudiConUltima) esciApp();
  }

  /// Chiude senza chiedere le schede ancora aperte tra quelle indicate, di qualunque area. Restituisce quante.
  int _togliSchede(List<_Scheda> daChiudere) {
    // Durante una conferma una scheda può essersi chiusa da sola: si parte da quelle rimaste.
    final chiuse = daChiudere.where(_tutte.contains).toList();
    final inPrimoPiano = _schedaAttiva;
    if (chiuse.contains(inPrimoPiano) && _intero == SchermoIntero.sessione) _schermoIntero(null);
    setState(() {
      for (final s in chiuse) {
        _aree.firstWhere((a) => a.schede.contains(s)).togli(s);
        _dimentica(s);
      }
      _riempiVista(0);
    });
    _controllaDiretta();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final s in chiuse) {
        s.fuoco.dispose();
      }
    });
    if (_tutte.isNotEmpty) {
      // Se quella in primo piano è fra le chiuse, le proprietà passano alla nuova.
      chiuse.contains(inPrimoPiano) && _schedaAttiva != null ? _vaiAScheda(_attiva) : _tastieraAllaScheda();
    }
    return chiuse.length;
  }

  /// Porta in primo piano una scheda: il pannello proprietà mostra la sua sessione.
  void _vaiAScheda(int i) {
    if (_schede.isEmpty) return;
    setState(() {
      final s = _schede[i % _schede.length];
      _riapriGruppo(_gruppoDi(s));
      _vista.mostra(s.chiave, _areaVista);
      _selezionaSessioneDi(s);
      _chiaveVista.currentState?.portaInVista(s.chiave);
    });
    _tastieraAllaScheda();
  }

  /// Scheda successiva o precedente nella barra: quelle dei gruppi nascosti si saltano.
  void _passaAScheda(int passo) {
    final barra = _inBarra;
    if (barra.isEmpty) return;
    final i = barra.indexWhere((s) => s == _schedaAttiva);
    _vaiAScheda(_schede.indexOf(barra[i < 0 ? (passo < 0 ? barra.length - 1 : 0) : (i + passo) % barra.length]));
  }

  void _selezionaSessioneDi(_Scheda s) {
    for (final v in _voci) {
      if (v.percorso == s.percorso) _selezionata = v;
    }
  }

  /// Senza divisioni non resta un riquadro vuoto finche' ci sono schede: si mostra quella che ha
  /// preso il posto `i` nella barra.
  void _riempiVista(int i) {
    final barra = _inBarra;
    if (!_vista.divisa && _vista.attivo.scheda == null && barra.isNotEmpty) {
      final qui = _schede.skip(i).where(barra.contains).firstOrNull ?? barra.last;
      _vista.mostra(qui.chiave, _areaVista);
    }
  }

  /// Cambia la disposizione dei riquadri, poi proprieta' e tastiera seguono quello attivo.
  void _cambiaVista(void Function() cambia) {
    setState(() {
      cambia();
      _riempiVista(0);
      if (_schedaAttiva case final s?) _selezionaSessioneDi(s);
    });
    _tastieraAllaScheda();
    _salvaVista();
  }

  /// Ricorda la disposizione da riaprire. Con meno di due sessioni visibili resta l'ultima buona,
  /// cosi' chiudere le schede a fine lavoro non la perde.
  void _salvaVista() {
    if (_vista.visibili.length < 2) return;
    final percorsi = {for (final s in _schede) s.chiave: s.percorso};
    _area.ultimaVista = _vista.toJson((k) => percorsi[k]);
    _area.ultimiAspetti = [
      for (final r in _vista.riquadri)
        for (final s in _schede)
          if (s.chiave == r.scheda)
            {
              'nome': ?s.nome,
              'colore': ?s.colore,
              'gruppo': ?s.gruppo,
              if (s.fileDiSsh) 'sftp': true,
              if (s.areaPropria) 'areaPropria': true,
            },
    ];
    _salvaUi();
  }

  /// Divide il riquadro attivo; quello nuovo parte vuoto e propone le schede gia' aperte.
  void _dividi(Lato lato) {
    if (_schede.isEmpty || _intero == SchermoIntero.sessione) return;
    if (!_vista.divisibile(_vista.attivo, lato, _areaVista)) {
      _mostraErrore('Riquadro troppo piccolo per dividerlo ancora.');
      return;
    }
    _cambiaVista(() => _vista.dividi(_vista.attivo, lato));
  }

  /// Mette una scheda accanto al riquadro attivo.
  void _affianca(_Scheda s, Lato lato) {
    final attivo = _vista.attivo;
    if (attivo.scheda != null && !_vista.divisibile(attivo, lato, _areaVista)) {
      _mostraErrore('Riquadro troppo piccolo per dividerlo ancora.');
      return;
    }
    _cambiaVista(() => _vista.sposta(s.chiave, attivo, lato));
  }

  /// Quanto spazio prende nella griglia un terminale della misura minima scelta in Opzioni, con la sua intestazione.
  Size get _minimaRiquadro {
    final c = misuraCella(caratteri.value.terminale, MediaQuery.textScalerOf(context));
    return Size(
      (_riquadroMinimo.colonne * c.width + 2 * margineTerminale).ceilToDouble(),
      (_riquadroMinimo.righe * c.height + 2 * margineTerminale + altezzaTestata + altezzaComandi).ceilToDouble(),
    );
  }

  /// Tutte le schede affiancate, o solo quelle indicate.
  void _griglia([List<_Scheda>? scelte, String? gruppo]) {
    final schede = scelte ?? _inBarra;
    if (schede.isEmpty || _intero == SchermoIntero.sessione) return;
    _cambiaVista(() {
      _vista.griglia([for (final s in schede) s.chiave], _areaVista, gruppo: gruppo, minima: _minimaRiquadro);
    });
    if (_vista.attivo.scheda case final s?) _chiaveVista.currentState?.portaInVista(s);
  }

  void _riquadroAccanto(Lato verso) {
    if (_vista.accanto(verso, _areaVista) case final r?) {
      _cambiaVista(() => _vista.attivo = r);
      if (r.scheda case final s?) _chiaveVista.currentState?.portaInVista(s);
    }
  }

  void _ridimensiona(Lato verso) {
    if (_vista.ridimensiona(verso, _areaVista)) {
      setState(() {});
      _salvaVista();
    }
  }

  /// Riapre l'ultima disposizione: usa le schede gia' aperte e collega solo quelle che mancano.
  void _riapriVista() {
    final salvata = _ultimaVista;
    if (salvata == null) return;
    // Aprire una scheda aggiorna la disposizione ricordata: si parte da quella salvata.
    final aspetti = _area.ultimiAspetti;
    final mancanti = <String>[];
    try {
      final libere = [..._schede];
      final chiavi = <String, List<String>>{};
      final sessioni = Disposizione.sessioni(salvata);
      for (final (i, p) in sessioni.indexed) {
        // Terminale e file della stessa sessione hanno lo stesso percorso.
        final file = aspetti.length == sessioni.length && aspetti[i]['sftp'] == true;
        final aperta = libere.where((s) => s.percorso == p && s.fileDiSsh == file).firstOrNull;
        libere.remove(aperta);
        final voce = _voci.where((v) => v.percorso == p && !v.cartella).firstOrNull;
        final chiave = aperta?.chiave ?? (voce == null ? null : _apri(voce, area: _area, file: file));
        if (chiave == null) {
          mancanti.add(p);
        } else {
          (chiavi[p] ??= []).add(chiave);
          // Una scheda gia' aperta tiene l'aspetto che ha adesso.
          if (aperta == null && aspetti.length == sessioni.length) {
            final s = _schede.firstWhere((s) => s.chiave == chiave);
            final nome = aspetti[i]['nome'] as String?;
            s
              ..nome = nome
              ..colore = aspetti[i]['colore'] as String?
              ..gruppo = aspetti[i]['gruppo'] as String?
              ..areaPropria = s.areaPropria || aspetti[i]['areaPropria'] == true;
            if (nome != null) s.titolo = _titoloLibero(nome, s);
          }
        }
      }
      final nuova = Disposizione.daJson(salvata, (p) {
        final k = chiavi[p];
        return k == null || k.isEmpty ? null : k.removeAt(0);
      });
      if (nuova != null) {
        _cambiaVista(() {
          _area.vista = nuova;
          _affiancaGruppi();
        });
      }
    } catch (_) {
      _mostraErrore('La disposizione salvata non si legge.');
      return;
    }
    if (mancanti.isNotEmpty) _mostraErrore('Non riaperte: ${mancanti.join(', ')}');
  }

  /// Entra nello schermo intero, cambia modo o esce (`null`).
  void _schermoIntero(SchermoIntero? modo) {
    if (modo == _intero || (modo == SchermoIntero.sessione && _schedaAttiva == null)) return;
    final prima = _intero;
    setState(() {
      if (_pannelliPrima case final p?) {
        _mostraAlbero = p.albero;
        _mostraProprieta = p.proprieta;
      }
      _pannelliPrima = null;
      _chiudiSopra();
      if (modo == SchermoIntero.app) {
        _pannelliPrima = _pannelliFissi;
        _mostraAlbero = _mostraProprieta = false;
      }
      _intero = modo;
    });
    if ((prima == null) != (modo == null)) finestraASchermoIntero(modo != null);
    _tastieraAllaScheda();
  }

  void _commutaIntero(SchermoIntero modo) => _schermoIntero(_intero == modo ? null : modo);

  /// Dopo il layout, la tastiera va alla scheda in primo piano: senza, continuerebbe a scrivere
  /// in quella di prima.
  void _tastieraAllaScheda() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _tutte.isEmpty || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (_schedaAttiva case final s?) {
      s.fuoco.requestFocus();
      // Aperta da un agente AI: il terminale non ha ancora avuto la tastiera.
      if (s.fuoco.focusedChild == null) s.comandi?.tastiera?.call();
    } else {
      // Riquadro vuoto: i tasti non devono finire nella sessione di prima.
      _nessunaScheda.requestFocus();
    }
  });

  /// Dopo un evento che non viene dall'utente: chi sta componendo non deve trovarsi a scrivere in un
  /// terminale.
  void _tastieraSeNonCompone() {
    if (!_composizione.fuoco.hasFocus) _tastieraAllaScheda();
  }

  /// La scheda duplicata ha anche nome, colore, gruppo e tempo di blocco dati alla sola scheda di partenza.
  void _copiaAspetto(_Scheda da, String? copia) {
    final s = _schede.where((s) => s.chiave == copia).firstOrNull;
    s
      ?..minuti = da.minuti
      ..areaPropria = da.areaPropria;
    if (s == null || (da.nome, da.colore, da.gruppo) == (null, null, null)) return;
    setState(() {
      s
        ..nome = da.nome
        ..colore = da.colore
        ..gruppo = da.gruppo
        ..insieme = da.insieme;
      if (da.nome case final nome?) s.titolo = _titoloLibero(nome, s);
      // Aprendosi e' andata vicino al gruppo della sessione, che puo' non essere il suo.
      _schede
        ..remove(s)
        ..add(s);
      _affiancaGruppi();
    });
    _salvaVista();
  }

  /// Un'altra scheda della stessa sessione. In SSH apre una shell sulla connessione che c'e' gia',
  /// senza nuovo accesso; con `nuova`, o se non si puo', una connessione a parte.
  void _duplicaScheda([_Scheda? s, bool nuova = false]) {
    final da = s ?? _schedaAttiva;
    if (da == null || da.bloccata) return;
    final voce = _voceDi(da);
    if (voce == null) {
      _mostraErrore('Sessione non più presente nell\'albero: non si può duplicare.');
      return;
    }
    _copiaAspetto(da, _apri(voce, area: _area, file: da.fileDiSsh, copiaDi: nuova ? null : da.comandi));
  }

  bool _duplicabile(_Scheda s) => !s.bloccata && !disattivata(_voceDi(s));

  /// Le voci per duplicare una scheda; per SSH anche con una connessione indipendente.
  List<VoceMenu> _vociDuplica(_Scheda? s) => [
    VoceMenu('Duplica', azione: s == null || !_duplicabile(s) ? null : () => _duplicaScheda(s)),
    if (s?.comandi != null)
      VoceMenu(
        'Duplica con nuova connessione',
        id: 'duplica-nuova',
        azione: _duplicabile(s!) ? () => _duplicaScheda(s, true) : null,
      ),
  ];

  /// «Duplica» nella barra dei menu. Solo una scheda SSH può usare la connessione che c'è già: per
  /// le altre è una voce sola.
  VoceMenu _menuDuplica(_Scheda? s) {
    VoceMenu voce(String testo, String id) => VoceMenu(
      testo,
      id: id,
      scorciatoia: scDuplica,
      azione: s == null || !_duplicabile(s) ? null : () => _duplicaScheda(s),
    );
    if (s?.comandi == null) return voce('Duplica', 'duplica');
    return VoceMenu(
      'Duplica',
      id: 'duplica-scheda',
      figli: [
        voce('Stessa connessione', 'duplica'),
        VoceMenu(
          'Nuova connessione',
          id: 'duplica-nuova',
          azione: _duplicabile(s!) ? () => _duplicaScheda(s, true) : null,
        ),
      ],
    );
  }

  void _apriPagina(Widget pagina) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => pagina));

  Future<void> _opzioni() async {
    final vaultChiuso = !_vaultDaSolo;
    final scelta = await chiediOpzioni(context, (
      allaX: _allaX,
      latoX: _latoX,
      chiudiConUltima: _chiudiConUltima,
      doppioClic: _doppioClic,
      avvisaVersioni: _avvisaVersioni,
      copiaSelezione: _copiaSelezione,
      incollaDestro: _incollaDestro,
      tastiComandi: _tastiComandi,
      bloccoDopo: _bloccoDopo,
      sessioniDopo: _sessioniDopo,
      vaultDopo: _vaultDopo,
      vaultChiuso: vaultChiuso,
      caratteri: caratteri.value,
      riquadroMinimo: _riquadroMinimo,
    ), vault: _vault.esiste);
    if (scelta == null || !mounted) return;
    if (scelta.sessioniDopo != _sessioniDopo) {
      // Il tempo nuovo si conta da adesso: chi è fermo da un po' non si blocca di colpo.
      final ora = _orologio.adesso();
      for (final s in _tutte.where((s) => _tempoDi(s).fonte == FonteBlocco.opzioni)) {
        _inattivita.tocca(s.chiave, ora);
      }
    }
    setState(() {
      _allaX = scelta.allaX;
      _latoX = scelta.latoX;
      _chiudiConUltima = scelta.chiudiConUltima;
      _doppioClic = scelta.doppioClic;
      _avvisaVersioni = scelta.avvisaVersioni;
      _copiaSelezione = scelta.copiaSelezione;
      _incollaDestro = scelta.incollaDestro;
      _tastiComandi = scelta.tastiComandi;
      _bloccoDopo = scelta.bloccoDopo;
      _sessioniDopo = scelta.sessioniDopo;
      _vaultDopo = scelta.vaultDopo;
      caratteri.value = scelta.caratteri;
      _riquadroMinimo = scelta.riquadroMinimo;
    });
    _versioni?.automatico(_avvisaVersioni);
    _salvaUi();
    if (scelta.vaultChiuso != vaultChiuso) {
      await scegliAvvio(context, widget.percorsoArchivio, chiuso: scelta.vaultChiuso);
    }
  }

  /// Scorciatoie dell'app, prima che il tasto arrivi al terminale. In una scheda RDP attiva vanno
  /// tutte al desktop remoto, tranne le due dello schermo intero ed Esc finché c'è un pannello
  /// aperto sopra; con una finestra di dialogo aperta non fanno nulla.
  KeyEventResult _scorciatoia(KeyEvent e) {
    if (widget.blocco.bloccata) return KeyEventResult.ignored;
    if (_attivita() || (_schedaAttiva?.fuoco.hasFocus ?? false) && _attivita(_schedaAttiva)) {
      // Il tasto che scopre il tempo scaduto non arriva a nessuno.
      _tastiUsati.add(e.physicalKey);
      return KeyEventResult.handled;
    }
    if (_tastiUsati.contains(e.physicalKey) && e is! KeyDownEvent) {
      if (e is KeyUpEvent) _tastiUsati.remove(e.physicalKey);
      return KeyEventResult.handled;
    }
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return KeyEventResult.ignored;
    // Tenendo premuto si ripetono solo spostamenti e misure, non divisioni o chiusure.
    KeyEventResult prova(Map<SingleActivator, VoidCallback> azioni, {bool ripete = false}) {
      for (final MapEntry(key: tasti, value: azione) in azioni.entries) {
        if (!tasti.accepts(e, HardwareKeyboard.instance)) continue;
        if (!ripete) _tastiUsati.add(e.physicalKey);
        azione();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final intero = prova({
      scInteroApp: () => _commutaIntero(SchermoIntero.app),
      scInteroSessione: () => _commutaIntero(SchermoIntero.sessione),
    });
    if (intero == KeyEventResult.handled) return intero;
    if (_trascina.attivo) {
      final lasciato = prova({const SingleActivator(LogicalKeyboardKey.escape): _trascina.annulla});
      if (lasciato == KeyEventResult.handled) return lasciato;
    }
    final scrive = primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;
    // In un campo di testo Esc annulla la modifica.
    if (_pannelloSopra && !scrive) {
      final chiuso = prova({const SingleActivator(LogicalKeyboardKey.escape): _abbandonaPannelli});
      if (chiuso == KeyEventResult.handled) return chiuso;
    }
    final scheda = _schedaAttiva;
    if (scheda != null && scheda.protocollo == 'RDP' && scheda.fuoco.hasFocus) return KeyEventResult.ignored;
    // In un campo di testo Ctrl+Maiusc+frecce seleziona le parole.
    if (_vista.divisa && _intero != SchermoIntero.sessione && !scrive) {
      final spostato = prova({
        for (final MapEntry(key: lato, value: tasti) in scRiquadro.entries) tasti: () => _riquadroAccanto(lato),
        for (final MapEntry(key: lato, value: tasti) in scMisura.entries) tasti: () => _ridimensiona(lato),
      }, ripete: true);
      if (spostato == KeyEventResult.handled) return spostato;
    }
    final a = _archivio;
    if (_schede.isNotEmpty) {
      final passato = prova({scSuccessiva: () => _passaAScheda(1), scPrecedente: _precedente}, ripete: true);
      if (passato == KeyEventResult.handled) return passato;
    }
    // Senza un comando in quella posizione il tasto arriva al server. Una barra non fissata si chiude da
    // sola: i tasti valgono anche allora.
    final conBarra = _barraComandiInVista || !_fissoComandi && _intero != SchermoIntero.sessione;
    if (_tastiComandi && conBarra && scheda != null && !scheda.bloccata && !scrive) {
      final comandi = _comandiInVista ?? const <ComandoRapido>[];
      final mandato = prova({
        for (final (i, c) in comandi.take(tastiComandi.length).indexed)
          SingleActivator(tastiComandi[i], control: true, includeRepeats: false): () => _mandaComando(c),
      });
      if (mandato == KeyEventResult.handled) return mandato;
    }
    return prova({
      scAlbero: () => _pannelli(albero: !_mostraAlbero),
      if (a != null) scProfili: () => _profili(a),
      scBloccaApp: _bloccaApp,
      if (_sincronia.attiva) scSincronizza: () => sincronizzaAdesso(context, _sincronia),
      if (_schede.isNotEmpty) ...{
        scDividiDestra: () => _dividi(Lato.destra),
        scDividiSotto: () => _dividi(Lato.sotto),
        scGriglia: () => _griglia(),
      },
      if (_schede.isNotEmpty || _mostraComponi) scInvia: _commutaComponi,
      if (scheda != null) ...{
        scDuplica: _duplicaScheda,
        scChiudi: () => _chiudiScheda(_attiva),
        if (scheda.haContenuto && !scheda.bloccata) scBlocca: () => _bloccaScheda(scheda),
      },
    });
  }

  void _precedente() => _passaAScheda(-1);

  List<VoceMenu> _menu() {
    final a = _archivio;
    final scheda = _schedaAttiva;
    // A scheda bloccata niente copia, incolla o selezione.
    final t = scheda == null || scheda.bloccata ? null : scheda.comandi;
    // Le azioni sulla scheda restituiscono la tastiera al terminale.
    VoidCallback? sulTerminale(VoidCallback? f) => f == null
        ? null
        : () {
            f();
            _tastieraAllaScheda();
          };
    final cosa = a?.annullabile();
    final eliminate = a?.cestino().length ?? 0;
    final archiviate = a?.archiviate().length ?? 0;
    final recenti = [for (final p in _recenti) ..._voci.where((v) => v.percorso == p)];
    return [
      VoceMenu(
        'File',
        figli: [
          VoceMenu(
            _Struttura.nuovaSessione.testo,
            id: 'nuova-sessione',
            azione: a == null || _cartelle.isEmpty
                ? null
                : () => _nuovaSessione(a, _cartellaDi(_selezionata) ?? _cartelle.first),
          ),
          VoceMenu(_Struttura.nuovaCartella.testo, id: 'nuova-cartella', azione: _nuovaCartella),
          VoceMenu(
            'Importa',
            figli: [
              VoceMenu('Sessioni da Xshell...', id: 'importa-sessioni', azione: _importaSessioni),
              VoceMenu(
                'Profili da Xshell...',
                id: 'importa-profili',
                azione: a == null ? null : () => _importaProfili(a),
              ),
              VoceMenu(
                'Login Prompts da Xshell...',
                id: 'login-prompts',
                azione: a == null ? null : () => _importaPrompts(a),
              ),
              VoceMenu(
                'Quick Commands da Xshell...',
                id: 'importa-comandi',
                azione: a == null ? null : () => _importaComandi(a),
              ),
            ],
          ),
          VoceMenu(
            'Riapri recente',
            figli: [
              if (recenti.isEmpty) const VoceMenu('Nessuna sessione recente'),
              for (final v in recenti) VoceMenu(v.percorso, id: 'recente:${v.percorso}', azione: () => _apri(v)),
            ],
          ),
          VoceMenu(
            eliminate == 0 ? 'Cestino' : 'Cestino ($eliminate)...',
            id: 'cestino',
            azione: eliminate == 0 ? null : _apriCestino,
          ),
          VoceMenu('Esci', azione: _esci),
        ],
      ),
      VoceMenu(
        'Modifica',
        figli: [
          VoceMenu('Copia', scorciatoia: scCopia, azione: sulTerminale(t == null ? null : () => t.copia?.call())),
          VoceMenu('Incolla', scorciatoia: scIncolla, azione: sulTerminale(t == null ? null : () => t.incolla?.call())),
          VoceMenu(
            'Seleziona tutto',
            scorciatoia: scTutto,
            azione: sulTerminale(t == null ? null : () => t.selezionaTutto?.call()),
          ),
          VoceMenu(
            cosa == null ? 'Annulla l\'ultima modifica all\'albero' : 'Annulla: $cosa',
            id: 'annulla',
            azione: a == null || cosa == null ? null : () => _annullaModifica(a),
          ),
        ],
      ),
      VoceMenu(
        'Visualizza',
        figli: [
          VoceMenu(
            'Pannelli',
            figli: [
              VoceMenu(
                'Sessioni',
                spunta: _mostraAlbero,
                scorciatoia: scAlbero,
                azione: () => _pannelli(albero: !_mostraAlbero),
              ),
              VoceMenu('Dettagli', spunta: _riepilogoInVista, azione: a == null ? null : _commutaRiepilogo),
              VoceMenu(
                'Proprietà',
                spunta: _mostraProprieta,
                azione: () => _pannelli(proprieta: !_mostraProprieta),
              ),
              VoceMenu(
                'Recenti',
                spunta: _mostraRecenti,
                azione: () {
                  setState(() => _mostraRecenti = !_mostraRecenti);
                  _salvaUi();
                },
              ),
              VoceMenu(
                'Componi e invia',
                id: 'componi',
                spunta: _mostraComponi,
                azione: _mostraComponi ? _chiudiComponi : (_schede.isEmpty ? null : _apriComponi),
              ),
              VoceMenu('Quick Commands', id: 'barra-comandi', spunta: _comandiAperti, azione: _commutaBarraComandi),
            ],
          ),
          VoceMenu(
            'Disposizione',
            figli: [
              VoceMenu(
                'Dividi a destra',
                scorciatoia: scDividiDestra,
                azione: _schede.isEmpty ? null : () => _dividi(Lato.destra),
              ),
              VoceMenu(
                'Dividi sotto',
                scorciatoia: scDividiSotto,
                azione: _schede.isEmpty ? null : () => _dividi(Lato.sotto),
              ),
              VoceMenu('Griglia', scorciatoia: scGriglia, azione: _schede.length < 2 ? null : () => _griglia()),
              VoceMenu(
                'Riquadro singolo',
                azione: _vista.divisa || _vista.viva ? () => _cambiaVista(_vista.singolo) : null,
              ),
              VoceMenu('Riapri ultima disposizione', azione: _ultimaVista == null || a == null ? null : _riapriVista),
              VoceMenu(
                'Blocca schede',
                spunta: _schedeBloccate,
                azione: () {
                  setState(() => _schedeBloccate = !_schedeBloccate);
                  _salvaUi();
                },
              ),
            ],
          ),
          VoceMenu(
            'Area di lavoro',
            id: 'aree',
            figli: [
              if (_aree.length > 1)
                for (final a in _aree)
                  VoceMenu(a.nome, id: 'area:${a.nome}', spunta: a == _area, azione: () => _vaiAArea(a)),
              VoceMenu('Nuova...', id: 'nuova-area', azione: _nuovaArea),
              VoceMenu('Rinomina...', id: 'rinomina-area', azione: () => _rinominaArea(_area)),
              VoceMenu(
                'Elimina',
                id: 'elimina-area',
                azione: _aree.length < 2 ? null : () => _eliminaArea(_area),
                figli: _aree.length < 2 || _schede.isEmpty ? null : _vociElimina(_area),
              ),
            ],
          ),
          VoceMenu(
            'Schermo intero',
            id: 'intero',
            figli: [
              VoceMenu(
                'Tutta l\'app',
                id: 'intero-app',
                spunta: _intero == SchermoIntero.app,
                scorciatoia: scInteroApp,
                azione: () => _commutaIntero(SchermoIntero.app),
              ),
              VoceMenu(
                'Sessione attiva',
                id: 'intero-sessione',
                spunta: _intero == SchermoIntero.sessione,
                scorciatoia: scInteroSessione,
                azione: scheda == null ? null : () => _commutaIntero(SchermoIntero.sessione),
              ),
            ],
          ),
          VoceMenu(
            'Carattere',
            figli: [
              VoceMenu('Ingrandisci', azione: sulTerminale(t == null ? null : () => t.zoom?.call(1))),
              VoceMenu('Riduci', azione: sulTerminale(t == null ? null : () => t.zoom?.call(-1))),
              VoceMenu(
                'Dimensione normale',
                scorciatoia: scZoomNormale,
                azione: sulTerminale(t == null ? null : () => t.zoom?.call(0)),
              ),
            ],
          ),
        ],
      ),
      VoceMenu(
        'Strumenti',
        figli: [
          VoceMenu(
            'Profili di autenticazione...',
            scorciatoia: scProfili,
            azione: a == null ? null : () => _profili(a),
          ),
          VoceMenu('Quick Commands...', id: 'comandi', azione: a == null ? null : _modificaComandi),
          _menuVault(),
          menuSincronia(context, _sincronia),
          VoceMenu('Blocca app', scorciatoia: scBloccaApp, azione: _bloccaApp),
          VoceMenu('Agenti AI...', id: 'agenti-ai', azione: _apriAgenti),
          VoceMenu('Terminale SSH di prova', azione: () => _apriPagina(const PaginaTerminale())),
          VoceMenu('Desktop RDP di prova', azione: () => _apriPagina(const PaginaDesktopRdp())),
          VoceMenu('Opzioni...', azione: _opzioni),
        ],
      ),
      VoceMenu(
        'Schede',
        figli: [
          VoceMenu('Connessione', figli: [_voceRiconnetti(scheda), _voceSftp(scheda), _voceRiesegui(scheda)]),
          _voceRegistra(scheda),
          _voceBlocca(scheda),
          // Fermare la digitazione in diretta resta a un clic: non va in un sottomenu.
          VoceMenu(
            _diretta.attiva ? 'Ferma la digitazione in diretta' : 'Invia a...',
            id: 'invia',
            scorciatoia: scInvia,
            azione: _diretta.attiva ? _fermaDiretta : (_schede.isEmpty ? null : _apriComponi),
          ),
          VoceMenu('Gruppo', id: 'gruppo-scheda', figli: _vociGruppo(scheda)),
          _menuDuplica(scheda),
          VoceMenu(
            'Vai a',
            id: 'vai-a',
            figli: [
              VoceMenu(
                'Successiva',
                scorciatoia: scSuccessiva,
                azione: _schede.length < 2 ? null : () => _passaAScheda(1),
              ),
              VoceMenu('Precedente', scorciatoia: scPrecedente, azione: _schede.length < 2 ? null : _precedente),
            ],
          ),
          VoceMenu(
            'Chiudi',
            id: 'chiudi-schede',
            figli: [
              VoceMenu(
                'Questa scheda',
                id: 'chiudi-questa',
                scorciatoia: scChiudi,
                azione: scheda == null ? null : () => _chiudiScheda(_attiva),
              ),
              VoceMenu(
                'Le altre',
                id: 'chiudi-altre',
                azione: scheda == null || _schede.length < 2 ? null : () => _chiudiSchede([..._schede]..remove(scheda)),
              ),
              VoceMenu('Tutte', id: 'chiudi-tutte', azione: _schede.isEmpty ? null : () => _chiudiSchede([..._schede])),
            ],
          ),
          VoceMenu(
            archiviate == 0 ? 'Archivio' : 'Archivio ($archiviate)...',
            id: 'archivio',
            azione: archiviate == 0 ? null : _apriArchivio,
          ),
        ],
      ),
      VoceMenu(
        'Finestra',
        figli: [
          for (final (i, s) in _schede.indexed)
            VoceMenu(s.titolo, id: 'vai:${s.titolo}', spunta: i == _attiva, azione: () => _vaiAScheda(i)),
          VoceMenu(
            'Ripristina dimensioni delle finestre di dialogo',
            azione: () => MemoriaFinestre.istanza.ripristina(),
          ),
        ],
      ),
      VoceMenu(
        'Aiuto',
        figli: [
          VoceMenu('Scorciatoie...', azione: () => mostraScorciatoie(context)),
          if (_versioni case final v?)
            VoceMenu('Controlla nuova versione', azione: () => controllaOra(context, versioneApp, v)),
          VoceMenu('Informazioni...', azione: () => mostraInformazioni(context)),
        ],
      ),
    ];
  }

  /// Barra delle schede delle sessioni aperte (stile del mockup).
  Widget _barraSchede() {
    final visibili = _vista.visibili;
    Widget scheda(int i) {
      final sc = _schede[i];
      final attiva = i == _attiva;
      final visibile = visibili.contains(sc.chiave);
      final tinta = tinte[_coloreDi(sc)];
      final spenta = sc.spenta;
      final segno = spenta ? Osf.grigio : Osf.focus;
      final colore = attiva ? segno : (visibile ? segno.withValues(alpha: 0.45) : Colors.transparent);
      final xDestra = _latoX == LatoX.destra;
      final chiudi = IconButton(
        key: Key('chiudi:${sc.titolo}'),
        tooltip: 'Chiudi',
        iconSize: 14,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 24, height: 24),
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.close),
        onPressed: () => _chiudiScheda(i),
      );
      return SfondoScheda(
        key: Key('scheda:${sc.titolo}'),
        lampo: _lampo,
        chiave: sc.chiave,
        colore: tinta == null
            ? (visibile ? Osf.centro : Colors.transparent)
            : Color.alphaBlend(tinta.withValues(alpha: visibile ? 0.24 : 0.1), visibile ? Osf.centro : Osf.pannello),
        child: Listener(
          onPointerDown: (e) => _premuto = e.timeStamp,
          child: InkWell(
            onTapUp: (e) => _clicScheda(sc, e.globalPosition),
            onSecondaryTapUp: (e) => _menuScheda(sc, e.globalPosition),
            child: Container(
              height: 34,
              padding: xDestra ? const EdgeInsets.only(left: 12, right: 4) : const EdgeInsets.only(left: 4, right: 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: colore, width: 2),
                  right: const BorderSide(color: Osf.bordo),
                  bottom: BorderSide(color: tinta ?? Colors.transparent, width: 3),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!xDestra) ...[chiudi, const SizedBox(width: 4)],
                  Flexible(
                    child: _trascinabile(
                      sc,
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (sc.registratore?.registrazione.value case final file?)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Tooltip(
                                message: 'Registrazione in corso: $file',
                                child: Icon(
                                  Icons.circle,
                                  key: Key('in-registrazione:${sc.titolo}'),
                                  size: 10,
                                  color: Osf.errore,
                                ),
                              ),
                            ),
                          if (_diretta.riceve(sc.chiave))
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: _segnoDiretta(Key('in-diretta:${sc.titolo}')),
                            ),
                          if (_collegataAi(sc))
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: SegnoAgente(
                                key: Key('ai:${sc.titolo}'),
                                invio: _invioAi(sc),
                                senzaConferma: _senzaConferma(sc),
                                completo: _completoAi(sc),
                                onScollega: () => _scollegaAi(sc),
                              ),
                            ),
                          if (sc.bloccata)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Icon(
                                Icons.lock_outline,
                                key: Key('bloccata:${sc.titolo}'),
                                size: 13,
                                color: Osf.accento,
                              ),
                            ),
                          if (spenta)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Tooltip(
                                message: 'Non collegata',
                                child: Icon(
                                  Icons.link_off,
                                  key: Key('scollegata:${sc.titolo}'),
                                  size: 13,
                                  color: Osf.grigio,
                                ),
                              ),
                            ),
                          Icon(
                            iconaProtocollo(sc.protocollo),
                            size: 15,
                            color: spenta ? Osf.grigio : coloreProtocollo(sc.protocollo),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              sc.titolo,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: spenta ? Osf.grigio : (attiva ? Osf.testo : Osf.attenuato),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (xDestra) ...[const SizedBox(width: 4), chiudi],
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Le schede che non ci stanno vanno a capo: restano tutte visibili e il terminale sotto si adatta.
    // Le etichette dei gruppi sono voci della barra: `posti` dice a quale scheda corrisponde ognuna.
    final posti = <int>[];
    final voci = <({String chiave, Widget vista})>[];
    String? precedente;
    for (final (i, s) in _schede.indexed) {
      final g = _gruppoDi(s);
      if (g != null && g != precedente) {
        posti.add(i);
        voci.add((
          chiave: 'gruppo-$g',
          vista: EtichettaGruppo(
            key: Key('gruppo:$g'),
            nome: g,
            colore: _coloreDelGruppo(g),
            quante: _schedeDelGruppo(g).length,
            compresso: _compressi.containsKey(g),
            bloccato: _schedeDelGruppo(g).every((s) => s.bloccata),
            completo: _schedeDelGruppo(g).any(_completoAi),
            onTap: () => _comprimi(g),
            onMenu: (dove) => _menuGruppo(g, dove),
          ),
        ));
      }
      precedente = g;
      if (_compressi.containsKey(g)) continue;
      posti.add(i);
      voci.add((chiave: s.chiave, vista: scheda(i)));
    }
    return BarraSchede(
      schede: voci,
      onSposta: (chiave, p) => _riordina(chiave, p < posti.length ? posti[p] : _schede.length),
    );
  }

  /// Nome della scheda, da trascinare nella barra o su un riquadro. La x resta fuori: un clic
  /// mosso di un pixel deve chiudere, non spostare.
  Widget _trascinabile(_Scheda s, Widget contenuto) {
    if (_schedeBloccate) return contenuto;
    return SchedaTrascinabile(key: Key('trascina:${s.titolo}'), chiave: s.chiave, titolo: s.titolo, child: contenuto);
  }

  /// Scheda lasciata nella barra davanti a quella che ora sta in `posto`. Lasciata dov'era vale
  /// come un clic: il mouse si e' solo mosso mentre si premeva.
  void _riordina(String chiave, int posto) {
    final da = _schede.indexWhere((s) => s.chiave == chiave);
    if (da < 0) return;
    if (posto == da || posto == da + 1) return _vaiAScheda(da);
    setState(() {
      _schede.insert(posto > da ? posto - 1 : posto, _schede.removeAt(da));
      _affiancaGruppi();
    });
    _tastieraAllaScheda();
  }

  /// Riquadro senza scheda: si sceglie tra quelle aperte che non si vedono, o dall'albero.
  Widget _riquadroVuoto(Riquadro r) {
    final visibili = _vista.visibili;
    final barra = _inBarra;
    final nascoste = barra.where((s) => !visibili.contains(s.chiave));
    return ColoredBox(
      color: Osf.centro,
      child: Stack(
        children: [
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    barra.isEmpty && _schede.isNotEmpty
                        ? 'I gruppi di quest\'area sono nascosti, le sessioni restano aperte: un clic su un\'etichetta le mostra'
                        : nascoste.isEmpty
                        ? 'Doppio clic su una sessione nell\'albero per aprirla qui'
                        : 'Scegli una scheda aperta, o fai doppio clic su una sessione nell\'albero',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Osf.tenue),
                  ),
                  const SizedBox(height: 10),
                  for (final s in nascoste)
                    TextButton.icon(
                      key: Key('qui:${s.titolo}'),
                      onPressed: () => _cambiaVista(() => _vista.sposta(s.chiave, r, Lato.centro)),
                      icon: Icon(iconaProtocollo(s.protocollo), size: 15, color: coloreProtocollo(s.protocollo)),
                      label: Text(s.titolo),
                    ),
                ],
              ),
            ),
          ),
          if (_vista.divisa)
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                key: const Key('togli-vuoto'),
                tooltip: 'Togli il riquadro',
                iconSize: 15,
                icon: const Icon(Icons.remove),
                onPressed: () => _cambiaVista(() => _vista.togli(r)),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _diretta
      ..onScaduta = () {
        if (mounted) _mostraErrore('Digitazione in diretta fermata: 5 minuti senza tasti.');
      }
      ..addListener(() {
        if (mounted) setState(() {});
      });
    _agenti.addListener(() {
      if (!mounted) return;
      setState(() {
        // Chi riaccende gli agenti non deve ritrovarsi schede in cui possono già scrivere.
        if (_agenti.attivo) return;
        for (final s in _tutte) {
          s.invioAi = InvioMcp.no;
        }
      });
    });
    _composizione.fuoco.addListener(() {
      if (mounted && _diretta.attiva) setState(() {});
    });
    MemoriaFinestre.istanza.inizializza(widget.percorsoArchivio);
    FocusManager.instance.addEarlyKeyEventHandler(_scorciatoia);
    widget.blocco
      ..onAttivita = _attivita
      ..addListener(_cambiatoBloccoApp);
    _controlloBlocco = Timer.periodic(const Duration(seconds: 1), (_) {
      final ora = _orologio.adesso();
      _finisciSenzaConferma(ora);
      _bloccaScadute(ora);
    });
    vaultCambiato.addListener(_aggiornaVault);
    _sincronia
      ..addListener(_aggiornaVault)
      ..avvia();
    helloAttivo.addListener(_cambiatoHello);
    profiliCambiati.addListener(_rileggi);
    ascoltaBloccoDiSistema();
    ascoltaEsciDaIcona(_esci);
    // La x della finestra: se chiude l'app, prima si chiudono i file delle registrazioni.
    _cicloVita = AppLifecycleListener(
      onExitRequested: () async {
        if (await _togliFinestra()) return AppExitResponse.cancel;
        if (!mounted) return AppExitResponse.exit;
        if (!await inviaPrimaDiUscire(context, _sincronia)) return AppExitResponse.cancel;
        _fermaRegistrazioni();
        return AppExitResponse.exit;
      },
    );
    try {
      final a = Archivio.caricaLocale(percorso: widget.percorsoArchivio);
      if (a != null) _mostra(a);
    } catch (e) {
      _errore = 'Archivio locale non leggibile: $e';
    }
    if (_archivio == null) _caricaUi();
    apriAllAvvio(widget.percorsoArchivio).then((problema) {
      if (problema != null && mounted) _mostraErrore(problema);
    });
    // Dopo _caricaUi, che legge la versione saltata.
    if (creaMotore(versioneApp, widget.percorsoArchivio) case final motore?) {
      _versioni = ControlloVersione(
        motore,
        saltata: _versioneSaltata,
        alSalto: (v) {
          _versioneSaltata = v;
          _salvaUi();
        },
        sessioniAperte: () => _tutte.where((s) => s.connessa.value).length,
        esci: _esci,
      )..automatico(_avvisaVersioni);
    }
    if (controllaDcliDaSolo) {
      _controlloDcli = Timer.periodic(const Duration(hours: 24), (_) => _controllaDcli());
      _controllaDcli();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final annullato = await appAvviata();
      if (annullato != null && mounted) _mostraErrore('Aggiornamento annullato: $annullato.');
    });
    _agenti
        .avvia(
          archivio: widget.percorsoArchivio,
          abbina: (nome) async => mounted && !widget.blocco.bloccata && await chiediAbbinamento(context, nome),
          finestre: _finestreAi,
          leggi: _leggiAi,
          conferma: _confermaAi,
          scrivi: _scriviAi,
          apribili: () => [for (final v in _apribiliAi) v.percorso],
          apri: _apriPerAi,
        )
        .catchError((Object e) {
          if (mounted) _mostraErrore('Agenti AI: ${testoErrore(e)}');
        });
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_scorciatoia);
    _controlloBlocco?.cancel();
    _richiusura.dispose();
    widget.blocco
      ..onAttivita = null
      ..removeListener(_cambiatoBloccoApp);
    vaultCambiato.removeListener(_aggiornaVault);
    helloAttivo.removeListener(_cambiatoHello);
    profiliCambiati.removeListener(_rileggi);
    ascoltaEsciDaIcona(null);
    _cicloVita.dispose();
    _nessunaScheda.dispose();
    _diretta.dispose();
    _agenti.dispose();
    _lampo.dispose();
    _sincronia.dispose();
    _composizione.dispose();
    _versioni?.dispose();
    _controlloDcli?.cancel();
    _scorriAlbero.dispose();
    super.dispose();
  }

  File get _fileUi {
    final archivio = File(percorsoArchivioLocale(percorso: widget.percorsoArchivio));
    return File('${archivio.parent.path}${Platform.pathSeparator}ui.json');
  }

  /// Mentre il file si legge non si riscrive.
  void _cambiatoHello() {
    if (helloAttivo.value == _helloSalvato) return;
    _helloSalvato = helloAttivo.value;
    _salvaUi();
  }

  void _caricaUi() {
    try {
      final dati = jsonDecode(_fileUi.readAsStringSync()) as Map<String, dynamic>;
      caratteri.value = caratteriDaJson(dati['caratteri']);
      _riquadroMinimo = riquadroMinimoDaJson(dati['riquadroMinimo']);
      _aperte = {for (final p in dati['aperte'] as List<dynamic>) p as String};
      _mostraAlbero = dati['albero'] as bool? ?? true;
      // Prima della 0.1.50 non c'erano: chi era aperto resta aperto, e quindi fissato.
      _fissoAlbero = dati['alberoFisso'] as bool? ?? _mostraAlbero;
      if (_tutte.isEmpty) _leggiAree(dati);
      _schedeBloccate = dati['schedeBloccate'] as bool? ?? false;
      _recenti = [for (final p in dati['recenti'] as List<dynamic>? ?? const []) p as String];
      _allaX = AllaX.daJson(dati['allaX']);
      _latoX = LatoX.values.asNameMap()[dati['latoX']] ?? LatoX.sinistra;
      _avvisatoNascosta = dati['avvisatoNascosta'] as bool? ?? false;
      _chiudiConUltima = dati['chiudiConUltima'] as bool? ?? false;
      _copiaSelezione = dati['copiaSelezione'] as bool? ?? true;
      _incollaDestro = dati['incollaDestro'] as bool? ?? true;
      _tastiComandi = dati['tastiComandi'] as bool? ?? true;
      // Fino alla 0.1.60 «vero» era solo il valore iniziale, non una scelta.
      _mostraComandi = dati['quickCommands'] as bool? ?? (dati['barraComandi'] == false ? false : null);
      _fissoComandi = dati['comandiFissi'] as bool? ?? true;
      _bloccoDopo = minutiBlocco.contains(dati['bloccoDopo']) ? dati['bloccoDopo'] as int : 0;
      _sessioniDopo = minutiBlocco.contains(dati['sessioniDopo']) ? dati['sessioniDopo'] as int : 0;
      helloAttivo.value = _helloSalvato = dati['hello'] as bool? ?? false;
      _vaultDopo = minutiBlocco.contains(dati['vaultDopo']) ? dati['vaultDopo'] as int : 0;
      _doppioClic = DoppioClic.values.asNameMap()[dati['doppioClic']] ?? DoppioClic.chiedi;
      _avvisaVersioni = dati['avvisaVersioni'] as bool? ?? true;
      _versioneSaltata = dati['versioneSaltata'] as String?;
      _mostraRecenti = dati['mostraRecenti'] as bool? ?? true;
      _mostraProprieta = dati['proprieta'] as bool? ?? true;
      _fissoProprieta = dati['proprietaFisso'] as bool? ?? _mostraProprieta;
      _mostraRiepilogo = dati['riepilogo'] as bool? ?? true;
      _altezzaComponi = (dati['altezzaComponi'] as num? ?? 240).toDouble().clamp(190, 600);
      _larghezzaAlbero = (dati['larghezzaAlbero'] as num? ?? 300).toDouble().clamp(200, 600);
      _altroAperto = dati['altroAperto'] as bool? ?? false;
      _larghezzaProprieta = (dati['larghezzaProprieta'] as num? ?? 340).toDouble().clamp(240, 640);
    } catch (_) {
      // Primo avvio o file illeggibile: aperte solo le cartelle radice.
      _aperte = {
        for (final v in _voci)
          if (v.cartella && v.livello == 0) v.percorso,
      };
    }
  }

  /// La prima area sta anche nei campi che le versioni prima della 0.1.16 leggono.
  void _leggiAree(Map<String, dynamic> dati) {
    final salvate = [for (final a in dati['aree'] as List<dynamic>? ?? const []) a as Map<String, dynamic>];
    final lette = <_Area>[];
    for (final (i, j) in (salvate.isEmpty ? [dati] : salvate).indexed) {
      final da = i == 0 ? dati : j;
      lette.add(
        _Area(j['nome'] as String? ?? areaIniziale)
          ..ultimaVista = da['ultimaDisposizione'] as Map<String, dynamic>?
          ..ultimiAspetti = [
            for (final a in da['ultimiAspetti'] as List<dynamic>? ?? const []) a as Map<String, dynamic>,
          ],
      );
    }
    _aree
      ..clear()
      ..addAll(lette);
    _area = lette.where((a) => a.nome == dati['areaAttiva']).firstOrNull ?? lette.first;
    // Prima della 0.1.26 non c'era: un'area rimasta sola con un nome suo dice che le aree si usano.
    _mostraAree = dati['mostraAree'] as bool? ?? lette.length > 1 || lette.first.nome != areaIniziale;
  }

  void _salvaUi() {
    try {
      _fileUi.writeAsStringSync(
        jsonEncode({
          'aperte': _aperte.toList()..sort(),
          'albero': (_pannelliPrima ?? _pannelliFissi).albero,
          'alberoFisso': _fissoAlbero,
          'ultimaDisposizione': ?_aree.first.ultimaVista,
          'ultimiAspetti': _aree.first.ultimiAspetti,
          'aree': [
            for (final a in _aree)
              {
                'nome': a.nome,
                if (a != _aree.first) ...{'ultimaDisposizione': ?a.ultimaVista, 'ultimiAspetti': a.ultimiAspetti},
              },
          ],
          'areaAttiva': _area.nome,
          'mostraAree': _mostraAree,
          'schedeBloccate': _schedeBloccate,
          'recenti': _recenti,
          'mostraRecenti': _mostraRecenti,
          'allaX': _allaX.name,
          'latoX': _latoX.name,
          'avvisatoNascosta': _avvisatoNascosta,
          'chiudiConUltima': _chiudiConUltima,
          'doppioClic': _doppioClic.name,
          'avvisaVersioni': _avvisaVersioni,
          'versioneSaltata': ?_versioneSaltata,
          'copiaSelezione': _copiaSelezione,
          'incollaDestro': _incollaDestro,
          'tastiComandi': _tastiComandi,
          'quickCommands': ?(_fissoComandi ? _mostraComandi : false),
          'comandiFissi': _fissoComandi,
          'bloccoDopo': _bloccoDopo,
          'sessioniDopo': _sessioniDopo,
          'vaultDopo': _vaultDopo,
          'caratteri': caratteriInJson(caratteri.value),
          'riquadroMinimo': {'colonne': _riquadroMinimo.colonne, 'righe': _riquadroMinimo.righe},
          'hello': helloAttivo.value,
          'proprieta': (_pannelliPrima ?? _pannelliFissi).proprieta,
          'proprietaFisso': _fissoProprieta,
          'larghezzaAlbero': _larghezzaAlbero.round(),
          'altezzaComponi': _altezzaComponi.round(),
          'riepilogo': _mostraRiepilogo,
          'larghezzaProprieta': _larghezzaProprieta.round(),
          'altroAperto': _altroAperto,
        }),
      );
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
    _leggiProfili(a);
    _leggiInsiemi(a);
    _caricaUi();
    _allineaAree();
    _affiancaGruppi();
    _rapporto = a.rapporto();
    _errore = null;
    _selezionata = null;
  }

  String get _cartellaXshell => cartellaProposta(_archivio, widget.percorsoIniziale);

  Future<void> _importaSessioni() async {
    final nuovo = await importaSessioni(
      context,
      attuale: _archivio,
      cartella: _cartellaXshell,
      percorsoArchivio: widget.percorsoArchivio,
    );
    if (nuovo != null && mounted) setState(() => _mostra(nuovo));
  }

  Future<void> _importaProfili(Archivio a) async {
    final fatto = await importaProfili(
      context,
      archivio: a,
      cartella: _cartellaXshell,
      percorsoArchivio: widget.percorsoArchivio,
    );
    if (!fatto || !mounted) return;
    setState(() => _rapporto = a.rapporto());
    _rileggi();
    await _profili(a);
  }

  Future<void> _importaPrompts(Archivio a) async {
    if (await importaLoginPrompts(context, a, cartella: _cartellaXshell, percorsoArchivio: widget.percorsoArchivio)) {
      _rileggi();
    }
  }

  Future<void> _modificaPassi(Archivio a, VoceAlbero voce) async {
    if (await modificaPassi(context, a, voce, percorsoArchivio: widget.percorsoArchivio)) _rileggi();
  }

  /// Chiede il valore di una proprieta' con la finestra adatta.
  Future<_Scelta?> _chiediValore(Archivio a, VoceAlbero voce, String proprieta) async {
    final attuale = voce.proprieta.firstWhere((p) => p.nome == proprieta);
    final campo = TextEditingController(text: attuale.locale ? attuale.valore ?? '' : '');
    // null = eredita; '' = disattiva; altro = valore
    final proprio = attuale.locale ? attuale.valore ?? '' : null;
    return proprieta == 'profilo'
        ? await _scegliProfilo(a, voce)
        : proprieta == proprietaBlocco
        ? await _scegliMinuti(voce)
        : proprieta == 'appunti'
        ? switch (await scegliAppunti(context, voce.percorso, attuale)) {
            final s? => _Scelta(s.valore),
            null => null,
          }
        : proprieta == proprietaAi
        ? switch (await scegliAccessoAi(context, voce.percorso, attuale)) {
            final s? => _Scelta(s.valore),
            null => null,
          }
        : proprieta == proprietaComandi
        ? switch (await _scegliInsieme(a, voce, proprio)) {
            final s? => _Scelta(s.valore),
            null => null,
          }
        : proprieta == 'colore' || proprieta == 'gruppo' || proprieta == 'area'
        ? await _scegliAspetto(voce, proprieta, proprio)
        : await showDialog<_Scelta>(
            context: context,
            builder: (ctx) => FinestraRidimensionabile(
              chiave: 'modifica-valore',
              larghezza: 460,
              altezza: 320,
              larghezzaMin: 360,
              altezzaMin: 220,
              titolo: Text('$proprieta su ${voce.percorso}'),
              contenuto: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    TextField(
                      key: const Key('campo-valore'),
                      controller: campo,
                      decoration: const InputDecoration(
                        labelText: 'Nuovo valore',
                        helperText: 'Vuoto = disattiva esplicitamente',
                      ),
                    ),
                  ],
                ),
              ),
              azioni: [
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
  }

  /// Cambia una proprieta' dopo anteprima e portata. `gia` e' il valore, se e' stato scelto prima.
  Future<void> _modifica(VoceAlbero voce, String proprieta, {_Scelta? gia}) async {
    if (proprieta == proprietaStato) return _cambiaStato(voce, disattivata(voce));
    final a = _archivio;
    if (a == null) return;
    final scelta = gia ?? await _chiediValore(a, voce, proprieta);
    if (scelta == null || !mounted) return;

    final portata = await chiediPortata(
      context,
      calcola: (portata) =>
          a.anteprima(percorso: voce.percorso, proprieta: proprieta, valore: scelta.valore, portata: portata),
      conta: voce.cartella ? () => a.conteggiPropagazione(percorso: voce.percorso, proprieta: proprieta) : null,
    );
    if (portata == null || !mounted) return;
    try {
      a.applica(percorso: voce.percorso, proprieta: proprieta, valore: scelta.valore, portata: portata);
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore('$e');
      return;
    }
    setState(() => _rileggiVoci(a));
  }

  /// Salva un dato cambiato nel riepilogo. Restituisce il motivo se non va bene.
  String? _modificaDato(VoceAlbero voce, String campo, String? valore) {
    final a = _archivio;
    if (a == null) return null;
    try {
      final f = widget.percorsoArchivio;
      if (!a.modificaDato(percorso: voce.percorso, campo: campo, valore: valore, archivio: f)) return null;
      a.salvaLocale(percorso: f);
    } catch (e) {
      return testoErrore(e);
    }
    setState(() => _rileggiVoci(a));
    return null;
  }

  /// Rilegge l'albero. Un nome cambiato cambia anche i percorsi: selezione, cartelle aperte, recenti
  /// e schede seguono l'identificativo. Le schede seguono anche l'area della loro sessione, se e' cambiata;
  /// `annulla` dice che si e' tornati indietro.
  void _rileggiVoci(Archivio a, {bool spostaSchede = true, bool annulla = false}) {
    final areePrima = {
      for (final s in _tutte)
        if (_voceDi(s) case final v?) s: _aspettoDi(v, 'area'),
    };
    _rileggiPercorsi(a);
    if (spostaSchede) _seguiAree(areePrima, annulla: annulla);
  }

  void _rileggiPercorsi(Archivio a) {
    final prima = {for (final v in _voci) v.percorso: v.id};
    final selezionata = _selezionata?.id;
    _voci = a.voci();
    _selezionata = _voci.where((v) => v.id == selezionata).firstOrNull;
    _allineaAree();
    final ora = {for (final v in _voci) v.id: v.percorso};
    String nuovo(String p) => ora[prima[p]] ?? p;
    if (prima.keys.every((p) => nuovo(p) == p)) return _affiancaGruppi();
    _aperte = {for (final p in _aperte) nuovo(p)};
    _recenti = [for (final p in _recenti) nuovo(p)];
    for (final a in _aree) {
      if (a.ultimaVista case final v?) a.ultimaVista = Disposizione.rinomina(v, nuovo);
    }
    for (final s in _tutte) {
      s.percorso = nuovo(s.percorso);
    }
    _affiancaGruppi();
    _salvaUi();
  }

  /// Seleziona una voce nell'albero e la rende visibile.
  void _vaiAVoce(String percorso) {
    final voce = _voci.where((v) => v.percorso == percorso).firstOrNull;
    if (voce == null) return;
    setState(() {
      _mostraAlbero = true;
      _soloRiepilogo = false;
      _aperte.addAll(_antenati(percorso));
      _selezionata = voce;
    });
    _salvaUi();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scorriAlbero.hasClients) return;
      final p = _scorriAlbero.position;
      final riga = _visibili.indexWhere((v) => v.percorso == percorso) * altezzaRigaElenco();
      if (riga >= p.pixels && riga + altezzaRigaElenco() <= p.pixels + p.viewportDimension) return;
      p.jumpTo((riga - p.viewportDimension / 2).clamp(0, p.maxScrollExtent));
    });
  }

  Future<SceltaAspetto?> _scegliInsieme(Archivio a, VoceAlbero voce, String? proprio) {
    _leggiInsiemi(a);
    return scegliInsieme(context, titolo: '$proprietaComandi su ${voce.percorso}', attuale: proprio, insiemi: _insiemi);
  }

  Future<_Scelta?> _scegliMinuti(VoceAlbero voce) async {
    final s = await chiediMinuti(context, voce);
    return s == null ? null : _Scelta(s.valore);
  }

  Future<_Scelta?> _scegliAspetto(VoceAlbero voce, String proprieta, String? proprio) async {
    final titolo = '$proprieta su ${voce.percorso}';
    const eredita = 'Eredita dalla cartella sopra';
    final s = proprieta == 'colore'
        ? await scegliColore(context, titolo: titolo, eredita: eredita, attuale: proprio)
        : proprieta == 'area'
        ? await scegliAreaAlbero(
            context,
            titolo: titolo,
            eredita: eredita,
            attuale: proprio,
            aree: [for (final a in _aree) a.nome],
          )
        : await scegliGruppo(context, titolo: titolo, eredita: eredita, attuale: proprio, noti: _gruppiNoti());
    return s == null ? null : _Scelta(s.valore);
  }

  Future<_Scelta?> _scegliProfilo(Archivio a, VoceAlbero voce) async {
    final s = await scegliProfilo(context, archivio: a, percorsoArchivio: widget.percorsoArchivio, voce: voce);
    return s == null ? null : _Scelta(s.valore);
  }

  /// Rilegge albero e profili dopo una modifica ai profili: una rinomina cambia anche l'albero.
  void _rileggi({bool annulla = false}) {
    final a = _archivio;
    if (a == null || !mounted) return;
    setState(() {
      _rileggiVoci(a, annulla: annulla);
      _leggiProfili(a);
    });
  }

  /// Dalla sincronizzazione sono arrivati dati nuovi, gia' salvati e gia' in `a`.
  void _datiSincronizzati(Archivio a) {
    if (!mounted) return;
    if (_archivio == null) return setState(() => _mostra(a));
    setState(() => _leggiInsiemi(a));
    _rileggi();
  }

  void _leggiProfili(Archivio a) {
    try {
      _noti = {for (final p in a.profili(archivio: widget.percorsoArchivio)) p.nome: p};
    } catch (_) {
      _noti = const {};
    }
  }

  /// Annulla l'ultima modifica all'albero o alle proprietà, propagazione compresa.
  void _annullaModifica(Archivio a) {
    try {
      a.annulla();
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore(testoErrore(e));
      return;
    }
    _rileggi(annulla: true);
  }

  void _mostraErrore(String testo) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  /// Avviso di un'operazione fatta senza conferma, con «Annulla» per qualche secondo.
  void _mostraAnnullabile(String testo, VoidCallback annulla) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(testo),
          duration: const Duration(seconds: 6),
          persist: false,
          action: SnackBarAction(
            label: 'Annulla',
            textColor: Osf.focus,
            onPressed: () {
              if (mounted) annulla();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    // In primo piano ci si arriva da molte strade (barra, riquadri, aree, tasti): qui passano tutte.
    if (_schedaAttiva case final s? when s.chiave != _ultimaUsata) {
      _ultimaUsata = s.chiave;
      s.usata = ++_usi;
    }
    return Scaffold(
      backgroundColor: Osf.sfondo,
      body: Focus(
        focusNode: _nessunaScheda,
        child: Stack(
          children: [
            Positioned.fill(child: _corpo()),
            if (_intero case final modo?)
              BarraUscita(
                key: ValueKey(modo),
                titolo: modo == SchermoIntero.app ? 'OpenSessionForge' : _schedaAttiva?.titolo ?? '',
                tasti: modo == SchermoIntero.app ? 'Ctrl+Maiusc+F11' : 'Ctrl+Maiusc+Invio',
                onEsci: () => _schermoIntero(null),
              ),
          ],
        ),
      ),
    );
  }

  Widget _corpo() {
    // A schermo intero restano menu, schede e riquadri; con la sola sessione, soltanto quella.
    final sola = _intero == SchermoIntero.sessione;
    return Column(
      children: [
        if (!sola) BarraMenu(menu: _menu()),
        if (_intero == null) _barraStrumenti(),
        if (_errore != null && !sola)
          Container(
            width: double.infinity,
            color: const Color(0xFF2A1215),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(_errore!, style: const TextStyle(color: Osf.errore, fontSize: 13)),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, vincoli) {
              final (albero, proprieta) = (_mostraAlbero && !sola, _mostraProprieta && !sola);
              final bordo = _intero == null ? BordoLinguette.larghezza : 0.0;
              // Finestra stretta: i pannelli laterali cedono spazio, il centro resta usabile. Le linguette
              // stanno nella parte del centro: i pannelli sono larghi quanto prima che ci fossero.
              final chiesto =
                  (albero && _fissoAlbero ? _larghezzaAlbero : 0) +
                  (proprieta && _fissoProprieta ? _larghezzaProprieta : 0);
              final libero = (vincoli.maxWidth - 260).clamp(0.0, double.infinity);
              final scala = chiesto > libero ? libero / chiesto : 1.0;
              final massimo = (vincoli.maxWidth - bordo * 2 - 40).clamp(0.0, double.infinity);
              double sopra(double larghezza) => larghezza > massimo ? massimo : larghezza;
              final pannelloAlbero = KeyedSubtree(key: _chiaveAlbero, child: _pannelloAlbero());
              final pannelloProprieta = KeyedSubtree(key: _chiaveProprieta, child: _pannelloProprieta());
              final manigliaAlbero = _Maniglia(
                key: const Key('maniglia-albero'),
                onTrascina: (dx) => setState(() => _larghezzaAlbero = (_larghezzaAlbero + dx).clamp(200, 600)),
                onFine: _salvaUi,
              );
              final manigliaProprieta = _Maniglia(
                key: const Key('maniglia-proprieta'),
                onTrascina: (dx) => setState(() => _larghezzaProprieta = (_larghezzaProprieta - dx).clamp(240, 640)),
                onFine: _salvaUi,
              );
              return Stack(
                children: [
                  Positioned.fill(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_intero == null) _linguetteSinistra(),
                        if (albero && _fissoAlbero) ...[
                          SizedBox(width: _larghezzaAlbero * scala, child: pannelloAlbero),
                          manigliaAlbero,
                        ],
                        Expanded(
                          child: Listener(
                            // Il clic arriva anche a cio' che sta sotto, come una scheda da scegliere.
                            onPointerDown: (_) {
                              // La barra dei comandi sta nel centro: li' il clic e' dentro.
                              if (_pannelloSopra && !_richiusura.premuta) setState(_chiudiSopra);
                            },
                            child: _centro(),
                          ),
                        ),
                        if (proprieta && _fissoProprieta) ...[
                          manigliaProprieta,
                          SizedBox(width: _larghezzaProprieta * scala, child: pannelloProprieta),
                        ],
                        if (_intero == null) _linguettaDestra(),
                      ],
                    ),
                  ),
                  if (albero && !_fissoAlbero)
                    Positioned(
                      left: bordo,
                      top: 0,
                      bottom: 0,
                      child: PannelloSopra(
                        richiusura: _richiusura,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: sopra(_larghezzaAlbero), child: pannelloAlbero),
                            manigliaAlbero,
                          ],
                        ),
                      ),
                    ),
                  if (_soloRiepilogo && !albero && !sola && _archivio != null)
                    Positioned(
                      left: bordo,
                      bottom: 0,
                      width: sopra(_larghezzaAlbero),
                      child: PannelloSopra(
                        richiusura: _richiusura,
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: const BoxDecoration(
                            border: Border(right: BorderSide(color: Osf.bordo)),
                          ),
                          child: ColoredBox(
                            color: Osf.pannello,
                            child: Column(mainAxisSize: MainAxisSize.min, children: _sezioneRiepilogo()),
                          ),
                        ),
                      ),
                    ),
                  if (proprieta && !_fissoProprieta)
                    Positioned(
                      right: bordo,
                      top: 0,
                      bottom: 0,
                      child: PannelloSopra(
                        richiusura: _richiusura,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            manigliaProprieta,
                            SizedBox(width: sopra(_larghezzaProprieta), child: pannelloProprieta),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        if (_intero == null) _barraStato(),
      ],
    );
  }

  /// Barra in alto: avviso di nuova versione, profili, vault e prove di laboratorio.
  Widget _barraStrumenti() {
    final a = _archivio;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: Osf.barra,
        border: Border(bottom: BorderSide(color: Osf.bordo)),
      ),
      child: LayoutBuilder(
        builder: (context, vincoli) {
          final largo = vincoli.maxWidth >= 640;
          return Row(
            children: [
              Image.asset('assets/icona/osf-64.png', width: 20, height: 20, filterQuality: FilterQuality.medium),
              const SizedBox(width: 10),
              // Nome e versione stanno nel titolo della finestra: qui compare solo l'avviso di una nuova.
              AvvisoVersione(installata: versioneApp, controllo: _versioni, breve: !largo),
              const Spacer(),
              IconButton(
                key: const Key('apri-profili'),
                icon: const Icon(Icons.badge_outlined, size: 18),
                tooltip: 'Profili di autenticazione',
                onPressed: a == null ? null : () => _profili(a),
              ),
              _lucchetto(),
              IconButton(
                key: const Key('apri-terminale'),
                icon: const Icon(Icons.terminal, size: 18),
                tooltip: 'Terminale SSH di prova',
                onPressed: () =>
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PaginaTerminale())),
              ),
              IconButton(
                key: const Key('apri-rdp'),
                icon: const Icon(Icons.desktop_windows_outlined, size: 18),
                tooltip: 'Desktop RDP di prova',
                onPressed: () =>
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PaginaDesktopRdp())),
              ),
              IconButton(
                key: const Key('intero-app'),
                icon: const Icon(Icons.fullscreen, size: 20),
                tooltip: 'Schermo intero (Ctrl+Maiusc+F11)',
                onPressed: () => _schermoIntero(SchermoIntero.app),
              ),
            ],
          );
        },
      ),
    );
  }

  bool get _vaultDaSolo {
    try {
      return vaultDaSolo(archivio: widget.percorsoArchivio);
    } catch (_) {
      return false;
    }
  }

  StatoVault get _vault {
    try {
      return statoVault(archivio: widget.percorsoArchivio);
    } catch (_) {
      return const StatoVault(esiste: false, aperto: false);
    }
  }

  void _aggiornaVault() {
    if (mounted) setState(() {});
  }

  /// All'avvio e una volta al giorno, solo se dcli l'ha installato l'app. Non scarica nulla da solo.
  Future<void> _controllaDcli() async {
    if (!_avvisaVersioni) return;
    final f = widget.percorsoArchivio;
    final nuova = await dcliNuovo(f);
    if (nuova == null || !mounted || !_avvisaVersioni) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Disponibile dcli $nuova, il programma di Dashlane'),
        duration: const Duration(seconds: 12),
        action: SnackBarAction(label: 'Apri', onPressed: () => mounted ? gestisciDashlane(context, f) : null),
      ),
    );
  }

  VoceMenu _menuVault() {
    final v = _vault;
    final f = widget.percorsoArchivio;
    return VoceMenu(
      'Vault',
      figli: [
        if (!v.esiste)
          VoceMenu('Crea...', id: 'vault-crea', azione: () => chiediCreazione(context, f))
        else if (v.aperto)
          const VoceMenu('Blocca', id: 'vault-blocca', azione: chiudiVault)
        else
          VoceMenu('Sblocca...', id: 'vault-sblocca', azione: () => chiediSblocco(context, f)),
        VoceMenu('Segreti e collegamenti...', id: 'vault-voci', azione: v.esiste ? () => mostraVoci(context, f) : null),
        VoceMenu(
          'Cambia password principale...',
          id: 'vault-cambia',
          azione: v.aperto ? () => chiediCambio(context, f) : null,
        ),
        VoceMenu('Dashlane...', id: 'vault-dashlane', azione: () => gestisciDashlane(context, f)),
        VoceMenu(
          'Esporta per Dashlane...',
          id: 'vault-esporta',
          azione: v.esiste ? () => esportaPerDashlane(context, f) : null,
        ),
      ],
    );
  }

  /// Lucchetto nella barra: compare quando esiste un vault, un clic lo blocca o lo sblocca.
  Widget _lucchetto() {
    final v = _vault;
    if (!v.esiste) return const SizedBox.shrink();
    return IconButton(
      key: const Key('lucchetto'),
      icon: Icon(
        v.aperto ? Icons.lock_open_outlined : Icons.lock_outline,
        size: 18,
        color: v.aperto ? Osf.verde : null,
      ),
      tooltip: v.aperto ? 'Vault aperto: blocca' : 'Vault bloccato: sblocca',
      onPressed: v.aperto ? chiudiVault : () => chiediSblocco(context, widget.percorsoArchivio),
    );
  }

  Future<void> _profili(Archivio a) async {
    final cambiato = await gestisciProfili(
      context,
      a,
      widget.percorsoArchivio,
      cartellaXshell: _cartellaXshell,
      onVai: _vaiAVoce,
    );
    if (cambiato) _rileggi();
  }

  void _pannelli({bool? albero, bool? proprieta}) {
    setState(() {
      _mostraAlbero = albero ?? _mostraAlbero;
      _mostraProprieta = proprieta ?? _mostraProprieta;
      if (albero != null) _soloRiepilogo = false;
    });
    _salvaUi();
  }

  /// Quelli da ritrovare al riavvio e dopo lo schermo intero: gli altri si chiudono da soli.
  ({bool albero, bool proprieta}) get _pannelliFissi =>
      (albero: _mostraAlbero && _fissoAlbero, proprieta: _mostraProprieta && _fissoProprieta);

  /// C'e' un pannello aperto sopra le sessioni.
  bool get _pannelloSopra =>
      _soloRiepilogo ||
      (_mostraAlbero && !_fissoAlbero) ||
      (_mostraProprieta && !_fissoProprieta) ||
      (_comandiAperti && !_fissoComandi);

  /// Chiude i pannelli non fissati. Da chiamare dentro `setState`.
  void _chiudiSopra() {
    _soloRiepilogo = false;
    _mostraAlbero = _mostraAlbero && _fissoAlbero;
    _mostraProprieta = _mostraProprieta && _fissoProprieta;
    if (!_fissoComandi) _mostraComandi = false;
  }

  void _abbandonaPannelli() {
    setState(_chiudiSopra);
    _tastieraAllaScheda();
  }

  bool get _riepilogoInVista => _mostraAlbero ? _mostraRiepilogo : _soloRiepilogo;

  void _commutaRiepilogo() {
    setState(() => _mostraAlbero ? _mostraRiepilogo = !_mostraRiepilogo : _soloRiepilogo = !_soloRiepilogo);
    _salvaUi();
  }

  Widget _linguetteSinistra() => BordoLinguette(
    richiusura: _richiusura,
    sinistra: true,
    alto: [
      (
        chiave: const Key('mostra-albero'),
        testo: 'Sessioni',
        aperta: _mostraAlbero,
        premi: () => _pannelli(albero: !_mostraAlbero),
      ),
    ],
    basso: [
      if (_archivio != null)
        (chiave: const Key('mostra-riepilogo'), testo: 'Dettagli', aperta: _riepilogoInVista, premi: _commutaRiepilogo),
    ],
  );

  Widget _linguettaDestra() => BordoLinguette(
    richiusura: _richiusura,
    sinistra: false,
    alto: [
      (
        chiave: const Key('mostra-proprieta'),
        testo: 'Proprietà',
        aperta: _mostraProprieta,
        premi: () => _pannelli(proprieta: !_mostraProprieta),
      ),
    ],
    basso: [
      if (_archivio != null)
        (
          chiave: const Key('mostra-comandi'),
          testo: 'Quick Commands',
          aperta: _comandiAperti,
          premi: _commutaBarraComandi,
        ),
    ],
  );

  /// Intestazione dei pannelli laterali (maiuscoletto 11px, come nel mockup).
  Widget _intestazione(String testo, {required bool fisso, required VoidCallback onFissa, required Key chiave}) {
    return Container(
      height: 34,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: const BoxDecoration(
        color: Osf.pannello,
        border: Border(bottom: BorderSide(color: Osf.bordo)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              testo.toUpperCase(),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: Osf.tenue),
            ),
          ),
          Puntina(
            key: chiave,
            fissa: fisso,
            premi: () {
              setState(onFissa);
              _salvaUi();
            },
          ),
        ],
      ),
    );
  }

  Widget _pannelloAlbero() {
    return ColoredBox(
      color: Osf.pannello,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _intestazione(
            _archivio == null ? 'Sessioni' : 'Sessioni · ${_archivio!.sessioni()}',
            fisso: _fissoAlbero,
            onFissa: () => _fissoAlbero = !_fissoAlbero,
            chiave: const Key('fissa-albero'),
          ),
          _sezioneRecenti(),
          Expanded(child: _albero()),
          if (_mostraRiepilogo && _archivio != null) ..._sezioneRiepilogo(),
        ],
      ),
    );
  }

  /// Riepilogo con la riga che lo separa da cio' che sta sopra. E' alto quanto il contenuto; in una
  /// finestra bassa scorre, e l'albero conserva almeno meta' dello spazio.
  List<Widget> _sezioneRiepilogo() => [
    const ColoredBox(
      color: Osf.sfondo,
      child: Padding(padding: EdgeInsets.symmetric(vertical: 2), child: Divider()),
    ),
    ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
      child: _riepilogo(),
    ),
  ];

  /// Le righe del riepilogo della selezione, usate anche in cima alle proprieta'. Si ricalcolano
  /// solo se cambiano la selezione, l'albero, i profili o il vault: leggono i profili dal disco.
  List<RigaRiepilogo> _righeSelezione() {
    final (a, v) = (_archivio, _selezionata);
    final adesso = (v, _voci, _noti, vaultCambiato.value);
    if (_righeDi != adesso) {
      _righeDi = adesso;
      _originePassword = a == null || v == null ? null : _leggiOrigine(a, v);
      _righe = a == null || v == null ? const [] : righeRiepilogo(a, _voci, v, widget.percorsoArchivio);
    }
    return _righe;
  }

  /// Per una sessione vale la sua connessione, per una cartella il profilo che da' a chi sta dentro.
  String? _leggiOrigine(Archivio a, VoceAlbero v) {
    final f = widget.percorsoArchivio;
    if (v.cartella) {
      final p = _noti[v.proprieta.where((p) => p.nome == 'profilo').firstOrNull?.valore];
      if (p == null || p.metodo != 'password') return null;
      return testoOrigine(RiferimentoVault(archivio: f, profilo: p.nome, sessione: ''));
    }
    try {
      final d = a.connessione(percorso: v.percorso, archivio: f);
      return d.metodo == 'password' || !d.suSsh ? testoOrigine(riferimento(d, f, passphrase: false)) : null;
    } catch (_) {
      return null;
    }
  }

  Widget _riepilogo() {
    final v = _selezionata;
    return KeyedSubtree(
      key: const Key('riepilogo'),
      // Cambiando elemento si abbandona la modifica aperta.
      child: Riepilogo(
        key: ValueKey(v?.id),
        righe: _righeSelezione(),
        onProprieta: (p) => v == null ? null : _modifica(v, p),
        onDato: (campo, valore) => v == null ? null : _modificaDato(v, campo, valore),
      ),
    );
  }

  /// Le sessioni restano dove sono: basta «Annulla», senza chiedere conferma.
  void _svuotaRecenti() {
    final prima = _recenti;
    void metti(Iterable<String> percorsi) {
      setState(() => _recenti = percorsi.take(_maxRecenti).toList());
      _salvaUi();
    }

    metti(const []);
    // Quelle aperte nel frattempo restano in cima.
    _mostraAnnullabile('Recenti svuotati.', () => metti({..._recenti, ...prima}));
  }

  /// Ultime sessioni aperte, in cima all'albero: clic seleziona, doppio clic o ▶ riapre.
  Widget _sezioneRecenti() {
    if (_archivio == null) return const SizedBox.shrink();
    final perPercorso = {for (final v in _voci) v.percorso: v};
    final voci = [for (final p in _recenti) ?perPercorso[p]];
    if (voci.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Osf.bordo)),
      ),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('mostra-recenti'),
            onTap: () {
              setState(() => _mostraRecenti = !_mostraRecenti);
              _salvaUi();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 2, 2),
              child: Row(
                children: [
                  Icon(_mostraRecenti ? Icons.expand_more : Icons.chevron_right, size: 14, color: Osf.tenue),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'RECENTI · ${voci.length}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.8,
                        color: Osf.tenue,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('svuota-recenti'),
                    iconSize: 14,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 22, height: 18),
                    icon: const Icon(Icons.close),
                    tooltip: 'Svuota i recenti',
                    onPressed: _svuotaRecenti,
                  ),
                ],
              ),
            ),
          ),
          if (_mostraRecenti)
            for (final v in voci)
              Listener(
                onPointerDown: (_) {
                  if (_selezionata?.percorso != v.percorso) setState(() => _selezionata = v);
                },
                child: Material(
                  color: _selezionata?.percorso == v.percorso ? Osf.selezione : Colors.transparent,
                  child: InkWell(
                    key: Key('recente:${v.percorso}'),
                    hoverColor: Osf.hover,
                    onTap: () => _vaiAlleSchedeDi(v),
                    onDoubleTap: () => _apri(v),
                    onSecondaryTapUp: (e) => _menuSessione(v, e.globalPosition),
                    child: SizedBox(
                      height: altezzaRigaElenco(),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 26, right: 2),
                        child: Row(
                          children: [
                            Icon(
                              iconaProtocollo(v.protocollo),
                              size: 15,
                              color: disattivata(v) ? Osf.disattivato : coloreProtocollo(v.protocollo),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                v.nome,
                                overflow: TextOverflow.ellipsis,
                                style: stileCarattere(caratteri.value.elenco).copyWith(
                                  height: 1.1,
                                  color: disattivata(v) ? Osf.disattivato : const Color(0xFFCDD3DE),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                v.percorso.contains('/') ? v.percorso.substring(0, v.percorso.lastIndexOf('/')) : '',
                                overflow: TextOverflow.ellipsis,
                                style: stileCarattere(caratteri.value.elenco)
                                    .copyWith(fontSize: caratteri.value.elenco.dimensione - 2, color: Osf.tenue),
                              ),
                            ),
                            IconButton(
                              key: Key('riapri:${v.percorso}'),
                              iconSize: 15,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(width: 22, height: 20),
                              icon: const Icon(Icons.play_arrow_rounded, color: Osf.verde),
                              tooltip: disattivata(v) ? 'Host disattivato' : 'Riapri (o doppio clic)',
                              onPressed: disattivata(v) ? null : () => _apri(v),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _pannelloProprieta() {
    return ColoredBox(
      color: Osf.pannello,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _intestazione(
            'Proprietà',
            fisso: _fissoProprieta,
            onFissa: () => _fissoProprieta = !_fissoProprieta,
            chiave: const Key('fissa-proprieta'),
          ),
          Expanded(child: _dettaglio()),
          if (_archivio case final a?)
            if (a.annullabile() case final cosa?)
              Tooltip(
                message: 'Annulla: $cosa',
                child: TextButton.icon(
                  key: const Key('annulla-modifica'),
                  onPressed: () => _annullaModifica(a),
                  icon: const Icon(Icons.undo, size: 16),
                  label: Text('Annulla: $cosa', overflow: TextOverflow.ellipsis),
                ),
              ),
        ],
      ),
    );
  }

  Widget _barraComandi() => BarraComandi(
    key: _chiaveComandi,
    insieme: switch (_schedaAttiva) {
      final s? => _insiemeDi(s),
      null => null,
    },
    comandi: _comandiInVista,
    motivo: switch (_schedaAttiva) {
      final s? when s.bloccata => 'Sessione bloccata',
      null => 'Nessuna scheda attiva',
      _ => null,
    },
    scorciatoie: _tastiComandi,
    onInsieme: _menuInsieme,
    onComando: _mandaComando,
    onMenu: _menuComando,
    onNuovo: _nuovoComando,
    fissa: _fissoComandi,
    onFissa: () {
      setState(() {
        _fissoComandi = !_fissoComandi;
        _mostraComandi = true;
      });
      _salvaUi();
    },
    onCrea: _insiemi.isEmpty ? _primoInsieme : null,
    onImporta: _archivio == null ? null : () => _importaComandi(_archivio!),
  );

  /// `sotto` con la barra dei Quick Commands. Non fissata sta sopra, così i terminali non cambiano misura.
  List<Widget> _conComandi(Widget sotto) => [
    Expanded(
      child: Stack(
        children: [
          Positioned.fill(child: sotto),
          if (_barraComandiInVista && !_fissoComandi)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: PannelloSopra(richiusura: _richiusura, child: _barraComandi()),
            ),
        ],
      ),
    ),
    if (_barraComandiInVista && _fissoComandi) _barraComandi(),
  ];

  /// Centro: schede delle sessioni aperte, oppure un invito ad aprirne una.
  Widget _centro() {
    final conAree = _mostraAree || _aree.length > 1;
    if (_tutte.isEmpty && !conAree) {
      return Column(
        children: _conComandi(
          ColoredBox(
            color: Osf.centro,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.terminal, size: 40, color: Osf.bordoMenu),
                  const SizedBox(height: 12),
                  Text(
                    _archivio == null
                        ? 'Importa le sessioni di Xshell per iniziare'
                        : 'Doppio clic su una sessione per aprirla in una scheda',
                    style: const TextStyle(color: Osf.tenue),
                  ),
                  if (_archivio == null) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('importa'),
                      onPressed: _importaSessioni,
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('Importa da Xshell'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Column(
      children: [
        if (_intero != SchermoIntero.sessione) ...[
          if (conAree)
            SelettoreAree(
              aree: [
                for (final a in _aree)
                  (
                    nome: a.nome,
                    schede: a.schede.length,
                    attiva: a == _area,
                    caduta: a.schede.any((s) => s.caduta),
                    bloccata: a.schede.isNotEmpty && a.schede.every((s) => s.bloccata),
                    completo: a.schede.any(_completoAi),
                  ),
              ],
              onScegli: (i) => _vaiAArea(_aree[i]),
              onMenu: (i, dove) => _menuArea(_aree[i], dove),
              onNuova: _nuovaArea,
              onRilascio: (chiave, i) {
                final s = _schede.where((s) => s.chiave == chiave).firstOrNull;
                if (s != null) _spostaInArea(s, _aree[i]);
              },
            ),
          if (_schede.isNotEmpty) _barraSchede(),
        ],
        // Anche a schermo intero: chi riceve si vede sempre.
        if (_diretta.attiva)
          BarraDiretta(
            nomi: [for (final s in _schedeInDiretta) s.titolo],
            inPausa: _direttaInPausa,
            compone: _staComponendo,
            onFerma: _fermaDiretta,
          ),
        ..._conComandi(
          VistaRiquadri(
            key: _chiaveVista,
            disposizione: _vista,
            minima: _minimaRiquadro,
            sessioni: {
              // Anche quelle delle altre aree, nascoste: smontarle chiuderebbe le connessioni.
              for (final sc in _tutte)
                sc.chiave: (
                  titolo: sc.titolo,
                  nome: sc.nome,
                  colore: _diretta.riceve(sc.chiave) && !_direttaInPausa ? Osf.errore : tinte[_coloreDi(sc)],
                  spenta: sc.spenta,
                  corpo: Stack(
                    fit: StackFit.expand,
                    children: [
                      FocusScope(node: sc.fuoco, child: _corpoScheda(sc)),
                      // Senza intestazione il segno sta sopra il terminale.
                      if (_intero == SchermoIntero.sessione && _collegataAi(sc))
                        Positioned(
                          top: 6,
                          right: 20,
                          child: SegnoAgente(
                            key: Key('intero-ai:${sc.titolo}'),
                            invio: _invioAi(sc),
                            senzaConferma: _senzaConferma(sc),
                            completo: _completoAi(sc),
                            onScollega: () => _scollegaAi(sc),
                          ),
                        ),
                    ],
                  ),
                  azioni: [
                    if (_collegataAi(sc))
                      Padding(
                        key: ValueKey((
                          'ai',
                          _invioAi(sc),
                          _completoAi(sc),
                          _senzaConferma(sc) != null,
                          _senzaConferma(sc)?.ora,
                        )),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Center(
                          child: SegnoAgente(
                            key: Key('riquadro-ai:${sc.titolo}'),
                            invio: _invioAi(sc),
                            senzaConferma: _senzaConferma(sc),
                            completo: _completoAi(sc),
                            onScollega: () => _scollegaAi(sc),
                          ),
                        ),
                      ),
                    if (_diretta.riceve(sc.chiave)) _segnoDiretta(Key('riquadro-in-diretta:${sc.titolo}')),
                    if (sc.haContenuto && !sc.bloccata)
                      pulsanteRiquadro(
                        Key('blocca:${sc.titolo}'),
                        Icons.lock_outline,
                        'Blocca sessione (Ctrl+Maiusc+L)',
                        () => _bloccaScheda(sc),
                      ),
                  ],
                ),
            },
            trascinabili: !_schedeBloccate,
            lampo: _lampo,
            aSchermoIntero: _intero == SchermoIntero.sessione ? _vista.attivo.scheda : null,
            vuoto: _riquadroVuoto,
            onAttiva: (r) => _cambiaVista(() => _vista.attivo = r),
            onTogli: (r) => _cambiaVista(() => r.scheda == null ? _vista.togli(r) : _vista.nascondi(r.scheda!)),
            onChiudi: (k) => _chiudiScheda(_schede.indexWhere((s) => s.chiave == k)),
            onSchermoIntero: (r) {
              _cambiaVista(() => _vista.attivo = r);
              _schermoIntero(SchermoIntero.sessione);
            },
            onRilascio: (scheda, su, lato) => _cambiaVista(() => _vista.sposta(scheda, su, lato)),
            onProporzioni: _salvaVista,
            onArea: (a) => _areaVista = a,
          ),
        ),
        if (_mostraComponi && _intero != SchermoIntero.sessione) ...[
          _Maniglia(
            key: const Key('maniglia-componi'),
            orizzontale: true,
            onTrascina: (dy) => setState(() => _altezzaComponi = (_altezzaComponi - dy).clamp(190, 600)),
            onFine: _salvaUi,
          ),
          ConstrainedBox(
            // Ai terminali resta sempre spazio, anche rimpicciolendo la finestra.
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
            child: SizedBox(
              height: _altezzaComponi,
              child: RiquadroComponi(
                composizione: _composizione,
                schede: _destinatari,
                attiva: _schedaAttiva?.chiave,
                area: _aree.length > 1 ? _area.nome : null,
                inDiretta: _diretta.attiva,
                onInvia: _inviaTesto,
                onDiretta: _avviaDiretta,
                onFermaDiretta: _fermaDiretta,
                onChiudi: _chiudiComponi,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _segnoDiretta(Key chiave) => Tooltip(
    message: _direttaInPausa ? 'Diretta in pausa' : 'Riceve ciò che digiti in diretta',
    child: Icon(Icons.keyboard, key: chiave, size: 15, color: _direttaInPausa ? Osf.tenue : Osf.errore),
  );

  /// Barra di stato: rapporto dell'ultimo import, apribile.
  Widget _barraStato() {
    final problemi = _rapporto.where((r) => !r.startsWith('importata:')).toList();
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: Osf.barra,
        border: Border(top: BorderSide(color: Osf.bordo)),
      ),
      child: Row(
        children: [
          if (_apertura case final testo?) ...[
            Flexible(
              child: Text(
                testo,
                key: const Key('stato-apertura'),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: Osf.testo),
              ),
            ),
            TextButton(
              key: const Key('ferma-apertura'),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 22),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => setState(() => _apertura = null),
              child: const Text('Ferma', style: TextStyle(fontSize: 11.5)),
            ),
            const SizedBox(width: 10),
          ],
          Text(
            _rapporto.isEmpty ? 'Pronto' : 'Rapporto import: ${_rapporto.length} file, ${problemi.length} da guardare',
            style: const TextStyle(fontSize: 11.5, color: Osf.tenue),
          ),
          const Spacer(),
          SpiaSincronia(_sincronia),
          if (_rapporto.isNotEmpty)
            TextButton(
              key: const Key('mostra-rapporto'),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 22),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: _mostraRapporto,
              child: const Text('Dettagli', style: TextStyle(fontSize: 11.5)),
            ),
        ],
      ),
    );
  }

  void _mostraRapporto() {
    showDialog<void>(
      context: context,
      builder: (ctx) => FinestraRidimensionabile(
        chiave: 'rapporto',
        larghezza: 660,
        altezza: 440,
        larghezzaMin: 420,
        altezzaMin: 300,
        titolo: Text('Rapporto import (${_rapporto.length} file)'),
        contenuto: ListView(
          children: [
            for (final r in _rapporto)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(r, style: const TextStyle(fontFamily: Osf.mono, fontSize: 12)),
              ),
          ],
        ),
        azioni: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
      ),
    );
  }

  Widget _albero() {
    if (_archivio == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Nessun archivio: importa le sessioni di Xshell da File › Importa, o comincia da File › Nuova cartella.',
          style: TextStyle(color: Osf.tenue),
        ),
      );
    }
    final voci = _visibili;
    final guide = _guide(voci);
    const margine = 4.0;
    Widget elenco(String? destinazione) => ListView.builder(
      // Richiuso e riaperto, l'albero torna dov'era.
      key: const PageStorageKey('albero'),
      controller: _scorriAlbero,
      padding: const EdgeInsets.symmetric(vertical: margine),
      itemCount: voci.length,
      itemExtent: altezzaRigaElenco(),
      itemBuilder: (context, i) {
        final v = voci[i];
        final aperta = _aperte.contains(v.percorso);
        return _RigaAlbero(
          key: Key('nodo:${v.percorso}'),
          voce: v,
          aperta: aperta,
          selezionata: _selezionata?.percorso == v.percorso,
          destinazione: v.id == destinazione,
          guide: guide[i],
          impostazioniProprie: v.cartella && v.proprieta.any((p) => p.locale && p.nome != proprietaStato),
          // La selezione (e quindi il pannello proprieta') segue subito il clic, anche quando il
          // clic e' il primo di un doppio clic che apre la sessione.
          onSeleziona: () {
            if (_selezionata?.percorso != v.percorso) setState(() => _selezionata = v);
          },
          onTap: () {
            // Un clic su una cartella chiusa la apre; per chiuderla si usa il quadratino.
            if (!v.cartella) return _vaiAlleSchedeDi(v);
            if (!aperta) _apriChiudi(v, apri: true);
          },
          onDoppioTap: v.cartella ? null : () => _apri(v),
          onEspandi: () => _apriChiudi(v),
          onApri: () => _apri(v),
          onMenu: (dove) => v.cartella ? _menuCartella(v, dove) : _menuSessione(v, dove),
          colore: tinte[_aspettoDi(v, 'colore')],
        );
      },
    );
    // Nello spazio vuoto; sulle righe vince il loro menu.
    return GestureDetector(
      key: const Key('sfondo-albero'),
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (e) => _menuSfondo(e.globalPosition),
      child: TrascinaSessioni(
        controllo: _trascina,
        scorri: _scorriAlbero,
        voci: voci,
        altezzaRiga: altezzaRigaElenco(),
        margine: margine,
        cartellaDi: _cartellaDi,
        chiusa: (c) => !_aperte.contains(c.percorso),
        onApri: (c) => _apriChiudi(c, apri: true),
        onRilascio: _rilasciaSessione,
        builder: (_, destinazione) => elenco(destinazione),
      ),
    );
  }

  /// Per ogni riga: quali livelli antenati proseguono sotto (linea verticale) e se il nodo e'
  /// l'ultimo tra i fratelli (la sua linea si ferma a meta').
  static List<_Guide> _guide(List<VoceAlbero> voci) {
    final ultimo = List.filled(voci.length, true);
    for (var i = 0; i < voci.length; i++) {
      final l = voci[i].livello;
      for (var j = i + 1; j < voci.length && voci[j].livello >= l; j++) {
        if (voci[j].livello == l) {
          ultimo[i] = false;
          break;
        }
      }
    }
    final prosegue = <bool>[];
    final out = <_Guide>[];
    for (var i = 0; i < voci.length; i++) {
      final l = voci[i].livello;
      prosegue.length = l;
      final figli = i + 1 < voci.length && voci[i + 1].livello > l;
      out.add(_Guide(List.unmodifiable(prosegue), ultimo[i], figli));
      prosegue.add(!ultimo[i]);
    }
    return out;
  }

  Widget _dettaglio() {
    final v = _selezionata;
    if (v == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('Seleziona una cartella o una sessione', style: TextStyle(color: Osf.tenue)),
      );
    }
    final archivio = _archivio;
    final righe = <({bool vuota, Widget riga})>[
      for (final r in _righeSelezione())
        if (conOriginale(r)) (vuota: datoVuoto(r), riga: _rigaDato(v, r)),
      for (final p in v.proprieta)
        if (!proprietaScheda.contains(p.nome)) (vuota: nonValorizzata(p), riga: _rigaProprieta(v, p)),
      if (archivio != null)
        (
          vuota: passiNonValorizzati(archivio, v),
          riga: SezionePassi(archivio: archivio, voce: v, onModifica: () => _modificaPassi(archivio, v)),
        ),
      // In fondo: prima cio' che riguarda la connessione.
      for (final p in v.proprieta)
        // Lo stato si vede solo quando è impostato o ereditato, mai tra le vuote.
        if (proprietaScheda.contains(p.nome) && (p.nome != proprietaStato || p.valore != null))
          (vuota: nonValorizzata(p), riga: _rigaProprieta(v, p)),
    ];
    final vuote = [
      for (final r in righe)
        if (r.vuota) r.riga,
    ];
    return ListView(
      key: const Key('pannello-proprieta'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Row(
            children: [
              Icon(
                v.cartella ? Icons.folder : iconaProtocollo(v.protocollo),
                size: 16,
                color: v.cartella ? Osf.cartella : coloreProtocollo(v.protocollo),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(v.percorso, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
        for (final r in righe)
          if (!r.vuota) r.riga,
        if (vuote.isNotEmpty) ...[
          VoceAltro(
            quante: vuote.length,
            aperta: _altroAperto,
            onPremi: () {
              setState(() => _altroAperto = !_altroAperto);
              _salvaUi();
            },
          ),
          if (_altroAperto)
            for (final r in vuote) Padding(padding: const EdgeInsets.only(left: 10), child: r),
        ],
      ],
    );
  }

  /// Host, utente e descrizione in cima alle proprieta': da dove arriva il valore e, se e' stato
  /// modificato a mano, quale sostituisce. Si modificano dal riepilogo sotto l'albero.
  Widget _rigaDato(VoceAlbero v, RigaRiepilogo r) {
    final d = r.dato!;
    final (String etichetta, Color colore, Color sfondo) = switch (d) {
      _ when r.valore.isEmpty && !modificatoAMano(r) => ('non impostato', Osf.attenuato, Osf.rialzato),
      _ when d.da == 'predefinito' => ('scritto nell\'app', Osf.attenuato, Osf.rialzato),
      _ when d.proprio => ('modificato a mano', Osf.sovrascritto, Osf.rialzato),
      _ when d.da == 'Xshell' => ('da Xshell', Osf.attenuato, Osf.rialzato),
      _ => ('dal ${d.da}', Osf.accento, Osf.bluSfondo),
    };
    return Container(
      key: Key('dato:${d.campo}'),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Osf.bordo)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(d.campo, style: const TextStyle(fontSize: 11.5, color: Osf.tenue)),
                const SizedBox(height: 2),
                Text(
                  r.valore.isEmpty ? 'vuoto' : r.valore,
                  key: Key('dato-valore:${d.campo}'),
                  style: TextStyle(
                    fontFamily: Osf.mono,
                    fontSize: 12.5,
                    color: r.valore.isEmpty ? Osf.tenue : Osf.testo,
                  ),
                ),
                const SizedBox(height: 4),
                Etichetta(etichetta, key: Key('dato-origine:${d.campo}'), colore: colore, sfondo: sfondo),
                if (modificatoAMano(r))
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'al posto di ${d.sotto.isEmpty ? 'un valore vuoto' : '«${d.sotto}»'}, ${provenienza(d)}',
                      key: Key('dato-sotto:${d.campo}'),
                      style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
                    ),
                  ),
              ],
            ),
          ),
          if (d.proprio)
            IconButton(
              key: Key('dato-ripristina:${d.campo}'),
              iconSize: 16,
              icon: const Icon(Icons.undo),
              tooltip: ripristino(d),
              onPressed: () {
                final errore = _modificaDato(v, d.campo, null);
                if (errore != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errore)));
              },
            ),
        ],
      ),
    );
  }

  /// Riga del pannello proprieta': nome, valore e origine (locale, ereditato, predefinito).
  Widget _rigaProprieta(VoceAlbero v, ValoreRisolto p) {
    final nonApplicabile = p.origine == 'non applicabile';
    final (String etichetta, Color colore, Color sfondo) = switch (p) {
      _ when p.locale => ('locale', Osf.verde, Osf.verdeSfondo),
      _ when nonApplicabile => ('non applicabile', Osf.tenue, Osf.rialzato),
      _ when p.origine == 'predefinito' => ('predefinito', Osf.attenuato, Osf.rialzato),
      _ => ('da ${p.origine}', Osf.accento, Osf.bluSfondo),
    };
    return Container(
      key: Key('prop:${v.percorso}:${p.nome}'),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Osf.bordo)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.nome, style: const TextStyle(fontSize: 11.5, color: Osf.tenue)),
                const SizedBox(height: 2),
                Text(
                  testoValore(p),
                  key: Key('valore:${v.percorso}:${p.nome}'),
                  style: TextStyle(fontFamily: Osf.mono, fontSize: 12.5, color: nonApplicabile ? Osf.tenue : Osf.testo),
                ),
                if (p.nome == 'profilo')
                  if (_noti[p.valore] case final profilo?)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          Icon(iconaMetodo(profilo.metodo), size: 13, color: Osf.attenuato),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              descriviProfilo(profilo),
                              key: Key('accesso:${v.percorso}'),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: profilo.manca.isEmpty ? Osf.attenuato : Osf.sovrascritto,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                if (p.nome == 'profilo')
                  if (_originePassword case final origine?)
                    Text(
                      origine,
                      key: Key('origine-password:${v.percorso}'),
                      style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
                    ),
                const SizedBox(height: 4),
                Etichetta(etichetta, key: Key('origine:${v.percorso}:${p.nome}'), colore: colore, sfondo: sfondo),
              ],
            ),
          ),
          if (!nonApplicabile)
            IconButton(
              key: Key('modifica:${p.nome}'),
              iconSize: 16,
              icon: const Icon(Icons.edit_outlined),
              tooltip: p.nome != proprietaStato
                  ? 'Modifica con anteprima'
                  : (disattivata(v) ? 'Attiva host' : 'Disattiva host'),
              onPressed: () => _modifica(v, p.nome),
            ),
        ],
      ),
    );
  }
}

/// Come aprire una sessione dal menu del tasto destro.
enum _Apertura { normale, altre, senzaPassi, file }

class _Guide {
  const _Guide(this.antenati, this.ultimo, this.figli);

  /// Per ogni livello sopra il nodo: true se la linea verticale prosegue.
  final List<bool> antenati;
  final bool ultimo;

  /// Cartella aperta con figli visibili: la linea scende verso il primo figlio.
  final bool figli;
}

/// Riga dell'albero compatta, stile Xshell: linee guida, quadratino +/-, icona, nome.
class _RigaAlbero extends StatefulWidget {
  const _RigaAlbero({
    super.key,
    required this.voce,
    required this.aperta,
    required this.selezionata,
    required this.destinazione,
    required this.guide,
    required this.impostazioniProprie,
    required this.onSeleziona,
    required this.onTap,
    required this.onDoppioTap,
    required this.onEspandi,
    required this.onApri,
    required this.onMenu,
    this.colore,
  });

  static const passo = 16.0;

  final VoceAlbero voce;
  final bool aperta;
  final bool selezionata;

  /// La sessione trascinata finirebbe in questa cartella.
  final bool destinazione;
  final _Guide guide;
  final bool impostazioniProprie;
  final VoidCallback onSeleziona;
  final VoidCallback onTap;
  final VoidCallback? onDoppioTap;
  final VoidCallback onEspandi;
  final VoidCallback onApri;
  final ValueChanged<Offset> onMenu;

  /// Colore delle sue schede (R13), mostrato con un punto.
  final Color? colore;

  @override
  State<_RigaAlbero> createState() => _RigaAlberoState();
}

class _RigaAlberoState extends State<_RigaAlbero> {
  bool _sopra = false;

  @override
  Widget build(BuildContext context) {
    final v = widget.voce;
    final livello = v.livello;
    final rientro = 4 + _RigaAlbero.passo * (livello + 1);
    final spenta = disattivata(v);
    final Widget icona = v.cartella
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                widget.aperta ? Icons.folder_open : Icons.folder,
                size: 16,
                color: spenta ? Osf.disattivato : Osf.cartella,
              ),
              if (widget.impostazioniProprie)
                const Positioned(right: -3, bottom: -2, child: Icon(Icons.settings, size: 10, color: Osf.accento)),
            ],
          )
        : Icon(
            iconaProtocollo(v.protocollo),
            size: 15,
            color: spenta ? Osf.disattivato : coloreProtocollo(v.protocollo),
          );
    // Listener: la pressione seleziona subito, senza passare dall'arena dei gesti (che con il
    // doppio clic ritarda il tocco singolo di 300 ms).
    return Listener(
      onPointerDown: (_) => widget.onSeleziona(),
      child: MouseRegion(
        onEnter: (_) => setState(() => _sopra = true),
        onExit: (_) => setState(() => _sopra = false),
        child: Material(
          color: widget.selezionata ? Osf.selezione : Colors.transparent,
          shape: widget.destinazione
              ? RoundedRectangleBorder(
                  side: const BorderSide(color: Osf.accento, width: 1.5),
                  borderRadius: BorderRadius.circular(3),
                )
              : null,
          child: InkWell(
            hoverColor: Osf.hover,
            onTap: widget.onTap,
            onDoubleTap: widget.onDoppioTap,
            onSecondaryTapUp: (e) => widget.onMenu(e.globalPosition),
            child: Stack(
              children: [
                Positioned.fill(child: CustomPaint(painter: _PittoreGuide(widget.guide, livello))),
                if (v.cartella)
                  Positioned(
                    left: 4 + _RigaAlbero.passo * livello,
                    top: 0,
                    width: _RigaAlbero.passo,
                    height: altezzaRigaElenco(),
                    child: GestureDetector(
                      key: Key('espandi:${v.percorso}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onEspandi,
                      child: Center(child: _Quadratino(aperta: widget.aperta)),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(left: rientro + 2, right: 2),
                  child: Row(
                    children: [
                      icona,
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          v.nome,
                          overflow: TextOverflow.ellipsis,
                          style: stileCarattere(caratteri.value.elenco).copyWith(
                            height: 1.1,
                            color: spenta
                                ? Osf.disattivato
                                : (widget.selezionata ? Osf.testo : const Color(0xFFCDD3DE)),
                          ),
                        ),
                      ),
                      if (widget.colore case final c?)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(Icons.circle, key: Key('colore-nodo:${v.percorso}'), size: 8, color: c),
                        ),
                      if (spenta)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Tooltip(
                            message: v.cartella ? 'Cartella disattivata' : 'Host disattivato: non si collega',
                            child: Icon(
                              Icons.block,
                              key: Key('disattivato:${v.percorso}'),
                              size: 12,
                              color: Osf.disattivato,
                            ),
                          ),
                        ),
                      if (!v.cartella && !spenta && (_sopra || widget.selezionata))
                        IconButton(
                          key: Key('apri:${v.percorso}'),
                          iconSize: 15,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 22, height: 20),
                          icon: const Icon(Icons.play_arrow_rounded, color: Osf.verde),
                          tooltip: 'Apri sessione (o doppio clic)',
                          onPressed: widget.onApri,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Quadratino +/- per espandere o comprimere una cartella.
class _Quadratino extends StatelessWidget {
  const _Quadratino({required this.aperta});

  final bool aperta;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: Osf.pannello,
        border: Border.all(color: Osf.tenue, width: 1),
      ),
      child: CustomPaint(painter: _PittoreSegno(aperta)),
    );
  }
}

class _PittoreSegno extends CustomPainter {
  _PittoreSegno(this.aperta);
  final bool aperta;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Osf.testo
      ..strokeWidth = 1;
    final c = size.center(Offset.zero);
    canvas.drawLine(Offset(1.5, c.dy), Offset(size.width - 1.5, c.dy), p);
    if (!aperta) canvas.drawLine(Offset(c.dx, 1.5), Offset(c.dx, size.height - 1.5), p);
  }

  @override
  bool shouldRepaint(_PittoreSegno old) => old.aperta != aperta;
}

/// Linee guida punteggiate dell'albero.
class _PittoreGuide extends CustomPainter {
  _PittoreGuide(this.guide, this.livello);
  final _Guide guide;
  final int livello;

  static final _penna = Paint()
    ..color = Osf.bordoMenu
    ..strokeWidth = 1;

  void _verticale(Canvas c, double x, double y0, double y1) {
    for (var y = y0; y < y1; y += 2) {
      c.drawLine(Offset(x, y), Offset(x, y + 1), _penna);
    }
  }

  void _orizzontale(Canvas c, double x0, double x1, double y) {
    for (var x = x0; x < x1; x += 2) {
      c.drawLine(Offset(x, y), Offset(x + 1, y), _penna);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    double colonna(int l) => (4 + _RigaAlbero.passo * l + _RigaAlbero.passo / 2).floorToDouble() + 0.5;
    for (var l = 0; l < guide.antenati.length; l++) {
      if (guide.antenati[l]) _verticale(canvas, colonna(l), 0, size.height);
    }
    final x = colonna(livello);
    final meta = (size.height / 2).floorToDouble() + 0.5;
    _verticale(canvas, x, 0, guide.ultimo ? meta : size.height);
    _orizzontale(canvas, x, x + _RigaAlbero.passo / 2 + 2, meta);
    if (guide.figli) _verticale(canvas, colonna(livello + 1), meta + 6, size.height);
  }

  @override
  bool shouldRepaint(_PittoreGuide old) => old.guide != guide || old.livello != livello;
}

/// Maniglia per ridimensionare un pannello trascinandola: verticale tra due pannelli affiancati,
/// orizzontale tra due pannelli uno sopra l'altro.
class _Maniglia extends StatefulWidget {
  const _Maniglia({super.key, required this.onTrascina, required this.onFine, this.orizzontale = false});

  final bool orizzontale;

  final ValueChanged<double> onTrascina;
  final VoidCallback onFine;

  @override
  State<_Maniglia> createState() => _ManigliaState();
}

class _ManigliaState extends State<_Maniglia> {
  bool _sopra = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.orizzontale ? SystemMouseCursors.resizeRow : SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _sopra = true),
      onExit: (_) => setState(() => _sopra = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: widget.orizzontale ? null : (d) => widget.onTrascina(d.delta.dx),
        onHorizontalDragEnd: widget.orizzontale ? null : (_) => widget.onFine(),
        onVerticalDragUpdate: widget.orizzontale ? (d) => widget.onTrascina(d.delta.dy) : null,
        onVerticalDragEnd: widget.orizzontale ? (_) => widget.onFine() : null,
        child: Container(
          width: widget.orizzontale ? null : 5,
          height: widget.orizzontale ? 5 : null,
          color: Osf.sfondo,
          alignment: Alignment.center,
          child: Container(
            width: widget.orizzontale ? null : (_sopra ? 3 : 1),
            height: widget.orizzontale ? (_sopra ? 3 : 1) : null,
            color: _sopra ? Osf.focus : Osf.bordo,
          ),
        ),
      ),
    );
  }
}

/// Un'area di lavoro: schede, riquadri e gruppi compressi suoi.
class _Area {
  _Area(this.nome);

  String nome;
  final List<_Scheda> schede = [];
  Disposizione vista = Disposizione();

  /// Gruppi nascosti, con i riquadri che avevano e quello attivo, se era loro: riaprendoli tornano dov'erano.
  final Map<String, ({List<String> riquadri, String? attiva})> compressi = {};

  /// Disposizione da riaprire a richiesta: percorsi delle sessioni e proporzioni, in `ui.json`.
  Map<String, dynamic>? ultimaVista;

  /// Nome, colore e gruppo propri delle schede di `ultimaVista`, nello stesso ordine.
  List<Map<String, dynamic>> ultimiAspetti = const [];

  void togli(_Scheda s) {
    schede.remove(s);
    vista.chiusa(s.chiave);
  }
}

class _Scheda {
  _Scheda(
    this.chiave,
    this.titolo,
    this.protocollo,
    this.corpo,
    this.percorso,
    this.registratore,
    this.connessa,
    this.chiusa,
    this.inCopia,
    this.fileDiSsh,
  );

  final ValueNotifier<bool> connessa;

  /// La scheda o l'app sono bloccate: lo ascolta la pagina, che ferma l'input.
  final ValueNotifier<bool> chiusa;

  /// Sta copiando file (SFTP): chiudendola si ferma a metà.
  final ValueNotifier<bool> inCopia;

  /// Mostra i file di una sessione che nell'albero è SSH.
  final bool fileDiSsh;

  /// Si è collegata almeno una volta: c'è qualcosa da coprire, anche se la connessione è caduta.
  bool haContenuto = false;

  /// Da mostrare in grigio: caduta, chiusa o mai riuscita. Il primo collegamento in corso non conta;
  /// un nuovo tentativo sì, finché non riesce.
  bool get spenta => !connessa.value && (haContenuto || !(registratore?.inAvvio.value ?? false));

  /// Bloccata con una password (R15), e se ne ha una temporanea.
  bool bloccata = false;
  bool conTemporanea = false;

  /// Agente AI (R17) collegato o scollegato solo qui; `null` = come dicono albero e consenso globale.
  bool? ai;

  /// Cosa ci può scrivere: si decide solo qui, scheda per scheda, e finisce con lei.
  InvioMcp get invioAi => _invioAi;
  InvioMcp _invioAi = InvioMcp.no;
  set invioAi(InvioMcp i) {
    _invioAi = i;
    senzaConferma = null;
    completoAi = false;
  }

  /// L'utente ha sospeso le conferme.
  SenzaConferma? senzaConferma;

  /// Controllo completo: un agente non chiede mai. Tolto, si torna a confermare i comandi a rischio.
  bool completoAi = false;

  /// Blocco o disconnessione: resta solo la sospensione senza scadenza.
  void fineSenzaConferma() {
    completoAi = false;
    if (senzaConferma?.aTempo ?? false) senzaConferma = null;
  }

  /// Ordine dell'ultimo uso: il numero più alto è la scheda usata per ultima.
  int usata = 0;

  /// La connessione e' caduta mentre la sua area era nascosta.
  bool caduta = false;

  /// Ogni scheda ha il suo ambito: cambiando scheda la tastiera passa a quella in primo piano.
  final FocusScopeNode fuoco = FocusScopeNode(debugLabel: 'scheda');

  final ComandiRegistrazione? registratore;

  /// Comandi del terminale, solo per le schede SSH.
  ComandiTerminale? get comandi => switch (registratore) {
    final ComandiTerminale t => t,
    _ => null,
  };
  final String chiave;

  /// Nome mostrato, diverso per ogni scheda aperta.
  String titolo;

  /// Nome, colore e gruppo solo di questa scheda: `null` = quelli della sessione, `''` = nessuno.
  String? nome;
  String? colore;
  String? gruppo;

  /// Messa in quest'area a mano: non segue quella della sua sessione. Si ricorda con la disposizione.
  bool areaPropria = false;

  /// Dove stava quando la sua sessione non aveva ancora un'area: «Annulla» ce la riporta.
  _Area? areaLibera;

  /// Insieme di Quick Commands solo di questa scheda; non si ricorda.
  String? insieme;

  /// Minuti di inattività solo di questa scheda, 0 = mai; `null` = come la sessione. Non si ricorda.
  int? minuti;
  final String protocollo;
  final Widget corpo;

  /// Percorso della sessione nell'albero; segue i cambi di nome.
  String percorso;
}

/// Cio' che il tasto destro sull'albero fa a cartelle e sessioni.
enum _Struttura {
  nuovaSessione('Nuova sessione...'),
  nuovaCartella('Nuova cartella...'),
  duplica('Duplica'),
  rinomina('Rinomina...'),
  sposta('Sposta in...'),
  archivia('Archivia'),
  elimina('Elimina...'),
  attiva('Attiva host'),
  disattiva('Disattiva host');

  const _Struttura(this.testo);
  final String testo;
}

class _Scelta {
  const _Scelta(this.valore);
  final String? valore;
}
