// Spike passo 3b: terminale SSH (xterm.dart) collegato a osf-ssh tramite flutter_rust_bridge.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/coda.dart';
import 'package:osf_app/diretta.dart';
import 'package:osf_app/incolla.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/mcp_invio.dart';
import 'package:osf_app/mcp_testo.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/passi.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/righe.dart';
import 'package:osf_app/selezione.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart' show NotaDashlane;
import 'package:osf_app/src/rust/api/mcp.dart';
import 'package:osf_app/src/rust/api/passi.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';
import 'package:osf_app/vista.dart';
import 'package:xterm/xterm.dart';

/// Valori predefiniti del modulo, passabili con --dart-define (solo laboratorio).
class PredefinitiSsh {
  static const host = String.fromEnvironment('OSF_SSH_HOST', defaultValue: '127.0.0.1');
  static const porta = String.fromEnvironment('OSF_SSH_PORTA', defaultValue: '22');
  static const impronta = String.fromEnvironment('OSF_SSH_IMPRONTA');
  static const utente = String.fromEnvironment('OSF_SSH_UTENTE', defaultValue: 'lab-user');
  static const password = String.fromEnvironment('OSF_SSH_PASSWORD');
}

/// Comandi del terminale richiamabili dai menu; li collega la pagina quando nasce.
class ComandiTerminale extends ComandiRegistrazione {
  VoidCallback? copia;
  VoidCallback? incolla;
  VoidCallback? selezionaTutto;

  /// Digitazione in diretta: `digitato` riceve ciò che si scrive qui, `ripeti` scrive ciò che
  /// arriva da un'altra sessione.
  void Function(Digitato)? digitato;
  void Function(Digitato)? ripeti;

  /// Avviso in più nella conferma dell'incolla.
  String? Function()? notaIncolla;

  /// Scrive un testo già ripulito come se fosse incollato, poi, a richiesta, preme Invio. Con
  /// `digitato` arriva come dalla tastiera, una riga alla volta: ognuna si esegue da sé,
  /// anche dove l'incolla è protetto.
  void Function(String testo, {required bool conInvio, bool digitato})? invia;

  /// Punti da aggiungere al carattere; 0 = dimensione normale.
  void Function(int punti)? zoom;

  /// Riesegue dal primo i passi dopo il login (R10).
  VoidCallback? rieseguiPassi;

  /// La connessione su cui una copia della scheda puo' aprire un'altra shell, con l'utente usato per
  /// entrare. `null` se non e' collegata, se e' bloccata o se la sessione ora punta altrove.
  ({Terminale terminale, String utente})? Function(DatiConnessione d)? condivisibile;

  /// Schermo o scrollback per un agente AI (R17), senza segreti. I consensi li controlla chi chiama.
  /// Con un'attesa risponde dopo; `valido` dice se nel frattempo si può ancora leggere.
  Future<TestoMcp> Function(LetturaMcp cosa, String nome, bool Function() valido)? leggi;

  /// Scrive per conto di un agente AI e aspetta il risultato. L'errore è per l'agente.
  Future<EsitoMcp> Function(ScritturaMcp cosa, String nome, bool Function() valido)? scrivi;

  /// Perché adesso un agente non può scrivere, e se i suoi tasti hanno lasciato qualcosa sulla riga.
  ({String? impedimento, bool rigaAMeta, bool schermoIntero}) Function()? scrivibile;

  /// Come va la connessione, per l'elenco che vede l'agente.
  String Function()? stato;

  /// Porta la tastiera nel terminale.
  VoidCallback? tastiera;

  /// Vero mentre i passi sono in esecuzione.
  final passi = ValueNotifier(false);
}

class PaginaTerminale extends StatefulWidget {
  /// Senza `dati` e' la pagina di prova con il modulo; con `dati` apre la sessione dell'albero
  /// (impronta al primo uso, credenziali chieste alla connessione).
  const PaginaTerminale({
    super.key,
    this.dati,
    this.archivio,
    this.rileggi,
    this.altre = false,
    this.senzaPassi = false,
    this.copiaDi,
    this.daSola = false,
    this.connessa,
    this.onTerminata,
    this.comandi,
    this.copiaSelezione,
    this.incollaDestro,
    this.chiusa,
  });

  final DatiConnessione? dati;
  final String? archivio;

  /// Rilegge i dati dall'albero a ogni connessione: profilo e proprietà possono essere cambiati
  /// dopo l'apertura della scheda.
  final DatiConnessione Function()? rileggi;

