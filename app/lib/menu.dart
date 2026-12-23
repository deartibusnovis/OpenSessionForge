// Barra dei menu, scorciatoie dell'app, finestre Opzioni, Scorciatoie e Informazioni.
// Nei menu ci sono solo funzioni che esistono. Le scorciatoie usano Ctrl+Maiusc (e Ctrl+Tab):
// tutto il resto, da Ctrl+D ad Alt+lettera, arriva al server.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/riquadri.dart';
import 'package:osf_app/tema.dart';

/// Versione mostrata nella barra e in Informazioni: la stessa di pubspec.yaml (lo verifica menu_test).
const versioneApp = '0.1.42';

/// Cosa fa il doppio clic su una scheda; il nome finisce in `ui.json`.
enum DoppioClic {
  chiedi('Chiedi ogni volta'),
  duplica('Duplica la scheda'),
  chiudi('Chiudi la scheda');

  const DoppioClic(this.testo);
  final String testo;
}

typedef Opzioni = ({
  bool chiudiConUltima,
  DoppioClic doppioClic,
  bool copiaSelezione,
  bool incollaDestro,
  bool avvisaVersioni,

  /// Minuti di inattività prima di bloccare l'app, 0 = mai.
  int bloccoDopo,

  /// Lo stesso per le sessioni senza un tempo loro o della cartella, 0 = mai.
  int sessioniDopo,

  /// Minuti dall'ultimo uso prima di chiudere il vault, 0 = mai.
  int vaultDopo,
  Caratteri caratteri,
});

SingleActivator _ctrlMaiusc(LogicalKeyboardKey t) => SingleActivator(t, control: true, shift: true);

final scProfili = _ctrlMaiusc(LogicalKeyboardKey.keyP);
final scAlbero = _ctrlMaiusc(LogicalKeyboardKey.keyB);
final scDuplica = _ctrlMaiusc(LogicalKeyboardKey.keyD);
final scChiudi = _ctrlMaiusc(LogicalKeyboardKey.keyW);
final scCopia = _ctrlMaiusc(LogicalKeyboardKey.keyC);
final scIncolla = _ctrlMaiusc(LogicalKeyboardKey.keyV);
final scTutto = _ctrlMaiusc(LogicalKeyboardKey.keyA);
final scDividiDestra = _ctrlMaiusc(LogicalKeyboardKey.keyE);
final scDividiSotto = _ctrlMaiusc(LogicalKeyboardKey.keyO);
final scGriglia = _ctrlMaiusc(LogicalKeyboardKey.keyG);
final scBlocca = _ctrlMaiusc(LogicalKeyboardKey.keyL);
const scBloccaApp = SingleActivator(LogicalKeyboardKey.keyL, control: true, shift: true, alt: true);
final scInvia = _ctrlMaiusc(LogicalKeyboardKey.keyI);
final scInteroApp = _ctrlMaiusc(LogicalKeyboardKey.f11);
final scInteroSessione = _ctrlMaiusc(LogicalKeyboardKey.enter);

const _frecce = {
  Lato.sinistra: LogicalKeyboardKey.arrowLeft,
  Lato.destra: LogicalKeyboardKey.arrowRight,
  Lato.sopra: LogicalKeyboardKey.arrowUp,
  Lato.sotto: LogicalKeyboardKey.arrowDown,
};

/// Passa al riquadro accanto; con Alt sposta il divisore.
final scRiquadro = {for (final MapEntry(:key, :value) in _frecce.entries) key: _ctrlMaiusc(value)};
final scMisura = {
  for (final MapEntry(:key, :value) in _frecce.entries)
    key: SingleActivator(value, control: true, shift: true, alt: true),
};
const scSuccessiva = SingleActivator(LogicalKeyboardKey.tab, control: true);
const scPrecedente = SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true);
const scZoomNormale = SingleActivator(LogicalKeyboardKey.digit0, control: true);

/// Una voce di menu; senza `azione` e' disattivata, con `figli` apre un sottomenu.
class VoceMenu {
  const VoceMenu(this.testo, {this.id, this.azione, this.scorciatoia, this.spunta, this.figli, this.voce});
  final String testo;
  final String? id;
  final VoidCallback? azione;
  final MenuSerializableShortcut? scorciatoia;

  /// Acceso o spento, per le voci che si commutano.
  final bool? spunta;
  final List<VoceMenu>? figli;

  /// Voce gia' pronta, solo per i menu del tasto destro.
  final PopupMenuEntry<VoceMenu>? voce;
}

class BarraMenu extends StatelessWidget {
  const BarraMenu({super.key, required this.menu});

  final List<VoceMenu> menu;

