// La finestra che chiede se un comando può partire. Esecuzione: flutter test test/mcp_conferma_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/src/rust/api/mcp.dart';

void main() {
  const dieci = Key('ai:invia-dieci');

  Future<RispostaComando? Function()> apri(WidgetTester t, {required bool sempre}) async {
    RispostaComando? risposta;
    final cosa = ConfermaMcp(client: 'prova', azione: 'comando', motivo: 'motivo', sempre: sempre);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => risposta = await confermaComando(c, cosa, finestra: 'uno', sessione: 'Lab/uno'),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pump();
    return () => risposta;
  }

  testWidgets('consenti per 10 minuti, ma non con un clic già partito', (t) async {
    final risposta = await apri(t, sempre: false);
    await t.tap(find.byKey(dieci));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(dieci), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(dieci));
    await t.pumpAndSettle();
    expect(risposta(), RispostaComando.siPerUnPo);
  });

  testWidgets('consenti sempre', (t) async {
    final risposta = await apri(t, sempre: false);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const Key('ai:invia-sempre')));
    await t.pumpAndSettle();
    expect(risposta(), RispostaComando.siSempre);
  });

  testWidgets('controllo completo: due sì, e le schede che restano fuori', (t) async {
    SceltaInvio? scelta;
    Future<void> apriScelta(List<String> completabili) async {
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => scelta = await scegliInvio(
                c,
                '«Prova»',
                insieme: true,
                completabili: completabili,
                escluse: ['tre (RDP)'],
                escluseCompleto: ['due (non collegata)', 'tre (RDP)'],
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await t.tap(find.text('apri'));
      await t.pumpAndSettle();
      expect(find.text('Restano com\'erano: tre (RDP).'), findsOneWidget);
      await t.tap(find.byKey(const Key('ai:invio:completo')));
      await t.pump();
      await t.tap(find.byKey(const Key('ai:permetti')));
      await t.pumpAndSettle();
    }

    await apriScelta(['uno']);
    expect(find.text('uno'), findsOneWidget);
    expect(find.text('Restano com\'erano: due (non collegata), tre (RDP).'), findsOneWidget);
    await t.tap(find.byKey(const Key('ai:completo-annulla')));
    await t.pumpAndSettle();
    expect((scelta, find.byKey(const Key('ai:permetti')).evaluate().length), (null, 1));
    await t.tap(find.byKey(const Key('ai:permetti')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('ai:completo-si')));
    await t.pumpAndSettle();
    expect(scelta, SceltaInvio.completo);

    // Senza schede adatte non si può scegliere: resta la conferma di tutto.
    await apriScelta([]);
    expect(scelta, SceltaInvio.conferma);
  });

  testWidgets('per una cancellazione si conferma solo quella; senza risposta è un no', (t) async {
    final risposta = await apri(t, sempre: true);
    expect(find.byKey(dieci), findsNothing);
    expect(find.byKey(const Key('ai:invia-sempre')), findsNothing);
    expect(find.text('Un comando così si conferma ogni volta.'), findsOneWidget);
    await t.pump(attesaAbbinamento);
    await t.pumpAndSettle();
    expect(risposta(), RispostaComando.no);
  });
}
