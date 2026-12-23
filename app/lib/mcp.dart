// Agenti AI collegati all'app (R17), in sola lettura: consensi, abbinamento, elenco e revoca.
// Il server sta in Rust; qui ci sono gli schermi e le finestre di dialogo.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/mcp_testo.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/mcp.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';
import 'package:xterm/xterm.dart';

/// Proprietà ereditabile di cartelle e sessioni, con il suo unico valore (come nel core).
const proprietaAi = 'accesso AI';
const aiSolaLettura = 'sola lettura';

/// Cosa dice l'albero di una sessione.
enum ConsensoAi { mai, letture, nonDetto }

ConsensoAi consensoDi(VoceAlbero? v) {
  final p = v?.proprieta.where((p) => p.nome == proprietaAi).firstOrNull;
  if (p == null || p.origine == 'predefinito') return ConsensoAi.nonDetto;
  return p.valore == aiSolaLettura ? ConsensoAi.letture : ConsensoAi.mai;
}

/// Una finestra può collegarsi da sé o staccarsi, ma non scavalca il «mai» dell'albero.
bool aiPuoLeggere(ConsensoAi albero, {required bool? scheda, required bool tutte}) =>
    albero != ConsensoAi.mai && (scheda ?? (tutte || albero == ConsensoAi.letture));

/// Segreti di una scheda, tenuti in Rust.
class NascostiRust implements ElencoNascosti {
  NascostiRust(this.segreti);
  final SegretiNascosti segreti;

  @override
  void aggiungi(String testo) => segreti.aggiungi(testo: testo);

  @override
  void dubita(String testo) => segreti.dubita(testo: testo);

  @override
  void visto(String testo) => segreti.visto(testo: testo);
}

/// Ciò che un agente riceve di un terminale, senza i segreti.
TestoMcp leggiPerAgente(
  Terminal t,
  SegretiNascosti segreti,
  LetturaMcp cosa, {
  required String nome,
  required String stato,
}) {
  final l = cosa.schermo ? leggiSchermo(t) : leggiRighe(t, da: cosa.da, massimo: cosa.massimo);
  return TestoMcp(
    nome: nome,
    stato: stato,
    righe: segreti.filtra(
      righe: [for (final r in l.righe) RigaTesto(testo: r.testo, continua: r.continua, piena: r.piena)],
    ),
    segno: l.segno,
    restano: l.restano,
    ripartito: l.ripartito,
    colonne: t.viewWidth,
    altezza: t.viewHeight,
    schermoIntero: t.isUsingAltBuffer,
  );
}

/// Cartella con il recapito dell'app per il ponte; sostituibile nelle prove.
String? cartellaMcp;

/// Il server dell'app. Avvisa quando cambiano scelte o abbinamenti.
class AgentiAi extends ChangeNotifier {
  static AgentiAi? _corrente;

  StatoMcp _stato = const StatoMcp(attivo: false, tutte: false, client: []);
  String? _archivio;
  bool _smontato = false;

  bool get attivo => _stato.attivo;
  bool get tutte => _stato.tutte;
  List<ClientMcp> get client => _stato.client;
  String? get archivio => _archivio;

  /// Un errore in una delle funzioni arriverebbe a Rust come un guasto: vale come un no.
  Future<void> avvia({
    required String? archivio,
    required Future<bool> Function(String nome) abbina,
    required List<FinestraMcp> Function() finestre,
    required TestoMcp? Function(String chiave, LetturaMcp cosa) leggi,
  }) async {
    _corrente = this;
    _archivio = archivio;
    T prova<T>(T Function() f, T altrimenti) {
      if (_smontato) return altrimenti;
      try {
        return f();
      } catch (_) {
        return altrimenti;
      }
    }

    try {
      await avviaMcp(
        archivio: archivio,
        cartella: cartellaMcp,
        abbina: (nome) async {
          try {
            final si = !_smontato && await abbina(nome);
            // Rust salva subito dopo la risposta.
            Timer(const Duration(milliseconds: 300), aggiorna);
            return si;
          } catch (_) {
            return false;
          }
        },
        finestre: () => prova(finestre, const []),
        leggi: (chiave, cosa) => prova(() => leggi(chiave, cosa), null),
      );
      aggiorna();
      // Dopo un aggiornamento anche la copia del ponte va rinnovata.
      if (attivo) await ponteMcp();
    } finally {
      aggiorna();
    }
  }

