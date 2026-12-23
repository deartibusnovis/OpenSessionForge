import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Il ponte vero, compilato da `mcp/`.
const pontePerProve = String.fromEnvironment('OSF_MCP_PONTE');

/// Un client MCP come Claude Code: avvia `osf-mcp` e gli parla sui suoi canali standard.
class ClientMcpProva {
  ClientMcpProva._(this._processo);

  final Process _processo;
  final _risposte = <int, Map<String, dynamic>>{};
  int _n = 0;

  static Future<ClientMcpProva> avvia(String cartella, {String nome = 'client-di-prova'}) async {
    final p = await Process.start(pontePerProve, const [], environment: {'OSF_MCP_CARTELLA': cartella});
    final c = ClientMcpProva._(p);
    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((r) {
      final j = jsonDecode(r) as Map<String, dynamic>;
      if (j['id'] case final int id) c._risposte[id] = j;
    });
    p.stderr.drain<void>();
    c._manda({
      'id': 0,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, Object>{},
        'clientInfo': {'name': nome, 'version': '1'},
      },
    });
    c._manda({'method': 'notifications/initialized'});
    return c;
  }

  void _manda(Map<String, Object?> m) => _processo.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...m}));

  /// Chiama uno strumento facendo intanto avanzare l'app, che deve rispondere.
  Future<({String testo, bool errore})> chiama(
    WidgetTester t,
    String strumento, {
    Map<String, Object?> con = const {},
    Future<void> Function()? intanto,
  }) async {
    final id = ++_n;
    _manda({
      'id': id,
      'method': 'tools/call',
      'params': {'name': strumento, 'arguments': con},
    });
    await intanto?.call();
    for (var i = 0; i < 200 && !_risposte.containsKey(id); i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    final r = _risposte.remove(id)?['result'] as Map<String, dynamic>?;
    if (r == null) fail('nessuna risposta a $strumento');
    final contenuto = (r['content'] as List<dynamic>).single as Map<String, dynamic>;
    return (testo: contenuto['text'] as String, errore: r['isError'] as bool);
  }

  /// Le finestre collegate, id per nome, e quante altre sono aperte.
  Future<({Map<String, String> finestre, int altre})> elenco(WidgetTester t) async {
    final r = await chiama(t, 'list_sessions');
    if (r.errore) fail(r.testo);
    final j = jsonDecode(r.testo) as Map<String, dynamic>;
    return (
      finestre: {
        for (final f in (j['windows'] as List<dynamic>).cast<Map<String, dynamic>>())
          f['name'] as String: f['window_id'] as String,
      },
      altre: j['other_open_windows_without_your_access'] as int,
    );
  }

  void chiudi() => _processo.kill();
}
