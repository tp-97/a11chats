import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:a11chats/core/account.dart';
import 'package:a11chats/core/background.dart';
import 'package:a11chats/core/sender.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/matrix_api_lite/generated/fixed_model.dart' show FileResponse;
import 'package:shared_preferences/shared_preferences.dart';

const lid = '@whatsapp_lid-1234567890:example.org', signal = '@signal_1:example.org', insta = '@instagram_987:example.org';

/// Wer in einer Benachrichtigung steht, mit Name und Bild.
void main() {
  late _Client c;
  final minute = DateTime.now();

  Room room(String id, {String? partner, String name = '', int unread = 0}) {
    final r = Room(
        id: RoomId('!$id:example.org'),
        client: c,
        notificationCount: unread,
        summary: RoomSummary.fromJson({
          'm.joined_member_count': partner == null ? 5 : 2,
          if (partner != null) 'm.heroes': [partner],
        }));
    if (name.isNotEmpty) {
      // ignore: invalid_use_of_internal_member
      r.setState(StrippedStateEvent(type: 'm.room.name', content: {'name': name}, senderId: UserId(c.userID!), stateKey: ''));
    }
    c.rooms.add(r);
    if (partner != null) {
      c.accountData['m.direct'] = BasicEvent(type: 'm.direct', content: {
        ...?c.accountData['m.direct']?.content,
        partner: [r.id.toString()],
      });
    }
    return r;
  }

  void member(Room r, String id, String? name, [String? picture]) => c.db.users['${r.id} $id'] = User(UserId(id),
      room: r, membership: 'join', displayName: name, avatarUrl: picture == null ? null : 'mxc://example.org/$picture');

  Event text(Room r, String from, String body) => Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: EventTypes.Message,
      eventId: EventId('\$$body'),
      senderId: UserId(from),
      status: EventStatus.synced,
      originServerTs: minute,
      room: r);

  List<String> alone(String id) => [id];

  setUp(() => c = _Client()
    ..userID = UserId('@me:example.org')
    ..homeserver = Uri.parse('https://example.org')
    ..accessToken = 'token');

  test('Ein noch nicht geladener Absender wird geholt', () async {
    final r = room('a', partner: lid);
    member(r, lid, 'Anna', 'anna');
    final e = text(r, lid, 'Hallo');
    expect(e.senderFromMemoryOrFallback.calcDisplayname(), 'Whatsapp Lid-1234567890', reason: 'so nennt ihn das SDK');
    final s = await senderOf(e, alone);
    expect((s.name, '${s.avatar}'), ('Anna', 'mxc://example.org/anna'));
  });

  test('In der Gruppe zählt die Person, nicht der Chat', () async {
    final r = room('g', name: 'Familie');
    member(r, lid, 'Ben', 'ben');
    final s = await senderOf(text(r, lid, 'Hallo'), alone);
    expect((s.name, '${s.avatar}'), ('Ben', 'mxc://example.org/ben'));
  });

  test('Zusammengefasste Chats helfen mit Name und Bild aus', () async {
    final a = room('a', partner: lid), b = room('b', partner: signal);
    member(b, signal, 'Anna', 'anna');
    List<String> both(String _) => [a.id, b.id];
    for (final own in [null, '+49 151 23456789', 'Unbekannt']) {
      member(a, lid, own);
      final s = await senderOf(text(a, lid, 'Hallo'), both);
      expect((s.name, '${s.avatar}'), ('Anna', 'mxc://example.org/anna'), reason: '$own');
    }
    member(a, lid, 'Anna W', 'whatsapp');
    final s = await senderOf(text(a, lid, 'Hallo'), both);
    expect((s.name, '${s.avatar}'), ('Anna W', 'mxc://example.org/whatsapp'), reason: 'eigene Angaben gehen vor');
  });

  test('Mit Hauptnetzwerk heißt die Person überall wie dort', () async {
    final a = room('a', partner: lid), b = room('b', partner: signal);
    List<String> both(String _) => [a.id, b.id];
    member(a, lid, 'Anna W', 'whatsapp');
    member(b, signal, 'Anna', 'signal');
    final s = await senderOf(text(a, lid, 'Hallo'), both, (_) => b);
    expect((s.name, '${s.avatar}'), ('Anna', 'mxc://example.org/signal'));
    // Fehlt dort etwas, gilt weiter, was der Chat selbst weiß.
    member(b, signal, '+49 151 23456789');
    final t = await senderOf(text(a, lid, 'Hallo'), both, (_) => b);
    expect((t.name, '${t.avatar}'), ('Anna W', 'mxc://example.org/whatsapp'));
  });

  test('Eine interne Kennung ist nie ein Name', () async {
    expect((await senderOf(text(room('a', partner: lid), lid, 'x'), alone)).name, 'Unknown contact');
    expect((await senderOf(text(room('b', partner: insta), insta, 'x'), alone)).name, 'Unknown contact');
    expect((await senderOf(text(room('g'), insta, 'x'), alone)).name, 'Unknown contact');
    const phone = '@whatsapp_4915123456789:example.org';
    expect((await senderOf(text(room('c', partner: phone), phone, 'x'), alone)).name, '+4915123456789');
    expect((await senderOf(text(room('d', partner: lid, name: 'Anna'), lid, 'x'), alone)).name, 'Anna');
  });

  group('Meldung', () {
    const channel = MethodChannel('a11chats/device');
    late AccountService account;
    late SharedPreferences prefs;
    late List<Map<Object?, Object?>> told;
    late List<(String, Map<Object?, Object?>)> calls;

    Future<Background> start(WidgetTester t) async {
      SharedPreferences.setMockInitialValues({'dataKey': base64Encode(List.filled(32, 5))});
      prefs = await SharedPreferences.getInstance();
      account = AccountService(c, prefs);
      told = [];
      calls = [];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'notify') told.add(call.arguments as Map);
        if (call.method.endsWith('Call')) calls.add((call.method, call.arguments as Map));
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      return Background(account, prefs);
    }

    Future<void> stop(WidgetTester t, Background b) async {
      b.dispose();
      account.imports.dispose();
      await t.pump(const Duration(minutes: 1));
    }

    testWidgets('Das Bild kommt mit, und ein langsames hält weder Meldung noch Reihenfolge auf', (t) async {
      final b = await start(t);
      final r = room('g', name: 'Familie');
      member(r, lid, 'Anna', 'langsam');
      member(r, signal, 'Ben', 'ben-meldung');
      c.pictures['ben-meldung'] = Future.value(Uint8List.fromList([1, 2]));
      c.pictures['langsam'] = Completer<Uint8List>().future;
      c.onNotification
        ..add(text(r, lid, 'eins'))
        ..add(text(r, signal, 'zwei'));
      await t.pump(const Duration(seconds: 1));
      expect(told, isEmpty);
      await t.pump(const Duration(milliseconds: 1500));
      await t.pump();
      expect([for (final n in told) (n['title'], n['sender'], n['text'], (n['picture'] as List?)?.join(' '))], [
        ('Familie', 'Anna', 'eins', null),
        ('Familie', 'Ben', 'zwei', '1 2'),
      ]);
      await stop(t, b);
    });

    testWidgets('Anrufe melden sich getrennt von Nachrichten, bis jemand abnimmt', (t) async {
      final b = await start(t);
      final r = room('a', partner: signal);
      member(r, signal, 'Anna');
      Event call(String type, String body, {bool marked = false}) => Event(
          content: {
            'msgtype': type,
            'body': body,
            if (marked) 'com.beeper.action_message': {'type': 'call'},
          },
          type: EventTypes.Message,
          eventId: EventId('\$$body'),
          senderId: UserId(signal),
          status: EventStatus.synced,
          originServerTs: minute,
          room: r);
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(seconds: 1));
        }
      }

      c.onNotification.add(call('m.text', 'Incoming call', marked: true));
      await settle();
      expect(told, isEmpty);
      expect([for (final (m, a) in calls) (m, a['title'], a['text'], a['network'], a['open'])],
          [('notifyCall', 'Anna', 'Incoming call', 'signal', 'Open Signal')]);
      calls.clear();
      // Hinweise meldet das SDK nicht, sie kommen nur im Verlauf an.
      for (final body in ['Call ended', 'Call missed', 'Call ended (5 seconds)']) {
        c.onTimelineEvent.add(call('m.notice', body));
      }
      await settle();
      expect([for (final (m, a) in calls) (m, a['text'])],
          [('notifyCall', 'Missed call'), ('cancelCall', null)]);
      await stop(t, b);
    });

    testWidgets('Was beim Laden schon gelesen wurde, wird nicht mehr gemeldet', (t) async {
      final b = await start(t);
      final r = room('g', name: 'Familie', unread: 1);
      member(r, lid, 'Anna', 'haengt');
      c.pictures['haengt'] = Completer<Uint8List>().future;
      c.onNotification.add(text(r, lid, 'eins'));
      await t.pump(const Duration(seconds: 1));
      // ignore: invalid_use_of_internal_member
      r.notificationCount = 0;
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(told, isEmpty);
      await stop(t, b);
    });
  });
}

class _Client extends Client {
  _Client._(this.db)
      : super('test', database: db, httpClient: MockClient((_) async => http.Response('{"errcode":"M_NOT_FOUND","error":""}', 404)));
  factory _Client() => _Client._(_Database());
  final _Database db;
  final pictures = <String, Future<Uint8List>>{};
  @override
  Future<FileResponse> getContentThumbnail(String serverName, String mediaId, int width, int height,
          {Method? method, bool? allowRemote, int? timeoutMs, bool? allowRedirect, bool? animated}) async =>
      FileResponse(contentType: 'image/png', data: await pictures[mediaId]!);
}

class _Database extends Fake implements DatabaseApi {
  final users = <String, User>{};
  @override
  Future<User?> getUser(UserId userId, Room room) async => users['${room.id} $userId'];
  @override
  Future<List<Event>> getEventList(Room room, {int start = 0, bool onlySending = false, int? limit}) async => [];
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(List<String> events, Room room) async => [];
}
