import 'dart:async';

import 'package:matrix/matrix.dart' show Client, UserId;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/i18n.dart';
import 'designs.dart';

export 'designs.dart' show BubbleShape, Design, contrast, designs, iconOn, inkOn, logoBlue;

enum Look { system, light, dark, black }

/// Was sich einzeln färben lässt. Der Name wird gespeichert.
enum Part {
  accent('Accent'),
  bubble('Your bubbles'),
  otherBubble('Their bubbles'),
  background('Background'),
  field('Text field'),
  send('Send button'),
  topBar('Top bar'),
  navigation('Navigation bar');

  const Part(this.label);

  /// Englisch, für tr().
  final String label;

  /// In Themes ohne Blasen gibt es nichts zu färben.
  bool get needsBubbles => this == bubble || this == otherBubble;

  Map<String, (Color, Color)?> get _palette => switch (this) {
        accent => {for (final MapEntry(:key, :value) in accents.entries) key: (value, value)},
        send => {automatic: null, for (final MapEntry(:key, :value) in accents.entries) key: (value, value)},
        bubble => bubbleColors,
        background => backgrounds,
        otherBubble || field || topBar || navigation => surfaces,
      };
}

/// Ohne eigene Farbe entscheidet das Theme.
const automatic = 'Same as theme';

const accents = <String, Color>{
  'Blue': logoBlue,
  'Green': Color(0xFF17825B),
  'Red': Color(0xFFC62F3B),
  'Orange': Color(0xFFBF5410),
  'Purple': Color(0xFF7A45C7),
  'Contrast': Colors.black,
  'Lagoon': Color(0xFF16788A),
  'Ink': Color(0xFF2F5BA8),
  'Plum': Color(0xFF7A3E6C),
  'Apricot': Color(0xFFC65A25),
  'Mustard': Color(0xFF96690A),
  'Graphite': Color(0xFF56606B),
  'Paper': Color(0xFF8A5A2B),
};

/// Farbe der eigenen Sprechblasen: hell und dunkel.
const bubbleColors = <String, (Color, Color)?>{
  'Same as accent': null,
  ..._tints,
  'Sand': (Color(0xFFF1E7CB), Color(0xFF4C4120)),
  'Paper': (Color(0xFFEBDDC0), Color(0xFF3A3024)),
};

const _tints = <String, (Color, Color)>{
  'Sky': (Color(0xFFD7E8FA), Color(0xFF1D3F63)),
  'Mint': (Color(0xFFD6F2DC), Color(0xFF144D3A)),
  'Rosé': (Color(0xFFFADADC), Color(0xFF5C282E)),
  'Peach': (Color(0xFFFBE0D2), Color(0xFF5B3322)),
  'Lilac': (Color(0xFFE9DEF7), Color(0xFF432F5E)),
  'Contrast': (Color(0xFFDEDEDE), Color(0xFF383838)),
};

/// Farben für Flächen der Oberfläche: hell und dunkel.
const surfaces = <String, (Color, Color)?>{
  automatic: null,
  ..._tints,
  'White': (Colors.white, Colors.black),
};

/// Chat-Hintergründe: hell und dunkel.
const backgrounds = <String, (Color, Color)?>{
  'Same as accent': null,
  'Sky': (Color(0xFFE2ECF5), Color(0xFF11233A)),
  'Sage': (Color(0xFFE3ECE2), Color(0xFF10281A)),
  'Rosé': (Color(0xFFF6E7E7), Color(0xFF32181C)),
  'Peach': (Color(0xFFF8EADF), Color(0xFF2F1F10)),
  'Lilac': (Color(0xFFEEE8F6), Color(0xFF241A37)),
  'Mist': (Color(0xFFEDF0F2), Color(0xFF171C21)),
  'White': (Colors.white, Colors.black),
  'Linen': (Color(0xFFF2EDE4), Color(0xFF0E1413)),
  'Paper': (Color(0xFFEEE4D0), Color(0xFF15110C)),
};

/// Stehen nicht mehr zur Auswahl. Wer eine davon hat, behält sie.
const _retired = {'Lagoon', 'Ink', 'Plum', 'Apricot', 'Mustard', 'Graphite', 'Paper', 'Sand', 'Linen'};

/// Ein eigenes Bild als Hintergrund, dahinter steht seine Adresse, siehe Store.pictures.
const picturePrefix = 'picture:';

final _hex = RegExp(r'^#[0-9A-F]{6}$');

