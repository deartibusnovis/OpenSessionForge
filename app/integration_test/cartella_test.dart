// L'icona della cartella accanto al percorso di Xshell apre il selettore di sistema (qui finto).
// Esecuzione dalla cartella app/: flutter test integration_test/cartella_test.dart -d linux (o windows).

import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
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

  testWidgets('scelta della cartella: riempie il campo, annulla non lo cambia', (t) async {
    final tmp = Directory.systemTemp.createTempSync('osf-cartella-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final finto = _SelettoreFinto();
    FileSelectorPlatform.instance = finto;
    await t.pumpWidget(
      OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: '${tmp.path}${Platform.pathSeparator}archivio.json'),
    );
    await t.pumpAndSettle();
    final campo = find.byKey(const Key('cartella-sessions'));
    String testo() => t.widget<TextField>(campo).controller!.text;

    // Annulla: il percorso resta. Il selettore parte dalla cartella nel campo.
    await t.tap(find.byKey(const Key('scegli-cartella')));
    await t.pumpAndSettle();
    expect(testo(), percorsoLab);
    final iniziale = finto.iniziali.single!;
    expect(iniziale, isNot(contains('..')));
    expect(FileSystemEntity.identicalSync(iniziale, percorsoLab), isTrue);

    // Scelta: il percorso arriva nel campo, che resta modificabile; nessun import automatico.
    finto.risposta = tmp.path;
    await t.tap(find.byKey(const Key('scegli-cartella')));
    await t.pumpAndSettle();
    expect(testo(), tmp.path);
    expect(find.text('Anteprima import'), findsNothing);
    await t.enterText(campo, 'cartella-che-non-esiste');
    await t.tap(find.byKey(const Key('scegli-cartella')));
    await t.pumpAndSettle();
    expect(finto.iniziali.last, isNull);
    expect(testo(), tmp.path);
  });
}
