// Vault nell'app: creazione alla prima password ricordata, uso senza richieste, sblocco, host da
// approvare, segreto rifiutato, eliminazione. Nessun server: la connessione è simulata.
// Esecuzione dalla cartella app/: flutter test integration_test/vault_test.dart -d linux (o windows).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/main.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/src/rust/frb_generated.dart';
import 'package:osf_app/vault.dart';

const marcato = 'SEGRETO-SINTETICO-1';
const principale = 'principale di prova';
const rifiuto = 'FattoreRifiutato { indice: 0, metodo: "password" }';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  final tmp = Directory.systemTemp.createTempSync('osf-vault-');
  final archivio = '${tmp.path}${Platform.pathSeparator}archivio.json';
  tearDownAll(() => tmp.deleteSync(recursive: true));

  const hostA = 'Azienda/Linux/Produzione/host-a';
  const hostB = 'Azienda/Linux/Produzione/host-b';

  Finder k(String chiave) => find.byKey(Key(chiave));

  Future<void> tocca(WidgetTester t, String chiave) async {
    await t.ensureVisible(k(chiave));
    await t.pumpAndSettle();
    await t.tap(k(chiave));
    await t.pumpAndSettle();
  }

  Future<void> scrivi(WidgetTester t, String chiave, String testo) async {
    final campo = find.descendant(of: k(chiave), matching: find.byType(EditableText));
    // Dopo un clic su un pulsante la tastiera di prova va ricollegata al campo.
    await t.ensureVisible(campo);
    await t.pumpAndSettle();
    await t.tap(campo);
    await t.pump();
    await t.enterText(campo, testo);
    await t.pump();
  }

  /// Le operazioni del vault girano in Rust fuori dal thread dell'interfaccia: `pumpAndSettle` non le
  /// aspetta. In debug su Windows Argon2id può impiegare diversi secondi.
  Future<void> attendi(WidgetTester t, bool Function() vero, String cosa) async {
    final limite = DateTime.now().add(const Duration(seconds: 60));
    while (!vero()) {
      if (DateTime.now().isAfter(limite)) fail('$cosa: non arrivato in 60 secondi');
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
  }

  Future<void> conferma(WidgetTester t, {bool riesce = true}) async {
    await t.tap(k('vault:conferma'));
    await t.pump();
    await attendi(
      t,
      () => riesce ? k('vault:conferma').evaluate().isEmpty : k('vault:errore').evaluate().isNotEmpty,
      riesce ? 'chiusura della finestra del vault' : 'errore del vault',
    );
  }

  Future<void> salvata(WidgetTester t) =>
      attendi(t, () => find.text('Password salvata nel vault').evaluate().isNotEmpty, 'password salvata');

  DatiConnessione dati(String percorso) =>
      Archivio.caricaLocale(percorso: archivio)!.connessione(percorso: percorso, archivio: archivio);

  /// Avvia l'accesso; `esiti` sono le risposte simulate del server, nell'ordine.
  Future<List<Credenziali>> avvia(
    WidgetTester t,
    DatiConnessione d, [
    List<Object?> esiti = const [null],
    bool altre = false,
  ]) async {
    final tentativi = <Credenziali>[];
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => accedi(
                ctx,
                d,
                archivio: archivio,
                altre: altre,
                prova: (c) async {
                  tentativi.add(c);
                  return esiti[tentativi.length - 1];
                },
              ),
              child: const Text('avvia'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('avvia'));
    await t.pumpAndSettle();
    return tentativi;
  }

  void nessunSegretoSuDisco() {
    for (final f in tmp.listSync().whereType<File>()) {
      final testo = f.readAsStringSync();
      expect(testo, isNot(contains('SEGRETO-SINTETICO')), reason: f.path);
      expect(testo, isNot(contains(principale)), reason: f.path);
    }
  }

  testWidgets('prima password ricordata, uso, blocco, nuovo host', (t) async {
    Archivio.importa(percorso: percorsoLab).salvaLocale(percorso: archivio);
    compilaProfilo(archivio: archivio, nome: 'P', utente: 'lab-user', metodo: 'password', chiave: '');
    final a = dati(hostA);
    expect((a.profilo, a.utente, a.profiloManca), ('P', 'lab-user', ''));

    // Senza vault: finestra ridotta, casella spenta di serie.
    var c = await avvia(t, a);
    await scrivi(t, 'cred:password', marcato);
    await tocca(t, 'cred:connetti');
    expect((c.single.password, c.single.ricorda), (marcato, false));
    expect(statoVault(archivio: archivio).esiste, isFalse);

    // Ricordata ma accesso rifiutato: niente vault.
    c = await avvia(t, a, [rifiuto]);
    await scrivi(t, 'cred:password', 'sbagliata');
    await tocca(t, 'cred:ricorda');
    await tocca(t, 'cred:connetti');
    expect(c.single.ricorda, isTrue);
    expect(k('cred:motivo'), findsOneWidget);
    expect(statoVault(archivio: archivio).esiste, isFalse);

    // Riuscita: creazione del vault, poi solo questo host.
    c = await avvia(t, a);
    await scrivi(t, 'cred:password', marcato);
    await tocca(t, 'cred:ricorda');
    await tocca(t, 'cred:connetti');
    await scrivi(t, 'vault:nuova', 'corta');
    await conferma(t, riesce: false);
    expect(find.textContaining('almeno 12'), findsWidgets);
    await scrivi(t, 'vault:nuova', principale);
    await scrivi(t, 'vault:ripeti', 'principale diversa');
    await conferma(t, riesce: false);
    expect(find.textContaining('non coincidono'), findsOneWidget);
    await scrivi(t, 'vault:ripeti', principale);
    await conferma(t);
    await tocca(t, 'vault:solo-questo');
    await salvata(t);
    nessunSegretoSuDisco();

    // La volta dopo si connette da sola; a Dart arriva solo il riferimento.
    c = await avvia(t, dati(hostA));
    expect((c.single.dalVault, c.single.password), (true, ''));

    // Dopo il blocco: password principale errata, poi giusta.
    chiudiVault();
    c = await avvia(t, dati(hostA));
    expect(c, isEmpty);
    await scrivi(t, 'vault:principale', 'principale errata');
    await conferma(t, riesce: false);
    expect(find.textContaining('errata'), findsOneWidget);
    await scrivi(t, 'vault:principale', principale);
    await conferma(t);
    expect(c.single.dalVault, isTrue);

    // «Digita a mano» lascia il vault bloccato.
    chiudiVault();
    c = await avvia(t, dati(hostA));
    await tocca(t, 'vault:digita');
    expect(k('cred:password'), findsOneWidget);
    expect(statoVault(archivio: archivio).aperto, isFalse);
    await sbloccaVault(archivio: archivio, principale: principale);

    // Host non approvato dello stesso profilo: conferma, poi non chiede piu'.
    c = await avvia(t, dati(hostB));
    expect(c, isEmpty);
    expect(k('vault:host'), findsOneWidget);
    await tocca(t, 'vault:approva');
    expect(c.single.dalVault, isTrue);
    c = await avvia(t, dati(hostB));
    expect(c.single.dalVault, isTrue);
  });

  testWidgets('segreto rifiutato e sostituito, approvazione in blocco, rinomina del profilo', (t) async {
    // Il server non accetta piu' quella salvata: finestra completa con la casella gia' attiva.
    var c = await avvia(t, dati(hostA), [rifiuto, null]);
    expect(c.single.dalVault, isTrue);
    expect(k('cred:motivo'), findsOneWidget);
    await scrivi(t, 'cred:password', 'SEGRETO-SINTETICO-2');
    await tocca(t, 'cred:connetti');
    expect(c.last.ricorda, isTrue);
    if (k('vault:tutti').evaluate().isNotEmpty) await tocca(t, 'vault:tutti');
    await salvata(t);
    final voce = vociVault(archivio: archivio).single;
    expect((voce.nome, voce.ambito), ('P', 'profilo'));
    expect(voce.approvati.length, hostDelProfilo(archivio: archivio, profilo: 'P').length);
    nessunSegretoSuDisco();

    // Altro utente non nel profilo: la password non si puo' ricordare finche' non si salva nel profilo.
    await avvia(t, dati(hostA), const [null], true);
    await scrivi(t, 'cred:utente', 'lab-admin');
    await t.pumpAndSettle();
    expect(t.widget<CheckboxListTile>(k('cred:ricorda')).onChanged, isNull);
    await tocca(t, 'cred:salva-profilo');
    expect(t.widget<CheckboxListTile>(k('cred:ricorda')).onChanged, isNotNull);

    // Il segreto segue il profilo rinominato.
    final a = Archivio.caricaLocale(percorso: archivio)!;
    a.salvaProfilo(archivio: archivio, vecchio: 'P', nome: 'P2', utente: 'lab-user', metodo: 'password', chiave: '');
    c = await avvia(t, dati(hostA));
    expect(dati(hostA).profilo, 'P2');
    expect(c.single.dalVault, isTrue);
  });

  testWidgets('lucchetto, elenco dei segreti, cambio della password principale', (t) async {
    await t.pumpWidget(OsfApp(percorsoIniziale: percorsoLab, percorsoArchivio: archivio));
    await t.pumpAndSettle();
    Future<void> menuVault(String voce) async {
      for (final m in ['Strumenti', 'Vault', voce]) {
        await t.tap(k('menu:$m'));
        await t.pumpAndSettle();
      }
    }

    await tocca(t, 'lucchetto');
    expect(statoVault(archivio: archivio).aperto, isFalse);
    await tocca(t, 'lucchetto');
    await scrivi(t, 'vault:principale', principale);
    await conferma(t);
    expect(statoVault(archivio: archivio).aperto, isTrue);

    await menuVault('vault-cambia');
    await scrivi(t, 'vault:attuale', principale);
    await scrivi(t, 'vault:nuova', 'principale cambiata');
    await scrivi(t, 'vault:ripeti', 'principale cambiata');
    await conferma(t);
    chiudiVault();
    await expectLater(sbloccaVault(archivio: archivio, principale: principale), throwsA(anything));
    await sbloccaVault(archivio: archivio, principale: 'principale cambiata');

    await menuVault('vault-voci');
    expect(k('vault-voce:P2:password'), findsOneWidget);
    await tocca(t, 'vault-elimina:P2');
    expect(k('vault-voce:P2:password'), findsNothing);
    await tocca(t, 'vault:chiudi-voci');
    expect(vociVault(archivio: archivio), isEmpty);
  });
}