/// Eine eigene Farbe als Text, so wird sie gespeichert.
String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Liest #RRGGBB. Alles andere ist keine eigene Farbe.
Color? ownColor(String? name) =>
    name != null && _hex.hasMatch(name) ? Color(0xFF000000 | int.parse(name.substring(1), radix: 16)) : null;

/// Wie eine Auswahl heißt. Weiß und Schwarz tauschen im Dunkeln die Rollen, also auch die Namen.
String colorLabel(Part part, String name, Brightness brightness) {
  final dark = brightness == Brightness.dark, strong = part == Part.accent || part == Part.send;
  if (name.startsWith(picturePrefix)) return tr('Your picture');
  return switch (name) {
    'Contrast' when strong => dark ? tr('White') : tr('Black'),
    'Contrast' || 'Mist' => tr('Gray'),
    'White' => dark ? tr('Black') : tr('White'),
    'Sky' => tr('Blue'),
    'Mint' || 'Sage' => tr('Green'),
    'Rosé' => tr('Red'),
    'Peach' => tr('Orange'),
    'Lilac' => tr('Purple'),
    _ => tr(name),
  };
}

final _onColor = Expando<Map<Color, ThemeData>>();

/// [t] für alles, was auf [ground] steht. Ist dort etwas nicht zu lesen, bekommt es passende Farben.
ThemeData onColor(ThemeData t, Color ground) {
  final s = t.colorScheme;
  final fits = contrast(s.onSurface, ground) >= 4.5;
  if (fits && contrast(s.onSurfaceVariant, ground) >= 4.5 && contrast(s.primary, ground) >= 3) return t;
  return (_onColor[t] ??= {})[ground] ??= () {
    final text = fits ? s.onSurface : inkOn(ground);
    Color step(double a) => Color.alphaBlend(text.withValues(alpha: a), ground);
    final soft = contrast(step(0.75), ground) >= 4.5 ? step(0.75) : text;
    final accent = contrast(s.primary, ground) >= 3 ? s.primary : text;
    return t.copyWith(
        colorScheme: s.copyWith(
          brightness: text.computeLuminance() > 0.5 ? Brightness.dark : Brightness.light,
          primary: accent,
          onPrimary: accent == text ? ground : null,
          surface: ground,
          surfaceContainerLowest: ground,
          surfaceContainerLow: step(0.03),
          surfaceContainer: step(0.04),
          surfaceContainerHigh: step(0.06),
          surfaceContainerHighest: step(0.08),
          onSurface: text,
          onSurfaceVariant: soft,
          secondaryContainer: step(0.1),
          onSecondaryContainer: text,
          outline: step(0.5),
          outlineVariant: step(0.15),
          error: contrast(s.error, ground) >= 3 ? null : text,
        ),
        hintColor: soft,
        iconTheme: t.iconTheme.copyWith(color: text),
        textTheme: t.textTheme.apply(bodyColor: text, displayColor: text));
  }();
}

/// Darstellung, auf allen Geräten gleich. Lokal gespeichert, damit sie schon
/// vor der Anmeldung gilt.
class ThemeSettings extends ChangeNotifier {
  ThemeSettings(this._prefs, [this._client]) {
    _load({
      for (final k in ['design', 'look', 'shape', 'language', for (final p in Part.values) p.name]) k: _prefs.getString(k),
      'recentColors': _prefs.getStringList('recentColors'),
      for (final k in const ['textScale']) k: _prefs.getDouble(k),
      for (final k in const ['pattern', 'dense', 'menu']) k: _prefs.getBool(k),
    });
    _client?.onSync.stream.listen((s) {
      if (s.accountData?.any((e) => e.type == _type) ?? false) _pull();
    });
    _pull();
  }
  static const _type = 'org.a11chats.theme';
  final SharedPreferences _prefs;
  final Client? _client;
  Timer? _push;

  String design = designs.keys.first;
  Look look = Look.system;
  BubbleShape shape = BubbleShape.soft;
  final _colors = {for (final p in Part.values) p: p._palette.keys.first};
  double textScale = 1;
  bool pattern = true, dense = false;

  /// Auf schmalen Bildschirmen ein Menü oben rechts statt der Leiste unten.
  bool menu = false;

  /// Zuletzt gemischte eigene Farben, die neueste zuerst.
  List<String> recent = const [];
  static const _mostRecent = 5;

  /// Gewählte Farbe: ein Name aus der Palette, #RRGGBB oder beim Hintergrund ein Bild.
  String colorOf(Part part) => _colors[part]!;
  Iterable<String> get colors => _colors.values;
  String get accent => colorOf(Part.accent);
  String get bubble => colorOf(Part.bubble);
  String get background => colorOf(Part.background);

