// Passi dopo il login (R10): sezione nelle proprietà, editor della lista, risposte segrete da
// preparare prima di connettersi e striscia di avanzamento sopra il terminale.
// Le risposte digitate si passano a Rust o al vault; quelle salvate non arrivano mai qui.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/anteprima.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/src/rust/api/passi.dart';
import 'package:osf_app/src/rust/api/terminale.dart';
import 'package:osf_app/src/rust/api/vault.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

/// Una riga leggibile per un passo. Per i segreti dice solo da dove arrivano.
String descriviPasso(PassoLogin p) {
  final invia = switch (p) {
    PassoLogin(segreto: true, dalProfilo: true) => 'password del profilo',
    PassoLogin(segreto: true) => 'risposta segreta',
    PassoLogin(testo: '') => 'Invio',
    _ => p.testo.replaceAll('\n', '⏎'),
  };
  final attesa = p.attendi.trim().isEmpty ? '' : 'attendi «${p.attendi.trim()}», ';
  return '${attesa}invia $invia${p.conferma ? ' (con conferma)' : ''}';
}

/// Riga del pannello proprietà con la lista effettiva e la sua origine.
class SezionePassi extends StatelessWidget {
  const SezionePassi({super.key, required this.archivio, required this.voce, required this.onModifica});

  final Archivio archivio;
  final VoceAlbero voce;
  final VoidCallback onModifica;

  @override
  Widget build(BuildContext context) {
    final PassiNodo n;
    try {
      n = archivio.passi(percorso: voce.percorso);
    } catch (e) {
      return Padding(padding: const EdgeInsets.all(12), child: Text(testoErrore(e)));
    }
    final nonApplicabile = n.origine == 'non applicabile';
    final (String etichetta, Color colore, Color sfondo) = switch (n) {
      _ when nonApplicabile => ('non applicabile', Osf.tenue, Osf.rialzato),
      PassiNodo(locale: true, passi: []) => ('disattivati qui', Osf.verde, Osf.verdeSfondo),
      PassiNodo(locale: true) => ('locale', Osf.verde, Osf.verdeSfondo),
      _ when n.origine == 'predefinito' => ('predefinito', Osf.attenuato, Osf.rialzato),
      _ => ('da ${n.origine}', Osf.accento, Osf.bluSfondo),
    };
    return Container(
      key: Key('prop:${voce.percorso}:passi'),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Osf.bordo)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('passi dopo il login', style: TextStyle(fontSize: 11.5, color: Osf.tenue)),
                const SizedBox(height: 2),
                if (n.passi.isEmpty)
                  Text('—', style: TextStyle(fontSize: 12.5, color: nonApplicabile ? Osf.tenue : Osf.testo)),
                for (final (i, p) in n.passi.indexed)
                  Text(
                    '${i + 1}. ${descriviPasso(p)}',
                    key: Key('passo:${voce.percorso}:${i + 1}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: Osf.mono, fontSize: 12),
                  ),
                const SizedBox(height: 4),
                Etichetta(etichetta, key: Key('origine:${voce.percorso}:passi'), colore: colore, sfondo: sfondo),
              ],
            ),
          ),
          if (!nonApplicabile)
            IconButton(
              key: const Key('modifica:passi'),
              iconSize: 16,
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Modifica con anteprima',
              onPressed: onModifica,
            ),
        ],
      ),
    );
  }
}

/// Editor, anteprima e salvataggio. Vero se l'albero è cambiato.
Future<bool> modificaPassi(
  BuildContext context,
  Archivio archivio,
  VoceAlbero voce, {
  required String? percorsoArchivio,
}) async {
  void avvisa(String testo) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  final PassiNodo attuale;
  try {
    attuale = archivio.passi(percorso: voce.percorso);
  } catch (e) {
    avvisa(testoErrore(e));
    return false;
  }
  final scelta = await showDialog<_ListaScelta>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _EditorPassi(voce: voce, attuale: attuale, archivio: percorsoArchivio),
  );
  if (scelta == null || !context.mounted) return false;
  final portata = await chiediPortata(
    context,
    calcola: (portata) => archivio.anteprimaPassi(
      percorso: voce.percorso,
      modo: scelta.modo,
      passi: scelta.passi,
      timeout: scelta.timeout,
      portata: portata,
    ),
    conta: voce.cartella ? () => archivio.conteggiPassi(percorso: voce.percorso) : null,
  );
  if (portata == null || !context.mounted) return false;
  try {
    archivio.applicaPassi(
      percorso: voce.percorso,
      modo: scelta.modo,
      passi: scelta.passi,
      timeout: scelta.timeout,
      portata: portata,
    );
    archivio.salvaLocale(percorso: percorsoArchivio);
  } catch (e) {
    avvisa(testoErrore(e));
    return true;
  }
  if (scelta.risposte.isNotEmpty) {
    try {
      final salvate = await _salvaRisposte(context, percorsoArchivio, scelta.risposte);
      avvisa(
        salvate
            ? 'Passi salvati, risposte nel vault'
            : 'Passi salvati. Le risposte non sono nel vault: verranno chieste alla connessione.',
      );
    } catch (e) {
      avvisa('Passi salvati, risposte no: ${testoErrore(e)}');
    }
  }
  return true;
}

