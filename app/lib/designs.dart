import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Die Farben des Logos, siehe scripts/logo.py.
const logoBlue = Color(0xFF0066FF), logoCyan = Color(0xFF00D2FF);

/// Rundung der Sprechblasen.
enum BubbleShape { round, soft, square }

/// Alle Themes. Der Schlüssel wird gespeichert, das erste ist der Standard.
const designs = <String, Design>{
  'classic': Classic(),
  'expressive': Expressive(),
  'stream': Stream(),
  'float': Float(),
};

/// Ein Theme: Formen, Schrift und wie aus der Akzentfarbe alle anderen Farben
/// entstehen. Akzent, Modus und die übrigen Einstellungen gelten in jedem Theme.
abstract class Design {
  const Design(this.name);

  /// Wird nicht übersetzt.
  final String name;

  ThemeData build(Color accent, Brightness brightness, {bool black = false});

  double radius(BubbleShape shape);
  Color ownBubble(ColorScheme s, Color accent);
  Color otherBubble(ColorScheme s);
  Color chatBackground(ColorScheme s, Color accent);

  /// Ob Blasen derselben Person an ihrer Seite zu einer Gruppe zusammenrücken.
  bool get joined => false;

  /// Siehe [DesignParts.stream] und [DesignParts.floating].
  bool get stream => false;
  bool get floating => false;
}

/// Was ein Theme an eigenen Bausteinen ändert, siehe parts.dart. Ohne Angabe
/// gilt das Aussehen des Standard-Themes.
class DesignParts extends ThemeExtension<DesignParts> {
  const DesignParts(
      {this.raised, this.stream = false, this.floating = false, this.field, this.send, this.topBar, this.navigation});

  /// Farbe von Flächen, die auf der Seite liegen. Gesetzt heißt auch: Listen
  /// stehen in abgerundeten Gruppen.
  final Color? raised;

  /// Nachrichten stehen ohne Blasen untereinander, mit Bild und Name am Anfang
  /// einer Folge. Bilder sind eckig, Linien trennen, was zusammengehört.
  final bool stream;

  /// Kopfzeile, Eingabefeld und Navigation schweben, der Inhalt scrollt dahinter durch.
  final bool floating;

  /// Vom Nutzer gewählte Farben einzelner Bereiche. Ohne Angabe gelten die des Themes.
  final Color? field, send, topBar, navigation;

  /// Die Formen und Federn von Material 3 Expressive.
  bool get expressive => raised != null && !floating;

  /// Schatten von allem, was schwebt.
  static const shadow = Color(0x55000000);

  static DesignParts of(BuildContext context) => ofTheme(Theme.of(context));
  static DesignParts ofTheme(ThemeData t) => t.extension<DesignParts>() ?? const DesignParts();

  @override
  DesignParts copyWith(
          {Color? raised, bool? stream, bool? floating, Color? field, Color? send, Color? topBar, Color? navigation}) =>
      DesignParts(
          raised: raised ?? this.raised,
          stream: stream ?? this.stream,
          floating: floating ?? this.floating,
          field: field ?? this.field,
          send: send ?? this.send,
          topBar: topBar ?? this.topBar,
          navigation: navigation ?? this.navigation);

  @override
  DesignParts lerp(DesignParts? other, double t) {
    final near = t < 0.5 ? this : other ?? this;
    return near.copyWith(raised: Color.lerp(raised, other?.raised, t));
  }
}

/// Aus dem Blau des Logos allein entstehen violette Flächen. Darum kommen die
/// Töne dort aus der Mitte seines Verlaufs, dazu Cyan als zweite Farbe.
ColorScheme _scheme(Color accent, Brightness brightness, DynamicSchemeVariant variant) {
  ColorScheme from(Color c) => ColorScheme.fromSeed(seedColor: c, brightness: brightness, dynamicSchemeVariant: variant);
  if (accent == Colors.black) return _grey(from(accent));
  if (accent != logoBlue) return from(accent);
  final s = from(Color.lerp(logoBlue, logoCyan, 0.5)!), c = from(logoCyan);
  return s.copyWith(
      primary: brightness == Brightness.light ? logoBlue : null,
      tertiary: c.primary,
      onTertiary: c.onPrimary,
      tertiaryContainer: c.primaryContainer,
      onTertiaryContainer: c.onPrimaryContainer);
}

