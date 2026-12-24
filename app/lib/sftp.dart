// Sessione SFTP (R08): a sinistra i file del PC, a destra quelli del server, e la copia nei due sensi.
// Connessione e accesso sono quelli di SSH; la copia vera la fa Rust (osf_ssh::sftp).

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart' show NotaDashlane;
import 'package:osf_app/src/rust/api/sftp.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/terminale.dart';
import 'package:osf_app/vault.dart';
import 'package:osf_app/vista.dart';

/// «1,2 MB». Le unita' sono quelle di Esplora file: 1 KB = 1024 byte.
String dimensioneLeggibile(int byte) {
  if (byte < 1024) return '$byte B';
  var v = byte / 1024;
  var u = 0;
  const unita = ['KB', 'MB', 'GB', 'TB'];
  while (v >= 1023.95 && u < unita.length - 1) {
    v /= 1024;
    u++;
  }
  return '${v.toStringAsFixed(v < 100 ? 1 : 0).replaceAll('.', ',')} ${unita[u]}';
}

String dataLeggibile(int? secondi) {
  if (secondi == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(secondi * 1000);
  String due(int n) => '$n'.padLeft(2, '0');
  return '${due(d.day)}/${due(d.month)}/${d.year} ${due(d.hour)}:${due(d.minute)}';
}

/// «circa 2 min», vuoto finche' la stima non ha senso.
String tempoMancante(int fatti, int totali, Duration trascorso) {
  if (fatti <= 0 || totali <= fatti || trascorso < const Duration(seconds: 2)) return '';
  final s = trascorso.inMilliseconds / 1000 * (totali - fatti) / fatti;
  if (s < 60) return 'circa ${max(1, s.round())} s';
  if (s < 3600) return 'circa ${(s / 60).round()} min';
  return 'circa ${(s / 3600).toStringAsFixed(1).replaceAll('.', ',')} ore';
}

/// Com'e' andata una copia, in una riga.
String esitoCopia(EventoCopia e) {
  final fatti = e.copiati == 1 ? 'Copiato 1 file' : 'Copiati ${e.copiati} file';
  return [
    if (e.interrotta) 'Connessione caduta',
    if (e.annullata) 'Copia annullata',
    e.copiati == 0 && (e.errori.isNotEmpty || e.saltati > 0) ? 'Nessun file copiato' : fatti,
    if (e.saltati > 0) e.saltati == 1 ? '1 file già presente saltato' : '${e.saltati} file già presenti saltati',
    if (e.errori.isNotEmpty) e.errori.length == 1 ? '1 file non copiato' : '${e.errori.length} file non copiati',
  ].join(' · ');
}

/// Com'e' andata un'eliminazione, in una riga.
String esitoEliminazione(EventoCopia e) => [
  if (e.interrotta) 'Connessione caduta',
  if (e.annullata) 'Eliminazione fermata',
  switch (e.copiati) {
    0 => 'Nessun elemento eliminato',
    1 => 'Eliminato 1 elemento',
    final n => 'Eliminati $n elementi',
  },
  if (e.errori.isNotEmpty) e.errori.length == 1 ? '1 non eliminato' : '${e.errori.length} non eliminati',
].join(' · ');

/// Cio' che si puo' fare sui file con il tasto destro o la tastiera.
enum AzioneFile {
  rinomina('Rinomina...', 'F2'),
  copia('Copia', 'Ctrl+C'),
  incolla('Incolla', 'Ctrl+V'),
  elimina('Elimina...', 'Canc');

  const AzioneFile(this.testo, this.tasti);
  final String testo;
  final String tasti;
}

class PaginaSftp extends StatefulWidget {
  const PaginaSftp({
    super.key,
    required this.dati,
    this.archivio,
    this.rileggi,
    this.altre = false,
    this.copiaDi,
    this.connessa,
    this.chiusa,
    this.inCopia,
    this.comandi,
  });

  final DatiConnessione dati;
  final String? archivio;

  /// Rilegge i dati dall'albero a ogni connessione, come in [PaginaTerminale].
  final DatiConnessione Function()? rileggi;
  final bool altre;

  /// Scheda SSH di partenza: la prima volta si usa la sua connessione, senza un nuovo accesso.
  final ComandiTerminale? copiaDi;
  final ValueNotifier<bool>? connessa;

  /// Vero mentre la scheda o l'app sono bloccate (R15): non parte nulla di nuovo.
  final ValueListenable<bool>? chiusa;

  /// Vero mentre si copia: lo legge chi chiude la scheda.
  final ValueNotifier<bool>? inCopia;

  /// Per «Riconnetti» dal menu della scheda; qui non si registra nulla.
  final ComandiRegistrazione? comandi;

  @override
  State<PaginaSftp> createState() => _PaginaSftpState();
}

class _PaginaSftpState extends State<PaginaSftp> {
  Sftp? _sftp;
  String _stato = 'Non connesso';

  /// Un tentativo in corso, con le sue finestre aperte.
  bool _avvio = false;

  late final StatoPannello _pc = StatoPannello((dove) => elencaLocale(percorso: dove == null ? '' : utf8.decode(dove)));
  late final StatoPannello _server = StatoPannello((dove) {
    final s = _sftp;
    if (s == null) throw StateError('Non connesso');
    return s.elenca(percorso: dove ?? const []);
  });

  /// Copia o eliminazione in corso o appena finita; `null` se non c'e' nulla da mostrare.
  EventoCopia? _copia;
  bool _elimina = false;

  /// Cio' che si incolla, con il pannello da cui viene.
  ({StatoPannello da, List<VoceFile> voci})? _appunti;
  Freno? _freno;

  /// Aperta la domanda sui file gia' presenti: non si sta preparando nulla.
  bool _scelta = false;
  final _durata = Stopwatch();

  bool get _chiusa => widget.chiusa?.value ?? false;

  @override
  void initState() {
    super.initState();
    widget.chiusa?.addListener(_applicaBlocco);
    widget.comandi?.riconnetti = _avvia;
    _pc.vai(utf8.encode(cartellaPersonale()));
    WidgetsBinding.instance.addPostFrameCallback((_) => _avvia(altre: widget.altre, copiaDi: widget.copiaDi));
  }

  @override
  void dispose() {
    widget.chiusa?.removeListener(_applicaBlocco);
    // Ferma la copia in corso, che toglie il suo file provvisorio.
    _sftp?.chiudi();
    _pc.dispose();
    _server.dispose();
    super.dispose();
  }

  void _applicaBlocco() {
    _sftp?.blocca(si: _chiusa);
    if (!_chiusa) TestataRiquadro.dopoSblocco(context, _server.fuoco.requestFocus);
  }

  void _avvisa(String testo) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  Future<void> _avvia({bool altre = false, ComandiTerminale? copiaDi}) async {
    if (_avvio) return;
    final avvio = widget.comandi?.inAvvio;
    setState(() => _avvio = true);
    avvio?.value = true;
    try {
      await _collega(altre: altre, copiaDi: copiaDi);
    } on SessioneDisattivata catch (e) {
      if (mounted) setState(() => _stato = '$e');
    } finally {
      _avvio = false;
      avvio?.value = false;
      if (mounted) setState(() {});
    }
  }

  /// Impronta, credenziali e connessione; prima, se c'e', la connessione della scheda SSH di partenza.
  Future<void> _collega({bool altre = false, ComandiTerminale? copiaDi}) async {
    final d = widget.rileggi?.call() ?? widget.dati;
    if (copiaDi?.condivisibile?.call(d) case final da?) {
      final errore = await _connetti(d, da.terminale.apriSftp);
      if (!mounted || errore == null) return;
      // Un altro accesso non cambierebbe nulla.
      if (testoErrore(errore).contains('non offre SFTP')) return;
      _avvisa('La connessione già aperta non accetta anche SFTP: ne apro una nuova.');
    }
    setState(() => _stato = 'Verifica host...');
    final impronta = await improntaConfermata(
      context,
      tipo: 'ssh',
      host: d.host,
      porta: d.porta,
      archivio: widget.archivio,
      sonda: () => sondaImprontaSsh(host: d.host, porta: d.porta),
      errore: (e) {
        if (mounted) setState(() => _stato = 'Errore: $e');
      },
    );
    if (!mounted) return;
    if (impronta == null) {
      if (_stato == 'Verifica host...') setState(() => _stato = 'Annullato');
      return;
    }
    final proseguita = await accedi(
      context,
      d,
      archivio: widget.archivio,
      altre: altre,
      prova: (c) {
        final chiave = c.metodo == 'chiave';
        final RiferimentoVault? vault = c.dalVault
            ? riferimento(d, widget.archivio, passphrase: c.conPassphrase)
            : null;
        return _connetti(
          d,
          () => Sftp.connetti(
            p: ParametriSsh(
              host: d.host,
              porta: d.porta,
              improntaHost: impronta,
              utente: c.utente,
              password: c.metodo == 'password' ? c.password : '',
              chiave: chiave ? c.chiave : '',
              passphrase: c.conPassphrase ? c.passphrase : '',
              agente: c.metodo == 'agente' ? c.chiave : null,
              nota: c.metodo == 'dashlane' ? NotaDashlane(archivio: widget.archivio, nota: c.chiave) : null,
              interattiva: true,
              vault: vault,
            ),
            rispondi: (istruzioni, domande) => rispondiDomande(context, istruzioni, domande),
          ),
        );
      },
    );
    if (!proseguita && mounted) setState(() => _stato = 'Annullato');
  }

  /// `null` se riesce, altrimenti l'errore, gia' mostrato nel titolo.
  Future<Object?> _connetti(DatiConnessione d, Future<Sftp> Function() apri) async {
    setState(() => _stato = 'Connessione...');
    try {
      final s = await apri();
      // Scheda chiusa mentre si collegava.
      if (!mounted) {
        await s.chiudi();
        return null;
      }
      if (_chiusa) s.blocca(si: true);
      setState(() {
        _sftp = s;
        _stato = 'Connesso a ${d.host}';
      });
      widget.connessa?.value = true;
      unawaited(s.finita().then((_) => _caduta(s)));
      // Dopo una riconnessione si torna dov'eravamo.
      unawaited(_server.vai(_server.cartella?.remoto ?? Uint8List(0)));
      if (TestataRiquadro.puoPrendereTastiera(context)) _server.fuoco.requestFocus();
      return null;
    } catch (e) {
      if (mounted) setState(() => _stato = 'Errore: ${testoErrore(e, host: d.host)}');
      return e;
    }
  }

  void _caduta(Sftp s) {
    if (!mounted || _sftp != s) return;
    setState(() {
      _sftp = null;
      _stato = 'Disconnesso';
    });
    widget.connessa?.value = false;
  }

  /// Niente operazioni nuove: scollegata, o ce n'e' gia' una.
  bool get _ferma => _sftp == null || _freno != null || widget.inCopia?.value == true;

  /// Prepara un'operazione, la segue nella striscia in basso e alla fine rilegge `cambia`.
  /// `prepara` restituisce `null` se l'utente rinuncia.
  Future<void> _lavora(
    StatoPannello cambia,
    Future<Stream<EventoCopia>?> Function(Sftp s, Freno freno) prepara, {
    bool elimina = false,
  }) async {
    final (s, dove) = (_sftp, cambia.cartella?.mostrato);
    if (s == null || _ferma) return;
    final freno = s.freno();
    setState(() {
      _freno = freno;
      _copia = null;
      _elimina = elimina;
    });
    widget.inCopia?.value = true;
    try {
      final eventi = await prepara(s, freno);
      if (!mounted || eventi == null) return;
      setState(() => _scelta = false);
      _durata
        ..reset()
        ..start();
      await for (final e in eventi) {
        if (!mounted) return;
        setState(() => _copia = e);
      }
      // Cio' che e' cambiato si vede subito, se si guarda ancora quella cartella.
      if (mounted && cambia.cartella?.mostrato == dove) await cambia.aggiorna();
    } catch (e) {
      final motivo = testoErrore(e);
      if (motivo != 'annullata') _avvisa('${elimina ? 'Eliminazione' : 'Copia'} non riuscita: $motivo');
    } finally {
      _durata.stop();
      if (mounted) {
        setState(() {
          _freno = null;
          _scelta = false;
        });
        widget.inCopia?.value = false;
      }
    }
  }

  /// Copia `voci`, che vengono dal pannello `da`, nella cartella aperta in `verso`.
  Future<void> _copiaVoci(StatoPannello da, List<VoceFile> voci, StatoPannello verso) async {
    final dove = verso.cartella;
    if (dove == null || voci.isEmpty) return;
    await _lavora(verso, (s, freno) async {
      final remoti = [for (final v in voci) v.remoto];
      final copia = da == _pc
          ? await s.preparaCarico(sorgenti: [for (final v in voci) v.locale], destinazione: dove.remoto, freno: freno)
          : verso == _pc
          ? await s.preparaScarico(sorgenti: remoti, destinazione: dove.mostrato, freno: freno)
          : await s.preparaDuplicato(sorgenti: remoti, destinazione: dove.remoto, freno: freno);
      if (!mounted) return null;
      final conflitti = copia.conflitti();
      if (conflitti.isEmpty) return copia.esegui(scelte: const []);
      setState(() => _scelta = true);
      final scelte = await chiediConflitti(
        context,
        conflitti,
        qui: verso == _server ? 'sul server' : 'sul PC',
        nuovo: da == _pc
            ? 'dal PC'
            : verso == _pc
            ? 'dal server'
            : 'copiato',
      );
      return scelte == null ? null : copia.esegui(scelte: scelte);
    });
  }

  Future<void> _eliminaVoci(List<VoceFile> voci) => _lavora(_server, elimina: true, (s, freno) async {
    final e = await s.preparaElimina(sorgenti: [for (final v in voci) v.remoto], freno: freno);
    if (!mounted) return null;
    setState(() => _scelta = true);
    final si = await confermaEliminaFile(
      context,
      nomi: [for (final v in voci) v.nome],
      file: e.file(),
      cartelle: e.cartelle(),
      illeggibili: e.illeggibili(),
    );
    return si ? e.esegui() : null;
  });

  Future<void> _rinominaVoce(VoceFile v) async {
    final nuovo = await showDialog<String>(
      context: context,
      builder: (_) => _FinestraRinomina(
        voce: v,
        esegui: (nome) async {
          final s = _sftp;
          if (s == null) throw StateError('Non connesso');
          await s.rinomina(percorso: v.remoto, nome: nome);
        },
      ),
    );
    if (nuovo == null || !mounted) return;
    await _server.aggiorna();
    if (mounted) _server.seleziona(_server.voci.indexWhere((x) => x.nome == nuovo));
  }

  /// Le azioni di un pannello; `null` = non adesso. Quelle che mancano non ci sono proprio.
  Map<AzioneFile, VoidCallback?> _azioni(StatoPannello p) {
    final copiabili = p.scelte;
    final scelte = p.tutteLeScelte;
    final a = _appunti;
    // Dal PC al PC c'e' Esplora file; nell'elenco dei dischi non si scrive.
    final incollabile = a != null && !_ferma && (p == _server || a.da == _server && p.cartella?.mostrato != '');
    return {
      if (p == _server) AzioneFile.rinomina: _ferma || scelte.length != 1 ? null : () => _rinominaVoce(scelte.single),
      AzioneFile.copia: copiabili.isEmpty
          ? null
          : () {
              _appunti = (da: p, voci: copiabili);
              final n = copiabili.length;
              _avvisa(
                n == 1
                    ? 'Copiato: ora «Incolla» nella cartella voluta'
                    : '$n elementi: ora «Incolla» nella cartella voluta',
              );
            },
      AzioneFile.incolla: incollabile ? () => _copiaVoci(a.da, a.voci, p) : null,
      if (p == _server) AzioneFile.elimina: _ferma || scelte.isEmpty ? null : () => _eliminaVoci(scelte),
    };
  }

  Widget _striscia() {
    final e = _copia;
    if (_scelta || (_freno == null && e == null)) return const SizedBox();
    final finita = _freno == null && e != null;
    final totali = e?.byteTotali ?? 0;
    final velocita = _durata.elapsedMilliseconds < 500 || e == null
        ? ''
        : ' · ${dimensioneLeggibile(e.byte * 1000 ~/ _durata.elapsedMilliseconds)}/s';
    final manca = e == null ? '' : tempoMancante(e.byte, totali, _durata.elapsed);
    return Container(
      key: const Key('sftp:copia'),
      decoration: const BoxDecoration(
        color: Osf.rialzato,
        border: Border(top: BorderSide(color: Osf.bordo)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (finita)
                  Text(
                    _elimina ? esitoEliminazione(e) : esitoCopia(e),
                    key: const Key('sftp:esito'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: e.errori.isNotEmpty || e.interrotta ? Osf.sovrascritto : Osf.testo,
                    ),
                  )
                else ...[
                  Text(
                    e == null
                        ? 'Preparo l\'elenco dei file...'
                        : '${min(e.file + 1, e.fileTotali)} di ${e.fileTotali} · ${e.corrente}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: LinearProgressIndicator(
                      value: _elimina && e != null && e.fileTotali > 0
                          ? e.file / e.fileTotali
                          : totali == 0
                          ? null
                          : (e!.byte / totali).clamp(0, 1),
                    ),
                  ),
                  if (e != null && !_elimina)
                    Text(
                      '${dimensioneLeggibile(e.byte)} di ${dimensioneLeggibile(totali)}$velocita'
                      '${manca.isEmpty ? '' : ' · $manca'}',
                      style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
                    ),
                ],
              ],
            ),
          ),
          if (finita && e.errori.isNotEmpty)
            TextButton(
              key: const Key('sftp:dettagli'),
              onPressed: () => mostraErroriCopia(context, e.errori, elimina: _elimina),
              child: const Text('Dettagli'),
            ),
          if (finita)
            IconButton(
              tooltip: 'Chiudi',
              iconSize: 16,
              icon: const Icon(Icons.close),
              onPressed: () => setState(() => _copia = null),
            )
          else
            TextButton(key: const Key('sftp:annulla'), onPressed: _freno?.annulla, child: const Text('Annulla')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget pannello(StatoPannello p, {required bool server}) => PannelloFile(
      key: Key(server ? 'sftp:server' : 'sftp:pc'),
      stato: p,
      nome: server ? 'Server' : 'PC',
      icona: server ? Icons.dns_outlined : Icons.computer,
      attivo: !server || _sftp != null,
      copia: server ? 'Copia sul PC' : 'Copia sul server',
      onCopia: _ferma ? null : () => _copiaVoci(p, p.scelte, server ? _pc : _server),
      azioni: () => _azioni(p),
    );
    return Scaffold(
      backgroundColor: TestataRiquadro.sfondo(context),
      appBar: testataPagina(
        context,
        titolo: Text(
          '${TestataRiquadro.of(context)?.nome ?? widget.dati.nome} · SFTP · $_stato',
          key: const Key('stato-sftp'),
        ),
      ),
      body: Column(
        children: [
          if (_sftp == null)
            Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    key: const Key('sftp:altre-credenziali'),
                    onPressed: _avvio ? null : () => _avvia(altre: true),
                    child: const Text('Altre credenziali'),
                  ),
                  TextButton(
                    key: const Key('sftp:connetti'),
                    onPressed: _avvio ? null : _avvia,
                    child: const Text('Connetti'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, spazio) {
                // In un riquadro stretto i due pannelli vanno uno sopra l'altro.
                final affiancati = spazio.maxWidth >= 560;
                return Flex(
                  direction: affiancati ? Axis.horizontal : Axis.vertical,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: pannello(_pc, server: false)),
                    affiancati
                        ? const VerticalDivider(width: 1, color: Osf.bordoForte)
                        : const Divider(height: 1, color: Osf.bordoForte),
                    // Il pannello del PC funziona anche senza connessione: resta com'è.
                    Expanded(
                      child: Spento(attivo: TestataRiquadro.spentaIn(context), child: pannello(_server, server: true)),
                    ),
                  ],
                );
              },
            ),
          ),
          _striscia(),
        ],
      ),
    );
  }
}