  /// Was für [part] zur Auswahl steht: die Palette, dann eigene Farben. Dazu gehören auch die,
  /// die gerade woanders gelten, und mit [more] die eines einzelnen Chats.
  List<String> choices(Part part, [Iterable<String> more = const []]) => {
        for (final name in part._palette.keys)
          if (!_retired.contains(name) || colorOf(part) == name || more.contains(name)) name,
        for (final name in [...recent, ...colors, ...more])
          if (ownColor(name) != null) name,
      }.toList();

  Map<String, Object?> get _values => {
        'design': design,
        'look': look.name,
        'shape': shape.name,
        for (final MapEntry(:key, :value) in _colors.entries) key.name: value,
        'recentColors': recent,
        'textScale': textScale,
        'pattern': pattern,
        'dense': dense,
        'menu': menu,
        'language': language,
      };

  /// Übernimmt Gespeichertes. Vor den Themes wurden auch die alten Standardfarben
  /// gespeichert, ohne dass jemand sie gewählt hatte. Dort gelten jetzt die neuen.
  void _load(Map<String, Object?> v) {
    bool old(String key, String name) => v['design'] == null && v[key] is String && englishName(v[key]! as String) == name;
    _apply({
      ...v,
      if (old('accent', 'Green')) 'accent': accents.keys.first,
      if (old('background', 'Linen')) 'background': backgrounds.keys.first,
    });
  }

  void _apply(Map<String, Object?> v) {
    if (designs.containsKey(v['design'])) design = v['design']! as String;
    look = Look.values.asNameMap()[v['look']] ?? look;
    shape = BubbleShape.values.asNameMap()[v['shape']] ?? shape;
    for (final p in Part.values) {
      if (_known(p, v[p.name]) case final name?) _colors[p] = name;
    }
    if (v['recentColors'] case final List<Object?> all) {
      recent = [for (final c in all) if (c is String && ownColor(c) != null) c].take(_mostRecent).toList();
    }
    if (languages.containsKey(v['language'])) language = v['language']! as String;
    if (v['textScale'] case final num s) textScale = s.toDouble().clamp(0.8, 1.6);
    if (v['pattern'] case final bool b) pattern = b;
    if (v['dense'] case final bool b) dense = b;
    if (v['menu'] case final bool b) menu = b;
  }

  static String? _known(Part part, Object? value) {
    if (value is! String || value.isEmpty) return null;
    if (ownColor(value) != null || part == Part.background && value.startsWith(picturePrefix)) return value;
    final name = englishName(value);
    return part._palette.containsKey(name) ? name : null;
  }

  void _pull() {
    final c = _client?.accountData[_type]?.content;
    if (c == null || _push != null) return;
    _load(c);
    _save();
    notifyListeners();
  }

  void _save() {
    for (final MapEntry(:key, :value) in _values.entries) {
      (switch (value) {
        final String s => _prefs.setString(key, s),
        final double d => _prefs.setDouble(key, d),
        final bool b => _prefs.setBool(key, b),
        final List<String> l => _prefs.setStringList(key, l),
        _ => null,
      })
          ?.ignore();
    }
  }

  /// Färbt [part]. Eine eigene Farbe steht danach auch überall sonst zur Auswahl.
  void paint(Part part, String name) {
    _colors[part] = _known(part, name) ?? _colors[part]!;
    if (ownColor(name) == null) return update();
    remember(name);
  }

  /// Merkt sich eine eigene Farbe, auch wenn sie nur in einem einzelnen Chat gilt.
  void remember(String name) {
    if (ownColor(name) == null) return;
    recent = [name, ...recent.where((c) => c != name)].take(_mostRecent).toList();
    update();
  }

  void update({String? design, Look? look, String? accent, BubbleShape? shape, String? bubble, String? background, double? textScale, bool? pattern, bool? dense, bool? menu, String? language}) {
    _apply({
      'design': design,
      'look': look?.name,
      'accent': accent,
      'shape': shape?.name,
      'bubble': bubble,
      'background': background,
      'textScale': textScale,
      'pattern': pattern,
      'dense': dense,
      'menu': menu,
      'language': language,
    });
    _save();
    notifyListeners();
    final c = _client;
    if (c == null || !c.isLogged()) return;
    // Regler lösen viele Änderungen aus, erst die letzte geht zum Server.
    _push?.cancel();
    _push = Timer(const Duration(seconds: 1), () {
      c.setAccountData(UserId(c.userID!), _type, _values).whenComplete(() => _push = null).ignore();
    });
  }

  ThemeMode get mode => switch (look) {
        Look.system => ThemeMode.system,
        Look.light => ThemeMode.light,
        Look.dark || Look.black => ThemeMode.dark,
      };

