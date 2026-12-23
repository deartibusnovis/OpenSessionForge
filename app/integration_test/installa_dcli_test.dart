// «Installa dcli» nell'app: un server su loopback distribuisce una finta dcli. Il controllo della firma,
// che la finta non può superare, si prova in esterni/tests/installa.rs.
// Esecuzione dalla cartella app/: flutter test integration_test/installa_dcli_test.dart -d linux (o windows).
// Compila da sola la finta dcli (serve cargo).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/dashlane.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final sep = Platform.pathSeparator;
  final tmp = Directory.systemTemp.createTempSync('osf-installa-');
  final archivio = '${tmp.path}${sep}archivio.json';
  final strumenti = Directory('${tmp.path}${sep}strumenti')..createSync();
  final download = Directory('${tmp.path}${sep}download')..createSync();
  final aMano = '${download.path}${sep}dcli-win-x64-signed.exe';
  final installato = File('${strumenti.path}${sep}dcli.exe');
  late HttpServer server;
  late List<int> finta;
  late String impronta;
  var versione = '6.2652.0';
  final richieste = <String>[];

  void stato(Directory d, String versione) => File('${d.path}${sep}finto.json')
      .writeAsStringSync(jsonEncode({'accesso': true, 'bloccato': false, 'versione': versione, 'voci': <Object>[]}));

  setUpAll(() async {
    await RustLib.init();
    final r = await Process.run('cargo', ['build', '--bin', 'dcli-finto'], workingDirectory: '../esterni');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final f = File('../esterni/target/debug/dcli-finto${Platform.isWindows ? '.exe' : ''}');
    finta = f.readAsBytesSync();
    f.copySync(aMano);
    final sha = Platform.isWindows
        ? await Process.run('certutil', ['-hashfile', aMano, 'SHA256'])
        : await Process.run('sha256sum', [aMano]);
    impronta = RegExp(r'\b[0-9a-f]{64}\b').firstMatch('${sha.stdout}')!.group(0)!;
    stato(download, '6.2600.0');
    stato(strumenti, versione);
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      richieste.add(r.uri.path);
      if (r.uri.path == '/ultima') {
        r.response.write(
          jsonEncode({
            'tag_name': 'v$versione',
            'assets': [
              {'name': 'dcli-win-x64-signed.exe', 'size': finta.length, 'digest': 'sha256:$impronta'},
            ],
          }),
        );
      } else {
        r.response.add(finta);
      }
      await r.response.close();
    });
    dcliDiProva(server: 'http://127.0.0.1:${server.port}', cartella: strumenti.path);
  });
  tearDownAll(() async {
    await server.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  Finder k(String chiave) => find.byKey(Key(chiave));

  /// Rete e dcli stanno fuori dal thread dell'interfaccia: `pumpAndSettle` non li aspetta.
  Future<void> attendi(WidgetTester t, bool Function() vero, String cosa) async {
    final limite = DateTime.now().add(const Duration(seconds: 60));
    while (!vero()) {
      if (DateTime.now().isAfter(limite)) fail('$cosa: non arrivato in 60 secondi');
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(k(chiave));
    await t.pump(const Duration(milliseconds: 300));
  }

  bool dice(String testo) => find.textContaining(testo).evaluate().isNotEmpty;

  testWidgets('dal dcli in Download a quello di OSF, poi aggiornamento', (t) async {
    await scegliDcli(archivio: archivio, percorso: aMano);
    final scelta = File('${tmp.path}${sep}dashlane.txt');
    expect(scelta.existsSync(), isTrue);

    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    for (final v in ['Strumenti', 'Vault', 'vault-dashlane']) {
      await tocca(t, 'menu:$v');
    }
    await attendi(t, () => dice('È disponibile la 6.2652.0'), 'versione nuova');
    expect(find.textContaining('dcli 6.2600.0, indicato a mano'), findsOneWidget);
    expect(richieste, ['/ultima'], reason: 'senza un clic non si scarica il programma');

    await tocca(t, 'dashlane:installa');
    await attendi(t, () => dice('dcli 6.2652.0, installato da OSF'), 'installazione');
    expect(k('dashlane:errore'), findsNothing);
    expect(t.widget<SelectableText>(k('dashlane:di-prima')).data, endsWith(aMano));
    expect(File(aMano).existsSync(), isTrue, reason: 'i file dell\'utente non si toccano');
    expect(installato.existsSync(), isTrue);
    expect(scelta.existsSync(), isFalse);
    expect(k('dashlane:installa'), findsNothing, reason: 'è già l\'ultima');
    expect(await dcliNuovo(archivio), isNull);

    // Esce una versione nuova, ma il programma ricevuto non è quella: resta quello di prima.
    versione = '6.2700.0';
    expect(await dcliNuovo(archivio), '6.2700.0');
    await tocca(t, 'dashlane:riprova');
    await attendi(t, () => dice('Aggiorna alla 6.2700.0'), 'aggiornamento proposto');
    final prima = installato.lastModifiedSync();
    await tocca(t, 'dashlane:installa');
    await attendi(t, () => k('dashlane:errore').evaluate().isNotEmpty, 'errore');
    expect(installato.lastModifiedSync(), prima);

    stato(strumenti, versione);
    await tocca(t, 'dashlane:installa');
    await attendi(t, () => dice('dcli 6.2700.0, installato da OSF'), 'aggiornamento');
    expect(k('dashlane:errore'), findsNothing);
  });
}
