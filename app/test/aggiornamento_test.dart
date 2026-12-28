// Avviso di nuova versione e aggiornamento con un motore finto: nessuna rete, nessuna libreria Rust.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/aggiornamento.dart';
import 'package:osf_app/tema.dart';

NuovaVersione versione(String v) => (
  versione: v,
  note: [
    (versione: v, data: '2026-01-31', voci: ['Seconda novità finta']),
    (versione: '9.9.9', data: '2026-01-30', voci: ['Prima novità finta']),
  ],
);

class MotoreFinto implements Motore {
  NuovaVersione? nuova = versione('9.9.10');
  String? guasto;
  int ricerche = 0;
  int annullati = 0;
  int installazioni = 0;

  /// Se c'è, l'installazione dura finché non si completa: su Fedora aspetta la password.
  Completer<void>? installazione;
  StreamController<double> flusso = StreamController();

  @override
  Future<NuovaVersione?> cerca() async {
    ricerche++;
    return guasto == null ? nuova : throw guasto!;
  }

  @override
  Stream<double> scarica() => (flusso = StreamController()).stream;

  @override
  void annulla() => annullati++;

  @override
  Future<void> installaAllaChiusura() async {
    installazioni++;
    await installazione?.future;
  }
}

late MotoreFinto motore;
late int uscite;
late int sessioni;

ControlloVersione controllo({String? saltata, void Function(String)? alSalto, DateTime Function()? adesso}) =>
    ControlloVersione(
      motore,
      saltata: saltata,
      alSalto: alSalto,
      adesso: adesso,
      sessioniAperte: () => sessioni,
      esci: () async => uscite++,
    );

Future<void> mostra(WidgetTester t, ControlloVersione? c, {bool fermo = false}) => t.pumpWidget(
  MaterialApp(
    theme: temaOsf(),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: fermo),
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AvvisoVersione(installata: '9.9.8', controllo: c),
            const SizedBox(height: 400),
            const TextField(),
            if (c != null)
              Builder(
                builder: (ctx) =>
                    TextButton(onPressed: () => controllaOra(ctx, '9.9.8', c), child: const Text('controlla ora')),
              ),
          ],
        ),
      ),
    ),
  ),
);

final popup = find.byKey(const Key('novita'));
final colorato = find.byKey(const Key('versione:nuova'));
Finder tasto(String nome) => find.byKey(Key('novita:$nome'));

double opacita(WidgetTester t) => t
    .widget<FadeTransition>(
      find.ancestor(of: find.byKey(const Key('versione')), matching: find.byType(FadeTransition)).first,
    )
    .opacity
    .value;

