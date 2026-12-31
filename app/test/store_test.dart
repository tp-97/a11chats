import 'dart:convert';

import 'package:a11chats/core/store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: implementation_imports
import 'package:vodozemac/src/generated/frb_generated.dart' show RustLib, RustLibApi;

const _text = 'Schöne Grüße aus Köln, heißt „übermorgen“ für 5 € 👋';

/// Was frühere Versionen nach [times] Speichervorgängen hinterlassen haben.
String _broken(String s, int times) {
  for (var i = 0; i < times; i++) {
    s = latin1.decode(utf8.encode(s));
  }
  return s;
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Crypto()));

  late Map<String, String> server;
  late Client client;
  late Room room;
  late Store store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = {};
    client = Client('test',
        database: _Database(),
        httpClient: MockClient((r) async {
          if (r.method == 'PUT') server[r.url.path.split('/').last] = r.body;
          final body = r.method == 'PUT' ? '{}' : server[r.url.path.split('/').last] ?? '{}';
          return http.Response(body, 200, headers: {'content-type': 'application/json'});
        }),
        nativeImplementations: NativeImplementationsIsolate(compute))
      ..userID = UserId('@me:example.org')
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    room = Room(id: RoomId('!r:example.org'), client: client, membership: Membership.join);
    store = Store(client, await SharedPreferences.getInstance());
    await store.setKey(Uint8List(32));
  });
  tearDown(() => store.dispose());

  /// Speichert und tut dann so, als käme der Eintrag vom Server zurück.
  Future<void> save(String event, String text, [String? short]) async {
    await store.saveTranscript(room, event, (text: text, short: short));
    const type = Store.transcriptType;
    room.roomAccountData[type] = BasicEvent(type: type, content: jsonDecode(server[type]!) as Map<String, dynamic>);
  }

  test('Umlaute in umgewandelten Sprachnachrichten bleiben erhalten, auch wenn weitere dazukommen', () async {
    await save(r'$a', _text);
    expect(await store.transcripts(room), {r'$a': (text: _text, short: null)});
    await save(r'$b', 'Tschüss');
    await save(r'$c', 'Hallo');
    expect(await store.transcripts(room), {
      r'$a': (text: _text, short: null),
      r'$b': (text: 'Tschüss', short: null),
      r'$c': (text: 'Hallo', short: null),
    });
  });

  test('Das Hauptnetzwerk steht für zusammengefasste Chats, je Person gibt es nur eines', () async {
    final [a, b, d] = [
      for (final id in ['a', 'b', 'd']) Room(id: RoomId('!$id:example.org'), client: client, membership: Membership.join),
    ];
    client.rooms.addAll([a, b, d]);
    await store.mergePeople([a.id, b.id]);
    expect(store.mainOf(a), a, reason: 'ohne Wahl steht jeder für sich');
    expect(store.mainFirst([a, b]), [a, b]);

    await store.setMain(b.id);
    expect((store.mainOf(a), store.mainOf(b), store.mainOf(d)), (b, b, d));
    expect(store.mainFirst([a, b]), [b, a]);
    await store.setMain(a.id);
    expect(store.main, {a.id});
    expect(store.mainOf(b), a);

    // Wer dazukommt, übernimmt es. Getrennt steht wieder jeder für sich.
    await store.mergePeople([d.id, b.id]);
    expect(store.mainOf(d), a);
    // ignore: invalid_use_of_internal_member
    a.membership = Membership.leave;
    expect(store.mainOf(d), d, reason: 'einen verlassenen Chat gibt es nicht mehr');
    // ignore: invalid_use_of_internal_member
    a.membership = Membership.join;
    await store.splitPerson(b.id);
    expect(store.mainOf(b), b);

    await store.mergePeople([a.id, b.id]);
    await store.setMain(b.id, on: false);
    expect(store.main, isEmpty);
    expect(store.mainOf(b), b);
  });

  test('Schon beschädigt gespeicherte Texte werden wieder lesbar', () async {
    await save(r'$a', _broken(_text, 1));
    await save(r'$b', _broken(_text, 3));
    expect(await store.transcripts(room), {r'$a': (text: _text, short: null), r'$b': (text: _text, short: null)});
  });

  test('Die Kurzfassung steht neben dem Wortlaut, auch nachträglich', () async {
    await save(r'$a', 'Ähm, also, ich komme um acht', 'Ich komme um acht');
    await save(r'$b', 'Ja, äh, bis dann');
    await save(r'$b', 'Ja, äh, bis dann', 'Ja, bis dann');
    expect(await store.transcripts(room), {
      r'$a': (text: 'Ähm, also, ich komme um acht', short: 'Ich komme um acht'),
      r'$b': (text: 'Ja, äh, bis dann', short: 'Ja, bis dann'),
    });
  });

  test('Wird es zu viel, fällt der älteste Text samt Kurzfassung heraus', () async {
    await save(r'$a', 'a' * 15000, 'a' * 5000);
    await save(r'$b', 'b' * 15000, 'b' * 4000);
    await save(r'$c', 'c' * 5000);
    expect((await store.transcripts(room)).keys, [r'$b', r'$c']);
    expect((await store.transcripts(room))[r'$b']!.short, hasLength(4000));
  });

  test('Textbausteine behalten Umlaute über mehrere Änderungen', () async {
    await store.setSnippet(null, _text);
    await store.setSnippet(null, 'Bis später');
    await store.setSnippet(null, 'ok');
    expect(store.snippets, ['ok', 'Bis später', _text]);
  });

  test('Richtiger Text bleibt unverändert', () {
    for (final s in ['', 'Hallo', 'ü', 'Käse', 'Ä Ö Ü ß', 'déjà vu', _text, 'Привет', '👋']) {
      expect(readable(s), s);
    }
  });
}

/// Die echte Verschlüsselung ist für Android gebaut und läuft hier nicht. Für den Ablauf genügt eine umkehrbare.
class _Crypto extends Fake implements RustLibApi {
  @override
  Uint8List crateBindingsAesCtr({required List<int> input, required List<int> key, required List<int> iv}) =>
      Uint8List.fromList([for (final x in input) x ^ 0x5a]);
  @override
  Uint8List crateBindingsSha256({required List<int> input}) => Uint8List(32);
  @override
  Uint8List crateBindingsHmac({required List<int> key, required List<int> input}) => Uint8List(32);
}

class _Database extends Fake implements DatabaseApi {
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}
