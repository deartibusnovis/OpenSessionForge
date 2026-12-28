part of 'sincronia.dart';

// Chiave della sincronizzazione: cambiarla, riceverla da un altro PC. E la ripartenza da questo PC, quando il file nel
// repo è vecchio o non c'è più.

const _paginaToken = 'https://github.com/settings/personal-access-tokens';

/// Chiave nuova: prima gli avvisi e la password principale, poi il codice da salvare. Solo alla fine cambia il repo.
Future<void> cambiaChiave(BuildContext context, Sincronizzatore s) async {
  final fatto = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _CambiaChiave(s));
  if (fatto != true) return;
  s.rileggi();
  await s.sincronizza(daFinestra: true);
  if (context.mounted) _breve(context, 'Chiave cambiata. Sugli altri PC servirà il codice nuovo.');
}

class _CambiaChiave extends StatefulWidget {
  const _CambiaChiave(this.sincronia);
  final Sincronizzatore sincronia;

  @override
  State<_CambiaChiave> createState() => _CambiaChiaveState();
}

class _CambiaChiaveState extends State<_CambiaChiave> {
  final _principale = TextEditingController();

  /// Vuoto finché la password principale non è stata controllata.
  String _codice = '';
  bool _salvato = false;
  bool _inCorso = false;
  String? _errore;

  @override
  void dispose() {
    _principale.dispose();
    super.dispose();
  }

  Future<void> _avanti() async {
    if (_inCorso) return;
    if (_codice.isEmpty && _principale.text.isEmpty) {
      return setState(() => _errore = 'Scrivi la password principale.');
    }
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    final archivio = widget.sincronia.percorsoArchivio;
    try {
      if (_codice.isEmpty) {
        await rust.verificaPrincipale(archivio: archivio, principale: _principale.text);
        _codice = rust.nuovoCodice();
      } else {
        // La chiave nuova va nel vault: nel frattempo può essersi chiuso.
        if (!statoVault(archivio: archivio).aperto) {
          await sbloccaVault(archivio: archivio, principale: _principale.text);
          vaultCambiato.value++;
        }
        rust.preparaSincronia(archivio: archivio);
        await rust.cambiaChiaveSincronia(archivio: archivio, codice: _codice);
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (mounted) setState(() => _inCorso = false);
  }

  @override
  Widget build(BuildContext context) {
    final prima = _codice.isEmpty;
    return FinestraRidimensionabile(
      chiave: 'sincronia-cambia-chiave',
      larghezza: 560,
      altezza: 500,
      larghezzaMin: 420,
      altezzaMin: 340,
      titolo: Text(prima ? 'Cambiare la chiave della sincronizzazione?' : 'Salva il codice nuovo'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            if (prima) ...[
              _nota('Serve se hai perso un PC, o se qualcuno può aver visto il codice di recupero.'),
              _riga(
                Osf.sovrascritto,
                'Se hai perso un PC, prima revoca il suo token su GitHub: la chiave da sola non gli toglie l\'accesso al '
                'repo.',
              ),
              Row(
                spacing: 10,
                children: [
                  OutlinedButton(
                    key: const Key('sincronia:github'),
                    onPressed: () => _apri(context, _paginaToken),
                    child: const Text('Apri i token su GitHub'),
                  ),
                  Expanded(child: _nota('Apre il browser')),
                ],
              ),
              _nota(
                'Gli altri PC si fermano finché non scrivi lì il codice nuovo. Le versioni già nel repo restano '
                'leggibili a chi ha la chiave vecchia: per eliminarle davvero serve un repo nuovo.',
              ),
              CampoTesto(
                key: const Key('vault:principale'),
                controller: _principale,
                segreto: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Password principale'),
                onSubmitted: (_) => _avanti(),
              ),
            ] else ...[
              _nota(
                'Sostituisce quello di prima, che dopo il cambio non apre più i dati nuovi. Niente è ancora cambiato.',
              ),
              ..._daSalvare(
                _codice,
                'Aggiorna adesso la nota in Dashlane. Senza questo codice nessuno può recuperare i dati.',
                _salvato,
                _inCorso ? null : (v) => setState(() => _salvato = v),
              ),
            ],
            if (_errore case final e?) _riga(Osf.errore, e, key: const Key('sincronia:errore')),
            const SizedBox(height: 2),
          ],
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('sincronia:annulla'),
          onPressed: _inCorso ? null : () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('sincronia:avanti'),
          onPressed: _inCorso || (!prima && !_salvato) ? null : _avanti,
          child: Text(_inCorso ? 'Attendi...' : (prima ? 'Avanti' : 'Cambia la chiave')),
        ),
      ],
    );
  }
}

/// La chiave è cambiata da un altro PC: qui serve il codice nuovo.
Future<void> inserisciCodice(BuildContext context, Sincronizzatore s) async {
  if (await chiediSblocco(context, s.percorsoArchivio) != UsoVault.usa || !context.mounted) return;
  final fatto = await mostraFinestra(
    context,
    FinestraPrincipale(
      chiave: 'sincronia-codice-nuovo',
      titolo: 'La chiave è cambiata',
      altezza: 340,
      campi: const [('sincronia:codice', 'Codice di recupero nuovo')],
      note: const [
        'I dati nel repo sono cifrati con un\'altra chiave. Se l\'hai cambiata tu da un altro PC, incolla il codice nuovo '
            'salvato in Dashlane.',
        'I dati di questo PC restano come sono, e le modifiche in sospeso partono subito dopo.',
      ],
      conferma: 'Continua',
      controlla: (v) => v[0].trim().isEmpty ? 'Incolla il codice di recupero.' : null,
      esegui: (v) async {
        rust.preparaSincronia(archivio: s.percorsoArchivio);
        await rust.inserisciCodiceNuovo(archivio: s.percorsoArchivio, codice: v[0]);
      },
    ),
  );
  if (fatto != UsoVault.usa) return;
  s.rileggi();
  await s.sincronizza();
}

/// Il file nel repo è vecchio o non c'è più: con la conferma vale questo PC.
Future<void> ripartiDaQui(BuildContext context, Sincronizzatore s) async {
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'sincronia-riparti',
      larghezza: 560,
      altezza: 390,
      larghezzaMin: 400,
      altezzaMin: 300,
      titolo: const Text('Ripartire dai dati di questo PC?'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            _nota(
              'Il file nel repo è più vecchio dell\'ultimo visto da qui, o non c\'è più. Di solito vuol dire che qualcuno '
              'ha rimesso una versione vecchia o ha svuotato il repo.',
            ),
            _riga(
              Osf.sovrascritto,
              'Pubblico i dati di questo PC al posto di quelli nel repo. Quello che un altro PC ha inviato e questo non '
              'ha ancora ricevuto non arriva qui.',
            ),
            _nota('Se non sai perché è successo, controlla prima i commit del repo su GitHub.'),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const Key('sincronia:github'),
                onPressed: () => _apri(ctx, 'https://github.com/${s.config!.repo}/commits'),
                child: const Text('Apri il repo su GitHub'),
              ),
            ),
          ],
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('sincronia:annulla'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('sincronia:riparti'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Riparti da questo PC'),
        ),
      ],
    ),
  );
  if (si != true) return;
  try {
    await s.riparti();
  } catch (e) {
    if (context.mounted) _breve(context, testoErrore(e));
  }
  await s.sincronizza();
}
