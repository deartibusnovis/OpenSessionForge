// Password e chiavi SSH lette da Dashlane (R04): stato di dcli, scelta della voce o della nota, collegamento
// a un profilo o a una sessione. Il collegamento a una password sta nel vault, la nota con la chiave nel
// profilo. Password e chiavi non arrivano mai qui: le legge Rust.

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show AnyhowException;
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/esterni.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

const _dove = 'github.com/Dashlane/dashlane-cli/releases';

/// Vero se la connessione non e' partita perche' Dashlane non ha dato la password.
bool erroreDashlane(Object e) => (e is AnyhowException ? e.message : '$e').trimLeft().startsWith('Dashlane: ');

/// Vero se la chiave letta da Dashlane e' cifrata e la connessione non aveva la passphrase.
bool mancaPassphrase(Object e) => erroreDashlane(e) && '$e'.contains('la chiave ha una passphrase');

/// Titolo della nota con la chiave, dal valore che ricorda il profilo: identificativo, spazio, titolo.
String titoloNota(String nota) {
  final spazio = nota.indexOf(' ');
  final titolo = spazio < 0 ? '' : nota.substring(spazio + 1).trim();
  return titolo.isEmpty ? 'senza titolo' : titolo;
}

/// Titolo della voce Dashlane da cui arriva la password; `null` se non c'e' o se il vault e' chiuso.
String? voceCollegata(RiferimentoVault rif) {
  try {
    if (!statoVault(archivio: rif.archivio).aperto) return null;
    for (final v in vociVault(archivio: rif.archivio)) {
      if (v.passphrase) continue;
      final sua = rif.profilo.isEmpty
          ? v.ambito == 'sessione' && v.id == rif.sessione
          : v.ambito == 'profilo' && v.nome == rif.profilo;
      if (sua) return v.esterno;
    }
  } catch (_) {
    // E' solo un'informazione in piu': la connessione dira' cosa non va.
  }
  return null;
}

/// Collega la password di questa connessione a una voce di Dashlane. Falso se l'utente rinuncia.
Future<bool> collegaConnessione(BuildContext context, DatiConnessione d, String? archivio) async {
  final rif = riferimento(d, archivio, passphrase: false);
  final voce = await _scegliVoce(context, archivio, rif.profilo.isEmpty ? d.nome : rif.profilo);
  if (voce == null || !context.mounted) return false;
  final approvati = await hostDaApprovare(context, d, rif);
  // Nel frattempo il timer puo' aver chiuso il vault.
  if (approvati == null || !context.mounted || !await apriVault(context, archivio)) return false;
  collegaDashlane(rif: rif, voce: voce.id, titolo: voce.titolo, approvati: approvati);
  vaultCambiato.value++;
  return true;
}

/// Come [collegaConnessione], dall'elenco dei profili: nessun host e' ancora in gioco.
Future<bool> collegaProfilo(BuildContext context, String profilo, String? archivio) async {
  final voce = await _scegliVoce(context, archivio, profilo);
  if (voce == null || !context.mounted) return false;
  final host = hostDelProfilo(archivio: archivio, profilo: profilo);
  final tutti =
      host.isNotEmpty &&
      await chiediAltriHost(
        context,
        host,
        titolo: 'Approvare gli host del profilo?',
        testo:
            'Sono gli host che usano «$profilo». Se non li approvi ora, per ognuno arriverà una conferma '
            'alla prima connessione.',
        rifiuto: 'Non ora',
      );
  if (!context.mounted || !await apriVault(context, archivio)) return false;
  collegaDashlane(
    rif: RiferimentoVault(archivio: archivio, profilo: profilo, sessione: ''),
    voce: voce.id,
    titolo: voce.titolo,
    approvati: tutti ? host : const [],
  );
  vaultCambiato.value++;
  return true;
}

Future<VoceDashlane?> _scegliVoce(BuildContext context, String? archivio, String per) async {
  // Il collegamento si salva nel vault: senza, non c'e' dove metterlo.
  if (!await apriVault(context, archivio) || !context.mounted) return null;
  return showDialog<VoceDashlane>(
    context: context,
    builder: (_) => _ScegliVoce(archivio: archivio, per: per),
  );
}

