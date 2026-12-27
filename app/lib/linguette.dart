// Linguette sui bordi della finestra, come in Xshell: aprono e chiudono i pannelli laterali.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/tema.dart';

typedef Linguetta = ({Key chiave, String testo, bool aperta, VoidCallback premi});

/// Colonna sul bordo: `alto` in cima, `basso` in fondo.
class BordoLinguette extends StatelessWidget {
  const BordoLinguette({
    super.key,
    required this.sinistra,
    required this.richiusura,
    this.alto = const [],
    this.basso = const [],
  });

  static const larghezza = 26.0;

  final bool sinistra;
  final Richiusura richiusura;
  final List<Linguetta> alto;
  final List<Linguetta> basso;

  @override
  Widget build(BuildContext context) {
    const bordo = BorderSide(color: Osf.bordo);
    return Container(
      width: larghezza,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: Osf.barra,
        border: sinistra ? const Border(right: bordo) : const Border(left: bordo),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final l in alto) _linguetta(l), const Spacer(), for (final l in basso) _linguetta(l)],
      ),
    );
  }

  Widget _linguetta(Linguetta l) {
    const tondo = Radius.circular(Osf.raggio);
    final forma = BorderRadius.horizontal(left: sinistra ? Radius.zero : tondo, right: sinistra ? tondo : Radius.zero);
    return Semantics(
      button: true,
      expanded: l.aperta,
      child: _Zona(
        richiusura: richiusura,
        child: Material(
          color: l.aperta ? Osf.selezione : Osf.rialzato,
          borderRadius: forma,
          child: InkWell(
            key: l.chiave,
            borderRadius: forma,
            hoverColor: Osf.hover,
            // La tastiera resta alla sessione.
            canRequestFocus: false,
            onTap: l.premi,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: RotatedBox(
                  quarterTurns: 1,
                  child: Text(
                    l.testo,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: l.aperta ? Osf.accento : Osf.attenuato,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puntina di un pannello. Come in Xshell e' coricata finche' il pannello non e' fissato.
class Puntina extends StatelessWidget {
  const Puntina({super.key, required this.fissa, required this.premi});

  final bool fissa;
  final VoidCallback premi;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: fissa ? 'Fissato: resta aperto' : 'Fissa il pannello',
    isSelected: fissa,
    iconSize: 16,
    constraints: const BoxConstraints.tightFor(width: 26, height: 26),
    padding: EdgeInsets.zero,
    icon: fissa
        ? const Icon(Icons.push_pin, color: Osf.accento)
        : const RotatedBox(quarterTurns: 1, child: Icon(Icons.push_pin_outlined)),
    onPressed: premi,
  );
}

/// Chiude i pannelli non fissati quando il mouse e' fuori da un po'. Il conto riparte da zero se il
/// mouse torna su un pannello o su una linguetta, e finche' c'e' un lavoro in corso.
class Richiusura {
  Richiusura({required this.occupata, required this.chiudi});

  static const _passo = Duration(milliseconds: 200);

  /// Le prove la cambiano.
  static Duration attesa = const Duration(seconds: 3);

  /// Un menu, una finestra o un campo aperti: per ora non si chiude.
  final bool Function() occupata;
  final VoidCallback chiudi;

  final Set<Object> _pannelli = {};
  final Set<Object> _sotto = {};
  final Set<Object> _premute = {};
  Duration _passati = Duration.zero;
  Timer? _timer;

  /// Un pulsante del mouse e' premuto su un pannello o su una linguetta.
  bool get premuta => _premute.isNotEmpty;

  void _segna(Set<Object> dove, Object zona, bool si) {
    si ? dove.add(zona) : dove.remove(zona);
    _timer?.cancel();
    _passati = Duration.zero;
    if (_pannelli.isEmpty || _sotto.isNotEmpty || _premute.isNotEmpty) return;
    _timer = Timer.periodic(_passo, (_) => _conta());
  }

  void _conta() {
    _passati = occupata() ? Duration.zero : _passati + _passo;
    if (_passati < attesa) return;
    _timer?.cancel();
    chiudi();
  }

  void dispose() => _timer?.cancel();
}

/// Parte di schermo su cui il mouse tiene aperti i pannelli.
class _Zona extends StatefulWidget {
  const _Zona({required this.richiusura, required this.child, this.pannello = false});

  final Richiusura richiusura;
  final bool pannello;
  final Widget child;

  @override
  State<_Zona> createState() => _ZonaState();
}

class _ZonaState extends State<_Zona> {
  Richiusura get _r => widget.richiusura;

  @override
  void initState() {
    super.initState();
    if (widget.pannello) _r._segna(_r._pannelli, this, true);
  }

  @override
  void dispose() {
    // Se sparisce sotto il mouse l'uscita non arriva.
    for (final dove in [_r._pannelli, _r._sotto, _r._premute]) {
      _r._segna(dove, this, false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _r._segna(_r._sotto, this, true),
    onExit: (_) => _r._segna(_r._sotto, this, false),
    child: Listener(
      // Trascinando il bordo il mouse puo' uscire dal pannello.
      onPointerDown: (_) => _r._segna(_r._premute, this, true),
      onPointerUp: (_) => _r._segna(_r._premute, this, false),
      onPointerCancel: (_) => _r._segna(_r._premute, this, false),
      child: widget.child,
    ),
  );
}

/// Contorno di un pannello non fissato, che sta sopra le sessioni senza cambiarne la misura.
class PannelloSopra extends StatelessWidget {
  const PannelloSopra({super.key, required this.richiusura, required this.child});

  final Richiusura richiusura;
  final Widget child;

  /// Il campo o il pulsante con la tastiera sta in un pannello non fissato.
  static bool conTastiera() => primaryFocus?.context?.findAncestorWidgetOfExactType<PannelloSopra>() != null;

  @override
  Widget build(BuildContext context) => _Zona(
    richiusura: richiusura,
    pannello: true,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: child,
    ),
  );
}