/// Salva le risposte scritte nell'editor e fa approvare insieme gli host che eseguono la lista.
Future<bool> _salvaRisposte(BuildContext context, String? archivio, List<RispostaPasso> risposte) async {
  if (!await apriVault(context, archivio) || !context.mounted) return false;
  final host = hostDeiPassi(archivio: archivio, passi: [for (final r in risposte) r.passo]);
  final approva =
      host.isNotEmpty &&
      await chiediAltriHost(
        context,
        host,
        titolo: 'Inviare le risposte a ${host.length == 1 ? 'questo host' : 'questi ${host.length} host'}?',
        testo:
            'Sono gli host che eseguono questa lista. Se non li approvi ora, per ognuno arriverà una '
            'conferma alla prima connessione. Un host aggiunto dopo chiederà sempre conferma.',
        rifiuto: 'Non ora',
      );
  if (!context.mounted || !await apriVault(context, archivio)) return false;
  for (final r in risposte) {
    salvaRisposta(archivio: archivio, risposta: r, approvati: approva ? host : const []);
  }
  vaultCambiato.value++;
  return true;
}

class _ListaScelta {
  const _ListaScelta(this.modo, this.passi, this.timeout, this.risposte);
  final ModoPassi modo;
  final List<PassoLogin> passi;
  final int timeout;

  /// Risposte segrete scritte nell'editor, per il vault.
  final List<RispostaPasso> risposte;
}

enum _Tipo {
  testo('Testo'),
  segreto('Risposta segreta'),
  profilo('Password del profilo');

  const _Tipo(this.nome);
  final String nome;
}

/// Un passo in modifica.
class _Riga {
  _Riga(PassoLogin p)
    : id = p.id,
      attendi = TextEditingController(text: p.attendi),
      testo = TextEditingController(text: p.testo),
      tipo = !p.segreto ? _Tipo.testo : (p.dalProfilo ? _Tipo.profilo : _Tipo.segreto),
      conferma = p.conferma,
      aCapo = p.aCapo;

  _Riga.nuova()
    : this(
        PassoLogin(
          id: nuovoIdPasso(),
          attendi: '',
          testo: '',
          segreto: false,
          dalProfilo: false,
          conferma: false,
          aCapo: true,
        ),
      );

  /// Copia con un identificatore proprio: la risposta segreta non si eredita e va riscritta.
  _Riga.copia(PassoLogin p)
    : this(
        PassoLogin(
          id: nuovoIdPasso(),
          attendi: p.attendi,
          testo: p.testo,
          segreto: p.segreto,
          dalProfilo: p.dalProfilo,
          conferma: p.conferma,
          aCapo: p.aCapo,
        ),
      );

  final String id;
  final TextEditingController attendi;
  final TextEditingController testo;
  final risposta = TextEditingController();
  _Tipo tipo;
  bool conferma;
  bool aCapo;

  PassoLogin get passo => PassoLogin(
    id: id,
    attendi: attendi.text,
    testo: tipo == _Tipo.testo ? testo.text : '',
    segreto: tipo != _Tipo.testo,
    dalProfilo: tipo == _Tipo.profilo,
    conferma: tipo != _Tipo.testo && conferma,
    aCapo: aCapo,
  );

  void chiudi() {
    attendi.dispose();
    testo.dispose();
    risposta.dispose();
  }
}

