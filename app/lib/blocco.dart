// Blocco di una sessione o di tutta l'app (R15): copertura, sblocco e tempo di inattività.
// Le connessioni restano aperte; a scheda bloccata l'input lo scarta Rust, la copertura nasconde il
// contenuto. Le password le controlla Rust: qui passano solo dal campo di testo.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/mcp.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/blocco.dart';
import 'package:osf_app/src/rust/api/hello.dart';
import 'package:osf_app/src/rust/api/sincronia.dart' show dimenticaSincronia;
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

/// Nome della proprietà ereditabile con i minuti di inattività di una sessione.
const proprietaBlocco = 'blocco per inattività';

/// Tempi a scelta, in minuti (gli stessi del core).
const minutiBlocco = [1, 5, 15];

String testoMinuti(int m) => m == 1 ? '1 minuto' : '$m minuti';

/// Valore di una proprietà come si legge nel pannello.
String testoValore(ValoreRisolto p) {
  if (p.nome == proprietaAi && p.valore == null) {
    return switch (p.origine) {
      'non applicabile' => '—',
      'predefinito' => 'non impostato',
      _ => 'mai',
    };
  }
  if (p.nome != proprietaBlocco) return p.valore ?? '—';
  if (p.origine == 'predefinito') return 'come in Opzioni';
  return testoTempo(int.tryParse(p.valore ?? '') ?? 0);
}

/// Come [testoMinuti], con 0 = mai.
String testoTempo(int m) => m == 0 ? 'mai' : testoMinuti(m);

/// Chi decide dopo quanto si blocca una scheda, dal più forte.
enum FonteBlocco { scheda, sessione, cartella, opzioni }

/// Minuti di inattività, 0 = mai, e da dove vengono.
typedef TempoBlocco = ({int minuti, FonteBlocco fonte, String? cartella});

/// Il tempo di una scheda: il suo, poi quello della sessione, della cartella e infine di Opzioni.
TempoBlocco tempoBlocco({int? scheda, VoceAlbero? voce, required int predefinito}) {
  if (scheda != null) return (minuti: scheda, fonte: FonteBlocco.scheda, cartella: null);
  final p = voce?.proprieta.where((p) => p.nome == proprietaBlocco).firstOrNull;
  if (p == null || p.origine == 'predefinito') {
    return (minuti: predefinito, fonte: FonteBlocco.opzioni, cartella: null);
  }
  return (
    minuti: int.tryParse(p.valore ?? '') ?? 0,
    fonte: p.locale ? FonteBlocco.sessione : FonteBlocco.cartella,
    cartella: p.locale ? null : p.origine,
  );
}

String testoFonte(TempoBlocco t) => switch (t.fonte) {
  FonteBlocco.scheda => 'solo questa scheda',
  FonteBlocco.sessione => 'della sessione',
  // Solo il nome della cartella: il percorso intero non sta nel menu.
  FonteBlocco.cartella => 'da ${t.cartella!.split('/').last}',
  FonteBlocco.opzioni => 'da Opzioni',
};

/// Tempo trascorso che non torna indietro e comprende la sospensione del PC: tra orologio di sistema
/// e cronometro vale quello che e' avanzato di più.
class Orologio {
  Orologio({DateTime Function()? sistema, Duration Function()? cronometro})
    : _sistema = sistema ?? DateTime.now,
      _cronometro = cronometro ?? _daCronometro();

  static Duration Function() _daCronometro() {
    final c = Stopwatch()..start();
    return () => c.elapsed;
  }

  final DateTime Function() _sistema;
  final Duration Function() _cronometro;
  late DateTime _primaSistema = _sistema();
  late Duration _primaCronometro = _cronometro();
  Duration _tempo = Duration.zero;

  Duration adesso() {
    final (s, c) = (_sistema(), _cronometro());
    final (ds, dc) = (s.difference(_primaSistema), c - _primaCronometro);
    _primaSistema = s;
    _primaCronometro = c;
    return _tempo += ds > dc ? ds : dc;
  }
}

/// Orologio dell'app. Sostituibile nelle prove.
Orologio Function() creaOrologio = Orologio.new;

/// Ultima attività dell'app e di ogni scheda.
class Inattivita {
  final Map<String, Duration> _ultima = {};

  void tocca(String chiave, Duration ora) => _ultima[chiave] = ora;

  /// Tutto ciò che si segue riparte da adesso.
  void toccaTutte(Duration ora) => _ultima.updateAll((_, _) => ora);

  void togli(String chiave) => _ultima.remove(chiave);