  Design get _design => designs[design]!;
  Color get _accent => _own(Part.accent, Brightness.light)!;

  /// Die Farbe hinter einer Auswahl. Null, wenn das Theme entscheidet. Eigene Farben gelten genau so,
  /// wie sie gemischt wurden, die der Palette haben einen hellen und einen dunklen Ton.
  Color? _own(Part part, Brightness brightness, [String? name]) {
    name ??= colorOf(part);
    if (ownColor(name) case final c?) return c;
    final c = part._palette[name];
    return brightness == Brightness.dark ? c?.$2 : c?.$1;
  }

  double get radius => _design.radius(shape);

  /// Siehe [Design.joined].
  bool get joined => _design.joined;

  /// Siehe [DesignParts.stream]. Dort gibt es keine Blasen, die man einstellen könnte.
  bool get stream => _design.stream;

  Color ownBubble(ColorScheme s) => _own(Part.bubble, s.brightness) ?? _design.ownBubble(s, _accent);

  Color otherBubble(ColorScheme s) => _own(Part.otherBubble, s.brightness) ?? _design.otherBubble(s);

  /// Was im Chat mit dem Hintergrund [name] gilt. Ohne Angabe oder wenn er unbekannt ist, der allgemeine.
  String backgroundOf(String? name) => _known(Part.background, name) ?? background;

  /// Hinter einem Bild liegt die Farbe, die das Theme selbst nähme.
  Color chatBackground(ColorScheme s, [String? name]) =>
      _own(Part.background, s.brightness, backgroundOf(name)) ??
      (look == Look.black && s.brightness == Brightness.dark ? Colors.black : _design.chatBackground(s, _accent));

  /// Die Farbe, in der [name] zur Auswahl steht, auch wenn sie erst aus dem Theme entsteht.
  Color swatch(Part part, String name, ThemeData t) {
    final s = t.colorScheme, parts = DesignParts.ofTheme(t);
    // Schwarz wird als Akzent im Dunkeln zu Weiß.
    final strong = part == Part.accent || part == Part.send;
    if (strong && name == 'Contrast') return s.brightness == Brightness.dark ? Colors.white : Colors.black;
    return _own(part, s.brightness, name) ??
        switch (part) {
          Part.accent || Part.send => s.primary,
          Part.bubble => _design.ownBubble(s, _accent),
          Part.otherBubble => _design.otherBubble(s),
          Part.background => chatBackground(s, backgrounds.keys.first),
          Part.field => s.surface,
          Part.topBar => parts.floating ? s.surface : _plain(s.brightness).appBarTheme.backgroundColor!,
          Part.navigation => _plain(s.brightness).navigationBarTheme.backgroundColor!,
        };
  }

  /// Die Farben zu berechnen dauert, und die App fragt bei jeder Änderung am Konto danach.
  final _built = <Object, ThemeData>{};

  /// [design] zeigt ein anderes Theme mit denselben Einstellungen.
  ThemeData theme(Brightness brightness, [String? design]) {
    final plain = _plain(brightness, design);
    final dark = brightness == Brightness.dark;
    Color? send = _own(Part.send, brightness);
    if (colorOf(Part.send) == 'Contrast' && dark) send = Colors.white;
    final field = _own(Part.field, brightness), top = _own(Part.topBar, brightness), nav = _own(Part.navigation, brightness);
    if (send == null && field == null && top == null && nav == null) return plain;
    return _keep((plain, send, field, top, nav), () => _painted(plain, send: send, field: field, top: top, nav: nav));
  }

  ThemeData _plain(Brightness brightness, [String? design]) {
    final d = design ?? this.design, black = look == Look.black;
    return _keep((d, _accent, brightness, black), () => designs[d]!.build(_accent, brightness, black: black));
  }

  ThemeData _keep(Object key, ThemeData Function() build) {
    if (_built[key] case final known?) return known;
    // Wer viele Farben ausprobiert, soll nicht alle im Speicher behalten.
    if (_built.length > 24) _built.clear();
    return _built[key] = build();
  }

