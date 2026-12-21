// Spike passo 3b: terminale SSH (xterm.dart) collegato a osf-ssh tramite flutter_rust_bridge.

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/tema.dart';
import 'package:xterm/xterm.dart';

/// Valori predefiniti del modulo, passabili con --dart-define (solo laboratorio).
class PredefinitiSsh {
  static const host = String.fromEnvironment('OSF_SSH_HOST', defaultValue: '127.0.0.1');
  static const porta = String.fromEnvironment('OSF_SSH_PORTA', defaultValue: '22');
  static const impronta = String.fromEnvironment('OSF_SSH_IMPRONTA');
  static const utente = String.fromEnvironment('OSF_SSH_UTENTE', defaultValue: 'lab-user');
  static const password = String.fromEnvironment('OSF_SSH_PASSWORD');
}

class PaginaTerminale extends StatefulWidget {
  /// Senza `dati` e' la pagina di prova con il modulo; con `dati` apre la sessione dell'albero
  /// (impronta al primo uso, credenziali chieste alla connessione).
  const PaginaTerminale({super.key, this.dati, this.archivio});

  final DatiConnessione? dati;
  final String? archivio;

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

  @override
  void initState() {
    super.initState();
    if (widget.dati != null) WidgetsBinding.instance.addPostFrameCallback((_) => _avviaDaAlbero());
  }

  /// Sessione dall'albero: impronta (nota o confermata), credenziali, connessione.
  Future<void> _avviaDaAlbero() async {
    final d = widget.dati!;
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
    final c = await chiediCredenziali(context, d);
    if (c == null) {
      setState(() => _stato = 'Annullato');
      return;
    }
    _host.text = d.host;
    _porta.text = '${d.porta}';
    _impronta.text = impronta;
    _utente.text = c.utente;
    _password.text = c.metodo == 'password' ? c.password : '';
    _chiave.text = c.metodo == 'chiave' ? c.chiave : '';
    _passphrase.text = c.metodo == 'chiave' ? c.passphrase : '';
    await _connetti();
    _password.clear();
    _passphrase.clear();
  }

  Future<void> _connetti() async {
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
        ),
        colonne: terminal.viewWidth,
        righe: terminal.viewHeight,
        rispondi: (istruzioni, domande) => rispondiDomande(context, istruzioni, domande),
      );
      // I byte UTF-8 possono arrivare spezzati tra due pacchetti: decodifica a blocchi.
      final decodifica = const Utf8Decoder(allowMalformed: true).startChunkedConversion(_SinkTerminale(terminal));
      _flusso = t.uscita().listen((ev) {
        if (ev.dati.isNotEmpty) decodifica.add(ev.dati);
        if (ev.uscita != null) setState(() => _stato = 'Uscita ${ev.uscita}');
        if (ev.chiuso) {
          decodifica.close();
          // Dopo la chiusura il canale non accetta piu' input ne' resize.
          terminal.onOutput = null;
          terminal.onResize = null;
          setState(() {
            _stato = 'Disconnesso';
            _remoto = null;
          });
        }
      });
      terminal.onOutput = (testo) => t.scrivi(dati: utf8.encode(testo));
      terminal.onResize = (c, r, _, _) => t.ridimensiona(colonne: c, righe: r);
      setState(() {
        _remoto = t;
        _stato = 'Connesso a ${_host.text}';
      });
      _vista.currentState?.requestKeyboard();
    } catch (e) {
      setState(() => _stato = 'Errore: ${testoErrore(e, host: _host.text.trim())}');
    } finally {
      setState(() => _connessione = false);
    }
  }

  Future<void> _disconnetti() async {
    await _remoto?.chiudi();
  }

  @override
  void dispose() {
    _flusso?.cancel();
    _remoto?.chiudi();
    _focus.dispose();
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
              child: TextButton(onPressed: _connessione ? null : _avviaDaAlbero, child: const Text('Connetti')),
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
              child: TerminalView(
                terminal,
                key: _vista,
                focusNode: _focus,
                autofocus: true,
                textStyle: stileTerminale,
                theme: temaTerminale,
                padding: const EdgeInsets.all(6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SinkTerminale implements Sink<String> {
  _SinkTerminale(this.terminal);
  final Terminal terminal;

  @override
  void add(String data) => terminal.write(data);

  @override
  void close() {}
}
