// Che cosa succede premendo la x della finestra: l'app si chiude, si riduce a icona o si nasconde
// lasciando la sua icona vicino all'orologio (solo Windows). Il lavoro lo fanno i runner.

import 'dart:io';

import 'package:flutter/services.dart';

/// Il nome finisce in `ui.json`.
enum AllaX {
  chiudi('Chiudi l\'app'),
  riduci('Riduci a icona'),
  orologio('Nascondi vicino all\'orologio');

  const AllaX(this.testo);
  final String testo;

  /// GNOME di norma non ha un posto per le icone vicino all'orologio.
  static List<AllaX> get disponibili => [
    for (final a in values)
      if (a != orologio || Platform.isWindows) a,
  ];

  /// Un `ui.json` copiato da Windows può chiedere l'orologio dove non c'è: si riduce a icona.
  static AllaX daJson(Object? nome) {
    final letta = values.asNameMap()[nome] ?? chiudi;
    return disponibili.contains(letta) ? letta : riduci;
  }
}

const _canale = MethodChannel('osf/finestra');

/// Toglie di mezzo la finestra senza chiudere l'app. Con `avvisa` Windows ricorda che è ancora
/// aperta. Falso se il runner non lo sa fare: allora si chiude.
Future<bool> togliFinestra(AllaX scelta, {bool avvisa = false}) async {
  try {
    switch (scelta) {
      case AllaX.chiudi:
        return false;
      case AllaX.riduci:
        await _canale.invokeMethod<void>('riduci');
      case AllaX.orologio:
        await _canale.invokeMethod<void>('nascondi', avvisa);
    }
    return true;
  } on MissingPluginException {
    return false;
  }
}

/// Riporta davanti la finestra nascosta; se si vede già non fa nulla.
Future<void> riportaFinestra() async {
  if (Platform.isWindows) await _canale.invokeMethod<void>('mostra');
}

/// «Esci» dal menu dell'icona vicino all'orologio.
void ascoltaEsciDaIcona(Future<void> Function()? esci) => _canale.setMethodCallHandler(
  esci == null
      ? null
      : (c) async {
          if (c.method == 'esci') await esci();
        },
);