  /// Die Farben einzelner Bereiche. Was darauf steht, richtet sich nach ihnen.
  static ThemeData _painted(ThemeData t, {Color? send, Color? field, Color? top, Color? nav}) {
    final parts = DesignParts.ofTheme(t);
    final bar = top == null ? null : onColor(t, top).colorScheme, n = nav == null ? null : onColor(t, nav).colorScheme;
    final old = t.navigationBarTheme, rail = t.navigationRailTheme;
    WidgetStateProperty<T> states<T>(T Function(bool on) f) =>
        WidgetStateProperty.resolveWith((x) => f(x.contains(WidgetState.selected)));
    return t.copyWith(
      extensions: [parts.copyWith(send: send, field: field, topBar: top, navigation: nav)],
      appBarTheme: bar == null
          ? null
          : t.appBarTheme.copyWith(
              backgroundColor: top,
              foregroundColor: bar.onSurface,
              titleTextStyle: t.appBarTheme.titleTextStyle?.copyWith(color: bar.onSurface)),
      navigationBarTheme: n == null
          ? null
          : old.copyWith(
              backgroundColor: nav,
              indicatorColor: n.secondaryContainer,
              iconTheme: states((on) => IconThemeData(color: on ? n.onSecondaryContainer : n.onSurfaceVariant)),
              labelTextStyle: states((on) => (old.labelTextStyle?.resolve({if (on) WidgetState.selected}) ?? t.textTheme.labelMedium)
                  ?.copyWith(color: on ? n.onSurface : n.onSurfaceVariant))),
      navigationRailTheme: n == null
          ? null
          : rail.copyWith(
              backgroundColor: nav,
              indicatorColor: n.secondaryContainer,
              selectedIconTheme: IconThemeData(color: n.onSecondaryContainer),
              unselectedIconTheme: IconThemeData(color: n.onSurfaceVariant),
              selectedLabelTextStyle: (rail.selectedLabelTextStyle ?? t.textTheme.labelMedium)?.copyWith(color: n.onSurface),
              unselectedLabelTextStyle:
                  (rail.unselectedLabelTextStyle ?? t.textTheme.labelMedium)?.copyWith(color: n.onSurfaceVariant)),
    );
  }

  @override
  void dispose() {
    _push?.cancel();
    super.dispose();
  }
}

/// Eigenes, schlichtes Muster aus kleinen Bögen über der Hintergrundfarbe oder ein Bild des Nutzers.
class ChatBackdrop extends StatelessWidget {
  const ChatBackdrop({super.key, required this.color, required this.pattern, this.picture, this.busy = false, required this.child});
  final Color color;
  final bool pattern;

  /// Liegt über Farbe und Muster.
  final Widget? picture;

  /// Ein Bild oder eine eigene Farbe. Text braucht darauf eine eigene Fläche.
  final bool busy;
  final Widget child;

  /// Ob Text, der frei auf dem Hintergrund steht, dort vielleicht nicht zu lesen ist.
  static bool busyOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Busy>()?.busy ?? false;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final s = Theme.of(context).colorScheme, dark = s.brightness == Brightness.dark;
    final line = pattern && picture == null ? s.onSurface.withValues(alpha: 0.045) : Colors.transparent;
    // Ohne Blasen steht der Text direkt auf dem Bild. Sonst reicht es, wenn es im Dunkeln nicht blendet.
    final veil = DesignParts.of(context).stream ? color.withValues(alpha: 0.85) : Colors.black.withValues(alpha: dark ? 0.35 : 0);
    // Der Hintergrund behält immer die volle Höhe und wird nur abgeschnitten.
    // Geht die Tastatur auf, muss er so nicht in jedem Bild neu gezeichnet werden.
    return Stack(fit: StackFit.expand, children: [
      ClipRect(
          child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: height,
              maxHeight: height,
              child: RepaintBoundary(
                  child: CustomPaint(
                      isComplex: true,
                      painter: _Arcs(color, line),
                      child: picture == null
                          ? null
                          : DecoratedBox(
                              position: DecorationPosition.foreground,
                              decoration: BoxDecoration(color: veil),
                              child: picture))))),
      _Busy(busy: busy, child: child),
    ]);
  }
}

class _Busy extends InheritedWidget {
  const _Busy({required this.busy, required super.child});
  final bool busy;
  @override
  bool updateShouldNotify(_Busy old) => old.busy != busy;
}

class _Arcs extends CustomPainter {
  const _Arcs(this.color, this.line);
  final Color color, line;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
    if (line.a == 0) return;
    final p = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;
    const step = 44.0;
    for (var row = 0; row * step < size.height + step; row++) {
      for (var col = 0; col * step < size.width + step; col++) {
        final c = Offset(col * step + (row.isOdd ? step / 2 : 0), row * step);
        canvas.drawArc(Rect.fromCircle(center: c, radius: 9), (row * 2 + col * 3) % 4 * 1.5708, 2.2, false, p);
      }
    }
  }

  @override
  bool shouldRepaint(_Arcs old) => old.color != color || old.line != line;
}
