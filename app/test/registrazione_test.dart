// Testo pulito dal flusso del terminale. Esecuzione: flutter test test/registrazione_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/registrazione.dart';

void main() {
  /// Elabora il testo intero e poi un carattere alla volta: il risultato non deve cambiare.
  List<String> righe(String dati, {int larghezza = 80}) {
    List<String> prova(Iterable<String> blocchi) {
      final e = EstrattoreRighe(larghezza: larghezza);
      final out = [for (final b in blocchi) ...e.aggiungi(b)];
      final ultima = e.chiudi();
      return [...out, ?ultima];
    }

    final intero = prova([dati]);
    expect(prova(dati.runes.map(String.fromCharCode)), intero, reason: 'indipendente dai blocchi');
    return intero;
  }

  test('colori, titolo della finestra e caratteri di controllo', () {
    expect(righe('\x1b]0;titolo\x07\x1b[01;32mlab\x1b[0m:\x1b(B~\$ ls\r\n\x07a\tb\r\n'), ['lab:~\$ ls', 'a       b']);
    expect(righe('\x1b]2;t\x1b\\ok\r\n\r\nx'), ['ok', '', 'x']);
  });

  test('correzioni della shell: conta il risultato', () {
    expect(righe('\$ lss\b\x1b[K -l\r\n'), ['\$ ls -l']);
    expect(righe('\$ ac\b\x1b[1@b\x1b[C\r\n'), ['\$ abc']);
    expect(righe('10%\r50%\r100%\r\n'), ['100%']);
    expect(righe('abc\x1b[2D\x1b[P\r\n'), ['ac']);
  });

  test('riga più lunga dello schermo: resta una riga sola', () {
    expect(righe('${'a' * 25}\r\nb\r\n', larghezza: 10), ['a' * 25, 'b']);
    // readline al margine manda spazio e ritorno a capo.
    expect(righe('0123456789 \rabc\r\n', larghezza: 10), ['0123456789abc']);
    // Correzione che torna sulla riga di schermo precedente.
    expect(righe('0123456789ab\x1b[A\rX\r\n\r\n', larghezza: 10), ['X123456789ab']);
    // Riga esattamente larga quanto lo schermo.
    expect(righe('0123456789\r\nb\r\n', larghezza: 10), ['0123456789', 'b']);
  });

  test('schermo alternativo e clear', () {
    expect(righe('\$ vim\r\n\x1b[?1049hTESTO\x1b[5;5Hx\x1b[?1049l\$ ok\r\n'), [
      '\$ vim',
      segnapostoSchermoIntero,
      '\$ ok',
    ]);
    expect(righe('prima\r\n\$ clear\r\n\x1b[H\x1b[2J\x1b[3J\$ dopo\r\n'), ['prima', '\$ clear', '\$ dopo']);
  });

  test('unicode: accenti, caratteri larghi ed emoji', () {
    expect(righe('perché e\u0301 日本 🚀 ok\r\n'), ['perché e\u0301 日本 🚀 ok']);
    expect(righe('日本語\r\n', larghezza: 4), ['日本語']);
  });

  test('parte dalla riga del prompt e scrive anche la riga aperta', () {
    final dir = Directory.systemTemp.createTempSync('osf-reg-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/x.log');
    final r = Registrazione(f.path, EstrattoreRighe(larghezza: 80)..parti('lab\$', 5));
    r.aggiungi('ls\r\nfile\r\n');
    expect(f.readAsLinesSync(), ['lab\$ ls', 'file'], reason: 'su disco subito, senza chiudere');
    r.aggiungi('aperta');
    r.chiudi();
    expect(f.readAsLinesSync(), ['lab\$ ls', 'file', 'aperta']);
  });

  test('nome del file', () {
    expect(nomeRegistrazione('a/b:c', DateTime(2026, 1, 2, 3, 4, 5)), 'a_b_c_2026-01-02_03-04-05.log');
  });
}