  /// Alla prima connessione mostra subito la finestra completa delle credenziali.
  final bool altre;

  /// Si connette senza eseguire i passi dopo il login; si possono lanciare dal menu della scheda.
  final bool senzaPassi;

  /// Scheda duplicata: la prima volta si apre una shell sulla sua connessione, senza nuovo accesso.
  final ComandiTerminale? copiaDi;

  /// Aperta da un agente AI (R17): la prima volta si collega senza chiedere nulla all'utente, o si ferma.
  final bool daSola;

  /// Vero mentre la sessione è collegata: lo legge chi chiude più schede insieme.
  final ValueNotifier<bool>? connessa;

  /// La shell remota è terminata da sé (exit, Ctrl+D): la scheda si può chiudere.
  final VoidCallback? onTerminata;

  final ComandiTerminale? comandi;

  /// Dice se il testo selezionato va subito negli appunti (sì se manca).
  final bool Function()? copiaSelezione;

  /// Dice se il tasto destro incolla (sì se manca).
  final bool Function()? incollaDestro;

  /// Vero mentre la scheda o l'app sono bloccate (R15): nulla di ciò che fa l'utente arriva al server.
  final ValueListenable<bool>? chiusa;

  @override
  State<PaginaTerminale> createState() => _PaginaTerminaleState();
}

class _PaginaTerminaleState extends State<PaginaTerminale> {
  final _host = TextEditingController(text: PredefinitiSsh.host);
  final _porta = TextEditingController(text: PredefinitiSsh.porta);
  final _impronta = TextEditingController(text: PredefinitiSsh.impronta);
  final _utente = TextEditingController(text: PredefinitiSsh.utente);
  final _password = TextEditingController(text: PredefinitiSsh.password);
  final _chiave = TextEditingController();
  final _passphrase = TextEditingController();

  final terminal = TerminaleSessione(maxLines: 10000);
  final _vista = GlobalKey<TerminalViewState>(debugLabel: 'terminale');
  final _focus = FocusNode(debugLabel: 'terminale');
  Terminale? _remoto;
  StreamSubscription<EventoTerminale>? _flusso;
  String _stato = 'Non connesso';
  bool _connessione = false;

  /// Avanzamento dei passi dopo il login; `null` se non c'è nulla da mostrare.
  StatoPassi? _passi;

  /// Vero mentre xterm elabora l'output: ciò che risponde da solo (posizione del cursore, tipo di
  /// terminale) non è un tasto e non deve fermare i passi.
  bool _rispondeDaSolo = false;

  /// Dimensione propria di questa scheda, `null` = quella di Opzioni: Ctrl+rotella la cambia,
  /// Ctrl+0 la ripristina.
  double? _carattere;

  /// Una shell che termina da sola entro questo tempo è quasi sempre un rifiuto (account disabilitato,
  /// comando forzato): la scheda resta aperta, così il messaggio si legge. Se l'utente ha già scritto,
  /// per esempio Ctrl+D, è lui che ha chiuso.
  static const _durataMinima = Duration(seconds: 2);

  final _selezione = TerminalController();
  bool _incollaInCorso = false;

  /// Come quelle di xterm, ma Ctrl+A resta al server (inizio riga, prefisso di screen e tmux).
  /// L'incolla e' il nostro: quello di xterm manda il testo com'e', senza pulizia ne' conferma.
  late final Map<ShortcutActivator, Intent> _scorciatoie = {
    scCopia: CopySelectionTextIntent.copy,
    scIncolla: VoidCallbackIntent(_incolla),
    const SingleActivator(LogicalKeyboardKey.keyV, control: true): VoidCallbackIntent(_incolla),
    // Senza selezione Ctrl+Ins non fa nulla e non arriva al server.
    const SingleActivator(LogicalKeyboardKey.insert, control: true): VoidCallbackIntent(_copia),
    const SingleActivator(LogicalKeyboardKey.insert, shift: true): VoidCallbackIntent(_incolla),
    scTutto: const SelectAllTextIntent(SelectionChangedCause.keyboard),
  };

  Registrazione? _registrazione;

  /// Ciò che un agente AI non deve leggere: vale per tutta la vita della scheda, anche se si riconnette.
  late final _segreti = SegretiNascosti.nuovo();
  late final _digitazione = Digitazione(terminal, NascostiRust(_segreti));

  late final _invioAi = InvioAgente(terminal, controller: _selezione);

