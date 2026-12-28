// Avviso di nuova versione e aggiornamento con un clic: controllo all'avvio e ogni ora, numero di
// versione che lampeggia per qualche secondo e poi resta colorato, popup con le novità e Aggiorna,
// Posponi, Salta versione. Il popup non è una finestra di dialogo: chi sta scrivendo in un terminale
// non perde il focus. Scaricamento, firma e sostituzione dei file stanno in Rust (aggiornamento/).

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show AnyhowException;
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/src/rust/api/aggiornamento.dart' as rust;
import 'package:osf_app/tema.dart';

/// Novità di una versione.
typedef NotaVersione = ({String versione, String data, List<String> voci});

/// Versione più recente di quella installata, con le novità di tutte quelle saltate.
typedef NuovaVersione = ({String versione, List<NotaVersione> note});

/// Ciò che fa davvero il lavoro; nelle prove se ne usa uno finto.
abstract class Motore {
  /// `null` se la versione installata è la più recente.
  Future<NuovaVersione?> cerca();

  /// Scarica e prepara la versione trovata. Manda la frazione scaricata e finisce quando è pronta.
  Stream<double> scarica();
  void annulla();

  /// Fa installare la versione pronta appena l'app si chiude; su Fedora la installa subito, dopo la
  /// password. Quando finisce, l'app può uscire.
  Future<void> installaAllaChiusura();
}

class _MotoreRust implements Motore {
  _MotoreRust(this.installata, this.percorsoArchivio);
  final String installata;
  final String? percorsoArchivio;

  @override
  Future<NuovaVersione?> cerca() async {
    final v = await rust.cercaVersione(installata: installata);
    if (v == null) return null;
    return (versione: v.versione, note: [for (final n in v.novita) (versione: n.versione, data: n.data, voci: n.voci)]);
  }

  @override
  Stream<double> scarica() => rust.scaricaVersione();

  @override
  void annulla() => rust.annullaScaricamento();

  @override
  Future<void> installaAllaChiusura() => rust.installaAllaChiusura(percorsoArchivioApp: percorsoArchivio);
}

/// `null` se questa build non si aggiorna: niente avvisi e niente voce di menu. Le build di sviluppo
/// e le prove non contattano GitHub. Sostituibile nelle prove.
Motore? Function(String installata, String? percorsoArchivio) creaMotore = (installata, percorsoArchivio) =>
    kReleaseMode && rust.aggiornamentiAttivi() ? _MotoreRust(installata, percorsoArchivio) : null;

/// A che punto è l'aggiornamento, dopo il clic su Aggiorna.
sealed class Fase {
  const Fase();
}

/// Non ancora chiesto, oppure annullato.
class Scelta extends Fase {
  const Scelta();
}

class Scaricamento extends Fase {
  const Scaricamento(this.frazione);
  final double frazione;
}

/// Tutto pronto, ma ci sono sessioni aperte: si riavvia solo dopo un altro clic.
class Pronta extends Fase {
  const Pronta(this.sessioni);
  final int sessioni;
}

/// Dopo «Riavvia ora», o subito se non ci sono sessioni. Su Fedora dura quanto la richiesta di
/// password e l'installazione, con l'app ancora aperta; su Windows un istante.
class Installazione extends Fase {
  const Installazione();
}

class Fallito extends Fase {
  const Fallito(this.motivo);
  final String motivo;
}

/// Quando controllare, cosa si è trovato e se il popup è aperto. Gli errori dei controlli
/// automatici non disturbano: si vedono solo nel controllo a richiesta.
class ControlloVersione extends ChangeNotifier {
  ControlloVersione(
    this._motore, {
    String? saltata,
    this.alSalto,
    required this.sessioniAperte,
    required this.esci,
    DateTime Function()? adesso,
  }) : _saltata = saltata,
       _adesso = adesso ?? DateTime.now;

  static const periodo = Duration(hours: 1);

  /// Dopo quanto «Posponi» ripropone il popup, se l'app resta aperta. Al riavvio si ripropone subito.
  static const attesaPosponi = Duration(hours: 24);

  final Motore _motore;

  /// Quante sessioni sono collegate in questo momento.
  final int Function() sessioniAperte;

  /// Chiude l'app.
  final Future<void> Function() esci;
  final DateTime Function() _adesso;

  /// Chiamata quando si salta una versione, per ricordarla tra un avvio e l'altro.
  final void Function(String versione)? alSalto;