/// Cartella aperta in un pannello e righe selezionate.
class StatoPannello extends ChangeNotifier {
  StatoPannello(this._leggi);

  /// `null` = dove si parte: i dischi del PC, la cartella iniziale sul server.
  final FutureOr<Cartella> Function(Uint8List? dove) _leggi;
  final FocusNode fuoco = FocusNode(debugLabel: 'pannello file');

  Cartella? cartella;
  String? errore;
  bool inLettura = false;
  Set<int> selezione = {};

  /// Riga su cui sta la tastiera, e quella da cui parte una selezione con Maiusc.
  int cursore = 0;
  int _ancora = 0;
  int _richiesta = 0;
  bool _finito = false;

  List<VoceFile> get voci => cartella?.voci ?? const [];
  List<VoceFile> get tutteLeScelte => [
    for (final (i, v) in voci.indexed)
      if (selezione.contains(i)) v,
  ];

  /// Quelle scelte che si possono copiare.
  List<VoceFile> get scelte => [
    for (final (i, v) in voci.indexed)
      if (selezione.contains(i) && v.copiabile) v,
  ];

  @override
  void dispose() {
    _finito = true;
    fuoco.dispose();
    super.dispose();
  }

  /// Apre una cartella. Se non si puo', resta quella di prima con il motivo.
  Future<void> vai(Uint8List? dove, {bool tieni = false}) async {
    final n = ++_richiesta;
    inLettura = true;
    errore = null;
    notifyListeners();
    try {
      final c = await _leggi(dove);
      if (_finito || n != _richiesta) return;
      final nomi = tieni ? {for (final i in selezione) voci[i].nome} : const <String>{};
      final daDove = cartella?.mostrato;
      cartella = c;
      selezione = {
        for (final (i, v) in c.voci.indexed)
          if (nomi.contains(v.nome)) i,
      };
      if (!tieni) {
        // Risalendo, il cursore resta sulla cartella da cui si viene.
        final i = c.voci.indexWhere((v) => v.cartella && daDove != null && _mostrato(c, v) == daDove);
        cursore = _ancora = max(0, i);
        if (i >= 0) selezione = {i};
      }
      cursore = min(cursore, max(0, voci.length - 1));
      _ancora = min(_ancora, max(0, voci.length - 1));
    } catch (e) {
      if (_finito || n != _richiesta) return;
      errore = testoErrore(e);
    }
    inLettura = false;
    notifyListeners();
  }

