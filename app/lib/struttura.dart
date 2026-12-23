// Finestre per creare, rinominare, spostare ed eliminare cartelle e sessioni, l'Archivio e il Cestino.
// Le finestre con un campo restano aperte finche' il valore non va bene, con il motivo.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/riepilogo.dart' show protocolli;
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/struttura.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

String quanteSessioni(int n) => n == 1 ? '1 sessione' : '$n sessioni';

Widget _testoErrore(String? errore) => errore == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          errore,
          key: const Key('struttura:errore'),
          style: const TextStyle(color: Osf.errore, fontSize: 12.5),
        ),
      );

/// Chiede un nome. `esegui` restituisce il motivo se non va bene.
Future<void> chiediNomeVoce(
  BuildContext context, {
  required String titolo,
  required String conferma,
  required String? Function(String nome) esegui,
  String iniziale = '',
}) => showDialog<void>(
  context: context,
  builder: (_) => _FinestraNomeVoce(titolo: titolo, conferma: conferma, esegui: esegui, iniziale: iniziale),
);

class _FinestraNomeVoce extends StatefulWidget {
  const _FinestraNomeVoce({required this.titolo, required this.conferma, required this.esegui, required this.iniziale});
  final String titolo;
  final String conferma;
  final String? Function(String nome) esegui;
  final String iniziale;

  @override
  State<_FinestraNomeVoce> createState() => _FinestraNomeVoceState();
}

class _FinestraNomeVoceState extends State<_FinestraNomeVoce> {
  late final _campo = TextEditingController(text: widget.iniziale)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.iniziale.length);
  final _fuoco = FocusNode(debugLabel: 'nome voce');
  String? _errore;

  @override
  void dispose() {
    _campo.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  void _conferma() {
    final errore = widget.esegui(_campo.text);
    if (errore == null) return Navigator.pop(context);
    setState(() => _errore = errore);
    _fuoco.requestFocus();
  }

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: 'nome-voce',
    larghezza: 420,
    altezza: 230,
    titolo: Text(widget.titolo),
    contenuto: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          TextField(
            key: const Key('struttura:nome'),
            controller: _campo,
            focusNode: _fuoco,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nome'),
            onSubmitted: (_) => _conferma(),
          ),
          _testoErrore(_errore),
        ],
      ),
    ),
    azioni: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
      FilledButton(key: const Key('struttura:conferma'), onPressed: _conferma, child: Text(widget.conferma)),
    ],
  );
}

/// Elenco a discesa delle cartelle, con il percorso intero.
Widget _sceltaCartella(
  List<VoceAlbero> cartelle,
  String? scelta,
  ValueChanged<String?> onScelta, {
  required String etichetta,
}) => DropdownButtonFormField<String>(
  key: const Key('struttura:cartella'),
  initialValue: scelta,
  isExpanded: true,
  decoration: InputDecoration(labelText: etichetta),
  items: [
    for (final c in cartelle)
      DropdownMenuItem(
        value: c.id,
        child: Text(c.percorso, overflow: TextOverflow.ellipsis),
      ),
  ],
  onChanged: onScelta,
);

typedef DatiNuovaSessione = ({
  String cartella,
  String nome,
  String protocollo,
  String host,
  String porta,
  String utente,
});

/// Chiede i dati di una sessione nuova. `cartella` e' l'identificatore di quella proposta.
Future<void> chiediSessione(
  BuildContext context, {
  required Archivio archivio,
  required List<VoceAlbero> cartelle,
  required String cartella,
  required String? Function(DatiNuovaSessione dati) esegui,
}) => showDialog<void>(
  context: context,
  builder: (_) => _FinestraSessione(archivio: archivio, cartelle: cartelle, cartella: cartella, esegui: esegui),
);

class _FinestraSessione extends StatefulWidget {
  const _FinestraSessione({
    required this.archivio,
    required this.cartelle,
    required this.cartella,
    required this.esegui,
  });
  final Archivio archivio;
  final List<VoceAlbero> cartelle;
  final String cartella;
  final String? Function(DatiNuovaSessione dati) esegui;

  @override
  State<_FinestraSessione> createState() => _FinestraSessioneState();
}