  /// Una chiave mai vista comincia a contare da adesso.
  bool scaduta(String chiave, Duration limite, Duration ora) => ora - (_ultima[chiave] ??= ora) >= limite;

  /// Vero se è passato il tempo dall'ultima attività di una qualsiasi: un cronometro in comune.
  bool scaduteInsieme(Iterable<String> chiavi, Duration limite, Duration ora) =>
      [for (final c in chiavi) scaduta(c, limite, ora)].every((s) => s);
}

/// Blocco di tutta l'app: copre anche le finestre di dialogo aperte.
class BloccoApp extends ChangeNotifier {
  static const chiave = 'app';

  bool get bloccata => _bloccata;
  bool _bloccata = false;
  bool _conTemporanea = false;
  bool _riapriVault = false;
  String? _archivio;

  /// Mouse o tastiera in un punto qualsiasi dell'app.
  VoidCallback? onAttivita;

  /// Blocca subito: si apre con la password principale. Il vault si chiude.
  void conPrincipale(String? archivio) {
    if (_bloccata) return;
    bloccaConPrincipale(archivio: archivio, chiavi: [chiave]);
    _blocca(archivio, conTemporanea: false);
  }

  /// La password temporanea e' già stata registrata.
  void conTemporanea(String? archivio) => _blocca(archivio, conTemporanea: true);

  void _blocca(String? archivio, {required bool conTemporanea}) {
    _archivio = archivio;
    _conTemporanea = conTemporanea;
    _riapriVault = statoVault(archivio: archivio).aperto;
    _bloccata = true;
    chiudiVault();
    dimenticaSincronia();
    notifyListeners();
  }

  void _sbloccata() {
    _bloccata = false;
    vaultCambiato.value++;
    notifyListeners();
  }
}

/// Avvolge tutta l'app, finestre di dialogo comprese.
class SchermoBlocco extends StatelessWidget {
  const SchermoBlocco({super.key, required this.blocco, required this.child});

  final BloccoApp blocco;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: blocco,
    builder: (context, _) => Copertura(
      bloccata: blocco.bloccata,
      onAttivita: () => blocco.onAttivita?.call(),
      // Il campo di testo ha bisogno di un Overlay, e quello dell'app sta sotto la copertura.
      copertura: Overlay(
        key: const Key('app-bloccata'),
        initialEntries: [
          OverlayEntry(
            builder: (_) => FocusScope(
              autofocus: true,
              child: ModuloSblocco(
                chiave: BloccoApp.chiave,
                titolo: 'OpenSessionForge è bloccato',
                nota: 'Le sessioni restano collegate.',
                conTemporanea: blocco._conTemporanea,
                archivio: blocco._archivio,
                riapriVault: blocco._riapriVault,
                onSbloccato: blocco._sbloccata,
              ),
            ),
          ),
        ],
      ),
      child: child,
    ),
  );
}

/// Contenuto che, bloccato, resta vivo e con la stessa misura ma non si vede, non si legge e non
/// riceve mouse né tastiera.
class Copertura extends StatelessWidget {
  const Copertura({
    super.key,
    required this.bloccata,
    required this.copertura,
    required this.onAttivita,
    required this.child,
  });

  final bool bloccata;
  final Widget copertura;
  final VoidCallback onAttivita;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => onAttivita(),
    onPointerMove: (_) => onAttivita(),
    onPointerHover: (_) => onAttivita(),
    onPointerSignal: (_) => onAttivita(),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Visibility(visible: !bloccata, maintainState: true, maintainAnimation: true, maintainSize: true, child: child),
        if (bloccata) copertura,
      ],
    ),
  );
}

/// Richiesta della password per togliere un blocco.
class ModuloSblocco extends StatefulWidget {
  const ModuloSblocco({
    super.key,
    required this.chiave,
    required this.titolo,
    required this.nota,
    required this.conTemporanea,
    required this.archivio,
    required this.onSbloccato,
    this.riapriVault = false,
  });

  final String chiave;
  final String titolo;
  final String nota;
  final bool conTemporanea;
  final String? archivio;
  final bool riapriVault;
  final VoidCallback onSbloccato;

  @override
  State<ModuloSblocco> createState() => _ModuloSbloccoState();
}

class _ModuloSbloccoState extends State<ModuloSblocco> {
  final _password = TextEditingController();
  final _fuoco = FocusNode(debugLabel: 'sblocco');
  late final bool _conVault = _esisteVault(widget.archivio);
  String? _errore;
  bool _inCorso = false;

  /// Secondi prima di poter riprovare.
  int _attesa = 0;
  Timer? _conto;