  /// Manda al server ciò che scrive un agente, solo qui e senza passare per la digitazione dell'utente.
  void Function(String)? _mandaAi;

  bool get _chiusa => widget.chiusa?.value ?? false;

  void _applicaBlocco() {
    _remoto?.blocca(si: _chiusa);
    if (_chiusa) _fermaRighe();
    if (!_chiusa) TestataRiquadro.dopoSblocco(context, () => _vista.currentState?.requestKeyboard());
  }

  void _registra(String percorso) {
    if (_chiusa) throw StateError('sessione bloccata');
    _fermaRegistrazione();
    final b = terminal.buffer;
    final alternativo = terminal.isUsingAltBuffer;
    final estrattore = EstrattoreRighe(larghezza: terminal.viewWidth, schermoAlternativo: alternativo);
    // Si parte dalla riga del prompt, cosi' il primo comando si legge intero.
    if (!alternativo) estrattore.parti(b.lines[b.absoluteCursorY].getText(0, b.cursorX), b.cursorX);
    _registrazione = Registrazione(percorso, estrattore);
    widget.comandi?.registrazione.value = percorso;
  }

  /// Chiude il file con le ultime righe. `avvisa` e' falso mentre la scheda viene smontata.
  bool _fermaRegistrazione({bool avvisa = true}) {
    final r = _registrazione;
    if (r == null) return true;
    var riuscita = true;
    _registrazione = null;
    try {
      r.chiudi();
    } catch (e) {
      riuscita = false;
      if (avvisa) _erroreRegistrazione(e);
    }
    if (avvisa) widget.comandi?.registrazione.value = null;
    return riuscita;
  }

  /// Testo arrivato dal server: allo schermo e, se attiva, alla registrazione.
  void _ricevi(String dati) {
    _rispondeDaSolo = true;
    try {
      _digitazione.scrivi(dati);
    } finally {
      _rispondeDaSolo = false;
    }
    _righe.uscita(dati);
    _invioAi.ricevuto(dati);
    try {
      _registrazione?.aggiungi(dati);
    } catch (e) {
      // Disco pieno o file non piu' raggiungibile: la sessione continua.
      _fermaRegistrazione();
      _erroreRegistrazione(e);
    }
  }

  void _erroreRegistrazione(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Registrazione interrotta: $e')));
  }

  TestoMcp _leggiAi(LetturaMcp cosa, String nome, {bool inCorso = false}) =>
      leggiPerAgente(terminal, _segreti, cosa, nome: nome, stato: _stato, inCorso: inCorso);

  Future<TestoMcp> _aspettaAi(LetturaMcp cosa, String nome, bool Function() valido) async {
    final attesa = cosa.attesa;
    if (attesa == null) return _leggiAi(cosa, nome);
    final da = cosa.da ?? segnoAttuale(terminal);
    final testo = attesa.testo;
    // Si cerca in ciò che l'agente può leggere: altrimenti potrebbe indovinare un segreto per tentativi.
    final righe = LetturaMcp(schermo: false, da: da, massimo: 2000);
    const schermo = LetturaMcp(schermo: true, massimo: 0);
    final visto = await _invioAi.attendi(
      Duration(seconds: attesa.secondi),
      () => mounted && valido(),
      compare: testo == null
          ? null
          : () => _leggiAi(terminal.isUsingAltBuffer ? schermo : righe, nome).righe.join('\n').contains(testo),
    );
    return _dopoAi(da, nome, inCorso: !visto, massimo: cosa.massimo);
  }

  /// Ciò che è arrivato dopo `da`, o lo schermo se un programma lo usa tutto.
  TestoMcp _dopoAi(String da, String nome, {required bool inCorso, required int massimo}) => _leggiAi(
    terminal.isUsingAltBuffer
        ? const LetturaMcp(schermo: true, massimo: 0)
        : LetturaMcp(schermo: false, da: da, massimo: massimo),
    nome,
    inCorso: inCorso,
  );

  ({String? impedimento, bool rigaAMeta, bool schermoIntero}) _scrivibileAi() => (
    impedimento: _mandaAi == null
        ? 'La sessione non è collegata al server.'
        : _righe.attivo
        ? 'L\'app sta ancora mandando un comando su più righe: riprova tra poco.'
        : passiInCorso(_passi)
        ? 'Sono in corso i passi dopo il login: aspetta che finiscano.'
        : !terminal.isUsingAltBuffer && _invioAi.riga == RigaAperta.utente
        ? 'L\'utente ha una riga a metà in questa finestra: aspetta che la invii o la cancelli.'
        : _invioAi.chiedeSegreto
        ? 'Il server chiede una password o un codice: deve digitarlo l\'utente nell\'app.'
        : null,
    rigaAMeta: _invioAi.riga == RigaAperta.agente,
    schermoIntero: terminal.isUsingAltBuffer,
  );

