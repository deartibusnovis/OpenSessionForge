// Trascinare una sessione dell'elenco in un'altra cartella. Qui solo il gesto: cosa succede al rilascio
// lo decide chi usa il widget.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';

/// Per annullare il trascinamento in corso da fuori (Esc).
class ControlloTrascina {
  _TrascinaSessioniState? _stato;

  bool get attivo => _stato?._presa != null;
  void annulla() => _stato?._fine();
}

/// Circonda un elenco di righe alte uguali. Solo con il mouse: con il dito l'elenco scorre.
class TrascinaSessioni extends StatefulWidget {
  const TrascinaSessioni({
    super.key,
    required this.controllo,
    required this.scorri,
    required this.voci,
    required this.altezzaRiga,
    required this.margine,
    required this.cartellaDi,
    required this.chiusa,
    required this.onApri,
    required this.onRilascio,
    required this.builder,
  });

  final ControlloTrascina controllo;
  final ScrollController scorri;

  /// Le righe mostrate, nell'ordine.
  final List<VoceAlbero> voci;
  final double altezzaRiga;

  /// Spazio sopra la prima riga.
  final double margine;

  /// La cartella stessa, o quella che contiene la sessione.
  final VoceAlbero? Function(VoceAlbero v) cartellaDi;
  final bool Function(VoceAlbero cartella) chiusa;

  /// Il puntatore si e' fermato su una cartella chiusa.
  final void Function(VoceAlbero cartella) onApri;
  final void Function(VoceAlbero sessione, VoceAlbero cartella) onRilascio;

  /// L'elenco, con l'identificativo della cartella in cui finirebbe la sessione.
  final Widget Function(BuildContext context, String? destinazione) builder;

  static const attesaApertura = Duration(milliseconds: 700);

  @override
  State<TrascinaSessioni> createState() => _TrascinaSessioniState();
}

class _TrascinaSessioniState extends State<TrascinaSessioni> {
  final _etichetta = OverlayPortalController();
  VoceAlbero? _presa;
  VoceAlbero? _destinazione;
  Offset _qui = Offset.zero;
  Offset _schermo = Offset.zero;

  /// Cartella chiusa sotto il puntatore, in attesa di aprirsi.
  String? _inAttesa;
  Timer? _apertura;
  Timer? _scorrimento;

  @override
  void initState() {
    super.initState();
    widget.controllo._stato = this;
  }

  @override
  void didUpdateWidget(TrascinaSessioni vecchio) {
    super.didUpdateWidget(vecchio);
    widget.controllo._stato = this;
    // Aprendo una cartella cambiano le righe sotto il puntatore fermo.
    if (_presa == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _presa != null) setState(_cerca);
    });
  }

  @override
  void dispose() {
    _apertura?.cancel();
    _scorrimento?.cancel();
    if (widget.controllo._stato == this) widget.controllo._stato = null;
    super.dispose();
  }

  VoceAlbero? _riga(Offset p) {
    if (!widget.scorri.hasClients || !(Offset.zero & context.size!).contains(p)) return null;
    final i = ((p.dy + widget.scorri.offset - widget.margine) / widget.altezzaRiga).floor();
    return i >= 0 && i < widget.voci.length ? widget.voci[i] : null;
  }

  void _inizia(DragStartDetails d) {
    final v = _riga(d.localPosition);
    if (v == null || v.cartella) return;
    _etichetta.show();
    _scorrimento = Timer.periodic(const Duration(milliseconds: 30), (_) => _scorri());
    setState(() {
      _presa = v;
      _muovi(d.localPosition, d.globalPosition);
    });
  }

  void _muovi(Offset qui, Offset schermo) {
    _qui = qui;
    _schermo = schermo;
    _cerca();
  }

  /// Aggiorna cartella d'arrivo e attesa in base alla riga sotto il puntatore.
  void _cerca() {
    final riga = _riga(_qui);
    final cartella = riga == null ? null : widget.cartellaDi(riga);
    _destinazione = cartella?.id == widget.cartellaDi(_presa!)?.id ? null : cartella;
    final chiusa = riga != null && riga.cartella && widget.chiusa(riga) ? riga : null;
    if (chiusa?.id == _inAttesa) return;
    _inAttesa = chiusa?.id;
    _apertura?.cancel();
    if (chiusa != null) _apertura = Timer(TrascinaSessioni.attesaApertura, () => widget.onApri(chiusa));
  }

  /// Vicino al bordo alto o basso l'elenco scorre.
  void _scorri() {
    const bordo = 24.0, passo = 8.0;
    final area = context.size!;
    if (!widget.scorri.hasClients || _qui.dx < 0 || _qui.dx > area.width) return;
    final verso = _qui.dy < bordo ? -passo : (_qui.dy > area.height - bordo ? passo : 0.0);
    final p = widget.scorri.position;
    final nuovo = (p.pixels + verso).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (nuovo == p.pixels) return;
    p.jumpTo(nuovo);
    setState(_cerca);
  }

  void _fine() {
    _apertura?.cancel();
    _scorrimento?.cancel();
    _inAttesa = null;
    if (_presa == null) return;
    _etichetta.hide();
    setState(() => _presa = _destinazione = null);
  }

  void _rilascia() {
    final (sessione, cartella) = (_presa, _destinazione);
    _fine();
    if (sessione != null && cartella != null) widget.onRilascio(sessione, cartella);
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _etichetta,
    overlayChildBuilder: (_) => Positioned(
      left: _schermo.dx + 12,
      top: _schermo.dy + 8,
      child: IgnorePointer(
        child: Material(
          color: Osf.rialzato,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: _destinazione == null ? Osf.bordo : Osf.accento),
            borderRadius: BorderRadius.circular(Osf.raggio),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              [_presa?.nome ?? '', ?_destinazione?.nome].join(' → '),
              key: const Key('trascina:etichetta'),
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ),
      ),
    ),
    child: RawGestureDetector(
      gestures: {
        _Trascinamento: GestureRecognizerFactoryWithHandlers<_Trascinamento>(
          () => _Trascinamento((p) => _riga(p)?.cartella == false),
          (r) => r
            // La sessione presa e' quella premuta, non quella raggiunta quando il gesto comincia.
            ..dragStartBehavior = DragStartBehavior.down
            ..onStart = _inizia
            ..onUpdate = (d) {
              if (_presa != null) setState(() => _muovi(d.localPosition, d.globalPosition));
            }
            ..onEnd = ((_) => _rilascia())
            ..onCancel = _fine,
        ),
      },
      child: widget.builder(context, _destinazione?.id),
    ),
  );
}

/// Parte solo da una sessione e dopo qualche pixel: con la soglia normale del mouse (2 pixel) un clic
/// poco fermo diventerebbe un trascinamento.
class _Trascinamento extends PanGestureRecognizer {
  _Trascinamento(this.prende) : super(supportedDevices: {PointerDeviceKind.mouse});

  final bool Function(Offset posizione) prende;

  @override
  bool isPointerAllowed(PointerEvent event) => super.isPointerAllowed(event) && prende(event.localPosition);

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved.abs() > 8;
}
