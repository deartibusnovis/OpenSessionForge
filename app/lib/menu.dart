// Barra dei menu, scorciatoie dell'app, finestre Opzioni, Scorciatoie e Informazioni.
// Nei menu ci sono solo funzioni che esistono. Le scorciatoie usano Ctrl+Maiusc (e Ctrl+Tab):
// tutto il resto, da Ctrl+D ad Alt+lettera, arriva al server.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/alla_x.dart';
import 'package:osf_app/blocco.dart';
import 'package:osf_app/caratteri.dart';
import 'package:osf_app/finestra.dart';
import 'package:osf_app/riquadri.dart';
import 'package:osf_app/tema.dart';

/// Versione mostrata nella barra e in Informazioni: la stessa di pubspec.yaml (lo verifica menu_test).
const versioneApp = '0.1.72';

/// Cosa fa il doppio clic su una scheda; il nome finisce in `ui.json`.
enum DoppioClic {
  chiedi('Chiedi ogni volta'),
  duplica('Duplica la scheda'),
  chiudi('Chiudi la scheda');

  const DoppioClic(this.testo);
  final String testo;
}

/// Da che parte sta la x sulle schede; il nome finisce in `ui.json`.
enum LatoX {
  sinistra('A sinistra'),
  destra('A destra');

  const LatoX(this.testo);
  final String testo;
}

