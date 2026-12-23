// Come si chiamano i programmi che chiedono di collegarsi. Esecuzione: flutter test test/mcp_nome_test.dart

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osf_app/mcp.dart';

void main() {
  test('solo Claude Desktop cambia nome', () {
    expect(nomeProgramma('local-agent-mode-opensessionforge'), 'Claude Desktop');
    expect(nomeProgramma('local-agent-mode-altro nome'), 'Claude Desktop');
    expect(nomeProgramma('claude-code'), 'claude-code');
    expect(nomeProgramma('un local-agent-mode-finto'), 'un local-agent-mode-finto');
    expect(nomeProgramma(''), 'Programma senza nome');
  });

  Future<void> apri(WidgetTester t, String nome) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(onPressed: () => chiediAbbinamento(c, nome), child: const Text('apri')),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
  }

  testWidgets('l\'abbinamento mostra anche il nome dichiarato', (t) async {
    await apri(t, 'local-agent-mode-opensessionforge');
    expect(find.text('Claude Desktop'), findsOneWidget);
    expect(find.text('Si presenta come «local-agent-mode-opensessionforge».'), findsOneWidget);
    await t.tap(find.byKey(const Key('ai:rifiuta')));
    await t.pumpAndSettle();
  });

  testWidgets('un nome che non cambia non si ripete', (t) async {
    await apri(t, 'claude-code');
    expect(find.text('claude-code'), findsOneWidget);
    expect(find.byKey(const Key('ai:nome-dichiarato')), findsNothing);
    await t.tap(find.byKey(const Key('ai:rifiuta')));
    await t.pumpAndSettle();
  });
}
