import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Copia un testo con un altro programma, come farebbe l'utente da fuori dell'app.
Future<void> copiaDaFuori(String testo) async {
  final p = Platform.isWindows
      ? await Process.start('clip', const [])
      : await Process.start('xclip', const ['-selection', 'clipboard']);
  p.stdin.write(testo);
  await p.stdin.close();
  // xclip resta in vita per servire gli appunti: finisce solo il processo iniziale.
  expect(await p.exitCode, 0);
}
