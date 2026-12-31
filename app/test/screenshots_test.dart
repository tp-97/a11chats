import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:a11chats/chats/media.dart';
import 'package:a11chats/core/account.dart';
import 'package:a11chats/core/networks.dart';
import 'package:a11chats/core/store.dart';
import 'package:a11chats/home.dart';
import 'package:a11chats/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

/// Bilder für die Projektseite. Die Oberfläche ist echt, alle Personen und
/// Nachrichten sind erfunden. Aufruf über scripts/screenshots.sh.
final _shots = Platform.environment['A11_SHOTS'];

const me = '@me:example.org';

void main() {
  setUpAll(() async {
    if (_shots == null) return;
    await initializeDateFormatting();
    final fonts = '${File(Platform.resolvedExecutable).parent.parent.parent.parent.path}/artifacts/material_fonts';
    Future<void> load(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
      }
      await loader.load();
    }

    await load('Roboto', [for (final w in ['Regular', 'Medium', 'Bold', 'Italic']) '$fonts/Roboto-$w.ttf']);
    await load('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    await load('Emoji', [Platform.environment['A11_EMOJI'] ?? '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf']);
  });

  Future<void> shoot(WidgetTester t, String name,
      {Look look = Look.light, String design = 'classic', String accent = 'Blue', bool wide = false, String? open, int tab = 0}) async {
    SharedPreferences.setMockInitialValues(
        {'permissionsSeen': true, 'look': look.name, 'design': design, 'accent': accent});
    final prefs = await SharedPreferences.getInstance();
    final size = wide ? const Size(1240, 780) : const Size(400, 860);
    final bar = wide ? 0.0 : 34.0, scale = wide ? 1.6 : 2.0;
    t.view
      ..physicalSize = size * scale
      ..devicePixelRatio = scale
      ..padding = FakeViewPadding(top: bar * scale);
    addTearDown(t.view.reset);

    final db = _Database();
    await t.runAsync(() => _pictures(db.files));
    final client = _Client(db)
      ..userID = UserId(me)
      ..homeserver = Uri.parse('https://chat.example.org')
      ..accessToken = 'token';
    _fill(client, db);

    final shot = GlobalKey();
    // Tests zeichnen Schatten sonst als schwarze Ränder.
    debugDisableShadows = false;
    // Am Computer sieht die App etwas anders aus als am Handy, zum Beispiel ohne Kameraknopf.
    if (wide) debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await http.runWithClient(() async {
      final account = _Account(client, prefs);
      final theme = ThemeSettings(prefs, client);
      final dark = look == Look.dark || look == Look.black;
      ThemeData withEmoji(ThemeData d) => d.copyWith(textTheme: d.textTheme.apply(fontFamilyFallback: ['Emoji']));
      final ink = dark ? Colors.white : const Color(0xFF111B2B);
      Widget framed(Widget app) => wide
          ? app
          : Stack(children: [
              Positioned.fill(child: app),
              Positioned(
                  left: 26,
                  right: 22,
                  top: 10,
                  child: IgnorePointer(
                      child: Row(spacing: 5, children: [
                    Text('19:42',
                        style: TextStyle(
                            fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w500, color: ink, decoration: TextDecoration.none)),
                    const Spacer(),
                    Icon(Icons.signal_cellular_alt, size: 15, color: ink),
                    Icon(Icons.wifi, size: 15, color: ink),
                    Icon(Icons.battery_full, size: 15, color: ink),
                  ]))),
            ]);
      await t.pumpWidget(RepaintBoundary(
          key: shot,
          child: Directionality(
              textDirection: TextDirection.ltr,
              child: framed(MaterialApp(
                  debugShowCheckedModeBanner: false,
                  locale: const Locale('en'),
                  theme: withEmoji(theme.theme(Brightness.light)),
                  darkTheme: withEmoji(theme.theme(Brightness.dark)),
                  themeMode: theme.mode,
                  home: Home(account: account, theme: theme))))));
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      if (tab > 0) await t.tap(find.byIcon([Icons.forum_outlined, Icons.hub_outlined, Icons.tune_outlined][tab]).last);
      if (open != null) await t.tap(find.text(open).first);
      await settle();
      await t.runAsync(() async {
        final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: scale);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$_shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
      });
      await t.pumpWidget(const SizedBox());
      account.imports.dispose();
      // Sonst wartet das nächste Bild auf Fotos, die in diesem Test geladen wurden.
      db.events.values.expand((e) => e).forEach(forgetAttachment);
      await t.pump(const Duration(minutes: 1));
    }, () => MockClient(_server));
    debugDisableShadows = true;
    debugDefaultTargetPlatformOverride = null;
  }

  final skip = _shots == null;
  testWidgets('Posteingang', (t) => shoot(t, 'inbox'), skip: skip);
  testWidgets('Zusammengefasste Person', (t) => shoot(t, 'merged', open: 'Mia Keller'), skip: skip);
  testWidgets('Gruppe', (t) => shoot(t, 'group', look: Look.dark, open: 'Weekend hike'), skip: skip);
  testWidgets('Netzwerke', (t) => shoot(t, 'networks', tab: 1), skip: skip);
  testWidgets('Posteingang dunkel', (t) => shoot(t, 'inbox-dark', look: Look.dark), skip: skip);
  // Je Theme dieselben zwei Ansichten in einer anderen Akzentfarbe. Neue Themes kommen von selbst dazu.
  const colors = ['Green', 'Plum', 'Apricot', 'Lagoon', 'Mustard', 'Ink'];
  for (final (i, id) in designs.keys.indexed) {
    final accent = colors[i % colors.length];
    testWidgets('Theme $id, Chatliste', (t) => shoot(t, 'theme-$id-list', design: id, accent: accent), skip: skip);
    testWidgets('Theme $id, Chat',
        (t) => shoot(t, 'theme-$id-chat', design: id, accent: accent, look: Look.dark, open: 'Mia Keller'), skip: skip);
  }
  testWidgets('Web', (t) => shoot(t, 'web', wide: true, open: 'Weekend hike'), skip: skip);
  testWidgets('Web dunkel', (t) => shoot(t, 'web-dark', wide: true, look: Look.dark, open: 'Weekend hike'), skip: skip);
}