class _FinestraSessioneState extends State<_FinestraSessione> {
  final _nome = TextEditingController();
  final _host = TextEditingController();
  final _porta = TextEditingController();
  final _utente = TextEditingController();
  late String _cartella = widget.cartella;
  String _protocollo = protocolli.first;

  /// Una porta scritta a mano non segue piu' cartella e protocollo.
  bool _portaScritta = false;
  String? _errore;

  @override
  void initState() {
    super.initState();
    _proponiPorta();
  }

  @override
  void dispose() {
    for (final c in [_nome, _host, _porta, _utente]) {
      c.dispose();
    }
    super.dispose();
  }

  void _proponiPorta() {
    if (_portaScritta) return;
    _porta.text = widget.archivio.portaProposta(cartella: _cartella, protocollo: _protocollo);
  }

  void _conferma() {
    final host = _host.text.trim();
    final errore = widget.esegui((
      cartella: _cartella,
      // Senza un nome vale l'host, come nelle altre app di questo tipo.
      nome: _nome.text.trim().isEmpty ? host : _nome.text,
      protocollo: _protocollo,
      host: host,
      porta: _porta.text,
      utente: _utente.text,
    ));
    if (errore == null) return Navigator.pop(context);
    setState(() => _errore = errore);
  }

  Widget _campo(String chiave, TextEditingController c, String etichetta, {String? nota, bool primo = false}) =>
      TextField(
        key: Key('struttura:$chiave'),
        controller: c,
        autofocus: primo,
        decoration: InputDecoration(labelText: etichetta, helperText: nota),
        onChanged: chiave == 'porta' ? (_) => _portaScritta = true : null,
        onSubmitted: (_) => _conferma(),
      );

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: 'nuova-sessione',
    larghezza: 480,
    altezza: 500,
    larghezzaMin: 360,
    altezzaMin: 260,
    titolo: const Text('Nuova sessione'),
    contenuto: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          _campo('host', _host, 'Host o indirizzo', primo: true),
          const SizedBox(height: 10),
          _campo('nome', _nome, 'Nome', nota: 'Vuoto = come l\'host'),
          const SizedBox(height: 10),
          _sceltaCartella(
            widget.cartelle,
            _cartella,
            (c) => setState(() {
              _cartella = c ?? _cartella;
              _proponiPorta();
            }),
            etichetta: 'Cartella',
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('struttura:protocollo'),
                  initialValue: _protocollo,
                  decoration: const InputDecoration(labelText: 'Protocollo'),
                  items: [for (final p in protocolli) DropdownMenuItem(value: p, child: Text(p))],
                  onChanged: (p) => setState(() {
                    _protocollo = p ?? _protocollo;
                    _proponiPorta();
                  }),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: _campo('porta', _porta, 'Porta')),
            ],
          ),
          const SizedBox(height: 10),
          _campo(
            'utente',
            _utente,
            'Utente',
            nota: 'Vuoto = quello del profilo della cartella, o chiesto al collegamento',
          ),
          _testoErrore(_errore),
        ],
      ),
    ),
    azioni: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annulla')),
      FilledButton(key: const Key('struttura:conferma'), onPressed: _conferma, child: const Text('Crea')),
    ],
  );
}

/// Sceglie la cartella in cui spostare una sessione, mostrando cosa cambia prima di confermare.
Future<void> chiediSpostamento(
  BuildContext context, {
  required Archivio archivio,
  required VoceAlbero voce,
  required List<VoceAlbero> cartelle,
  required String? Function(String cartella) esegui,
}) {
  String? scelta;
  String? errore;
  var variazioni = const <String>[];
  return showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        chiave: 'sposta-sessione',
        larghezza: 520,
        altezza: 360,
        larghezzaMin: 360,
        altezzaMin: 260,
        titolo: Text('Sposta «${voce.nome}»'),
        contenuto: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 6),
            _sceltaCartella(
              cartelle,
              scelta,
              (c) => aggiorna(() {
                scelta = c;
                errore = null;
                variazioni = const [];
                try {
                  variazioni = c == null ? const [] : archivio.anteprimaSpostamento(id: voce.id, cartella: c);
                } catch (e) {
                  errore = testoErrore(e);
                }
              }),
              etichetta: 'Nella cartella',
            ),
            _testoErrore(errore),
            const SizedBox(height: 12),
            if (scelta != null && errore == null)
              Text(
                variazioni.isEmpty
                    ? 'Nessun valore cambia.'
                    : 'I valori ereditati diventano quelli della cartella nuova:',
                key: const Key('struttura:cambia'),
                style: const TextStyle(color: Osf.tenue, fontSize: 12.5),
              ),
            Expanded(
              child: ListView(children: [for (final v in variazioni) Text(v, style: const TextStyle(fontSize: 12.5))]),
            ),
          ],
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            key: const Key('struttura:conferma'),
            onPressed: scelta == null || errore != null
                ? null
                : () {
                    final motivo = esegui(scelta!);
                    if (motivo == null) return Navigator.pop(ctx);
                    aggiorna(() => errore = motivo);
                  },
            child: const Text('Sposta'),
          ),
        ],
      ),
    ),
  );
}