  void aggiorna() {
    if (_smontato) return;
    _stato = statoMcp();
    notifyListeners();
  }

  Future<void> attiva(bool si) async {
    try {
      await attivaMcp(si: si);
    } finally {
      aggiorna();
    }
  }

  void _subito(void Function() f) {
    try {
      f();
    } finally {
      aggiorna();
    }
  }

  void revoca(String id) => _subito(() => revocaMcp(id: id));
  void togliTutte() => _subito(togliTutteMcp);
  void scollegaTutto() => _subito(scollegaTuttoMcp);

  @override
  void dispose() {
    _smontato = true;
    if (_corrente == this) {
      _corrente = null;
      fermaMcp();
    }
    super.dispose();
  }
}

/// «AI collegata» su una scheda o un riquadro; un clic scollega subito.
class SegnoAgente extends StatelessWidget {
  const SegnoAgente({super.key, required this.onScollega, this.esteso = false});

  final VoidCallback onScollega;

  /// Con la scritta intera, dove c'è posto.
  final bool esteso;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'AI collegata: può leggere schermo e scrollback. Clic per scollegare',
    child: InkWell(
      onTap: onScollega,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: Osf.bluSfondo,
          border: Border.all(color: Osf.accento),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          esteso ? 'AI collegata' : 'AI',
          style: const TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w600, color: Osf.accento),
        ),
      ),
    ),
  );
}

/// Quanto resta aperta la richiesta di abbinamento, come in `osf-mcp`.
const attesaAbbinamento = Duration(seconds: 45);

/// Chiede se abbinare un programma. Senza risposta si chiude da sé e vale come un no.
Future<bool> chiediAbbinamento(BuildContext context, String nome) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _Abbinamento(nome)) ?? false;

class _Abbinamento extends StatefulWidget {
  const _Abbinamento(this.nome);
  final String nome;

  @override
  State<_Abbinamento> createState() => _AbbinamentoState();
}

class _AbbinamentoState extends State<_Abbinamento> {
  /// Compare mentre si sta facendo altro: un clic già partito non deve accettare.
  bool _pronto = false;
  late final Timer _attesa = Timer(const Duration(seconds: 1), () => setState(() => _pronto = true));
  late final Timer _scadenza = Timer(attesaAbbinamento, () => _chiudi(false));

  @override
  void initState() {
    super.initState();
    _attesa;
    _scadenza;
  }

  @override
  void dispose() {
    _attesa.cancel();
    _scadenza.cancel();
    super.dispose();
  }