class _EditorPassi extends StatefulWidget {
  const _EditorPassi({required this.voce, required this.attuale, required this.archivio});

  final VoceAlbero voce;
  final PassiNodo attuale;
  final String? archivio;

  @override
  State<_EditorPassi> createState() => _EditorPassiState();
}

class _EditorPassiState extends State<_EditorPassi> {
  late ModoPassi _modo;
  final _righe = <_Riga>[];

  /// Righe tolte: i loro campi si chiudono con la finestra.
  final _tolte = <_Riga>[];
  late final _timeout = TextEditingController(text: '${widget.attuale.timeout}');

  /// Segreti dopo un salto già segnalati: la conferma si accende una volta sola, poi decide l'utente.
  Set<String> _segnalati = {};
  Set<String> _salvate = {};
  bool _vaultAperto = false;

  @override
  void initState() {
    super.initState();
    final a = widget.attuale;
    _modo = !a.locale ? ModoPassi.eredita : (a.passi.isEmpty ? ModoPassi.disattiva : ModoPassi.propria);
    if (_modo == ModoPassi.propria) _righe.addAll(a.passi.map(_Riga.new));
    _segnalati = _dopoUnSalto();
    try {
      _vaultAperto = statoVault(archivio: widget.archivio).aperto;
      _salvate = risposteSalvate(archivio: widget.archivio, passi: [for (final r in _righe) r.id]).toSet();
    } catch (_) {
      // Un vault illeggibile non impedisce di modificare i passi.
    }
  }

  @override
  void dispose() {
    for (final r in [..._righe, ..._tolte]) {
      r.chiudi();
    }
    _timeout.dispose();
    super.dispose();
  }

  List<PassoLogin> get _passi => [for (final r in _righe) r.passo];

  Set<String> _dopoUnSalto() => {for (final i in segretiDopoUnSalto(passi: _passi)) _righe[i].id};

  /// Dopo ogni modifica: un segreto che ora segue un salto chiede conferma, finché l'utente non la spegne.
  void _cambia([VoidCallback? f]) => setState(() {
    f?.call();
    final ora = _dopoUnSalto();
    for (final r in _righe) {
      if (ora.contains(r.id) && !_segnalati.contains(r.id)) r.conferma = true;
    }
    _segnalati = ora;
  });

  String? _problema() {
    if (_modo != ModoPassi.propria) return null;
    final secondi = int.tryParse(_timeout.text.trim());
    if (secondi == null) return 'I secondi di attesa devono essere un numero';
    return controllaPassi(passi: _passi, timeout: secondi);
  }

  void _anteprima() {
    if (_problema() != null) return;
    final propria = _modo == ModoPassi.propria;
    Navigator.pop(
      context,
      _ListaScelta(
        _modo,
        propria ? _passi : const [],
        propria ? int.parse(_timeout.text.trim()) : widget.attuale.timeout,
        [
          if (propria)
            for (final r in _righe)
              if (r.tipo == _Tipo.segreto && r.risposta.text.isNotEmpty)
                RispostaPasso(passo: r.id, valore: r.risposta.text),
        ],
      ),
    );
  }

  void _sposta(int i, int di) => _cambia(() => _righe.insert(i + di, _righe.removeAt(i)));