/// Auf dem Server sind alle Netzwerke verbunden.
Future<http.Response> _server(http.Request r) async {
  final path = r.url.path;
  if (path.endsWith('/import')) return http.Response('{"networks": {}}', 200);
  if (path.endsWith('/whoami')) {
    final name = {
      for (final n in networkStyles.keys) n: 'Alex',
      'instagram': 'alex.draws',
      'discord': 'alexdraws',
    }.entries.where((e) => path.contains('/${e.key}/')).firstOrNull?.value;
    return http.Response(
        jsonEncode({
          'logins': [if (name != null) {'id': 'L', 'name': name, 'state': {'state_event': 'CONNECTED'}}],
        }),
        200);
  }
  return http.Response('{}', 404);
}

typedef _Line = (String from, String time, Object content);

DateTime _at(String time, [int daysAgo = 0]) {
  final now = DateTime.now(), p = time.split(':').map(int.parse).toList();
  return DateTime(now.year, now.month, now.day - daysAgo, p[0], p[1]);
}

void _fill(_Client client, _Database db) {
  final direct = <String, List<String>>{};
  var n = 0;

  Room room(String name, String net, List<_Line> lines,
      {String? id, String? picture, List<String> members = const [], int unread = 0, int daysAgo = 0, bool pinned = false,
      List<String> labels = const [], String? readUpTo}) {
    id ??= 'r${n++}';
    final group = members.isNotEmpty;
    String user(String who) => who == 'me' ? me : '@${net}_${who.toLowerCase().replaceAll(' ', '')}:example.org';
    final r = Room(
        id: RoomId('!$id:example.org'),
        client: client,
        notificationCount: unread,
        summary: RoomSummary.fromJson({
          'm.joined_member_count': group ? members.length + 1 : 2,
          'm.heroes': [for (final m in group ? members : [name]) user(m)]
        }));
    void state(String type, Map<String, Object?> content, [String key = '']) =>
        // ignore: invalid_use_of_internal_member
        r.setState(StrippedStateEvent(type: type, content: content, senderId: UserId('@${net}bot:example.org'), stateKey: key));
    state('m.room.name', {'name': name});
    state('m.bridge', {'bridgebot': '@${net}bot:example.org'});
    if (picture != null) state('m.room.avatar', {'url': 'mxc://example.org/$picture'});
    for (final m in group ? members : [name]) {
      state('m.room.member', {'membership': 'join', 'displayname': m}, user(m));
    }
    state('m.room.member', {'membership': 'join', 'displayname': 'Alex'}, me);
    if (!group) direct[user(name)] = [r.id.toString()];
    r.roomAccountData['m.tag'] = BasicEvent(type: 'm.tag', content: {
      'tags': {
        if (pinned) 'm.favourite': {'order': 0.1},
        for (final l in labels) 'u.$l': <String, Object?>{},
      },
    });
    final events = [
      for (final (i, (from, time, content)) in lines.indexed)
        Event(
            content: content is String ? {'msgtype': 'm.text', 'body': content} : (content as Map<String, Object?>)['content']! as Map<String, Object?>,
            type: content is String ? EventTypes.Message : (content as Map<String, Object?>)['type']! as String,
            eventId: EventId('$id-$i'),
            senderId: UserId(user(from)),
            status: EventStatus.synced,
            originServerTs: _at(time, daysAgo),
            room: r),
    ];
    // ignore: invalid_use_of_internal_member
    r.lastEvent = events.lastWhere((e) => e.type == EventTypes.Message || e.type.contains('poll.start'));
    if (readUpTo != null) r.receiptState.global.otherUsers[user(name)] = LatestReceiptStateData(EventId('$id-$readUpTo'), 0);
    db.events[r.id.toString()] = events.reversed.toList();
    client.rooms.add(r);
    return r;
  }

  Map<String, Object?> message(Map<String, Object?> content) => {'type': EventTypes.Message, 'content': content};
  Map<String, Object?> react(String to, String emoji) => {
        'type': EventTypes.Reaction,
        'content': {'m.relates_to': {'rel_type': 'm.annotation', 'event_id': to, 'key': emoji}},
      };
  Map<String, Object?> vote(String poll, String answer) => {
        'type': 'org.matrix.msc3381.poll.response',
        'content': {
          'm.relates_to': {'rel_type': 'm.reference', 'event_id': poll},
          'org.matrix.msc3381.poll.response': {'answers': [answer]},
        },
      };
  Map<String, Object?> voice(int seconds) => message({
        'msgtype': 'm.audio',
        'body': 'Voice message.ogg',
        'url': 'mxc://example.org/voice',
        'info': {'duration': seconds * 1000, 'size': 90000, 'mimetype': 'audio/ogg'},
        'org.matrix.msc3245.voice': <String, Object?>{},
        'org.matrix.msc1767.audio': {
          'duration': seconds * 1000,
          'waveform': [for (var i = 0; i < 64; i++) (520 + 480 * math.sin(i * 1.7) * math.cos(i / 5)).round()],
        },
      });
  Map<String, Object?> photo(String caption) => message({
        'msgtype': 'm.image',
        'body': caption,
        'filename': 'cabin.png',
        'url': 'mxc://example.org/cabin',
        'info': {'w': 1200, 'h': 760, 'mimetype': 'image/png', 'size': 90000},
      });

  room('Mia Keller', 'signal', [
    ('me', '18:20', 'Did the cabin work out?'),
    ('Mia Keller', '18:31', photo('It did! This is the view from the porch')),
    ('Mia Keller', '18:32', react('mia-si-0', '🙌')),
    ('me', '18:33', react('mia-si-1', '😍')),
    ('me', '18:35', 'Wow. I\'ll bring coffee ☕'),
    ('Mia Keller', '19:38', voice(23)),
    ('Mia Keller', '19:40', 'Train leaves at 8:12, platform 4 🚆'),
  ], id: 'mia-si', picture: 'fox', unread: 2, pinned: true, readUpTo: '4');
  room('Mia Keller', 'whatsapp', [
    ('me', '18:02', 'Home in ten minutes'),
  ], id: 'mia-wa', picture: 'fox', readUpTo: '0');

  room('Weekend hike', 'whatsapp', [
    ('Anton', '18:44', 'Weather looks great for Saturday ☀️'),
    ('Priya', '18:47', 'Perfect! Which trail are we doing?'),
    ('Anton', '18:50', {
      'type': EventTypes.Message,
      'content': {
        'msgtype': 'm.text',
        'body': 'Which trail?',
        'org.matrix.msc3381.poll.start': {
          'kind': 'org.matrix.msc3381.poll.disclosed',
          'max_selections': 1,
          'question': {'org.matrix.msc1767.text': 'Which trail?'},
          'answers': [
            {'id': 'lake', 'org.matrix.msc1767.text': 'Around the lake, 12 km'},
            {'id': 'ridge', 'org.matrix.msc1767.text': 'Over the ridge, 17 km'},
            {'id': 'falls', 'org.matrix.msc1767.text': 'To the waterfall, 9 km'},
          ],
        },
      },
    }),
    ('Priya', '18:51', vote('hike-2', 'lake')),
    ('Lukas', '18:52', vote('hike-2', 'ridge')),
    ('Anton', '18:52', vote('hike-2', 'lake')),
    ('me', '18:53', vote('hike-2', 'lake')),
    ('me', '19:01', 'Lake! I can take three people in my car'),
    ('Lukas', '19:03', react('hike-7', '❤️')),
    ('Priya', '19:04', react('hike-7', '❤️')),
    ('Lukas', '19:21', 'Seat for me please 🙋'),
    ('Priya', '19:24', message({
      'msgtype': 'm.text',
      'body': 'I\'ll make sandwiches for everyone',
    })),
    ('Anton', '19:26', react('hike-11', '🥪')),
  ], id: 'hike', picture: 'mountain', members: ['Anton', 'Priya', 'Lukas'], unread: 2, labels: ['Friends']);

  room('Dad', 'gmessages', [('Dad', '18:12', 'Call me when you\'re home, no rush')], unread: 1, labels: ['Family']);
  room('Studio Lumen', 'instagram', [('Studio Lumen', '17:30', 'Your print is ready for pickup 🖼️')], picture: 'lamp');
  room('Priya Nair', 'linkedin', [('Priya Nair', '16:05', 'Thursday at 10 works for me, thanks!')], picture: 'cactus');
  room('Book club', 'telegram', [('me', '14:48', 'I\'ll bring tea and biscuits')],
      picture: 'books', members: ['Lena', 'Sam', 'Noor', 'Ida'], labels: ['Friends']);
  room('Game night', 'discord', [('Kai', '13:05', 'Who brings the dice this time? 🎲')],
      picture: 'dice', members: ['Kai', 'Lena', 'Omar'], labels: ['Friends']);
  room('Emma Lind', 'facebook', [('Emma Lind', '12:20', 'That mural is around the corner from us!')], picture: 'palette');
  room('Leo', 'signal', [('Leo', '20:19', 'Voice message'), ('Leo', '20:20', voice(41))], daysAgo: 1);
  room('City Library', 'gmessages', [('City Library', '18:00', 'Reminder: two items are due on Friday')], daysAgo: 1);
  room('Neighbours', 'whatsapp', [('Ruth', '10:07', 'Parcel for number 12 is at my place')],
      members: ['Ruth', 'Omar', 'Kai'], daysAgo: 1);
  client.accountData['m.direct'] = BasicEvent(type: 'm.direct', content: direct);
}

