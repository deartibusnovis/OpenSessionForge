// Esportazione delle password per Dashlane e origine della password in riepilogo e proprietà, con dati
// sintetici: nessuna dcli, nessun server.
// Esecuzione dalla cartella app/: flutter test integration_test/esporta_test.dart -d linux (o windows).

import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart';
import 'package:osf_app/src/rust/api/esporta.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vault.dart';

const principale = 'principale di prova';
const segreto = 'SEGRETO,"SINTETICO"';
const altro = 'SEGRETO-SINTETICO-ALTRO';

class _SalvaFinto extends FileSelectorPlatform {
  String? dove;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => dove == null ? null : FileSaveLocation(dove!);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final sep = Platform.pathSeparator;
  final tmp = Directory.systemTemp.createTempSync('osf-esporta-');
  final archivio = '${tmp.path}${sep}archivio.json';
  final csv = File('${tmp.path}${sep}uscita.csv');
  final salva = _SalvaFinto();
  const hostA = 'Azienda/Linux/Produzione/host-a';
  const host = HostVault(protocollo: 'SSH', host: 'host-a.example.invalid', porta: 22);
  final rifP = RiferimentoVault(archivio: archivio, profilo: 'P', sessione: '');

  setUpAll(() async {
    await RustLib.init();
    FileSelectorPlatform.instance = salva;
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    compilaProfilo(archivio: archivio, nome: 'P', utente: 'lab-user', metodo: 'password', chiave: '');
    compilaProfilo(archivio: archivio, nome: 'Q', utente: 'lab-admin', metodo: 'password', chiave: '');
    await creaVault(archivio: archivio, principale: principale);
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Finder k(String chiave) => find.byKey(Key(chiave));

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await t.pumpAndSettle();
  }

  /// Argon2id gira fuori dal thread dell'interfaccia: `pumpAndSettle` non lo aspetta.
  Future<void> attendi(WidgetTester t, String chiave) async {
    final limite = DateTime.now().add(const Duration(seconds: 60));
    while (k(chiave).evaluate().isEmpty) {
      if (DateTime.now().isAfter(limite)) fail('$chiave: non arrivato in 60 secondi');
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
  }

  Future<void> avviaApp(WidgetTester t) async {
    await t.pumpWidget(OsfApp(key: UniqueKey(), percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
  }

  Future<void> esporta(WidgetTester t, String password) async {
    // Dopo un clic su un pulsante la tastiera di prova va ricollegata al campo.
    await tocca(t, 'esporta:principale');
    await t.enterText(k('esporta:principale'), password);
    await t.pump();
    await t.tap(k('esporta:conferma'));
    await t.pump();
  }

  testWidgets('origine della password in riepilogo e proprietà', (t) async {
    await avviaApp(t);
    for (final ramo in ['Azienda', 'Azienda/Linux', 'Azienda/Linux/Produzione']) {
      await t.tap(k('nodo:$ramo'));
      await t.pumpAndSettle();
    }
    await t.tap(k('nodo:$hostA'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    String riepilogo() => t.widget<Text>(k('riepilogo-valore:Accesso')).data!;
    void vede(String testo) {
      expect(riepilogo(), 'P · $testo');
      expect(t.widget<Text>(k('origine-password:$hostA')).data, testo);
    }

    vede('Password chiesta a ogni connessione');
    await salvaNelVault(rif: rifP, passphrase: false, segreto: segreto, approvati: [host]);
    final usi = usiVault();
    vaultCambiato.value++;
    await t.pumpAndSettle();
    vede('Password nel vault di OSF');
    collegaDashlane(rif: rifP, voce: '11111111-1111-1111-1111-11111111111a', titolo: 'Linux lab', approvati: [host]);
    final dopo = usiVault();
    expect(dopo, greaterThan(usi));
    vaultCambiato.value++;
    await t.pumpAndSettle();
    vede('Password da Dashlane, voce «Linux lab»');
    expect(usiVault(), dopo, reason: 'mostrare l\'origine non tiene aperto il vault');
    chiudiVault();
    await t.pumpAndSettle();
    vede('Password: vault chiuso, aprilo per vedere da dove arriva');
    await sbloccaVault(archivio: archivio, principale: principale);
  });

  testWidgets('scelta, password principale, file ed eliminazione', (t) async {
    // P resta collegato a Dashlane, quindi fuori. Restano Q e la password propria di una sessione.
    final d = Archivio.caricaLocale(percorso: archivio)!.connessione(percorso: hostA, archivio: archivio);
    await salvaNelVault(
      rif: RiferimentoVault(archivio: archivio, profilo: 'Q', sessione: ''),
      passphrase: false,
      segreto: segreto,
      approvati: [host],
    );
    await salvaNelVault(
      rif: RiferimentoVault(archivio: archivio, profilo: '', sessione: d.sessione),
      passphrase: false,
      segreto: altro,
      approvati: [],
    );
    await avviaApp(t);
    Future<void> apri() async {
      for (final v in ['Strumenti', 'Vault', 'vault-esporta']) {
        await tocca(t, 'menu:$v');
      }
    }

    await apri();
    expect(k('esporta-voce:P'), findsNothing);
    expect(k('esporta-voce:$hostA'), findsOneWidget);
    expect(t.widget<FilledButton>(k('esporta:conferma')).onPressed, isNull, reason: 'nessuna voce già scelta');
    await tocca(t, 'esporta-voce:Q');

    // Annullare il salvataggio o sbagliare la password principale non scrive nulla.
    await esporta(t, principale);
    await t.pumpAndSettle();
    salva.dove = csv.path;
    await esporta(t, 'password sbagliata');
    await attendi(t, 'esporta:errore');
    expect(csv.existsSync(), isFalse);
    expect(esportazioniInChiaro(archivio: archivio), isEmpty);

    await esporta(t, principale);
    await attendi(t, 'esporta:elimina');
    expect(
      csv.readAsStringSync(),
      'Type,name,url,username,password,note,totp,collections\r\n'
      'Login,"Q","host-a.example.invalid","lab-admin","SEGRETO,""SINTETICO""",'
      '"Da OpenSessionForge, profilo Q\nHost: SSH host-a.example.invalid:22","","OpenSessionForge"\r\n',
    );
    expect(find.textContaining('SEGRETO'), findsNothing);
    final altri = tmp.listSync().whereType<File>().where((f) => f.path != csv.path);
    for (final f in altri) {
      expect(f.readAsStringSync(), isNot(contains('SEGRETO')), reason: f.path);
    }

    // Lasciato lì, «Segreti e collegamenti» lo ricorda e lo elimina.
    await tocca(t, 'esporta:lascia');
    expect(csv.existsSync(), isTrue);
    for (final v in ['Strumenti', 'Vault', 'vault-voci']) {
      await tocca(t, 'menu:$v');
    }
    expect(k('vault:in-chiaro'), findsOneWidget);
    await tocca(t, 'vault:elimina-in-chiaro');
    expect(csv.existsSync(), isFalse);
    expect(k('vault:in-chiaro'), findsNothing);
    await tocca(t, 'vault:chiudi-voci');

    // Un file che non viene da un'esportazione non si tocca.
    csv.writeAsStringSync('altro');
    expect(() => eliminaEsportazione(archivio: archivio, percorso: csv.path), throwsA(anything));
    expect(csv.existsSync(), isTrue);

    // Tutte, senza estensione, ed eliminazione subito.
    salva.dove = '${tmp.path}${sep}senza';
    await apri();
    await tocca(t, 'esporta:tutte');
    await esporta(t, principale);
    await attendi(t, 'esporta:elimina');
    final senza = File('${tmp.path}${sep}senza.csv');
    expect(senza.readAsLinesSync().where((r) => r.startsWith('Login,')), hasLength(2));
    expect(senza.readAsStringSync(), contains('"host-a","","'));
    await tocca(t, 'esporta:elimina');
    expect(senza.existsSync(), isFalse);
    expect(File('${tmp.path}${sep}esportazioni.txt').existsSync(), isFalse);

    // Una sessione nel cestino ha ancora la sua password nel vault, ma non si esporta.
    final a = Archivio.caricaLocale(percorso: archivio)!..elimina(id: d.sessione);
    a.salvaLocale(percorso: archivio);
    expect([for (final v in vociEsportabili(archivio: archivio)) v.nome], ['Q']);
  });
}
