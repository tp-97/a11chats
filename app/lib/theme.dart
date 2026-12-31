import 'dart:async';

import 'package:matrix/matrix.dart' show Client, UserId;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/i18n.dart';
import 'designs.dart';

export 'designs.dart' show BubbleShape, Design, designs, logoBlue;

enum Look { system, light, dark, black }

const accents = <String, Color>{
  'Blue': logoBlue,
  'Green': Color(0xFF17825B),
  'Lagoon': Color(0xFF16788A),
  'Ink': Color(0xFF2F5BA8),
  'Plum': Color(0xFF7A3E6C),
  'Apricot': Color(0xFFC65A25),
  'Mustard': Color(0xFF96690A),
  'Graphite': Color(0xFF56606B),
  'Paper': Color(0xFF8A5A2B),
  'Contrast': Colors.black,
};

/// Farbe der eigenen Sprechblasen: hell und dunkel.
const bubbleColors = <String, (Color, Color)?>{
  'Same as accent': null,
  'Mint': (Color(0xFFD6F2DC), Color(0xFF144D3A)),
  'Sky': (Color(0xFFD7E8FA), Color(0xFF1D3F63)),
  'Peach': (Color(0xFFFBE0D2), Color(0xFF5B3322)),
  'Lilac': (Color(0xFFE9DEF7), Color(0xFF432F5E)),
  'Sand': (Color(0xFFF1E7CB), Color(0xFF4C4120)),
  'Paper': (Color(0xFFEBDDC0), Color(0xFF3A3024)),
  'Contrast': (Color(0xFFDEDEDE), Color(0xFF383838)),
};

/// Chat-Hintergründe: hell und dunkel.
const backgrounds = <String, (Color, Color)?>{
  'Same as accent': null,
  'Linen': (Color(0xFFF2EDE4), Color(0xFF0E1413)),
  'Mist': (Color(0xFFEDF0F2), Color(0xFF111518)),
  'Sage': (Color(0xFFE3ECE2), Color(0xFF101A14)),
  'Sky': (Color(0xFFE2ECF5), Color(0xFF0F1822)),
  'Rosé': (Color(0xFFF6E7E7), Color(0xFF1D1315)),
  'White': (Color(0xFFFFFFFF), Color(0xFF000000)),
  'Paper': (Color(0xFFEEE4D0), Color(0xFF15110C)),
};

/// Darstellung, auf allen Geräten gleich. Lokal gespeichert, damit sie schon
/// vor der Anmeldung gilt.
class ThemeSettings extends ChangeNotifier {
  ThemeSettings(this._prefs, [this._client]) {
    _load({
      for (final k in const ['design', 'look', 'accent', 'shape', 'bubble', 'background', 'language']) k: _prefs.getString(k),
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
  String accent = accents.keys.first;
  BubbleShape shape = BubbleShape.soft;
  String bubble = bubbleColors.keys.first;
  String background = backgrounds.keys.first;
  double textScale = 1;
  bool pattern = true, dense = false;

  /// Auf schmalen Bildschirmen ein Menü oben rechts statt der Leiste unten.
  bool menu = false;

  Map<String, Object?> get _values => {
        'design': design,
        'look': look.name,
        'accent': accent,
        'shape': shape.name,
        'bubble': bubble,
        'background': background,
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
    String? known(String key, Map<String, Object?> names) {
      final name = v[key] is String ? englishName(v[key]! as String) : null;
      return names.containsKey(name) ? name : null;
    }

    accent = known('accent', accents) ?? accent;
    bubble = known('bubble', bubbleColors) ?? bubble;
    background = known('background', backgrounds) ?? background;
    if (languages.containsKey(v['language'])) language = v['language']! as String;
    if (v['textScale'] case final num s) textScale = s.toDouble().clamp(0.8, 1.6);
    if (v['pattern'] case final bool b) pattern = b;
    if (v['dense'] case final bool b) dense = b;
    if (v['menu'] case final bool b) menu = b;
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
        _ => null,
      })
          ?.ignore();
    }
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
  Color get _accent => accents[accent]!;

  double get radius => _design.radius(shape);

  /// Siehe [Design.joined].
  bool get joined => _design.joined;

  /// Siehe [DesignParts.stream]. Dort gibt es keine Blasen, die man einstellen könnte.
  bool get stream => _design.stream;

  Color ownBubble(ColorScheme s) => switch (bubbleColors[bubble]) {
        final c? => s.brightness == Brightness.dark ? c.$2 : c.$1,
        null => _design.ownBubble(s, _accent),
      };

  Color otherBubble(ColorScheme s) => _design.otherBubble(s);

  Color chatBackground(ColorScheme s, [String? name]) {
    final own = englishName(name ?? '');
    final c = backgrounds[backgrounds.containsKey(own) ? own : background];
    if (s.brightness == Brightness.light) return c?.$1 ?? _design.chatBackground(s, _accent);
    return look == Look.black ? Colors.black : c?.$2 ?? _design.chatBackground(s, _accent);
  }

  /// Die Farben zu berechnen dauert, und die App fragt bei jeder Änderung am Konto danach.
  final _built = <Object, ThemeData>{};

  /// [design] zeigt ein anderes Theme mit denselben Einstellungen, für die Auswahl.
  ThemeData theme(Brightness brightness, [String? design]) {
    final d = design ?? this.design, black = look == Look.black;
    return _built[(d, accent, brightness, black)] ??= designs[d]!.build(_accent, brightness, black: black);
  }

  @override
  void dispose() {
    _push?.cancel();
    super.dispose();
  }
}

/// Eigenes, schlichtes Muster aus kleinen Bögen über der Hintergrundfarbe.
class ChatBackdrop extends StatelessWidget {
  const ChatBackdrop({super.key, required this.color, required this.pattern, required this.child});
  final Color color;
  final bool pattern;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final line = pattern ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.045) : Colors.transparent;
    // Der Hintergrund behält immer die volle Höhe und wird nur abgeschnitten.
    // Geht die Tastatur auf, muss er so nicht in jedem Bild neu gezeichnet werden.
    return Stack(fit: StackFit.expand, children: [
      ClipRect(
          child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: height,
              maxHeight: height,
              child: RepaintBoundary(child: CustomPaint(isComplex: true, painter: _Arcs(color, line))))),
      child,
    ]);
  }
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