  Widget _voce(VoceMenu v) {
    final chiave = Key('menu:${v.id ?? v.testo}');
    final testo = Text(v.testo);
    if (v.figli case final figli?) {
      return SubmenuButton(key: chiave, menuChildren: [for (final f in figli) _voce(f)], child: testo);
    }
    return MenuItemButton(
      key: chiave,
      onPressed: v.azione,
      shortcut: v.scorciatoia,
      leadingIcon: v.spunta == null
          ? null
          : Icon(Icons.check, size: 14, color: v.spunta! ? Osf.accento : Colors.transparent),
      child: testo,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: altezzaVoceMenu() + 2,
      width: double.infinity,
      color: Osf.barra,
      // Finestra molto stretta: i menu scorrono invece di uscire dallo spazio.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: MenuBar(
          style: const MenuStyle(
            backgroundColor: WidgetStatePropertyAll(Osf.barra),
            elevation: WidgetStatePropertyAll(0),
            padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
          ),
          children: [for (final m in menu) _voce(m)],
        ),
      ),
    );
  }
}

/// Opzioni dell'app. `null` se si annulla, altrimenti la scelta.
/// Con `vault` falso il blocco automatico non si può scegliere: manca la password che lo apre.
Future<Opzioni?> chiediOpzioni(BuildContext context, Opzioni attuali, {required bool vault}) {
  var scelta = attuali;
  Opzioni con({
    bool? chiudiConUltima,
    DoppioClic? doppioClic,
    bool? copiaSelezione,
    bool? incollaDestro,
    bool? avvisaVersioni,
    int? bloccoDopo,
    int? sessioniDopo,
    int? vaultDopo,
    Caratteri? caratteri,
  }) => (
    chiudiConUltima: chiudiConUltima ?? scelta.chiudiConUltima,
    doppioClic: doppioClic ?? scelta.doppioClic,
    copiaSelezione: copiaSelezione ?? scelta.copiaSelezione,
    incollaDestro: incollaDestro ?? scelta.incollaDestro,
    avvisaVersioni: avvisaVersioni ?? scelta.avvisaVersioni,
    bloccoDopo: bloccoDopo ?? scelta.bloccoDopo,
    sessioniDopo: sessioniDopo ?? scelta.sessioniDopo,
    vaultDopo: vaultDopo ?? scelta.vaultDopo,
    caratteri: caratteri ?? scelta.caratteri,
  );
  return showDialog<Opzioni>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) => FinestraRidimensionabile(
        chiave: 'opzioni',
        larghezza: 460,
        altezza: 660,
        larghezzaMin: 340,
        altezzaMin: 200,
        titolo: const Text('Opzioni'),
        contenuto: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CheckboxListTile(
                key: const Key('opzione:chiudi-con-ultima'),
                value: scelta.chiudiConUltima,
                onChanged: (v) => aggiorna(() => scelta = con(chiudiConUltima: v)),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('Chiudi l\'app quando si chiude l\'ultima scheda'),
                subtitle: const Text('Vale per la x e per la scheda che si chiude da sola a fine sessione.'),
              ),
              CheckboxListTile(
                key: const Key('opzione:copia-selezione'),
                value: scelta.copiaSelezione,
                onChanged: (v) => aggiorna(() => scelta = con(copiaSelezione: v)),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('Copia subito il testo selezionato nel terminale'),
                subtitle: const Text('Al rilascio del mouse, anche con doppio clic (parola) e triplo clic (riga).'),
              ),
              CheckboxListTile(
                key: const Key('opzione:incolla-destro'),
                value: scelta.incollaDestro,
                onChanged: (v) => aggiorna(() => scelta = con(incollaDestro: v)),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('Incolla con il tasto destro nel terminale'),
                subtitle: const Text('Se il testo contiene degli a capo lo mostra e chiede conferma.'),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<DoppioClic>(
                key: const Key('opzione:doppio-clic'),
                initialValue: scelta.doppioClic,
                decoration: const InputDecoration(labelText: 'Doppio clic su una scheda'),
                items: [for (final d in DoppioClic.values) DropdownMenuItem(value: d, child: Text(d.testo))],
                onChanged: (v) => aggiorna(() => scelta = con(doppioClic: v)),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                key: const Key('opzione:blocco-dopo'),
                initialValue: scelta.bloccoDopo,
                decoration: InputDecoration(
                  labelText: 'Blocca l\'app per inattività',
                  helperText: vault
                      ? 'Si riapre con la password principale. Le sessioni restano collegate.'
                      : 'Serve una password principale: crea prima il vault, in Strumenti › Vault.',
                ),
                items: [
                  const DropdownMenuItem(value: 0, child: Text('Mai')),
                  for (final m in minutiBlocco) DropdownMenuItem(value: m, child: Text('Dopo ${testoMinuti(m)}')),
                ],
                onChanged: vault ? (v) => aggiorna(() => scelta = con(bloccoDopo: v)) : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                key: const Key('opzione:sessioni-dopo'),
                initialValue: scelta.sessioniDopo,
                decoration: InputDecoration(
                  labelText: 'Blocca le sessioni per inattività',
                  helperText: vault
                      ? 'Per le sessioni senza un tempo loro o della cartella.'
                      : 'Serve un vault: crealo in Strumenti › Vault.',
                ),
                items: [
                  const DropdownMenuItem(value: 0, child: Text('Mai')),
                  for (final m in minutiBlocco) DropdownMenuItem(value: m, child: Text('Dopo ${testoMinuti(m)}')),
                ],
                onChanged: vault ? (v) => aggiorna(() => scelta = con(sessioniDopo: v)) : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                key: const Key('opzione:vault-dopo'),
                initialValue: scelta.vaultDopo,
                decoration: InputDecoration(
                  labelText: 'Chiudi il vault dopo l\'ultimo uso',
                  helperText: vault
                      ? 'Anche mentre lavori: app e sessioni restano aperte.'
                      : 'Serve un vault: crealo in Strumenti › Vault.',
                ),
                items: [
                  const DropdownMenuItem(value: 0, child: Text('Mai')),
                  for (final m in minutiBlocco) DropdownMenuItem(value: m, child: Text('Dopo ${testoMinuti(m)}')),
                ],
                onChanged: vault ? (v) => aggiorna(() => scelta = con(vaultDopo: v)) : null,
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const Key('opzione:avvisa-versioni'),
                value: scelta.avvisaVersioni,
                onChanged: (v) => aggiorna(() => scelta = con(avvisaVersioni: v)),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('Avvisa quando esce una versione nuova'),
                subtitle: const Text('Controlla su GitHub all\'avvio e ogni ora, senza inviare dati tuoi.'),
              ),
              const Divider(height: 24),
              SceltaCaratteri(
                valore: scelta.caratteri,
                onCambia: (c) => aggiorna(() => scelta = con(caratteri: c)),
              ),
            ],
          ),
        ),
        azioni: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          FilledButton(
            key: const Key('opzioni:salva'),
            onPressed: () => Navigator.pop(ctx, scelta),
            child: const Text('Salva'),
          ),
        ],
      ),
    ),
  );
}