  Timer? _timer;
  Future<void>? _inCorso;
  bool _chiuso = false;
  String? _saltata;
  ({String versione, DateTime quando})? _posposta;

  /// La versione trovata, anche se saltata.
  NuovaVersione? get nuova => _nuova;
  NuovaVersione? _nuova;

  /// Motivo dell'ultimo controllo fallito, `null` se è riuscito.
  String? get errore => _errore;
  String? _errore;

  /// Vero se va mostrato l'avviso: c'è una versione nuova e non è stata saltata.
  bool get daSegnalare => _nuova != null && _nuova!.versione != _saltata;

  Fase get fase => _fase;
  Fase _fase = const Scelta();

  /// Durante lo scaricamento e dopo, la versione trovata non deve cambiare sotto i piedi.
  bool get _occupato => _fase is Scaricamento || _fase is Pronta || _fase is Installazione;

  bool get popupAperto => _popup && _nuova != null;
  bool _popup = false;

  /// Accende o spegne il controllo automatico. Spento, l'app non contatta nessuno e l'avviso sparisce.
  void automatico(bool acceso) {
    if (acceso == (_timer != null)) return;
    _timer?.cancel();
    _timer = null;
    if (acceso) {
      _timer = Timer.periodic(periodo, (_) => _controllaDaSolo());
      _controllaDaSolo();
    } else if (!_occupato) {
      _nuova = null;
      _popup = false;
      notifyListeners();
    }
  }

  Future<void> _controllaDaSolo() async {
    await _controlla();
    // Spento durante l'attesa: niente avviso.
    if (_timer == null || !daSegnalare) return;
    final p = _posposta;
    final aspetta = p != null && p.versione == _nuova!.versione && _adesso().difference(p.quando).abs() < attesaPosponi;
    if (!aspetta) apri();
  }

  /// Controllo a richiesta: il popup si apre anche per una versione saltata o posposta.
  Future<void> controlla() async {
    await _controlla();
    if (_errore == null) apri();
  }

  /// Se un controllo è già in corso aspetta quello.
  Future<void> _controlla() => _inCorso ??= _chiedi().whenComplete(() => _inCorso = null);

  Future<void> _chiedi() async {
    if (_occupato) return;
    try {
      _nuova = await _motore.cerca();
      _errore = null;
    } catch (e) {
      // Resta l'avviso già trovato: la rete assente non lo rende falso.
      _errore = _testo(e);
    }
    _avvisa();
  }

  /// Scarica, verifica e prepara; poi riavvia, oppure chiede se ci sono sessioni aperte.
  Future<void> aggiorna() async {
    if (_nuova == null || _occupato) return;
    _passa(const Scaricamento(0));
    try {
      // Un controllo in corso potrebbe ancora cambiare la versione trovata.
      await _inCorso;
      await for (final f in _motore.scarica()) {
        if (_fase is Scaricamento) _passa(Scaricamento(f));
      }
      if (_fase is! Scaricamento) return;
      final aperte = sessioniAperte();
      if (aperte > 0) {
        _passa(Pronta(aperte));
        apri();
      } else {
        await riavvia();
      }
    } catch (e) {
      // Dopo «Annulla» l'errore è quello atteso.
      if (_fase is Scaricamento) _passa(Fallito(_testo(e)));
    }
  }

  void annulla() {
    _motore.annulla();
    _passa(const Scelta());
  }

  Future<void> riavvia() async {
    if (_fase is Installazione) return;
    _passa(const Installazione());
    try {
      await _motore.installaAllaChiusura();
    } catch (e) {
      return _passa(Fallito(_testo(e)));
    }
    await esci();
  }

  void _passa(Fase f) {
    _fase = f;
    _avvisa();
  }

  static String _testo(Object e) => e is AnyhowException ? e.message.split('\n').first : '$e';

  void apri() {
    if (_nuova == null || _popup) return;
    if (_fase is Fallito) _fase = const Scelta();
    _popup = true;
    _avvisa();
  }

  /// Chiude il popup; il numero resta colorato.
  void posponi() {
    if (_nuova case final n?) _posposta = (versione: n.versione, quando: _adesso());
    _popup = false;
    _avvisa();
  }

  /// Non parlarne più, fino alla versione successiva.
  void salta() {
    if (_nuova case final n?) {
      _saltata = n.versione;
      alSalto?.call(n.versione);
    }
    _popup = false;
    _avvisa();
  }