/// Gemalte Bilder statt Fotos: ein paar Profilbilder und die Aussicht im Chat.
Future<void> _pictures(Map<String, Uint8List> files) async {
  Future<Uint8List> draw(int w, int h, void Function(Canvas c) paint) async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final image = await recorder.endRecording().toImage(w, h);
    return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  }

  for (final (name, emoji, color) in const [
    ('fox', '🦊', Color(0xFFFFE0C7)),
    ('mountain', '🏔️', Color(0xFFCFE6F5)),
    ('lamp', '💡', Color(0xFFFFF1B8)),
    ('cactus', '🌵', Color(0xFFDDF0D3)),
    ('books', '📚', Color(0xFFE9DEF7)),
    ('palette', '🎨', Color(0xFFFAD9E1)),
    ('dice', '🎲', Color(0xFFD9E2FA)),
  ]) {
    files['mxc://example.org/$name?avatar=128'] = await draw(160, 160, (c) {
      c.drawColor(color, BlendMode.src);
      final p = TextPainter(
          text: TextSpan(text: emoji, style: const TextStyle(fontFamily: 'Emoji', fontSize: 84)), textDirection: TextDirection.ltr)
        ..layout();
      p.paint(c, Offset(80 - p.width / 2, 80 - p.height / 2));
    });
  }

  files['mxc://example.org/cabin'] = await draw(1200, 760, (c) {
    const all = Rect.fromLTWH(0, 0, 1200, 760);
    c.drawRect(
        all,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF3E5C8A), Color(0xFFE79A7B), Color(0xFFFFD9A0)],
              stops: [0, 0.5, 0.72]).createShader(all));
    c.drawCircle(const Offset(820, 385), 58, Paint()..color = const Color(0xFFFFF3D6));
    void ridge(Color color, double base, double height, double wave, double shift) {
      final p = Path()..moveTo(0, 760);
      for (var x = 0.0; x <= 1200; x += 8) {
        p.lineTo(x, base - height * (0.55 * math.sin(x / wave + shift) + 0.3 * math.sin(x / wave * 2.3 + shift * 2) + 0.1 * math.sin(x / wave * 6)));
      }
      c.drawPath(p..lineTo(1200, 760)..close(), Paint()..color = color);
    }

    ridge(const Color(0xFF9A7C93), 430, 110, 170, 0.6);
    ridge(const Color(0xFF6A6485), 490, 85, 130, 2.4);
    final lake = Rect.fromLTWH(0, 545, 1200, 215);
    c.drawRect(
        lake,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFE9A98A), Color(0xFF4D6188)]).createShader(lake));
    for (var i = 0; i < 9; i++) {
      final w = 150.0 - i * 9;
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(820 - w / 2 + (i.isOdd ? 14 : -10), 556 + i * 15, w, 4), const Radius.circular(2)),
          Paint()..color = const Color(0x99FFF3D6));
    }
    final tree = Paint()..color = const Color(0xFF22303B);
    for (final (x, h) in const [(40.0, 330.0), (120.0, 250.0), (190.0, 370.0), (270.0, 210.0), (1090.0, 290.0), (1165.0, 380.0)]) {
      for (var i = 0; i < 4; i++) {
        final top = 720 - h + i * h * 0.2, half = 26 + i * h * 0.075;
        c.drawPath(Path()..moveTo(x, top)..lineTo(x - half, top + h * 0.34)..lineTo(x + half, top + h * 0.34)..close(), tree);
      }
    }
    c.drawRect(const Rect.fromLTWH(0, 700, 1200, 60), tree);
  });
}

class _Store extends Store {
  _Store(super.client, super.prefs);
  @override
  List<List<String>> get people => [['!mia-si:example.org', '!mia-wa:example.org']];
}

class _Account extends AccountService {
  _Account(super.client, super.prefs) : _own = _Store(client, prefs);
  final Store _own;
  @override
  Store get store => _own;
}

class _Client extends Client {
  _Client(DatabaseApi database) : super('shots', database: database);
}

class _Database extends Fake implements DatabaseApi {
  final events = <String, List<Event>>{};
  final files = <String, Uint8List>{};
  @override
  int get maxFileSize => 1 << 24;
  @override
  Future<Uint8List?> getFile(Uri mxcUri) async => files['$mxcUri'];
  @override
  Future<void> storeFile(Uri mxcUri, Uint8List bytes, int time) async => files['$mxcUri'] = bytes;
  @override
  Future<List<Event>> getEventList(Room room, {int start = 0, bool onlySending = false, int? limit}) async =>
      (events[room.id.toString()] ?? const []).skip(start).take(limit ?? 30).toList();
  @override
  Future<User?> getUser(UserId userId, Room room) async => null;
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(List<String> events, Room room) async => [];
}
