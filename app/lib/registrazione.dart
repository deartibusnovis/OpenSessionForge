// Registrazione dell'output di un terminale in un file di testo pulito (parte di R14).
//
// Si registra solo cio' che il server manda da quando si avvia: i tasti digitati no, quindi una
// password chiesta con eco disattivato non entra nel file. Le sequenze di controllo non si
// scrivono ma si interpretano sulla riga corrente (correzioni, ritorno a capo, righe lunghe
// spezzate dalla shell), cosi' il file riporta il comando com'era all'invio.
// I programmi a schermo intero (vim, top) usano lo schermo alternativo: resta solo un segnaposto.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:xterm/src/utils/unicode_v11.dart'; // ignore: implementation_imports

/// Registrazione e connessione di una scheda, richiamabili dai menu; le collega la pagina quando nasce.
class ComandiRegistrazione {
  /// Rifà la connessione nella stessa scheda, come «Connetti» nella pagina.
  void Function()? riconnetti;

  /// Vero mentre la scheda si sta collegando, finestre di accesso comprese.
  final inAvvio = ValueNotifier(false);

  /// Avvia la registrazione nel file dato; lancia un errore se non parte. `null` se non disponibile.
  FutureOr<void> Function(String percorso)? registra;

  /// Completa il file; falso se non ci e' riuscita (il motivo lo mostra la pagina).
  bool Function()? fermaRegistrazione;

  /// File in cui si sta registrando, `null` se ferma.
  final registrazione = ValueNotifier<String?>(null);
}

const segnapostoSchermoIntero = '[programma a schermo intero non registrato]';

/// Trasforma il flusso del terminale in righe di testo complete.
class EstrattoreRighe {
  EstrattoreRighe({required this.larghezza, this.schermoAlternativo = false});

  /// Colonne del terminale: serve a riconoscere le righe lunghe mandate a capo da sole.
  int larghezza;
  bool schermoAlternativo;

  /// Righe dello schermo che formano la riga logica corrente. Una cella vuota ('') e' la seconda
  /// meta' di un carattere largo.
  List<List<String>> _parti = [[]];
  int _r = 0;
  int _c = 0;

  /// Scritto l'ultimo posto della riga: il prossimo carattere va a capo.
  bool _pieno = false;

  var _stato = _Stato.testo;
  final _csi = StringBuffer();
  final _pronte = <String>[];

  /// Parte dalla riga gia' visibile (di solito il prompt) con il cursore alla colonna data.
  void parti(String riga, int colonna) {
    _parti = [[]];
    _r = _c = 0;
    _pieno = false;
    for (final r in riga.runes) {
      _scrivi(r);
    }
    _r = _parti.length - 1;
    _c = colonna;
    _pieno = false;
  }

  /// Elabora un blocco e restituisce le righe concluse.
  List<String> aggiungi(String dati) {
    for (final r in dati.runes) {
      _runa(r);
    }
    final out = List.of(_pronte);
    _pronte.clear();
    return out;
  }

  /// La riga ancora aperta, `null` se vuota.
  String? chiudi() {
    final t = _testo();
    _azzera();
    return t.isEmpty ? null : t;
  }

  String _testo() => _parti.map((p) => p.join()).join().trimRight();

  void _azzera([int colonna = 0]) {
    _parti = [[]];
    _r = 0;
    _c = colonna;
    _pieno = false;
  }

  void _concludi([int colonna = 0]) {
    _pronte.add(_testo());
    _azzera(colonna);
  }

  void _runa(int r) {
    switch (_stato) {
      case _Stato.testo:
        if (r == 0x1b) {
          _stato = _Stato.esc;
        } else if (r == 0x9b) {
          _csi.clear();
          _stato = _Stato.csi;
        } else if (r < 0x20 || r == 0x7f) {
          _controllo(r);
        } else if (!schermoAlternativo && !(r >= 0x80 && r < 0xa0)) {
          _scrivi(r);
        }
      case _Stato.esc:
        _stato = switch (r) {
          0x5b => _Stato.csi, // [
          0x5d || 0x50 || 0x58 || 0x5e || 0x5f => _Stato.stringa, // ] P X ^ _
          >= 0x20 && <= 0x2f => _Stato.intermedio, // ( ) # ...
          _ => _Stato.testo,
        };
        _csi.clear();
      case _Stato.intermedio:
        if (r < 0x20 || r > 0x2f) _stato = _Stato.testo;
      case _Stato.csi:
        if (r >= 0x40 && r <= 0x7e) {
          _stato = _Stato.testo;
          _sequenza(_csi.toString(), String.fromCharCode(r));
        } else if (r == 0x1b) {
          _stato = _Stato.esc;
        } else if (r < 0x20) {
          _controllo(r);
        } else if (_csi.length < 64) {
          _csi.writeCharCode(r);
        }
      case _Stato.stringa:
        // Titolo della finestra e simili: fino a BEL o ESC \.
        if (r == 0x07 || r == 0x9c) _stato = _Stato.testo;
        if (r == 0x1b) _stato = _Stato.fineStringa;
      case _Stato.fineStringa:
        _stato = r == 0x5c ? _Stato.testo : _Stato.stringa;
    }
  }