  void _avvisa() {
    if (!_chiuso) notifyListeners();
  }

  @override
  void dispose() {
    _chiuso = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// Avviso di una versione nuova nella barra in alto: lampeggia per qualche secondo e resta. Sotto si
/// apre il popup, anche con un clic. Senza novità non occupa spazio.
class AvvisoVersione extends StatefulWidget {
  const AvvisoVersione({super.key, required this.installata, required this.controllo, this.breve = false});

  final String installata;

  /// Solo il numero, per la finestra stretta.
  final bool breve;

  /// `null` se questa build non si aggiorna: nessun avviso.
  final ControlloVersione? controllo;

  @override
  State<AvvisoVersione> createState() => _AvvisoVersioneState();
}

class _AvvisoVersioneState extends State<AvvisoVersione> with SingleTickerProviderStateMixin {
  /// Un lampeggio al secondo, ben sotto i tre che possono dare fastidio agli occhi.
  static const _lampeggi = 6;
  late final _anima = AnimationController(vsync: this, duration: const Duration(milliseconds: 500), value: 1);
  final _popup = OverlayPortalController();
  final _ancora = LayerLink();
  String? _segnalata;

  @override
  void initState() {
    super.initState();
    widget.controllo?.addListener(_aggiorna);
    WidgetsBinding.instance.addPostFrameCallback((_) => _aggiorna());
  }

  @override
  void didUpdateWidget(AvvisoVersione vecchio) {
    super.didUpdateWidget(vecchio);
    if (vecchio.controllo != widget.controllo) {
      vecchio.controllo?.removeListener(_aggiorna);
      widget.controllo?.addListener(_aggiorna);
      WidgetsBinding.instance.addPostFrameCallback((_) => _aggiorna());
    }
  }

  void _aggiorna() {
    final c = widget.controllo;
    if (!mounted || c == null) return;
    setState(() {});
    if (c.popupAperto != _popup.isShowing) c.popupAperto ? _popup.show() : _popup.hide();
    // Lo stesso avviso, ritrovato un'ora dopo, non lampeggia di nuovo.
    if (c.daSegnalare && c.nuova!.versione != _segnalata) {
      _segnalata = c.nuova!.versione;
      _lampeggia();
    }
  }

  Future<void> _lampeggia() async {
    if (MediaQuery.disableAnimationsOf(context)) return;
    try {
      for (var i = 0; i < _lampeggi; i++) {
        await _anima.animateTo(0.15).orCancel;
        await _anima.animateTo(1).orCancel;
      }
    } on TickerCanceled {
      // Finestra chiusa durante il lampeggio.
    }
  }

  @override
  void dispose() {
    widget.controllo?.removeListener(_aggiorna);
    _anima.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controllo;
    if (c == null) return const SizedBox.shrink();
    final avviso = c.daSegnalare
        ? Tooltip(
            message: 'Clic per le novità e per aggiornare',
            child: InkWell(
              key: const Key('versione:nuova'),
              canRequestFocus: false,
              borderRadius: BorderRadius.circular(Osf.raggio),
              onTap: c.apri,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: FadeTransition(
                  opacity: _anima,
                  child: Text(
                    widget.breve ? c.nuova!.versione : 'Disponibile la ${c.nuova!.versione}',
                    key: const Key('versione'),
                    style: const TextStyle(fontSize: 12, color: Osf.sovrascritto, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          )
        // Senza avviso resta il punto a cui si aggancia il popup del controllo a richiesta.
        : const SizedBox.shrink();
    return OverlayPortal(
      controller: _popup,
      overlayChildBuilder: (_) => Align(
        alignment: Alignment.topLeft,
        child: CompositedTransformFollower(
          link: _ancora,
          targetAnchor: Alignment.bottomLeft,
          offset: const Offset(0, 8),
          child: _Popup(installata: widget.installata, controllo: c),
        ),
      ),
      child: CompositedTransformTarget(link: _ancora, child: avviso),
    );
  }
}

/// Novità e tre scelte. Non prende mai il focus, nemmeno con un clic.
class _Popup extends StatelessWidget {
  const _Popup({required this.installata, required this.controllo});

  final String installata;
  final ControlloVersione controllo;

  @override
  Widget build(BuildContext context) {
    final nuova = controllo.nuova;
    if (nuova == null) return const SizedBox();
    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Material(
        key: const Key('novita'),
        color: Osf.rialzato,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Osf.raggio),
          side: const BorderSide(color: Osf.bordoMenu),
        ),
        child: Container(
          width: 420,
          constraints: const BoxConstraints(maxHeight: 340),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('È uscita la ${nuova.versione}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              Text('Stai usando la $installata.', style: const TextStyle(fontSize: 12, color: Osf.tenue)),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final n in nuova.note) ..._note(n)],
                  ),
                ),
              ),
              ..._fase(controllo.fase),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _fase(Fase fase) {
    Widget riga(String testo, {Color colore = Osf.testo}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        testo,
        key: const Key('novita:stato'),
        style: TextStyle(fontSize: 12.5, color: colore),
      ),
    );
    Widget secondario(String testo, String chiave, VoidCallback azione) =>
        TextButton(key: Key('novita:$chiave'), onPressed: azione, child: Text(testo));
    Widget primario(String testo, String chiave, VoidCallback azione) => Padding(
      padding: const EdgeInsets.only(left: 6),
      child: FilledButton(key: Key('novita:$chiave'), onPressed: azione, child: Text(testo)),
    );
    final (sopra, pulsanti) = switch (fase) {
      Scelta() => (
        const <Widget>[],
        [
          secondario('Salta versione', 'salta', controllo.salta),
          secondario('Posponi', 'posponi', controllo.posponi),
          primario('Aggiorna', 'aggiorna', controllo.aggiorna),
        ],
      ),
      Scaricamento(:final frazione) => (
        [
          riga(frazione < 1 ? 'Scarico: ${(frazione * 100).round()}%' : 'Verifico e preparo i file...'),
          LinearProgressIndicator(value: frazione < 1 ? frazione : null),
          const SizedBox(height: 8),
        ],
        [secondario('Annulla', 'annulla', controllo.annulla)],
      ),
      Pronta(:final sessioni) => (
        [
          riga(
            'Tutto pronto. ${sessioni == 1 ? 'C\'è una sessione aperta' : 'Ci sono $sessioni sessioni aperte'}: '
            'il riavvio ${sessioni == 1 ? 'la chiude' : 'le chiude'}.',
          ),
        ],
        [secondario('Più tardi', 'posponi', controllo.posponi), primario('Riavvia ora', 'riavvia', controllo.riavvia)],
      ),
      Installazione() => (
        [
          riga(
            Platform.isLinux
                ? 'Fedora chiede la password e installa la versione nuova, poi l\'app si riapre.'
                : 'Riavvio...',
          ),
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
        ],
        const <Widget>[],
      ),
      Fallito(:final motivo) => (
        [riga('Aggiornamento non riuscito: $motivo.', colore: Osf.errore)],
        [secondario('Chiudi', 'posponi', controllo.posponi), primario('Riprova', 'aggiorna', controllo.aggiorna)],
      ),
    };
    return [...sopra, Wrap(alignment: WrapAlignment.end, runAlignment: WrapAlignment.end, children: pulsanti)];
  }

  List<Widget> _note(NotaVersione n) => [
    Text(
      '${n.versione} · ${n.data.split('-').reversed.join('/')}',
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    ),
    const SizedBox(height: 4),
    for (final v in n.voci)
      Padding(
        padding: const EdgeInsets.only(left: 6, bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  '),
            Expanded(child: Text(v, style: const TextStyle(fontSize: 12.5))),
          ],
        ),
      ),
    const SizedBox(height: 8),
  ];
}

/// Aiuto › Controlla nuova versione. Una versione nuova apre il popup; altrimenti, a differenza
/// dei controlli automatici, l'esito si dice sempre, errori compresi.
Future<void> controllaOra(BuildContext context, String installata, ControlloVersione controllo) async {
  await controllo.controlla();
  final errore = controllo.errore;
  if (!context.mounted || (errore == null && controllo.nuova != null)) return;
  return showDialog<void>(
    context: context,
    builder: (ctx) => FinestraRidimensionabile(
      chiave: 'aggiornamenti',
      larghezza: 420,
      altezza: 220,
      altezzaMin: 180,
      titolo: const Text('Aggiornamenti'),
      contenuto: SingleChildScrollView(
        child: Text(errore == null ? 'La $installata è la versione più recente.' : 'Controllo non riuscito: $errore.'),
      ),
      azioni: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
    ),
  );
}
