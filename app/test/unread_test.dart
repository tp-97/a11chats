import 'dart:math';

import 'package:a11chats/chats/bubble.dart';
import 'package:a11chats/chats/chat_page.dart';
import 'package:a11chats/chats/composer.dart';
import 'package:a11chats/core/account.dart';
import 'package:a11chats/parts.dart';
import 'package:a11chats/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

const anna = '@whatsapp_1:example.org', me = '@me:example.org';

// ignore_for_file: invalid_use_of_internal_member

/// Ein Chat öffnet sich an der ältesten ungelesenen Nachricht.
void main() {
  late SharedPreferences prefs;
  late _Client c;
  late _Database db;
  late AccountService account;
  late List<_Room> rooms;
  setUpAll(initializeDateFormatting);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = _Database();
    c = _Client(db)
      ..userID = UserId(me)
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    rooms = [_Room('!a:example.org', c), _Room('!b:example.org', c)];
    c.rooms.addAll(rooms);
    account = AccountService(c, prefs);
  });

  Event text(Room r, String id, int minute, {String from = anna, EventStatus status = EventStatus.synced}) => Event(
      content: {'msgtype': 'm.text', 'body': 'Text $id'},
      type: EventTypes.Message,
      eventId: EventId(id),
      senderId: UserId(from),
      status: status,
      originServerTs: DateTime(2026, 12, 20).add(Duration(minutes: minute)),
      room: r);

  /// [count] Nachrichten, davon die letzten [unread] ungelesen. `m0` ist die älteste.
  void fill(Room r, int count, int unread, {String id = 'm', int every = 1}) {
    db.events[r.id] = [for (var i = count - 1; i >= 0; i--) text(r, '$id$i', i * every)];
    r.notificationCount = unread;
    if (count > unread) {
      r.receiptState.global.latestOwnReceipt = LatestReceiptStateData(EventId('$id${count - unread - 1}'), 0);
    }
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, {int chats = 1, String? design}) async {
    if (design != null) await prefs.setString('design', design);
    final theme = ThemeSettings(prefs);
    t.view
      ..physicalSize = const Size(420, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: design == null ? null : theme.theme(Brightness.light),
        home: ChatPage(rooms: rooms.take(chats).toList(), account: account, theme: theme)));
    await settle(t);
  }

  Future<void> receive(WidgetTester t, Event e) async {
    db.events[e.room.id]!.insert(0, e);
    c.onTimelineEvent.add(e);
    await t.idle();
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    account.imports.dispose();
    await t.pump(const Duration(minutes: 1));
  }

  final list = find.byType(CustomScrollView), arrow = find.byIcon(Icons.keyboard_arrow_down);
  Finder bubble(String id) => find.byWidgetPredicate((w) => w is MessageBubble && w.event.eventId.toString() == id);
  Finder banner(String n) => find.text('$n new messages');
  ScrollPosition position(WidgetTester t) =>
      t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
  void atEnd(WidgetTester t, String id) {
    expect(t.getRect(list).bottom - t.getRect(bubble(id)).bottom, inInclusiveRange(0, 20), reason: '$id steht unten');
    expect(arrow, findsNothing);
  }

  /// Das Banner steht oben, darüber die letzte gelesene, darunter die erste ungelesene Nachricht.
  void atBanner(WidgetTester t, String n, String read, String unread) {
    final top = t.getRect(list).top, at = t.getRect(banner(n));
    expect(at.top - top, inInclusiveRange(40, 110));
    expect(t.getRect(bubble(read)).bottom, lessThanOrEqualTo(at.top));
    expect(t.getRect(bubble(unread)).top, inInclusiveRange(at.bottom, at.bottom + 20));
  }

  testWidgets('Öffnet an der ältesten ungelesenen, der Pfeil führt ans Ende', (t) async {
    fill(rooms[0], 60, 20);
    await open(t);
    atBanner(t, '20', 'm39', 'm40');
    expect(bubble('m59').hitTestable(), findsNothing);
    expect(rooms[0].read, ['m59']);
    await t.tap(arrow);
    await settle(t);
    atEnd(t, 'm59');
    await close(t);
  });

  for (final chats in [1, 2]) {
    testWidgets('Schwebende Leisten verdecken weder Banner noch Ende ($chats Chats)', (t) async {
      fill(rooms[0], 60, 20);
      if (chats > 1) db.events[rooms[1].id] = [];
      await open(t, chats: chats, design: 'float');
      final bars = find.byType(Hovering), composer = find.byType(Composer);
      expect(bars, findsNWidgets(chats));
      final covered = [for (var i = 0; i < chats; i++) t.getRect(bars.at(i)).bottom].reduce(max);
      expect(t.getRect(list), const Rect.fromLTWH(0, 0, 420, 800), reason: 'der Verlauf geht hinter den Leisten durch');
      expect(t.getRect(banner('20')).top - covered, inInclusiveRange(0, 110));

      void atComposer(String id) =>
          expect(t.getRect(composer).top - t.getRect(bubble(id)).bottom, inInclusiveRange(0, 20), reason: '$id steht frei');
      await t.tap(arrow);
      await settle(t);
      atComposer('m59');
      await receive(t, text(rooms[0], 'neu', 70));
      atComposer('neu');

      // Ein höheres Feld und die Tastatur schieben den Verlauf mit nach oben.
      await t.enterText(find.descendant(of: composer, matching: find.byType(TextField)), 'eins\nzwei\ndrei');
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settle(t);
      expect(t.getRect(composer).bottom, 500);
      atComposer('neu');
      await close(t);
    });
  }

  testWidgets('Ohne Ungelesenes am Ende und ohne Banner', (t) async {
    fill(rooms[0], 60, 0);
    await open(t);
    atEnd(t, 'm59');
    expect(find.textContaining('new message'), findsNothing);
    expect(position(t).pixels, 0);
    await close(t);
  });

  testWidgets('Passt alles Ungelesene ins Bild, steht das Ende unten', (t) async {
    fill(rooms[0], 60, 2);
    await open(t);
    atEnd(t, 'm59');
    expect(t.getRect(banner('2')).bottom, lessThanOrEqualTo(t.getRect(bubble('m58')).top));
    await receive(t, text(rooms[0], 'neu', 70));
    atEnd(t, 'neu');
    await close(t);
  });

  testWidgets('Eine einzelne neue Nachricht bekommt kein Banner', (t) async {
    fill(rooms[0], 60, 1);
    await open(t);
    atEnd(t, 'm59');
    expect(find.textContaining('new message'), findsNothing);
    await receive(t, text(rooms[0], 'neu', 70));
    atEnd(t, 'neu');
    expect(find.textContaining('new message'), findsNothing);
    await close(t);
  });

  testWidgets('Wenig Gelesenes davor oder gar keines lässt keine Lücke', (t) async {
    for (final (count, unread) in [(3, 2), (31, 30), (30, 30), (45, 3)]) {
      fill(rooms[0], count, unread);
      if (count == unread) rooms[0].receiptState.global.latestOwnReceipt = null;
      await open(t);
      final p = position(t), why = '$count/$unread';
      expect(banner('$unread'), findsOneWidget, reason: why);
      p.jumpTo(p.maxScrollExtent);
      await settle(t);
      p.jumpTo(p.maxScrollExtent);
      await settle(t);
      final top = t.getRect(bubble('m0')).top - t.getRect(list).top;
      if (count > 10) expect(top, inInclusiveRange(0, 110), reason: why);
      p.jumpTo(p.minScrollExtent);
      await settle(t);
      p.jumpTo(p.minScrollExtent);
      await settle(t);
      atEnd(t, 'm${count - 1}');
      await t.pumpWidget(const SizedBox());
    }
    await close(t);
  });

  testWidgets('Hunderte ungelesene werden nachgeladen, aber nicht alle aufgebaut', (t) async {
    fill(rooms[0], 700, 500);
    await open(t);
    atBanner(t, '500', 'm199', 'm200');
    expect(find.byType(MessageBubble, skipOffstage: false).evaluate().length, lessThan(80));
    await t.tap(arrow);
    await settle(t);
    atEnd(t, 'm699');
    expect(position(t).pixels, 0);
    // Von dort lässt sich wieder ganz normal nach oben lesen.
    for (var i = 0; i < 60 && banner('500').evaluate().isEmpty; i++) {
      position(t).jumpTo(position(t).pixels + 700);
      await t.pump();
    }
    expect(banner('500'), findsOneWidget);
    await close(t);
  });

  testWidgets('Neues verschiebt nicht, was man gerade liest', (t) async {
    fill(rooms[0], 60, 20);
    await open(t);
    final before = t.getRect(bubble('m42'));
    await receive(t, text(rooms[0], 'neu', 70));
    expect(t.getRect(bubble('m42')), before);
    expect(banner('20'), findsOneWidget);
    await t.tap(arrow);
    await settle(t);
    atEnd(t, 'neu');
    await receive(t, text(rooms[0], 'neu2', 71));
    atEnd(t, 'neu2');
    await close(t);
  });

  testWidgets('Vom Ende aus lässt sich nach oben scrollen, mit Finger und Mausrad', (t) async {
    fill(rooms[0], 60, 20);
    await open(t);
    await t.tap(arrow);
    await settle(t);
    double from() => position(t).pixels - position(t).minScrollExtent;
    expect(from(), 0);
    await t.drag(list, const Offset(0, 200));
    await settle(t);
    expect(from(), greaterThan(150));
    await t.drag(list, const Offset(0, -600));
    await settle(t);
    expect(from(), 0);
    final end = position(t).pixels;
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(t.getCenter(list));
    for (var i = 1; i <= 12; i++) {
      await t.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      await t.pump();
      expect(position(t).pixels - end, closeTo(i * 100, 1));
    }
    await close(t);
  });

  testWidgets('Die eigene Nachricht ist nach dem Senden zu sehen', (t) async {
    fill(rooms[0], 60, 20);
    await open(t);
    await receive(t, text(rooms[0], 'eigen', 70, from: me, status: EventStatus.sending));
    atEnd(t, 'eigen');
    await close(t);
  });

  testWidgets('Während des Übergangs entstehen die Zeilen nach und nach', (t) async {
    fill(rooms[0], 60, 20);
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    t.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(
        builder: (_) => ChatPage(rooms: [rooms[0]], account: account, theme: ThemeSettings(prefs))));
    var last = 0, most = 0;
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 16));
      final now = find.byType(MessageBubble, skipOffstage: false).evaluate().length;
      most = max(most, now - last);
      last = now;
    }
    expect(most, lessThanOrEqualTo(4));
    await settle(t);
    atBanner(t, '20', 'm39', 'm40');
    await close(t);
  });

  testWidgets('Eine eigene Nachricht gilt als gelesen, eine Reaktion zählt nicht', (t) async {
    fill(rooms[0], 40, 12);
    db.events[rooms[0].id]![11] = text(rooms[0], 'eigen', 28, from: me);
    db.events[rooms[0].id]![2] = Event(
        content: {'m.relates_to': {'rel_type': 'm.annotation', 'event_id': 'm3', 'key': '👍'}},
        type: EventTypes.Reaction,
        eventId: EventId('r'),
        senderId: UserId(anna),
        status: EventStatus.synced,
        originServerTs: DateTime(2026, 12, 20, 0, 37),
        room: rooms[0]);
    await open(t);
    expect(banner('10'), findsOneWidget);
    await close(t);
  });

  testWidgets('Zusammengefasste Chats: die älteste ungelesene aus allen', (t) async {
    // Der zweite Chat reicht in 30 Nachrichten nicht so weit zurück wie das Ungelesene im ersten.
    fill(rooms[0], 60, 20, id: 'a', every: 10);
    fill(rooms[1], 600, 5, id: 'b');
    await open(t, chats: 2);
    atBanner(t, '25', 'b399', 'a40');
    await close(t);
  });

  testWidgets('Stumme Chats ebenso', (t) async {
    c.accountData['m.push_rules'] = BasicEvent(type: 'm.push_rules', content: {
      'global': {
        'override': [
          {'rule_id': '${rooms[0].id}', 'default': false, 'enabled': true, 'actions': <Object>[], 'conditions': <Object>[]},
        ],
      },
    });
    fill(rooms[0], 60, 20);
    rooms[0].notificationCount = 0;
    await open(t);
    atBanner(t, '20', 'm39', 'm40');
    await t.pumpWidget(const SizedBox());
    rooms[0].receiptState.global.latestOwnReceipt = LatestReceiptStateData(EventId('m59'), 0);
    await open(t);
    atEnd(t, 'm59');
    expect(find.textContaining('new message'), findsNothing);
    await close(t);
  });

  testWidgets('Ist der Rest nicht zu laden, beginnt es beim ältesten Vorhandenen', (t) async {
    fill(rooms[0], 25, 25);
    rooms[0]
      ..prev_batch = 'weiter'
      ..receiptState.global.latestOwnReceipt = LatestReceiptStateData(EventId('fehlt'), 0);
    await open(t);
    expect(banner('25+'), findsOneWidget);
    expect(rooms[0].read, ['m24']);
    await close(t);
  });

  testWidgets('Was im Hintergrund ankam, wird beim Zurückkommen gezeigt', (t) async {
    fill(rooms[0], 40, 0);
    await open(t);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    for (var i = 40; i < 65; i++) {
      final e = text(rooms[0], 'm$i', i);
      db.events[rooms[0].id]!.insert(0, e);
      c.onTimelineEvent.add(e);
    }
    rooms[0].notificationCount = 25;
    rooms[0].receiptState.global.latestOwnReceipt = LatestReceiptStateData(EventId('m39'), 0);
    await t.idle();
    expect(rooms[0].read, ['m39']);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
    atBanner(t, '25', 'm39', 'm40');
    expect(rooms[0].read, ['m39', 'm64']);
    await close(t);
  });
}