  static String _mostrato(Cartella c, VoceFile v) {
    if (v.locale.isNotEmpty) return v.locale;
    return c.mostrato.endsWith('/') ? '${c.mostrato}${v.nome}' : '${c.mostrato}/${v.nome}';
  }

  Uint8List? get _qui {
    final c = cartella;
    if (c == null || (c.remoto.isEmpty && c.mostrato.isEmpty)) return null;
    return c.remoto.isEmpty ? utf8.encode(c.mostrato) : c.remoto;
  }

  Future<void> aggiorna() => vai(_qui, tieni: true);

  void sopra() {
    if (cartella?.sopra case final s?) vai(s.isEmpty ? null : s);
  }

  void apri(int i) {
    final v = voci[i];
    if (v.cartella) vai(v.locale.isEmpty ? v.remoto : utf8.encode(v.locale));
  }

  void seleziona(int i, {bool aggiungi = false, bool fino = false}) {
    if (i < 0 || i >= voci.length) return;
    if (fino) {
      final (a, b) = (min(_ancora, i), max(_ancora, i));
      selezione = {if (aggiungi) ...selezione, for (var x = a; x <= b; x++) x};
    } else {
      // Con Ctrl la riga entra o esce dalla selezione.
      final c = selezione.contains(i);
      selezione = aggiungi ? {...selezione.where((x) => x != i), if (!c) i} : {i};
      _ancora = i;
    }
    cursore = i;
    notifyListeners();
  }

