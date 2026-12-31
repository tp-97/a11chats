import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:a11chats/chats/search_view.dart';
import 'package:a11chats/core/history.dart';
import 'package:a11chats/core/search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart' show CustomScrollView, DateTimeRange, ListTile, MaterialApp, Scaffold, SizedBox;
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:vodozemac/src/generated/frb_generated.dart' show RustLib, RustLibApi;

/// Im Test heißt schon die Suche `find`.
final _see = find;

/// Der Suchindex: vollständig, aktuell, verschlüsselt und schnell.
void main() {
  late _Client c;
  late Room r;
  late _Files files;
  setUpAll(() async {
    await initializeDateFormatting();
    RustLib.initMock(api: _Crypto());
  });
  setUp(() {
    c = _Client(_Database())..userID = UserId('@me:example.org');
    r = c.room('!a:example.org');
    files = _Files();
  });

  History open([Uint8List? Function()? key]) =>
      History(c, key ?? () => Uint8List.fromList(List.filled(32, 7)), files: files);

  Future<List<String>> find(History h, String query, {DateTimeRange? range, Kind kind = Kind.any}) async {
    final s = MessageSearch(h, c.rooms, query, range: range, kind: kind);
    await s.run();
    final ids = [for (final x in s.hits) x.id];
    s.dispose();
    return ids;
  }

  test('Findet erst auf dem Gerät, dann den ganzen Verlauf des Servers', () async {
    c.fill(r, 1200, local: 30);
    final h = open();
    final s = MessageSearch(h, c.rooms, 'Nummer');
    await s.run();
    expect(s.hits, hasLength(1200));
    expect((s.done, s.running), (1, false));
    expect(s.hits.first.id, r'$0', reason: 'die neueste zuerst');
    expect(s.hits[5].event.text, 'Nummer 5');
    s.dispose();

    // Danach reicht das Gerät, auch nach einem Neustart.
    final asked = c.asked;
    expect(await find(h, 'nummer 777'), [r'$777']);
    expect(await find(open(), 'Numer 1199'), [r'$1199']);
    expect(c.asked, asked);
  });

  testWidgets('Beim Weitertippen bleiben die Treffer stehen, bis es neue gibt', (t) async {
    c.fill(r, 60, local: 60);
    c.stand(r, null);
    final h = open();
    Future<void> show(String query) => t.pumpWidget(MaterialApp(
        home: Scaffold(body: SearchView(history: h, query: query, rooms: c.rooms, single: true, onOpen: (_) {}))));
    // Der Index liest echte Dateien.
    Future<void> work(int rounds) async {
      for (var i = 0; i < rounds; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await show('Nummer');
    await work(20);
    expect(_see.text('Nummer 0'), findsOneWidget);
    await t.drag(_see.byType(CustomScrollView), const Offset(0, -900));
    await t.pumpAndSettle();
    expect(_see.text('Nummer 0'), findsNothing);
    final seen = _see.byType(ListTile).evaluate().length;

    await show('Nummer 5');
    await t.pump(const Duration(milliseconds: 100));
    expect(_see.byType(ListTile), findsNWidgets(seen), reason: 'ohne Lücke');
    await show('Nummer 57');
    await work(20);
    expect(_see.text('Nummer 57'), findsOneWidget, reason: 'die neuen beginnen oben');
    expect(_see.text('Nummer 1'), findsNothing);

    await show('gibt es nicht');
    expect(_see.text('Nummer 57'), findsOneWidget);
    await work(40);
    expect(_see.text('Nummer 57'), findsNothing);
    expect(_see.text('No matching messages.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 4));
  });

  testWidgets('In einem Chat steht über dem Treffer, von wem er ist, bei einem selbst „You“', (t) async {
    c.fill(r, 1, local: 1);
    c.stand(r, null);
    final h = open();
    await t.runAsync(() => h.catchUp(r));
    c.receive(r, c.event(r, r'$ich', EventTypes.Message, {'msgtype': 'm.text', 'body': 'Nummer von mir'}, sender: '@me:example.org'));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: SearchView(history: h, query: 'Nummer', rooms: c.rooms, single: true, onOpen: (_) {}))));
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
    Finder hit(String text, String name) => _see.descendant(of: _see.widgetWithText(ListTile, text), matching: _see.text(name));
    expect(hit('Nummer von mir', 'You'), findsOneWidget);
    expect(hit('Nummer 0', 'You'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 4));
  });

  test('Neues, Bearbeitetes und Gelöschtes stimmt', () async {
    c.fill(r, 50, local: 50);
    final h = open();
    await h.catchUp(r);
    c.receive(r, c.text(r, r'$neu', 'Ganz frisch'));
    c.receive(r, c.edit(r, r'$b', r'$3', 'Nachgebessert'));
    c.receive(r, c.event(r, r'$l', EventTypes.Redaction, {'redacts': r'$4'}));
    expect(await find(h, 'frisch'), [r'$neu']);
    expect(await find(h, 'nachgebessert'), [r'$3']);
    expect(await find(h, 'nummer 3'), isNot(contains(r'$3')));
    expect(await find(h, 'nummer 4'), isNot(contains(r'$4')));
    // Auch in der Datei steht nichts Gelöschtes mehr.
    expect(await find(open(), 'nummer 4'), isNot(contains(r'$4')));
    // Fremde Bearbeitungen zählen nicht.
    c.receive(r, c.edit(r, r'$f', r'$5', 'Untergeschoben', sender: '@fremd:example.org'));
    expect(await find(h, 'untergeschoben'), isEmpty);
  });

  test('Bearbeitet und dann gelöscht: auch die Bearbeitung ist weg, selbst aus älteren Dateien', () async {
    final log = RoomLog()
      ..complete = true
      ..add(c.text(r, r'$x', 'Vorher'))
      ..add(c.edit(r, r'$b', r'$x', 'Geheimnis'))
      ..add(c.text(r, r'$y', 'Bleibt'))
      ..add(c.edit(r, r'$c', r'$y', 'Bleibt auch'));
    final old = log.toJson();
    log.add(c.event(r, r'$l', EventTypes.Redaction, {'redacts': r'$x'}));
    expect(jsonEncode(log.toJson()), allOf(isNot(contains('Geheimnis')), contains('Bleibt auch')));
    // So sah eine Datei der früheren Version aus.
    old['list'] = [for (final e in old['list']! as List) if ((e as List).first != r'$x') e];
    final read = RoomLog.fromJson(jsonDecode(jsonEncode(old)) as Map<String, dynamic>);
    expect(jsonEncode(read.toJson()), allOf(isNot(contains('Geheimnis')), contains('Bleibt auch')));
    expect(read.changed, isTrue, reason: 'damit es auch aus der Datei verschwindet');
  });

  test('Ein großer Index kommt vollständig aus dem eigenen Isolate zurück', () async {
    c.fill(r, 4000, local: 4000);
    c.stand(r, null);
    await open().catchUp(r);
    expect(files.all.values.single.length, greaterThan(200000));
    final log = await open().open(r);
    expect(log.list, hasLength(4000));
    expect(log.knows(r'$3999'), isTrue);
  });

  test('Bricht das Einlesen ab, bleibt alles Gelesene', () async {
    c.fill(r, 9000, local: 10);
    c.failAfter = 14;
    await open().build(() async => true, pause: Duration.zero);
    expect((await open().open(r)).list, hasLength(14 * 500 + 10));
  });

  test('Eine Lücke nach langer Zeit offline wird vom Server geschlossen', () async {
    c.fill(r, 300, local: 300);
    c.stand(r, null);
    final h = open();
    await h.catchUp(r);
    // 700 neue Nachrichten, von denen nur die letzten zehn mitkamen.
    c.fill(r, 700, local: 10, name: 'Lücke');
    c.synced(r);
    expect(await find(h, 'lücke'), hasLength(700));
    expect(await find(h, 'nummer'), hasLength(300));
    expect((await h.open(r)).list, hasLength(1000), reason: 'nichts doppelt');
  });

  test('Ein Abbruch in der Lücke verliert nichts', () async {
    c.fill(r, 100, local: 100);
    c.stand(r, null);
    final h = open();
    await h.catchUp(r);
    c.fill(r, 1300, local: 10, name: 'Lücke');
    c.synced(r);
    c.failAfter = 1;
    await expectLater(h.catchUp(r), throwsStateError);
    c.failAfter = null;
    expect(await find(h, 'lücke'), hasLength(1300));
  });

  test('Bearbeitungen vor ihrer Nachricht zählen, die neueste gewinnt', () async {
    c.server[r.id] = [
      c.edit(r, r'$b2', r'$x', 'Dritte Fassung', at: 3),
      c.edit(r, r'$b1', r'$x', 'Zweite Fassung', at: 2),
      c.text(r, r'$x', 'Erste Fassung', at: 1),
    ];
    c.stand(r, '0');
    final h = open();
    expect(await find(h, 'dritte'), [r'$x']);
    expect(await find(h, 'erste'), isEmpty);
  });

  test('Dateien und Links lassen sich ohne Server zeigen', () async {
    final photo = {'msgtype': 'm.image', 'body': 'foto.jpg', 'url': 'mxc://example.org/a', 'info': {'w': 10, 'h': 20}};
    c.local[r.id] = [
      c.event(r, r'$foto', EventTypes.Message, photo),
      c.text(r, r'$link', 'Schau https://example.org/x'),
      c.text(r, r'$text', 'Nur Text'),
    ];
    await find(open(), 'text');
    final h = open();
    expect(await find(h, '', kind: Kind.links), [r'$link']);
    final s = MessageSearch(h, c.rooms, '', kind: Kind.media);
    await s.run();
    expect(s.hits.single.event.content, photo);
    s.dispose();
  });

  test('Geteilte Beiträge zählen bei Instagram und Facebook nicht als Fotos und Videos', () async {
    const reel = 'https://www.instagram.com/reel/Abc/';
    Map<String, Object?> media(String type, [String? external]) =>
        {'msgtype': type, 'body': external ?? 'a', 'filename': 'a', 'url': 'mxc://example.org/a', 'external_url': ?external};
    for (final (net, shared) in [('instagram', false), ('facebook', false), ('telegram', true)]) {
      final room = c.room('!$net:example.org');
      // ignore: invalid_use_of_internal_member
      room.setState(StrippedStateEvent(
          type: 'm.bridge',
          content: {'bridgebot': '@${net}bot:example.org'},
          senderId: UserId('@${net}bot:example.org'),
          stateKey: 'x'));
      c.server[room.id] = c.local[room.id] = [
        c.event(room, '\$$net-foto', EventTypes.Message, media('m.image')),
        c.event(room, '\$$net-video', EventTypes.Message, media('m.video')),
        c.event(room, '\$$net-beitrag', EventTypes.Message, media('m.image', reel)),
        c.event(room, '\$$net-reel', EventTypes.Message, media('m.video', reel)),
        // Ohne Ziel lässt die Bridge die Adresse leer.
        c.event(room, '\$$net-leer', EventTypes.Message, media('m.image', '')),
      ];
      final sent = ['\$$net-foto', '\$$net-video'];
      final all = [...sent, '\$$net-beitrag', '\$$net-reel', '\$$net-leer'];
      Future<List<String>> found(History h, Kind kind) async {
        final s = MessageSearch(h, [room], '', kind: kind);
        await s.run();
        final ids = [for (final x in s.hits) x.id];
        s.dispose();
        return ids;
      }

      expect(await found(open(), Kind.media), unorderedEquals(shared ? all : sent), reason: net);
      expect(await found(open(), Kind.media), unorderedEquals(shared ? all : sent), reason: '$net aus der Datei');
      expect(await found(open(), Kind.any), unorderedEquals(all), reason: 'die Suche findet sie weiterhin');
    }
  });

  test('Ein Zeitraum kommt aus dem Index, sobald er vollständig ist', () async {
    c.fill(r, 100, local: 100);
    c.stand(r, null);
    final day = _start.subtract(const Duration(minutes: 40));
    final range = DateTimeRange(start: DateTime(day.year, day.month, day.day), end: DateTime(day.year, day.month, day.day));
    expect(await find(open(), '', range: range), hasLength(100));
    final past = DateTimeRange(start: DateTime(2020), end: DateTime(2020, 1, 2));
    expect(await find(open(), '', range: past), isEmpty);
    expect(c.asked, 0);
  });

  test('Auf dem Gerät liegt nichts Lesbares, und Verändertes wird neu gebaut', () async {
    c.fill(r, 20, local: 20);
    c.stand(r, null);
    await open().catchUp(r);
    final MapEntry(:key, :value) = files.all.entries.single;
    expect(key, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(latin1.decode(value), isNot(contains('Nummer')));
    value[40] ^= 1;
    expect(await find(open(), 'nummer'), hasLength(20));
    // Ein anderer Schlüssel findet die Datei gar nicht erst.
    final other = open(() => Uint8List.fromList(List.filled(32, 8)));
    expect((await other.open(r)).list, isEmpty);
  });

  test('Ohne Anmeldung wird nichts gespeichert, beim Abmelden alles gelöscht', () async {
    c.fill(r, 20, local: 20);
    await open(() => null).catchUp(r);
    expect(files.all, isEmpty);
    final h = open();
    await h.catchUp(r);
    expect(files.all, hasLength(1));
    await h.clear();
    expect(files.all, isEmpty);
  });

  test('Vorbereiten liest alle Chats ein, räumt auf und fängt nicht von vorn an', () async {
    c.fill(r, 1100, local: 10);
    final b = c.room('!b:example.org');
    c.fill(b, 20, local: 20);
    c.stand(b, null);
    files.all['00'] = Uint8List(3);
    final h = open();
    var on = true;
    await h.build(() async => on, pause: Duration.zero);
    expect(files.all, hasLength(2));
    expect((await h.open(r)).complete, isTrue);
    final asked = c.asked;
    await h.build(() async => on, pause: Duration.zero);
    expect(c.asked, asked);
    on = false;
    c.receive(r, c.text(r, r'$spät', 'Spät'));
    final read = files.read_;
    await h.build(() async => on, pause: Duration.zero);
    expect(files.read_, read, reason: 'nicht erlaubt, also passiert nichts');
  });

  test('Ohne Verbindung findet die Suche, was da ist', () async {
    c.fill(r, 900, local: 100);
    c.failAfter = 0;
    expect(await find(open(), 'nummer'), hasLength(100));
  });

  test('100.000 Nachrichten sind schnell durchsucht', () async {
    final random = Random(1);
    final words = [for (var i = 0; i < 20000; i++) String.fromCharCodes([for (var j = 0; j < 4 + random.nextInt(8); j++) 97 + random.nextInt(26)])];
    final log = await open().open(r);
    for (var i = 0; i < 100000; i++) {
      log.add(c.text(r, '\$$i', [for (var j = 0; j < 12; j++) words[random.nextInt(words.length)]].join(' ')));
    }
    log.complete = true;
    final h = History(c, () => null, files: files);
    final target = await h.open(r);
    target.list.addAll(log.list);
    target.complete = true;
    final watch = Stopwatch()..start();
    await find(h, 'urlaub');
    final first = watch.elapsedMilliseconds;
    watch.reset();
    await find(h, 'geburtstag');
    // ignore: avoid_print
    print('Suche: zuerst $first ms, danach ${watch.elapsedMilliseconds} ms');
    // Üblich sind ein bis zwei Sekunden. Die Grenze ist weit, weil der Test auch auf ausgelasteten Rechnern läuft.
    expect(watch.elapsedMilliseconds, lessThan(15000));
  });
}

final _start = DateTime(2026, 12, 20, 12);

class _Client extends Client {
  _Client(this.db) : super('test', database: db);
  final _Database db;
  Map<String, List<Event>> get local => db.events;

  /// Der ganze Verlauf je Chat, neueste zuerst. Die Stelle ist der Index.
  final server = <String, List<Event>>{};
  int asked = 0;
  int? failAfter;

  Room room(String id) {
    final r = Room(id: RoomId(id), client: this);
    // ignore: invalid_use_of_internal_member
    r.lastEvent = text(r, 'zuletzt', '');
    rooms.add(r);
    return r;
  }

  /// Ab welcher Stelle der Server Älteres liefert.
  // ignore: invalid_use_of_internal_member
  void stand(Room r, String? at) => r.prev_batch = at;

  Event event(Room r, String id, String type, Map<String, Object?> content, {String sender = '@a:example.org', int at = 0}) =>
      Event(
          content: content,
          type: type,
          eventId: EventId(id),
          senderId: UserId(sender),
          status: EventStatus.synced,
          originServerTs: _start.add(Duration(minutes: at)),
          room: r);
  Event text(Room r, String id, String body, {int at = 0}) =>
      event(r, id, EventTypes.Message, {'msgtype': 'm.text', 'body': body}, at: at);
  Event edit(Room r, String id, String of, String body, {String sender = '@a:example.org', int at = 0}) =>
      event(r, id, EventTypes.Message, {
        'msgtype': 'm.text',
        'body': '* $body',
        'm.new_content': {'msgtype': 'm.text', 'body': body},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': of},
      }, sender: sender, at: at);

  /// Legt [count] neueste Nachrichten an, von denen die letzten [local] auf dem Gerät sind.
  void fill(Room r, int count, {required int local, String name = 'Nummer'}) {
    final fresh = [
      for (var i = 0; i < count; i++) text(r, name == 'Nummer' ? '\$$i' : '\$$name$i', '$name $i', at: -i)
    ];
    final all = server[r.id] = [...fresh, ...?server[r.id]];
    this.local[r.id] = all.take(local).toList();
    stand(r, '$local');
  }

  void receive(Room r, Event e) {
    local[r.id] = [e, ...?local[r.id]];
    server[r.id] = [e, ...?server[r.id]];
    synced(r);
  }

  void synced(Room r) =>
      onSync.add(SyncUpdate(nextBatch: 'n', rooms: RoomsUpdate(join: {r.id: JoinedRoomUpdate()})));

  @override
  Future<GetRoomEventsResponse> getRoomEvents(RoomId roomId, Direction dir,
      {String? from, String? to, int? limit, String? filter}) async {
    if (failAfter != null && failAfter! <= 0) throw StateError('offline');
    if (failAfter != null) failAfter = failAfter! - 1;
    asked++;
    final all = server[roomId.toString()]!, at = int.parse(from!), end = min(at + limit!, all.length);
    return GetRoomEventsResponse(
        chunk: [for (final e in all.sublist(at, end)) MatrixEvent.fromJson(e.toJson())],
        start: from,
        end: end >= all.length ? null : '$end');
  }

  @override
  Future<EventContext> getEventContext(RoomId roomId, EventId eventId, {int? limit, String? filter}) =>
      throw StateError('offline');
}

class _Database extends Fake implements DatabaseApi {
  final events = <String, List<Event>>{};
  @override
  Future<List<Event>> getEventList(Room room, {int start = 0, bool onlySending = false, int? limit}) async =>
      (events[room.id] ?? const []).skip(start).take(limit ?? 100000).toList();
}

class _Files implements HistoryFiles {
  final all = <String, Uint8List>{};
  int read_ = 0;
  @override
  Future<Uint8List?> read(String name) async {
    read_++;
    return all[name];
  }

  @override
  Future<void> write(String name, Uint8List bytes) async => all[name] = bytes;
  @override
  Future<void> delete(String name) async => all.remove(name);
  @override
  Future<List<String>> names() async => [...all.keys];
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
  Uint8List crateBindingsHmac({required List<int> key, required List<int> input}) => _mix(key, input);
}