  Future<EsitoMcp> _scriviAi(ScritturaMcp cosa, String nome, bool Function() valido) async {
    final manda = _mandaAi;
    final ora = _scrivibileAi();
    if (manda == null || ora.impedimento != null) return EsitoMcp(errore: ora.impedimento);
    if (_chiusa || !valido()) return const EsitoMcp(errore: 'La finestra non permette più di scrivere.');
    final da = segnoAttuale(terminal);
    bool ancora() => mounted && valido();
    final finito = cosa.comando
        ? await _invioAi.comando(cosa.testo, manda, Duration(seconds: cosa.secondi), ancora)
        : await _invioAi.tasti(cosa.testo, manda, ancora);
    if (!ancora()) return const EsitoMcp(errore: 'Inviato, ma l\'utente ha scollegato la finestra.');
    return EsitoMcp(testo: _dopoAi(da, nome, inCorso: !finito && _mandaAi != null, massimo: 400));
  }

  void _copia() {
    final s = _selezione.selection;
    if (s != null && !_chiusa) Clipboard.setData(ClipboardData(text: terminal.buffer.getText(s)));
  }

  Future<void> _incolla() async {
    // Ctrl+V tenuto premuto non apre piu' conferme una sull'altra.
    if (_incollaInCorso || _chiusa) return;
    _incollaInCorso = true;
    try {
      await incollaDagliAppunti(
        context,
        nota: widget.comandi?.notaIncolla?.call(),
        chiesto: () => _vista.currentState?.requestKeyboard(),
        invia: (testo) {
          // Bloccata mentre si chiedeva conferma: il testo non parte.
          if (_chiusa) return;
          terminal.paste(testo);
          _selezione.clearSelection();
        },
      );
    } finally {
      _incollaInCorso = false;
    }
  }

  void _invia(String testo, {required bool conInvio, bool digitato = false}) {
    if (_chiusa) return;
    if (digitato) return _righe.aggiungi(conInvio ? '$testo\r' : testo);
    // Va solo ai destinatari di «Invia a», non anche a quelli della diretta.
    terminal.soloQui((t) {
      t.paste(testo);
      if (conInvio) t.textInput('\r');
    });
  }

  /// Quick Commands su più righe. Intanto ciò che si scrive aspetta, per non finire in mezzo; Ctrl+C ferma tutto.
  late final _righe = InvioRighe(
    scrivi: (riga) {
      _mandaRiga = true;
      try {
        terminal.soloQui((t) => t.textInput(riga));
      } finally {
        _mandaRiga = false;
      }
    },
    subito: () => terminal.isUsingAltBuffer,
    finito: () {
      final scritti = [..._trattenuti];
      _trattenuti.clear();
      for (final s in scritti) {
        terminal.onOutput?.call(s);
      }
    },
  );
  final _trattenuti = <String>[];
  var _mandaRiga = false;

  void _fermaRighe() {
    _righe.ferma();
    _trattenuti.clear();
  }

  void _selezionaTutto() {
    final b = terminal.buffer;
    _selezione.setSelection(
      b.createAnchor(0, b.height - terminal.viewHeight),
      b.createAnchor(terminal.viewWidth, b.height - 1),
      mode: SelectionMode.line,
    );
  }

  void _cambiatiCaratteri() => setState(() {});

  void _zoom(int punti) => setState(() {
    _carattere = punti == 0
        ? null
        : ((_carattere ?? caratteri.value.terminale.dimensione) + punti)
              .clamp(limitiTerminale.min, limitiTerminale.max)
              .toDouble();
  });

