// Spike passo 3b: terminale SSH (xterm.dart) collegato a osf-ssh tramite flutter_rust_bridge.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/menu.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';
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
class ComandiTerminale {
  VoidCallback? copia;
  VoidCallback? incolla;
  VoidCallback? selezionaTutto;

  /// Punti da aggiungere al carattere; 0 = dimensione normale.
  void Function(int punti)? zoom;

  /// Avvia la registrazione dell'output nel file dato; lancia un errore se non si puo' scrivere.
  void Function(String percorso)? registra;
  VoidCallback? fermaRegistrazione;

  /// File in cui si sta registrando, `null` se ferma.
  final registrazione = ValueNotifier<String?>(null);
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
    this.connessa,
    this.onTerminata,
    this.comandi,
  });

  final DatiConnessione? dati;
  final String? archivio;

  /// Rilegge i dati dall'albero a ogni connessione: profilo e proprietà possono essere cambiati
  /// dopo l'apertura della scheda.
  final DatiConnessione Function()? rileggi;

  /// Alla prima connessione mostra subito la finestra completa delle credenziali.
  final bool altre;

  /// Vero mentre la sessione è collegata: lo legge chi chiude più schede insieme.
  final ValueNotifier<bool>? connessa;

  /// La shell remota è terminata da sé (exit, Ctrl+D): la scheda si può chiudere.
  final VoidCallback? onTerminata;

  final ComandiTerminale? comandi;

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

  final terminal = Terminal(maxLines: 10000);
  final _vista = GlobalKey<TerminalViewState>(debugLabel: 'terminale');
  final _focus = FocusNode(debugLabel: 'terminale');
  Terminale? _remoto;
  StreamSubscription<EventoTerminale>? _flusso;
  String _stato = 'Non connesso';
  bool _connessione = false;

  /// Dimensione del carattere di questa scheda: Ctrl+rotella la cambia, Ctrl+0 la ripristina.
  double _carattere = stileTerminale.fontSize;
  static const _carattereMin = 7.0;
  static const _carattereMax = 36.0;

  /// Sotto questa durata una shell che termina è quasi sempre un rifiuto (account disabilitato,
  /// comando forzato): la scheda resta aperta, così il messaggio si legge.
  static const _durataMinima = Duration(seconds: 2);

  final _selezione = TerminalController();

  /// Come quelle di xterm, ma Ctrl+A resta al server (inizio riga, prefisso di screen e tmux).
  static final Map<ShortcutActivator, Intent> _scorciatoie = {
    scCopia: CopySelectionTextIntent.copy,
    scIncolla: const PasteTextIntent(SelectionChangedCause.keyboard),
    const SingleActivator(LogicalKeyboardKey.keyV, control: true): const PasteTextIntent(
      SelectionChangedCause.keyboard,
    ),
    scTutto: const SelectAllTextIntent(SelectionChangedCause.keyboard),
  };

  Registrazione? _registrazione;

  void _registra(String percorso) {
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
  void _fermaRegistrazione({bool avvisa = true}) {
    final r = _registrazione;
    if (r == null) return;
    _registrazione = null;
    try {
      r.chiudi();
    } catch (e) {
      if (avvisa) _erroreRegistrazione(e);
    }
    if (avvisa) widget.comandi?.registrazione.value = null;
  }

  /// Testo arrivato dal server: allo schermo e, se attiva, alla registrazione.
  void _ricevi(String dati) {
    terminal.write(dati);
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

  void _copia() {
    final s = _selezione.selection;
    if (s != null) Clipboard.setData(ClipboardData(text: terminal.buffer.getText(s)));
  }

  Future<void> _incolla() async {
    final testo = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (testo == null || !mounted) return;
    terminal.paste(testo);
    _selezione.clearSelection();
  }

  void _selezionaTutto() {
    final b = terminal.buffer;
    _selezione.setSelection(
      b.createAnchor(0, b.height - terminal.viewHeight),
      b.createAnchor(terminal.viewWidth, b.height - 1),
      mode: SelectionMode.line,
    );
  }

  void _zoom(int punti) => setState(() {
    _carattere = punti == 0
        ? stileTerminale.fontSize
        : (_carattere + punti).clamp(_carattereMin, _carattereMax).toDouble();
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

  @override
  void initState() {
    super.initState();
    widget.comandi
      ?..copia = _copia
      ..incolla = _incolla
      ..selezionaTutto = _selezionaTutto
      ..zoom = _zoom
      ..registra = _registra
      ..fermaRegistrazione = _fermaRegistrazione;
    if (widget.dati != null) WidgetsBinding.instance.addPostFrameCallback((_) => _avviaDaAlbero(altre: widget.altre));
  }

  /// Sessione dall'albero: impronta (nota o confermata), credenziali, connessione.
  Future<void> _avviaDaAlbero({bool altre = false}) async {
    final d = widget.rileggi?.call() ?? widget.dati!;
    setState(() => _stato = 'Verifica host...');
    final impronta = await improntaConfermata(
      context,
      tipo: 'ssh',
      host: d.host,
      porta: d.porta,
      archivio: widget.archivio,
      sonda: () => sondaImprontaSsh(host: d.host, porta: d.porta),
      errore: (e) => setState(() => _stato = 'Errore: $e'),
    );
    if (impronta == null || !mounted) {
      if (_stato == 'Verifica host...') setState(() => _stato = 'Annullato');
      return;
    }
    final proseguita = await accedi(
      context,
      d,
      archivio: widget.archivio,
      altre: altre,
      prova: (c) async {
        _host.text = d.host;
        _porta.text = '${d.porta}';
        _impronta.text = impronta;
        _utente.text = c.utente;
        _password.text = c.metodo == 'password' ? c.password : '';
        _chiave.text = c.metodo == 'chiave' ? c.chiave : '';
        _passphrase.text = c.metodo == 'chiave' ? c.passphrase : '';
        final errore = await _connetti(vault: c.dalVault ? riferimento(d, widget.archivio) : null);
        _password.clear();
        _passphrase.clear();
        return errore;
      },
    );
    if (!proseguita && mounted) setState(() => _stato = 'Annullato');
  }

  /// `null` se la connessione riesce, altrimenti l'errore (già mostrato nel titolo).
  /// Con `vault` il segreto lo legge Rust.
  Future<Object?> _connetti({RiferimentoVault? vault}) async {
    setState(() {
      _connessione = true;
      _stato = 'Connessione...';
    });
    try {
      final t = await Terminale.connetti(
        p: ParametriSsh(
          host: _host.text.trim(),
          porta: int.parse(_porta.text.trim()),
          improntaHost: _impronta.text.trim(),
          utente: _utente.text.trim(),
          password: _password.text,
          chiave: _chiave.text.trim(),
          passphrase: _passphrase.text,
          // Sempre in coda: usata solo se il server la chiede (MFA dopo chiave o password,
          // oppure server solo interattivi).
          interattiva: true,
          vault: vault,
        ),
        colonne: terminal.viewWidth,
        righe: terminal.viewHeight,
        rispondi: (istruzioni, domande) => rispondiDomande(context, istruzioni, domande),
      );
      // I byte UTF-8 possono arrivare spezzati tra due pacchetti: decodifica a blocchi.
      final decodifica = const Utf8Decoder(allowMalformed: true).startChunkedConversion(_SinkTerminale(_ricevi));
      final durata = Stopwatch()..start();
      // Il codice d'uscita arriva solo se la shell termina regolarmente (qualunque sia il valore);
      // se cade la connessione non c'è, e la scheda resta aperta con l'output.
      var terminata = false;
      _flusso = t.uscita().listen((ev) {
        if (ev.dati.isNotEmpty) decodifica.add(ev.dati);
        if (ev.uscita != null) {
          terminata = true;
          setState(() => _stato = 'Uscita ${ev.uscita}');
        }
        if (ev.chiuso) {
          decodifica.close();
          _fermaRegistrazione();
          // Dopo la chiusura il canale non accetta piu' input ne' resize.
          terminal.onOutput = null;
          terminal.onResize = null;
          setState(() {
            _stato = terminata ? 'Sessione terminata' : 'Connessione interrotta';
            _remoto = null;
            widget.connessa?.value = false;
          });
          if (terminata && durata.elapsed >= _durataMinima) widget.onTerminata?.call();
        }
      });
      terminal.onOutput = (testo) => t.scrivi(dati: utf8.encode(testo));
      terminal.onResize = (c, r, _, _) {
        _registrazione?.estrattore.larghezza = c;
        t.ridimensiona(colonne: c, righe: r);
      };
      setState(() {
        _remoto = t;
        widget.connessa?.value = true;
        _stato = 'Connesso a ${_host.text}';
      });
      _vista.currentState?.requestKeyboard();
      return null;
    } catch (e) {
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
    _fermaRegistrazione(avvisa: false);
    _flusso?.cancel();
    _remoto?.chiudi();
    _focus.dispose();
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
      appBar: AppBar(
        title: Text(
          widget.dati == null ? 'Terminale SSH · $_stato' : '${widget.dati!.nome} · $_stato',
          key: const Key('stato-ssh'),
        ),
        automaticallyImplyLeading: widget.dati == null,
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
                    onPressed: _connessione ? null : _connetti,
                    child: const Text('Connetti'),
                  ),
                ],
              ),
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _disconnetti, child: const Text('Disconnetti')),
            ),
          Expanded(
            // Un clic ovunque nel terminale riprende focus e tastiera, anche se il gesto diventa
            // una selezione o il focus era passato all'albero o a un altro campo.
            child: Listener(
              onPointerDown: (_) => _vista.currentState?.requestKeyboard(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TerminalView(
                    terminal,
                    key: _vista,
                    focusNode: _focus,
                    autofocus: true,
                    textStyle: TerminalStyle(fontSize: _carattere, fontFamily: Osf.mono),
                    theme: temaTerminale,
                    padding: const EdgeInsets.all(6),
                    onKeyEvent: _tasto,
                    controller: _selezione,
                    shortcuts: _scorciatoie,
                  ),
                  // Sopra il terminale ma trasparente ai clic: riceve la rotella prima dello scorrimento.
                  Listener(behavior: HitTestBehavior.translucent, onPointerSignal: _rotella),
                ],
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