typedef Opzioni = ({
  AllaX allaX,
  LatoX latoX,
  bool chiudiConUltima,
  DoppioClic doppioClic,
  bool copiaSelezione,
  bool incollaDestro,

  /// Ctrl+F1, Ctrl+F2 e così via per i Quick Commands.
  bool tastiComandi,
  bool avvisaVersioni,

  /// Minuti di inattività prima di bloccare l'app, 0 = mai.
  int bloccoDopo,

  /// Lo stesso per le sessioni senza un tempo loro o della cartella, 0 = mai.
  int sessioniDopo,

  /// Minuti dall'ultimo uso prima di chiudere il vault, 0 = mai.
  int vaultDopo,

  /// Falso se all'avvio il vault si apre da solo. Non sta in `ui.json`: lo tiene Rust accanto al vault.
  bool vaultChiuso,
  Caratteri caratteri,

  /// Sotto questa misura i riquadri della griglia non scendono: si scorre.
  RiquadroMinimo riquadroMinimo,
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
final scSincronizza = _ctrlMaiusc(LogicalKeyboardKey.keyY);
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
    AllaX? allaX,
    LatoX? latoX,
    bool? chiudiConUltima,
    DoppioClic? doppioClic,
    bool? copiaSelezione,
    bool? incollaDestro,
    bool? tastiComandi,
    bool? avvisaVersioni,
    int? bloccoDopo,
    int? sessioniDopo,
    int? vaultDopo,
    bool? vaultChiuso,
    Caratteri? caratteri,
    RiquadroMinimo? riquadroMinimo,
  }) => (
    allaX: allaX ?? scelta.allaX,
    latoX: latoX ?? scelta.latoX,
    chiudiConUltima: chiudiConUltima ?? scelta.chiudiConUltima,
    doppioClic: doppioClic ?? scelta.doppioClic,
    copiaSelezione: copiaSelezione ?? scelta.copiaSelezione,
    incollaDestro: incollaDestro ?? scelta.incollaDestro,
    tastiComandi: tastiComandi ?? scelta.tastiComandi,
    avvisaVersioni: avvisaVersioni ?? scelta.avvisaVersioni,
    bloccoDopo: bloccoDopo ?? scelta.bloccoDopo,
    sessioniDopo: sessioniDopo ?? scelta.sessioniDopo,
    vaultDopo: vaultDopo ?? scelta.vaultDopo,
    vaultChiuso: vaultChiuso ?? scelta.vaultChiuso,
    caratteri: caratteri ?? scelta.caratteri,
    riquadroMinimo: riquadroMinimo ?? scelta.riquadroMinimo,
  );
  return showDialog<Opzioni>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, aggiorna) {
        Widget spunta(String chiave, bool valore, ValueChanged<bool?>? cambia, String titolo, String nota) =>
            CheckboxListTile(
              key: Key('opzione:$chiave'),
              value: valore,
              onChanged: cambia,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: Text(titolo),
              subtitle: Text(nota),
            );
        const testoCampo = TextStyle(fontFamily: Osf.ui, fontSize: 13, color: Osf.testo);
        // Senza vault manca la password che riapre: la scelta resta spenta e dice che cosa fare.
        Widget minuti(String chiave, int valore, ValueChanged<int?> cambia, String titolo, String nota, String manca) =>
            DropdownButtonFormField<int>(
              key: Key('opzione:$chiave'),
              initialValue: valore,
              isExpanded: true,
              style: testoCampo,
              decoration: InputDecoration(labelText: titolo, helperText: vault ? nota : manca, helperMaxLines: 4),
              items: [
                const DropdownMenuItem(value: 0, child: Text('Mai')),
                for (final m in minutiBlocco) DropdownMenuItem(value: m, child: Text('Dopo ${testoMinuti(m)}')),
              ],
              onChanged: vault ? cambia : null,
            );
        Widget misura(String chiave, String titolo, int valore, List<int> scelte, ValueChanged<int> cambia) =>
            DropdownButtonFormField<int>(
              key: Key('opzione:$chiave'),
              initialValue: valore,
              isExpanded: true,
              style: testoCampo,
              decoration: InputDecoration(
                labelText: titolo,
                helperText: 'Se i riquadri della griglia non ci stanno, si scorre.',
                helperMaxLines: 2,
              ),
              items: [
                for (final n in {...scelte, valore}.toList()..sort()) DropdownMenuItem(value: n, child: Text('$n')),
              ],
              onChanged: (n) => cambia(n!),
            );
        // Una voce per tipologia: per aggiungerne una basta un elemento qui.
        final schede = <(String, String, Widget)>[
          (
            'schede',
            'Schede',
            Column(
              spacing: 16,
              children: [
                Affiancati([
                  DropdownButtonFormField<AllaX>(
                    key: const Key('opzione:alla-x'),
                    initialValue: scelta.allaX,
                    isExpanded: true,
                    style: testoCampo,
                    decoration: const InputDecoration(
                      labelText: 'Premendo la X della finestra',
                      helperText: 'Se non la chiudi, le sessioni restano collegate. Per uscire: File › Esci.',
                      helperMaxLines: 2,
                    ),
                    items: [for (final a in AllaX.disponibili) DropdownMenuItem(value: a, child: Text(a.testo))],
                    onChanged: (v) => aggiorna(() => scelta = con(allaX: v)),
                  ),
                  spunta(
                    'chiudi-con-ultima',
                    scelta.chiudiConUltima,
                    (v) => aggiorna(() => scelta = con(chiudiConUltima: v)),
                    'Chiudi l\'app con l\'ultima scheda',
                    'Vale per la x e per la scheda che si chiude da sola a fine sessione.',
                  ),
                ]),
                Affiancati([
                  DropdownButtonFormField<LatoX>(
                    key: const Key('opzione:lato-x'),
                    initialValue: scelta.latoX,
                    isExpanded: true,
                    style: testoCampo,
                    decoration: const InputDecoration(labelText: 'X delle schede'),
                    items: [for (final l in LatoX.values) DropdownMenuItem(value: l, child: Text(l.testo))],
                    onChanged: (v) => aggiorna(() => scelta = con(latoX: v)),
                  ),
                  DropdownButtonFormField<DoppioClic>(
                    key: const Key('opzione:doppio-clic'),
                    initialValue: scelta.doppioClic,
                    isExpanded: true,
                    style: testoCampo,
                    decoration: const InputDecoration(labelText: 'Doppio clic su una scheda'),
                    items: [for (final d in DoppioClic.values) DropdownMenuItem(value: d, child: Text(d.testo))],
                    onChanged: (v) => aggiorna(() => scelta = con(doppioClic: v)),
                  ),
                ]),
                Affiancati([
                  misura(
                    'riquadro-colonne',
                    'Griglia: colonne minime di un riquadro',
                    scelta.riquadroMinimo.colonne,
                    const [30, 40, 46, 60, 80, 100, 120],
                    (n) =>
                        aggiorna(() => scelta = con(riquadroMinimo: (colonne: n, righe: scelta.riquadroMinimo.righe))),
                  ),
                  misura(
                    'riquadro-righe',
                    'Griglia: righe minime di un riquadro',
                    scelta.riquadroMinimo.righe,
                    const [6, 8, 11, 15, 20, 24, 30, 40],
                    (n) => aggiorna(
                      () => scelta = con(riquadroMinimo: (colonne: scelta.riquadroMinimo.colonne, righe: n)),
                    ),
                  ),
                ]),
              ],
            ),
          ),
          (
            'terminale',
            'Terminale',
            Affiancati([
              spunta(
                'copia-selezione',
                scelta.copiaSelezione,
                (v) => aggiorna(() => scelta = con(copiaSelezione: v)),
                'Copia subito il testo selezionato',
                'Al rilascio del mouse, anche con doppio clic (parola) e triplo clic (riga).',
              ),
              spunta(
                'incolla-destro',
                scelta.incollaDestro,
                (v) => aggiorna(() => scelta = con(incollaDestro: v)),
                'Incolla con il tasto destro',
                'Se il testo contiene degli a capo lo mostra e chiede conferma.',
              ),
              spunta(
                'tasti-comandi',
                scelta.tastiComandi,
                (v) => aggiorna(() => scelta = con(tastiComandi: v)),
                'Quick Commands con Ctrl+F1, F2...',
                'Nell\'ordine della barra. Spenti, questi tasti arrivano al server.',
              ),
            ]),
          ),
          (
            'sicurezza',
            'Blocco e sicurezza',
            Column(
              spacing: 16,
              children: [
                Affiancati([
                  minuti(
                    'blocco-dopo',
                    scelta.bloccoDopo,
                    (v) => aggiorna(() => scelta = con(bloccoDopo: v)),
                    'Blocca l\'app',
                    'Per inattività. Si riapre con la password principale, le sessioni restano collegate.',
                    'Per inattività. Serve una password principale: crea prima il vault, in Strumenti › Vault.',
                  ),
                  minuti(
                    'sessioni-dopo',
                    scelta.sessioniDopo,
                    (v) => aggiorna(() => scelta = con(sessioniDopo: v)),
                    'Blocca le sessioni',
                    'Per inattività. Vale per le sessioni senza un tempo loro o della cartella.',
                    'Per inattività. Serve un vault: crealo in Strumenti › Vault.',
                  ),
                  minuti(
                    'vault-dopo',
                    scelta.vaultDopo,
                    (v) => aggiorna(() => scelta = con(vaultDopo: v)),
                    'Chiudi il vault',
                    'Dopo l\'ultimo uso, anche mentre lavori: app e sessioni restano aperte.',
                    'Dopo l\'ultimo uso. Serve un vault: crealo in Strumenti › Vault.',
                  ),
                ]),
                spunta(
                  'vault-chiuso',
                  scelta.vaultChiuso,
                  vault ? (v) => aggiorna(() => scelta = con(vaultChiuso: v)) : null,
                  'Tieni chiuso il vault all\'avvio',
                  vault
                      ? 'Serve la password principale. Senza la spunta si apre da solo, su questo PC, con il tuo account di sistema.'
                      : 'Serve un vault: crealo in Strumenti › Vault.',
                ),
              ],
            ),
          ),
          (
            'caratteri',
            'Caratteri',
            SceltaCaratteri(
              valore: scelta.caratteri,
              onCambia: (c) => aggiorna(() => scelta = con(caratteri: c)),
            ),
          ),
          (
            'aggiornamenti',
            'Aggiornamenti',
            spunta(
              'avvisa-versioni',
              scelta.avvisaVersioni,
              (v) => aggiorna(() => scelta = con(avvisaVersioni: v)),
              'Avvisa quando esce una versione nuova',
              'Controlla su GitHub all\'avvio e ogni ora, senza inviare dati tuoi.',
            ),
          ),
        ];
        return DefaultTabController(
          length: schede.length,
          child: FinestraRidimensionabile(
            // Chiave nuova con le schede: la misura ricordata prima era quella della finestra alta.
            chiave: 'opzioni-schede',
            larghezza: 760,
            altezza: 390,
            larghezzaMin: 340,
            altezzaMin: 240,
            titolo: const Text('Opzioni'),
            contenuto: ListTileTheme.merge(
              titleTextStyle: testoCampo,
              subtitleTextStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 12, color: Osf.attenuato),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TabBar(
                    // Finestra stretta: le etichette scorrono.
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                    labelColor: Osf.testo,
                    unselectedLabelColor: Osf.attenuato,
                    indicatorColor: Osf.focus,
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Osf.bordo,
                    labelStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 13, fontWeight: FontWeight.w500),
                    tabs: [
                      for (final (chiave, titolo, _) in schede)
                        Tab(key: Key('opzioni:scheda:$chiave'), height: 36, text: titolo),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        for (final (_, _, corpo) in schede)
                          SingleChildScrollView(padding: const EdgeInsets.symmetric(vertical: 20), child: corpo),
                      ],
                    ),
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
        );
      },
    ),
  );
}

