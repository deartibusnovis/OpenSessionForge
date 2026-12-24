// Evidenzia la scheda raggiunta dall'elenco delle sessioni: lampeggia, poi resta segnata per un momento.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/tema.dart';

/// Quale scheda è evidenziata, e se in questo istante è accesa. `null` = nessuna.
class Lampo extends ValueNotifier<({String chiave, bool acceso})?> {
  Lampo() : super(null);

  static const volte = 3;
  static const acceso = Duration(milliseconds: 280);
  static const spento = Duration(milliseconds: 240);
  static const segnata = Duration(milliseconds: 1200);

  Timer? _timer;

  /// Un nuovo lampo sostituisce quello in corso. Senza `lampeggia` la scheda resta solo segnata.
  void avvia(String chiave, {bool lampeggia = true}) {
    _timer?.cancel();
    void passo(int mancano, bool ora) {
      value = (chiave: chiave, acceso: ora);
      if (mancano == 0) {
        _timer = Timer(segnata, () => value = null);
      } else {
        _timer = Timer(ora ? acceso : spento, () => passo(ora ? mancano - 1 : mancano, !ora));
      }
    }

    passo(lampeggia ? volte : 0, lampeggia);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Una scheda della barra con il suo sfondo, coperto dal lampo quando tocca a lei.
class SfondoScheda extends StatelessWidget {
  const SfondoScheda({super.key, required this.lampo, required this.chiave, required this.colore, required this.child});

  final Lampo lampo;
  final String chiave;
  final Color colore;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: lampo,
    child: child,
    builder: (context, l, child) {
      final mia = l != null && l.chiave == chiave;
      return Material(
        color: mia
            ? (l.acceso ? Osf.primario : Color.alphaBlend(Osf.primario.withValues(alpha: 0.35), colore))
            : colore,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(border: mia ? Border.all(color: Osf.accento, width: 2) : null),
          child: child,
        ),
      );
    },
  );
}
