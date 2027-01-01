import 'dart:io';
import 'dart:ui' as ui;

import 'package:a11chats/appearance_page.dart';
import 'package:a11chats/chats/wallpaper.dart';
import 'package:a11chats/core/account.dart';
import 'package:a11chats/core/store.dart';
import 'package:a11chats/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vodozemac/src/generated/frb_generated.dart';

/// Ordner für Bilder zum Anschauen, sonst wird nichts gespeichert.
final _shots = Platform.environment['A11_LOOK'];

void main() {
  setUpAll(() => RustLib.initMock(api: _Crypto()));
  setUpAll(() async {
    if (_shots == null) return;
    final fonts = '${File(Platform.resolvedExecutable).parent.parent.parent.parent.path}/artifacts/material_fonts';
    for (final (family, files) in [
      ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
      ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ]) {
      final l = FontLoader(family);
      for (final f in files) {
        l.addFont(Future.value(ByteData.sublistView(File('$fonts/$f').readAsBytesSync())));
      }
      await l.load();
    }
  });

  late ThemeSettings theme;
  late _Store store;
  late AccountService account;
  late _Database db;
  final shot = GlobalKey();

  Future<void> open(WidgetTester t, {Brightness brightness = Brightness.light, double height = 2600}) async {
    SharedPreferences.setMockInitialValues({'look': brightness.name});
    final prefs = await SharedPreferences.getInstance();
    t.view
      ..physicalSize = Size(400, height) * 2
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    db = _Database();
    final client = _Client(db)
      ..userID = UserId('@me:example.org')
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    store = _Store(client, prefs);
    theme = ThemeSettings(prefs);
    account = _Account(client, prefs, store);
    await t.pumpWidget(RepaintBoundary(
        key: shot,
        child: ListenableBuilder(
            listenable: theme,
            builder: (_, _) => MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme.theme(Brightness.light),
                darkTheme: theme.theme(Brightness.dark),
                themeMode: theme.mode,
                home: AppearancePage(account: account, theme: theme)))));
    await t.pumpAndSettle();
    addTearDown(account.imports.dispose);
  }

  Future<void> save(WidgetTester t, String name) async {
    if (_shots == null) return;
    await t.runAsync(() async {
      final image = await (shot.currentContext!.findRenderObject()! as dynamic).toImage(pixelRatio: 1.5) as ui.Image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Finder dot(String name) => find.byWidgetPredicate((w) => w is Tooltip && w.message == name);

  bool shows(WidgetTester t, Color c) => t.widgetList(find.descendant(
          of: find.bySemanticsLabel('Preview of the theme', skipOffstage: false), matching: find.byType(Container, skipOffstage: false)))
      .any((w) => switch ((w as Container).decoration) { final BoxDecoration d => d.color == c, _ => false });

  testWidgets('Die Vorschau zeigt jede Farbe, auch eigene', (t) async {
    await open(t);
    await save(t, 'start');
    await tap(t, find.widgetWithText(ChoiceChip, 'Your bubbles'));
    await tap(t, dot('Custom color'));
    await t.enterText(find.widgetWithText(TextField, 'Color code'), '#12');
    await t.pump();
    expect(t.widget<TextButton>(find.widgetWithText(TextButton, 'Use')).enabled, isFalse);
    await t.enterText(find.widgetWithText(TextField, 'Color code'), '#7b2cbf');
    await t.pumpAndSettle();
    await save(t, 'picker');
    await t.tap(find.text('Use'));
    await t.pumpAndSettle();
    expect(theme.bubble, '#7B2CBF');
    expect(shows(t, const Color(0xFF7B2CBF)), isTrue);

    // Dieselbe Farbe steht jetzt auch für das Textfeld bereit.
    await tap(t, find.widgetWithText(ChoiceChip, 'Text field'));
    await tap(t, dot('#7B2CBF'));
    expect(theme.colorOf(Part.field), '#7B2CBF');
    await tap(t, find.widgetWithText(ChoiceChip, 'Top bar'));
    await tap(t, dot('Green'));
    await tap(t, find.widgetWithText(ChoiceChip, 'Navigation bar'));
    await tap(t, dot('Orange'));
    await save(t, 'painted');
    expect(t.takeException(), isNull);
  });

  testWidgets('Ziehen auf der Fläche mischt die Farbe', (t) async {
    await open(t);
    await tap(t, dot('Custom color'));
    final box = t.getRect(find.byWidgetPredicate((w) => w is SizedBox && w.height == 190));
    final g = await t.startGesture(box.center);
    await g.moveTo(box.topLeft + const Offset(1, 1));
    await t.pump();
    await g.moveTo(box.bottomLeft - const Offset(0, 1));
    await g.up();
    await t.pumpAndSettle();
    final text = t.widget<TextField>(find.widgetWithText(TextField, 'Color code')).controller!.text;
    expect(ownColor(text)!.computeLuminance(), lessThan(0.01));
  });

  testWidgets('Im Dunkeln stimmen die Namen mit den Farben überein', (t) async {
    await open(t, brightness: Brightness.dark);
    await tap(t, find.widgetWithText(ChoiceChip, 'Background'));
    expect(dot('White'), findsNothing);
    await tap(t, dot('Black'));
    expect(theme.background, 'White');
    expect(theme.chatBackground(theme.theme(Brightness.dark).colorScheme), Colors.black);
    await save(t, 'dark');
  });

  testWidgets('Jedes Theme passt auch mit großer Schrift und Menü in die Vorschau', (t) async {
    await open(t);
    for (final id in designs.keys) {
      for (final (scale, menu) in [(1.0, false), (1.6, true)]) {
        theme.update(design: id, textScale: scale, menu: menu);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: id);
        if (scale == 1) await save(t, 'theme-$id');
      }
    }
  });

  testWidgets('Ein eigenes Bild wird Hintergrund und lässt sich entfernen', (t) async {
    await open(t);
    late final String id;
    await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
          const Rect.fromLTWH(0, 0, 400, 800),
          Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.orange, Colors.indigo])
              .createShader(const Rect.fromLTWH(0, 0, 400, 800)));
      final image = await recorder.endRecording().toImage(400, 800);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final small = await shrinkWallpaper(png);
      expect((small.width, small.height, small.mimeType), (400, 800, 'image/jpeg'));
      final name = await saveWallpaper(account, png);
      id = name.substring('picture:'.length);
      expect(db.files[id], isNot(small.bytes), reason: 'auf dem Server liegt es verschlüsselt');
    });
    await t.pumpAndSettle();
    await tap(t, find.widgetWithText(ChoiceChip, 'Background'));
    await tap(t, dot('Picture 1'));
    expect(theme.background, 'picture:$id');
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
    }
    expect(find.descendant(of: find.byType(Wallpaper), matching: find.byType(Image)), findsNWidgets(2));
    await save(t, 'picture');
    theme.update(design: 'stream', look: Look.dark);
    await t.pumpAndSettle();
    await save(t, 'picture-stream');

    await tap(t, find.text('Remove picture'));
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(store.pictures, isEmpty);
    expect(theme.background, 'Same as accent');
  });
}

