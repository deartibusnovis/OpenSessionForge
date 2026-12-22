// Licenze dei componenti che Flutter non raccoglie da solo: font e librerie Rust.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _font = {'Inter': 'assets/fonts/OFL-Inter.txt', 'JetBrains Mono': 'assets/fonts/OFL-JetBrainsMono.txt'};

/// Generato da `tools/genera_licenze.py`: ogni blocco comincia con una riga «%%% crate versione, ...».
const _rust = 'assets/licenze/rust.txt';
final _inizio = RegExp(r'^%%% (.*)$', multiLine: true);

/// Aggiunge le voci alla pagina «Licenze dei componenti». I file si leggono solo quando si apre.
void registraLicenze() => LicenseRegistry.addLicense(() async* {
  for (final MapEntry(key: nome, value: file) in _font.entries) {
    yield LicenseEntryWithLineBreaks([nome], await rootBundle.loadString(file, cache: false));
  }
  yield* Stream.fromIterable(licenzeRust(await rootBundle.loadString(_rust, cache: false)));
});

Iterable<LicenseEntry> licenzeRust(String testo) sync* {
  final inizi = _inizio.allMatches(testo).toList();
  for (final (i, m) in inizi.indexed) {
    final fine = i + 1 < inizi.length ? inizi[i + 1].start : testo.length;
    yield LicenseEntryWithLineBreaks(m[1]!.split(', '), testo.substring(m.end, fine).trim());
  }
}