/// Campi in colonne uguali; se lo spazio non basta vanno uno sotto l'altro.
class Affiancati extends StatelessWidget {
  const Affiancati(this.campi, {super.key, this.minimo = 190});

  final List<Widget> campi;

  /// Larghezza sotto la quale una colonna non si legge più bene.
  final double minimo;

  static const _spazio = 24.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, spazio) {
      final n = campi.length;
      if (spazio.maxWidth < minimo * n + _spazio * (n - 1)) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: campiSpaziati(campi));
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, c) in campi.indexed) ...[if (i > 0) const SizedBox(width: _spazio), Expanded(child: c)],
        ],
      );
    },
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
          ('Ctrl+Maiusc+C o Ctrl+Ins', 'Copia la selezione del terminale'),
          ('Ctrl+Maiusc+V, Ctrl+V o Maiusc+Ins', 'Incolla nel terminale'),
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
          ('Ctrl+F1 ... Ctrl+F12', 'Quick Commands, nell\'ordine della barra'),
          ('Ctrl+Maiusc+E', 'Dividi a destra'),
          ('Ctrl+Maiusc+O', 'Dividi sotto'),
          ('Ctrl+Maiusc+G', 'Griglia di tutte le schede'),
          ('Maiusc+rotella', 'Scorre la griglia, anche sopra un terminale'),
          ('Ctrl+Maiusc+frecce', 'Passa al riquadro accanto'),
          ('Ctrl+Maiusc+Alt+frecce', 'Sposta il divisore del riquadro'),
          ('Ctrl+Maiusc+F11', 'Schermo intero di tutta l\'app, e uscita'),
          ('Ctrl+Maiusc+Invio', 'Schermo intero della sessione, e uscita'),
          ('Ctrl+Maiusc+B', 'Apri o chiudi Sessioni'),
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