  void deseleziona() {
    selezione = {};
    notifyListeners();
  }

  void tutte() {
    selezione = {for (var i = 0; i < voci.length; i++) i};
    notifyListeners();
  }
}

/// Un pannello: percorso, elenco dei file e pulsante per copiare nell'altro.
class PannelloFile extends StatefulWidget {
  const PannelloFile({
    super.key,
    required this.stato,
    required this.nome,
    required this.icona,
    required this.attivo,
    required this.copia,
    required this.onCopia,
    required this.azioni,
  });

  final StatoPannello stato;
  final String nome;
  final IconData icona;
  final bool attivo;
  final String copia;
  final VoidCallback? onCopia;

  /// Le azioni sulla selezione del momento, da mostrare nel menu; `null` = non adesso.
  final Map<AzioneFile, VoidCallback?> Function() azioni;

  @override
  State<PannelloFile> createState() => _PannelloFileState();
}

class _PannelloFileState extends State<PannelloFile> {
  static const _riga = 24.0;

  final _percorso = TextEditingController();
  final _scorri = ScrollController();
  Cartella? _mostrata;
  (int, DateTime)? _ultimoClic;

  StatoPannello get _s => widget.stato;

  @override
  void initState() {
    super.initState();
    _s.addListener(_cambiato);
  }

