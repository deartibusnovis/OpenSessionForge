// Tema scuro della 0.1, preso dal mockup della finestra principale (palette, font, misure).
// Della personalizzazione dell'aspetto (R16) ci sono i caratteri (caratteri.dart); colori e misure sono fissi qui.

import 'package:material_ui/material_ui.dart';
import 'package:osf_app/caratteri.dart';
import 'package:xterm/xterm.dart';

/// Colori del mockup.
abstract final class Osf {
  static const sfondo = Color(0xFF0F1115);
  static const centro = Color(0xFF0B0D11);
  static const barra = Color(0xFF13161D);
  static const pannello = Color(0xFF161922);
  static const rialzato = Color(0xFF1D222C);
  static const bordo = Color(0xFF262B36);
  static const bordoForte = Color(0xFF2C3240);
  static const bordoMenu = Color(0xFF3A4150);
  static const hover = Color(0xFF1F2430);
  static const selezione = Color(0xFF1C2A40);

  static const testo = Color(0xFFE6E9EF);
  static const attenuato = Color(0xFF9AA3B2);
  static const tenue = Color(0xFF8B93A3);

  static const accento = Color(0xFF7CB7FF);
  static const primario = Color(0xFF2563EB);
  static const focus = Color(0xFF3B82F6);
  static const errore = Color(0xFFF85149);

  /// Fondo sotto un testo bianco.
  static const rossoPieno = Color(0xFFB62324);

  static const cartella = Color(0xFFE3B341);
  static const ssh = Color(0xFF7CB7FF);
  static const rdp = Color(0xFFC39BFF);
  static const sftp = Color(0xFF5FD3BC);
  static const sovrascritto = Color(0xFFF0883E);
  static const verde = Color(0xFF3FB950);
  static const verdeSfondo = Color(0xFF10291A);
  static const bluSfondo = Color(0xFF13243A);

  /// Sfondo di una sessione scollegata: quello che diventa `centro` dentro `Spento`.
  static const spento = Color(0xFF222222);
  static const spentoAttivo = Color(0xFF333333);

  /// Voce dell'elenco disattivata.
  static const disattivato = Color(0xFF6F7786);
  static const grigio = Color(0xFF9E9E9E);

  static const ui = 'Inter';
  static const mono = 'JetBrains Mono';
  static const raggio = 6.0;
}

/// Colore dell'icona per protocollo.
Color coloreProtocollo(String protocollo) => switch (protocollo) {
  'RDP' => Osf.rdp,
  'SFTP' => Osf.sftp,
  _ => Osf.ssh,
};

IconData iconaProtocollo(String protocollo) => switch (protocollo) {
  'RDP' => Icons.desktop_windows_outlined,
  'SFTP' => Icons.drive_file_move_outlined,
  _ => Icons.terminal,
};