class _Room extends Room {
  _Room(String id, Client client)
      : super(id: RoomId(id), client: client, summary: RoomSummary.fromJson({'m.joined_member_count': 4}));
  final read = <String>[];
  @override
  Future<void> setReadMarker(EventId? eventId, {String? mRead, bool? public}) async => read.add('$eventId');
}

class _Client extends Client {
  _Client(DatabaseApi db) : super('test', database: db);
  @override
  Future<GetRoomEventsResponse> getRoomEvents(RoomId roomId, Direction dir,
          {String? from, String? to, int? limit, String? filter}) =>
      Future.error(StateError('offline'));
}

class _Database extends Fake implements DatabaseApi {
  @override
  int get maxFileSize => 0;
  final events = <String, List<Event>>{};
  @override
  Future<List<Event>> getEventList(Room room, {int start = 0, bool onlySending = false, int? limit}) async =>
      (events[room.id] ?? const []).skip(start).take(limit ?? 30).toList();
  @override
  Future<List<EventId>> getEventIdList(Room room, {int start = 0, bool includeSending = false, int? limit}) async =>
      [for (final e in events[room.id] ?? const <Event>[]) EventId('${e.eventId}')];
  @override
  Future<void> transaction(Future<void> Function() action) => action();
  @override
  Future<User?> getUser(UserId userId, Room room) async => null;
  @override
  Future<List<User>> getUsers(Room room) async => [];
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(List<String> events, Room room) async => [];
}
