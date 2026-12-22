// Import da File › Importa: selettore di sistema (qui finto), anteprima, unione con l'archivio
// esistente o sostituzione con copia di sicurezza.
// Esecuzione dalla cartella app/: flutter test integration_test/cartella_test.dart -d linux (o windows).

import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

class _SelettoreFinto extends FileSelectorPlatform {
  String? risposta;
  final iniziali = <String?>[];

  @override
  Future<String?> getDirectoryPath({String? initialDirectory, String? confirmButtonText}) async {
    iniziali.add(initialDirectory);
    return risposta;
  }

  @override
  Future<String?> getDirectoryPathWithOptions(FileDialogOptions options) async {
    iniziali.add(options.initialDirectory);
    return risposta;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final sep = Platform.pathSeparator;
  final campo = find.byKey(const Key('cartella-sessions'));
  String testo(WidgetTester t) => t.widget<TextField>(campo).controller!.text;
  bool confermabile(WidgetTester t) =>
      t.widget<FilledButton>(find.byKey(const Key('conferma-import'))).onPressed != null;

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.tap(find.byKey(Key(chiave)));
    await t.pumpAndSettle();
  }

  Future<void> apriImport(WidgetTester t) async {
    for (final v in ['File', 'Importa', 'importa-sessioni']) {
      await tocca(t, 'menu:$v');
    }
  }

  testWidgets('scelta della cartella: anteprima subito, annulla non cambia nulla', (t) async {
    final tmp = Directory.systemTemp.createTempSync('osf-cartella-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final finto = _SelettoreFinto();
    FileSelectorPlatform.instance = finto;
    final archivio = '${tmp.path}${sep}archivio.json';
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    expect(campo, findsNothing, reason: 'niente percorso nella finestra principale');
    await tocca(t, 'importa');
    expect(find.textContaining('5 sessioni'), findsOneWidget, reason: 'la cartella proposta si legge subito');

    // Annulla: il percorso resta. Il selettore parte dalla cartella nel campo.
    await tocca(t, 'scegli-cartella');
    expect(testo(t), percorsoLab);
    final iniziale = finto.iniziali.single!;
    expect(iniziale, isNot(contains('..')));
    expect(FileSystemEntity.identicalSync(iniziale, percorsoLab), isTrue);

    // Cartella senza sessioni: si vede, e non si può confermare.
    finto.risposta = tmp.path;
    await tocca(t, 'scegli-cartella');
    expect(testo(t), tmp.path);
    expect(find.textContaining('0 sessioni'), findsOneWidget);
    expect(confermabile(t), isFalse);
    // Cambiando il campo l'anteprima di prima non vale più.
    await t.enterText(campo, 'cartella-che-non-esiste');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('conteggi-import')), findsNothing);
    await tocca(t, 'leggi-cartella');
    expect(find.byKey(const Key('import-errore')), findsOneWidget);
    expect(confermabile(t), isFalse);
    await tocca(t, 'scegli-cartella');
    expect(finto.iniziali.last, isNull);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(File(archivio).existsSync(), isFalse);
  });

  testWidgets('reimport: unisce senza perdere modifiche, sostituisce solo con una copia', (t) async {
    final tmp = Directory.systemTemp.createTempSync('osf-reimport-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final archivio = '${tmp.path}${sep}archivio.json';
    final a = Archivio.importa(percorso: percorsoLab);
    const host = 'Azienda/Linux/Produzione/host-a';
    a.applica(percorso: host, proprieta: 'porta', valore: '2207', portata: 'cartella');
    a.salvaLocale(percorso: archivio);
    String? porta() =>
        Archivio.caricaLocale(percorso: archivio)!
            .voci()
            .firstWhere((v) => v.percorso == host)
            .proprieta
            .firstWhere((p) => p.nome == 'porta')
            .valore;
    int sessioni() => Archivio.caricaLocale(percorso: archivio)!.sessioni();

    // Una cartella diversa, con una sessione che nell'archivio non c'è.
    final altra = Directory('${tmp.path}${sep}Altra${sep}Lab')..createSync(recursive: true);
    File('$percorsoLab/Azienda/Rete/host-a.xsh').copySync('${altra.path}${sep}nuova.xsh');

    // All'avvio non conta la cartella predefinita: si propone l'ultima importata.
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: altra.path, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    await apriImport(t);
    expect(testo(t), percorsoLab);
    expect(find.textContaining('0 sessioni nuove. Le 5 già presenti'), findsOneWidget);
    expect(confermabile(t), isFalse, reason: 'niente da aggiungere');

    // Cartella estranea: avviso, e di serie si aggiunge soltanto.
    await t.enterText(campo, altra.parent.path);
    await tocca(t, 'leggi-cartella');
    expect(find.byKey(const Key('import-estraneo')), findsOneWidget);
    expect(find.textContaining('1 sessioni nuove'), findsOneWidget);
    await tocca(t, 'conferma-import');
    expect(sessioni(), 6);
    expect(porta(), '2207');

    // Sostituzione: dice cosa si perde e lascia una copia dell'archivio di prima.
    final prima = File(archivio).readAsStringSync();
    await apriImport(t);
    await t.enterText(campo, percorsoLab);
    await tocca(t, 'leggi-cartella');
    await tocca(t, 'import:sostituisci');
    expect(find.textContaining('1 sessioni assenti'), findsOneWidget);
    await tocca(t, 'conferma-import');
    expect(sessioni(), 5);
    expect(porta(), isNot('2207'));
    final copia = Directory('${tmp.path}${sep}copie').listSync().single as File;
    expect(copia.readAsStringSync(), prima);
  });
}