Future<void> mostraScorciatoie(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => FinestraRidimensionabile(
    chiave: 'scorciatoie',
    larghezza: 520,
    altezza: 460,
    titolo: const Text('Scorciatoie'),
    contenuto: ListView(
      children: [
        for (final (tasti, cosa) in const [
          ('Ctrl+Maiusc+C', 'Copia la selezione del terminale'),
          ('Ctrl+Maiusc+V o Ctrl+V', 'Incolla nel terminale'),
          ('Ctrl+Maiusc+A', 'Seleziona tutto nel terminale'),
          ('Ctrl+rotella', 'Dimensione del carattere della scheda'),
          ('Ctrl+0', 'Dimensione normale del carattere'),
          ('Ctrl+Tab, Ctrl+Maiusc+Tab', 'Scheda successiva, precedente'),
          ('Doppio clic sulla scheda', 'Duplica o chiudi (si sceglie in Opzioni)'),
          ('Ctrl+Maiusc+D', 'Duplica la scheda'),
          ('Ctrl+Maiusc+W', 'Chiudi la scheda'),
          ('Ctrl+Maiusc+L', 'Blocca la sessione con una password'),
          ('Ctrl+Maiusc+Alt+L', 'Blocca tutta l\'app'),
          ('Ctrl+Maiusc+I', 'Invia un testo a più sessioni'),
          ('Ctrl+Maiusc+E', 'Dividi a destra'),
          ('Ctrl+Maiusc+O', 'Dividi sotto'),
          ('Ctrl+Maiusc+G', 'Griglia di tutte le schede'),
          ('Ctrl+Maiusc+frecce', 'Passa al riquadro accanto'),
          ('Ctrl+Maiusc+Alt+frecce', 'Sposta il divisore del riquadro'),
          ('Ctrl+Maiusc+F11', 'Schermo intero di tutta l\'app, e uscita'),
          ('Ctrl+Maiusc+Invio', 'Schermo intero della sessione, e uscita'),
          ('Ctrl+Maiusc+B', 'Mostra o nascondi l\'albero'),
          ('Ctrl+Maiusc+P', 'Profili di autenticazione'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 190,
                  child: Text(tasti, style: const TextStyle(fontFamily: Osf.mono, fontSize: 12)),
                ),
                Expanded(child: Text(cosa)),
              ],
            ),
          ),
        const SizedBox(height: 8),
        const Text(
          'Le altre combinazioni arrivano al server. In una scheda RDP attiva ci arrivano tutte, '
          'tranne le due dello schermo intero: lì si usano i menu.',
          style: TextStyle(color: Osf.tenue, fontSize: 12),
        ),
      ],
    ),
    azioni: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
  ),
);

Future<void> mostraInformazioni(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => FinestraRidimensionabile(
    chiave: 'informazioni',
    larghezza: 420,
    altezza: 240,
    titolo: const Text('OpenSessionForge'),
    contenuto: const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Versione $versioneApp'),
        SizedBox(height: 8),
        Text('Gestore di connessioni open source con profili ereditabili. Licenza Apache 2.0.'),
        SizedBox(height: 12),
        Text(
          'Created, designed and built by Roberto Agria, with some outside help',
          style: TextStyle(color: Osf.tenue, fontSize: 12),
        ),
      ],
    ),
    azioni: [
      TextButton(
        onPressed: () => showLicensePage(context: ctx, applicationName: 'OpenSessionForge'),
        child: const Text('Licenze dei componenti'),
      ),
      FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi')),
    ],
  ),
);
