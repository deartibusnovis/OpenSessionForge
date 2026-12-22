// Schermo intero (R11): la finestra di Windows senza cornice e la barra per uscirne con il mouse.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/tema.dart';

/// Tutta l'app con i suoi riquadri, oppure la sola sessione attiva.
enum SchermoIntero { app, sessione }

const _canale = MethodChannel('osf/finestra');

/// Toglie o rimette cornice e barra delle applicazioni. Dove il runner non lo prevede la sessione
/// riempie comunque la finestra.
Future<void> finestraASchermoIntero(bool intero) async {
  try {
    await _canale.invokeMethod<void>('schermoIntero', intero);
  } on MissingPluginException {
    // Linux: solo per sviluppo e prove.
  }
}

/// Barra che scende quando il mouse tocca il bordo in alto. All'inizio si mostra da sola per
/// qualche secondo, cosi' si vede come uscire.
class BarraUscita extends StatefulWidget {
  const BarraUscita({super.key, required this.titolo, required this.tasti, required this.onEsci});

  final String titolo;
  final String tasti;
  final VoidCallback onEsci;

  @override
  State<BarraUscita> createState() => _BarraUscitaState();
}

class _BarraUscitaState extends State<BarraUscita> {
  bool _visibile = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _nascondiTra(const Duration(seconds: 3));
  }

  void _nascondiTra(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, () => setState(() => _visibile = false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: MouseRegion(
        onEnter: (_) {
          _timer?.cancel();
          setState(() => _visibile = true);
        },
        onExit: (_) => _nascondiTra(const Duration(milliseconds: 500)),
        child: _visibile
            ? Material(
                key: const Key('barra-uscita'),
                color: Osf.pannello,
                elevation: 6,
                shape: const RoundedRectangleBorder(
                  side: BorderSide(color: Osf.bordoMenu),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(8)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: Text(widget.titolo, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 14),
                      Text(widget.tasti, style: const TextStyle(color: Osf.tenue, fontSize: 12)),
                      const SizedBox(width: 14),
                      FilledButton(
                        key: const Key('esci-schermo-intero'),
                        onPressed: widget.onEsci,
                        child: const Text('Esci da schermo intero'),
                      ),
                    ],
                  ),
                ),
              )
            // Solo una striscia sottile: il resto dello schermo e' della sessione.
            : const SizedBox(key: Key('bordo-uscita'), width: 420, height: 3),
      ),
    );
  }
}