  @override
  void dispose() {
    _s.removeListener(_cambiato);
    _percorso.dispose();
    _scorri.dispose();
    super.dispose();
  }

  void _cambiato() {
    if (_s.cartella != _mostrata) {
      final altra = _s.cartella?.mostrato != _mostrata?.mostrato;
      _mostrata = _s.cartella;
      _percorso.text = _mostrata?.mostrato ?? '';
      if (altra) WidgetsBinding.instance.addPostFrameCallback((_) => _inVista(daCapo: true));
    }
    setState(() {});
  }

  /// Porta in vista la riga del cursore.
  void _inVista({bool daCapo = false}) {
    if (!mounted || !_scorri.hasClients) return;
    final p = _scorri.position;
    final y = _s.cursore * _riga;
    final ora = daCapo ? 0.0 : p.pixels;
    final a = y < ora ? y : (y + _riga > ora + p.viewportDimension ? y + _riga - p.viewportDimension : ora);
    _scorri.jumpTo(a.clamp(0, p.maxScrollExtent));
  }

  void _clic(int i) {
    final k = HardwareKeyboard.instance;
    _s.fuoco.requestFocus();
    final (ora, prima) = (DateTime.now(), _ultimoClic);
    _ultimoClic = (i, ora);
    final semplice = !k.isControlPressed && !k.isShiftPressed;
    if (semplice && prima != null && prima.$1 == i && ora.difference(prima.$2) < kDoubleTapTimeout) {
      _ultimoClic = null;
      return _s.apri(i);
    }
    _s.seleziona(i, aggiungi: k.isControlPressed, fino: k.isShiftPressed);
  }