/// Schwarz als Akzent heißt: gar keine Farbe. Im Dunkeln wird daraus Weiß.
ColorScheme _grey(ColorScheme s) {
  Color grey(Color c) => HSLColor.fromColor(c).withSaturation(0).toColor();
  final dark = s.brightness == Brightness.dark;
  return s.copyWith(
    primary: dark ? Colors.white : Colors.black,
    onPrimary: dark ? Colors.black : Colors.white,
    primaryContainer: grey(s.primaryContainer),
    onPrimaryContainer: grey(s.onPrimaryContainer),
    primaryFixedDim: grey(s.primaryFixedDim),
    secondaryContainer: dark ? const Color(0xFF404040) : grey(s.secondaryContainer),
    onSecondaryContainer: grey(s.onSecondaryContainer),
    tertiaryContainer: grey(s.tertiaryContainer),
    onTertiaryContainer: grey(s.onTertiaryContainer),
    surface: grey(s.surface),
    surfaceBright: grey(s.surfaceBright),
    surfaceContainerLowest: grey(s.surfaceContainerLowest),
    surfaceContainerLow: grey(s.surfaceContainerLow),
    surfaceContainer: grey(s.surfaceContainer),
    surfaceContainerHigh: grey(s.surfaceContainerHigh),
    surfaceContainerHighest: grey(s.surfaceContainerHighest),
    onSurface: grey(s.onSurface),
    onSurfaceVariant: grey(s.onSurfaceVariant),
    outlineVariant: grey(s.outlineVariant),
  );
}

/// Heller beziehungsweise dunkler Ton der Akzentfarbe.
Color _tone(ColorScheme s, Color accent, {required (double, double) light, required (double, double) dark}) {
  final h = HSLColor.fromColor(accent);
  final (most, lightness) = s.brightness == Brightness.dark ? dark : light;
  return h.withSaturation(h.saturation.clamp(0, most)).withLightness(lightness).toColor();
}

/// Wie gut sich zwei Farben unterscheiden, von 1 bis 21.
double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Schwarz oder Weiß, je nachdem, was auf [ground] besser zu lesen ist.
Color inkOn(Color ground) => contrast(Colors.white, ground) >= contrast(Colors.black, ground) ? Colors.white : Colors.black;

/// Farbe eines Symbols auf [ground]. Symbolen reicht weniger Kontrast als Text, Weiß wirkt dort ruhiger.
Color iconOn(Color ground) => contrast(Colors.white, ground) >= 3 ? Colors.white : Colors.black;

/// Eine Stufe dunkler als [surface], im Dunkeln heller.
Color _step(Brightness brightness, Color surface, double a) => Color.alphaBlend(
    (brightness == Brightness.dark ? Colors.white : Colors.black).withValues(alpha: a), surface);

/// Neutrale Flächen in Stufen von [surface], Farbe kommt nur vom Akzent.
ColorScheme _calm(Color accent, Brightness brightness, Color surface) {
  final dark = brightness == Brightness.dark;
  final base = _scheme(accent, brightness, DynamicSchemeVariant.tonalSpot);
  Color step(double a) => _step(brightness, surface, a);
  return base.copyWith(
    // Eine sehr helle eigene Farbe wäre auf Weiß nicht zu lesen, dann gilt ihr dunklerer Ton.
    primary: dark || contrast(accent, surface) < 4 ? base.primary : accent,
    surface: surface,
    surfaceContainerLowest: surface,
    surfaceContainerLow: step(0.03),
    surfaceContainer: step(0.04),
    surfaceContainerHigh: step(0.06),
    surfaceContainerHighest: step(0.08),
    onSurface: dark ? const Color(0xFFE7EBF1) : const Color(0xFF111B2B),
    onSurfaceVariant: dark ? const Color(0xFFB0B9C5) : const Color(0xFF556070),
    outlineVariant: step(0.12),
  );
}

/// Das Standard-Theme: ruhige, neutrale Flächen und kräftiger Akzent.
class Classic extends Design {
  const Classic() : super('Standard');

  @override
  double radius(BubbleShape shape) =>
      switch (shape) { BubbleShape.round => 18, BubbleShape.soft => 12, BubbleShape.square => 4 };

  @override
  Color ownBubble(ColorScheme s, Color accent) => _tone(s, accent, light: (0.85, 0.88), dark: (0.55, 0.21));

  @override
  Color otherBubble(ColorScheme s) => s.brightness == Brightness.dark ? s.surfaceContainerHighest : s.surface;

  @override
  Color chatBackground(ColorScheme s, Color accent) => _tone(s, accent, light: (0.45, 0.955), dark: (0.25, 0.07));

  @override
  ThemeData build(Color accent, Brightness brightness, {bool black = false}) {
    final dark = brightness == Brightness.dark;
    final surface = dark ? (black ? Colors.black : const Color(0xFF11151B)) : Colors.white;
    final scheme = _calm(accent, brightness, surface);
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: surface,
      appBarTheme: AppBarTheme(centerTitle: false, backgroundColor: surface, surfaceTintColor: Colors.transparent),
      navigationBarTheme: NavigationBarThemeData(backgroundColor: surface, elevation: 0, height: 68),
      navigationRailTheme: NavigationRailThemeData(backgroundColor: scheme.surfaceContainerLow),
      floatingActionButtonTheme:
          FloatingActionButtonThemeData(backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: _step(brightness, surface, 0.02)),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              minimumSize: const Size(64, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)))),
    );
  }
}