/// Conferma con un testo; parte da «Annulla».
Future<bool> _confermi(
  BuildContext context, {
  required String chiave,
  required String titolo,
  required String testo,
  required String azione,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => FinestraRidimensionabile(
        chiave: chiave,
        larghezza: 460,
        altezza: 250,
        altezzaMin: 200,
        titolo: Text(titolo),
        contenuto: SingleChildScrollView(child: Text(testo, key: Key('$chiave:testo'))),
        azioni: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          FilledButton(key: Key('$chiave:si'), onPressed: () => Navigator.pop(ctx, true), child: Text(azione)),
        ],
      ),
    ) ??
    false;

/// Vero se si conferma l'eliminazione. `aperte`: schede delle sessioni che si eliminano.
Future<bool> confermaEliminazione(BuildContext context, VoceAlbero v, List<VoceAlbero> voci, {required int aperte}) {
  final dentro = voci.where((x) => x.percorso.startsWith('${v.percorso}/'));
  final sessioni = dentro.where((x) => !x.cartella).length;
  final cartelle = dentro.length - sessioni;
  final contenuto = [
    if (sessioni > 0) quanteSessioni(sessioni),
    if (cartelle > 0) cartelle == 1 ? '1 sottocartella' : '$cartelle sottocartelle',
  ].join(' e ');
  return _confermi(
    context,
    chiave: 'elimina-voce',
    titolo: 'Eliminare ${v.cartella ? 'la cartella ' : ''}«${v.nome}»?',
    testo: [
      if (v.cartella) contenuto.isEmpty ? 'La cartella è vuota.' : 'Contiene $contenuto: si elimina tutto insieme.',
      'Finisce nel Cestino, in File › Cestino, e si può ripristinare finché non lo svuoti.',
      if (aperte > 0)
        aperte == 1 ? 'La sua scheda aperta resta collegata.' : 'Le $aperte schede aperte restano collegate.',
      'I file di Xshell non cambiano.',
    ].join('\n\n'),
    azione: 'Elimina',
  );
}

String _data(int secondi) {
  final d = DateTime.fromMillisecondsSinceEpoch(secondi * 1000);
  String due(int n) => '$n'.padLeft(2, '0');
  return '${due(d.day)}/${due(d.month)}/${d.year} ${due(d.hour)}:${due(d.minute)}';
}

/// Riga di una voce archiviata o eliminata.
Widget _rigaTolta(VoceTolta v, {required Key chiave, required List<String> note, required List<Widget> azioni}) =>
    ListTile(
      key: chiave,
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(v.cartella ? Icons.folder : Icons.terminal, size: 18, color: v.cartella ? Osf.cartella : Osf.tenue),
      title: Text(v.percorso),
      subtitle: Text(
        [if (v.cartella) quanteSessioni(v.sessioni.length), ...note].join(' · '),
        style: const TextStyle(color: Osf.tenue, fontSize: 12),
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: azioni),
    );

/// Cio' che e' stato archiviato, da ripristinare o mandare nel Cestino. `cambiato` si chiama dopo ogni
/// modifica, gia' salvata.
Future<void> mostraArchivio(
  BuildContext context, {
  required Archivio archivio,
  required String? percorsoArchivio,
  required VoidCallback cambiato,
}) => showDialog<void>(
  context: context,
  builder: (_) => _Archiviate(archivio: archivio, percorsoArchivio: percorsoArchivio, cambiato: cambiato),
);