class _Store extends Store {
  _Store(super.client, super.prefs);
  @override
  List<Map<String, dynamic>> pictures = [];
  @override
  Future<void> addPicture(Map<String, dynamic> p) async {
    pictures = [p, ...pictures];
    notifyListeners();
  }

  @override
  Future<void> removePicture(String id) async {
    pictures = [for (final p in pictures) if (Store.pictureId(p) != id) p];
    notifyListeners();
  }
}

class _Account extends AccountService {
  _Account(super.client, super.prefs, this._own);
  final Store _own;
  @override
  Store get store => _own;
}

class _Client extends Client {
  _Client(this._db) : super('test', database: _db);
  final _Database _db;
  @override
  bool get encryptionEnabled => true;

  /// Jeder Test braucht eine eigene Adresse, geladene Bilder bleiben im Speicher.
  @override
  Future<Uri> uploadContent(Uint8List file, {String? filename, String? contentType}) async {
    final uri = Uri.parse('mxc://example.org/${DateTime.now().microsecondsSinceEpoch}');
    _db.files['$uri'] = file;
    return uri;
  }
}

class _Database extends Fake implements DatabaseApi {
  final files = <String, Uint8List>{};
  @override
  int get maxFileSize => 1 << 24;
  @override
  Future<Uint8List?> getFile(Uri mxcUri) async => files['$mxcUri'];
  @override
  Future<void> storeFile(Uri mxcUri, Uint8List bytes, int time) async => files['$mxcUri'] = bytes;
}

class _Crypto extends Fake implements RustLibApi {
  static Uint8List _mix(List<int> a, List<int> b) {
    final out = Uint8List(32);
    for (final (i, x) in [...a, ...b].indexed) {
      out[i % 32] = (out[i % 32] * 31 + x) & 0xFF;
    }
    return out;
  }

  @override
  Uint8List crateBindingsAesCtr({required List<int> input, required List<int> key, required List<int> iv}) {
    final pad = _mix(key, iv);
    return Uint8List.fromList([for (final (i, x) in input.indexed) x ^ pad[i % 32]]);
  }

  @override
  Uint8List crateBindingsSha256({required List<int> input}) => _mix(input, const []);
  @override
  Uint8List crateBindingsHmac({required List<int> key, required List<int> input}) => _mix(key, input);
}