/// Segue i caratteri scelti in Opzioni: va ricreato quando cambiano.
ThemeData temaOsf() {
  final stileMenu = stileCarattere(caratteri.value.menu);
  final schema = ColorScheme.fromSeed(seedColor: Osf.primario, brightness: Brightness.dark).copyWith(
    primary: Osf.primario,
    onPrimary: Colors.white,
    secondary: Osf.accento,
    surface: Osf.pannello,
    onSurface: Osf.testo,
    onSurfaceVariant: Osf.attenuato,
    surfaceContainerHighest: Osf.rialzato,
    surfaceContainerHigh: Osf.rialzato,
    surfaceContainer: Osf.pannello,
    outline: Osf.bordoForte,
    outlineVariant: Osf.bordo,
    error: Osf.errore,
  );
  final forma = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Osf.raggio));
  final base = ThemeData(useMaterial3: true, brightness: Brightness.dark, colorScheme: schema, fontFamily: Osf.ui);
  return base.copyWith(
    scaffoldBackgroundColor: Osf.centro,
    canvasColor: Osf.pannello,
    dividerColor: Osf.bordo,
    visualDensity: VisualDensity.compact,
    textTheme: base.textTheme.apply(bodyColor: Osf.testo, displayColor: Osf.testo),
    dividerTheme: const DividerThemeData(color: Osf.bordo, space: 1, thickness: 1),
    appBarTheme: const AppBarTheme(
      backgroundColor: Osf.barra,
      foregroundColor: Osf.testo,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 40,
      titleTextStyle: TextStyle(fontFamily: Osf.ui, fontSize: 13, fontWeight: FontWeight.w600, color: Osf.testo),
      shape: Border(bottom: BorderSide(color: Osf.bordo)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Osf.primario,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: forma,
        textStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Osf.testo,
        backgroundColor: Osf.rialzato,
        side: const BorderSide(color: Osf.bordoForte),
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: forma,
        textStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 13, fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Osf.accento,
        minimumSize: const Size(0, 32),
        shape: forma,
        textStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 13, fontWeight: FontWeight.w500),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: Osf.attenuato, shape: forma),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: Osf.centro,
      hintStyle: const TextStyle(color: Osf.tenue, fontSize: 13),
      labelStyle: const TextStyle(color: Osf.attenuato, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Osf.raggio),
        borderSide: const BorderSide(color: Osf.bordoForte),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Osf.raggio),
        borderSide: const BorderSide(color: Osf.bordoForte),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Osf.raggio),
        borderSide: const BorderSide(color: Osf.focus),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Osf.pannello,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Osf.bordoMenu),
      ),
      titleTextStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 15, fontWeight: FontWeight.w600, color: Osf.testo),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Osf.rialzato,
        borderRadius: BorderRadius.circular(Osf.raggio),
        border: Border.all(color: Osf.bordoMenu),
      ),
      textStyle: const TextStyle(fontFamily: Osf.ui, fontSize: 12, color: Osf.testo),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Osf.rialzato,
      contentTextStyle: TextStyle(fontFamily: Osf.ui, fontSize: 13, color: Osf.testo),
    ),
    menuTheme: const MenuThemeData(
      style: MenuStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4))),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        textStyle: WidgetStatePropertyAll(stileMenu),
        minimumSize: WidgetStatePropertyAll(Size(0, altezzaVoceMenu())),
        // L'altezza e' gia' quella voluta: la densita' compatta la ridurrebbe ancora.
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Osf.pannello,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (stati) => stileMenu.copyWith(color: stati.contains(WidgetState.disabled) ? Osf.tenue : Osf.testo),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Osf.raggio),
        side: const BorderSide(color: Osf.bordoMenu),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(Osf.bordoForte),
      radius: const Radius.circular(4),
      thickness: WidgetStateProperty.all(6),
    ),
  );
}

const temaTerminale = TerminalTheme(
  cursor: Osf.accento,
  selection: Color(0x553B82F6),
  foreground: Color(0xFFD6DAE2),
  background: Osf.centro,
  black: Color(0xFF1D222C),
  red: Color(0xFFF85149),
  green: Color(0xFF3FB950),
  yellow: Color(0xFFE3B341),
  blue: Color(0xFF58A6FF),
  magenta: Color(0xFFC39BFF),
  cyan: Color(0xFF39C5CF),
  white: Color(0xFFC9D1D9),
  brightBlack: Color(0xFF6E7681),
  brightRed: Color(0xFFFF7B72),
  brightGreen: Color(0xFF56D364),
  brightYellow: Color(0xFFF0C674),
  brightBlue: Color(0xFF7CB7FF),
  brightMagenta: Color(0xFFD2A8FF),
  brightCyan: Color(0xFF56D4DD),
  brightWhite: Color(0xFFF0F6FC),
  searchHitBackground: Color(0xFFE3B341),
  searchHitBackgroundCurrent: Color(0xFF3FB950),
  searchHitForeground: Color(0xFF0B0D11),
);

/// Etichetta "badge" (origine di una proprieta', protocollo...).
class Etichetta extends StatelessWidget {
  const Etichetta(this.testo, {super.key, this.colore = Osf.attenuato, this.sfondo = Osf.rialzato});

  final String testo;
  final Color colore;
  final Color sfondo;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: sfondo, borderRadius: BorderRadius.circular(4)),
      child: Text(
        testo,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: colore),
      ),
    );
  }
}

/// Inserisce spazio verticale tra i campi di un form in dialogo, così etichette e testi di aiuto
/// non si sovrappongono al campo successivo.
List<Widget> campiSpaziati(List<Widget> campi, {double spazio = 14}) {
  final out = <Widget>[];
  for (var i = 0; i < campi.length; i++) {
    if (i > 0) out.add(SizedBox(height: spazio));
    out.add(campi[i]);
  }
  return out;
}
