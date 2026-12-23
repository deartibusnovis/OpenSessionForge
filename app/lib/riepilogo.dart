// Riepilogo sotto l'albero, come in Xshell: i valori effettivi dell'elemento selezionato su due
// colonne. Un clic modifica il valore sul posto, tasto destro per copiare.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/profili.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/albero.dart';
import 'package:osf_app/tema.dart';
import 'package:osf_app/vault.dart';

/// `dato` si modifica sul posto; `proprieta` e' il nome di quella che si modifica nella sua finestra.
/// Entrambi `null`: sola lettura.
typedef RigaRiepilogo = ({String nome, String valore, DatoModificabile? dato, String? proprieta});

List<RigaRiepilogo> righeRiepilogo(Archivio archivio, List<VoceAlbero> voci, VoceAlbero v, String? percorsoArchivio) {
  var dati = const <String, DatoModificabile>{};
  RigaRiepilogo riga(String nome, String valore, {String? proprieta}) =>
      (nome: nome, valore: valore, dato: dati[nome.toLowerCase()], proprieta: proprieta);
  try {
    dati = {for (final d in archivio.modificabili(percorso: v.percorso, archivio: percorsoArchivio)) d.campo: d};
    if (v.cartella) {
      final dentro = voci.where((x) => !x.cartella && x.percorso.startsWith('${v.percorso}/')).length;
      return [
        riga('Nome', v.nome),
        riga('Sessioni', '$dentro'),
        for (final p in v.proprieta)
          if (p.locale) riga(p.nome, p.valore ?? 'nessuno', proprieta: p.nome),
      ];
    }
    final d = archivio.connessione(percorso: v.percorso, archivio: percorsoArchivio);
    final origine = d.metodo == 'password' || !d.suSsh
        ? testoOrigine(riferimento(d, percorsoArchivio, passphrase: false))
        : null;
    final accesso = origine ?? metodiProfilo[d.metodo] ?? d.metodo;
    return [
      riga('Nome', d.nome),
      riga('Host', d.host),
      riga('Utente', d.utente),
      riga('Protocollo', d.protocollo),
      riga('Porta', '${d.porta}'),
      riga('Accesso', d.profilo.isEmpty ? accesso : '${d.profilo} · $accesso', proprieta: 'profilo'),
      riga('Descrizione', archivio.descrizione(percorso: v.percorso)),
    ];
  } catch (e) {
    return [riga('Nome', v.nome), riga('Errore', testoErrore(e))];
  }
}

/// Quelli che l'app sa aprire.
const protocolli = ['SSH', 'RDP', 'SFTP'];

/// Da dove arriva il valore che si avrebbe senza quello proprio.
String provenienza(DatoModificabile d) => switch (d.da) {
  'Xshell' => 'dal file di Xshell',
  'predefinito' => 'valore predefinito',
  final da when da.startsWith('profilo ') => 'dal $da',
  final da => 'ereditato da $da',
};

String ripristino(DatoModificabile d) => 'Torna a ${d.sotto.isEmpty ? 'vuoto' : '«${d.sotto}»'}, ${provenienza(d)}';

/// I dati di cui si conserva l'originale: un valore proprio e' per forza una modifica fatta nell'app.
/// La porta no: puo' essere propria anche perche' importata cosi'.
const _conOriginale = {'host', 'utente', 'descrizione'};

/// Host, utente e descrizione che non arrivano ne' da un profilo ne' da una cartella.
bool _senzaEredita(DatoModificabile d) =>
    _conOriginale.contains(d.campo) && (d.da == 'Xshell' || d.da == 'predefinito');

bool conOriginale(RigaRiepilogo r) => _conOriginale.contains(r.dato?.campo);

/// Una sessione creata nell'app non ha un file di Xshell: i suoi dati non sono una modifica.
bool modificatoAMano(RigaRiepilogo r) => conOriginale(r) && r.dato!.proprio && r.dato!.da != 'predefinito';

enum _Azione { copia, modifica, ripristina }

class Riepilogo extends StatefulWidget {
  const Riepilogo({super.key, required this.righe, required this.onProprieta, required this.onDato});

  final List<RigaRiepilogo> righe;

  /// Clic su una riga che si modifica nella finestra della sua proprieta'.
  final ValueChanged<String> onProprieta;

  /// Salva un dato (`null` = torna a quello ereditato o importato). Restituisce il motivo se il
  /// valore non va bene.
  final String? Function(String campo, String? valore) onDato;

  @override
  State<Riepilogo> createState() => _RiepilogoState();
}

class _RiepilogoState extends State<Riepilogo> {
  static const _bordo = BorderSide(color: Osf.bordo);
  static const _stile = TextStyle(fontSize: 12);

  final _testo = TextEditingController();
  final _fuoco = FocusNode(debugLabel: 'riepilogo');

  /// Campo aperto in modifica.
  String? _campo;
  String? _errore;

