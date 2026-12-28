part of 'sincronia.dart';

// Versioni precedenti: ogni commit del repo dei dati, cosa cambierebbe tornandoci, e il ripristino.

Future<void> mostraVersioni(BuildContext context, Sincronizzatore s) async {
  if (!(s.config?.pronta ?? false)) {
    if (await chiediSblocco(context, s.percorsoArchivio) != UsoVault.usa || !context.mounted) return;
    rust.preparaSincronia(archivio: s.percorsoArchivio);
    s.rileggi();
  }
  await showDialog<void>(context: context, builder: (_) => _Versioni(s));
  rust.dimenticaVersioni();
}

/// «Oggi, 14:02», «Ieri, 18:30», «26/12, 22:05», con l'anno se non è questo.
String giornoEOra(DateTime d, DateTime adesso) {
  String due(int n) => '$n'.padLeft(2, '0');
  final ora = '${due(d.hour)}:${due(d.minute)}';
  // A mezzogiorno il cambio dell'ora legale non sposta il giorno.
  DateTime giorno(DateTime x) => DateTime(x.year, x.month, x.day, 12);
  return switch (giorno(adesso).difference(giorno(d)).inHours) {
    < 12 => 'Oggi, $ora',
    < 36 => 'Ieri, $ora',
    _ => '${due(d.day)}/${due(d.month)}${d.year == adesso.year ? '' : '/${d.year}'}, $ora',
  };
}

/// Quando è riuscita l'ultima sincronizzazione, per la barra in basso: di oggi basta l'ora.
String ultimaSincronizzazione(DateTime d, DateTime adesso) =>
    giornoEOra(d, adesso).replaceFirst('Oggi, ', '').replaceFirst('Ieri', 'ieri');

class _Versione {
  _Versione(this.commit, this.quando);
  final String commit;
  final DateTime quando;

  /// Chi l'ha scritta, dopo averla aperta.
  String? da;
  String? problema;
}

class _Versioni extends StatefulWidget {
  const _Versioni(this.sincronia);
  final Sincronizzatore sincronia;

  @override
  State<_Versioni> createState() => _VersioniState();
}

class _VersioniState extends State<_Versioni> {
  final _versioni = <_Versione>[];
  int _pagina = 0;
  bool _altre = false;
  bool _carica = true;
  bool _inCorso = false;
  _Versione? _scelta;
  rust.AnteprimaVersione? _anteprima;
  String? _errore;

  Sincronizzatore get _s => widget.sincronia;

  @override
  void initState() {
    super.initState();
    // Il giro avvisa subito chi ascolta, e qui la finestra si sta ancora costruendo.
    WidgetsBinding.instance.addPostFrameCallback((_) => _inizia());
  }

  /// Prima un giro: così la versione di adesso è in elenco, e ripristinando non si perde niente.
  Future<void> _inizia() async {
    await _s.sincronizza(daFinestra: true);
    if (mounted) await _prossime();
  }