/// Material 3 Expressive: getönte Flächen, kräftige Farben, große Rundungen
/// und Knöpfe, die beim Drücken ihre Form ändern.
class Expressive extends Design {
  const Expressive() : super('Material 3 Expressive');

  @override
  bool get joined => true;

  @override
  double radius(BubbleShape shape) =>
      switch (shape) { BubbleShape.round => 26, BubbleShape.soft => 20, BubbleShape.square => 10 };

  @override
  Color ownBubble(ColorScheme s, Color accent) => s.brightness == Brightness.dark
      ? s.primaryContainer
      : Color.lerp(s.primaryContainer, s.primaryFixedDim, 0.5)!;

  @override
  Color otherBubble(ColorScheme s) => s.surface;

  @override
  Color chatBackground(ColorScheme s, Color accent) => s.surfaceContainerLow;

  @override
  ThemeData build(Color accent, Brightness brightness, {bool black = false}) {
    const variant = StyleVariant.material3Expressive;
    final dark = brightness == Brightness.dark;
    final base = _scheme(accent, brightness, DynamicSchemeVariant.vibrant);
    // Die Seite ist getönt, was darauf liegt, hebt sich davon ab. surface ist in
    // dieser App die Farbe des Aufliegenden: Blasen, Eingabezeile, Listen.
    final page = dark ? (black ? Colors.black : base.surfaceContainerLowest) : base.surfaceContainer;
    final raised = dark ? base.surfaceContainer : base.surfaceBright;
    final scheme = base.copyWith(surface: raised, surfaceContainerLow: page);
    const thumb = WidgetStateProperty<Icon?>.fromMap({WidgetState.selected: Icon(Icons.check), WidgetState.any: Icon(Icons.close)});
    // Leisten bekommen ihren Schriftstil fertig, sie fragen nicht selbst nach dem betonten.
    // Die Maße kommen zuerst: Sie erben nichts und würden Schriftart und Farbe sonst verwerfen.
    TextStyle style(TextStyle? size, Color color) =>
        size!.merge(Typography.mountainView.titleLarge).copyWith(color: color);
    const sizes = Typography.englishLike2025;
    final label = style(sizes.labelMedium, scheme.onSurfaceVariant);
    final active = style(sizes.labelMediumEmphasized, scheme.onSurface);
    return ThemeData(
      colorScheme: scheme,
      extensions: [DesignParts(raised: raised)],
      typography: Typography.material2025(platform: TargetPlatform.android, colorScheme: scheme),
      scaffoldBackgroundColor: page,
      appBarTheme: AppBarTheme(
          centerTitle: false,
          backgroundColor: page,
          surfaceTintColor: Colors.transparent,
          titleTextStyle: style(sizes.headlineSmallEmphasized, scheme.onSurface)),
      // Auf Android ist das der übliche Übergang, dort mit Vorschau beim Zurückwischen.
      pageTransitionsTheme: PageTransitionsTheme(builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(fallbackColor: page),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(backgroundColor: page),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(backgroundColor: page),
      }),
      navigationBarTheme: NavigationBarThemeData(
          backgroundColor: page,
          elevation: 0,
          height: 64,
          labelTextStyle: WidgetStateProperty.fromMap({WidgetState.selected: active, WidgetState.any: label})),
      navigationRailTheme: NavigationRailThemeData(
          backgroundColor: page, selectedLabelTextStyle: active, unselectedLabelTextStyle: label),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
          variant: variant, backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary),
      iconButtonTheme: const IconButtonThemeData(variant: variant),
      filledButtonTheme: const FilledButtonThemeData(variant: variant),
      outlinedButtonTheme: const OutlinedButtonThemeData(variant: variant),
      elevatedButtonTheme: const ElevatedButtonThemeData(variant: variant),
      textButtonTheme: const TextButtonThemeData(variant: variant),
      // Ausgewähltes wird rund, der Rest bleibt eckiger.
      chipTheme: ChipThemeData(
          shape: WidgetStateOutlinedBorder.resolveWith((states) => states.contains(WidgetState.selected)
              ? const StadiumBorder()
              : RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)))),
      switchTheme: const SwitchThemeData(thumbIcon: thumb),
      // ignore: deprecated_member_use, der Schalter für das neue Aussehen, bis es Standard wird
      sliderTheme: const SliderThemeData(year2023: false),
      // ignore: deprecated_member_use
      progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
      popupMenuTheme:
          PopupMenuThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), color: scheme.surfaceContainerHigh),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: dark ? base.surfaceContainerLow : page),
      snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
      inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
    );
  }
}

