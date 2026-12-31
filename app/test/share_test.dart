import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:a11chats/chats/forward_page.dart';
import 'package:a11chats/chats/share_page.dart';
import 'package:a11chats/core/device.dart';
import 'package:a11chats/core/files.dart';
import 'package:a11chats/core/networks.dart';
import 'package:a11chats/core/link_draft.dart';
import 'package:a11chats/core/outbox.dart';
import 'package:a11chats/core/share.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Device;
import 'package:shared_preferences/shared_preferences.dart';

/// Ordner für Bilder der Oberfläche, zum Ansehen beim Entwickeln.
final _shots = Platform.environment['A11_SHOTS'];

void main() {
  final client = _Client('test', database: _NoDatabase())..userID = UserId('@me:example.org');

  _Room room(String id, String name, String net, {List<String> tags = const [], Map<String, Object?>? files}) {
    final r = _Room(RoomId('!$id:example.org'), client);
    void state(String type, String key, Map<String, Object?> content) =>
        // ignore: invalid_use_of_internal_member
        r.setState(StrippedStateEvent(type: type, content: content, senderId: UserId('@a:example.org'), stateKey: key));
    state(EventTypes.RoomName, '', {'name': name});
    state('m.bridge', 'x', {'bridgebot': '@${net}bot:example.org'});
    if (files != null) state('com.beeper.room_features', '', {'file': files});
    r.roomAccountData['m.tag'] = BasicEvent(type: 'm.tag', content: {'tags': {for (final t in tags) t: <String, Object?>{}}});
    return r;
  }

  Future<Usage> usage() async {
    SharedPreferences.setMockInitialValues({});
    return Usage(await SharedPreferences.getInstance());
  }

  test('Neue Nachrichten zählen mehr als alte, und der Stand bleibt erhalten', () async {
    final u = await usage();
    expect(u.isNew, isTrue);
    final now = DateTime.utc(2030);
    for (var i = 0; i < 5; i++) {
      u.add('früher', now.subtract(const Duration(days: 120)));
    }
    u.add('heute', now);
    expect(u['heute'], greaterThan(u['früher']));
    u.add('zweimal', now.subtract(const Duration(days: 20)));
    u.add('zweimal', now.subtract(const Duration(days: 20)));
    expect(u['zweimal'], greaterThan(u['heute']));
    await u.save();
    final again = Usage(await SharedPreferences.getInstance());
    expect(again.isNew, isFalse);
    expect(again['zweimal'], u['zweimal']);
  });

  test('Im Teilen-Menü stehen die meistgenutzten Chats vorn', () async {
    final u = await usage();
    final rooms = [
      room('a', 'Anna', 'whatsapp'),
      room('b', 'Bernd', 'signal'),
      room('c', 'Clara', 'signal'),
      room('d', 'Dora', 'whatsapp', tags: ['m.lowpriority']),
      room('e', 'Anna', 'signal'),
      room('f', 'Kanal', 'whatsapp')..writable = false,
    ];
    final now = DateTime.now();
    void write(int i, int n) {
      for (var k = 0; k < n; k++) {
        u.add(rooms[i].id, now);
      }
    }

    write(0, 2);
    write(1, 3);
    write(3, 9);
    write(4, 2);
    write(5, 9);
    List<String> ids(List<Room> r) => [for (final x in r) x.id.toString().substring(1, 2)];
    final alone = topChats(rooms, u, (id) => [id]);
    expect(ids(alone).first, 'b');
    expect(ids(alone).last, 'c');
    expect(ids(alone), unorderedEquals(['a', 'b', 'c', 'e']), reason: 'ohne Archiv und ohne Chats nur zum Lesen');
    expect(shareNames(alone), containsAll(['Anna (WhatsApp)', 'Anna (Signal)', 'Bernd', 'Clara']));
    // Zusammengefasst zählt die Person als Ganzes und steht nur einmal da.
    final both = [rooms[0].id.toString(), rooms[4].id.toString()];
    write(4, 1);
    final merged = topChats(rooms, u, (id) => both.contains(id) ? both : [id]);
    expect(ids(merged), ['e', 'b', 'c']);
    expect(shareNames(merged).first, 'Anna');
    expect(shareNames(merged, (r) => r == rooms[4] ? rooms[1] : r), ['Bernd (Signal)', 'Bernd (Signal)', 'Clara'],
        reason: 'heißt wie im Hauptnetzwerk');
    expect(topChats(rooms, u, (id) => [id], limit: 2), hasLength(2));
  });

  test('Videoformate: genau genannt, als Gruppe oder gar nicht', () {
    Room video(Map<String, Object?>? types) => room('a', 'A', 'linkedin', files: {'m.video': {'mime_types': ?types}});
    expect(room('a', 'A', 'signal').accepts('m.video', 'video/webm'), isTrue);
    expect(video(null).accepts('m.video', 'video/webm'), isTrue);
    expect(video({'video/mp4': 2}).accepts('m.video', 'video/webm'), isFalse);
    expect(video({'video/mp4': 2, 'video/*': 1}).accepts('m.video', 'video/webm'), isTrue);
    expect(video({'video/webm': -2, 'video/*': 1}).accepts('m.video', 'video/webm'), isFalse);
    expect(video({'video/mp4': 2}).accepts('m.image', 'image/jpeg'), isFalse);
  });

  test('Bildtext nur, wo das Netzwerk ihn mitschickt', () {
    expect(room('a', 'A', 'signal').canCaption('m.image', 10), isTrue);
    final r = room('b', 'B', 'signal', files: {
      'm.image': {'caption': 2, 'max_caption_length': 20},
      'm.file': {'caption': -2},
      'm.audio': <String, Object?>{},
    });
    expect(r.canCaption('m.image', 20), isTrue);
    expect(r.canCaption('m.image', 21), isFalse);
    expect(r.canCaption('m.file', 1), isFalse);
    expect(r.canCaption('m.audio', 1), isFalse);
    expect(r.canCaption('m.video', 1), isFalse);
  });

  test('Eine weitergeleitete Sprachnachricht behält ihre Lautstärken und bleibt eine, wo es geht', () {
    const voice = 'org.matrix.msc3245.voice', audio = 'org.matrix.msc1767.audio';
    final from = room('a', 'A', 'signal');
    final e = Event(
        content: {
          'msgtype': 'm.audio',
          'body': 'Sprachnachricht.ogg',
          'url': 'mxc://example.org/a',
          voice: <String, Object?>{},
          audio: {'duration': 1000, 'waveform': [1, 2, 3]},
        },
        type: EventTypes.Message,
        eventId: EventId('a'),
        senderId: UserId('@x:example.org'),
        originServerTs: DateTime(2026),
        room: from);
    expect(forwardContent(e, from), e.content);
    final plain = forwardContent(e, room('b', 'B', 'signal', files: {'m.audio': <String, Object?>{}}));
    expect(plain.containsKey(voice), isFalse);
    expect(plain[audio], e.content[audio]);
  });

  group('Senden', () {
    final folder = Directory.systemTemp.createTempSync('a11share');
    tearDownAll(() => folder.deleteSync(recursive: true));
    final shot = GlobalKey();
    late Uint8List picture;
    late Map<String, String?> copies;
    bool? result;

    setUp(() {
      result = null;
      copies = {};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('a11chats/device'), (c) async {
        final uri = (c.arguments as Map?)?['uri'] as String?;
        if (c.method == 'sharedThumbnail') return uri!.endsWith('.pdf') ? null : picture;
        if (c.method != 'copyShared') return null;
        if (uri!.contains('weg')) throw PlatformException(code: 'fehler');
        if (uri.contains('riesig')) return null;
        final f = File('${folder.path}/${copies.length}')..writeAsStringSync('Inhalt');
        return copies[uri] = f.path;
      });
    });

    Future<void> open(WidgetTester t, Shared shared, List<Room> rooms) async {
      t.view.physicalSize = const Size(800, 1700);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        final r = ui.PictureRecorder();
        Canvas(r)
          ..drawColor(Colors.teal, BlendMode.src)
          ..drawCircle(const Offset(200, 150), 90, Paint()..color = Colors.amber);
        final image = await r.endRecording().toImage(400, 300);
        picture = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      });
      await t.pumpWidget(RepaintBoundary(
          key: shot,
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: Scaffold(body: Builder(
                  builder: (c) => TextButton(
                      onPressed: () async => result = await Navigator.of(c)
                          .push<bool>(MaterialPageRoute(builder: (_) => SharePage(outbox: Outbox(client), shared: shared, rooms: rooms))),
                      child: const Text('los')))))));
      await t.tap(find.text('los'));
      await settle(t);
    }

    Future<void> save(WidgetTester t, String name) async {
      if (_shots == null) return;
      await t.runAsync(() async {
        final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_shots/share_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    const photo = SharedFile('content://x/foto', 'foto.jpg', 'image/jpeg');

    testWidgets('Ein Bild geht mit Text in einer Nachricht raus', (t) async {
      final a = room('a', 'Anna', 'whatsapp');
      await open(t, const Shared(text: 'Schau mal', files: [photo]), [a]);
      await save(t, 'photo');
      expect(find.text('Send to Anna'), findsOneWidget);
      expect(a.sent, isEmpty, reason: 'erst nach dem Tipp');
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      expect(a.sent, ['foto.jpg m.image Schau mal']);
      expect(result, isTrue);
      expect(File(copies.values.single!).existsSync(), isFalse, reason: 'die Zwischendatei ist weg');
    });

    testWidgets('Im Browser Geteiltes liegt schon bereit, zu Großes bleibt weg', (t) async {
      final a = room('a', 'Anna', 'whatsapp');
      LocalFile local(String name, String mime, {int size = 3}) =>
          LocalFile(name, mime: mime, length: () async => size, read: () async => picture);
      await open(
          t,
          Shared(files: [
            SharedFile.local(local('foto.png', 'image/png')),
            SharedFile.local(local('film.mp4', 'video/mp4', size: uploadLimit + 1)),
            SharedFile.local(local('notiz', '')),
          ]),
          [a]);
      expect(find.byType(Image), findsOneWidget);
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      expect(a.sent, hasLength(2));
      expect(a.sent.first, 'foto.png m.image null');
      expect(copies, isEmpty);
      expect(find.textContaining('film.mp4 is too large'), findsOneWidget);
    });

    testWidgets('Mehrere Dateien an mehrere Chats, der Text folgt einmal', (t) async {
      final a = room('a', 'Anna', 'whatsapp'), b = room('b', 'Bernd', 'signal');
      const pdf = SharedFile('content://x/plan.pdf', 'plan.pdf', 'application/pdf');
      await open(t, const Shared(files: [photo, pdf]), [a, b]);
      await t.enterText(find.byType(TextField), 'Für morgen');
      await t.pump();
      await save(t, 'files');
      await t.tap(find.byTooltip('Send'));
      // Jede Datei wird wirklich gelesen, das dauert unterschiedlich lange.
      for (var i = 0; i < 20 && b.sent.length < 3; i++) {
        await settle(t);
      }
      for (final r in [a, b]) {
        expect(r.sent, ['foto.jpg m.image null', 'plan.pdf m.file null', 'Für morgen']);
      }
    });

    testWidgets('Nur Text lässt sich vor dem Senden ändern', (t) async {
      final a = room('a', 'Anna', 'whatsapp');
      await open(t, const Shared(text: 'Lies das'), [a]);
      await save(t, 'text');
      await t.enterText(find.byType(TextField), 'Lies das: morgen');
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      expect(a.sent, ['Lies das: morgen']);
    });

    testWidgets('Ein geteilter Link zeigt seine Vorschau und nimmt sie zu allen Chats mit', (t) async {
      LinkWatcher.load = (url) async => LinkDraft(url, title: 'Ein Titel');
      addTearDown(() => LinkWatcher.load = loadLink);
      final a = room('a', 'Anna', 'whatsapp'), b = room('b', 'Bernd', 'signal');
      await open(t, const Shared(text: 'https://example.org'), [a, b]);
      expect(find.text('Ein Titel'), findsOneWidget);
      await save(t, 'link');
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      for (final r in [a, b]) {
        expect(r.sent, ['https://example.org Ein Titel']);
      }
    });

    testWidgets('Unlesbar oder zu groß: verständlicher Hinweis auch nach dem Schließen, nichts geht raus', (t) async {
      final a = room('a', 'Anna', 'whatsapp');
      await open(
          t,
          const Shared(text: 'Text', files: [
            SharedFile('content://x/weg', 'weg.jpg', 'image/jpeg'),
            SharedFile('content://x/riesig', 'riesig.mp4', 'video/mp4'),
          ]),
          [a]);
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      expect(a.sent, isEmpty);
      expect(find.textContaining('weg.jpg couldn\'t be read.'), findsOneWidget);
      expect(find.textContaining('riesig.mp4 is too large'), findsOneWidget);
    });

    testWidgets('Die Seite schließt sich sofort, auch wenn das Hochladen noch dauert', (t) async {
      final a = room('a', 'Anna', 'whatsapp')..slow = Completer();
      await open(t, const Shared(files: [photo]), [a]);
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      expect(result, isTrue);
      expect(find.byType(SharePage), findsNothing);
      expect(find.text('los'), findsOneWidget);
      expect(a.sent, isEmpty);
      a.slow!.complete();
      await settle(t);
      expect(a.sent, ['foto.jpg m.image null']);
    });

    testWidgets('Bricht das Senden ab, sagt die App, wie es weitergeht', (t) async {
      final a = room('a', 'Anna', 'whatsapp')..broken = true;
      await open(t, const Shared(files: [photo]), [a]);
      await t.tap(find.byTooltip('Send'));
      await settle(t);
      expect(result, isTrue);
      expect(find.textContaining('Not everything was sent'), findsOneWidget);
    });
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

class _Room extends Room {
  _Room(RoomId id, Client client) : super(id: id, client: client, membership: Membership.join);
  final sent = <String>[];
  bool broken = false, writable = true;

  /// Hält das Hochladen an.
  Completer<void>? slow;

  @override
  bool get canSendDefaultMessages => writable;

  @override
  Future<EventId?> sendFileEvent(MatrixFile file,
      {String? txid,
      Event? inReplyTo,
      EventId? editEventId,
      int? shrinkImageMaxDimension,
      MatrixImageFile? thumbnail,
      Map<String, dynamic>? extraContent,
      EventId? threadRootEventId,
      EventId? threadLastEventId,
      bool displayPendingEvent = true}) async {
    await slow?.future;
    if (broken) throw StateError('offline');
    sent.add('${file.name} ${file.msgType} ${extraContent?['body']}');
    return EventId('\$1');
  }

  @override
  Future<EventId?> sendEvent(Map<String, dynamic> content,
      {String type = EventTypes.Message,
      String? txid,
      Event? inReplyTo,
      EventId? editEventId,
      EventId? threadRootEventId,
      EventId? threadLastEventId,
      bool displayPendingEvent = true}) async {
    final link = (content[previewKey] as List?)?.single as Map?;
    sent.add('${content['body']} ${link?['og:title']}');
    return EventId('\$3');
  }

  @override
  Future<EventId?> sendTextEvent(String message,
      {String? txid,
      Event? inReplyTo,
      EventId? editEventId,
      bool parseMarkdown = true,
      bool parseCommands = true,
      String msgtype = MessageTypes.Text,
      EventId? threadRootEventId,
      EventId? threadLastEventId,
      StringBuffer? commandStdout,
      bool addMentions = true,
      bool displayPendingEvent = true}) async {
    sent.add(message);
    return EventId('\$2');
  }
}

class _Client extends Client {
  _Client(super.name, {required super.database});
  @override
  Future<void> handleSync(SyncUpdate sync, {Direction? direction}) async {}
}

class _NoDatabase implements DatabaseApi {
  final _files = <Uri, Uint8List>{};
  @override
  Future<void> storeFile(Uri mxcUri, Uint8List bytes, int time) async => _files[mxcUri] = bytes;
  @override
  Future<Uint8List?> getFile(Uri mxcUri) async => _files[mxcUri];
  @override
  Future<void> transaction(Future<void> Function() action) => action();
  @override
  dynamic noSuchMethod(Invocation i) => null;
}
