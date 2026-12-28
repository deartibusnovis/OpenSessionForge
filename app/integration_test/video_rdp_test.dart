// Registrazione video e appunti condivisi contro un desktop remoto Windows vero, con NLA. Solo su Windows e solo con i
// --dart-define di tool/prova_video_rdp.ps1; altrove e' saltata.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:osf_app/desktop_rdp.dart';
import 'package:osf_app/incolla.dart';
import 'package:osf_app/registrazione.dart';
import 'package:osf_app/sessione.dart';
import 'package:osf_app/src/rust/api/rdp.dart';
import 'package:osf_app/src/rust/frb_generated.dart';

import 'copia_da_fuori.dart';

const cartella = String.fromEnvironment('OSF_VIDEO_DIR');

/// Scritto dal desktop remoto quando l'accesso e' finito (tool/prova_video_rdp.ps1).
const diario = String.fromEnvironment('OSF_APPUNTI_DIARIO');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());

  Future<void> attendi(WidgetTester t, bool Function() condizione, String cosa, {int secondi = 60}) async {
    for (var i = 0; i < secondi * 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (condizione()) return;
    }
    final stato = find.byKey(const Key('stato-rdp')).evaluate();
    fail('timeout: $cosa (${stato.isEmpty ? '' : (stato.single.widget as Text).data})');
  }

  testWidgets(
    'NLA, password sbagliata, appunti nei due versi, video fermato a mano e dalla disconnessione',
    (t) async {
      final porta = int.parse(PredefinitiRdp.porta);
      final impronta = await sondaImprontaRdp(host: PredefinitiRdp.host, porta: porta, nla: true);
      expect(impronta, startsWith('SHA256:'));

      // Password sbagliata: l'app deve riconoscerla come tale e richiederla.
      Object? rifiuto;
      try {
        final d = await DesktopRdp.connetti(
          p: ParametriRdp(
            host: PredefinitiRdp.host,
            porta: porta,
            improntaCertificato: impronta,
            utente: PredefinitiRdp.utente,
            password: 'sbagliata',
            nla: true,
            appunti: '',
          ),
          larghezza: 1280,
          altezza: 800,
          scala: 100,
        );
        await d.chiudi();
      } catch (e) {
        rifiuto = e;
      }
      expect(rifiuto, isNotNull);
      expect(accessoRifiutato(rifiuto!), isTrue, reason: testoErrore(rifiuto));

      final registratore = ComandiRegistrazione();
      final chiusa = ValueNotifier(false);
      final misura = ValueNotifier(const Size(1000, 700));
      Size remoto() {
        final img = t.widget<RawImage>(find.byKey(const Key('rdp-immagine'))).image!;
        return Size(img.width.toDouble(), img.height.toDouble());
      }

      await t.pumpWidget(
        MaterialApp(
          // Lo spazio del desktop ha i pixel chiesti anche se la finestra di prova e' piu' piccola.
          home: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            minHeight: 0,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: ValueListenableBuilder(
              valueListenable: misura,
              builder: (_, m, pagina) => SizedBox(
                width: m.width / t.view.devicePixelRatio,
                height: m.height / t.view.devicePixelRatio + kToolbarHeight,
                child: pagina,
              ),
              child: PaginaDesktopRdp(registratore: registratore, chiusa: chiusa),
            ),
          ),
        ),
      );
      // Appunti svuotati: all'accesso il server chiede quel testo vuoto, e non deve ricevere un altro annuncio.
      await Clipboard.setData(const ClipboardData(text: String.fromEnvironment('OSF_PRIMA')));
      await t.enterText(find.byKey(const Key('rdp:impronta certificato')), impronta);
      await t.tap(find.byKey(const Key('connetti-rdp')));
      await attendi(t, () => find.byKey(const Key('rdp-immagine')).evaluate().isNotEmpty, 'primo fotogramma');

      // Il desktop nasce alla misura del riquadro e la segue senza riconnettersi.
      expect(remoto(), const Size(1000, 700));
      misura.value = const Size(1280, 800);
      await attendi(t, () => remoto() == misura.value, 'risoluzione nuova', secondi: 120);

      // Primo video durante l'accesso, mentre lo schermo cambia; si ferma a mano.
      const primo = '$cartella/a-mano.mp4';
      await registratore.registra!(primo);
      expect(registratore.registrazione.value, primo);
      // Il video ha una sola risoluzione: il cambio aspetta la fine.
      misura.value = const Size(1100, 700);
      await t.pump(const Duration(seconds: 1));
      for (var i = 0; i < 80; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(registratore.fermaRegistrazione!(), isTrue);
      expect(registratore.registrazione.value, isNull);
      expect(remoto(), const Size(1280, 800));
      await attendi(t, () => remoto() == misura.value, 'risoluzione rinviata', secondi: 60);
      misura.value = const Size(1280, 800);
      await attendi(t, () => remoto() == misura.value, 'risoluzione di prima', secondi: 60);

      // Secondo video a schermo probabilmente fermo: il file nasce comunque con l'immagine attuale e
      // lo completa la disconnessione.
      const secondo = '$cartella/disconnesso.mp4';
      await registratore.registra!(secondo);
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }

      // Appunti con Windows vero: il testo copiato qui da clip.exe arriva al desktop remoto, che ne
      // copia un altro (processo avviato all'accesso da tool/prova_video_rdp.ps1), e quello torna qui.
      // Il primo accesso di un utente nuovo e' lento: l'attesa del desktop non fa parte della prova.
      await attendi(t, () => File(diario).existsSync(), 'accesso al desktop remoto', secondi: 300);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      String? copiato;
      Future<void> rispostaDalServer(int decimi) async {
        copiato = null;
        for (var i = 0; i < decimi && copiato != 'appunti dal server'; i++) {
          await t.pump(const Duration(milliseconds: 100));
          copiato = await leggiAppunti();
        }
      }

      await copiaDaFuori('appunti dal pc');
      await t.tap(find.byKey(const Key('rdp-immagine')));
      await rispostaDalServer(600);
      expect(copiato, 'appunti dal server', reason: 'app ${t.binding.lifecycleState}, focus su $primaryFocus');

      // Bloccata (R15) gli appunti non passano, nemmeno con un clic; sbloccata sì.
      chiusa.value = true;
      await copiaDaFuori('appunti dal pc');
      await t.tap(find.byKey(const Key('rdp-immagine')));
      await rispostaDalServer(60);
      expect(copiato, 'appunti dal pc');
      chiusa.value = false;
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.byKey(const Key('rdp-immagine')));
      await rispostaDalServer(300);
      expect(copiato, 'appunti dal server', reason: 'app ${t.binding.lifecycleState}, focus su $primaryFocus');

      // La pagina e' piu' larga della finestra di prova: il pulsante non si raggiunge con un clic.
      t.widget<TextButton>(find.widgetWithText(TextButton, 'Disconnetti')).onPressed!();
      await attendi(t, () => find.textContaining('Disconnesso').evaluate().isNotEmpty, 'chiusura');
      expect(registratore.registrazione.value, isNull);
      for (final f in [primo, secondo]) {
        expect(File(f).lengthSync(), greaterThan(1000), reason: f);
      }
      await t.pumpWidget(const SizedBox());
    },
    skip: cartella.isEmpty || !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