/// Ein durchgehender Strom aus Text statt Blasen, eckig, dicht und mit feinen
/// Linien. Zeigt am meisten auf einmal, gut für Gruppen und am Computer.
class Stream extends Design {
  const Stream() : super('Stream');

  @override
  bool get stream => true;

  /// Gilt hier nur für Bilder, Blasen gibt es keine.
  @override
  double radius(BubbleShape shape) => 6;

  @override
  Color ownBubble(ColorScheme s, Color accent) => s.surface;

  @override
  Color otherBubble(ColorScheme s) => s.surface;

  @override
  Color chatBackground(ColorScheme s, Color accent) => s.surface;

  @override
  ThemeData build(Color accent, Brightness brightness, {bool black = false}) {
    final page = brightness == Brightness.dark ? (black ? Colors.black : const Color(0xFF15171B)) : Colors.white;
    final scheme = _calm(accent, brightness, page);
    RoundedRectangleBorder corners(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
    final line = BorderSide(color: scheme.outlineVariant);
    final button = ButtonStyle(shape: WidgetStatePropertyAll(corners(6)));
    return ThemeData(
      colorScheme: scheme,
      extensions: const [DesignParts(stream: true)],
      scaffoldBackgroundColor: page,
      appBarTheme: AppBarTheme(
          centerTitle: false,
          backgroundColor: page,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          shape: Border(bottom: line)),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
      navigationBarTheme:
          NavigationBarThemeData(backgroundColor: page, elevation: 0, height: 60, indicatorShape: corners(6)),
      navigationRailTheme:
          NavigationRailThemeData(backgroundColor: scheme.surfaceContainerLow, indicatorShape: corners(6)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary, elevation: 0, shape: corners(8)),
      chipTheme: ChipThemeData(shape: corners(4), side: line),
      iconButtonTheme: IconButtonThemeData(style: button),
      textButtonTheme: TextButtonThemeData(style: button),
      outlinedButtonTheme: OutlinedButtonThemeData(style: button),
      elevatedButtonTheme: ElevatedButtonThemeData(style: button),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 48), shape: corners(6))),
      popupMenuTheme: PopupMenuThemeData(shape: corners(6), color: scheme.surfaceContainerHigh),
      dialogTheme: DialogThemeData(shape: corners(8)),
      bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: page,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(8)))),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: corners(6)),
      inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(6))),
    );
  }
}

/// Alles schwebt: Kopfzeile, Eingabefeld und Navigation sind eigene runde
/// Leisten über dem Inhalt, jeder Chat ist eine Karte.
class Float extends Design {
  const Float() : super('Float');

  @override
  bool get floating => true;

  @override
  double radius(BubbleShape shape) =>
      switch (shape) { BubbleShape.round => 22, BubbleShape.soft => 17, BubbleShape.square => 8 };

  @override
  Color ownBubble(ColorScheme s, Color accent) => _tone(s, accent, light: (0.9, 0.87), dark: (0.55, 0.22));

  @override
  Color otherBubble(ColorScheme s) => s.surface;

  @override
  Color chatBackground(ColorScheme s, Color accent) => _tone(s, accent, light: (0.4, 0.935), dark: (0.2, 0.055));

  @override
  ThemeData build(Color accent, Brightness brightness, {bool black = false}) {
    final dark = brightness == Brightness.dark;
    final page = dark ? (black ? Colors.black : const Color(0xFF0B0E12)) : const Color(0xFFEEF1F5);
    final raised = dark ? (black ? const Color(0xFF17191D) : const Color(0xFF1C2027)) : Colors.white;
    // surface ist wie in Material 3 Expressive die Farbe des Aufliegenden.
    final scheme = _calm(accent, brightness, raised).copyWith(surfaceContainerLow: page);
    RoundedRectangleBorder corners(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
    return ThemeData(
      colorScheme: scheme,
      extensions: [DesignParts(raised: raised, floating: true)],
      scaffoldBackgroundColor: page,
      appBarTheme: AppBarTheme(
          centerTitle: false, backgroundColor: page, surfaceTintColor: Colors.transparent, scrolledUnderElevation: 0),
      navigationBarTheme: NavigationBarThemeData(backgroundColor: raised, elevation: 0, height: 62),
      navigationRailTheme: NavigationRailThemeData(backgroundColor: raised),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary, shape: const CircleBorder()),
      chipTheme: ChipThemeData(shape: const StadiumBorder(), side: BorderSide.none, backgroundColor: raised),
      popupMenuTheme: PopupMenuThemeData(shape: corners(20), color: raised),
      dialogTheme: DialogThemeData(shape: corners(28), backgroundColor: raised),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: raised),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: corners(20)),
      inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(16))),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 52), shape: const StadiumBorder())),
    );
  }
}
