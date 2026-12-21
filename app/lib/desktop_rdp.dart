// Spike passo 4 fase A: desktop remoto RDP (osf-rdp, IronRDP) collegato tramite flutter_rust_bridge.
// Il desktop arriva come fotogrammi RGBA interi; mouse e tastiera tornano come input RDP.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/rdp.dart';

/// Valori predefiniti del modulo, passabili con --dart-define (solo laboratorio).
class PredefinitiRdp {
  static const host = String.fromEnvironment('OSF_RDP_HOST', defaultValue: '127.0.0.1');
  static const porta = String.fromEnvironment('OSF_RDP_PORTA', defaultValue: '3389');
  static const impronta = String.fromEnvironment('OSF_RDP_IMPRONTA');
  static const utente = String.fromEnvironment('OSF_RDP_UTENTE', defaultValue: 'lab-user');
  static const password = String.fromEnvironment('OSF_RDP_PASSWORD');
}

/// Scancode PC/AT (set 1) dei tasti che non producono testo: (codice, esteso).
final _scancode = <LogicalKeyboardKey, (int, bool)>{
  LogicalKeyboardKey.enter: (0x1c, false),
  LogicalKeyboardKey.backspace: (0x0e, false),
  LogicalKeyboardKey.tab: (0x0f, false),
  LogicalKeyboardKey.escape: (0x01, false),
  LogicalKeyboardKey.arrowUp: (0x48, true),
  LogicalKeyboardKey.arrowDown: (0x50, true),
  LogicalKeyboardKey.arrowLeft: (0x4b, true),
  LogicalKeyboardKey.arrowRight: (0x4d, true),
  LogicalKeyboardKey.home: (0x47, true),
  LogicalKeyboardKey.end: (0x4f, true),
  LogicalKeyboardKey.delete: (0x53, true),
  LogicalKeyboardKey.pageUp: (0x49, true),
  LogicalKeyboardKey.pageDown: (0x51, true),
};

class PaginaDesktopRdp extends StatefulWidget {
  /// Senza `dati` e' la pagina di prova con il modulo; con `dati` apre la sessione dell'albero
  /// con NLA (certificato al primo uso, credenziali chieste alla connessione).
  const PaginaDesktopRdp({super.key, this.dati, this.archivio});

  final DatiConnessione? dati;
  final String? archivio;

  @override
  State<PaginaDesktopRdp> createState() => _PaginaDesktopRdpState();
}

class _PaginaDesktopRdpState extends State<PaginaDesktopRdp> {
  final _host = TextEditingController(text: PredefinitiRdp.host);
  final _porta = TextEditingController(text: PredefinitiRdp.porta);
  final _impronta = TextEditingController(text: PredefinitiRdp.impronta);
  final _utente = TextEditingController(text: PredefinitiRdp.utente);
  final _password = TextEditingController(text: PredefinitiRdp.password);
  final _focus = FocusNode(debugLabel: 'desktop-rdp');
  late bool _nla = widget.dati != null;
  String? _dominio;

  DesktopRdp? _remoto;
  StreamSubscription<FotogrammaRdp>? _flusso;
  ui.Image? _immagine;
  FotogrammaRdp? _prossimo;
  bool _decodifica = false;
  int _fotogrammi = 0;
  String _stato = 'Non connesso';
  bool _connessione = false;

  @override
  void initState() {
    super.initState();
    if (widget.dati != null) WidgetsBinding.instance.addPostFrameCallback((_) => _avviaDaAlbero());
  }

  /// Sessione dall'albero: certificato (noto o confermato), credenziali, connessione con NLA.
  Future<void> _avviaDaAlbero() async {
    final d = widget.dati!;
    setState(() => _stato = 'Verifica certificato...');
    final impronta = await improntaConfermata(
      context,
      tipo: 'rdp',
      host: d.host,
      porta: d.porta,
      archivio: widget.archivio,
      sonda: () => sondaImprontaRdp(host: d.host, porta: d.porta, nla: _nla),
      errore: (e) => setState(() => _stato = 'Errore: $e'),
    );
    if (impronta == null || !mounted) {
      if (_stato.startsWith('Verifica')) setState(() => _stato = 'Annullato');
      return;
    }
    final c = await chiediCredenziali(context, d);
    if (c == null) {
      setState(() => _stato = 'Annullato');
      return;
    }
    // DOMINIO\utente oppure utente@dominio restano all'utente; solo la prima forma separa il dominio.
    final parti = c.utente.split('\\');
    _dominio = parti.length == 2 ? parti[0] : null;
    _host.text = d.host;
    _porta.text = '${d.porta}';
    _impronta.text = impronta;
    _utente.text = parti.last;
    _password.text = c.password;
    await _connetti();
    _password.clear();
  }

