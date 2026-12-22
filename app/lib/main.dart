// OpenSessionForge, verso la 0.1 Windows.
// All'avvio carica l'archivio locale (%APPDATA%\OpenSessionForge\archivio.json); l'import di una
// cartella Sessions di Xshell 8 passa da un'anteprima con i conteggi e si salva solo dopo conferma.
// L'albero mostra i valori risolti dal core Rust e permette modifiche con anteprima e conferma.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/desktop_rdp.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/scelta_profilo.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/vault.dart';

/// Percorso del laboratorio sintetico, relativo alla cartella `app/` da cui si lancia
/// `flutter run`: proposto solo se la cartella Sessions di Xshell non esiste.
const percorsoLab = '../lab/xshell8-sintetico/Sessions';

/// Archivio alternativo (solo prove), da --dart-define=OSF_ARCHIVIO=...
const archivioDaAmbiente = String.fromEnvironment('OSF_ARCHIVIO');

Future<void> main() async {
  await RustLib.init();
  runApp(const OsfApp());
}

/// Chiude l'app. Sostituibile nelle prove.
Future<void> Function() esciApp = () => ServicesBinding.instance.exitApplication(AppExitType.required);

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
      debugShowCheckedModeBanner: false,
      theme: temaOsf(),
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

  /// Profili per nome, per mostrarne utente e tipo di accesso nelle proprietà.
  Map<String, ProfiloAuth> _noti = const {};
  List<String> _rapporto = const [];
  String? _errore;
  VoceAlbero? _selezionata;

  /// Cartelle aperte nell'albero, ricordate in `ui.json` accanto all'archivio.
  Set<String> _aperte = {};

  /// Schede delle sessioni aperte e indice di quella in primo piano.
  final List<_Scheda> _schede = [];
  int _attiva = 0;

  /// Ultime sessioni aperte (percorsi, la piu' recente prima), ricordate in `ui.json`.
  List<String> _recenti = [];
  bool _mostraRecenti = true;
  static const _maxRecenti = 10;

  /// Pannelli laterali (mostrati e larghezze), ricordati in `ui.json`.
  bool _mostraAlbero = true;

  /// Opzione: chiusa l'ultima scheda si chiude anche l'app.
  bool _chiudiConUltima = false;

  /// Opzione: effetto del doppio clic su una scheda.
  DoppioClic _doppioClic = DoppioClic.chiedi;

  /// Ultimo clic su una scheda. Il doppio clic si riconosce qui e non con `onDoubleTap`, che
  /// ritarderebbe ogni cambio di scheda in attesa del secondo clic.
  (_Scheda, Duration)? _ultimoClic;

  /// Istante del sistema in cui si e' premuto il mouse: se l'app e' lenta a ridisegnare, due clic
  /// ravvicinati restano ravvicinati.
  Duration _premuto = Duration.zero;
  late final AppLifecycleListener _cicloVita;
  bool _mostraProprieta = true;
  double _larghezzaAlbero = 300;
  double _larghezzaProprieta = 340;
  int _contatore = 0;

  /// Apre la sessione in una nuova scheda (doppio clic o pulsante nell'albero).
  /// Con `altre` chiede subito tutte le credenziali, anche se il profilo basterebbe.
  void _apri(VoceAlbero v, {bool altre = false}) {
    final a = _archivio;
    if (a == null || v.cartella) return;
    final DatiConnessione d;
    try {
      d = a.connessione(percorso: v.percorso, archivio: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore('$e');
      return;
    }
    if (d.host.isEmpty) {
      _mostraErrore('${v.percorso}: host mancante');
      return;
    }
    DatiConnessione rileggi() {
      try {
        return _archivio!.connessione(percorso: v.percorso, archivio: widget.percorsoArchivio);
      } catch (_) {
        return d; // la sessione non c'e' piu' nell'albero: valgono i dati dell'apertura
      }
    }

    final id = 'scheda-${_contatore++}';
    final comandi = d.protocollo == 'SSH' ? ComandiTerminale() : null;
    final connessa = ValueNotifier(false);
    // Menu e pallino di registrazione seguono lo stato della scheda.
    void aggiornaMenu() {
      if (mounted) setState(() {});
    }

    connessa.addListener(aggiornaMenu);
    comandi?.registrazione.addListener(aggiornaMenu);
    final Widget corpo = switch (d.protocollo) {
      'SSH' => PaginaTerminale(
        dati: d,
        archivio: widget.percorsoArchivio,
        rileggi: rileggi,
        altre: altre,
        comandi: comandi,
        connessa: connessa,
        onTerminata: () {
          final i = _schede.indexWhere((s) => s.chiave == id);
          if (mounted && i >= 0) _chiudiScheda(i);
        },
      ),
      'RDP' => PaginaDesktopRdp(
        dati: d,
        archivio: widget.percorsoArchivio,
        rileggi: rileggi,
        altre: altre,
        connessa: connessa,
      ),
      _ => Center(child: Text('Protocollo ${d.protocollo} non ancora supportato')),
    };
    // Stessa sessione aperta piu' volte: titoli (e chiavi) distinti, "nome (2)", "nome (3)"...
    var titolo = d.nome;
    for (var n = 2; _schede.any((s) => s.titolo == titolo); n++) {
      titolo = '${d.nome} ($n)';
    }
    setState(() {
      _schede.add(_Scheda(id, titolo, d.protocollo, corpo, v.percorso, comandi, connessa));
      _recenti
        ..remove(v.percorso)
        ..insert(0, v.percorso);
      if (_recenti.length > _maxRecenti) _recenti = _recenti.sublist(0, _maxRecenti);
      _selezionata = v;
      _attiva = _schede.length - 1;
    });
    _tastieraAllaScheda();
    _salvaUi();
  }

  /// Menu del tasto destro su una sessione.
  Future<void> _menuSessione(VoceAlbero v, Offset dove) async {
    final schermo = Offset.zero & MediaQuery.of(context).size;
    final altre = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, schermo),
      items: const [
        PopupMenuItem(value: false, child: Text('Connetti')),
        PopupMenuItem(key: Key('menu:altre'), value: true, child: Text('Connetti con altre credenziali...')),
      ],
    );
    if (altre != null && mounted) _apri(v, altre: altre);
  }

  /// Avvia la registrazione dell'output di una scheda SSH, o la ferma se e' in corso.
  Future<void> _registraOutput(_Scheda s) async {
    final c = s.comandi;
    if (c == null) return;
    final attuale = c.registrazione.value;
    if (attuale != null) {
      c.fermaRegistrazione?.call();
      _mostraErrore('Registrazione salvata in $attuale');
      return;
    }
    try {
      final dove = await getSaveLocation(suggestedName: nomeRegistrazione(s.titolo, DateTime.now()));
      // Nel frattempo la scheda puo' essersi chiusa o scollegata.
      if (dove == null || !mounted || !_schede.contains(s) || !s.connessa.value) return;
      c.registra?.call(dove.path);
      _mostraErrore('Registrazione avviata. Il file è in chiaro e può contenere dati sensibili: ${dove.path}');
    } catch (e) {
      if (mounted) _mostraErrore('Registrazione non avviata: $e');
    }
    _tastieraAllaScheda();
  }

  VoceMenu _voceRegistra(_Scheda? s) {
    final inCorso = s?.comandi?.registrazione.value != null;
    final possibile = s != null && s.comandi != null && s.connessa.value;
    return VoceMenu(
      inCorso ? 'Ferma registrazione' : (s?.protocollo == 'RDP' ? 'Registra output (solo SSH)' : 'Registra output...'),
      id: 'registra',
      azione: possibile ? () => _registraOutput(s) : null,
    );
  }

  /// Menu del tasto destro su una scheda.
  Future<void> _menuScheda(_Scheda s, Offset dove) => _mostraVoci(s, dove, [
    _voceRegistra(s),
    VoceMenu('Duplica', azione: () => _duplicaScheda(s)),
    VoceMenu('Chiudi', azione: () => _chiudiScheda(_schede.indexOf(s))),
    VoceMenu('Chiudi le altre', azione: _schede.length < 2 ? null : () => _chiudiSchede([..._schede]..remove(s))),
    VoceMenu('Chiudi tutte', azione: () => _chiudiSchede([..._schede])),
  ]);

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
        _mostraVoci(s, dove, [
          VoceMenu('Duplica', azione: () => _duplicaScheda(s)),
          VoceMenu('Chiudi', azione: chiudi),
        ]);
    }
  }

  /// Menu a comparsa su una scheda; la scelta vale solo se la scheda e' ancora aperta.
  Future<void> _mostraVoci(_Scheda s, Offset dove, List<VoceMenu> voci) async {
    final scelta = await showMenu<VoceMenu>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        for (final v in voci)
          PopupMenuItem(
            key: Key('scheda-menu:${v.id ?? v.testo}'),
            value: v,
            enabled: v.azione != null,
            child: Text(v.testo),
          ),
      ],
    );
    if (scelta != null && mounted && _schede.contains(s)) scelta.azione?.call();
  }

  /// Chiude l'app dopo aver chiuso i file delle registrazioni in corso.
  void _esci() {
    _fermaRegistrazioni();
    esciApp();
  }

  void _fermaRegistrazioni() {
    for (final s in _schede) {
      s.comandi?.fermaRegistrazione?.call();
    }
  }

  void _chiudiScheda(int i) {
    final chiusa = _schede[i];
    setState(() {
      _schede.removeAt(i);
      if (_attiva > i || _attiva >= _schede.length) _attiva--;
      if (_attiva < 0) _attiva = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => chiusa.fuoco.dispose());
    if (_schede.isEmpty) {
      if (_chiudiConUltima) esciApp();
    } else {
      _attiva == i || i == _schede.length ? _vaiAScheda(_attiva) : _tastieraAllaScheda();
    }
  }

  /// Chiude più schede insieme; se qualcuna è collegata chiede prima conferma.
  Future<void> _chiudiSchede(List<_Scheda> daChiudere) async {
    final attive = daChiudere.where((s) => s.connessa.value).length;
    if (attive > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => FinestraRidimensionabile(
          chiave: 'chiudi-schede',
          larghezza: 420,
          altezza: 200,
          altezzaMin: 180,
          titolo: Text('Chiudere ${daChiudere.length == 1 ? '1 scheda' : '${daChiudere.length} schede'}?'),
          contenuto: Text(
            attive == 1
                ? 'Una connessione è attiva e verrà chiusa.'
                : '$attive connessioni sono attive e verranno chiuse.',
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
    // Durante la conferma una scheda può essersi chiusa da sola: si parte da quelle rimaste.
    final chiuse = daChiudere.where(_schede.contains).toList();
    final inPrimoPiano = _schede.isEmpty ? null : _schede[_attiva];
    setState(() {
      _schede.removeWhere(chiuse.contains);
      final i = inPrimoPiano == null ? -1 : _schede.indexOf(inPrimoPiano);
      _attiva = i < 0 ? 0 : i;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final s in chiuse) {
        s.fuoco.dispose();
      }
    });
    if (_schede.isNotEmpty) {
      // Se quella in primo piano è fra le chiuse, le proprietà passano alla nuova.
      chiuse.contains(inPrimoPiano) ? _vaiAScheda(_attiva) : _tastieraAllaScheda();
    } else if (chiuse.isNotEmpty && _chiudiConUltima) {
      esciApp();
    }
  }

  /// Porta in primo piano una scheda: il pannello proprietà mostra la sua sessione.
  void _vaiAScheda(int i) {
    if (_schede.isEmpty) return;
    setState(() {
      _attiva = i % _schede.length;
      for (final v in _voci) {
        if (v.percorso == _schede[_attiva].percorso) _selezionata = v;
      }
    });
    _tastieraAllaScheda();
  }

  /// Dopo il layout, la tastiera va alla scheda in primo piano: senza, continuerebbe a scrivere
  /// in quella di prima.
  void _tastieraAllaScheda() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _schede.isNotEmpty && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _schede[_attiva].fuoco.requestFocus();
    }
  });

  void _duplicaScheda([_Scheda? s]) {
    final percorso = (s ?? _schede[_attiva]).percorso;
    for (final v in _voci) {
      if (v.percorso == percorso) return _apri(v);
    }
    _mostraErrore('Sessione non più presente nell\'albero: non si può duplicare.');
  }

  void _apriPagina(Widget pagina) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => pagina));

  Future<void> _opzioni() async {
    final scelta = await chiediOpzioni(context, (chiudiConUltima: _chiudiConUltima, doppioClic: _doppioClic));
    if (scelta == null || !mounted) return;
    setState(() {
      _chiudiConUltima = scelta.chiudiConUltima;
      _doppioClic = scelta.doppioClic;
    });
    _salvaUi();
  }

  /// Scorciatoie dell'app, prima che il tasto arrivi al terminale. In una scheda RDP attiva vanno
  /// tutte al desktop remoto; con una finestra di dialogo aperta non fanno nulla.
  KeyEventResult _scorciatoia(KeyEvent e) {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return KeyEventResult.ignored;
    final scheda = _schede.isEmpty ? null : _schede[_attiva];
    if (scheda != null && scheda.protocollo == 'RDP' && scheda.fuoco.hasFocus) return KeyEventResult.ignored;
    final a = _archivio;
    final azioni = <SingleActivator, VoidCallback>{
      scAlbero: () => _pannelli(albero: !_mostraAlbero),
      if (a != null) scProfili: () => _profili(a),
      if (scheda != null) ...{
        scSuccessiva: () => _vaiAScheda(_attiva + 1),
        scPrecedente: () => _vaiAScheda(_attiva - 1),
        scDuplica: _duplicaScheda,
        scChiudi: () => _chiudiScheda(_attiva),
      },
    };
    for (final MapEntry(key: tasti, value: azione) in azioni.entries) {
      if (tasti.accepts(e, HardwareKeyboard.instance)) {
        azione();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  List<VoceMenu> _menu() {
    final a = _archivio;
    final scheda = _schede.isEmpty ? null : _schede[_attiva];
    final t = scheda?.comandi;
    // Le azioni sulla scheda restituiscono la tastiera al terminale.
    VoidCallback? sulTerminale(VoidCallback? f) => f == null
        ? null
        : () {
            f();
            _tastieraAllaScheda();
          };
    final cosa = a?.annullabile();
    final recenti = [for (final p in _recenti) ..._voci.where((v) => v.percorso == p)];
    return [
      VoceMenu(
        'File',
        figli: [
          VoceMenu('Scegli cartella Sessions di Xshell...', azione: _scegliCartella),
          VoceMenu(a == null ? 'Importa da Xshell...' : 'Reimporta da Xshell...', azione: _importa),
          VoceMenu(
            'Riapri recente',
            figli: [
              if (recenti.isEmpty) const VoceMenu('Nessuna sessione recente'),
              for (final v in recenti) VoceMenu(v.percorso, id: 'recente:${v.percorso}', azione: () => _apri(v)),
            ],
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
            cosa == null ? 'Annulla modifica alle proprietà' : 'Annulla: $cosa',
            id: 'annulla',
            azione: a == null || cosa == null ? null : () => _annullaModifica(a),
          ),
        ],
      ),
      VoceMenu(
        'Visualizza',
        figli: [
          VoceMenu(
            'Albero',
            spunta: _mostraAlbero,
            scorciatoia: scAlbero,
            azione: () => _pannelli(albero: !_mostraAlbero),
          ),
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
          VoceMenu('Ingrandisci carattere', azione: sulTerminale(t == null ? null : () => t.zoom?.call(1))),
          VoceMenu('Riduci carattere', azione: sulTerminale(t == null ? null : () => t.zoom?.call(-1))),
          VoceMenu(
            'Dimensione normale',
            scorciatoia: scZoomNormale,
            azione: sulTerminale(t == null ? null : () => t.zoom?.call(0)),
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
          _menuVault(),
          VoceMenu('Terminale SSH di prova', azione: () => _apriPagina(const PaginaTerminale())),
          VoceMenu('Desktop RDP di prova', azione: () => _apriPagina(const PaginaDesktopRdp())),
          VoceMenu('Opzioni...', azione: _opzioni),
        ],
      ),
      VoceMenu(
        'Schede',
        figli: [
          _voceRegistra(scheda),
          VoceMenu(
            'Successiva',
            scorciatoia: scSuccessiva,
            azione: _schede.length < 2 ? null : () => _vaiAScheda(_attiva + 1),
          ),
          VoceMenu(
            'Precedente',
            scorciatoia: scPrecedente,
            azione: _schede.length < 2 ? null : () => _vaiAScheda(_attiva - 1),
          ),
          VoceMenu('Duplica', scorciatoia: scDuplica, azione: scheda == null ? null : _duplicaScheda),
          VoceMenu('Chiudi', scorciatoia: scChiudi, azione: scheda == null ? null : () => _chiudiScheda(_attiva)),
          VoceMenu(
            'Chiudi le altre',
            azione: _schede.length < 2 ? null : () => _chiudiSchede([..._schede]..remove(scheda)),
          ),
          VoceMenu('Chiudi tutte', azione: scheda == null ? null : () => _chiudiSchede([..._schede])),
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
          VoceMenu('Informazioni...', azione: () => mostraInformazioni(context)),
        ],
      ),
    ];
  }

  /// Barra delle schede delle sessioni aperte (stile del mockup).
  Widget _barraSchede() {
    Widget scheda(int i) {
      final sc = _schede[i];
      final attiva = i == _attiva;
      return Material(
        key: Key('scheda:${sc.titolo}'),
        color: attiva ? Osf.centro : Colors.transparent,
        child: Listener(
          onPointerDown: (e) => _premuto = e.timeStamp,
          child: InkWell(
            onTapUp: (e) => _clicScheda(sc, e.globalPosition),
            onSecondaryTapUp: (e) => _menuScheda(sc, e.globalPosition),
            child: Container(
              height: 34,
              padding: const EdgeInsets.only(left: 4, right: 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: attiva ? Osf.focus : Colors.transparent, width: 2),
                  right: const BorderSide(color: Osf.bordo),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: Key('chiudi:${sc.titolo}'),
                    tooltip: 'Chiudi',
                    iconSize: 14,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(width: 24, height: 24),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close),
                    onPressed: () => _chiudiScheda(i),
                  ),
                  const SizedBox(width: 4),
                  if (sc.comandi?.registrazione.value case final file?)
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
                  Icon(iconaProtocollo(sc.protocollo), size: 15, color: coloreProtocollo(sc.protocollo)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      sc.titolo,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: attiva ? Osf.testo : Osf.attenuato),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Le schede che non ci stanno vanno a capo: restano tutte visibili e il terminale sotto si adatta.
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Osf.pannello,
        border: Border(bottom: BorderSide(color: Osf.bordo)),
      ),
      child: Wrap(children: [for (var i = 0; i < _schede.length; i++) scheda(i)]),
    );
  }

  @override
  void initState() {
    super.initState();
    MemoriaFinestre.istanza.inizializza(widget.percorsoArchivio);
    FocusManager.instance.addEarlyKeyEventHandler(_scorciatoia);
    vaultCambiato.addListener(_aggiornaVault);
    profiliCambiati.addListener(_rileggi);
    ascoltaBloccoDiSistema();
    // La x della finestra: prima di uscire si chiudono i file delle registrazioni.
    _cicloVita = AppLifecycleListener(
      onExitRequested: () async {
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
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_scorciatoia);
    vaultCambiato.removeListener(_aggiornaVault);
    profiliCambiati.removeListener(_rileggi);
    _cicloVita.dispose();
    super.dispose();
  }

  File get _fileUi {
    final archivio = File(percorsoArchivioLocale(percorso: widget.percorsoArchivio));
    return File('${archivio.parent.path}${Platform.pathSeparator}ui.json');
  }

  void _caricaUi() {
    try {
      final dati = jsonDecode(_fileUi.readAsStringSync()) as Map<String, dynamic>;
      _aperte = {for (final p in dati['aperte'] as List<dynamic>) p as String};
      _mostraAlbero = dati['albero'] as bool? ?? true;
      _recenti = [for (final p in dati['recenti'] as List<dynamic>? ?? const []) p as String];
      _chiudiConUltima = dati['chiudiConUltima'] as bool? ?? false;
      _doppioClic = DoppioClic.values.asNameMap()[dati['doppioClic']] ?? DoppioClic.chiedi;
      _mostraRecenti = dati['mostraRecenti'] as bool? ?? true;
      _mostraProprieta = dati['proprieta'] as bool? ?? true;
      _larghezzaAlbero = (dati['larghezzaAlbero'] as num? ?? 300).toDouble().clamp(200, 600);
      _larghezzaProprieta = (dati['larghezzaProprieta'] as num? ?? 340).toDouble().clamp(240, 640);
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
      _fileUi.writeAsStringSync(
        jsonEncode({
          'aperte': _aperte.toList()..sort(),
          'albero': _mostraAlbero,
          'recenti': _recenti,
          'mostraRecenti': _mostraRecenti,
          'chiudiConUltima': _chiudiConUltima,
          'doppioClic': _doppioClic.name,
          'proprieta': _mostraProprieta,
          'larghezzaAlbero': _larghezzaAlbero.round(),
          'larghezzaProprieta': _larghezzaProprieta.round(),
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
    _caricaUi();
    _rapporto = a.rapporto();
    _errore = null;
    _selezionata = null;
  }

  /// Importa in memoria, mostra l'anteprima e salva l'archivio solo dopo conferma.
  /// Percorso assoluto senza `..`, che il selettore di Windows non accetta.
  static String _assoluto(Directory d) => d.absolute.uri.normalizePath().toFilePath();

  /// Selettore di cartelle del sistema, aperto sulla cartella nel campo se esiste. Riempie solo
  /// il campo: l'import resta un passo separato. Annullando non cambia nulla.
  Future<void> _scegliCartella() async {
    final attuale = Directory(_percorso.text.trim());
    try {
      final scelta = await getDirectoryPath(
        initialDirectory: attuale.path.isNotEmpty && attuale.existsSync() ? _assoluto(attuale) : null,
        confirmButtonText: 'Scegli',
      );
      if (scelta != null && mounted) _percorso.text = scelta;
    } catch (e) {
      if (mounted) _mostraErrore('Selettore di cartelle non disponibile: $e');
    }
  }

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
      builder: (ctx) => FinestraRidimensionabile(
        chiave: 'anteprima-import',
        larghezza: 640,
        altezza: 440,
        larghezzaMin: 420,
        altezzaMin: 280,
        titolo: const Text('Anteprima import'),
        contenuto: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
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
            const Text('Password, passphrase e righe Expect/Send di Xshell non vengono importate.'),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  for (final r in rapporto.where((r) => !r.startsWith('importata:')))
                    Text(r, style: Theme.of(ctx).textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
        azioni: [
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
    // Profili di autenticazione di Xshell (senza segreti): se la cartella non c'e', si va avanti.
    try {
      nuovo.importaProfiliXshell(archivio: widget.percorsoArchivio);
    } catch (_) {}
    setState(() => _mostra(nuovo));
  }

  Future<void> _modifica(VoceAlbero voce, String proprieta) async {
    final a = _archivio;
    if (a == null) return;
    final attuale = voce.proprieta.firstWhere((p) => p.nome == proprieta);
    final campo = TextEditingController(text: attuale.locale ? attuale.valore ?? '' : '');
    // null = eredita; '' = disattiva; altro = valore
    final scelta = proprieta == 'profilo'
        ? await _scegliProfilo(a, voce)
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
    if (scelta == null || !mounted) return;

    final portata = await _chiediPortata(a, voce, proprieta, scelta.valore);
    if (portata == null || !mounted) return;
    try {
      a.applica(percorso: voce.percorso, proprieta: proprieta, valore: scelta.valore, portata: portata);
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

  Future<_Scelta?> _scegliProfilo(Archivio a, VoceAlbero voce) async {
    final s = await scegliProfilo(context, archivio: a, percorsoArchivio: widget.percorsoArchivio, voce: voce);
    return s == null ? null : _Scelta(s.valore);
  }

  /// Rilegge albero e profili dopo una modifica ai profili: una rinomina cambia anche l'albero.
  void _rileggi() {
    final a = _archivio;
    if (a == null || !mounted) return;
    setState(() {
      _voci = a.voci();
      _leggiProfili(a);
      final sel = _selezionata?.percorso;
      _selezionata = _voci.where((v) => v.percorso == sel).firstOrNull;
    });
  }

  void _leggiProfili(Archivio a) {
    try {
      _noti = {for (final p in a.profili(archivio: widget.percorsoArchivio)) p.nome: p};
    } catch (_) {
      _noti = const {};
    }
  }

  /// Anteprima delle variazioni. Su una cartella chiede anche fin dove propagare: chi non ha un
  /// valore proprio eredita già, propagare toglie i valori propri sotto. `null` = annullato.
  Future<String?> _chiediPortata(Archivio a, VoceAlbero voce, String proprieta, String? valore) async {
    List<String> calcola(String portata) =>
        a.anteprima(percorso: voce.percorso, proprieta: proprieta, valore: valore, portata: portata);
    var portata = 'cartella';
    List<String> variazioni;
    ConteggiPropagazione? conteggi;
    try {
      variazioni = calcola(portata);
      if (voce.cartella) conteggi = a.conteggiPropagazione(percorso: voce.percorso, proprieta: proprieta);
    } catch (e) {
      _mostraErrore('$e');
      return null;
    }
    String quanti(int n, String uno, String molti) => switch (n) {
      0 => 'nessuna ha un valore proprio',
      1 => '1 $uno torna a ereditare',
      _ => '$n $molti tornano a ereditare',
    };
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, aggiorna) => FinestraRidimensionabile(
          chiave: conteggi == null ? 'anteprima-variazioni' : 'anteprima-propagazione',
          larghezza: 560,
          altezza: conteggi == null ? 360 : 520,
          larghezzaMin: 380,
          altezzaMin: conteggi == null ? 240 : 400,
          titolo: Text('Anteprima: ${variazioni.length} variazioni'),
          contenuto: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (conteggi case final c?) ...[
                const Text('Chi non ha un valore proprio segue già la cartella. Applica a:'),
                RadioGroup<String>(
                  groupValue: portata,
                  onChanged: (v) {
                    if (v == null) return;
                    aggiorna(() {
                      portata = v;
                      variazioni = calcola(v);
                    });
                  },
                  child: Column(
                    children: [
                      for (final (valore, titolo, nota) in [
                        ('cartella', 'Solo questa cartella', 'i valori propri sotto restano com\'erano'),
                        (
                          'sottocartelle',
                          'Anche le sottocartelle',
                          quanti(c.sottocartelle, 'sottocartella', 'sottocartelle'),
                        ),
                        (
                          'sessioni',
                          'Anche le sessioni di questa cartella',
                          quanti(c.sessioni, 'sessione', 'sessioni'),
                        ),
                        ('ramo', 'Sottocartelle e sessioni, tutto il ramo', quanti(c.ramo, 'voce', 'voci')),
                      ])
                        RadioListTile<String>(
                          key: Key('portata:$valore'),
                          value: valore,
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          contentPadding: EdgeInsets.zero,
                          title: Text(titolo),
                          subtitle: Text(nota),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 12),
              ],
              Expanded(
                child: variazioni.isEmpty
                    ? const Align(alignment: Alignment.topLeft, child: Text('Nessun valore effettivo cambia.'))
                    : ListView(children: [for (final v in variazioni) Text(v)]),
              ),
            ],
          ),
          azioni: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            FilledButton(
              key: const Key('applica'),
              onPressed: () => Navigator.pop(ctx, portata),
              child: const Text('Applica'),
            ),
          ],
        ),
      ),
    );
  }

  /// Annulla l'ultima modifica alle proprietà, propagazione compresa.
  void _annullaModifica(Archivio a) {
    try {
      a.annulla();
      a.salvaLocale(percorso: widget.percorsoArchivio);
    } catch (e) {
      _mostraErrore('$e');
      return;
    }
    final sel = _selezionata?.percorso;
    setState(() {
      _voci = a.voci();
      _selezionata = _voci.where((v) => v.percorso == sel).firstOrNull;
    });
  }

  void _mostraErrore(String testo) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Osf.sfondo,
      body: Column(
        children: [
          BarraMenu(menu: _menu()),
          _barraStrumenti(),
          if (_errore != null)
            Container(
              width: double.infinity,
              color: const Color(0xFF2A1215),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(_errore!, style: const TextStyle(color: Osf.errore, fontSize: 13)),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, vincoli) {
                // Finestra stretta: i pannelli laterali cedono spazio, il centro resta usabile.
                final chiesto = (_mostraAlbero ? _larghezzaAlbero : 0) + (_mostraProprieta ? _larghezzaProprieta : 0);
                final libero = (vincoli.maxWidth - 260).clamp(0.0, double.infinity);
                final scala = chiesto > libero ? libero / chiesto : 1.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_mostraAlbero) ...[
                      SizedBox(width: _larghezzaAlbero * scala, child: _pannelloAlbero()),
                      _Maniglia(
                        key: const Key('maniglia-albero'),
                        onTrascina: (dx) => setState(() => _larghezzaAlbero = (_larghezzaAlbero + dx).clamp(200, 600)),
                        onFine: _salvaUi,
                      ),
                    ],
                    Expanded(child: _centro()),
                    if (_mostraProprieta) ...[
                      _Maniglia(
                        key: const Key('maniglia-proprieta'),
                        onTrascina: (dx) =>
                            setState(() => _larghezzaProprieta = (_larghezzaProprieta - dx).clamp(240, 640)),
                        onFine: _salvaUi,
                      ),
                      SizedBox(width: _larghezzaProprieta * scala, child: _pannelloProprieta()),
                    ],
                  ],
                );
              },
            ),
          ),
          _barraStato(),
        ],
      ),
    );
  }

  /// Barra in alto: pannelli, titolo, import e prove di laboratorio.
  Widget _barraStrumenti() {
    Widget interruttore(String testo, bool attivo, VoidCallback premi, Key chiave) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: OutlinedButton(
          key: chiave,
          onPressed: premi,
          style: OutlinedButton.styleFrom(
            backgroundColor: attivo ? Osf.selezione : Osf.rialzato,
            foregroundColor: attivo ? Osf.accento : Osf.attenuato,
            side: BorderSide(color: attivo ? Osf.focus.withValues(alpha: 0.6) : Osf.bordoForte),
          ),
          child: Text(testo),
        ),
      );
    }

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
          // Finestra stretta: prima spariscono nome e testo dell'archivio, poi il campo del percorso.
          final largo = vincoli.maxWidth >= 1000;
          final conPercorso = vincoli.maxWidth >= 640;
          final campo = TextField(
            key: const Key('cartella-sessions'),
            controller: _percorso,
            style: const TextStyle(fontSize: 12.5, fontFamily: Osf.mono),
            decoration: InputDecoration(
              hintText: 'Cartella Sessions di Xshell (sola lettura)',
              prefixIcon: IconButton(
                key: const Key('scegli-cartella'),
                icon: const Icon(Icons.folder_outlined, size: 16, color: Osf.cartella),
                tooltip: 'Scegli la cartella',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 28),
                onPressed: _scegliCartella,
              ),
              prefixIconConstraints: const BoxConstraints(minWidth: 32),
            ),
            onSubmitted: (_) => _importa(),
          );
          return Row(
            children: [
              Image.asset('assets/icona/osf-64.png', width: 20, height: 20, filterQuality: FilterQuality.medium),
              if (largo) ...[
                const SizedBox(width: 8),
                const Text('OpenSessionForge', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              ],
              const SizedBox(width: 16),
              interruttore(
                'Albero',
                _mostraAlbero,
                () => _pannelli(albero: !_mostraAlbero),
                const Key('mostra-albero'),
              ),
              interruttore(
                'Proprietà',
                _mostraProprieta,
                () => _pannelli(proprieta: !_mostraProprieta),
                const Key('mostra-proprieta'),
              ),
              const SizedBox(width: 10),
              if (largo)
                Flexible(
                  child: Text(
                    a == null ? 'Archivio locale vuoto' : '${a.sessioni()} sessioni da ${a.sorgente()}',
                    key: const Key('titolo-archivio'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Osf.tenue, fontSize: 12),
                  ),
                ),
              const SizedBox(width: 12),
              if (largo)
                SizedBox(width: 300, child: campo)
              else if (conPercorso)
                Expanded(child: campo)
              else
                const Spacer(),
              const SizedBox(width: 6),
              FilledButton.icon(
                key: const Key('importa'),
                onPressed: _importa,
                icon: const Icon(Icons.download, size: 16),
                label: Text(a == null ? 'Importa' : 'Reimporta'),
              ),
              const SizedBox(width: 6),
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
            ],
          );
        },
      ),
    );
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
        VoceMenu('Segreti salvati...', id: 'vault-voci', azione: v.esiste ? () => mostraVoci(context, f) : null),
        VoceMenu(
          'Cambia password principale...',
          id: 'vault-cambia',
          azione: v.aperto ? () => chiediCambio(context, f) : null,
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
    if (await gestisciProfili(context, a, widget.percorsoArchivio)) _rileggi();
  }

  void _pannelli({bool? albero, bool? proprieta}) {
    setState(() {
      _mostraAlbero = albero ?? _mostraAlbero;
      _mostraProprieta = proprieta ?? _mostraProprieta;
    });
    _salvaUi();
  }

  /// Intestazione dei pannelli laterali (maiuscoletto 11px, come nel mockup).
  Widget _intestazione(String testo, {required VoidCallback chiudi, required Key chiave, bool sinistra = true}) {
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
          IconButton(
            key: chiave,
            tooltip: 'Nascondi',
            iconSize: 16,
            constraints: const BoxConstraints.tightFor(width: 26, height: 26),
            padding: EdgeInsets.zero,
            icon: Icon(sinistra ? Icons.keyboard_double_arrow_left : Icons.keyboard_double_arrow_right),
            onPressed: chiudi,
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
            chiudi: () => _pannelli(albero: false),
            chiave: const Key('nascondi-albero'),
          ),
          _sezioneRecenti(),
          Expanded(child: _albero()),
        ],
      ),
    );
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
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
              child: Row(
                children: [
                  Icon(_mostraRecenti ? Icons.expand_more : Icons.chevron_right, size: 14, color: Osf.tenue),
                  const SizedBox(width: 4),
                  Text(
                    'RECENTI · ${voci.length}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.8,
                      color: Osf.tenue,
                    ),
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
                    onTap: () {},
                    onDoubleTap: () => _apri(v),
                    onSecondaryTapUp: (e) => _menuSessione(v, e.globalPosition),
                    child: SizedBox(
                      height: _RigaAlbero.altezza,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 26, right: 2),
                        child: Row(
                          children: [
                            Icon(iconaProtocollo(v.protocollo), size: 15, color: coloreProtocollo(v.protocollo)),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                v.nome,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, height: 1.1, color: Color(0xFFCDD3DE)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                v.percorso.contains('/') ? v.percorso.substring(0, v.percorso.lastIndexOf('/')) : '',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Osf.tenue),
                              ),
                            ),
                            IconButton(
                              key: Key('riapri:${v.percorso}'),
                              iconSize: 15,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(width: 22, height: 20),
                              icon: const Icon(Icons.play_arrow_rounded, color: Osf.verde),
                              tooltip: 'Riapri (o doppio clic)',
                              onPressed: () => _apri(v),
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
            chiudi: () => _pannelli(proprieta: false),
            chiave: const Key('nascondi-proprieta'),
            sinistra: false,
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

  /// Centro: schede delle sessioni aperte, oppure un invito ad aprirne una.
  Widget _centro() {
    if (_schede.isEmpty) {
      return ColoredBox(
        color: Osf.centro,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.terminal, size: 40, color: Osf.bordoMenu),
              const SizedBox(height: 12),
              Text(
                _archivio == null
                    ? 'Importa la cartella Sessions di Xshell per iniziare'
                    : 'Doppio clic su una sessione per aprirla in una scheda',
                style: const TextStyle(color: Osf.tenue),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        _barraSchede(),
        Expanded(
          child: IndexedStack(
            index: _attiva,
            children: [
              for (final sc in _schede)
                KeyedSubtree(
                  key: sc.globale,
                  child: FocusScope(node: sc.fuoco, child: sc.corpo),
                ),
            ],
          ),
        ),
      ],
    );
  }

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
          Text(
            _rapporto.isEmpty ? 'Pronto' : 'Rapporto import: ${_rapporto.length} file, ${problemi.length} da guardare',
            style: const TextStyle(fontSize: 11.5, color: Osf.tenue),
          ),
          const Spacer(),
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
          'Nessun archivio: scegli la cartella Sessions di Xshell e premi Importa.',
          style: TextStyle(color: Osf.tenue),
        ),
      );
    }
    final voci = _visibili;
    final guide = _guide(voci);
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: voci.length,
      itemExtent: _RigaAlbero.altezza,
      itemBuilder: (context, i) {
        final v = voci[i];
        final aperta = _aperte.contains(v.percorso);
        return _RigaAlbero(
          key: Key('nodo:${v.percorso}'),
          voce: v,
          aperta: aperta,
          selezionata: _selezionata?.percorso == v.percorso,
          guide: guide[i],
          impostazioniProprie: v.cartella && v.proprieta.any((p) => p.locale),
          // La selezione (e quindi il pannello proprieta') segue subito il clic, anche quando il
          // clic e' il primo di un doppio clic che apre la sessione.
          onSeleziona: () {
            if (_selezionata?.percorso != v.percorso) setState(() => _selezionata = v);
          },
          onTap: () {
            // Un clic su una cartella chiusa la apre; per chiuderla si usa il quadratino.
            if (v.cartella && !aperta) _apriChiudi(v, apri: true);
          },
          onDoppioTap: v.cartella ? null : () => _apri(v),
          onEspandi: () => _apriChiudi(v),
          onApri: () => _apri(v),
          onMenu: v.cartella ? null : (dove) => _menuSessione(v, dove),
        );
      },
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
    return ListView(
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
        for (final p in v.proprieta) _rigaProprieta(v, p),
      ],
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
                  p.valore ?? '—',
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
              tooltip: 'Modifica con anteprima',
              onPressed: () => _modifica(v, p.nome),
            ),
        ],
      ),
    );
  }
}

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
    required this.guide,
    required this.impostazioniProprie,
    required this.onSeleziona,
    required this.onTap,
    required this.onDoppioTap,
    required this.onEspandi,
    required this.onApri,
    this.onMenu,
  });

  static const altezza = 22.0;
  static const passo = 16.0;

  final VoceAlbero voce;
  final bool aperta;
  final bool selezionata;
  final _Guide guide;
  final bool impostazioniProprie;
  final VoidCallback onSeleziona;
  final VoidCallback onTap;
  final VoidCallback? onDoppioTap;
  final VoidCallback onEspandi;
  final VoidCallback onApri;
  final ValueChanged<Offset>? onMenu;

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
    final Widget icona = v.cartella
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(widget.aperta ? Icons.folder_open : Icons.folder, size: 16, color: Osf.cartella),
              if (widget.impostazioniProprie)
                const Positioned(right: -3, bottom: -2, child: Icon(Icons.settings, size: 10, color: Osf.accento)),
            ],
          )
        : Icon(iconaProtocollo(v.protocollo), size: 15, color: coloreProtocollo(v.protocollo));
    // Listener: la pressione seleziona subito, senza passare dall'arena dei gesti (che con il
    // doppio clic ritarda il tocco singolo di 300 ms).
    return Listener(
      onPointerDown: (_) => widget.onSeleziona(),
      child: MouseRegion(
        onEnter: (_) => setState(() => _sopra = true),
        onExit: (_) => setState(() => _sopra = false),
        child: Material(
          color: widget.selezionata ? Osf.selezione : Colors.transparent,
          child: InkWell(
            hoverColor: Osf.hover,
            onTap: widget.onTap,
            onDoubleTap: widget.onDoppioTap,
            onSecondaryTapUp: widget.onMenu == null ? null : (e) => widget.onMenu!(e.globalPosition),
            child: Stack(
              children: [
                Positioned.fill(child: CustomPaint(painter: _PittoreGuide(widget.guide, livello))),
                if (v.cartella)
                  Positioned(
                    left: 4 + _RigaAlbero.passo * livello,
                    top: 0,
                    width: _RigaAlbero.passo,
                    height: _RigaAlbero.altezza,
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
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.1,
                            color: widget.selezionata ? Osf.testo : const Color(0xFFCDD3DE),
                          ),
                        ),
                      ),
                      if (!v.cartella && (_sopra || widget.selezionata))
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

/// Maniglia verticale per ridimensionare un pannello trascinandola.
class _Maniglia extends StatefulWidget {
  const _Maniglia({super.key, required this.onTrascina, required this.onFine});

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
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _sopra = true),
      onExit: (_) => setState(() => _sopra = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => widget.onTrascina(d.delta.dx),
        onHorizontalDragEnd: (_) => widget.onFine(),
        child: Container(
          width: 5,
          color: Osf.sfondo,
          alignment: Alignment.center,
          child: Container(width: _sopra ? 3 : 1, color: _sopra ? Osf.focus : Osf.bordo),
        ),
      ),
    );
  }
}

class _Scheda {
  _Scheda(this.chiave, this.titolo, this.protocollo, this.corpo, this.percorso, this.comandi, this.connessa);

  final ValueNotifier<bool> connessa;

  /// Ogni scheda ha il suo ambito: cambiando scheda la tastiera passa a quella in primo piano.
  final FocusScopeNode fuoco = FocusScopeNode(debugLabel: 'scheda');

  /// Comandi del terminale, solo per le schede SSH.
  final ComandiTerminale? comandi;
  final String chiave;

  /// Chiave globale: la scheda conserva stato e connessione anche se il layout attorno cambia.
  final GlobalKey globale = GlobalKey();
  final String titolo;
  final String protocollo;
  final Widget corpo;

  /// Percorso della sessione nell'albero.
  final String percorso;
}

class _Scelta {
  const _Scelta(this.valore);
  final String? valore;
}