  @override
  void dispose() {
    _testo.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  void _apri(DatoModificabile d) {
    setState(() {
      _campo = d.campo;
      _errore = null;
      _testo.value = TextEditingValue(
        text: d.testo,
        selection: TextSelection(baseOffset: 0, extentOffset: d.testo.length),
      );
    });
    // Il fuoco puo' essere nel terminale: si prende dopo che il campo esiste.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fuoco.requestFocus();
    });
  }

  void _chiudi() => setState(() => _campo = _errore = null);

  void _salva(String campo, String? valore) {
    final errore = widget.onDato(campo, valore);
    if (!mounted) return;
    if (errore == null) return _chiudi();
    if (_campo == campo) {
      setState(() => _errore = errore);
      _fuoco.requestFocus();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errore)));
    }
  }

  RelativeRect _a(Offset dove) => RelativeRect.fromRect(dove & Size.zero, Offset.zero & MediaQuery.of(context).size);

  Future<void> _modifica(RigaRiepilogo r, Offset dove) async {
    if (r.proprieta case final p?) {
      _chiudi();
      return widget.onProprieta(p);
    }
    final d = r.dato;
    if (d == null || d.campo == _campo) return;
    if (d.campo != 'protocollo') return _apri(d);
    _chiudi();
    final scelto = await showMenu<String>(
      context: context,
      position: _a(dove),
      initialValue: d.testo,
      items: [for (final p in protocolli) PopupMenuItem(key: Key('riepilogo-protocollo:$p'), value: p, child: Text(p))],
    );
    if (scelto != null && mounted) _salva(d.campo, scelto);
  }

  Future<void> _menu(RigaRiepilogo r, Offset dove) async {
    final d = r.dato;
    final scelta = await showMenu<_Azione>(
      context: context,
      position: _a(dove),
      items: [
        PopupMenuItem(
          key: const Key('riepilogo-copia'),
          value: _Azione.copia,
          enabled: r.valore.isNotEmpty,
          child: const Text('Copia'),
        ),
        PopupMenuItem(
          key: const Key('riepilogo-modifica'),
          value: _Azione.modifica,
          enabled: d != null || r.proprieta != null,
          child: const Text('Modifica...'),
        ),
        if (d != null && d.proprio)
          PopupMenuItem(key: const Key('riepilogo-ripristina'), value: _Azione.ripristina, child: Text(ripristino(d))),
      ],
    );
    if (!mounted) return;
    switch (scelta) {
      case _Azione.copia:
        await Clipboard.setData(ClipboardData(text: r.valore));
      case _Azione.modifica:
        await _modifica(r, dove);
      case _Azione.ripristina:
        _salva(d!.campo, null);
      case null:
    }
  }

  Widget _campoTesto(DatoModificabile d) {
    Widget pulsante(String chiave, IconData icona, String nota, VoidCallback premi) => IconButton(
      key: Key(chiave),
      iconSize: 14,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 22, height: 22),
      icon: Icon(icona),
      tooltip: nota,
      onPressed: premi,
    );
    // Solo cio' che arriva da una cartella o dal profilo puo' far credere di cambiarlo per tutti.
    final nota =
        _errore ??
        (!d.proprio && d.da.isNotEmpty && !_senzaEredita(d)
            ? '${provenienza(d)[0].toUpperCase()}${provenienza(d).substring(1)}: cambia solo per questa sessione.'
            : null);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _chiudi},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('riepilogo-campo'),
                  controller: _testo,
                  focusNode: _fuoco,
                  style: _stile,
                  onChanged: (_) {
                    if (_errore != null) setState(() => _errore = null);
                  },
                  onSubmitted: (v) => _salva(d.campo, v),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  ),
                ),
              ),
              if (d.proprio) pulsante('riepilogo-torna', Icons.undo, ripristino(d), () => _salva(d.campo, null)),
              pulsante('riepilogo-salva', Icons.check, 'Salva (Invio)', () => _salva(d.campo, _testo.text)),
              pulsante('riepilogo-annulla', Icons.close, 'Annulla (Esc)', _chiudi),
            ],
          ),
          if (nota != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                nota,
                key: const Key('riepilogo-nota'),
                style: TextStyle(fontSize: 11, color: _errore == null ? Osf.tenue : Osf.errore),
              ),
            ),
        ],
      ),
    );
  }

  Widget _riga(RigaRiepilogo r) {
    final d = r.dato;
    final aperta = d != null && d.campo == _campo;
    // Quando il clic apre una finestra si aspetta un eventuale secondo clic, che la chiuderebbe.
    final finestra = r.proprieta != null || d?.campo == 'protocollo';
    Offset dove = Offset.zero;
    return Listener(
      onPointerDown: (e) => dove = e.position,
      child: InkWell(
        key: Key('riepilogo:${r.nome}'),
        // Il campo aperto riceve la tastiera da se': la riga attorno non deve portargliela via.
        canRequestFocus: false,
        mouseCursor: d != null && !finestra ? SystemMouseCursors.text : null,
        onTap: aperta || (d == null && r.proprieta == null) ? null : () => _modifica(r, dove),
        onDoubleTap: finestra ? () => _modifica(r, dove) : null,
        onSecondaryTapUp: aperta ? null : (e) => _menu(r, e.globalPosition),
        child: Container(
          constraints: const BoxConstraints(minHeight: 23),
          decoration: const BoxDecoration(border: Border(bottom: _bordo)),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 96,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: const BoxDecoration(border: Border(right: _bordo)),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(r.nome, style: const TextStyle(fontSize: 12, color: Osf.tenue)),
                      ),
                      if (modificatoAMano(r))
                        Tooltip(
                          key: Key('riepilogo-modificato:${r.nome}'),
                          message: 'Modificato a mano',
                          child: const Icon(Icons.circle, size: 7, color: Osf.sovrascritto),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: aperta
                      ? _campoTesto(d)
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          child: Text(r.valore, key: Key('riepilogo-valore:${r.nome}'), style: _stile),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.righe.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Seleziona una cartella o una sessione', style: TextStyle(color: Osf.tenue, fontSize: 12)),
      );
    }
    return ListView(shrinkWrap: true, children: [for (final r in widget.righe) _riga(r)]);
  }
}