  void _rotella(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || e.scrollDelta.dy == 0 || !HardwareKeyboard.instance.isControlPressed) return;
    // Il primo che si registra vince: senza Ctrl la rotella resta allo scorrimento del terminale.
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      _zoom(e.scrollDelta.dy < 0 ? 1 : -1);
    });
  }

  KeyEventResult _tasto(FocusNode _, KeyEvent e) {
    final k = HardwareKeyboard.instance;
    final zero = e.logicalKey == LogicalKeyboardKey.digit0 || e.logicalKey == LogicalKeyboardKey.numpad0;
    if (e is! KeyDownEvent || !zero || !k.isControlPressed || k.isAltPressed || k.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    _zoom(0);
    return KeyEventResult.handled;
  }

  /// Attesa prima di mandare al server una misura nuova.
  Timer? _misura;

  @override
  void initState() {
    super.initState();
    caratteri.addListener(_cambiatiCaratteri);
    widget.chiusa?.addListener(_applicaBlocco);
    terminal.onDigitato = (d) {
      if (!_chiusa) widget.comandi?.digitato?.call(d);
    };
    widget.comandi
      ?..copia = _copia
      ..incolla = _incolla
      ..selezionaTutto = _selezionaTutto
      ..invia = _invia
      ..ripeti = (digitato) {
        if (!_chiusa) terminal.soloQui(digitato);
      }
      ..zoom = _zoom
      ..registra = _registra
      ..rieseguiPassi = _rieseguiPassi
      ..condivisibile = _condivisibile
      ..stato = (() => _stato)
      ..tastiera = (() => _vista.currentState?.requestKeyboard())
      ..leggi = _aspettaAi
      ..scrivi = _scriviAi
      ..scrivibile = _scrivibileAi
      ..riconnetti = _avviaDaAlbero
      ..fermaRegistrazione = _fermaRegistrazione;
    if (widget.dati != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _avviaDaAlbero(altre: widget.altre, copiaDi: widget.copiaDi, daSola: widget.daSola),
      );
    }
  }

  /// Dati con cui si e' aperta la connessione.
  DatiConnessione? _collegata;

  ({Terminale terminale, String utente})? _condivisibile(DatiConnessione d) {
    final (t, prima, utente) = (_remoto, _collegata, _utente.text);
    if (t == null || prima == null || _chiusa) return null;
    // Host, porta o utente cambiati nel frattempo: la copia deve aprire quelli nuovi.
    final stessa = d.host == prima.host && d.porta == prima.porta && (d.utente == prima.utente || d.utente == utente);
    return stessa ? (terminale: t, utente: utente) : null;
  }

  /// Apre una shell sulla connessione di un'altra scheda. Falso se serve un accesso normale.
  Future<bool> _apriCopia(DatiConnessione d, ComandiTerminale di) async {
    if (di.condivisibile?.call(d) == null) return false;
    try {
      final passi = await preparaPassi(context, d, archivio: widget.archivio, alLogin: false);
      if (!mounted) return true;
      if (passi == null) {
        setState(() => _stato = 'Annullato');
        return true;
      }
      // Si richiede: mentre si preparavano i passi la connessione puo' essere caduta.
      final da = di.condivisibile?.call(d);
      if (da != null) {
        _host.text = d.host;
        _porta.text = '${d.porta}';
        _utente.text = da.utente;
        if (await _connetti(copiaDi: da.terminale, passi: passi.connessione()) == null) {
          _collegata = d;
          if (mounted) await _salvaRisposte(passi);
          return true;
        }
      }
      _avvisa('La connessione già aperta non accetta un\'altra shell: ne apro una nuova.');
      return !mounted;
    } catch (e) {
      if (mounted) setState(() => _stato = 'Errore: ${testoErrore(e)}');
      return true;
    }
  }

  /// Un tentativo già in corso, con le sue finestre aperte.
  bool _avvio = false;

  Future<void> _avviaDaAlbero({bool altre = false, ComandiTerminale? copiaDi, bool daSola = false}) async {
    final avvio = widget.comandi?.inAvvio;
    if (_avvio) return;
    _avvio = true;
    avvio?.value = true;
    try {
      await _collega(altre: altre, copiaDi: copiaDi, daSola: daSola);
    } on ServeUtente catch (e) {
      if (mounted) setState(() => _stato = '$e');
    } on SessioneDisattivata catch (e) {
      if (mounted) setState(() => _stato = '$e');
    } finally {
      _avvio = false;
      avvio?.value = false;
    }
  }

  /// Sessione dall'albero: impronta (nota o confermata), credenziali, connessione.
  Future<void> _collega({bool altre = false, ComandiTerminale? copiaDi, bool daSola = false}) async {
    final d = widget.rileggi?.call() ?? widget.dati!;
    if (copiaDi != null && (await _apriCopia(d, copiaDi) || !mounted)) return;
    setState(() => _stato = 'Verifica host...');
    final impronta = await improntaConfermata(
      context,
      tipo: 'ssh',
      host: d.host,
      porta: d.porta,
      archivio: widget.archivio,
      sonda: () => sondaImprontaSsh(host: d.host, porta: d.porta),
      errore: (e) => setState(() => _stato = 'Errore: $e'),
      daSola: daSola,
    );
    if (impronta == null || !mounted) {
      if (_stato == 'Verifica host...') setState(() => _stato = 'Annullato');
      return;
    }
    final PassiPreparati? passi;
    try {
      passi = d.protocollo != 'SSH' || widget.senzaPassi
          ? null
          : await preparaPassi(context, d, archivio: widget.archivio, alLogin: true, daSola: daSola);
    } on ServeUtente {
      rethrow;
    } catch (e) {
      if (mounted) setState(() => _stato = 'Errore: ${testoErrore(e)}');
      return;
    }
    if (!mounted) return;
    if (passi == null && !widget.senzaPassi) {
      setState(() => _stato = 'Annullato');
      return;
    }
    var connessa = false;
    final proseguita = await accedi(
      context,
      d,
      archivio: widget.archivio,
      altre: altre,
      daSola: daSola,
      prova: (c) async {
        _host.text = d.host;
        _porta.text = '${d.porta}';
        _impronta.text = impronta;
        _utente.text = c.utente;
        _password.text = c.metodo == 'password' ? c.password : '';
        _chiave.text = c.metodo == 'chiave' ? c.chiave : '';
        _passphrase.text = c.conPassphrase ? c.passphrase : '';
        final errore = await _connetti(
          vault: c.dalVault ? riferimento(d, widget.archivio, passphrase: c.conPassphrase) : null,
          passi: passi?.connessione(c),
          agente: c.metodo == 'agente' ? c.chiave : null,
          daSola: daSola,
          nota: c.metodo == 'dashlane' ? NotaDashlane(archivio: widget.archivio, nota: c.chiave) : null,
        );
        connessa = errore == null;
        if (connessa) _collegata = d;
        _password.clear();
        _passphrase.clear();
        return errore;
      },
    );
    if (!mounted) return;
    if (!proseguita) setState(() => _stato = 'Annullato');
    if (connessa && passi != null) await _salvaRisposte(passi);
  }

  Future<void> _salvaRisposte(PassiPreparati passi) async {
    String? esito;
    try {
      esito = await passi.salva(context);
    } catch (e) {
      esito = 'Risposte dei passi non salvate: ${testoErrore(e)}';
    }
    if (esito != null) _avvisa(esito);
  }

  void _avvisa(String testo) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  Future<void> _rieseguiPassi() async {
    final t = _remoto;
    // Host e porta sono quelli a cui si e' collegati, anche se nel frattempo la sessione e' cambiata.
    final d = _collegata ?? widget.dati;
    if (t == null || d == null) return;
    try {
      final passi = await preparaPassi(context, d, archivio: widget.archivio, alLogin: false);
      final lista = passi?.connessione();
      // Nel frattempo la connessione può essere caduta.
      if (passi == null || _remoto != t) return;
      if (lista == null) return _avvisa('Questa sessione non ha passi dopo il login');
      await t.eseguiPassi(passi: lista);
      await _salvaRisposte(passi);
    } catch (e) {
      _avvisa(testoErrore(e));
    }
    _vista.currentState?.requestKeyboard();
  }

  void _mostraPassi(StatoPassi? s) {
    setState(() => _passi = s?.fase == FasePassi.finita ? null : s);
    widget.comandi?.passi.value = passiInCorso(s);
  }

  /// `null` se la connessione riesce, altrimenti l'errore (già mostrato nel titolo).
  /// Con `vault` il segreto lo legge Rust; con `copiaDi` si usa quella connessione, senza accesso.
  /// `agente` è l'impronta della chiave da chiedere all'agente SSH, `nota` la nota di Dashlane con la chiave.
  Future<Object?> _connetti({
    RiferimentoVault? vault,
    PassiConnessione? passi,
    Terminale? copiaDi,
    String? agente,
    bool daSola = false,
    NotaDashlane? nota,
  }) async {
    var domanda = false;
    setState(() {
      _passi = null;
      _connessione = true;
      _stato = 'Connessione...';
    });
    try {
      final t = copiaDi != null
          ? await copiaDi.duplica(
              colonne: terminal.viewWidth,
              righe: terminal.viewHeight,
              passi: passi,
              segreti: _segreti,
            )
          : await Terminale.connetti(
              p: ParametriSsh(
                host: _host.text.trim(),
                porta: int.parse(_porta.text.trim()),
                improntaHost: _impronta.text.trim(),
                utente: _utente.text.trim(),
                password: _password.text,
                chiave: _chiave.text.trim(),
                passphrase: _passphrase.text,
                agente: agente,
                nota: nota,
                // Sempre in coda: usata solo se il server la chiede (MFA dopo chiave o password,
                // oppure server solo interattivi).
                interattiva: true,
                vault: vault,
                passi: passi,
              ),
              colonne: terminal.viewWidth,
              righe: terminal.viewHeight,
              segreti: _segreti,
              rispondi: (istruzioni, domande) {
                if (!daSola) return rispondiDomande(context, istruzioni, domande);
                domanda = true;
                return null;
              },
            );
      // Scheda chiusa mentre si collegava.
      if (!mounted) {
        await t.chiudi();
        return null;
      }
      // Bloccata mentre si collegava: prima di leggere, cosi' non parte nessun passo dopo il login.
      if (_chiusa) t.blocca(si: true);
      // I byte UTF-8 possono arrivare spezzati tra due pacchetti: decodifica a blocchi.
      final decodifica = const Utf8Decoder(allowMalformed: true).startChunkedConversion(_SinkTerminale(_ricevi));
      final durata = Stopwatch()..start();
      // Il codice d'uscita arriva solo se la shell termina regolarmente (qualunque sia il valore);
      // se cade la connessione non c'è, e la scheda resta aperta con l'output.
      var terminata = false;
      var haScritto = false;
      _flusso = t.uscita().listen((ev) {
        if (ev.dati.isNotEmpty) decodifica.add(ev.dati);
        if (ev.passi case final s?) _mostraPassi(s);
        if (ev.uscita != null) {
          terminata = true;
          setState(() => _stato = 'Uscita ${ev.uscita}');
        }
        if (ev.chiuso) {
          decodifica.close();
          _fermaRegistrazione();
          // Dopo la chiusura il canale non accetta piu' input ne' resize.
          terminal.onOutput = null;
          _mandaAi = null;
          _fermaRighe();
          _digitazione.azzera();
          _invioAi.azzera();
          terminal.onResize = null;
          _misura?.cancel();
          setState(() {
            _stato = terminata ? 'Sessione terminata' : 'Connessione interrotta';
            _remoto = null;
            widget.connessa?.value = false;
          });
          if (terminata && (haScritto || durata.elapsed >= _durataMinima)) widget.onTerminata?.call();
        }
      });
      final coda = CodaScritture<({String testo, bool utente})>(
        (d) => t.scrivi(dati: utf8.encode(d.testo), utente: d.utente),
      );
      terminal.onOutput = (testo) {
        if (_righe.attivo && !_mandaRiga && !_rispondeDaSolo && !_chiusa) {
          if (!testo.contains('\x03')) return _trattenuti.add(testo);
          _fermaRighe();
        }
        if (!_rispondeDaSolo && !_chiusa) {
          haScritto = true;
          _digitazione.digitato(testo);
          _invioAi.scritto(testo, agente: false);
        }
        // A scheda bloccata Rust scarta l'input dell'utente: qui non entra in coda, dove uscirebbe dopo lo sblocco.
        if (_rispondeDaSolo || !_chiusa) coda.aggiungi((testo: testo, utente: !_rispondeDaSolo));
      };
      _mandaAi = (testo) {
        if (!_chiusa) coda.aggiungi((testo: testo, utente: true));
      };
      terminal.onResize = (c, r, _, _) {
        _registrazione?.estrattore.larghezza = c;
        // Mentre si trascina un divisore il server riceve solo la misura finale.
        _misura?.cancel();
        _misura = Timer(const Duration(milliseconds: 120), () => t.ridimensiona(colonne: c, righe: r));
      };
      setState(() {
        _remoto = t;
        widget.connessa?.value = true;
        _stato = 'Connesso a ${_host.text}';
      });
      if (mounted && TestataRiquadro.puoPrendereTastiera(context)) _vista.currentState?.requestKeyboard();
      return null;
    } catch (e) {
      if (domanda) throw const ServeUtente('il server chiede una risposta, per esempio un codice');
      if (mounted) setState(() => _stato = 'Errore: ${testoErrore(e, host: _host.text.trim())}');
      return e;
    } finally {
      if (mounted) setState(() => _connessione = false);
    }
  }

  Future<void> _disconnetti() async {
    await _remoto?.chiudi();
  }

  @override
  void dispose() {
    caratteri.removeListener(_cambiatiCaratteri);
    widget.chiusa?.removeListener(_applicaBlocco);
    _fermaRegistrazione(avvisa: false);
    _misura?.cancel();
    _flusso?.cancel();
    _remoto?.chiudi();
    _focus.dispose();
    _mandaAi = null;
    _fermaRighe();
    _invioAi.chiudi();
    _selezione.dispose();
    super.dispose();
  }

  Widget _campo(TextEditingController c, String etichetta, {bool segreto = false, double larghezza = 160}) {
    return SizedBox(
      width: larghezza,
      child: TextField(
        key: Key('ssh:$etichetta'),
        controller: c,
        obscureText: segreto,
        decoration: InputDecoration(labelText: etichetta, isDense: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TestataRiquadro.sfondo(context),
      appBar: testataPagina(
        context,
        titolo: Text(
          widget.dati == null
              ? 'Terminale SSH · $_stato'
              : '${TestataRiquadro.of(context)?.nome ?? widget.dati!.nome} · $_stato',
          key: const Key('stato-ssh'),
        ),
        indietro: widget.dati == null,
      ),
      body: Column(
        children: [
          if (_remoto == null && widget.dati != null)
            Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    key: const Key('altre-credenziali'),
                    onPressed: _connessione ? null : () => _avviaDaAlbero(altre: true),
                    child: const Text('Altre credenziali'),
                  ),
                  TextButton(onPressed: _connessione ? null : _avviaDaAlbero, child: const Text('Connetti')),
                ],
              ),
            )
          else if (_remoto == null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  _campo(_host, 'host', larghezza: 200),
                  _campo(_porta, 'porta', larghezza: 70),
                  _campo(_impronta, 'impronta host', larghezza: 380),
                  _campo(_utente, 'utente', larghezza: 120),
                  _campo(_password, 'password', segreto: true),
                  _campo(_chiave, 'file chiave', larghezza: 220),
                  _campo(_passphrase, 'passphrase', segreto: true),
                  FilledButton(
                    key: const Key('connetti'),
                    onPressed: _connessione ? null : () => _connetti(),
                    child: const Text('Connetti'),
                  ),
                ],
              ),
            )
          else if (_passi != null || !(TestataRiquadro.of(context)?.nascosta ?? false))
            Row(
              children: [
                Expanded(
                  child: _passi == null
                      ? const SizedBox()
                      : StrisciaPassi(
                          stato: _passi!,
                          onFerma: () {
                            _remoto?.fermaPassi();
                            _vista.currentState?.requestKeyboard();
                          },
                          onChiudi: () {
                            _mostraPassi(null);
                            _vista.currentState?.requestKeyboard();
                          },
                        ),
                ),
                TextButton(onPressed: _disconnetti, child: const Text('Disconnetti')),
              ],
            ),
          Expanded(
            // Un clic ovunque nel terminale riprende focus e tastiera, anche se il gesto diventa
            // una selezione o il focus era passato all'albero o a un altro campo.
            child: Spento(
              attivo: TestataRiquadro.spentaIn(context),
              child: Listener(
                onPointerDown: (_) => _vista.currentState?.requestKeyboard(),
                child: CopiaSelezione(
                  terminal: terminal,
                  selezione: _selezione,
                  vista: _vista,
                  attiva: widget.copiaSelezione ?? () => true,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TerminalView(
                        terminal,
                        key: _vista,
                        focusNode: _focus,
                        // Dentro una scheda nuova prenderebbe la tastiera anche se non si vede.
                        autofocus: !widget.daSola,
                        textStyle: stileTerminale(caratteri.value.terminale, dimensione: _carattere),
                        theme: temaTerminale,
                        padding: const EdgeInsets.all(margineTerminale),
                        onKeyEvent: _tasto,
                        controller: _selezione,
                        shortcuts: _scorciatoie,
                        // Con vim, htop e simili che usano il mouse, il tasto destro va a loro.
                        onSecondaryTapUp: (_, _) {
                          if (widget.incollaDestro?.call() ?? true) _incolla();
                        },
                      ),
                      // Sopra il terminale ma trasparente ai clic: riceve la rotella prima dello scorrimento.
                      Listener(behavior: HitTestBehavior.translucent, onPointerSignal: _rotella),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SinkTerminale implements Sink<String> {
  _SinkTerminale(this.ricevi);
  final void Function(String) ricevi;

  @override
  void add(String data) => ricevi(data);

  @override
  void close() {}
}