void main() {
  setUp(() {
    motore = MotoreFinto();
    uscite = 0;
    sessioni = 0;
  });

  /// Apre l'app finta con il controllo automatico acceso e aspetta la fine del lampeggio.
  Future<ControlloVersione> avviata(WidgetTester t, {DateTime Function()? adesso}) async {
    final c = controllo(adesso: adesso);
    addTearDown(c.dispose);
    await mostra(t, c);
    c.automatico(true);
    await t.pumpAndSettle();
    return c;
  }

  /// Con il timer orario acceso la prova non finirebbe.
  void spegni(ControlloVersione c) => c.automatico(false);

  testWidgets('nessuna novità, o build che non si aggiorna: nessun avviso', (t) async {
    motore.nuova = null;
    final c = await avviata(t);
    expect(find.byKey(const Key('versione')), findsNothing);
    expect(colorato, findsNothing);
    spegni(c);
    await mostra(t, null);
    expect(find.byKey(const Key('versione')), findsNothing);
  });

  testWidgets('novità: lampeggia una volta, poi resta colorato; popup con le note', (t) async {
    final c = controllo();
    addTearDown(c.dispose);
    await mostra(t, c);
    c.automatico(true);
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(opacita(t), lessThan(0.3), reason: 'a metà del primo lampeggio');
    await t.pumpAndSettle();
    expect(opacita(t), 1);
    expect(t.widget<Text>(find.byKey(const Key('versione'))).data, 'Disponibile la 9.9.10');
    expect(t.widget<Text>(find.byKey(const Key('versione'))).style!.color, Osf.sovrascritto);
    expect(find.text('Prima novità finta'), findsOneWidget);
    expect(find.text('Seconda novità finta'), findsOneWidget);
    await t.pump(ControlloVersione.periodo);
    await t.pump(const Duration(milliseconds: 300));
    expect(opacita(t), 1, reason: 'lo stesso avviso non lampeggia due volte');
    spegni(c);
  });

  testWidgets('animazioni disattivate nel sistema: solo il colore', (t) async {
    final c = controllo();
    addTearDown(c.dispose);
    await mostra(t, c, fermo: true);
    c.automatico(true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(opacita(t), 1);
    spegni(c);
  });

  testWidgets('il popup non toglie il focus a chi scrive, nemmeno con un clic', (t) async {
    final c = controllo();
    addTearDown(c.dispose);
    await mostra(t, c);
    await t.tap(find.byType(TextField));
    await t.pump();
    c.automatico(true);
    await t.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 30),
    );
    expect(popup, findsOneWidget);
    bool scrive() => t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;
    expect(scrive(), isTrue);
    await t.tap(tasto('posponi'));
    await t.pump();
    await t.pump();
    expect(popup, findsNothing);
    expect(scrive(), isTrue);
    spegni(c);
  });

  testWidgets('Posponi: il numero resta colorato, il popup torna dopo 24 ore o con un clic', (t) async {
    var ora = DateTime(2026);
    final c = await avviata(t, adesso: () => ora);
    await t.tap(tasto('posponi'));
    Future<void> passano(int ore) async {
      for (var i = 0; i < ore; i++) {
        ora = ora.add(const Duration(hours: 1));
        await t.pump(const Duration(hours: 1));
      }
      await t.pumpAndSettle();
    }

    await passano(23);
    expect(popup, findsNothing);
    expect(colorato, findsOneWidget);
    await passano(1);
    expect(popup, findsOneWidget);
    await t.tap(tasto('posponi'));
    await t.pumpAndSettle();
    await t.tap(colorato);
    await t.pumpAndSettle();
    expect(popup, findsOneWidget);
    spegni(c);
  });

  testWidgets('una versione più nuova di quella posposta apre subito il popup', (t) async {
    final c = await avviata(t);
    await t.tap(tasto('posponi'));
    motore.nuova = versione('9.9.11');
    await t.pump(ControlloVersione.periodo);
    await t.pumpAndSettle();
    expect(find.text('È uscita la 9.9.11'), findsOneWidget);
    spegni(c);
  });

  testWidgets('Salta versione: silenzio fino alla successiva, ma a richiesta si vede', (t) async {
    final saltate = <String>[];
    final c = controllo(alSalto: saltate.add);
    addTearDown(c.dispose);
    await mostra(t, c);
    c.automatico(true);
    await t.pumpAndSettle();
    await t.tap(tasto('salta'));
    await t.pumpAndSettle();
    expect(saltate, ['9.9.10']);
    expect(popup, findsNothing);
    expect(colorato, findsNothing);
    spegni(c);

    // Al riavvio la scelta vale ancora; la versione dopo invece si annuncia.
    final d = controllo(saltata: '9.9.10');
    addTearDown(d.dispose);
    await mostra(t, d);
    d.automatico(true);
    await t.pumpAndSettle();
    expect(popup, findsNothing);
    await t.tap(find.text('controlla ora'));
    await t.pumpAndSettle();
    expect(popup, findsOneWidget);
    await t.tap(tasto('posponi'));
    motore.nuova = versione('9.9.11');
    await t.pump(ControlloVersione.periodo);
    await t.pumpAndSettle();
    expect(find.text('È uscita la 9.9.11'), findsOneWidget);
    spegni(d);
  });

  testWidgets('controlla all\'avvio e ogni ora; gli errori non si vedono; spento non controlla', (t) async {
    motore.guasto = 'rete assente';
    final c = await avviata(t);
    expect((motore.ricerche, c.errore), (1, 'rete assente'));
    expect(find.textContaining('rete assente'), findsNothing);
    motore.guasto = null;
    await t.pump(ControlloVersione.periodo);
    await t.pumpAndSettle();
    expect(motore.ricerche, 2);
    expect(colorato, findsOneWidget);
    spegni(c);
    await t.pumpAndSettle();
    expect(colorato, findsNothing);
    expect(popup, findsNothing);
    await t.pump(const Duration(hours: 5));
    expect(motore.ricerche, 2);
  });

  testWidgets('controllo a richiesta: dice l\'esito anche se fallisce', (t) async {
    motore.nuova = null;
    final c = controllo();
    addTearDown(c.dispose);
    await mostra(t, c);
    await t.tap(find.text('controlla ora'));
    await t.pumpAndSettle();
    expect(find.text('La 9.9.8 è la versione più recente.'), findsOneWidget);
    await t.tap(find.text('Chiudi'));
    await t.pumpAndSettle();
    motore.guasto = 'rete assente';
    await t.tap(find.text('controlla ora'));
    await t.pumpAndSettle();
    expect(find.text('Controllo non riuscito: rete assente.'), findsOneWidget);
  });

  testWidgets('Aggiorna senza sessioni aperte: scarica, installa ed esce', (t) async {
    final c = await avviata(t);
    await t.tap(tasto('aggiorna'));
    await t.pump();
    motore.flusso.add(0.42);
    await t.pump();
    await t.pump();
    expect(find.text('Scarico: 42%'), findsOneWidget);
    // Il controllo orario non tocca la versione che si sta scaricando.
    motore.nuova = versione('9.9.11');
    await t.pump(ControlloVersione.periodo);
    expect(motore.ricerche, 1);
    motore.flusso.add(1);
    await t.pump();
    await t.pump();
    expect(find.text('Verifico e preparo i file...'), findsOneWidget);
    unawaited(motore.flusso.close());
    await t.pump();
    await t.pump();
    expect((motore.installazioni, uscite), (1, 1));
    spegni(c);
  });

  testWidgets('Aggiorna con sessioni aperte: prima di riavviare chiede', (t) async {
    sessioni = 2;
    final c = await avviata(t);
    await t.tap(tasto('aggiorna'));
    await t.pump();
    unawaited(motore.flusso.close());
    await t.pumpAndSettle();
    expect(find.textContaining('Ci sono 2 sessioni aperte'), findsOneWidget);
    expect((motore.installazioni, uscite), (0, 0));
    await t.tap(tasto('posponi'));
    await t.pumpAndSettle();
    expect(popup, findsNothing);
    // Resta pronta: un clic sul numero e si riavvia, senza scaricare di nuovo.
    await t.tap(colorato);
    await t.pumpAndSettle();
    await t.tap(tasto('riavvia'));
    await t.pump();
    expect((motore.installazioni, uscite), (1, 1));
    spegni(c);
  });

  testWidgets('password annullata: l\'app resta aperta, dice perché e si può riprovare', (t) async {
    sessioni = 1;
    final attesa = motore.installazione = Completer<void>();
    final c = await avviata(t);
    await t.tap(tasto('aggiorna'));
    await t.pump();
    unawaited(motore.flusso.close());
    await t.pumpAndSettle();
    await t.tap(tasto('riavvia'));
    await t.pump();
    // Durante l'attesa niente pulsanti e un secondo avvio non parte.
    expect(tasto('riavvia'), findsNothing);
    await c.riavvia();
    expect((motore.installazioni, uscite), (1, 0));
    attesa.completeError('password non data');
    await t.pumpAndSettle();
    expect(find.textContaining('password non data'), findsOneWidget);
    expect(tasto('aggiorna'), findsOneWidget);
    expect(uscite, 0);
    spegni(c);
  });

  testWidgets('scaricamento fallito: dice perché e si può riprovare', (t) async {
    final c = await avviata(t);
    await t.tap(tasto('aggiorna'));
    await t.pump();
    motore.flusso.addError('il file scaricato non corrisponde a quello firmato');
    await t.pumpAndSettle();
    expect(find.textContaining('non corrisponde a quello firmato'), findsOneWidget);
    expect((motore.installazioni, uscite), (0, 0));
    await t.tap(tasto('aggiorna'));
    await t.pump();
    expect(c.fase, isA<Scaricamento>());
    await t.tap(tasto('annulla'));
    motore.flusso.addError('scaricamento annullato');
    await t.pumpAndSettle();
    expect(motore.annullati, 1);
    expect(c.fase, isA<Scelta>());
    expect(tasto('aggiorna'), findsOneWidget);
    spegni(c);
  });

  testWidgets('finestra chiusa durante il lampeggio', (t) async {
    final c = controllo();
    addTearDown(c.dispose);
    await mostra(t, c);
    c.automatico(true);
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpWidget(const SizedBox());
    expect(t.takeException(), isNull);
    spegni(c);
  });
}