class _Archiviate extends StatefulWidget {
  const _Archiviate({required this.archivio, required this.percorsoArchivio, required this.cambiato});
  final Archivio archivio;
  final String? percorsoArchivio;
  final VoidCallback cambiato;

  @override
  State<_Archiviate> createState() => _ArchiviateState();
}

class _ArchiviateState extends State<_Archiviate> {
  late List<VoceTolta> _voci = widget.archivio.archiviate();
  final _cerca = TextEditingController();
  String? _nota;
  String? _errore;

  @override
  void dispose() {
    _cerca.dispose();
    super.dispose();
  }

  void _esegui(String Function() azione) {
    setState(() {
      _nota = _errore = null;
      try {
        final fatto = azione();
        widget.archivio.salvaLocale(percorso: widget.percorsoArchivio);
        _nota = fatto;
      } catch (e) {
        _errore = testoErrore(e);
      }
      _voci = widget.archivio.archiviate();
    });
    widget.cambiato();
  }

  void _ripristina(VoceTolta v) => _esegui(() => 'Ripristinata: ${widget.archivio.ripristinaArchiviata(id: v.id)}');

  Future<void> _elimina(VoceTolta v) async {
    final si = await _confermi(
      context,
      chiave: 'elimina-archiviata',
      titolo: 'Eliminare ${v.cartella ? 'la cartella ' : ''}«${v.nome}»?',
      testo: [
        if (v.cartella && v.sessioni.isNotEmpty) 'Contiene ${quanteSessioni(v.sessioni.length)}.',
        'Passa nel Cestino, in File › Cestino. Le password salvate restano finché non lo svuoti.',
      ].join('\n\n'),
      azione: 'Elimina',
    );
    if (!si || !mounted) return;
    _esegui(() {
      widget.archivio.eliminaArchiviata(id: v.id);
      return 'Nel Cestino: ${v.percorso}';
    });
  }

  /// La prima sessione dentro `v` che corrisponde alla ricerca, se `v` da sola non corrisponde. `null` se
  /// nemmeno il contenuto corrisponde, vuota se basta `v`.
  String? _trovata(VoceTolta v, List<String> parole) {
    bool corrisponde(String percorso) => parole.every(percorso.toLowerCase().contains);
    if (corrisponde(v.percorso)) return '';
    return v.sessioni.where(corrisponde).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final parole = _cerca.text.toLowerCase().split(' ').where((p) => p.isNotEmpty).toList();
    final righe = [
      for (final v in _voci)
        if (_trovata(v, parole) case final dentro?)
          _rigaTolta(
            v,
            chiave: Key('archivio:${v.percorso}'),
            note: ['archiviata il ${_data(v.quando)}', if (v.cartella && dentro.isNotEmpty) 'contiene $dentro'],
            azioni: [
              TextButton(
                key: Key('elimina:${v.percorso}'),
                onPressed: () => _elimina(v),
                child: const Text('Elimina...'),
              ),
              TextButton(
                key: Key('ripristina:${v.percorso}'),
                onPressed: () => _ripristina(v),
                child: const Text('Ripristina'),
              ),
            ],
          ),
    ];
    return FinestraRidimensionabile(
      chiave: 'archivio',
      larghezza: 640,
      altezza: 440,
      larghezzaMin: 440,
      altezzaMin: 280,
      titolo: const Text('Archivio'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          TextField(
            key: const Key('archivio:cerca'),
            controller: _cerca,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Cerca per nome o cartella',
              prefixIcon: Icon(Icons.search, size: 18),
            ),
          ),
          if (_nota case final n?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                n,
                key: const Key('archivio:nota'),
                style: const TextStyle(color: Osf.verde),
              ),
            ),
          _testoErrore(_errore),
          const SizedBox(height: 4),
          Expanded(
            child: righe.isEmpty
                ? Center(
                    child: Text(
                      _voci.isEmpty ? 'L\'archivio è vuoto' : 'Nessuna voce corrisponde',
                      style: const TextStyle(color: Osf.tenue),
                    ),
                  )
                : Material(
                    type: MaterialType.transparency,
                    child: ListView(children: righe),
                  ),
          ),
        ],
      ),
      azioni: [
        FilledButton(
          key: const Key('archivio:chiudi'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Chiudi'),
        ),
      ],
    );
  }
}