  Future<void> _connetti() async {
    setState(() {
      _connessione = true;
      _stato = 'Connessione...';
    });
    try {
      final d = await DesktopRdp.connetti(
        p: ParametriRdp(
          host: _host.text.trim(),
          porta: int.parse(_porta.text.trim()),
          improntaCertificato: _impronta.text.trim(),
          utente: _utente.text.trim(),
          password: _password.text,
          dominio: _dominio,
          nla: _nla,
        ),
        larghezza: 1280,
        altezza: 800,
      );
      _flusso = d.fotogrammi().listen((f) {
        if (f.chiuso) {
          setState(() {
            _stato = f.errore == null ? 'Disconnesso' : 'Disconnesso: ${f.errore}';
            _remoto = null;
          });
          return;
        }
        _prossimo = f;
        _decodificaProssimo();
      });
      setState(() {
        _remoto = d;
        _stato = 'Connesso a ${_host.text}';
      });
      _focus.requestFocus();
    } catch (e) {
      setState(() => _stato = 'Errore: ${testoErrore(e, host: _host.text.trim())}');
    } finally {
      setState(() => _connessione = false);
    }
  }

  /// Decodifica un fotogramma alla volta; quelli arrivati nel frattempo restano solo l'ultimo.
  void _decodificaProssimo() {
    final f = _prossimo;
    if (_decodifica || f == null) return;
    _prossimo = null;
    _decodifica = true;
    ui.decodeImageFromPixels(f.rgba, f.larghezza, f.altezza, ui.PixelFormat.rgba8888, (img) {
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() {
        _immagine?.dispose();
        _immagine = img;
        _fotogrammi++;
      });
      _decodifica = false;
      _decodificaProssimo();
    });
  }

  KeyEventResult _tasto(FocusNode _, KeyEvent ev) {
    final d = _remoto;
    if (d == null || ev is KeyUpEvent) return KeyEventResult.ignored;
    final s = _scancode[ev.logicalKey];
    if (s != null) {
      d.tasto(codice: s.$1, esteso: s.$2);
      return KeyEventResult.handled;
    }
    final c = ev.character;
    if (c != null && c.isNotEmpty && c.codeUnitAt(0) >= 0x20) {
      d.testo(testo: c);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _posizione(Offset p) {
    final img = _immagine;
    if (img == null) return;
    _remoto?.mouse(x: p.dx.clamp(0, img.width - 1).round(), y: p.dy.clamp(0, img.height - 1).round());
  }

  @override
  void dispose() {
    _flusso?.cancel();
    _remoto?.chiudi();
    _immagine?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Widget _campo(TextEditingController c, String etichetta, {bool segreto = false, double larghezza = 160}) {
    return SizedBox(
      width: larghezza,
      child: TextField(
        key: Key('rdp:$etichetta'),
        controller: c,
        obscureText: segreto,
        decoration: InputDecoration(labelText: etichetta, isDense: true),
      ),
    );
  }

  Widget _desktop() {
    final img = _immagine;
    if (img == null) return const Center(child: CircularProgressIndicator());
    // FittedBox scala il desktop; il Listener riceve le coordinate gia' nello spazio remoto.
    return FittedBox(
      child: SizedBox(
        width: img.width.toDouble(),
        height: img.height.toDouble(),
        child: Listener(
          onPointerHover: (e) => _posizione(e.localPosition),
          onPointerMove: (e) => _posizione(e.localPosition),
          onPointerDown: (e) {
            _focus.requestFocus();
            _posizione(e.localPosition);
            _remoto?.pulsante(destro: e.buttons == kSecondaryMouseButton, premuto: true);
          },
          onPointerUp: (e) => _remoto?.pulsante(destro: false, premuto: false),
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              _remoto?.rotella(verticale: e.scrollDelta.dy > 0 ? -120 : 120);
            }
          },
          child: RawImage(key: const Key('rdp-immagine'), image: img),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.dati == null ? 'Desktop RDP · $_stato' : '${widget.dati!.nome} · $_stato',
          key: const Key('stato-rdp'),
        ),
        automaticallyImplyLeading: widget.dati == null,
        actions: [
          if (_remoto != null) ...[
            Center(child: Text('fotogrammi: $_fotogrammi', key: const Key('rdp-fotogrammi'))),
            TextButton(onPressed: () => _remoto?.chiudi(), child: const Text('Disconnetti')),
          ],
        ],
      ),
      body: _remoto == null && widget.dati != null
          ? Align(
              alignment: Alignment.topRight,
              child: TextButton(onPressed: _connessione ? null : _avviaDaAlbero, child: const Text('Connetti')),
            )
          : _remoto == null
          ? Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  _campo(_host, 'host', larghezza: 200),
                  _campo(_porta, 'porta', larghezza: 70),
                  _campo(_impronta, 'impronta certificato', larghezza: 420),
                  _campo(_utente, 'utente', larghezza: 120),
                  _campo(_password, 'password', segreto: true),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(value: _nla, onChanged: (v) => setState(() => _nla = v ?? false)),
                      const Text('NLA'),
                    ],
                  ),
                  FilledButton(
                    key: const Key('connetti-rdp'),
                    onPressed: _connessione ? null : _connetti,
                    child: const Text('Connetti'),
                  ),
                ],
              ),
            )
          : Focus(focusNode: _focus, autofocus: true, onKeyEvent: _tasto, child: _desktop()),
    );
  }
}