  void _controllo(int r) {
    if (schermoAlternativo) return;
    switch (r) {
      case 0x08:
        if (_c > 0) _c--;
        _pieno = false;
      case 0x09:
        _c = min((_c ~/ 8 + 1) * 8, larghezza - 1);
      case 0x0a || 0x0b || 0x0c:
        if (_r < _parti.length - 1) {
          _r++;
          _pieno = false;
        } else {
          _concludi(_pieno ? 0 : _c);
        }
      case 0x0d:
        _c = 0;
        _pieno = false;
    }
  }

  void _scrivi(int runa) {
    final largo = unicodeV11.wcwidth(runa);
    final testo = String.fromCharCode(runa);
    if (largo <= 0) {
      // Segno che si combina con il carattere precedente.
      final riga = _parti[_r];
      final i = min(_pieno ? _c : _c - 1, riga.length - 1);
      if (i >= 0) riga[i] += testo;
      return;
    }
    if (_pieno || _c + largo > larghezza) {
      _r++;
      if (_r == _parti.length) _parti.add([]);
      _c = 0;
      _pieno = false;
    }
    final riga = _parti[_r];
    while (riga.length < _c + largo) {
      riga.add(' ');
    }
    riga[_c] = testo;
    if (largo == 2) riga[_c + 1] = '';
    if (_c + largo >= larghezza) {
      _c = larghezza - 1;
      _pieno = true;
    } else {
      _c += largo;
    }
  }

  void _sequenza(String parametri, String finale) {
    if (parametri.startsWith('?')) {
      final alternativo = parametri.substring(1).split(';').any((p) => p == '1049' || p == '1047' || p == '47');
      if (!alternativo || (finale != 'h' && finale != 'l')) return;
      if (finale == 'h' && !schermoAlternativo) {
        final t = chiudi();
        if (t != null) _pronte.add(t);
        _pronte.add(segnapostoSchermoIntero);
      }
      schermoAlternativo = finale == 'h';
      return;
    }
    if (schermoAlternativo) return;
    final p = [for (final x in parametri.split(';')) int.tryParse(x)];
    final primo = p.first ?? 0;
    final n = primo == 0 ? 1 : primo;
    final riga = _parti[_r];
    switch (finale) {
      case 'A':
        _r = max(0, _r - n);
      case 'B':
        _r = min(_parti.length - 1, _r + n);
      case 'C':
        _c = min(larghezza - 1, _c + n);
      case 'D':
        _c = max(0, _c - n);
      case 'G' || '`':
        _c = min(larghezza, n) - 1;
      case 'K':
        _cancella(riga, primo);
      case 'P':
        if (_c < riga.length) riga.removeRange(_c, min(riga.length, _c + n));
      case 'X':
        for (var i = _c; i < min(riga.length, _c + n); i++) {
          riga[i] = ' ';
        }
      case '@':
        if (_c < riga.length) riga.insertAll(_c, List.filled(min(n, larghezza), ' '));
      case 'J':
        if (primo == 0) {
          _cancella(riga, 0);
          _parti.removeRange(_r + 1, _parti.length);
        } else {
          // Schermo cancellato (clear): cio' che c'era sulla riga aperta non va perso.
          final t = chiudi();
          if (t != null) _pronte.add(t);
        }
      case 'H' || 'f':
        final t = chiudi();
        if (t != null) _pronte.add(t);
        final colonna = p.length > 1 ? (p[1] ?? 1) : 1;
        _c = min(larghezza, max(1, colonna)) - 1;
      default:
        return;
    }
    _pieno = false;
  }

  void _cancella(List<String> riga, int modo) {
    if (modo == 0 && _c < riga.length) riga.removeRange(_c, riga.length);
    if (modo == 1) {
      for (var i = 0; i <= _c && i < riga.length; i++) {
        riga[i] = ' ';
      }
    }
    if (modo == 2) riga.clear();
  }
}

enum _Stato { testo, esc, intermedio, csi, stringa, fineStringa }

/// Scrive le righe nel file appena sono complete: se l'app si chiude di colpo manca al massimo
/// la riga ancora aperta.
class Registrazione {
  Registrazione(this.percorso, this.estrattore) : _file = File(percorso).openSync(mode: FileMode.write);

  final String percorso;
  final EstrattoreRighe estrattore;
  final RandomAccessFile _file;

  void aggiungi(String dati) => _scrivi(estrattore.aggiungi(dati));

  void _scrivi(List<String> righe) {
    if (righe.isEmpty) return;
    _file.writeFromSync(utf8.encode(righe.map((r) => '$r${Platform.lineTerminator}').join()));
  }

  /// Scrive la riga aperta e chiude il file.
  void chiudi() {
    try {
      final ultima = estrattore.chiudi();
      if (ultima != null) _scrivi([ultima]);
    } finally {
      _file.closeSync();
    }
  }
}

/// Nome proposto: sessione, data e ora, senza caratteri che Windows non accetta.
String nomeRegistrazione(String sessione, DateTime ora, {String estensione = 'log'}) {
  String due(int n) => '$n'.padLeft(2, '0');
  final nome = sessione.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
  return '${nome}_${ora.year}-${due(ora.month)}-${due(ora.day)}'
      '_${due(ora.hour)}-${due(ora.minute)}-${due(ora.second)}.$estensione';
}