  Future<void> _prossime() async {
    setState(() {
      _carica = true;
      _errore = null;
    });
    final nuove = <_Versione>[];
    try {
      final p = await rust.versioniSincronia(archivio: _s.percorsoArchivio, pagina: _pagina + 1);
      _pagina++;
      _altre = p.altre;
      for (final v in p.versioni) {
        // Se intanto qualcuno ha scritto, la pagina ripete quelle già viste.
        if (_versioni.any((x) => x.commit == v.commit)) continue;
        nuove.add(_Versione(v.commit, DateTime.parse(v.quando).toLocal()));
      }
      _versioni.addAll(nuove);
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (!mounted) return;
    setState(() => _carica = false);
    // Chi l'ha scritta sta dentro il file cifrato: si aprono una alla volta.
    for (final v in nuove) {
      if (!mounted) return;
      await _apriVersione(v);
    }
  }

  Future<void> _apriVersione(_Versione v) async {
    if (v.da != null || v.problema != null) return;
    try {
      v.da = await rust.apriVersione(archivio: _s.percorsoArchivio, commit: v.commit);
    } catch (e) {
      v.problema = testoErrore(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _scegli(_Versione v) async {
    setState(() {
      _scelta = v;
      _anteprima = null;
      _errore = null;
    });
    await _apriVersione(v);
    if (!mounted || _scelta != v || v.problema != null) return;
    try {
      final a = await rust.anteprimaVersione(archivio: _s.percorsoArchivio, commit: v.commit);
      if (mounted && _scelta == v) setState(() => _anteprima = a);
    } catch (e) {
      if (mounted && _scelta == v) setState(() => _errore = testoErrore(e));
    }
  }

  Future<void> _ripristina() async {
    final v = _scelta!;
    if (_anteprima!.serveVault) {
      if (await chiediSblocco(context, _s.percorsoArchivio) == UsoVault.usa && mounted) await _scegli(v);
      return;
    }
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      await _s.ripristina(v.commit);
      if (!mounted) return;
      final navigatore = Navigator.of(context);
      _breve(context, 'Ripristinata la versione: ${giornoEOra(v.quando, DateTime.now())}');
      return navigatore.pop();
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (mounted) setState(() => _inCorso = false);
  }

  Widget _elenco() {
    final adesso = DateTime.now();
    return ListView(
      children: [
        for (final (i, v) in _versioni.indexed)
          InkWell(
            key: Key('sincronia:versione:$i'),
            borderRadius: BorderRadius.circular(Osf.raggio),
            onTap: _inCorso ? null : () => _scegli(v),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: v == _scelta ? Osf.bluSfondo : null,
                border: Border.all(color: v == _scelta ? Osf.focus : Colors.transparent),
                borderRadius: BorderRadius.circular(Osf.raggio),
              ),
              child: Row(
                spacing: 12,
                children: [
                  Text(
                    giornoEOra(v.quando, adesso),
                    style: TextStyle(fontWeight: v == _scelta ? FontWeight.w600 : null),
                  ),
                  Expanded(
                    child: Text(
                      i == 0 ? 'adesso' : v.da ?? (v.problema == null ? '' : 'non leggibile'),
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Osf.attenuato),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (_carica)
          const Padding(padding: EdgeInsets.all(12), child: Text('Leggo le versioni...'))
        else if (_altre)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('sincronia:altre-versioni'),
              onPressed: _inCorso ? null : _prossime,
              child: const Text('Mostra le precedenti'),
            ),
          ),
      ],
    );
  }

  Widget _cambia(String cosa, Color colore, List<String> nomi) {
    const massimo = 12;
    final altri = nomi.length - massimo;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        SizedBox(
          width: 74,
          child: Text(cosa, style: TextStyle(color: colore, fontSize: 13)),
        ),
        Expanded(child: Text(nomi.take(massimo).join(', ') + (altri > 0 ? ' e altri $altri' : ''))),
      ],
    );
  }

  List<Widget> _dettaglio() {
    final v = _scelta;
    if (v == null) return [_nota('Scegli una versione.')];
    final titolo = giornoEOra(v.quando, DateTime.now());
    final a = _anteprima;
    return [
      Text(
        v.da == null ? titolo : '$titolo · scritta da «${v.da}»',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      if (v.problema case final p?)
        _riga(Osf.sovrascritto, 'Non si può leggere: $p.')
      else if (a == null) ...[
        if (_errore == null) _nota('La apro...'),
      ] else ...[
        if (a.tornano.isNotEmpty) _cambia('Tornano', Osf.verde, a.tornano),
        if (a.spariscono.isNotEmpty) _cambia('Spariscono', Osf.errore, a.spariscono),
        if (a.cambiano.isNotEmpty) _cambia('Cambiano', Osf.sovrascritto, a.cambiano),
        if (_diversa) ...[
          _nota('${_uguali(a.uguali)}. Le impronte dei server restano quelle di adesso.'),
          _riga(
            Osf.sovrascritto,
            'Il ripristino arriva anche agli altri PC. Prima salvo una copia dei dati di questo, e la versione di adesso '
            'resta in elenco.',
          ),
        ] else if (!a.serveVault)
          _nota('È uguale ai dati di adesso.'),
        if (a.serveVault)
          _riga(Osf.sovrascritto, 'Contiene password collegate a Dashlane: per confrontarle serve il vault.'),
      ],
    ];
  }

  String _uguali(int n) => n == 1 ? '1 voce resta uguale' : '$n voci restano uguali';

  bool get _diversa {
    final a = _anteprima;
    return a != null && (a.tornano.isNotEmpty || a.spariscono.isNotEmpty || a.cambiano.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final conflitti = _s.conflitti.isNotEmpty;
    final serveVault = _anteprima?.serveVault ?? false;
    return FinestraRidimensionabile(
      chiave: 'sincronia-versioni',
      larghezza: 820,
      altezza: 560,
      larghezzaMin: 560,
      altezzaMin: 340,
      titolo: const Text('Versioni precedenti'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _nota(
            'Ogni sincronizzazione lascia una versione cifrata nel repo. Scegline una per vedere cosa cambierebbe '
            'rispetto ad adesso.',
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 270, child: _elenco()),
                const VerticalDivider(width: 36),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: _dettaglio()),
                  ),
                ),
              ],
            ),
          ),
          if (conflitti) _riga(Osf.sovrascritto, 'Prima di ripristinare risolvi i conflitti.'),
          if (_errore case final e?) _riga(Osf.errore, e, key: const Key('sincronia:errore')),
        ],
      ),
      azioni: [
        TextButton(
          key: const Key('sincronia:annulla'),
          onPressed: _inCorso ? null : () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('sincronia:ripristina'),
          onPressed: _inCorso || conflitti || !(serveVault || _diversa) ? null : _ripristina,
          child: Text(
            _inCorso
                ? 'Attendi...'
                : serveVault
                ? 'Apri il vault'
                : 'Ripristina questa versione',
          ),
        ),
      ],
    );
  }
}