/// La nota con la chiave SSH, scelta da un elenco. Qui passano solo identificativo e titolo.
class CampoNota extends StatelessWidget {
  const CampoNota({
    super.key,
    required this.prefisso,
    required this.nota,
    required this.archivio,
    required this.onScelta,
    this.avviso,
  });

  /// Prefisso delle chiavi dei widget: `cred` o `profilo`.
  final String prefisso;

  /// Come la ricorda il profilo, vuota se nessuna. Vedi [titoloNota].
  final String nota;
  final String? archivio;
  final ValueChanged<String> onScelta;
  final String? avviso;

  Future<void> _scegli(BuildContext context) async {
    // Senza il vault aperto da Dashlane non si legge nulla.
    if (!await apriVault(context, archivio) || !context.mounted) return;
    final v = await showDialog<VoceDashlane>(
      context: context,
      builder: (_) => _ScegliVoce(archivio: archivio, note: true),
    );
    if (v != null) onScelta('${v.id} ${v.titolo}'.trim());
  }

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(
      labelText: 'Nota di Dashlane con la chiave',
      helperText: 'La chiave si legge a ogni connessione e resta solo in memoria.',
      helperMaxLines: 2,
      errorText: avviso,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            nota.isEmpty ? 'Nessuna nota scelta' : titoloNota(nota),
            key: Key('$prefisso:nota'),
            overflow: TextOverflow.ellipsis,
            style: nota.isEmpty ? const TextStyle(color: Osf.tenue) : null,
          ),
        ),
        TextButton(
          key: Key('$prefisso:scegli-nota'),
          onPressed: () => _scegli(context),
          child: Text(nota.isEmpty ? 'Scegli...' : 'Cambia...'),
        ),
      ],
    ),
  );
}

/// Scarica e installa `dcli`, con avanzamento e «Annulla». Vero se riesce; falso se l'utente annulla.
class InstallaDcli extends StatefulWidget {
  const InstallaDcli({
    super.key,
    required this.archivio,
    required this.testo,
    required this.fatto,
    required this.errore,
    this.inCorso,
  });
  final String? archivio;
  final String testo;
  final VoidCallback fatto;
  final ValueChanged<Object> errore;
  final ValueChanged<bool>? inCorso;

  @override
  State<InstallaDcli> createState() => _InstallaDcliState();
}

class _InstallaDcliState extends State<InstallaDcli> {
  /// `null` se fermo.
  double? _avanzamento;
  bool _annullato = false;
  StreamSubscription<double>? _ascolto;

  @override
  void dispose() {
    // Chiudere la finestra a meta' equivale ad annullare: si installa solo cio' che si vede.
    if (_avanzamento != null) annullaDcli();
    _ascolto?.cancel();
    super.dispose();
  }

  void _avvia() {
    setState(() {
      _avanzamento = 0;
      _annullato = false;
    });
    widget.inCorso?.call(true);
    Object? problema;
    _ascolto = installaDcli(archivio: widget.archivio).listen(
      (f) => setState(() => _avanzamento = f),
      onError: (Object e) => problema = e,
      onDone: () {
        if (!mounted) return;
        setState(() => _avanzamento = null);
        widget.inCorso?.call(false);
        if (problema case final e?) {
          if (!_annullato) widget.errore(e);
        } else {
          widget.fatto();
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = _avanzamento;
    if (a == null) {
      return FilledButton(key: const Key('dashlane:installa'), onPressed: _avvia, child: Text(widget.testo));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 120, child: LinearProgressIndicator(value: a == 0 || a == 1 ? null : a)),
        const SizedBox(width: 10),
        Text(a == 1 ? 'Controllo la firma...' : 'Scarico, ${(a * 100).round()}%', style: _notaDcli),
        if (a < 1)
          TextButton(
            key: const Key('dashlane:annulla-installa'),
            onPressed: _annullato
                ? null
                : () {
                    setState(() => _annullato = true);
                    annullaDcli();
                  },
            child: const Text('Annulla'),
          ),
      ],
    );
  }
}

const _notaDcli = TextStyle(color: Osf.tenue, fontSize: 12);

/// Fa scegliere `dcli` a mano. Vero se la scelta e' cambiata.
Future<bool> _scegliAMano(String? archivio) async {
  final f = await openFile(confirmButtonText: 'Scegli');
  if (f == null) return false;
  await scegliDcli(archivio: archivio, percorso: f.path);
  return true;
}

/// Le build di sviluppo e le prove non contattano GitHub da sole. Sostituibile nelle prove.
bool controllaDcliDaSolo = kReleaseMode;

/// La versione nuova di un `dcli` installato dall'app; `null` se non c'e' o se non si puo' sapere.
Future<String?> dcliNuovo(String? archivio) async {
  try {
    return dcliDiOsf(archivio: archivio) ? await dcliDaAggiornare(archivio: archivio) : null;
  } catch (_) {
    return null;
  }
}

/// Strumenti › Vault › Dashlane: programma in uso, versione, installazione e accesso.
Future<void> gestisciDashlane(BuildContext context, String? archivio) => showDialog<void>(
  context: context,
  builder: (_) => _GestioneDashlane(archivio: archivio),
);

class _GestioneDashlane extends StatefulWidget {
  const _GestioneDashlane({required this.archivio});
  final String? archivio;