  Widget _avviso(String testo, {Key? key}) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.warning_amber, size: 15, color: Osf.sovrascritto),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            testo,
            key: key,
            style: const TextStyle(fontSize: 12, color: Osf.sovrascritto),
          ),
        ),
      ],
    ),
  );

  Widget _casella(String testo, Key key, bool valore, ValueChanged<bool> cambia) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Checkbox(key: key, value: valore, onChanged: (v) => _cambia(() => cambia(v ?? false))),
      GestureDetector(
        onTap: () => _cambia(() => cambia(!valore)),
        child: Text(testo, style: const TextStyle(fontSize: 13)),
      ),
    ],
  );

  Widget _campoInvia(int n, _Riga r) => switch (r.tipo) {
    _Tipo.testo => TextField(
      key: Key('passi:$n:testo'),
      controller: r.testo,
      minLines: 1,
      maxLines: 4,
      onChanged: (_) => _cambia(),
      style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
      decoration: const InputDecoration(labelText: 'Invia'),
    ),
    _Tipo.segreto => CampoTesto(
      key: Key('passi:$n:risposta'),
      controller: r.risposta,
      segreto: true,
      decoration: InputDecoration(
        labelText: 'Risposta, va nel vault',
        helperText: _salvate.contains(r.id)
            ? 'Già nel vault: vuoto per tenerla'
            : _vaultAperto
            ? 'Vuoto: verrà chiesta alla connessione'
            : 'Vuoto: vale quella salvata, o verrà chiesta alla connessione',
      ),
    ),
    _Tipo.profilo => const Padding(
      padding: EdgeInsets.symmetric(vertical: 9),
      child: Text('La password del profilo di autenticazione della sessione', style: TextStyle(color: Osf.attenuato)),
    ),
  };

  Widget _scheda(int i) {
    final (r, n) = (_righe[i], i + 1);
    return Container(
      key: ValueKey(r.id),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: Osf.rialzato,
        border: Border.all(color: Osf.bordoForte),
        borderRadius: BorderRadius.circular(Osf.raggio),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Passo $n', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              ),
              IconButton(
                key: Key('passi:$n:su'),
                tooltip: 'Sposta su',
                iconSize: 16,
                icon: const Icon(Icons.arrow_upward),
                onPressed: i == 0 ? null : () => _sposta(i, -1),
              ),
              IconButton(
                key: Key('passi:$n:giu'),
                tooltip: 'Sposta giù',
                iconSize: 16,
                icon: const Icon(Icons.arrow_downward),
                onPressed: n == _righe.length ? null : () => _sposta(i, 1),
              ),
              IconButton(
                key: Key('passi:$n:togli'),
                tooltip: 'Togli',
                iconSize: 16,
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _cambia(() => _tolte.add(_righe.removeAt(i))),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: Key('passi:$n:attendi'),
                  controller: r.attendi,
                  onChanged: (_) => _cambia(),
                  style: const TextStyle(fontFamily: Osf.mono, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: 'Attendi',
                    helperText: r.tipo == _Tipo.testo ? 'Vuoto: quando l\'output è fermo' : 'Es. password for',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 190,
                child: DropdownButtonFormField<_Tipo>(
                  key: Key('passi:$n:tipo'),
                  initialValue: r.tipo,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  isExpanded: true,
                  items: [for (final t in _Tipo.values) DropdownMenuItem(value: t, child: Text(t.nome))],
                  onChanged: (t) => _cambia(() => r.tipo = t!),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _campoInvia(n, r),
          const SizedBox(height: 4),
          Wrap(
            spacing: 16,
            children: [
              _casella('Premi Invio alla fine', Key('passi:$n:invio'), r.aCapo, (v) => r.aCapo = v),
              if (r.tipo != _Tipo.testo)
                _casella(
                  'Chiedi conferma prima di inviare',
                  Key('passi:$n:conferma'),
                  r.conferma,
                  (v) => r.conferma = v,
                ),
            ],
          ),
          if (r.tipo == _Tipo.testo && r.testo.text.isNotEmpty && chiedeUnSegreto(attendi: r.attendi.text))
            _avviso(
              'Sembra una richiesta di password. Il testo resta in chiaro nell\'archivio: scegli «Risposta segreta».',
              key: Key('passi:$n:in-chiaro'),
            ),
          if (_segnalati.contains(r.id))
            _avviso(
              'Segue un ssh o un telnet: la risposta può finire su un host diverso da quello approvato.',
              key: Key('passi:$n:salto'),
            ),
        ],
      ),
    );
  }

  Widget _lista() {
    final ereditati = widget.attuale.locale ? const <PassoLogin>[] : widget.attuale.passi;
    return ListView(
      children: [
        Row(
          children: [
            SizedBox(
              width: 150,
              child: TextField(
                key: const Key('passi:timeout'),
                controller: _timeout,
                onChanged: (_) => _cambia(),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Secondi per passo'),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Se il testo atteso non arriva in tempo la sequenza si ferma e la sessione resta aperta.',
                style: TextStyle(fontSize: 12, color: Osf.tenue),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < _righe.length; i++) _scheda(i),
        Wrap(
          spacing: 10,
          children: [
            OutlinedButton.icon(
              key: const Key('passi:aggiungi'),
              onPressed: () => _cambia(() => _righe.add(_Riga.nuova())),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Aggiungi passo'),
            ),
            if (_righe.isEmpty && ereditati.isNotEmpty)
              OutlinedButton.icon(
                key: const Key('passi:copia'),
                onPressed: () => _cambia(() => _righe.addAll(ereditati.map(_Riga.copia))),
                icon: const Icon(Icons.copy, size: 16),
                label: Text('Parti da quelli ereditati (${ereditati.length})'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _spiega() {
    final a = widget.attuale;
    final ereditati = !a.locale && a.passi.isNotEmpty;
    return ListView(
      children: [
        Text(switch (_modo) {
          ModoPassi.disattiva => 'Nessun passo, anche se una cartella sopra ne ha.',
          _ when ereditati => 'Vale la lista di ${a.origine}:',
          _ when a.locale => 'Si toglie la lista propria: varrà quella della cartella più vicina che ne ha una.',
          _ => 'Nessuna cartella sopra ha una lista: dopo il login non parte nulla.',
        }),
        if (_modo == ModoPassi.eredita && ereditati)
          for (final (i, p) in a.passi.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${i + 1}. ${descriviPasso(p)}', style: const TextStyle(fontFamily: Osf.mono, fontSize: 12)),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final problema = _problema();
    return FinestraRidimensionabile(
      chiave: 'passi',
      larghezza: 640,
      altezza: 600,
      larghezzaMin: 460,
      altezzaMin: 360,
      titolo: Text('Passi dopo il login su ${widget.voce.percorso}'),
      contenuto: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          SegmentedButton<ModoPassi>(
            key: const Key('passi:modo'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ModoPassi.eredita, label: Text('Eredita')),
              ButtonSegment(value: ModoPassi.propria, label: Text('Lista propria')),
              ButtonSegment(value: ModoPassi.disattiva, label: Text('Nessun passo')),
            ],
            selected: {_modo},
            onSelectionChanged: (s) => _cambia(() => _modo = s.single),
          ),
          const SizedBox(height: 14),
          Expanded(child: _modo == ModoPassi.propria ? _lista() : _spiega()),
          if (problema != null && _righe.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                problema,
                key: const Key('passi:problema'),
                style: const TextStyle(color: Osf.errore, fontSize: 12),
              ),
            ),
        ],
      ),
      azioni: [
        TextButton(
          key: const Key('passi:annulla'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          key: const Key('passi:anteprima'),
          onPressed: problema == null ? _anteprima : null,
          child: const Text('Anteprima'),
        ),
      ],
    );
  }
}

/// I passi pronti per una connessione. Con `passi` nullo ci si connette senza eseguirli.
class PassiPreparati {
  PassiPreparati._(this._dati, this._archivio, this._risposte, this._daSalvare, this._dalLogin, {this.esegui = true});

  final DatiConnessione _dati;
  final String? _archivio;
  final bool esegui;
  final Map<String, String> _risposte;

  /// Risposte digitate con «Ricorda nel vault».
  final Set<String> _daSalvare;

  /// Passi che usano la password del profilo, se non è già nel vault: vale quella digitata al login.
  final Set<String> _dalLogin;

  /// `login`: le credenziali con cui ci si connette. La password vale per i passi solo se l'utente
  /// è quello del profilo.
  PassiConnessione? connessione([Credenziali? login]) {
    if (!esegui) return null;
    final stesso = login != null && login.metodo == 'password' && login.utente == _dati.utente;
    return PassiConnessione(
      archivio: _archivio,
      sessione: _dati.sessione,
      risposte: [
        for (final MapEntry(key: passo, value: valore) in _risposte.entries)
          RispostaPasso(passo: passo, valore: valore),
        if (stesso && login.password.isNotEmpty)
          for (final passo in _dalLogin) RispostaPasso(passo: passo, valore: login.password),
      ],
    );
  }

  /// Dopo una connessione riuscita salva le risposte da ricordare. Restituisce il messaggio da
  /// mostrare, `null` se non c'era nulla da salvare.
  Future<String?> salva(BuildContext context) async {
    final passi = _daSalvare.toList();
    _daSalvare.clear();
    if (passi.isEmpty) return null;
    if (!await apriVault(context, _archivio)) return 'Le risposte dei passi non sono state salvate nel vault.';
    final host = hostDi(_dati);
    for (final p in passi) {
      salvaRisposta(
        archivio: _archivio,
        sessione: _dati.sessione,
        risposta: RispostaPasso(passo: p, valore: _risposte[p]!),
        approvati: [host],
      );
    }
    vaultCambiato.value++;
    return 'Risposte dei passi salvate nel vault per questo host';
  }
}

/// Prima di connettersi: sblocca il vault se serve, fa approvare l'host e chiede le risposte che
/// mancano. Con `alLogin` la password del profilo la gestisce l'accesso stesso. `null` = annullato.
/// Con `daSola` non chiede nulla: lancia [ServeUtente].
Future<PassiPreparati?> preparaPassi(
  BuildContext context,
  DatiConnessione d, {
  required String? archivio,
  required bool alLogin,
  bool daSola = false,
}) async {
  final host = hostDi(d);
  PassiSessione leggi() => passiSessione(archivio: archivio, sessione: d.sessione, host: host);
  PassiPreparati pronti({
    Map<String, String> risposte = const {},
    Set<String> ricorda = const {},
    Set<String> dalLogin = const {},
    bool esegui = true,
  }) => PassiPreparati._(d, archivio, risposte, {...ricorda}, dalLogin, esegui: esegui);

  var stato = leggi();
  if (stato.totale == 0) return pronti(esegui: false);
  final conPassword = alLogin && d.metodo == 'password';
  Iterable<SegretoPasso> daVedere() => stato.segreti.where((s) => !(conPassword && s.dalProfilo));

  if (daSola && daVedere().any((s) => s.esito != EsitoVault.pronto)) {
    throw const ServeUtente('i passi dopo il login hanno bisogno di una risposta o del vault aperto');
  }
  if (daVedere().any((s) => s.esito == EsitoVault.chiuso)) {
    final uso = await chiediSblocco(context, archivio, conDigita: true);
    if (uso == UsoVault.annulla) return null;
    if (uso == UsoVault.usa) stato = leggi();
  }
  final daApprovare = [
    for (final s in daVedere())
      if (s.esito == EsitoVault.daApprovare) s,
  ];
  if (daApprovare.isNotEmpty) {
    if (!context.mounted) return null;
    final uso = await chiediApprovazione(
      context,
      host,
      'Le risposte ai passi dopo il login non sono ancora state approvate per questo host.',
    );
    if (uso == UsoVault.annulla) return null;
    if (uso == UsoVault.usa) {
      for (final s in daApprovare) {
        approvaRisposta(archivio: archivio, sessione: d.sessione, passo: s.id, host: host);
      }
      stato = leggi();
    }
  }
  final dalLogin = {
    for (final s in stato.segreti)
      if (conPassword && s.dalProfilo) s.id,
  };
  final mancano = [
    for (final s in daVedere())
      if (s.esito != EsitoVault.pronto) s,
  ];
  if (mancano.isEmpty) return pronti(dalLogin: dalLogin);
  if (!context.mounted) return null;
  final r = await showDialog<_Risposte>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ChiediRisposte(nome: d.nome, passi: mancano),
  );
  if (r == null) return null;
  return pronti(
    risposte: r.valori,
    ricorda: r.ricorda ? r.valori.keys.toSet() : const {},
    dalLogin: dalLogin,
    esegui: r.esegui,
  );
}

class _Risposte {
  const _Risposte({required this.esegui, this.valori = const {}, this.ricorda = false});
  final bool esegui;
  final Map<String, String> valori;
  final bool ricorda;
}

class _ChiediRisposte extends StatefulWidget {
  const _ChiediRisposte({required this.nome, required this.passi});
  final String nome;
  final List<SegretoPasso> passi;

  @override
  State<_ChiediRisposte> createState() => _ChiediRisposteState();
}

class _ChiediRisposteState extends State<_ChiediRisposte> {
  late final _campi = [for (final _ in widget.passi) TextEditingController()];
  bool _ricorda = false;

  @override
  void dispose() {
    for (final c in _campi) {
      c.dispose();
    }
    super.dispose();
  }

  void _continua() => Navigator.pop(
    context,
    _Risposte(
      esegui: true,
      ricorda: _ricorda,
      valori: {
        for (final (i, p) in widget.passi.indexed)
          if (_campi[i].text.isNotEmpty) p.id: _campi[i].text,
      },
    ),
  );

  @override
  Widget build(BuildContext context) => FinestraRidimensionabile(
    chiave: 'passi-risposte',
    larghezza: 520,
    altezza: 340,
    larghezzaMin: 460,
    altezzaMin: 260,
    titolo: Text('Risposte per i passi di ${widget.nome}'),
    contenuto: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: campiSpaziati([
          const Text(
            'Partono da sole davanti al testo atteso. Senza una risposta la sequenza si ferma a quel passo.',
            style: TextStyle(fontSize: 12, color: Osf.tenue),
          ),
          for (final (i, p) in widget.passi.indexed)
            CampoTesto(
              key: Key('risposta:${p.numero}'),
              controller: _campi[i],
              segreto: true,
              autofocus: i == 0,
              decoration: InputDecoration(
                labelText: 'Passo ${p.numero} · ${p.atteso}',
                helperText: p.dalProfilo ? 'Password del profilo' : null,
              ),
              onSubmitted: (_) => _continua(),
            ),
          CheckboxListTile(
            key: const Key('risposte:ricorda'),
            value: _ricorda,
            onChanged: (v) => setState(() => _ricorda = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Ricorda nel vault'),
          ),
        ]),
      ),
    ),
    azioni: [
      TextButton(
        key: const Key('risposte:annulla'),
        onPressed: () => Navigator.pop(context),
        child: const Text('Annulla'),
      ),
      TextButton(
        key: const Key('risposte:senza'),
        onPressed: () => Navigator.pop(context, const _Risposte(esegui: false)),
        child: const Text('Salta i passi'),
      ),
      FilledButton(key: const Key('risposte:continua'), onPressed: _continua, child: const Text('Continua')),
    ],
  );
}

/// La sequenza sta ancora lavorando.
bool passiInCorso(StatoPassi? s) => s != null && (s.fase == FasePassi.attesa || s.fase == FasePassi.conferma);

/// Avanzamento sopra il terminale. Sta nella riga dei pulsanti, così comparendo non ridimensiona
/// la shell mentre il motore ne legge il prompt.
class StrisciaPassi extends StatelessWidget {
  const StrisciaPassi({super.key, required this.stato, required this.onFerma, required this.onChiudi});

  final StatoPassi stato;
  final VoidCallback onFerma;
  final VoidCallback onChiudi;

  String get testo {
    final s = stato;
    final passo = 'Passo ${s.passo} di ${s.totale}';
    return switch (s.fase) {
      FasePassi.attesa => '$passo: attendo ${s.atteso.isEmpty ? 'che l\'output sia fermo' : '«${s.atteso}»'}',
      FasePassi.conferma => '$passo: Invio per inviare il segreto a «${s.atteso}», un altro tasto per fermare',
      FasePassi.finita => '',
      FasePassi.timeout =>
        '$passo: ${s.atteso.isEmpty ? 'l\'output non si è fermato' : '«${s.atteso}» non è arrivato'} '
            'in ${s.timeout} secondi. Sequenza ferma.',
      FasePassi.fermatiDaUtente => '$passo: sequenza fermata da te',
      FasePassi.senzaRisposta => '$passo: risposta mancante, vault bloccato o host non approvato. Sequenza ferma.',
      FasePassi.promptCambiato => '$passo: il prompt è cambiato, segreto non inviato. Sequenza ferma.',
      FasePassi.connessioneChiusa => '$passo: connessione chiusa',
    };
  }

  @override
  Widget build(BuildContext context) {
    final inCorso = passiInCorso(stato);
    final colore = switch (stato.fase) {
      FasePassi.attesa => Osf.accento,
      FasePassi.conferma => Osf.cartella,
      _ => Osf.sovrascritto,
    };
    return Container(
      height: 28,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(color: Osf.rialzato, borderRadius: BorderRadius.circular(Osf.raggio)),
      child: Row(
        children: [
          Icon(inCorso ? Icons.playlist_play : Icons.pause_circle_outline, size: 16, color: colore),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: testo,
              child: Text(
                testo,
                key: const Key('passi:stato'),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: colore),
              ),
            ),
          ),
          if (inCorso)
            TextButton(key: const Key('passi:ferma'), onPressed: onFerma, child: const Text('Ferma'))
          else
            IconButton(
              key: const Key('passi:chiudi-striscia'),
              tooltip: 'Nascondi',
              iconSize: 14,
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close),
              onPressed: onChiudi,
            ),
        ],
      ),
    );
  }
}