  /// Tasto destro su una riga, che si seleziona se non lo e' gia', o sullo spazio vuoto.
  Future<void> _menu(Offset dove, [int? i]) async {
    _s.fuoco.requestFocus();
    if (i == null) {
      _s.deseleziona();
    } else if (!_s.selezione.contains(i)) {
      _s.seleziona(i);
    }
    final azioni = widget.azioni();
    final scelta = await showMenu<AzioneFile>(
      context: context,
      position: RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size),
      items: [
        for (final MapEntry(key: a, value: fai) in azioni.entries) ...[
          if (a == AzioneFile.elimina) const PopupMenuDivider(),
          PopupMenuItem(
            key: Key('sftp-menu:${a.name}'),
            height: altezzaVoceMenu(),
            value: a,
            enabled: fai != null,
            child: Row(
              children: [
                Expanded(child: Text(a.testo)),
                const SizedBox(width: 24),
                Text(a.tasti, style: const TextStyle(color: Osf.tenue)),
              ],
            ),
          ),
        ],
      ],
    );
    // Con il menu aperto la connessione puo' essere caduta.
    if (scelta != null && mounted) widget.azioni()[scelta]?.call();
  }

  KeyEventResult _tasto(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    if (k.isAltPressed) return KeyEventResult.ignored;
    void a(int i) {
      if (_s.voci.isEmpty) return;
      _s.seleziona(i.clamp(0, _s.voci.length - 1), fino: k.isShiftPressed);
      _inVista();
    }

    final azione = switch (e.logicalKey) {
      LogicalKeyboardKey.f2 => AzioneFile.rinomina,
      LogicalKeyboardKey.delete when !k.isControlPressed && !k.isShiftPressed => AzioneFile.elimina,
      LogicalKeyboardKey.keyC when k.isControlPressed && !k.isShiftPressed => AzioneFile.copia,
      LogicalKeyboardKey.keyV when k.isControlPressed && !k.isShiftPressed => AzioneFile.incolla,
      _ => null,
    };
    if (azione != null) {
      // Tenendo premuto non si ripete.
      if (e is KeyDownEvent) widget.azioni()[azione]?.call();
      return KeyEventResult.handled;
    }
    final pagina = _scorri.hasClients ? max(1, _scorri.position.viewportDimension ~/ _riga - 1) : 10;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown when !k.isControlPressed:
        a(_s.selezione.isEmpty ? _s.cursore : _s.cursore + 1);
      case LogicalKeyboardKey.arrowUp when !k.isControlPressed:
        a(_s.cursore - 1);
      case LogicalKeyboardKey.pageDown when !k.isControlPressed:
        a(_s.cursore + pagina);
      case LogicalKeyboardKey.pageUp when !k.isControlPressed:
        a(_s.cursore - pagina);
      case LogicalKeyboardKey.home when !k.isControlPressed:
        a(0);
      case LogicalKeyboardKey.end when !k.isControlPressed:
        a(_s.voci.length - 1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (_s.cursore < _s.voci.length) _s.apri(_s.cursore);
      case LogicalKeyboardKey.backspace:
        _s.sopra();
      case LogicalKeyboardKey.f5:
        _s.aggiorna();
      case LogicalKeyboardKey.keyA when k.isControlPressed && !k.isShiftPressed:
        _s.tutte();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _voce(int i, bool conData) {
    final v = _s.voci[i];
    final scelta = _s.selezione.contains(i);
    return GestureDetector(
      key: Key('${widget.nome}:${v.nome}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _clic(i),
      onSecondaryTapUp: (d) => _menu(d.globalPosition, i),
      child: Container(
        color: scelta ? Osf.selezione : null,
        foregroundDecoration: i == _s.cursore && _s.fuoco.hasFocus
            ? BoxDecoration(border: Border.all(color: Osf.focus.withValues(alpha: 0.6)))
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Icon(
              v.cartella
                  ? (v.collegamento ? Icons.drive_folder_upload : Icons.folder)
                  : (v.collegamento ? Icons.link : Icons.insert_drive_file_outlined),
              size: 15,
              color: v.cartella ? Osf.cartella : Osf.tenue,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                v.nome,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: v.copiabile || v.cartella ? Osf.testo : Osf.tenue),
              ),
            ),
            SizedBox(
              width: 76,
              child: Text(
                v.cartella ? '' : dimensioneLeggibile(v.dimensione),
                textAlign: TextAlign.right,
                maxLines: 1,
                style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
              ),
            ),
            if (conData)
              SizedBox(
                width: 126,
                child: Text(
                  dataLeggibile(v.modificato),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final voci = _s.voci;
    final scelte = _s.scelte;
    final byte = scelte.where((v) => !v.cartella).fold(0, (n, v) => n + v.dimensione);
    Widget pulsante(String id, IconData icona, String aiuto, VoidCallback? premi) => IconButton(
      key: Key('${widget.nome}:$id'),
      tooltip: aiuto,
      iconSize: 16,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      padding: EdgeInsets.zero,
      icon: Icon(icona),
      onPressed: premi,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          child: Row(
            children: [
              Icon(widget.icona, size: 15, color: Osf.attenuato),
              const SizedBox(width: 6),
              Text(widget.nome, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              pulsante(
                'sopra',
                Icons.arrow_upward,
                'Cartella superiore (Backspace)',
                widget.attivo && _s.cartella?.sopra != null ? _s.sopra : null,
              ),
              Expanded(
                child: TextField(
                  key: Key('${widget.nome}:percorso'),
                  controller: _percorso,
                  enabled: widget.attivo,
                  style: const TextStyle(fontFamily: Osf.mono, fontSize: 12),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: widget.nome == 'PC' && Platform.isWindows ? 'Dischi' : null,
                  ),
                  onSubmitted: (t) {
                    _s.vai(t.trim().isEmpty ? null : utf8.encode(t.trim()));
                    _s.fuoco.requestFocus();
                  },
                ),
              ),
              pulsante('aggiorna', Icons.refresh, 'Aggiorna (F5)', widget.attivo ? _s.aggiorna : null),
            ],
          ),
        ),
        SizedBox(height: 2, child: _s.inLettura ? const LinearProgressIndicator() : null),
        if (_s.errore case final e?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Text(
              e,
              key: Key('${widget.nome}:errore'),
              style: const TextStyle(fontSize: 12, color: Osf.errore),
            ),
          ),
        Expanded(
          child: Opacity(
            opacity: widget.attivo ? 1 : 0.5,
            child: IgnorePointer(
              ignoring: !widget.attivo,
              child: Focus(
                focusNode: _s.fuoco,
                onKeyEvent: widget.attivo ? _tasto : null,
                onFocusChange: (_) => setState(() {}),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _s.fuoco.requestFocus,
                  onSecondaryTapUp: (d) => _menu(d.globalPosition),
                  child: LayoutBuilder(
                    builder: (context, spazio) => ListView.builder(
                      controller: _scorri,
                      itemExtent: _riga,
                      itemCount: voci.length,
                      itemBuilder: (_, i) => _voce(i, spazio.maxWidth >= 420),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Osf.bordo)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  scelte.isEmpty
                      ? (voci.length == 1 ? '1 elemento' : '${voci.length} elementi')
                      : '${scelte.length} di ${voci.length}${byte == 0 ? '' : ' · ${dimensioneLeggibile(byte)}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
                ),
              ),
              TextButton.icon(
                key: Key('${widget.nome}:copia'),
                onPressed: scelte.isEmpty ? null : widget.onCopia,
                icon: Icon(widget.nome == 'PC' ? Icons.download : Icons.upload, size: 16),
                label: Text(widget.copia),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

extension on SceltaConflitto {
  String get testo => switch (this) {
    SceltaConflitto.sovrascrivi => 'Sovrascrivi',
    SceltaConflitto.salta => 'Salta',
    SceltaConflitto.rinomina => 'Copia con un altro nome',
  };
}

/// Cosa fare dei file che nella destinazione esistono gia'. `null` = non copiare nulla.
Future<List<SceltaConflitto>?> chiediConflitti(
  BuildContext context,
  List<ConflittoFile> conflitti, {
  required String qui,
  required String nuovo,
}) {
  // Si parte dalla scelta che non perde nulla.
  final scelte = List.filled(conflitti.length, SceltaConflitto.salta);
  String descrivi(int dimensione, int? data) =>
      '${dimensioneLeggibile(dimensione)}${data == null ? '' : ', ${dataLeggibile(data)}'}';
  return showDialog<List<SceltaConflitto>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        chiave: 'conflitti',
        larghezza: 680,
        altezza: 400,
        larghezzaMin: 480,
        altezzaMin: 240,
        titolo: Text(conflitti.length == 1 ? 'Un file esiste già $qui' : '${conflitti.length} file esistono già $qui'),
        contenuto: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (conflitti.length > 1)
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Per tutti:', style: TextStyle(color: Osf.attenuato)),
                  for (final s in SceltaConflitto.values)
                    TextButton(
                      key: Key('conflitti:tutti:${s.name}'),
                      onPressed: () => aggiorna(() => scelte.fillRange(0, scelte.length, s)),
                      child: Text(s.testo),
                    ),
                ],
              ),
            Expanded(
              child: ListView.builder(
                itemCount: conflitti.length,
                itemBuilder: (_, i) {
                  final c = conflitti[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(c.percorso, maxLines: 1, overflow: TextOverflow.ellipsis),
                              Text(
                                '$qui ${descrivi(c.dimensioneEsistente, c.modificatoEsistente)}\n'
                                '$nuovo ${descrivi(c.dimensioneNuova, c.modificatoNuovo)}',
                                style: const TextStyle(fontSize: 11.5, color: Osf.attenuato),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        DropdownButton<SceltaConflitto>(
                          key: Key('conflitto:${c.percorso}'),
                          value: scelte[i],
                          onChanged: (s) => aggiorna(() => scelte[i] = s ?? scelte[i]),
                          items: [
                            for (final s in SceltaConflitto.values)
                              DropdownMenuItem(
                                value: s,
                                child: Text(s.testo, style: const TextStyle(fontSize: 13)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            key: const Key('conflitti:procedi'),
            onPressed: () => Navigator.pop(ctx, scelte),
            child: const Text('Procedi'),
          ),
        ],
      ),
    ),
  );
}

/// Conferma prima di eliminare dal server: cosa, quanto, e che non si torna indietro.
Future<bool> confermaEliminaFile(
  BuildContext context, {
  required List<String> nomi,
  required int file,
  required int cartelle,
  required int illeggibili,
}) async {
  const mostrati = 6;
  final quanto = [
    if (file > 0) '$file file',
    if (cartelle > 0) cartelle == 1 ? '1 cartella' : '$cartelle cartelle',
  ].join(' e ');
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'elimina-file',
      larghezza: 480,
      altezza: 300,
      titolo: Text(
        nomi.length == 1 ? 'Eliminare «${nomi.single}» dal server?' : 'Eliminare ${nomi.length} elementi dal server?',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (nomi.length > 1) ...[
              for (final n in nomi.take(mostrati)) Text(n, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (nomi.length > mostrati) Text('e altri ${nomi.length - mostrati}'),
              const SizedBox(height: 12),
            ],
            if (cartelle > 0) ...[
              Text('In tutto $quanto, compreso il contenuto.', key: const Key('elimina:quanto')),
              const SizedBox(height: 12),
            ],
            if (illeggibili > 0) ...[
              Text(
                illeggibili == 1
                    ? '1 elemento non si può leggere e resterà.'
                    : '$illeggibili elementi non si possono leggere e resteranno.',
                style: const TextStyle(color: Osf.sovrascritto),
              ),
              const SizedBox(height: 12),
            ],
            const Text('Sul server non c\'è un cestino: non si può annullare.'),
          ],
        ),
      ),
      azioni: [
        // Invio non deve bastare a eliminare.
        TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(
          key: const Key('elimina:conferma'),
          style: FilledButton.styleFrom(backgroundColor: Osf.errore),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Elimina'),
        ),
      ],
    ),
  );
  return si ?? false;
}

/// Chiede il nome nuovo e resta aperta, con il motivo, finche' il server non lo accetta.
class _FinestraRinomina extends StatefulWidget {
  const _FinestraRinomina({required this.voce, required this.esegui});
  final VoceFile voce;
  final Future<void> Function(String nome) esegui;

  @override
  State<_FinestraRinomina> createState() => _FinestraRinominaState();
}

class _FinestraRinominaState extends State<_FinestraRinomina> {
  late final _campo = TextEditingController(text: widget.voce.nome);
  final _fuoco = FocusNode(debugLabel: 'rinomina file');
  String? _errore;
  bool _attesa = false;

  @override
  void initState() {
    super.initState();
    // Come in Esplora file: selezionato il nome senza l'estensione.
    final nome = widget.voce.nome;
    final punto = widget.voce.cartella ? -1 : nome.lastIndexOf('.');
    _campo.selection = TextSelection(baseOffset: 0, extentOffset: punto > 0 ? punto : nome.length);
  }

  @override
  void dispose() {
    _campo.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  Future<void> _conferma() async {
    final nome = _campo.text;
    if (_attesa) return;
    // Uguale a com'e' mostrato: non si tocca un nome che forse non e' in UTF-8.
    if (nome == widget.voce.nome) return Navigator.pop(context);
    setState(() => _attesa = true);
    String? errore;
    try {
      await widget.esegui(nome);
    } catch (e) {
      errore = testoErrore(e);
    }
    if (!mounted) return;
    if (errore == null) return Navigator.pop(context, nome);
    setState(() {
      _attesa = false;
      _errore = errore;
    });
    _fuoco.requestFocus();
  }

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: 'rinomina-file',
    larghezza: 440,
    altezza: 230,
    titolo: const Text('Rinomina'),
    contenuto: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          TextField(
            key: const Key('rinomina:nome'),
            controller: _campo,
            focusNode: _fuoco,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nome'),
            onSubmitted: (_) => _conferma(),
          ),
          if (_errore case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                e,
                key: const Key('rinomina:errore'),
                style: const TextStyle(color: Osf.errore, fontSize: 12.5),
              ),
            ),
        ],
      ),
    ),
    azioni: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
      FilledButton(
        key: const Key('rinomina:conferma'),
        onPressed: _attesa ? null : _conferma,
        child: const Text('Rinomina'),
      ),
    ],
  );
}

Future<void> mostraErroriCopia(BuildContext context, List<ErroreCopia> errori, {bool elimina = false}) =>
    showDialog<void>(
      context: context,
      builder: (ctx) => FinestraRidimensionabile(
        chiave: 'errori-copia',
        larghezza: 600,
        altezza: 360,
        titolo: Text(elimina ? 'Elementi non eliminati' : 'File non copiati'),
        contenuto: SelectionArea(
          child: ListView.builder(
            itemCount: errori.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${errori[i].percorso}\n'),
                    TextSpan(
                      text: errori[i].motivo,
                      style: const TextStyle(fontSize: 12, color: Osf.attenuato),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        azioni: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
      ),
    );