  @override
  State<_GestioneDashlane> createState() => _GestioneDashlaneState();
}

class _GestioneDashlaneState extends State<_GestioneDashlane> {
  ProgrammaDashlane? _programma;
  StatoDashlane? _stato;

  /// Versione piu' recente; `null` se non c'e' o se non si e' potuto sapere.
  String? _nuova;
  String? _errore;

  /// Quello indicato a mano prima dell'installazione: il file non serve piu'.
  String? _diPrima;
  bool _inCorso = true;
  bool _installa = false;

  @override
  void initState() {
    super.initState();
    _leggi();
  }

  Future<void> _leggi() async {
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      _programma = await programmaDashlane(archivio: widget.archivio);
      _stato = await statoDashlane(archivio: widget.archivio);
    } catch (e) {
      _errore = testoErrore(e);
    }
    if (!mounted) return;
    setState(() => _inCorso = false);
    if (_programma == null || !dcliInstallabile()) return;
    try {
      final nuova = await dcliDaAggiornare(archivio: widget.archivio);
      if (mounted) setState(() => _nuova = nuova);
    } catch (_) {
      // Senza rete il resto della finestra serve lo stesso.
    }
  }

  void _fallito(Object e) {
    if (mounted) setState(() => _errore = testoErrore(e));
  }

