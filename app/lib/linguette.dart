// Linguette sui bordi della finestra, come in Xshell: aprono e chiudono i pannelli laterali.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/tema.dart';

typedef Linguetta = ({Key chiave, String testo, bool aperta, VoidCallback premi});

/// Colonna sul bordo: `alto` in cima, `basso` in fondo.
class BordoLinguette extends StatelessWidget {
  const BordoLinguette({super.key, required this.sinistra, this.alto = const [], this.basso = const []});

  static const larghezza = 26.0;

  final bool sinistra;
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
    );
  }
}

/// Contorno di un pannello non fissato, che sta sopra le sessioni senza cambiarne la misura.
class PannelloSopra extends StatelessWidget {
  const PannelloSopra({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 8))],
    ),
    child: child,
  );
}