  @override
  void initState() {
    super.initState();
    _attendi(attesaSblocco(chiavi: [widget.chiave]));
  }

  @override
  void dispose() {
    _conto?.cancel();
    _password.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  void _attendi(int millisecondi) {
    _conto?.cancel();
    _attesa = (millisecondi / 1000).ceil();
    if (_attesa == 0) return;
    _conto = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _attesa--);
      if (_attesa <= 0) t.cancel();
    });
  }

  /// Hello vale come la password principale, senza le attese dopo gli errori: ha un limite suo.
  Future<void> _usaHello() => _esegui(
    () => sbloccaConHello(archivio: widget.archivio, chiavi: [widget.chiave], riapriVault: widget.riapriVault),
    seNo: null,
  );

  Future<void> _prova() async {
    if (_inCorso || _attesa > 0 || _password.text.isEmpty) return;
    // Gli errori fatti da un'altra scheda dello stesso gruppo contano anche qui.
    final attesa = attesaSblocco(chiavi: [widget.chiave]);
    if (attesa > 0) return setState(() => _attendi(attesa));
    final password = _password.text;
    _password.clear();
    await _esegui(
      () => sblocca(
        archivio: widget.archivio,
        chiavi: [widget.chiave],
        password: password,
        riapriVault: widget.riapriVault,
      ),
      seNo: 'Password errata.',
    );
  }

  Future<void> _esegui(Future<EsitoSblocco> Function() azione, {required String? seNo}) async {
    if (_inCorso) return;
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      final e = await azione();
      if (!mounted) return;
      if (e.aperte.isNotEmpty) {
        widget.onSbloccato();
        // Con la principale il vault si e' riaperto: Hello potra' farlo la prossima volta.
        if (widget.riapriVault) await preparaSeAttivo(widget.archivio);
        return;
      }
      setState(() {
        _errore = seNo;
        if (seNo != null) _attendi(e.attesa);
      });
    } catch (e) {
      if (mounted) setState(() => _errore = testoErrore(e));
    } finally {
      if (mounted) {
        setState(() => _inCorso = false);
        _fuoco.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final quale = switch ((widget.conTemporanea, _conVault)) {
      (true, true) => 'Password temporanea o principale',
      (true, false) => 'Password temporanea',
      _ => 'Password principale',
    };
    final messaggio = [?_errore, if (_attesa > 0) 'Riprova tra $_attesa s.'].join(' ');
    return Material(
      color: Osf.centro,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 32, color: Osf.accento),
                const SizedBox(height: 8),
                Text(widget.titolo, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  widget.nota,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Osf.tenue, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: Key('sblocco:${widget.chiave}'),
                  controller: _password,
                  focusNode: _fuoco,
                  autofocus: true,
                  obscureText: true,
                  decoration: InputDecoration(labelText: quale),
                  onSubmitted: (_) => _prova(),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 18,
                  child: Text(
                    messaggio,
                    key: Key('sblocco-errore:${widget.chiave}'),
                    style: const TextStyle(color: Osf.errore, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 4),
                FilledButton(
                  key: Key('sblocca:${widget.chiave}'),
                  onPressed: _inCorso || _attesa > 0 ? null : _prova,
                  child: Text(_inCorso ? 'Attendi...' : 'Sblocca'),
                ),
                if (_conVault && helloPronto(archivio: widget.archivio)) ...[
                  const SizedBox(height: 4),
                  TextButton(
                    key: Key('sblocca-hello:${widget.chiave}'),
                    onPressed: _inCorso ? null : _usaHello,
                    child: const Text('Windows Hello'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool _esisteVault(String? archivio) {
  try {
    return statoVault(archivio: archivio).esiste;
  } catch (_) {
    return false;
  }
}

/// Chiede la password temporanea e registra i blocchi, tutti con la stessa. `chiavi` si legge alla
/// conferma: nel frattempo una scheda puo' essersi chiusa o bloccata da sola. Con il vault la password
/// si puo' lasciare vuota: vale solo la principale. `null` se si annulla.
Future<({List<String> chiavi, bool conTemporanea})?> chiediBlocco(
  BuildContext context, {
  required List<String> Function() chiavi,
  required String cosa,
  required String? archivio,
}) async {
  final conVault = _esisteVault(archivio);
  var conTemporanea = true;
  var bloccate = const <String>[];
  final esito = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'blocca',
      titolo: 'Blocca $cosa',
      altezza: 330,
      campi: const [('blocco:password', 'Password temporanea'), ('blocco:ripeti', 'Ripeti la password')],
      note: [
        'La connessione e i comandi in corso continuano. La password vale solo per questo blocco e non viene salvata.',
        conVault
            ? 'Si sblocca anche con la password principale. Lascia vuoto per usare solo quella.'
            : 'Se la dimentichi puoi solo chiudere: senza vault non c\'è una password principale.',
      ],
      conferma: 'Blocca',
      controlla: (v) {
        if (chiavi().isEmpty) return 'Non c\'è più nulla da bloccare.';
        if (conVault && v[0].isEmpty && v[1].isEmpty) return null;
        final minimo = minimoTemporanea();
        if (v[0].runes.length < minimo) return 'Servono almeno $minimo caratteri.';
        return v[0] == v[1] ? null : 'Le due password non coincidono.';
      },
      esegui: (v) async {
        conTemporanea = v[0].isNotEmpty;
        bloccate = chiavi();
        conTemporanea
            ? await bloccaConTemporanea(chiavi: bloccate, password: v[0])
            : bloccaConPrincipale(archivio: archivio, chiavi: bloccate);
      },
    ),
  );
  return esito == UsoVault.usa ? (chiavi: bloccate, conTemporanea: conTemporanea) : null;
}

/// Chiede una password per sbloccare insieme le schede di un gruppo. Restituisce quelle aperte: con una
/// temporanea solo quelle che hanno proprio quella, con la principale tutte.
Future<List<String>> chiediSbloccoInsieme(
  BuildContext context, {
  required List<String> chiavi,
  required String cosa,
  required String? archivio,
}) async {
  var aperte = const <String>[];
  await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'sblocca-insieme',
      titolo: 'Sblocca $cosa',
      altezza: 270,
      campi: [('sblocco:insieme', _esisteVault(archivio) ? 'Password temporanea o principale' : 'Password temporanea')],
      note: const ['Una scheda bloccata con una password sua resta bloccata, a meno di usare quella principale.'],
      conferma: 'Sblocca',
      controlla: (v) {
        if (v[0].isEmpty) return 'Scrivi la password.';
        final attesa = attesaSblocco(chiavi: chiavi);
        return attesa > 0 ? 'Riprova tra ${(attesa / 1000).ceil()} s.' : null;
      },
      esegui: (v) async {
        final e = await sblocca(archivio: archivio, chiavi: chiavi, password: v[0], riapriVault: false);
        aperte = e.aperte;
        if (aperte.isEmpty) {
          throw ['Password errata.', if (e.attesa > 0) 'Riprova tra ${(e.attesa / 1000).ceil()} s.'].join(' ');
        }
      },
      conHello: _esisteVault(archivio) && helloPronto(archivio: archivio)
          ? () async {
              final e = await sbloccaConHello(archivio: archivio, chiavi: chiavi, riapriVault: false);
              aperte = e.aperte;
              return aperte.isNotEmpty;
            }
          : null,
    ),
  );
  return aperte;
}

/// Sceglie il tempo di inattività di una cartella o sessione: `valore` null = eredita, '' = mai.
Future<({String? valore})?> chiediMinuti(BuildContext context, VoceAlbero voce) {
  final p = voce.proprieta.firstWhere((p) => p.nome == proprietaBlocco);
  var scelta = p.locale ? (p.valore ?? '') : '5';
  return showDialog<({String? valore})>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'blocco-inattivita',
      larghezza: 460,
      altezza: 300,
      larghezzaMin: 360,
      altezzaMin: 220,
      titolo: Text('$proprietaBlocco su ${voce.percorso}'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            DropdownButtonFormField<String>(
              key: const Key('blocco:minuti'),
              initialValue: scelta,
              decoration: const InputDecoration(labelText: 'Blocca la sessione dopo'),
              items: [
                for (final m in minutiBlocco) DropdownMenuItem(value: '$m', child: Text(testoMinuti(m))),
                const DropdownMenuItem(value: '', child: Text('Mai')),
              ],
              onChanged: (v) => scelta = v ?? scelta,
            ),
            const SizedBox(height: 10),
            const Text(
              'Conta il tempo senza mouse né tastiera su quella sessione. Si sblocca con la password '
              'principale: senza vault non si attiva.',
              style: TextStyle(color: Osf.tenue, fontSize: 12),
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
        TextButton(onPressed: () => Navigator.pop(ctx, (valore: null)), child: const Text('Eredita')),
        FilledButton(
          key: const Key('vai-anteprima'),
          onPressed: () => Navigator.pop(ctx, (valore: scelta)),
          child: const Text('Anteprima'),
        ),
      ],
    ),
  );
}