  void _chiudi(bool si) {
    final rotta = ModalRoute.of(context);
    if (rotta == null || !rotta.isActive) return;
    // Sopra può esserci un'altra finestra: si chiude questa, non quella.
    rotta.isCurrent ? Navigator.pop(context, si) : Navigator.of(context).removeRoute(rotta, si);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Esc premuto in vim non deve rispondere qui.
    canPop: false,
    child: FinestraRidimensionabile(
      chiave: 'ai-abbina',
      larghezza: 480,
      altezza: 300,
      larghezzaMin: 380,
      altezzaMin: 240,
      titolo: const Text('Un agente AI chiede di collegarsi'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              widget.nome.isEmpty ? 'Programma senza nome' : widget.nome,
              key: const Key('ai:nome-client'),
              style: const TextStyle(fontFamily: Osf.mono, fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const Text(
              'Accetta solo se l\'hai avviato tu adesso: il nome lo dichiara il programma e l\'app non può verificarlo.',
            ),
            const Text(
              'Leggerà soltanto le finestre che colleghi. Non può scrivere né aprire sessioni.',
              style: TextStyle(color: Osf.attenuato, fontSize: 12.5),
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(key: const Key('ai:rifiuta'), onPressed: () => _chiudi(false), child: const Text('Rifiuta')),
        FilledButton(
          key: const Key('ai:accetta'),
          onPressed: _pronto ? () => _chiudi(true) : null,
          child: const Text('Accetta'),
        ),
      ],
    ),
  );
}

/// Strumenti › Agenti AI. `collegate` sono le finestre leggibili adesso.
Future<void> mostraAgenti(
  BuildContext context,
  AgentiAi agenti, {
  required List<String> Function() collegate,
  required VoidCallback onScollegaTutto,
}) {
  // Per la data dell'ultima richiesta di ogni client.
  agenti.aggiorna();
  return showDialog<void>(context: context, builder: (_) => _FinestraAgenti(agenti, collegate, onScollegaTutto));
}

class _FinestraAgenti extends StatefulWidget {
  const _FinestraAgenti(this.agenti, this.collegate, this.onScollegaTutto);
  final AgentiAi agenti;
  final List<String> Function() collegate;
  final VoidCallback onScollegaTutto;

  @override
  State<_FinestraAgenti> createState() => _FinestraAgentiState();
}

class _FinestraAgentiState extends State<_FinestraAgenti> {
  String? _ponte;
  String? _errore;
  bool _inCorso = false;

  AgentiAi get _agenti => widget.agenti;

  @override
  void initState() {
    super.initState();
    _trovaPonte();
  }

  Future<void> _trovaPonte() async {
    try {
      final p = await ponteMcp();
      if (mounted) setState(() => _ponte = p);
    } catch (e) {
      if (mounted) setState(() => _errore = 'Ponte per i client non trovato: ${testoErrore(e)}');
    }
  }

  Future<void> _prova(FutureOr<void> Function() f) async {
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      await f();
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (mounted) setState(() => _inCorso = false);
  }

  Future<void> _tutte(bool si) async {
    if (!si) return _prova(_agenti.togliTutte);
    await mostraFinestra(
      context,
      FinestraPrincipale(
        chiave: 'ai-tutte',
        titolo: 'Collega tutte le sessioni SSH',
        altezza: 300,
        campi: const [('ai:principale', 'Password principale del vault')],
        note: const [
          'Gli agenti abbinati leggeranno ogni finestra SSH, anche quelle che apri dopo. '
              'Restano escluse le sessioni con «accesso AI» su «mai».',
        ],
        conferma: 'Collega tutte',
        controlla: (v) => v[0].isEmpty ? 'Scrivi la password principale.' : null,
        esegui: (v) => consentiTutteMcp(archivio: _agenti.archivio, password: v[0]),
      ),
    );
    _agenti.aggiorna();
  }

  Widget _titolo(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Text(
      t,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Osf.accento),
    ),
  );

  Widget _nota(String t, {Key? key, Color colore = Osf.attenuato}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
    child: Text(
      t,
      key: key,
      style: TextStyle(fontSize: 12.5, color: colore),
    ),
  );

  Widget _daCopiare(String chiave, String nome, String testo) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(nome, style: const TextStyle(fontSize: 12.5)),
        const SizedBox(height: 4),
        Container(
          color: Osf.centro,
          padding: const EdgeInsets.only(left: 10),
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  testo,
                  key: Key('ai:$chiave'),
                  style: const TextStyle(fontFamily: Osf.mono, fontSize: 12),
                ),
              ),
              IconButton(
                key: Key('ai:copia-$chiave'),
                tooltip: 'Copia',
                iconSize: 16,
                icon: const Icon(Icons.copy),
                onPressed: () => Clipboard.setData(ClipboardData(text: testo)),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  static String _quando(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String due(int n) => '$n'.padLeft(2, '0');
    return '${due(d.day)}/${due(d.month)} ${due(d.hour)}:${due(d.minute)}';
  }

  List<Widget> _contenuto() {
    final vault = statoVault(archivio: _agenti.archivio).esiste;
    final collegate = widget.collegate();
    return [
      SwitchListTile(
        key: const Key('ai:attivo'),
        value: _agenti.attivo,
        onChanged: _inCorso ? null : (si) => _prova(() => _agenti.attiva(si)),
        title: const Text('Accetta agenti AI'),
        subtitle: const Text(
          'Programmi su questo PC, come Claude Code, leggono le finestre SSH che colleghi. Solo lettura.',
        ),
      ),
      if (_errore case final e?) _nota(e, key: const Key('ai:errore'), colore: Osf.errore),
      if (_agenti.attivo) ...[
        if (_ponte case final ponte?) ...[
          _titolo('COLLEGA UN CLIENT'),
          _daCopiare('claude-code', 'Claude Code, da un terminale:', comandoClaudeCode(ponte)),
          _daCopiare('claude-desktop', 'Claude Desktop, in claude_desktop_config.json:', configClaudeDesktop(ponte)),
          _nota('Alla prima richiesta l\'app ti chiede se accettare il programma.'),
        ],
        _titolo('CLIENT ABBINATI'),
        if (_agenti.client.isEmpty) _nota('Nessuno.'),
        for (final c in _agenti.client)
          ListTile(
            key: Key('ai:client:${c.nome}'),
            dense: true,
            leading: const Icon(Icons.smart_toy_outlined, size: 18),
            title: Text(c.nome.isEmpty ? 'Programma senza nome' : c.nome),
            subtitle: Text(
              'abbinato il ${_quando(c.dal)}'
              '${c.ultimo == null ? '' : ', ultima richiesta ${_quando(c.ultimo!)}'}',
            ),
            trailing: TextButton(
              key: Key('ai:revoca:${c.nome}'),
              onPressed: () => _prova(() => _agenti.revoca(c.id)),
              child: const Text('Revoca'),
            ),
          ),
        _titolo('FINESTRE COLLEGATE'),
        _nota(
          collegate.isEmpty
              ? 'Nessuna. Tasto destro su una scheda SSH › Collega agente AI.'
              : '${collegate.join(', ')}. Di queste si legge anche lo scrollback già sullo schermo.',
          key: const Key('ai:collegate'),
        ),
        _nota('Per una cartella intera: Proprietà › accesso AI.'),
        SwitchListTile(
          key: const Key('ai:tutte'),
          value: _agenti.tutte,
          onChanged: _inCorso || !vault && !_agenti.tutte ? null : _tutte,
          title: const Text('Tutte le sessioni SSH'),
          subtitle: Text(
            vault ? 'Anche quelle che apri dopo. Chiede la password principale.' : 'Prima serve un vault.',
          ),
        ),
        _titolo('COSA NON SI LEGGE'),
        _nota(
          'Le finestre bloccate, le password usate per entrare e ciò che digiti dove il server non lo mostra. '
          'Il resto dello schermo va al servizio AI del client così com\'è: chiavi o password stampate da un '
          'comando comprese.',
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _agenti,
    builder: (context, _) => FinestraRidimensionabile(
      chiave: 'agenti-ai',
      larghezza: 620,
      altezza: _agenti.attivo ? 620 : 260,
      larghezzaMin: 420,
      altezzaMin: 240,
      titolo: const Text('Agenti AI'),
      contenuto: Material(
        type: MaterialType.transparency,
        child: ListView(key: const Key('ai:elenco'), children: _contenuto()),
      ),
      azioni: [
        if (_agenti.attivo)
          TextButton(
            key: const Key('ai:scollega-tutto'),
            style: TextButton.styleFrom(foregroundColor: Osf.errore),
            onPressed: () => _prova(widget.onScollegaTutto),
            child: const Text('Scollega tutto'),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Chiudi')),
      ],
    ),
  );
}

String comandoClaudeCode(String ponte) => 'claude mcp add -s user opensessionforge -- "$ponte"';

String configClaudeDesktop(String ponte) => jsonEncode({
  'mcpServers': {
    'opensessionforge': {'command': ponte},
  },
});

/// Scelta della proprietà «accesso AI»: `valore` `null` = eredita, `''` = mai.
Future<({String? valore})?> scegliAccessoAi(BuildContext context, String percorso, ValoreRisolto attuale) {
  final scelta = attuale.locale ? attuale.valore ?? '' : null;
  Widget voce(BuildContext ctx, String chiave, String? valore, String titolo, String nota) => ListTile(
    key: Key('ai:$chiave'),
    selected: valore == scelta,
    leading: Icon(valore == scelta ? Icons.radio_button_checked : Icons.radio_button_off, size: 18),
    title: Text(titolo),
    subtitle: Text(nota),
    onTap: () => Navigator.pop(ctx, (valore: valore)),
  );
  return showDialog<({String? valore})>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'accesso-ai',
      larghezza: 520,
      altezza: 400,
      larghezzaMin: 380,
      altezzaMin: 280,
      titolo: Text('$proprietaAi su $percorso'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            voce(ctx, 'eredita', null, 'Eredita', 'Vale la cartella sopra; se nessuna dice nulla, decidi per finestra'),
            voce(
              ctx,
              'letture',
              aiSolaLettura,
              'Sola lettura',
              'Gli agenti abbinati leggono schermo e scrollback di ogni finestra SSH',
            ),
            voce(ctx, 'mai', '', 'Mai', 'Nemmeno collegando la finestra o tutte le sessioni'),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Vale subito, anche per le finestre aperte, se in Strumenti › Agenti AI l\'accesso è acceso.',
                style: TextStyle(color: Osf.attenuato, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
      azioni: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla'))],
    ),
  );
}