  Future<void> _azione(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      _fallito(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _programma;
    final mio = p?.diOsf ?? false;
    final testoInstalla = switch (p) {
      null => 'Installa dcli',
      _ when mio => _nuova == null ? null : 'Aggiorna alla $_nuova',
      _ => 'Installa dcli in OSF',
    };
    return FinestraRidimensionabile(
      chiave: 'dashlane-gestione',
      larghezza: 560,
      altezza: 380,
      larghezzaMin: 420,
      altezzaMin: 300,
      titolo: const Text('Dashlane'),
      contenuto: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            if (_inCorso)
              const Text('Leggo lo stato di dcli...', style: _notaDcli)
            else ...[
              Text(
                p == null
                    ? 'dcli, il programma da riga di comando di Dashlane, non è installato.'
                    : 'dcli ${p.versione.isEmpty ? 'di versione sconosciuta' : p.versione}, '
                          '${mio ? 'installato da OSF' : 'indicato a mano o trovato nel sistema'}',
                key: const Key('dashlane:programma'),
              ),
              if (p != null)
                SelectableText(
                  p.percorso,
                  key: const Key('dashlane:percorso'),
                  style: const TextStyle(fontFamily: Osf.mono, fontSize: 12, color: Osf.attenuato),
                ),
              const SizedBox(height: 8),
              if (p != null)
                Text(
                  switch (_stato) {
                    StatoDashlane.pronto => 'Dashlane è aperto.',
                    StatoDashlane.bloccato => 'Dashlane è bloccato: apri dcli per sbloccarlo.',
                    StatoDashlane.senzaAccesso => 'Manca il primo accesso: apri dcli per farlo.',
                    _ => 'Stato di Dashlane non disponibile.',
                  },
                  key: const Key('dashlane:stato'),
                  style: const TextStyle(fontSize: 13),
                ),
              if (_nuova case final n? when p != null && !mio)
                Text('È disponibile la $n.', style: const TextStyle(fontSize: 13)),
              if (_diPrima case final f?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText(
                    'Accesso e collegamenti sono rimasti. Il file di prima non serve più, puoi eliminarlo: $f',
                    key: const Key('dashlane:di-prima'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              if (_errore case final e?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText(
                    e,
                    key: const Key('dashlane:errore'),
                    style: const TextStyle(color: Osf.errore, fontSize: 13),
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (testoInstalla != null && dcliInstallabile())
                    InstallaDcli(
                      archivio: widget.archivio,
                      testo: testoInstalla,
                      errore: _fallito,
                      inCorso: (v) => setState(() {
                        _installa = v;
                        if (v) _errore = null;
                      }),
                      fatto: () {
                        if (p != null && !mio) _diPrima = p.percorso;
                        _nuova = null;
                        _leggi();
                      },
                    ),
                  if (p != null && _stato != StatoDashlane.pronto && !_installa)
                    OutlinedButton(
                      key: const Key('dashlane:apri-dcli'),
                      onPressed: () => _azione(() => apriDcli(archivio: widget.archivio)),
                      child: const Text('Apri dcli'),
                    ),
                  if (!_installa)
                    OutlinedButton(
                      key: const Key('dashlane:scegli-dcli'),
                      onPressed: () => _azione(() async {
                        if (await _scegliAMano(widget.archivio) && mounted) await _leggi();
                      }),
                      child: const Text('Scegli dcli...'),
                    ),
                  if (!_installa)
                    OutlinedButton(
                      key: const Key('dashlane:riprova'),
                      onPressed: _leggi,
                      child: const Text('Ricontrolla'),
                    ),
                ],
              ),
              if (testoInstalla != null && dcliInstallabile())
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(_cosaFaInstalla, style: _notaDcli),
                ),
            ],
          ],
        ),
      ),
      azioni: [
        TextButton(
          key: const Key('dashlane:chiudi'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Chiudi'),
        ),
      ],
    );
  }
}

const _cosaFaInstalla =
    'Scarica circa 100 MB da $_dove. Prima di usare il file OSF ne controlla l\'impronta e la firma di '
    'Dashlane USA, Inc.; se non tornano lo scarta.';

/// Cosa non va in Dashlane e come rimediare, senza mai chiedere qui la sua password principale.
class _Rimedio extends StatelessWidget {
  const _Rimedio({required this.stato, required this.archivio, required this.riprova, required this.errore});

  final StatoDashlane stato;
  final String? archivio;
  final VoidCallback riprova;
  final ValueChanged<Object> errore;

  Future<void> _scegli() async {
    try {
      if (await _scegliAMano(archivio)) riprova();
    } catch (e) {
      errore(e);
    }
  }

  Future<void> _apri() async {
    try {
      await apriDcli(archivio: archivio);
    } catch (e) {
      errore(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final manca = stato == StatoDashlane.mancante;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SelectableText(
          switch (stato) {
            StatoDashlane.mancante =>
              dcliInstallabile()
                  ? 'Serve dcli, il programma da riga di comando di Dashlane. $_cosaFaInstalla'
                  : 'Serve dcli, il programma da riga di comando di Dashlane. Scaricalo da $_dove e indicalo qui.',
            StatoDashlane.senzaAccesso =>
              'dcli non ha ancora fatto l\'accesso. Aprilo: chiede email, codice di verifica e password '
                  'principale di Dashlane. Quando ha finito, premi Riprova.',
            _ =>
              'Dashlane è bloccato. Apri dcli e scrivi lì la password principale di Dashlane, poi premi '
                  'Riprova.',
          },
          key: Key('dashlane:${stato.name}'),
          style: const TextStyle(fontSize: 13),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (manca && dcliInstallabile())
              InstallaDcli(archivio: archivio, testo: 'Installa dcli', fatto: riprova, errore: errore),
            if (manca)
              OutlinedButton(
                key: const Key('dashlane:scegli-dcli'),
                onPressed: _scegli,
                child: const Text('Scegli dcli...'),
              )
            else
              OutlinedButton(key: const Key('dashlane:apri-dcli'), onPressed: _apri, child: const Text('Apri dcli')),
            OutlinedButton(key: const Key('dashlane:riprova'), onPressed: riprova, child: const Text('Riprova')),
          ],
        ),
      ],
    );
  }
}

