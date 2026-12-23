// Cosa legge un agente AI di un terminale. Esecuzione: flutter test test/mcp_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/mcp_testo.dart';
import 'package:xterm/xterm.dart';

class _Elenco implements ElencoNascosti {
  final certi = <String>{};
  final incerti = <String>{};

  Set<String> get tutti => {...certi, ...incerti};

  @override
  void aggiungi(String testo) => certi.add(testo);

  @override
  void dubita(String testo) => incerti.add(testo);

  @override
  void visto(String testo) => incerti.remove(testo);
}

void main() {
  Terminal terminale({int colonne = 20, int righe = 5, int massimo = 100}) =>
      Terminal(maxLines: massimo)..resize(colonne, righe);

  List<String> testi(LetturaTerminale l) => [for (final r in l.righe) r.testo];

  group('buffer di xterm', () {
    test('dopo clear, cambiare larghezza non fa tornare le righe vecchie', () {
      final t = terminale();
      for (var i = 0; i < 30; i++) {
        t.write('vecchia $i\r\n');
      }
      t.write('\x1b[H\x1b[2J\x1b[3Jnuova\r\n\$ ');
      t.resize(30, 5);
      expect(testi(leggiRighe(t, massimo: 100)), ['nuova', '\$']);
    });

    test('a scrollback pieno, cambiare larghezza non mescola le righe', () {
      final t = terminale(massimo: 50);
      for (var i = 0; i < 80; i++) {
        t.write('riga $i\r\n');
      }
      t.resize(30, 5);
      final righe = testi(leggiRighe(t, massimo: 100)).where((r) => r.isNotEmpty).toList();
      expect(righe, [for (var i = 80 - righe.length; i < 80; i++) 'riga $i']);
    });
  });

  group('lettura', () {
    test('schermo: spazi, caratteri larghi, righe mandate a capo', () {
      final t = terminale(colonne: 10);
      t.write('a\x1b[5Gb\r\n漢字x\r\n0123456789abc\r\n');
      final l = leggiSchermo(t);
      expect(testi(l).take(4), ['a   b', '漢字x', '0123456789', 'abc']);
      expect([for (final r in l.righe) r.continua].take(4), [false, false, false, true]);
      expect(l.righe[2].piena, isTrue);
    });

    test('schermo: la prima riga si legge dall\'inizio', () {
      final t = terminale(colonne: 10, righe: 3);
      t.write('prima\r\n0123456789abc\r\nx\r\ny');
      expect(testi(leggiSchermo(t)), ['0123456789', 'abc', 'x', 'y']);
    });

    test('scrollback a pezzi: nulla manca e nulla si ripete', () {
      final t = terminale();
      for (var i = 0; i < 40; i++) {
        t.write('riga $i\r\n');
      }
      t.write('\$ ');
      final lette = <String>[];
      String? segno = segnoInizio;
      LetturaTerminale l;
      do {
        l = leggiRighe(t, da: segno, massimo: 7);
        expect(l.ripartito, isFalse);
        lette.addAll(testi(l));
        segno = l.segno;
      } while (l.restano > 0);
      expect(lette, [for (var i = 0; i < 40; i++) 'riga $i', '\$']);
      // Il seguito comincia dalla riga del cursore, che nel frattempo è cresciuta.
      t.write('ls\r\nfile\r\n\$ ');
      expect(testi(leggiRighe(t, da: segno, massimo: 50)), ['\$ ls', 'file', '\$']);
    });

    test('il segno resta giusto quando le righe vecchie escono, e scade se non ci sono più', () {
      final t = terminale(massimo: 50);
      for (var i = 0; i < 60; i++) {
        t.write('riga $i\r\n');
      }
      final segno = leggiRighe(t, massimo: 5).segno;
      t.write('riga 60\r\nriga 61\r\n');
      expect(testi(leggiRighe(t, da: segno, massimo: 50)).take(2), ['riga 60', 'riga 61']);
      for (var i = 62; i < 200; i++) {
        t.write('riga $i\r\n');
      }
      final l = leggiRighe(t, da: segno, massimo: 5);
      expect(l.ripartito, isTrue);
      expect(testi(l), contains('riga 199'));
      final ora = l.segno;
      t.resize(30, 5);
      expect(leggiRighe(t, da: ora, massimo: 5).ripartito, isTrue);
      expect(leggiRighe(t, da: 'a caso', massimo: 5).ripartito, isTrue);
    });

    test('una riga lunghissima arriva intera e si va avanti', () {
      final t = terminale(colonne: 10);
      t.write('${'a' * 203}\r\nfine\r\n');
      final l = leggiRighe(t, da: segnoInizio, massimo: 3);
      expect(testi(l).join(), 'a' * 203);
      expect(testi(leggiRighe(t, da: l.segno, massimo: 3)).first, 'fine');
    });

    test('righe piene scritte da un programma: arrivano anche le vicine', () {
      final t = terminale(colonne: 10, righe: 3);
      // A capo mandato dal programma alla decima colonna.
      t.write('chiave=ABC\r\nDEFG\r\nx\r\ny\r\nz');
      final l = leggiRighe(t, massimo: 4);
      expect(testi(l), ['chiave=ABC', 'DEFG', 'x', 'y', 'z']);
      expect(l.righe.first.piena, isTrue);
    });

    test('con un programma a tutto schermo lo scrollback resta quello di sotto', () {
      final t = terminale();
      t.write('sotto\r\n\x1b[?1049hsopra');
      expect(testi(leggiSchermo(t)), contains('sopra'));
      expect(testi(leggiRighe(t, massimo: 9)).first, 'sotto');
    });
  });

  group('senza eco', () {
    late Terminal t;
    late _Elenco e;
    late Digitazione d;
    var ora = Duration.zero;

    setUp(() {
      t = terminale(colonne: 40);
      e = _Elenco();
      ora = Duration.zero;
      d = Digitazione(t, e, orologio: () => ora);
    });

    /// Un tasto alla volta; `eco` è ciò che il server rimanda per ognuno.
    void scrivi(String testo, {String Function(String)? eco, int millisecondi = 200}) {
      for (final c in testo.split('')) {
        d.digitato(c);
        ora += Duration(milliseconds: millisecondi);
        if (eco != null) d.scrivi(eco(c));
      }
    }

    String stessa(String c) => c;

    test('un comando si vede', () {
      d.scrivi('\$ ');
      scrivi('echo ciao', eco: stessa);
      d.digitato('\r');
      d.scrivi('\r\nciao\r\n\$ ');
      expect(e.tutti, isEmpty);
    });

    test('una password no, anche digitata in fretta o incollata', () {
      for (final ms in [200, 1]) {
        d.scrivi('[sudo] password for lab-user: ');
        scrivi('VALORE-$ms', millisecondi: ms);
        d.digitato('\r');
        d.scrivi('\r\n\$ ');
        expect(e.certi, contains('VALORE-$ms'));
      }
      d.scrivi('Password: ');
      d.digitato('\x1b[200~INCOLLATA-1\x1b[201~');
      d.digitato('\r');
      d.scrivi('\r\n\$ ');
      expect(e.certi, contains('INCOLLATA-1'));
      // Scritta per sbaglio dove si vede: resta un segreto.
      scrivi('INCOLLATA-1', eco: stessa);
      d.digitato('\r');
      d.scrivi('\r\n');
      expect(e.certi, contains('INCOLLATA-1'));
    });

    test('correzioni con Backspace e Ctrl+U', () {
      d.scrivi('Password: ');
      d.digitato('sbagl\x15VALOREX\x7f-2');
      d.digitato('\r');
      d.scrivi('\r\n');
      expect(e.certi, {'VALORE-2'});
    });

    test('interrotta con Ctrl+C non conta', () {
      d.scrivi('Password: ');
      scrivi('mezza');
      d.digitato('\x03');
      d.scrivi('\r\n\$ ');
      d.digitato('\r');
      d.scrivi('\r\n');
      expect(e.tutti, isEmpty);
    });

    test('asterischi al posto dei caratteri', () {
      d.scrivi('Password: ');
      scrivi('VALORE-3', eco: (_) => '*');
      d.digitato('\r');
      expect(e.incerti, {'VALORE-3'});
      d.scrivi('\r\nfatto\r\n\$ ');
      expect(e.incerti, {'VALORE-3'}, reason: 'resta nascosto');
    });

    test('eco in ritardo: nascosto solo finché non arriva', () {
      d.scrivi('\$ ');
      d.digitato('systemctl status\r');
      expect(e.incerti, {'systemctl status'});
      d.scrivi('systemctl sta');
      expect(e.incerti, isNotEmpty);
      d.scrivi('tus\r\nok\r\n\$ ');
      expect(e.tutti, isEmpty);
    });

    test('incolla su più righe con una password in mezzo', () {
      d.scrivi('\$ ');
      d.digitato('sudo prova\rVALORE-4\rcat file.txt\r');
      d.scrivi('sudo prova\r\nPassword: \r\nriuscito\r\n\$ ');
      expect(e.incerti, {'VALORE-4', 'cat file.txt'});
      // Il comando dopo si vede; la riga che finisce con il segreto non lo scopre.
      d.scrivi('cat file.txt\r\npassword=VALORE-4\r\n\$ ');
      expect(e.incerti, {'VALORE-4'});
    });

    test('comando lungo che va a capo', () {
      final comando = 'printf ${'x' * 60}';
      d.scrivi('\$ ');
      scrivi(comando, eco: stessa, millisecondi: 1);
      d.digitato('\r');
      expect(e.tutti, isEmpty);
    });

    test('frecce e completamento non fanno sembrare segreto ciò che si vede', () {
      d.scrivi('\$ ');
      scrivi('cat docu', eco: stessa);
      d.digitato('\t');
      d.scrivi('menti/');
      scrivi('nota', eco: stessa);
      d.digitato('\x1b[D');
      d.scrivi('\b');
      d.digitato('\r');
      d.scrivi('\r\n');
      expect(e.tutti, isEmpty);
    });

    test('programma a tutto schermo', () {
      d.scrivi('\x1b[?1049h\x1b[H');
      scrivi('testo visibile', eco: stessa);
      d.digitato('\r');
      expect(e.tutti, isEmpty);
      d.scrivi('\r\nPassword: ');
      scrivi('VALORE-5');
      d.digitato('\r');
      expect(e.certi, {'VALORE-5'});
    });

    test('solo spazi non sono un segreto', () {
      scrivi('      ');
      d.digitato('\r');
      d.scrivi('\r\n');
      expect(e.tutti, isEmpty);
    });
  });
}
