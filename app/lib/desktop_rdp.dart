// Spike passo 4 fase A: desktop remoto RDP (osf-rdp, IronRDP) collegato tramite flutter_rust_bridge.
// Il desktop arriva come fotogrammi RGBA interi; mouse e tastiera tornano come input RDP.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/appunti_rdp.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/scancode.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/rdp.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/vault.dart';
import 'package:osf_app/vista.dart';

/// Valori predefiniti del modulo, passabili con --dart-define (solo laboratorio).
class PredefinitiRdp {
  static const host = String.fromEnvironment('OSF_RDP_HOST', defaultValue: '127.0.0.1');
  static const porta = String.fromEnvironment('OSF_RDP_PORTA', defaultValue: '3389');
  static const impronta = String.fromEnvironment('OSF_RDP_IMPRONTA');
  static const utente = String.fromEnvironment('OSF_RDP_UTENTE', defaultValue: 'lab-user');
  static const password = String.fromEnvironment('OSF_RDP_PASSWORD');
  static const nla = bool.fromEnvironment('OSF_RDP_NLA');
}

class PaginaDesktopRdp extends StatefulWidget {
  /// Senza `dati` e' la pagina di prova con il modulo; con `dati` apre la sessione dell'albero
  /// con NLA (certificato al primo uso, credenziali chieste alla connessione).
  const PaginaDesktopRdp({
    super.key,
    this.dati,
    this.archivio,
    this.rileggi,
    this.altre = false,
    this.connessa,
    this.registratore,
    this.chiusa,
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

  /// Registrazione video, collegata solo dove il sistema la permette.
  final ComandiRegistrazione? registratore;

  /// Vero mentre la scheda o l'app sono bloccate (R15): tastiera e mouse non arrivano al desktop.
  final ValueListenable<bool>? chiusa;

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
  late bool _nla = widget.dati != null || PredefinitiRdp.nla;
  String? _dominio;

  DesktopRdp? _remoto;
  AppuntiCondivisi? _appunti;
  late final AppLifecycleListener _finestra;
  StreamSubscription<FotogrammaRdp>? _flusso;
  ui.Image? _immagine;
  FotogrammaRdp? _prossimo;

  /// Puntatore remoto: immagine e punto attivo, posizione del mouse nello spazio remoto.
  ui.Image? _forma;
  Offset _puntoAttivo = Offset.zero;
  Offset? _mouse;
  bool _puntatoreNascosto = false;
  bool _destroPremuto = false;
  bool _decodifica = false;
  int _fotogrammi = 0;
  String _stato = 'Non connesso';
  bool _connessione = false;

  /// Area del desktop in pixel fisici e scala dello schermo in percentuale: la risoluzione da avere.
  ({int larghezza, int altezza, int scala}) _misura = (larghezza: 1280, altezza: 800, scala: 100);
  Timer? _attesaMisura;

  /// Quando il riquadro diventa attivo la tastiera va al desktop, anche se si e' collegato mentre
  /// era attivo un altro.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final attiva = TestataRiquadro.of(context)?.attiva ?? true;
    if (attiva && _remoto != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && TestataRiquadro.puoPrendereTastiera(context)) _focus.requestFocus();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    widget.chiusa?.addListener(_applicaBlocco);
    _focus.addListener(_aggiornaAttiva);
    _finestra = AppLifecycleListener(onStateChange: (_) => _aggiornaAttiva());
    widget.registratore?.riconnetti = _avviaDaAlbero;
    if (videoDisponibile()) {
      widget.registratore
        ?..registra = _registra
        ..fermaRegistrazione = _fermaRegistrazione;
    }
    if (widget.dati != null) WidgetsBinding.instance.addPostFrameCallback((_) => _avviaDaAlbero(altre: widget.altre));
  }

  bool get _chiusa => widget.chiusa?.value ?? false;

  void _applicaBlocco() {
    _remoto?.blocca(si: _chiusa);
    if (!_chiusa && _remoto != null) TestataRiquadro.dopoSblocco(context, _focus.requestFocus);
    _aggiornaAttiva();
  }

  /// Gli appunti si condividono solo mentre la tastiera va a questo desktop e l'app e' in primo piano.
  void _aggiornaAttiva() {
    final stato = WidgetsBinding.instance.lifecycleState;
    _appunti?.attiva(!_chiusa && _focus.hasFocus && (stato == null || stato == AppLifecycleState.resumed));
  }

  Future<void> _registra(String percorso) async {
    if (_chiusa) throw StateError('sessione bloccata');
    final d = _remoto;
    if (d == null) throw StateError('sessione non collegata');
    await d.avviaVideo(file: percorso);
    // Nel frattempo la sessione puo' essere finita o la scheda chiusa: il file lo completa Rust.
    if (mounted && _remoto == d) widget.registratore?.registrazione.value = percorso;
  }

  bool _fermaRegistrazione() {
    final r = widget.registratore?.registrazione;
    if (r?.value == null) return true;
    r!.value = null;
    try {
      _remoto?.fermaVideo();
      return true;
    } catch (e) {
      _videoInterrotto(testoErrore(e));
      return false;
    }
  }

  void _videoInterrotto(String motivo) {
    if (!mounted) return;
    widget.registratore?.registrazione.value = null;
    try {
      // Finito il video vale la risoluzione chiesta nel frattempo.
      _remoto?.fermaVideo();
    } catch (_) {
      // Il motivo e' gia' noto.
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Registrazione interrotta: $motivo')));
  }

  /// Un tentativo già in corso, con le sue finestre aperte.
  bool _avvio = false;

  Future<void> _avviaDaAlbero({bool altre = false}) async {
    final avvio = widget.registratore?.inAvvio;
    if (_avvio) return;
    _avvio = true;
    avvio?.value = true;
    try {
      await _collega(altre: altre);
    } on SessioneDisattivata catch (e) {
      if (mounted) setState(() => _stato = '$e');
    } finally {
      _avvio = false;
      avvio?.value = false;
    }
  }

  /// Sessione dall'albero: certificato (noto o confermato), credenziali, connessione con NLA.
  Future<void> _collega({bool altre = false}) async {
    final d = widget.rileggi?.call() ?? widget.dati!;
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
    final proseguita = await accedi(
      context,
      d,
      archivio: widget.archivio,
      altre: altre,
      prova: (c) async {
        // DOMINIO\utente oppure utente@dominio restano all'utente; solo la prima forma separa il dominio.
        final parti = c.utente.split('\\');
        _dominio = parti.length == 2 ? parti[0] : null;
        _host.text = d.host;
        _porta.text = '${d.porta}';
        _impronta.text = impronta;
        _utente.text = parti.last;
        _password.text = c.password;
        final errore = await _connetti(vault: c.dalVault ? riferimento(d, widget.archivio, passphrase: false) : null);
        _password.clear();
        return errore;
      },
    );
    if (!proseguita && mounted) setState(() => _stato = 'Annullato');
  }

  /// `null` se la connessione riesce, altrimenti l'errore (già mostrato nel titolo).
  /// Con `vault` la password la legge Rust.
  Future<Object?> _connetti({RiferimentoVault? vault}) async {
    setState(() {
      _connessione = true;
      _stato = 'Connessione...';
    });
    try {
      final chiesta = _misura;
      final d = await DesktopRdp.connetti(
        p: ParametriRdp(
          host: _host.text.trim(),
          porta: int.parse(_porta.text.trim()),
          improntaCertificato: _impronta.text.trim(),
          utente: _utente.text.trim(),
          password: _password.text,
          dominio: _dominio,
          nla: _nla,
          vault: vault,
          appunti: widget.dati?.appunti ?? 'due versi',
        ),
        larghezza: chiesta.larghezza,
        altezza: chiesta.altezza,
        scala: chiesta.scala,
      );
      if (_chiusa) d.blocca(si: true);
      final appunti = AppuntiCondivisi(
        sequenza: DesktopRdp.sequenzaAppunti,
        attiva: (si) => d.attiva(attiva: si),
        offri: d.offriAppunti,
        rispondi: (t) => d.rispondiAppunti(testo: t),
      );
      _flusso = d.fotogrammi().listen((f) {
        if (f.appuntiRichiesti) {
          _chiusa ? appunti.rifiuta() : appunti.richiesti();
          return;
        }
        if (f.appunti case final testo?) {
          if (!_chiusa) appunti.ricevuti(testo);
          return;
        }
        if (f.videoInterrotto case final motivo?) {
          _videoInterrotto(motivo);
          if (!f.chiuso) return;
        }
        if (f.chiuso) {
          widget.registratore?.registrazione.value = null;
          setState(() {
            _stato = f.errore == null ? 'Disconnesso' : 'Disconnesso: ${f.errore}';
            _remoto = null;
            _appunti = null;
            widget.connessa?.value = false;
          });
          return;
        }
        final p = f.puntatore;
        if (p != null) {
          _aggiornaPuntatore(p);
          return;
        }
        _prossimo = f;
        _decodificaProssimo();
      });
      setState(() {
        _remoto = d;
        _appunti = appunti;
        widget.connessa?.value = true;
        _stato = 'Connesso a ${_host.text}';
      });
      if (_misura != chiesta) _chiediMisura();
      if (mounted && TestataRiquadro.puoPrendereTastiera(context)) _focus.requestFocus();
      _aggiornaAttiva();
      return null;
    } catch (e) {
      if (mounted) setState(() => _stato = 'Errore: ${testoErrore(e, host: _host.text.trim())}');
      return e;
    } finally {
      if (mounted) setState(() => _connessione = false);
    }
  }

  /// L'area e' cambiata: il server lo sa quando ci si ferma. Una finestra ridotta a icona non conta.
  void _aggiornaMisura(Size area, double densita) {
    final fisica = area * densita;
    if (!fisica.isFinite || fisica.shortestSide < 50) return;
    final nuova = (
      larghezza: fisica.width.floor().clamp(0, 8192),
      altezza: fisica.height.floor().clamp(0, 8192),
      scala: (densita * 100).round(),
    );
    if (nuova == _misura) return;
    _misura = nuova;
    _attesaMisura?.cancel();
    _attesaMisura = Timer(const Duration(milliseconds: 300), _chiediMisura);
  }

  void _chiediMisura() =>
      _remoto?.ridimensiona(larghezza: _misura.larghezza, altezza: _misura.altezza, scala: _misura.scala);

  /// Forma del puntatore remoto: freccia locale, nascosto o immagine disegnata sopra il desktop.
  void _aggiornaPuntatore(PuntatoreRdp p) {
    if (p.nascosto || p.predefinito || p.larghezza == 0 || p.altezza == 0) {
      setState(() {
        _forma?.dispose();
        _forma = null;
        _puntatoreNascosto = p.nascosto;
      });
      return;
    }
    ui.decodeImageFromPixels(p.rgba, p.larghezza, p.altezza, ui.PixelFormat.rgba8888, (img) {
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() {
        _forma?.dispose();
        _forma = img;
        _puntoAttivo = Offset(p.x.toDouble(), p.y.toDouble());
        _puntatoreNascosto = false;
      });
    });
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

  /// Tastiera: pressioni e rilasci per scancode del tasto fisico (come mstsc), cosi' il server
  /// applica il suo layout e modificatori e ripetizioni funzionano. Il testo Unicode resta solo
  /// come ripiego per i tasti senza scancode noto.
  KeyEventResult _tasto(FocusNode _, KeyEvent ev) {
    final d = _remoto;
    if (d == null) return KeyEventResult.ignored;
    if (ev is KeyDownEvent) _appunti?.controlla();
    final s = scancodeDi(ev.physicalKey);
    if (s != null) {
      d.scancode(codice: s.$1, esteso: s.$2, premuto: ev is! KeyUpEvent);
      return KeyEventResult.handled;
    }
    if (ev is KeyUpEvent) return KeyEventResult.ignored;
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
    if (_forma != null) setState(() => _mouse = p);
    _remoto?.mouse(x: p.dx.clamp(0, img.width - 1).round(), y: p.dy.clamp(0, img.height - 1).round());
  }

  @override
  void dispose() {
    widget.chiusa?.removeListener(_applicaBlocco);
    _finestra.dispose();
    _attesaMisura?.cancel();
    _flusso?.cancel();
    // Chiudendo la sessione Rust completa anche il video.
    _remoto?.chiudi();
    _immagine?.dispose();
    _forma?.dispose();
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

  Widget _desktop(Size area, double densita) {
    final img = _immagine;
    if (img == null) return const Center(child: CircularProgressIndicator());
    // Alla misura del riquadro (larghezza pari, quindi fino a due pixel in meno) ogni pixel remoto
    // ne occupa uno dello schermo; altrimenti il desktop si scala.
    final fisica = area * densita;
    final esatta = (fisica.width - img.width).abs() < 2 && (fisica.height - img.height).abs() < 2;
    if (!esatta) return Center(child: _immagineRemota(img, FilterQuality.medium));
    return Align(
      alignment: Alignment.topLeft,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: 0,
        minHeight: 0,
        maxWidth: img.width / densita,
        maxHeight: img.height / densita,
        child: _immagineRemota(img, FilterQuality.none),
      ),
    );
  }

  Widget _immagineRemota(ui.Image img, FilterQuality qualita) {
    // FittedBox scala il desktop; il Listener riceve le coordinate gia' nello spazio remoto.
    return FittedBox(
      child: SizedBox(
        width: img.width.toDouble(),
        height: img.height.toDouble(),
        child: MouseRegion(
          // Con una forma remota il cursore locale sparisce e si disegna quella del server.
          cursor: _forma != null || _puntatoreNascosto ? SystemMouseCursors.none : SystemMouseCursors.basic,
          onExit: (_) => setState(() => _mouse = null),
          child: Listener(
            onPointerHover: (e) => _posizione(e.localPosition),
            onPointerMove: (e) => _posizione(e.localPosition),
            onPointerDown: (e) {
              _focus.requestFocus();
              _appunti?.controlla();
              _posizione(e.localPosition);
              _destroPremuto = e.buttons == kSecondaryMouseButton;
              _remoto?.pulsante(destro: _destroPremuto, premuto: true);
            },
            onPointerUp: (e) => _remoto?.pulsante(destro: _destroPremuto, premuto: false),
            onPointerSignal: (e) {
              // Maiusc+rotella scorre la griglia, se c'e' da scorrere.
              final griglia =
                  (TestataRiquadro.of(context)?.scorre ?? false) && HardwareKeyboard.instance.isShiftPressed;
              if (e is PointerScrollEvent && !griglia) {
                _remoto?.rotella(verticale: e.scrollDelta.dy > 0 ? -120 : 120);
              }
            },
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                RawImage(key: const Key('rdp-immagine'), image: img, filterQuality: qualita),
                if (_forma != null && _mouse != null)
                  Positioned(
                    left: _mouse!.dx - _puntoAttivo.dx,
                    top: _mouse!.dy - _puntoAttivo.dy,
                    child: IgnorePointer(
                      child: RawImage(key: const Key('rdp-puntatore'), image: _forma),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final densita = MediaQuery.devicePixelRatioOf(context);
    return Scaffold(
      backgroundColor: TestataRiquadro.sfondo(context),
      appBar: testataPagina(
        context,
        titolo: Text(
          widget.dati == null
              ? 'Desktop RDP · $_stato'
              : '${TestataRiquadro.of(context)?.nome ?? widget.dati!.nome} · $_stato',
          key: const Key('stato-rdp'),
        ),
        indietro: widget.dati == null,
        azioni: [
          if (_remoto != null) ...[
            // Contatore diagnostico, solo nella pagina di prova del laboratorio.
            if (widget.dati == null) Center(child: Text('fotogrammi: $_fotogrammi', key: const Key('rdp-fotogrammi'))),
            TextButton(onPressed: () => _remoto?.chiudi(), child: const Text('Disconnetti')),
          ],
        ],
      ),
      body: LayoutBuilder(
        key: const Key('rdp-area'),
        builder: (context, vincoli) {
          _aggiornaMisura(vincoli.biggest, densita);
          return _corpo(vincoli.biggest, densita);
        },
      ),
    );
  }

  Widget _corpo(Size area, double densita) {
    return _remoto == null && widget.dati != null
        ? Align(
            alignment: Alignment.topRight,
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
        : Focus(focusNode: _focus, onKeyEvent: _tasto, child: _desktop(area, densita));
  }
}