class _ScegliVoce extends StatefulWidget {
  const _ScegliVoce({required this.archivio, this.per = '', this.note = false});
  final String? archivio;

  /// Profilo o sessione da collegare.
  final String per;

  /// Vero per le note con una chiave SSH: sono poche e si elencano tutte, senza cercare.
  final bool note;

  @override
  State<_ScegliVoce> createState() => _ScegliVoceState();
}

class _ScegliVoceState extends State<_ScegliVoce> {
  final _cercato = TextEditingController();
  StatoDashlane? _stato;
  List<VoceDashlane>? _voci;
  String? _errore;
  bool _inCorso = false;

  @override
  void initState() {
    super.initState();
    _controlla();
  }

  @override
  void dispose() {
    _cercato.dispose();
    super.dispose();
  }

  /// dcli impiega qualche secondo: intanto i pulsanti sono spenti.
  Future<void> _esegui(Future<void> Function() f) async {
    if (_inCorso) return;
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      await f();
    } catch (e) {
      _errore = testoErrore(e);
      // Bloccato o tolto nel frattempo: si torna al rimedio.
      try {
        _stato = await statoDashlane(archivio: widget.archivio);
      } catch (_) {
        // Resta l'errore di prima.
      }
    }
    if (mounted) setState(() => _inCorso = false);
  }

  Future<void> _controlla() => _esegui(() async {
    _stato = await statoDashlane(archivio: widget.archivio);
    if (widget.note && _stato == StatoDashlane.pronto) await _leggi();
  });

  Future<void> _leggi() async => _voci = widget.note
      ? await noteConChiave(archivio: widget.archivio)
      : await cercaInDashlane(archivio: widget.archivio, cercato: _cercato.text);

  Future<void> _cerca() => _esegui(() {
    _voci = null;
    return _leggi();
  });

  Future<void> _aggiorna() => _esegui(() async {
    await sincronizzaDashlane(archivio: widget.archivio);
    if (widget.note || _cercato.text.trim().length >= minimoRicercaDashlane()) await _leggi();
  });

  Widget _elenco() {
    final voci = _voci;
    if (_inCorso) return const Center(child: Text('Dashlane risponde in qualche secondo...', style: _nota));
    // Lettura non riuscita: il motivo e' sopra.
    if (voci == null && widget.note) return const SizedBox.shrink();
    if (voci == null) return const Center(child: Text('Cerca per titolo, indirizzo o utente', style: _nota));
    if (voci.isEmpty && widget.note) {
      return const Center(
        child: Text(
          'Nessuna nota sicura contiene una chiave privata.\n'
          'In Dashlane crea una nota con tutto il testo del file della chiave, comprese le righe BEGIN ed END, '
          'poi premi «Aggiorna».',
          key: Key('dashlane:nessuna-nota'),
          textAlign: TextAlign.center,
          style: _nota,
        ),
      );
    }
    if (voci.isEmpty) {
      return const Center(child: Text('Nessuna voce. Se è nuova, premi «Aggiorna».', style: _nota));
    }
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        children: [
          for (final v in voci)
            ListTile(
              key: Key('dashlane-voce:${v.id}'),
              dense: true,
              leading: Icon(widget.note ? Icons.key : Icons.password, size: 18),
              title: Text(v.titolo.isEmpty ? 'Senza titolo' : v.titolo),
              subtitle: widget.note
                  ? null
                  : Text(
                      [v.utente, v.url].where((t) => t.isNotEmpty).join(' · '),
                      overflow: TextOverflow.ellipsis,
                      style: _nota,
                    ),
              onTap: () => Navigator.pop(context, v),
            ),
        ],
      ),
    );
  }

  static const _nota = TextStyle(color: Osf.tenue, fontSize: 12);

  @override
  Widget build(BuildContext context) {
    final pronto = _stato == StatoDashlane.pronto;
    return FinestraRidimensionabile(
      chiave: 'dashlane-voce',
      larghezza: 560,
      altezza: 460,
      larghezzaMin: 400,
      altezzaMin: 300,
      titolo: Text(widget.note ? 'Chiave SSH da Dashlane' : 'Password di ${widget.per} da Dashlane'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text(
            widget.note
                ? 'Scegli la nota sicura che contiene la chiave privata. Qui compaiono solo le note con una chiave, '
                      'e di queste solo il titolo.'
                : 'Scegli la voce: da ora la password si legge da lì a ogni connessione e non viene copiata. '
                      'Sostituisce quella eventualmente salvata nel vault.',
            style: _nota,
          ),
          const SizedBox(height: 8),
          if (_errore case final e?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                e,
                key: const Key('dashlane:errore'),
                style: const TextStyle(color: Osf.errore),
              ),
            ),
          if (_stato case final s? when !pronto && !_inCorso)
            _Rimedio(
              stato: s,
              archivio: widget.archivio,
              riprova: _controlla,
              errore: (e) => mounted ? setState(() => _errore = testoErrore(e)) : null,
            ),
          if (pronto && !widget.note)
            TextField(
              key: const Key('dashlane:cerca'),
              controller: _cercato,
              autofocus: true,
              onSubmitted: (_) => _cerca(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 18),
                labelText: 'Cerca in Dashlane',
                suffixIcon: IconButton(
                  key: const Key('dashlane:avvia-ricerca'),
                  tooltip: 'Cerca',
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  onPressed: _inCorso ? null : _cerca,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Expanded(child: pronto || _inCorso ? _elenco() : const SizedBox.shrink()),
        ],
      ),
      azioni: [
        if (pronto)
          TextButton(
            key: const Key('dashlane:aggiorna'),
            onPressed: _inCorso ? null : _aggiorna,
            child: const Text('Aggiorna'),
          ),
        TextButton(
          key: const Key('dashlane:annulla'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
      ],
    );
  }
}

/// Dopo un tentativo con Dashlane non riuscito: scarica le modifiche e riprova, oppure dice cosa fare.
class RiprovaDashlane extends StatefulWidget {
  const RiprovaDashlane({
    super.key,
    required this.voce,
    required this.archivio,
    required this.riprova,
    this.nota = false,
  });

  /// Titolo della voce, o con `nota` della nota che contiene la chiave.
  final String voce;
  final bool nota;
  final String? archivio;
  final VoidCallback riprova;

  @override
  State<RiprovaDashlane> createState() => _RiprovaDashlaneState();
}

class _RiprovaDashlaneState extends State<RiprovaDashlane> {
  StatoDashlane? _stato;
  String? _errore;
  bool _inCorso = false;

  Future<void> _aggiorna() async {
    setState(() {
      _inCorso = true;
      _errore = null;
    });
    try {
      await sincronizzaDashlane(archivio: widget.archivio);
      if (mounted) widget.riprova();
      return;
    } catch (e) {
      _errore = testoErrore(e);
      try {
        _stato = await statoDashlane(archivio: widget.archivio);
        // Il rimedio dice gia' tutto.
        if (_stato != StatoDashlane.pronto) _errore = null;
      } catch (_) {
        // Resta l'errore di prima.
      }
    }
    if (mounted) setState(() => _inCorso = false);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.nota
              ? 'La chiave arriva da Dashlane, nota «${widget.voce}».'
              : 'La password arriva da Dashlane, voce «${widget.voce}». Qui puoi scriverla a mano per questa volta.',
          key: const Key('cred:da-dashlane'),
          style: const TextStyle(color: Osf.attenuato, fontSize: 12),
        ),
        if (_errore case final e?)
          Text(
            e,
            key: const Key('cred:dashlane-errore'),
            style: const TextStyle(color: Osf.errore, fontSize: 12),
          ),
        const SizedBox(height: 4),
        if (_stato case final s? when s != StatoDashlane.pronto && !_inCorso)
          _Rimedio(
            stato: s,
            archivio: widget.archivio,
            riprova: _aggiorna,
            errore: (e) => mounted ? setState(() => _errore = testoErrore(e)) : null,
          )
        else
          OutlinedButton(
            key: const Key('cred:dashlane-riprova'),
            onPressed: _inCorso ? null : _aggiorna,
            child: Text(_inCorso ? 'Aggiorno Dashlane...' : 'Aggiorna da Dashlane e riprova'),
          ),
      ],
    );
  }
}