/// Cio' che e' stato eliminato, da ripristinare o cancellare per sempre. `cambiato` si chiama dopo
/// ogni modifica, gia' salvata.
Future<void> mostraCestino(
  BuildContext context, {
  required Archivio archivio,
  required String? percorsoArchivio,
  required VoidCallback cambiato,
}) => showDialog<void>(
  context: context,
  builder: (_) => _Cestino(archivio: archivio, percorsoArchivio: percorsoArchivio, cambiato: cambiato),
);

class _Cestino extends StatefulWidget {
  const _Cestino({required this.archivio, required this.percorsoArchivio, required this.cambiato});
  final Archivio archivio;
  final String? percorsoArchivio;
  final VoidCallback cambiato;

  @override
  State<_Cestino> createState() => _CestinoState();
}

class _CestinoState extends State<_Cestino> {
  late List<VoceTolta> _voci = widget.archivio.cestino();
  String? _nota;
  String? _errore;

  void _ripristina(VoceTolta v) {
    setState(() {
      _nota = _errore = null;
      try {
        final dove = widget.archivio.ripristina(id: v.id);
        widget.archivio.salvaLocale(percorso: widget.percorsoArchivio);
        _nota = 'Ripristinata: $dove';
      } catch (e) {
        _errore = testoErrore(e);
      }
      _voci = widget.archivio.cestino();
    });
    widget.cambiato();
  }

  Future<void> _svuota() async {
    final sessioni = _voci.fold(0, (n, v) => n + v.sessioni.length);
    final f = widget.percorsoArchivio;
    final conVault = statoVault(archivio: f).esiste;
    final si = await _confermi(
      context,
      chiave: 'svuota-cestino',
      titolo: 'Svuotare il Cestino?',
      testo: [
        sessioni == 0
            ? 'Le cartelle nel Cestino spariscono per sempre.'
            : '${quanteSessioni(sessioni)} nel Cestino: ${sessioni == 1 ? 'sparisce' : 'spariscono'} per sempre.',
        if (conVault) 'Dal vault si tolgono anche le password salvate solo per loro. Quelle dei profili restano.',
        'Non si può annullare.',
      ].join('\n\n'),
      azione: 'Svuota',
    );
    if (!si || !mounted) return;
    if (conVault && await chiediSblocco(context, f) != UsoVault.usa) {
      if (mounted) {
        setState(() {
          _nota = null;
          _errore = 'Cestino non svuotato: a vault chiuso le password resterebbero lì.';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _nota = _errore = null;
      try {
        widget.archivio.svuotaCestino(archivio: f);
      } catch (e) {
        _errore = testoErrore(e);
      }
      _voci = widget.archivio.cestino();
    });
    widget.cambiato();
  }

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: 'cestino',
    larghezza: 580,
    altezza: 420,
    larghezzaMin: 400,
    altezzaMin: 260,
    titolo: const Text('Cestino'),
    contenuto: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_nota case final n?)
          Text(
            n,
            key: const Key('cestino:nota'),
            style: const TextStyle(color: Osf.verde),
          ),
        _testoErrore(_errore),
        Expanded(
          child: _voci.isEmpty
              ? const Center(
                  child: Text('Il Cestino è vuoto', style: TextStyle(color: Osf.tenue)),
                )
              : Material(
                  type: MaterialType.transparency,
                  child: ListView(
                    children: [
                      for (final v in _voci)
                        _rigaTolta(
                          v,
                          chiave: Key('cestino:${v.percorso}'),
                          note: ['eliminata il ${_data(v.quando)}'],
                          azioni: [
                            TextButton(
                              key: Key('ripristina:${v.percorso}'),
                              onPressed: () => _ripristina(v),
                              child: const Text('Ripristina'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
        ),
      ],
    ),
    azioni: [
      TextButton(
        key: const Key('cestino:svuota'),
        onPressed: _voci.isEmpty ? null : _svuota,
        child: const Text('Svuota...'),
      ),
      FilledButton(
        key: const Key('cestino:chiudi'),
        onPressed: () => Navigator.pop(context),
        child: const Text('Chiudi'),
      ),
    ],
  );
}
