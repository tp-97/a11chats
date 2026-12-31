import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:a11chats/api.dart';
import 'package:a11chats/chats/avatar.dart';
import 'package:a11chats/chats/avatar_preview.dart';
import 'package:a11chats/chats/bookmarks_page.dart';
import 'package:a11chats/chats/bubble.dart';
import 'package:a11chats/chats/chat_page.dart';
import 'package:a11chats/chats/chats_page.dart';
import 'package:a11chats/chats/composer.dart';
import 'package:a11chats/chats/reply_chain.dart';
import 'package:a11chats/chats/stickers.dart';
import 'package:a11chats/chats/forward_page.dart';
import 'package:a11chats/chats/info_page.dart';
import 'package:a11chats/core/account.dart';
import 'package:a11chats/core/background.dart';
import 'package:a11chats/core/device.dart';
import 'package:a11chats/core/networks.dart';
import 'package:a11chats/core/saved_files.dart';
import 'package:a11chats/core/schedule.dart';
import 'package:a11chats/core/store.dart';
import 'package:a11chats/merge_page.dart';
import 'package:a11chats/planned_page.dart';
import 'package:a11chats/sheet.dart';
import 'package:a11chats/theme.dart';
// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart' show CameraPlatform;
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Device, Visibility;
// ignore: depend_on_referenced_packages
import 'package:record_platform_interface/record_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: implementation_imports
import 'package:vodozemac/src/generated/frb_generated.dart' show RustLib, RustLibApi;

import 'fake_camera.dart';

const anna = '@whatsapp_1:example.org', me = '@me:example.org';

/// Entwürfe, Erwähnungen, Auswahl, Tastenkürzel und Geplantes, wie man sie bedient.
void main() {
  late SharedPreferences prefs;
  late _Client c;
  late AccountService account;
  late List<_Room> rooms;
  setUpAll(() async {
    await initializeDateFormatting();
    RustLib.initMock(api: _Crypto());
  });

  Event text(Room r, String id, String body, int minute, {bool own = false}) => Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: EventTypes.Message,
      eventId: EventId(id),
      senderId: UserId(own ? me : anna),
      status: EventStatus.synced,
      originServerTs: DateTime(2026, 12, 20, 12, minute),
      room: r);

  setUp(() async {
    SharedPreferences.setMockInitialValues({'dataKey': base64Encode(List.filled(32, 5))});
    prefs = await SharedPreferences.getInstance();
    c = _Client()
      ..userID = UserId(me)
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    rooms = [];
    for (final (i, name) in ['Familie', 'Arbeit', 'Verein'].indexed) {
      final r = _Room('!$i:example.org', c);
      void state(String type, String key, Map<String, Object?> content) =>
          // ignore: invalid_use_of_internal_member
          r.setState(StrippedStateEvent(type: type, content: content, senderId: UserId(anna), stateKey: key));
      state('m.room.name', '', {'name': name});
      state('m.room.member', anna, {'membership': 'join', 'displayname': 'Anna Lena'});
      state('m.bridge', 'x', {'bridgebot': '@whatsappbot:example.org'});
      final events = [
        text(r, '\$$i-own', 'Von mir $i', 3, own: true),
        text(r, '\$$i-b', 'Zweite $i', 2),
        text(r, '\$$i-a', 'Erste $i', 1),
      ];
      c.db.events[r.id] = events;
      // ignore: invalid_use_of_internal_member
      r.lastEvent = text(r, '\$$i-own', 'Von mir $i', 30 - i, own: true);
      c.rooms.add(r);
      rooms.add(r);
    }
    account = AccountService(c, prefs);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> chat(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
        key: UniqueKey(), home: ChatPage(rooms: [rooms[0]], account: account, theme: ThemeSettings(prefs))));
    await settle(t);
  }

  Future<void> list(WidgetTester t, {bool wide = false}) async {
    t.view
      ..physicalSize = wide ? const Size(1300, 800) : const Size(420, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatsPage(account: account, theme: ThemeSettings(prefs), onOpenNetworks: () {}))));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    account.imports.dispose();
    account.planned.clear();
    await t.pump(const Duration(minutes: 1));
  }

  final field = find.descendant(of: find.byType(Composer), matching: find.byType(TextField));
  String typed(WidgetTester t) => t.widget<TextField>(field).controller!.text;
  Finder bubble(String id) =>
      find.byWidgetPredicate((w) => w is MessageBubble && w.event.eventId.toString() == id);
  Finder words(String id) => find.descendant(of: bubble(id), matching: find.byType(RichText)).first;
  Future<void> chord(WidgetTester t, List<LogicalKeyboardKey> held, LogicalKeyboardKey key) async {
    for (final k in held) {
      await t.sendKeyDownEvent(k);
    }
    await t.sendKeyEvent(key);
    for (final k in held.reversed) {
      await t.sendKeyUpEvent(k);
    }
    await settle(t);
  }

  testWidgets('Hintergrund und Umwandeln stehen in der Chat-Info, nicht im Menü, und gelten für alle zusammengeführten Chats', (t) async {
    await chat(t);
    await t.tap(find.byTooltip('More'));
    await settle(t);
    expect(find.text('Suggest a reply'), findsOneWidget);
    expect(find.text('Always convert voice messages'), findsNothing);
    expect(find.text('Change background'), findsNothing);

    t.view
      ..physicalSize = const Size(420, 2400)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: InfoPage(
            rooms: rooms.sublist(0, 2), account: account, theme: ThemeSettings(prefs), onCall: ({required video}) {})));
    await settle(t);
    expect(find.text('Chat background'), findsOneWidget);
    final convert = find.widgetWithText(SwitchListTile, 'Always convert voice messages');
    await t.tap(convert);
    await settle(t);
    expect(account.store.autoTranscribe, isEmpty);
    expect(find.text('First add your Groq key in the settings.'), findsOneWidget);

    Future<void> save() async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
      await settle(t);
    }

    await t.runAsync(() => account.store.setGroqKey('key'));
    await t.tap(convert);
    await save();
    expect(account.store.autoTranscribe, {rooms[0].id, rooms[1].id});
    expect(t.widget<SwitchListTile>(convert).value, isTrue);
    await t.tap(convert);
    await save();
    expect(account.store.autoTranscribe, isEmpty);
    await close(t);
  });

  group('Chats zusammenfassen', () {
    late List<_Room> direct;
    late Map<String, int> asked;

    Future<void> save(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
      await settle(t);
    }

    /// Drei Chats mit derselben Nummer, dazu einer ohne. Signal antwortet nicht.
    Future<void> open(WidgetTester t) async {
      asked = {};
      direct = [];
      final partners = <String, List<String>>{};
      for (final (net, id, name) in [
        ('whatsapp', '491700000000', 'Mia Keller'),
        ('signal', 'x', '+49 170 0000000'),
        ('gmessages', 'y', '+491700000000'),
        ('signal', 'z', 'Ben Adler'),
      ]) {
        final r = _Room('!$net$id:example.org', c);
        // ignore: invalid_use_of_internal_member
        r.setState(StrippedStateEvent(type: 'm.room.name', content: {'name': name}, senderId: UserId(me), stateKey: ''));
        partners['@${net}_$id:example.org'] = ['${r.id}'];
        direct.add(r);
      }
      c.rooms.addAll(direct);
      c.accountData['m.direct'] = BasicEvent(type: 'm.direct', content: partners);
      t.view
        ..physicalSize = const Size(420, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await http.runWithClient(() async {
        account = AccountService(c, prefs);
        await t.pumpWidget(MaterialApp(home: MergePage(account: account, theme: ThemeSettings(prefs))));
        await save(t);
      },
          () => MockClient((r) async {
                final net = r.url.pathSegments[2];
                asked[net] = (asked[net] ?? 0) + 1;
                return http.Response('{"errcode": "M_UNKNOWN", "error": "nein"}', 500);
              }));
    }

    testWidgets('Vorschlag auswählen, zusammenfassen, trennen und zurücknehmen', (t) async {
      await open(t);
      // Ohne Zusammengefasstes stehen gleich die Vorschläge da.
      expect(find.text('Merged (0)'), findsOneWidget);
      expect(find.text('Suggestions (1)'), findsOneWidget);
      expect(find.text('Same phone number'), findsOneWidget);
      expect(find.text('Ben Adler'), findsNothing);
      expect(asked['signal'], 1, reason: 'je Konto nur eine Anfrage');

      await t.tap(find.byType(Checkbox).last);
      await t.pump();
      await t.tap(find.text('Merge'));
      await save(t);
      expect(account.store.people.single.toSet(), {direct[0].id, direct[1].id});
      // Der abgewählte Chat bleibt als Vorschlag.
      expect(find.text('Suggestions (1)'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);

      await t.tap(find.text('Merged (1)'));
      await settle(t);
      expect(find.text('WhatsApp, Signal'), findsOneWidget);
      await t.tap(find.byTooltip('Split merged chats'));
      await save(t);
      expect(account.store.people, isEmpty);
      await t.tap(find.text('Undo'));
      await save(t);
      expect(account.store.people.single.toSet(), {direct[0].id, direct[1].id});
      await close(t);
    });

    testWidgets('Das Hauptnetzwerk bestimmt Name und Reihenfolge, aber nicht, wohin geschrieben wird', (t) async {
      await open(t);
      final [whatsapp, signal, ...] = direct;
      await t.runAsync(() => account.store.mergePeople([whatsapp.id, signal.id]));
      t.view.physicalSize = const Size(420, 2400);
      await t.pumpWidget(MaterialApp(
          home: InfoPage(
              rooms: [signal, whatsapp], account: account, theme: ThemeSettings(prefs), onCall: ({required video}) {})));
      await settle(t);
      expect(find.text('+49 170 0000000'), findsOneWidget);
      expect(find.textContaining('Signal, WhatsApp, '), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Automatic'), findsOneWidget);

      Future<void> pick(String name) async {
        await t.tap(find.text('Main network'));
        await settle(t);
        await t.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text(name)));
        await save(t);
      }

      await pick('WhatsApp');
      expect(account.store.main, {whatsapp.id});
      expect(find.text('Mia Keller'), findsOneWidget);
      expect(find.text('+49 170 0000000'), findsNothing);
      expect(find.textContaining('WhatsApp, Signal, '), findsOneWidget);

      await t.pumpWidget(MaterialApp(
          home: ChatPage(rooms: [signal, whatsapp], account: account, theme: ThemeSettings(prefs))));
      await settle(t);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('Mia Keller')), findsOneWidget);
      expect(find.text('WhatsApp, Signal'), findsOneWidget);
      expect(t.widget<Composer>(find.byType(Composer)).room, signal);

      await t.pumpWidget(MaterialApp(
          home: InfoPage(
              rooms: [signal, whatsapp], account: account, theme: ThemeSettings(prefs), onCall: ({required video}) {})));
      await settle(t);
      await pick('Automatic');
      expect(account.store.main, isEmpty);
      expect(find.text('+49 170 0000000'), findsOneWidget);
      await close(t);
    });

    testWidgets('Ein abgelehnter Vorschlag bleibt weg, auch das lässt sich zurücknehmen', (t) async {
      await open(t);
      await t.tap(find.text('Not the same person'));
      await save(t);
      expect(find.text('Suggestions (0)'), findsOneWidget);
      expect(account.store.people, isEmpty);
      await t.tap(find.text('Undo'));
      await save(t);
      expect(find.text('Suggestions (1)'), findsOneWidget);
      await close(t);
    });
  });

  testWidgets('Kamera: nur unter Anhängen, der Text geht als Beschriftung mit', (t) async {
    final folder = Directory.systemTemp.createTempSync('a11-camera');
    addTearDown(() => folder.deleteSync(recursive: true));
    CameraPlatform.instance = FakeCamera(folder, Uint8List.fromList(img.encodeJpg(img.Image(width: 30, height: 40))));
    Future<void> real() async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await chat(t);
    expect(find.byTooltip('Camera'), findsNothing);
    await t.enterText(field, 'Schau mal');
    await settle(t);
    await t.tap(find.byTooltip('Attach a file'));
    await settle(t);
    await t.tap(find.text('Camera'));
    await real();
    await t.tap(find.bySemanticsLabel('Take a photo'));
    await real();
    expect(find.text('Schau mal'), findsOneWidget);
    await t.tap(find.byTooltip('Send').last);
    await real();
    await real();
    expect(find.byType(ChatPage), findsOneWidget);
    expect(typed(t), isEmpty);
    final (file, reply, extra) = rooms[0].files.single;
    expect((file.mimeType, reply), ('image/jpeg', null));
    expect(extra, {'body': 'Schau mal'});
    await close(t);
  });

  for (final (platform, side) in [(TargetPlatform.android, 52.0), (TargetPlatform.linux, 44.0)]) {
    testWidgets('Längerer Text bekommt die ganze Breite des Feldes, die Büroklammer bleibt stehen (${platform.name})', (t) async {
      t.view
        ..physicalSize = const Size(400, 800)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await chat(t);
      final attach = find.byTooltip('Attach a file'), sticker = find.byTooltip('Stickers and GIFs');
      final editable = find.descendant(of: field, matching: find.byType(EditableText));
      expect(sticker, findsOneWidget);
      expect(t.getRect(editable).left, t.getRect(field).left + 16);
      expect(t.getRect(field).right - t.getRect(editable).right, side * 2 + 8);
      expect(t.getRect(sticker).right, lessThanOrEqualTo(t.getRect(attach).left), reason: 'neben der Büroklammer');
      await t.enterText(field, 'Kurz');
      await settle(t);
      final state = t.state(editable);
      expect(sticker, findsNothing);
      final place = t.getRect(attach);
      final narrow = t.getRect(editable);
      expect(narrow.left, t.getRect(field).left + 16);
      expect(t.getRect(field).right - narrow.right, side + 8);

      // Wächst Zeichen für Zeichen. Die Büroklammer steht neben der letzten Zeile, nie auf dem Text.
      double height() => t.getSize(field).height;
      final line = t.getSize(editable).height, edge = side == 52 ? 14.0 : 10.0;
      expect(line, 22);
      expect(height(), side == 52 ? 52 : 48, reason: 'eine Zeile bleibt so hoch wie bisher');
      var text = '', last = height(), full = 0, free = 0;
      for (var i = 0; i < 500; i++) {
        text += 'Wir treffen uns am Samstag um acht am See, bring bitte warme Sachen mit. '[i % 73];
        await t.enterText(field, text);
        await settle(t);
        final r = t.getRect(editable), lines = (r.height / line).round();
        expect(t.getRect(attach), place);
        expect(height(), greaterThanOrEqualTo(last), reason: 'springt nicht zurück: $text');
        last = height();
        if (lines == 10) break;
        if (lines > 1) expect(r.top - t.getRect(field).top, 8);
        if (r.width == narrow.width) continue;
        full++;
        expect(r.width, narrow.width + side - 8);
        final render = t.state<EditableTextState>(editable).renderEditable;
        final end = render.localToGlobal(render.getLocalRectForCaret(TextPosition(offset: text.length)).topRight);
        final gap = t.getRect(field).bottom - r.bottom;
        if (gap > edge + 0.5) {
          free++;
          expect(gap, edge + line);
        } else {
          expect(end.dx, lessThanOrEqualTo(place.left), reason: text);
        }
      }
      expect((t.getSize(editable).height / line).round(), 10);
      expect(full, greaterThan(20));
      expect(free, lessThan(full / 2), reason: 'meist bleibt keine Zeile frei');
      expect(t.state(editable), same(state), reason: 'sonst geht die Tastatur zu');
      expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);

      await t.enterText(field, 'Wort ' * 100);
      await settle(t);
      expect(t.getRect(editable).width, narrow.width, reason: 'gescrollt stünde die Büroklammer im Text');
      expect(t.getSize(editable).height, 10 * line);
      expect(t.getRect(editable).top - t.getRect(field).top, 8);
      expect(t.getRect(field).bottom - t.getRect(editable).bottom, 8);
      expect(t.getRect(attach), place);

      // Mit Tastatur auf einem kleinen Handy und im Querformat bleibt vom Chat etwas zu sehen.
      for (final (size, keyboard, most) in [(const Size(400, 640), 280.0, 6), (const Size(590, 360), 200.0, 2)]) {
        await t.enterText(field, '');
        await settle(t);
        t.view
          ..physicalSize = size
          ..viewInsets = FakeViewPadding(bottom: keyboard);
        await settle(t);
        await t.enterText(field, 'Wort ' * 100);
        await settle(t);
        expect(t.getSize(editable).height, most * line, reason: '$size');
        expect(t.takeException(), isNull);
      }
      t.view
        ..physicalSize = const Size(400, 800)
        ..viewInsets = FakeViewPadding.zero;
      await settle(t);
      expect(t.getSize(editable).height, 10 * line);

      await t.enterText(field, 'Eins\nZwei\nDrei');
      await settle(t);
      expect(t.getRect(editable).width, narrow.width, reason: 'kurze Zeilen brauchen den Platz nicht');

      t.view.physicalSize = const Size(740, 800);
      await t.enterText(field, 'Wort ' * 60);
      await settle(t);
      expect(t.getRect(field).right - t.getRect(editable).right, side + 8, reason: 'in breiten Fenstern daneben');

      await t.tap(attach);
      await settle(t);
      await t.tap(find.text('Sticker'));
      await settle(t);
      expect(find.byType(StickerSheet), findsOneWidget, reason: 'mit Text über Anhängen');
      await t.tapAt(const Offset(10, 10));
      await settle(t);
      await t.enterText(field, '');
      await settle(t);
      expect(sticker, findsOneWidget);
      await close(t);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('Ein Entwurf bleibt beim Verlassen, steht in der Liste und geht mit dem Senden', (t) async {
    await chat(t);
    await t.enterText(field, 'Halb fertig');
    await t.pumpWidget(const SizedBox());
    await t.pump();
    await list(t);
    expect(find.text('Draft: Halb fertig'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await chat(t);
    expect(typed(t), 'Halb fertig');
    await t.tap(find.byIcon(Icons.send_rounded));
    await settle(t);
    expect(rooms[0].sent.single['body'], 'Halb fertig');
    expect(account.drafts.of([rooms[0]]), isNull);
    await close(t);
  });

  testWidgets('Beim Bearbeiten kommt der Entwurf danach zurück', (t) async {
    await chat(t);
    await t.enterText(field, 'Mein Entwurf');
    await t.longPress(words(r'$0-own'));
    await settle(t);
    await t.tap(find.text('Edit'));
    await settle(t);
    expect(typed(t), 'Von mir 0');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(typed(t), 'Mein Entwurf');
    expect(account.drafts.of([rooms[0]])?.text, 'Mein Entwurf');
    await close(t);
  });

  testWidgets('@ schlägt Mitglieder vor, Enter wählt und erst das nächste sendet', (t) async {
    await chat(t);
    await t.enterText(field, 'Hallo @lena');
    await settle(t);
    final row = find.descendant(of: find.byType(Composer), matching: find.text('Anna Lena'));
    expect(row, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(typed(t), 'Hallo @Anna Lena ');
    expect(row, findsNothing);
    expect(rooms[0].sent, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(rooms[0].sent.single['m.mentions'], {'user_ids': [anna]});
    // Mit Escape geschlossen, bleibt das Getippte stehen.
    await t.enterText(field, '@an');
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect((row.evaluate().length, typed(t)), (0, '@an'));
    await close(t);
  });

  testWidgets('Eine Liste geht im Feld weiter, der leere letzte Punkt wird nicht gesendet', (t) async {
    await chat(t);
    await t.enterText(field, '1. Milch');
    await t.enterText(field, '1. Milch\n');
    expect(typed(t), '1. Milch\n2. ');
    await t.enterText(field, '1. Milch\n2. Brot');
    await t.enterText(field, '1. Milch\n2. Brot\n');
    expect(typed(t), '1. Milch\n2. Brot\n3. ');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(rooms[0].sent.single['body'], '1. Milch\n2. Brot');
    expect(typed(t), '');
    await close(t);
  });

  testWidgets('/ am Anfang fügt einen Textbaustein ein', (t) async {
    await t.runAsync(() async {
      await account.store.setSnippet(null, 'Melde mich später');
      await account.store.setSnippet(null, 'Bin');
      await account.store.setSnippet('Bin', 'Bin unterwegs');
    });
    expect(account.store.snippets, ['Bin unterwegs', 'Melde mich später']);
    await chat(t);
    await t.enterText(field, '/spät');
    await settle(t);
    await t.tap(find.descendant(of: find.byType(Composer), matching: find.text('Melde mich später')));
    await settle(t);
    expect(typed(t), 'Melde mich später');
    await t.enterText(field, 'und/oder');
    await settle(t);
    expect(find.text('Bin unterwegs'), findsNothing);
    await close(t);
  });

  testWidgets('Mehrere Nachrichten: auswählen, löschen, weiterleiten', (t) async {
    await chat(t);
    await t.longPress(words(r'$0-a'));
    await settle(t);
    await t.tap(find.text('Select several'));
    await settle(t);
    expect(find.text('1 selected'), findsOneWidget);
    await t.tap(bubble(r'$0-own'), warnIfMissed: false);
    await settle(t);
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNothing, reason: 'eine ist nicht von mir');
    await t.tap(find.byIcon(Icons.forward));
    await settle(t);
    expect(find.byType(ForwardPage), findsOneWidget);
    await t.tap(find.text('Arbeit'));
    await settle(t);
    await t.tap(find.text('Send to 1'));
    await settle(t);
    expect([for (final m in rooms[1].sent) m['body']], ['Erste 0', 'Von mir 0'], reason: 'älteste zuerst');
    expect(find.text('2 selected'), findsNothing);

    // Zurück beendet zuerst die Auswahl.
    await t.longPress(words(r'$0-own'));
    await settle(t);
    await t.tap(find.text('Select several'));
    await settle(t);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('1 selected'), findsNothing);
    expect(find.byType(ChatPage), findsOneWidget);
    await close(t);
  });

  for (final wide in [false, true]) {
    testWidgets('Weiterleiten an einen Chat öffnet ihn, ${wide ? 'breit' : 'schmal'}', (t) async {
      await list(t, wide: wide);
      await t.tap(find.text('Familie'));
      await settle(t);
      await t.longPress(words(r'$0-a'));
      await settle(t);
      await t.tap(find.text('Forward'));
      await settle(t);
      await t.tap(find.descendant(of: find.byType(ForwardPage), matching: find.text('Arbeit')));
      await settle(t);
      await t.tap(find.text('Send to 1'));
      await settle(t);
      await settle(t);
      expect([for (final m in rooms[1].sent) m['body']], ['Erste 0']);
      expect(t.widget<ChatPage>(find.byType(ChatPage)).rooms.single.id, rooms[1].id);
      if (!wide) {
        await t.binding.handlePopRoute();
        await settle(t);
        expect(find.byType(ChatPage), findsNothing, reason: 'zurück geht es zur Liste, nicht in den alten Chat');
      }
      await close(t);
    });
  }

  testWidgets('Weiterleiten an mehrere führt zur Chatliste', (t) async {
    final opened = <String>[];
    var lists = 0;
    final subs = [Device.instance.opened.listen(opened.add), Device.instance.chats.listen((_) => lists++)];
    await chat(t);
    await t.longPress(words(r'$0-a'));
    await settle(t);
    await t.tap(find.text('Forward'));
    await settle(t);
    await t.tap(find.text('Arbeit'));
    await t.tap(find.text('Verein'));
    await settle(t);
    await t.tap(find.text('Send to 2'));
    await settle(t);
    expect([for (final r in rooms.skip(1)) r.sent.single['body']], ['Erste 0', 'Erste 0']);
    expect((opened.length, lists), (0, 1));
    expect(find.text('Forwarded.'), findsOneWidget);
    for (final s in subs) {
      s.cancel().ignore();
    }
    await close(t);
  });

  testWidgets('Mehrere Chats: auswählen und archivieren', (t) async {
    await list(t);
    await t.longPress(find.text('Familie'));
    await settle(t);
    await t.dragUntilVisible(find.text('Select several'), find.byType(SingleChildScrollView).last, const Offset(0, -60));
    await t.tap(find.text('Select several'));
    await settle(t);
    await t.tap(find.text('Verein'));
    await settle(t);
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byType(ChatPage), findsNothing);
    await t.tap(find.byTooltip('Archive'));
    await settle(t);
    expect([for (final r in rooms) r.calls], [['archive true'], <String>[], ['archive true']]);
    expect(find.text('2 selected'), findsNothing);
    await close(t);
  });

  testWidgets('Ein Rechtsklick öffnet dasselbe wie langes Drücken', (t) async {
    await list(t);
    await t.tap(find.text('Familie'), buttons: kSecondaryButton);
    await settle(t);
    await t.dragUntilVisible(find.text('Select several'), find.byType(SingleChildScrollView).last, const Offset(0, -60));
    await t.tap(find.text('Select several'));
    await settle(t);
    await t.tap(find.text('Verein'), buttons: kSecondaryButton);
    await settle(t);
    expect(find.text('2 selected'), findsOneWidget, reason: 'während einer Auswahl zählt er dazu');
    await t.pumpWidget(const SizedBox());

    await chat(t);
    await t.tap(words(r'$0-a'), buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Select several'));
    await settle(t);
    await t.tap(bubble(r'$0-own'), buttons: kSecondaryButton, warnIfMissed: false);
    await settle(t);
    expect(find.text('2 selected'), findsOneWidget);
    await t.tap(find.byTooltip('End selection'));
    await settle(t);

    await t.enterText(field, 'Für später');
    await settle(t);
    await t.tap(find.byIcon(Icons.send_rounded), buttons: kSecondaryButton);
    await settle(t);
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(rooms[0].sent, isEmpty);
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(typed(t), 'Für später');
    await close(t);
  });

  testWidgets('Tastenkürzel: Chat wechseln, archivieren, suchen, Übersicht', (t) async {
    await list(t, wide: true);
    const alt = LogicalKeyboardKey.altLeft, shift = LogicalKeyboardKey.shiftLeft, ctrl = LogicalKeyboardKey.controlLeft;
    String? shown() => t.widgetList<ChatPage>(find.byType(ChatPage)).firstOrNull?.rooms.first.title;
    await chord(t, [alt], LogicalKeyboardKey.arrowDown);
    expect(shown(), 'Familie');
    expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue, reason: 'gleich weiterschreiben');
    await chord(t, [alt], LogicalKeyboardKey.arrowDown);
    expect(shown(), 'Arbeit');
    await chord(t, [alt], LogicalKeyboardKey.arrowUp);
    expect(shown(), 'Familie');
    await chord(t, [alt, shift], LogicalKeyboardKey.keyA);
    expect(rooms[0].calls, ['archive true']);
    await chord(t, [ctrl], LogicalKeyboardKey.keyK);
    expect(t.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    expect(t.widgetList<TextField>(find.byType(TextField)).first.focusNode!.hasFocus, isTrue);
    await chord(t, [alt, shift], LogicalKeyboardKey.keyH);
    expect(find.text('Keyboard shortcuts'), findsOneWidget);
    // Unter einem Dialog gelten sie nicht.
    await chord(t, [alt], LogicalKeyboardKey.arrowDown);
    expect(shown(), 'Familie');
    await close(t);
  });

  group('Suche in der Chatliste', () {
    final search = find.byType(TextField);
    bool focused(WidgetTester t) => t.widget<TextField>(search).focusNode!.hasFocus;

    Future<int Function()> open(WidgetTester t) async {
      var left = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.pop') left++;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await list(t);
      return () => left;
    }

    testWidgets('Zurück beendet erst die Suche und verlässt dann die App', (t) async {
      final left = await open(t);
      await t.tap(search);
      await settle(t);
      expect(focused(t), isTrue);
      await t.enterText(search, 'Arbeit');
      await settle(t);
      expect(find.text('Familie'), findsNothing);
      await t.binding.handlePopRoute();
      await settle(t);
      expect((focused(t), left()), (false, 0));
      expect(find.text('Familie'), findsOneWidget);
      await t.binding.handlePopRoute();
      expect(left(), 1);
      await close(t);
      // So lange hält die Suche den Verlauf noch bereit.
      await t.pump(const Duration(minutes: 3));
    });

    testWidgets('Ein geöffneter Chat führt nicht in das Suchfeld zurück', (t) async {
      await open(t);
      await t.showKeyboard(search);
      await settle(t);
      // Ohne Tipp daneben, so wie beim Öffnen über eine Benachrichtigung.
      Device.instance.openChat(rooms[0].id);
      await settle(t);
      expect(find.byType(ChatPage), findsOneWidget);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.byType(ChatPage), findsNothing);
      expect(focused(t), isFalse);
      await close(t);
    });

    testWidgets('Tippen in die Liste und das Schließen der Tastatur nehmen den Cursor heraus', (t) async {
      await open(t);
      await t.tap(search);
      await settle(t);
      await t.drag(find.text('Familie'), const Offset(0, -20));
      await settle(t);
      expect(focused(t), isFalse);

      await t.tap(search);
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settle(t);
      expect(focused(t), isTrue);
      t.view.viewInsets = FakeViewPadding.zero;
      await settle(t);
      expect(focused(t), isFalse);
      await close(t);
    });
  });

  testWidgets('Die Chatliste zeigt die neueste Reaktion auf die letzte Nachricht', (t) async {
    Event reaction(Room r, String id, String emoji, String on, String from) => Event(
        content: {'m.relates_to': {'rel_type': 'm.annotation', 'event_id': on, 'key': emoji}},
        type: EventTypes.Reaction,
        eventId: EventId(id),
        senderId: UserId(from),
        status: EventStatus.synced,
        originServerTs: DateTime(2026, 12, 20, 13),
        room: r);
    void arrives(Event e) => c.onSync.add(SyncUpdate(nextBatch: 'x', rooms: RoomsUpdate(join: {
          e.room.id: JoinedRoomUpdate(timeline: TimelineUpdate(events: [e])),
        })));
    final [r, other, _] = rooms;
    c.db.events[other.id]!.insert(0, reaction(other, r'$alt', '👎', r'$1-a', anna));
    await list(t);
    expect(find.text('You: Von mir 0'), findsOneWidget);
    expect(find.text('You: Von mir 1'), findsOneWidget, reason: 'gilt einer älteren Nachricht');

    final like = reaction(r, r'$like', '👍', r'$0-own', anna);
    c.db.events[r.id]!.insert(0, like);
    arrives(like);
    await settle(t);
    expect(find.text('Anna Lena reacted 👍 to: Von mir 0'), findsOneWidget);

    final own = reaction(r, r'$own', '❤️', r'$0-own', me);
    c.db.events[r.id]!.insert(0, own);
    arrives(own);
    await settle(t);
    expect(find.text('You reacted ❤️ to: Von mir 0'), findsOneWidget);

    // Zurückgenommen, dann zählt wieder die davor.
    c.db.events[r.id]!.remove(own);
    arrives(Event(
        content: {'redacts': r'$own'},
        type: EventTypes.Redaction,
        eventId: EventId(r'$weg'),
        senderId: UserId(me),
        originServerTs: DateTime(2026, 12, 20, 14),
        room: r));
    await settle(t);
    expect(find.text('Anna Lena reacted 👍 to: Von mir 0'), findsOneWidget);

    // ignore: invalid_use_of_internal_member
    r.lastEvent = text(r, r'$neu', 'Neu', 40);
    c.onSync.add(SyncUpdate(nextBatch: 'y'));
    await settle(t);
    expect(find.text('Anna Lena: Neu'), findsOneWidget);
    await close(t);
  });

  testWidgets('Stumme Chats zeigen ungelesene Nachrichten, das Symbol steht links von der Zahl', (t) async {
    final [r, other, _] = rooms;
    c.accountData['m.push_rules'] = BasicEvent(type: 'm.push_rules', content: {
      'global': {
        'override': [
          for (final x in [r, other])
            {'rule_id': '${x.id}', 'default': false, 'enabled': true, 'actions': <Object>[], 'conditions': <Object>[]},
        ],
      },
    });
    expect((r.muted, rooms[2].muted), (true, false));
    Future<void> arrives(List<Event> events) async {
      for (final e in events) {
        c.db.events[r.id]!.insert(0, e);
        // ignore: invalid_use_of_internal_member
        if (e.type == EventTypes.Message) r.lastEvent = e;
      }
      c.onSync.add(SyncUpdate(nextBatch: 'x', rooms: RoomsUpdate(join: {
        r.id: JoinedRoomUpdate(timeline: TimelineUpdate(events: events)),
      })));
      await settle(t);
    }

    Future<void> readUpTo(String id, DateTime at) async {
      // ignore: invalid_use_of_internal_member
      r.receiptState.global.latestOwnReceipt = LatestReceiptStateData(EventId(id), at.millisecondsSinceEpoch);
      c.onSync.add(SyncUpdate(nextBatch: 'y', rooms: RoomsUpdate(join: {
        r.id: JoinedRoomUpdate(ephemeral: [BasicEvent(type: 'm.receipt', content: {})]),
      })));
      await settle(t);
    }

    Event special(String id, String type, Map<String, Object?> content) => Event(
        content: content,
        type: type,
        eventId: EventId(id),
        senderId: UserId(anna),
        status: EventStatus.synced,
        originServerTs: DateTime(2026, 12, 20, 13),
        room: r);
    final badge = find.byType(Badge), silent = find.byIcon(Icons.notifications_off_outlined);

    await list(t);
    expect(badge, findsNothing, reason: 'zuletzt selbst geschrieben');
    expect(silent, findsNWidgets(2));

    await arrives([
      text(r, r'$n1', 'Neu', 40),
      text(r, r'$n2', 'Noch eine', 41),
      special(r'$n3', EventTypes.Reaction, {'m.relates_to': {'rel_type': 'm.annotation', 'event_id': r'$n1', 'key': '👍'}}),
      special(r'$n4', EventTypes.Message, {
        'msgtype': 'm.text',
        'body': '* Noch eine!',
        'm.new_content': {'msgtype': 'm.text', 'body': 'Noch eine!'},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$n2'},
      }),
    ]);
    expect(find.descendant(of: badge, matching: find.text('2')), findsOneWidget);
    final row = find.ancestor(of: badge, matching: find.byType(ListTile));
    final icon = t.getRect(find.descendant(of: row, matching: find.byIcon(Icons.notifications_off_outlined)));
    expect(icon.right, lessThanOrEqualTo(t.getRect(badge).left));

    await t.tap(find.widgetWithText(FilterChip, 'Unread'));
    await settle(t);
    expect(find.text('Familie'), findsOneWidget);
    expect(find.text('Arbeit'), findsNothing);
    await t.tap(find.widgetWithText(FilterChip, 'Unread'));
    await settle(t);

    await t.longPress(find.text('Familie'));
    await settle(t);
    await t.tap(find.text('Mark as read'));
    await settle(t);
    expect(r.read, [r'$n4']);

    await readUpTo(r'$n1', DateTime(2026, 12, 20, 12, 50));
    expect(find.descendant(of: badge, matching: find.text('1')), findsOneWidget, reason: 'die Stelle zählt, nicht die Uhrzeit');
    await readUpTo(r'$n4', DateTime(2026, 12, 20, 14));
    expect(badge, findsNothing);

    // Nach einer Lücke liegt die gelesene Nachricht nicht mehr auf dem Gerät.
    c.db.events[r.id]!.clear();
    // ignore: invalid_use_of_internal_member
    r.prev_batch = 'weiter';
    await arrives([for (var i = 0; i < 3; i++) text(r, '\$l$i', 'Danach $i', 180 + i)]);
    expect(find.descendant(of: badge, matching: find.text('3')), findsOneWidget, reason: 'der Server ist nicht erreichbar');
    // Der Server kennt das Stück bis zur gelesenen Nachricht.
    c.older = [text(r, r'$m1', 'Davor', 170), text(r, r'$m0', 'Davor', 169), text(r, r'$n4', 'Gelesen', 41), text(r, r'$n1', 'Alt', 40)];
    await arrives([text(r, r'$l3', 'Danach 3', 183)]);
    expect(find.descendant(of: badge, matching: find.text('6')), findsOneWidget);
    c.older = [for (var i = 40; i > 0; i--) text(r, '\$k$i', 'Davor', 130 + i)];
    await arrives([text(r, r'$l4', 'Danach 4', 184)]);
    expect(find.descendant(of: badge, matching: find.text('9+')), findsOneWidget);
    await close(t);
  });

  testWidgets('Ab zehn ungelesenen Nachrichten steht überall 9+', (t) async {
    for (final (i, n) in [9, 10, 120].indexed) {
      // ignore: invalid_use_of_internal_member
      rooms[i].notificationCount = n;
    }
    await list(t);
    final badge = find.byType(Badge);
    expect(find.descendant(of: badge, matching: find.text('9')), findsOneWidget);
    expect(find.descendant(of: badge, matching: find.text('9+')), findsNWidgets(2));
    await close(t);
  });

  testWidgets('Geplantes steht im Chat, mit Antwort, und lässt sich ändern', (t) async {
    final r = rooms[0];
    final at = DateTime.now().add(const Duration(hours: 30));
    await t.runAsync(() => c.plan(r, {'msgtype': 'm.text', 'body': 'Später'}, at, inReplyTo: c.db.events[r.id]!.last));
    expect(c.delayed.single.content['m.relates_to'], {'m.in_reply_to': {'event_id': r'$0-a'}});
    await chat(t);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(t);
    expect(find.text('Später'), findsOneWidget);
    await t.tap(find.text('Später'));
    await settle(t);
    expect(find.byType(PlannedPage), findsOneWidget);
    await t.runAsync(() async {
      final p = (await c.planned()).single;
      await c.replacePlanned(p, content: {'msgtype': 'm.text', 'body': 'Neuer Text'});
    });
    expect(c.delayed.single.content['body'], 'Neuer Text');
    expect(c.delayed.single.content['m.relates_to'], isNotNull, reason: 'die Antwort bleibt eine Antwort');
    await close(t);
  });

  testWidgets('Ein getrenntes Netzwerk steht über der Chatliste und führt zu den Netzwerken', (t) async {
    var opened = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatsPage(account: account, theme: ThemeSettings(prefs), onOpenNetworks: () => opened++))));
    await settle(t);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    await account.health.report('whatsapp', [
      Account({'id': '1', 'state': {'state_event': 'BAD_CREDENTIALS'}})
    ]);
    await settle(t);
    await t.tap(find.textContaining('WhatsApp is disconnected.'));
    expect(opened, 1);
    await account.health.report('whatsapp', [
      Account({'id': '1', 'state': {'state_event': 'CONNECTED'}})
    ]);
    await settle(t);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    await close(t);
  });

  group('Vorschau am Profilbild', () {
    final preview = find.byType(AvatarPreview);
    Finder button(String label) => find.descendant(of: preview, matching: find.byTooltip(label));
    Future<void> tapPicture(WidgetTester t, String name) async {
      await t.tapAt(t.getCenter(find.descendant(of: find.widgetWithText(ListTile, name), matching: find.byType(A11Avatar))));
      await settle(t);
    }

    List<MethodCall> device(WidgetTester t) {
      const channel = MethodChannel('a11chats/device');
      final calls = <MethodCall>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'call' ? true : null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      return calls;
    }

    void makeDirect(Room r, String user) => c.accountData['m.direct'] = BasicEvent(type: 'm.direct', content: {
          user: [r.id.toString()]
        });

    testWidgets('Gruppe: öffnet statt des Chats die Vorschau, Nachricht führt in den Chat', (t) async {
      await list(t);
      await tapPicture(t, 'Familie');
      expect(preview, findsOneWidget);
      expect(find.byType(ChatPage), findsNothing);
      expect(find.descendant(of: preview, matching: find.text('WhatsApp, 4 members')), findsOneWidget);
      expect(button('Call'), findsNothing);
      expect(button('Video call'), findsNothing);
      await t.tap(button('Message'));
      await settle(t);
      expect(preview, findsNothing);
      expect(t.widget<ChatPage>(find.byType(ChatPage)).rooms.single.id, rooms[0].id);
      await close(t);
    });

    testWidgets('Direktchat: Nummer steht da, Anruf und Video gehen an die Original-App', (t) async {
      final calls = device(t);
      makeDirect(rooms[0], '@whatsapp_4915550001:example.org');
      await list(t);
      for (final (label, video) in [('Call', false), ('Video call', true)]) {
        await tapPicture(t, 'Familie');
        expect(find.descendant(of: preview, matching: find.text('WhatsApp, +4915550001')), findsOneWidget);
        await t.tap(button(label));
        await settle(t);
        expect(preview, findsNothing);
        expect(calls.lastWhere((x) => x.method == 'call').arguments,
            {'network': 'whatsapp', 'phone': '+4915550001', 'video': video});
      }
      await close(t);
    });

    testWidgets('Info öffnet die Infoseite, bei Gruppen kommt die Wahl der Benachrichtigungen', (t) async {
      await list(t);
      await tapPicture(t, 'Arbeit');
      await t.tap(button('Notifications'));
      await settle(t);
      expect(find.text('Only when I\'m mentioned'), findsOneWidget);
      await t.tapAt(const Offset(200, 20));
      await settle(t);
      await tapPicture(t, 'Arbeit');
      await t.tap(button('Group info'));
      await settle(t);
      expect(t.widget<InfoPage>(find.byType(InfoPage)).rooms.single.id, rooms[1].id);
      await close(t);
    });

    testWidgets('Langes Drücken öffnet weiter das Menü, bei einer Auswahl wird nur markiert', (t) async {
      await list(t);
      final picture = find.descendant(of: find.widgetWithText(ListTile, 'Familie'), matching: find.byType(A11Avatar));
      await t.longPressAt(t.getCenter(picture));
      await settle(t);
      expect(preview, findsNothing);
      await t.tap(find.text('Select several'));
      await settle(t);
      await tapPicture(t, 'Arbeit');
      expect(preview, findsNothing);
      expect(find.text('2 selected'), findsOneWidget);
      await close(t);
    });

    /// Macht die Mitgliederliste der ersten Gruppe vollständig, mit jemandem ohne Namen.
    const ben = '@whatsapp_4915550002:example.org';
    void fillGroup() {
      for (final (id, name) in [(ben, '+49 1555 0002'), ('@whatsapp_3:example.org', 'Carla'), (me, 'Ich')]) {
        // ignore: invalid_use_of_internal_member
        rooms[0].setState(StrippedStateEvent(
            type: 'm.room.member', content: {'membership': 'join', 'displayname': name}, senderId: UserId(id), stateKey: id));
      }
      c.db.events[rooms[0].id]!.insert(
          0,
          Event(
              content: {'msgtype': 'm.text', 'body': 'Hallo von Ben'},
              type: EventTypes.Message,
              eventId: EventId(r'$ben'),
              senderId: UserId(ben),
              status: EventStatus.synced,
              originServerTs: DateTime(2026, 12, 20, 12, 5),
              room: rooms[0]));
    }

    testWidgets('Gruppenchat: Name oder Nummer öffnet die Vorschau, ohne Direktchat nur mit Nachricht und Anruf', (t) async {
      final calls = device(t);
      fillGroup();
      await chat(t);
      await t.tap(find.text('+49 1555 0002'));
      await settle(t);
      expect(preview, findsOneWidget);
      expect(find.descendant(of: preview, matching: find.text('WhatsApp')), findsOneWidget,
          reason: 'die Nummer steht schon als Name da');
      expect(button('Message'), findsOneWidget);
      for (final label in ['Mute', 'Contact info', 'Notifications', 'Group info']) {
        expect(button(label), findsNothing, reason: label);
      }
      await t.tap(button('Call'));
      await settle(t);
      expect(calls.lastWhere((x) => x.method == 'call').arguments,
          {'network': 'whatsapp', 'phone': '+4915550002', 'video': false});
      await close(t);
    });

    testWidgets('Gruppenchat: mit Direktchat führen Nachricht und Info dorthin', (t) async {
      makeDirect(rooms[1], anna);
      final opened = <String>[];
      final sub = Device.instance.opened.listen(opened.add);
      addTearDown(sub.cancel);
      await chat(t);
      await t.tap(find.text('Anna Lena').first);
      await settle(t);
      expect(button('Mute'), findsOneWidget);
      await t.tap(button('Message'));
      await settle(t);
      expect(opened, [rooms[1].id]);
      await t.tap(find.text('Anna Lena').first);
      await settle(t);
      await t.tap(button('Contact info'));
      await settle(t);
      expect(t.widget<InfoPage>(find.byType(InfoPage)).rooms.single.id, rooms[1].id);
      await close(t);
    });

    testWidgets('Mitgliederliste: das Bild öffnet die Vorschau, die Zeile den Chat, das eigene nichts', (t) async {
      fillGroup();
      makeDirect(rooms[1], anna);
      final opened = <String>[];
      final sub = Device.instance.opened.listen(opened.add);
      addTearDown(sub.cancel);
      await t.pumpWidget(
          MaterialApp(home: MembersPage(room: rooms[0], account: account, theme: ThemeSettings(prefs))));
      await settle(t);
      await tapPicture(t, 'You');
      expect(preview, findsNothing);
      await tapPicture(t, 'Anna Lena');
      expect(preview, findsOneWidget);
      expect(opened, isEmpty);
      await t.tap(button('Message'));
      await settle(t);
      expect(opened, [rooms[1].id]);
      await t.tap(find.text('Anna Lena'));
      await settle(t);
      expect(preview, findsNothing);
      expect(opened, hasLength(2));
      await close(t);
    });

    testWidgets('Auf schmalen Handys bleibt das Bild quadratisch', (t) async {
      await list(t);
      t.view.physicalSize = const Size(360, 740);
      await settle(t);
      await tapPicture(t, 'Familie');
      final size = t.getSize(find.descendant(of: preview, matching: find.byType(AspectRatio)));
      expect(size, const Size(312, 312));
      await close(t);
    });

    testWidgets('Passt auch ins Querformat mit großer Schrift', (t) async {
      makeDirect(rooms[0], '@whatsapp_4915550001:example.org');
      await list(t);
      t.view.physicalSize = const Size(700, 340);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(t);
      await tapPicture(t, 'Familie');
      expect(preview, findsOneWidget);
      expect(t.takeException(), isNull);
      await t.ensureVisible(button('Contact info'));
      await settle(t);
      await t.tap(button('Contact info'));
      await settle(t);
      expect(find.byType(InfoPage), findsOneWidget);
      await close(t);
    });
  });

  testWidgets('Die Übersetzung steht unter dem Original', (t) async {
    final r = rooms[0];
    final timeline = await r.getTimeline();
    Future<void> show(String? translation) => t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MessageBubble(
                event: c.db.events[r.id]!.last,
                timeline: timeline,
                receipts: ReadReceipts(timeline),
                theme: ThemeSettings(prefs),
                first: true,
                showName: false,
                translation: translation,
                onReply: null,
                onActions: () {},
                onOpen: () {},
                onReact: (_, _) {}))));
    await show(null);
    expect(find.text('Translation'), findsNothing);
    await show('First 0');
    double top(String s) => t.getTopLeft(find.textContaining(s, findRichText: true).first).dy;
    expect(top('First 0'), greaterThan(top('Erste 0')));
    timeline.cancelSubscriptions();
    await close(t);
  });

  group('Sprachnachricht', () {
    const said = 'Ähm, also, ich wollte nur sagen, ich komme, äh, morgen um acht.', short = 'Ich komme morgen um acht.';
    late Event voice;
    setUp(() {
      voice = Event(
          content: {
            'msgtype': 'm.audio',
            'body': 'Sprachnachricht.ogg',
            'url': 'mxc://example.org/a',
            'info': {'duration': 9000, 'size': 3, 'mimetype': 'audio/ogg'},
          },
          type: EventTypes.Message,
          eventId: EventId(r'$voice'),
          senderId: UserId(anna),
          status: EventStatus.synced,
          originServerTs: DateTime(2026, 12, 20, 12, 5),
          room: rooms[0]);
      c.db.events[rooms[0].id]!.insert(0, voice);
    });

    http.Client groq({required bool shortens}) => MockClient((r) async {
          final speech = r.url.path.endsWith('transcriptions');
          final body = speech
              ? {'text': said}
              : {'choices': [{'message': {'content': short}}]};
          return http.Response(jsonEncode(body), speech || shortens ? 200 : 429,
              headers: {'content-type': 'application/json'});
        });

    /// Tut so, als käme der gespeicherte Eintrag vom Server zurück.
    void arrive() => rooms[0].roomAccountData[Store.transcriptType] = BasicEvent(
        type: Store.transcriptType, content: jsonDecode(_Client.saved[Store.transcriptType]!) as Map<String, dynamic>);

    testWidgets('Umgewandelt ist zuerst die Kurzfassung zu sehen, ein Tipp zeigt den Wortlaut', (t) async {
      final done = await t.runAsync(
          () => http.runWithClient(() => transcribe(account, voice), () => groq(shortens: true)));
      expect(done, (text: said, short: short));
      arrive();
      await chat(t);
      expect(find.text(short), findsOneWidget);
      expect(find.text(said), findsNothing);
      await t.tap(find.text('Show full transcript'));
      await settle(t);
      expect(find.text(said), findsOneWidget);
      expect(find.text(short), findsNothing);
      await t.tap(find.text('Show short version'));
      await settle(t);
      expect(find.text(short), findsOneWidget);
      await t.longPress(find.text(short));
      await settle(t);
      expect(find.text('Shorten'), findsNothing);

      // Dort lässt sich auch der Wortlaut zeigen, kopiert wird, was zu sehen ist.
      final menu = find.byType(BottomSheet);
      final copied = <Object?>[];
      final m = t.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text']);
        return null;
      });
      addTearDown(() => m.setMockMethodCallHandler(SystemChannels.platform, null));
      await t.longPressAt(t.getTopLeft(find.descendant(of: menu, matching: find.text(short))) + const Offset(8, 8));
      await settle(t);
      await t.tap(find.text('Copy').last);
      await settle(t);
      await t.tap(find.descendant(of: menu, matching: find.text('Show full transcript')));
      await settle(t);
      expect(find.descendant(of: menu, matching: find.text(said)), findsOneWidget);
      await t.tap(find.text('Copy'));
      await settle(t);
      expect(copied, ['Ich', said]);
      expect(menu, findsNothing);
      await close(t);
    });

    testWidgets('Klappt das Kürzen nicht, bleibt der Wortlaut und es geht später', (t) async {
      final done = await t.runAsync(
          () => http.runWithClient(() => transcribe(account, voice), () => groq(shortens: false)));
      expect(done, (text: said, short: null));
      arrive();
      await t.runAsync(() => account.store.setGroqKey('schlüssel'));
      await chat(t);
      expect(find.text(said), findsOneWidget);
      expect(find.text('Show full transcript'), findsNothing);
      await t.longPress(find.text(said));
      await settle(t);
      await http.runWithClient(() async {
        await t.tap(find.text('Shorten'));
        for (var i = 0; i < 5; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await settle(t);
        }
      }, () => groq(shortens: true));
      expect(find.text(short), findsOneWidget);
      expect(find.text('Show full transcript'), findsOneWidget);
      await close(t);
    });
  });

  testWidgets('Ein Anruf steht lesbar im Chat, ohne Antworten und Reagieren', (t) async {
    c.db.events[rooms[0].id] = [
      Event(
          content: {
            'msgtype': 'm.text',
            'body': 'Incoming call. Use the WhatsApp app to answer.',
            'com.beeper.action_message': {'type': 'call'},
          },
          type: EventTypes.Message,
          eventId: EventId(r'$ruf'),
          senderId: UserId(anna),
          status: EventStatus.synced,
          originServerTs: DateTime(2026, 12, 20, 12, 5),
          room: rooms[0]),
      ...?c.db.events[rooms[0].id],
    ];
    await chat(t);
    expect(find.descendant(of: bubble(r'$ruf'), matching: find.byIcon(Icons.call_received)), findsOneWidget);
    expect(find.textContaining('Use the WhatsApp app'), findsNothing);
    expect(t.widget<MessageBubble>(bubble(r'$ruf')).onReply, isNull);
    await t.longPress(find.text('Incoming call'));
    await settle(t);
    expect(find.text('Bookmark'), findsOneWidget);
    for (final gone in ['Reply', 'Copy', 'Forward', 'Translate']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    expect(find.byTooltip('More reactions'), findsNothing);
    await close(t);
  });

  testWidgets('„Nur bei Erwähnung“ meldet nur, was an mich geht', (t) async {
    const channel = MethodChannel('a11chats/device');
    final told = <Object?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'notify') told.add((call.arguments as Map)['text']);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await t.runAsync(() => account.store.setMentionsOnly(rooms[0].id, true));
    final background = Background(account, prefs);
    Event now(Room r, String body, [Map<String, Object?> more = const {}]) => Event(
        content: {'msgtype': 'm.text', 'body': body, ...more},
        type: EventTypes.Message,
        eventId: EventId('\$$body'),
        senderId: UserId(anna),
        status: EventStatus.synced,
        originServerTs: DateTime.now(),
        room: r);
    for (final e in [
      now(rooms[0], 'Geplauder'),
      now(rooms[0], 'An dich', {'m.mentions': {'user_ids': [me]}}),
      now(rooms[1], 'Andere Gruppe'),
    ]) {
      c.onNotification.add(e);
    }
    await settle(t);
    expect(told, ['An dich', 'Andere Gruppe']);
    background.dispose();
    await close(t);
  });

  testWidgets('Ein zurückgeholter Chat bleibt gemeldet, bis er gelesen ist', (t) async {
    const channel = MethodChannel('a11chats/device');
    final told = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (const {'notify', 'cancel'}.contains(call.method)) told.add(call.method);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await t.runAsync(() => account.store.setSnooze(rooms[0].id, DateTime.now().subtract(const Duration(minutes: 1))));
    final background = Background(account, prefs);
    await t.pump(const Duration(seconds: 31));
    for (var i = 0; i < 20 && told.isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(told, ['notify']);
    c.onSync.add(SyncUpdate(nextBatch: 'a'));
    await settle(t);
    expect(told, ['notify'], reason: 'neue Nachrichten hat er nicht, gelesen ist er trotzdem nicht');
    await rooms[0].markUnread(false);
    c.onSync.add(SyncUpdate(nextBatch: 'b'));
    await settle(t);
    expect(told, ['notify', 'cancel']);
    background.dispose();
    await close(t);
  });

  testWidgets('Was im Hintergrund ankam, gilt beim Zurückkommen als gelesen, notfalls im zweiten Anlauf', (t) async {
    await chat(t);
    void go(List<AppLifecycleState> states) => states.forEach(t.binding.handleAppLifecycleStateChanged);
    const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
    const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];
    go(away);
    rooms[0].read.clear();
    c.onTimelineEvent.add(text(rooms[0], r'$neu', 'Neu', 40));
    await settle(t);
    expect(rooms[0].read, isEmpty);
    rooms[0].offline = true;
    go(back);
    await settle(t);
    rooms[0].offline = false;
    go(away);
    go(back);
    await settle(t);
    expect(rooms[0].read, [r'$neu']);
    await close(t);
  });

  testWidgets('Löst eine Seite desselben Chats die andere ab, gilt er weiter als sichtbar', (t) async {
    await chat(t);
    await chat(t);
    expect(Background.isVisible(rooms[0].id), isTrue);
    await close(t);
    expect(Background.isVisible(rooms[0].id), isFalse);
  });

  testWidgets('Lässt sich eine Fundstelle nicht laden, stehen die neuesten Nachrichten da', (t) async {
    rooms[0].offline = true;
    await t.pumpWidget(MaterialApp(
        home: ChatPage(
            rooms: [rooms[0]],
            account: account,
            theme: ThemeSettings(prefs),
            focus: text(rooms[0], r'$alt', 'Alt', 0))));
    await settle(t);
    expect(find.text('This part of the chat couldn\'t be loaded.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(bubble(r'$0-b'), findsOneWidget);
    await close(t);
  });

  testWidgets('Uhrzeit und Häkchen stehen rechts, auch wenn etwas anderes breiter ist als der Text', (t) async {
    const long = 'Eine deutlich längere Nachricht';
    final r = rooms[0];
    Event ok({bool own = false, String? to}) => Event.fromJson({
          ...text(r, r'$ok', 'Ok', 22, own: own).toJson(),
          'content': {
            'msgtype': 'm.text',
            'body': 'Ok',
            if (to != null) 'm.relates_to': {'m.in_reply_to': {'event_id': to}}
          }
        }, r);
    c.db.events[r.id] = [text(r, r'$lang', long, 1)];
    final timeline = await r.getTimeline();
    Future<void> right(String reason, Event e, {bool name = false, String? translation}) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MessageBubble(
                  key: UniqueKey(),
                  event: e,
                  timeline: timeline,
                  receipts: ReadReceipts(timeline),
                  theme: ThemeSettings(prefs),
                  first: true,
                  showName: name,
                  translation: translation,
                  onReply: null,
                  onActions: () {},
                  onOpen: () {},
                  onReact: (_, _) {}))));
      await settle(t);
      const padding = EdgeInsets.fromLTRB(10, 6, 10, 5);
      final box = t.getRect(find.byWidgetPredicate((w) => w is Container && w.padding == padding));
      // Dieselbe Uhrzeit hält unsichtbar im Text den Platz frei, die sichtbare kommt danach.
      final info = t.getRect(find.ancestor(of: find.text('12:22'), matching: find.byType(Row)).last);
      expect(info.right, moreOrLessEquals(box.right - padding.right), reason: reason);
      expect(info.bottom, moreOrLessEquals(box.bottom - padding.bottom), reason: reason);
    }

    await right('ohne alles', ok());
    await right('Zitat', ok(to: r'$lang'));
    await right('Zitat, eigene', ok(own: true, to: r'$lang'));
    await right('Name', ok(), name: true);
    await right('kurze Übersetzung', text(r, r'$ok', long, 22), translation: 'Ok');
    await right('Zitat und Übersetzung', ok(to: r'$lang'), translation: 'Ja');
    timeline.cancelSubscriptions();
    await close(t);
  });

  testWidgets('In Stream stehen alle links, Name und Bild nur am Anfang einer Folge', (t) async {
    await prefs.setString('design', 'stream');
    final theme = ThemeSettings(prefs);
    await t.pumpWidget(MaterialApp(
        theme: theme.theme(Brightness.light), home: ChatPage(rooms: [rooms[0]], account: account, theme: theme)));
    await settle(t);
    double left(String text) => t.getRect(find.textContaining(text, findRichText: true).first).left;
    expect({left('Erste 0'), left('Zweite 0'), left('Von mir 0'), left('You'), left('Anna Lena')}, hasLength(1));
    expect(find.descendant(of: find.byType(MessageBubble), matching: find.text('Anna Lena')), findsOneWidget);
    expect(find.descendant(of: find.byType(MessageBubble), matching: find.byType(A11Avatar)), findsNWidgets(2));
    // Neben dem Namen steht die Uhrzeit einmal. Sonst hält sie im Text noch einmal unsichtbar den Platz frei.
    for (final (id, count) in [(r'$0-a', 1), (r'$0-b', 2), (r'$0-own', 1)]) {
      expect(find.descendant(of: bubble(id), matching: find.textContaining('12:0')), findsNWidgets(count), reason: id);
    }
    // Auch neben dem kurzen Text öffnet langes Drücken das Menü.
    final row = t.getRect(bubble(r'$0-b'));
    await t.longPressAt(row.centerRight - const Offset(120, 0));
    await settle(t);
    expect(find.text('Select several'), findsOneWidget);
    await close(t);
  });

  testWidgets('Ein Tipp auf das Zitat springt zur zitierten Nachricht, eine angefangene Antwort bleibt', (t) async {
    final r = rooms[0];
    Event answer(String id, String to, int minute) => Event.fromJson({
          ...text(r, id, 'Antwort', minute).toJson(),
          'content': {
            'msgtype': 'm.text',
            'body': 'Antwort',
            'm.relates_to': {'m.in_reply_to': {'event_id': to}}
          }
        }, r);
    c.db.events[r.id] = [
      answer(r'$weg', r'$fehlt', 103),
      answer(r'$fern', r'$m3', 102),
      answer(r'$nah', r'$m75', 101),
      for (var i = 99; i >= 0; i--) text(r, '\$m$i', 'Nachricht $i\n\n\n\n\n', i),
    ];
    Finder quote(String id) => find.descendant(
        of: bubble(id), matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.hintOverrides?.onTapHint == 'go to this message'));
    bool lit(String id) => t
        .widgetList<ColoredBox>(find.ancestor(of: bubble(id), matching: find.byType(ColoredBox)))
        .any((b) => b.key is GlobalKey && b.color != Colors.transparent);
    void inView(String id) {
      final list = t.getRect(find.byType(CustomScrollView)), at = t.getRect(bubble(id));
      expect(at.top >= list.top && at.bottom <= list.bottom, isTrue, reason: '$id: $at in $list');
    }

    await chat(t);
    expect(bubble(r'$m75'), findsNothing, reason: 'noch nicht aufgebaut');
    t.widget<MessageBubble>(bubble(r'$nah')).onReply!();
    await settle(t);
    // Sie ist selbst eine Antwort, deshalb steht erst ihre Kette über dem Verlauf.
    await t.tapAt(t.getCenter(find.byType(AppBar)));
    await settle(t);
    Event? replying() => t.widget<Composer>(find.byType(Composer)).reply;

    await t.tap(quote(r'$nah'));
    await settle(t);
    inView(r'$m75');
    expect(lit(r'$m75'), isTrue);
    await t.pump(const Duration(seconds: 2));
    expect(lit(r'$m75'), isFalse);
    expect(replying()?.eventId, r'$nah');

    // Weiter zurück, als geladen ist: der Server liefert die Stelle.
    await t.tap(find.byTooltip('To the latest messages'));
    await settle(t);
    await t.tap(quote(r'$fern'));
    await settle(t);
    inView(r'$m3');
    expect(lit(r'$m3'), isTrue);
    expect(replying()?.eventId, r'$nah');

    // Gibt es sie nicht mehr, bleibt der Verlauf stehen.
    await t.tap(find.byTooltip('To the latest messages'));
    await settle(t);
    await t.tap(quote(r'$weg'));
    await settle(t);
    expect(find.text('The message couldn\'t be loaded.'), findsOneWidget);
    inView(r'$weg');
    await close(t);
  });

  group('Antwortkette', () {
    /// Vier Nachrichten, jede antwortet auf die davor. Dazwischen liegt so viel, dass der Anfang nicht zu sehen ist.
    void fill({bool start = true}) {
      final r = rooms[0];
      Event answer(String id, String body, String to, int minute, {bool own = false}) => Event.fromJson({
            ...text(r, id, body, minute, own: own).toJson(),
            'content': {
              'msgtype': 'm.text',
              'body': body,
              'm.relates_to': {'m.in_reply_to': {'event_id': to}}
            }
          }, r);
      c.db.events[r.id] = [
        answer(r'$k4', 'Passt', r'$k3', 104),
        answer(r'$k3', 'Lieber um 9', r'$k2', 103),
        for (var i = 99; i >= 60; i--) text(r, '\$m$i', 'Nachricht $i\n\n\n\n\n', i),
        answer(r'$k2', 'Um 8?', r'$k1', 2, own: true),
        if (start) text(r, r'$k1', 'Wann treffen wir uns?', 1),
      ];
    }

    final sheet = find.byType(BottomSheet);
    Finder inSheet(String id) => find.descendant(of: sheet, matching: bubble(id));
    Finder quote(String id) => find.descendant(
        of: bubble(id),
        matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.hintOverrides?.onTapHint == 'go to this message'));
    Finder line(String text) => find.descendant(of: find.byType(Composer), matching: find.text(text, findRichText: true));

    testWidgets('Ein Tipp auf das Zitat springt in der Kette zur Nachricht und von dort in den Verlauf', (t) async {
      fill();
      await chat(t);
      await t.tap(quote(r'$k4'));
      await settle(t);
      final tops = [for (final id in [r'$k1', r'$k2', r'$k3', r'$k4']) t.getTopLeft(inSheet(id)).dy];
      expect(tops, [...tops]..sort(), reason: 'älteste zuerst');
      bool lit(String id) => t
          .widgetList<ColoredBox>(find.ancestor(of: inSheet(id), matching: find.byType(ColoredBox)))
          .any((b) => b.key is GlobalKey && b.color != Colors.transparent);
      expect(lit(r'$k3'), isTrue);
      expect(find.descendant(of: sheet, matching: quote(r'$k3')), findsNothing, reason: 'das Zitat steht schon darüber');
      await t.pump(const Duration(seconds: 2));
      expect(lit(r'$k3'), isFalse);

      await t.tap(inSheet(r'$k1'));
      await settle(t);
      expect(sheet, findsNothing);
      final view = t.getRect(find.byType(CustomScrollView)), at = t.getRect(bubble(r'$k1'));
      expect(at.top >= view.top && at.bottom <= view.bottom, isTrue, reason: '$at in $view');
      await close(t);
    });

    testWidgets('Ohne ladbare Vorgeschichte geht es wie bei einem einzelnen Zitat in den Verlauf', (t) async {
      fill(start: false);
      await chat(t);
      // Über dem Zitat steht, von wem es ist. Man selbst ist „You“, nicht der eigene Name.
      expect(find.descendant(of: quote(r'$k3'), matching: find.text('You')), findsOneWidget);
      expect(find.descendant(of: quote(r'$k4'), matching: find.text('Anna Lena')), findsOneWidget);
      // $k3 zitiert $k2. Worauf die antwortet, gibt es nicht mehr.
      await t.tap(quote(r'$k3'));
      await settle(t);
      expect(sheet, findsNothing);
      expect(bubble(r'$k2'), findsOneWidget);
      await close(t);
    });

    testWidgets('Fehlt nur der Anfang, zeigt die Kette den Rest und sagt es', (t) async {
      fill(start: false);
      await chat(t);
      await t.tap(quote(r'$k4'));
      await settle(t);
      expect(inSheet(r'$k2'), findsOneWidget);
      expect(find.text('The beginning couldn\'t be loaded.'), findsOneWidget);
      await close(t);
    });

    testWidgets('Die Kette steht frei auf dunklem Grund, ein Tipp daneben schließt sie', (t) async {
      fill();
      await chat(t);
      await t.tap(quote(r'$k4'));
      await settle(t);
      expect(t.widget<BottomSheet>(sheet).backgroundColor, Colors.transparent);
      expect(t.widgetList<ModalBarrier>(find.byType(ModalBarrier)).last.color, shade);
      // Rechts neben einer fremden Nachricht ist nichts als Hintergrund.
      await t.tapAt(Offset(t.getSize(find.byType(MaterialApp)).width / 2 + 200, t.getCenter(inSheet(r'$k3')).dy));
      await settle(t);
      expect(sheet, findsNothing);
      expect(bubble(r'$k1'), findsNothing, reason: 'der Verlauf bleibt, wo er war');
      await close(t);
    });

    final chain = find.byType(ChainBubbles);
    Finder inChain(String id) => find.descendant(of: chain, matching: bubble(id));

    testWidgets('Beim Antworten steht die Kette als Blasen über dem Eingabefeld, dahinter ist es dunkel', (t) async {
      fill();
      await chat(t);
      Event? replying() => t.widget<Composer>(find.byType(Composer)).reply;
      t.widget<MessageBubble>(bubble(r'$k4')).onReply!();
      await settle(t);
      final all = [r'$k1', r'$k2', r'$k3', r'$k4'];
      final tops = [for (final id in all) t.getTopLeft(inChain(id)).dy];
      expect(tops, [...tops]..sort(), reason: 'älteste zuerst');
      final field = t.getRect(find.byType(Composer));
      expect(t.getBottomLeft(inChain(r'$k4')).dy, inInclusiveRange(field.top - 12, field.top));
      final dark = find.byWidgetPredicate((w) => w is ColoredBox && w.color == shade);
      expect(dark, findsNWidgets(3), reason: 'Kopfzeile, Verlauf und hinter dem Eingabefeld');
      expect(line('Anna Lena: Passt'), findsOneWidget);

      // Daneben getippt ist der Verlauf wieder frei, die Antwort bleibt. Über das Zitat kommt die Kette zurück.
      await t.tapAt(Offset(field.right - 20, t.getCenter(inChain(r'$k4')).dy));
      await settle(t);
      expect(chain, findsNothing);
      expect(dark, findsNothing);
      expect(replying()?.eventId, r'$k4');
      await t.tap(line('Anna Lena: Passt'));
      await settle(t);
      expect(chain, findsOneWidget);

      // Zurück schließt erst die Kette, auch ein Tipp auf die Kopfzeile.
      await t.binding.handlePopRoute();
      await settle(t);
      expect(chain, findsNothing);
      expect(find.byType(ChatPage), findsOneWidget);
      await t.tap(line('Anna Lena: Passt'));
      await settle(t);
      await t.tapAt(t.getCenter(find.byType(AppBar)));
      await settle(t);
      expect(chain, findsNothing);
      expect(find.byType(ChatPage), findsOneWidget);

      // Eine andere Nachricht hat ihre eigene Vorgeschichte, eine ohne hat keine.
      t.widget<MessageBubble>(bubble(r'$k3')).onReply!();
      await settle(t);
      expect(inChain(r'$k1'), findsOneWidget);
      expect(inChain(r'$k4'), findsNothing);
      t.widget<MessageBubble>(bubble(r'$m99')).onReply!();
      await settle(t);
      expect(chain, findsNothing);
      await close(t);
    });

    testWidgets('Aus der Kette am Eingabefeld geht es in den Verlauf, die Antwort bleibt', (t) async {
      fill();
      await chat(t);
      t.widget<MessageBubble>(bubble(r'$k4')).onReply!();
      await settle(t);
      await t.tap(inChain(r'$k1'));
      await settle(t);
      expect(chain, findsNothing);
      final view = t.getRect(find.byType(CustomScrollView)), at = t.getRect(bubble(r'$k1'));
      expect(at.top >= view.top && at.bottom <= view.bottom, isTrue, reason: '$at in $view');
      expect(t.widget<Composer>(find.byType(Composer)).reply?.eventId, r'$k4');
      await close(t);
    });

    testWidgets('Antworten im Kreis enden', (t) async {
      final r = rooms[0];
      Event answer(String id, String to) => Event.fromJson({
            ...text(r, id, 'Kreis', 1).toJson(),
            'content': {'msgtype': 'm.text', 'body': 'Kreis', 'm.relates_to': {'m.in_reply_to': {'event_id': to}}}
          }, r);
      c.db.events[r.id] = [answer(r'$x', r'$y'), answer(r'$y', r'$x')];
      final chain = await replyChain(c.db.events[r.id]!.first, null);
      expect([for (final e in chain.events) e.eventId], [r'$y']);
      expect(chain.whole, isTrue);
    });
  });

  group('Menüs von unten', () {
    final menu = find.byType(BottomSheet);

    /// Zieht in kleinen Schritten wie ein Finger. Das letzte Stück ist langsam, damit kein Schwung bleibt.
    Future<void> pull(WidgetTester t, Offset from, List<double> steps) async {
      final g = await t.startGesture(from);
      for (final y in steps) {
        for (var i = 0; i < 10; i++) {
          await g.moveBy(Offset(0, y / 10));
          await t.pump(const Duration(milliseconds: 40));
        }
      }
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await settle(t);
    }

    testWidgets('Herunterstreichen schließt auch ein Menü, das selbst scrollt', (t) async {
      await list(t);
      t.view.physicalSize = const Size(420, 280);
      await t.pump();
      await t.longPress(find.text('Familie'));
      await settle(t);
      final scroll = find.descendant(of: menu, matching: find.byType(Scrollable));
      ScrollPosition at() => t.state<ScrollableState>(scroll).position;
      expect(at().maxScrollExtent, greaterThan(50), reason: 'sonst prüft der Test nichts');
      final middle = t.getCenter(scroll), top = t.getTopLeft(menu).dy;

      // Ein kurzes Stück federt zurück.
      await pull(t, middle, [60]);
      expect(t.getTopLeft(menu).dy, top);

      // Hinunter und wieder hinauf: erst geht das Menü auf, dann scrollt die Liste.
      await pull(t, middle, [80, -160]);
      expect(t.getTopLeft(menu).dy, top);
      expect(at().pixels, greaterThan(20));

      // Von weiter unten führt dieselbe Geste nur an den Anfang der Liste.
      await pull(t, middle, [300]);
      expect(menu, findsOneWidget);
      expect(at().pixels, 0);

      await t.fling(scroll, const Offset(0, 120), 1500);
      await settle(t);
      expect(menu, findsNothing);

      await t.longPress(find.text('Familie'));
      await settle(t);
      await pull(t, middle, [320]);
      expect(menu, findsNothing);
      await close(t);
    });

    testWidgets('Auch die Sticker schließen sich so', (t) async {
      await chat(t);
      await t.tap(find.byTooltip('Stickers and GIFs'));
      await settle(t);
      await t.fling(find.descendant(of: menu, matching: find.byType(CustomScrollView)), const Offset(0, 150), 1500);
      await settle(t);
      expect(menu, findsNothing);
      await close(t);
    });

    /// Merkt sich, was in die Zwischenablage geht.
    List<String> clipboard(WidgetTester t) {
      final copied = <String>[];
      final m = t.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => m.setMockMethodCallHandler(SystemChannels.platform, null));
      return copied;
    }

    final lifted = find.descendant(of: menu, matching: find.byType(MessageBubble));
    Finder body(String part) => find.descendant(of: lifted, matching: find.textContaining(part, findRichText: true)).first;

    /// Markiert das erste Wort und dann alles, wie mit dem Finger.
    Future<void> copyAll(WidgetTester t, Finder text) async {
      await t.longPressAt(t.getTopLeft(text) + const Offset(8, 8));
      await settle(t);
      await t.tap(find.text('Select all'));
      await settle(t);
      await t.tap(find.text('Copy').last);
      await settle(t);
    }

    testWidgets('Die Nachricht steht auf dem Menü, ihr Text lässt sich markieren und kopieren', (t) async {
      const said = 'Erste Zeile\nschau auf https://example.org/a oder\nexample.com und ruf +49 170 0000000 an\nbis dann';
      c.db.events[rooms[0].id]!.insert(0, text(rooms[0], r'$lang', said, 6));
      final copied = clipboard(t);
      t.view
        ..physicalSize = const Size(420, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await chat(t);
      await t.longPress(words(r'$lang'));
      await settle(t);
      final top = t.getTopLeft(find.ancestor(of: find.text('Reply'), matching: find.byType(Material)).first).dy;
      expect(t.getBottomLeft(lifted).dy, top - 8);

      // Ein einzelnes Wort.
      await t.longPressAt(t.getTopLeft(body('Erste Zeile')) + const Offset(8, 8));
      await settle(t);
      await t.tap(find.text('Copy').last);
      await settle(t);
      expect(copied, ['Erste']);
      expect(menu, findsOneWidget);

      await copyAll(t, body('Erste Zeile'));
      expect(copied.last, said, reason: 'mit Links in der richtigen Reihenfolge und ohne die Uhrzeit');

      // Auf der Blase bleibt das Menü offen, daneben schließt es sich.
      await t.tapAt(t.getTopLeft(body('Erste Zeile')) - const Offset(4, 2));
      await settle(t);
      expect(menu, findsOneWidget);
      await t.tapAt(Offset(410, top - 20));
      await settle(t);
      expect(menu, findsNothing);
      await close(t);
    });

    testWidgets('Das Plus hinter den Schnellreaktionen führt zu allen Emojis', (t) async {
      t.view
        ..physicalSize = const Size(320, 700)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await chat(t);
      t.widget<MessageBubble>(bubble(r'$0-a')).onActions!();
      await settle(t);
      await t.tap(find.byTooltip('More reactions'));
      await settle(t);
      expect(find.text('Reply'), findsNothing);
      await t.enterText(find.widgetWithText(TextField, 'Search emojis'), 'party popper');
      await settle(t);
      await t.tap(find.text('🎉'));
      await settle(t);
      expect(rooms[0].sent.single['m.relates_to'],
          {'rel_type': 'm.annotation', 'event_id': r'$0-a', 'key': '🎉'});
      await close(t);
    });

    testWidgets('Von einer langen Nachricht ist zuerst das Ende zu sehen, der Rest lässt sich scrollen', (t) async {
      c.db.events[rooms[0].id]!.insert(0, text(rooms[0], r'$lang', [for (var i = 1; i < 90; i++) 'Zeile $i'].join('\n'), 6));
      t.view
        ..physicalSize = const Size(420, 800)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await chat(t);
      t.widget<MessageBubble>(bubble(r'$lang')).onActions!();
      await settle(t);
      final top = t.getTopLeft(find.ancestor(of: find.text('Reply'), matching: find.byType(Material)).first).dy;
      expect(t.getBottomLeft(lifted).dy, top - 8);
      expect(t.getTopLeft(lifted).dy, lessThan(0));
      expect(top, greaterThan(200));
      for (var i = 0; i < 20; i++) {
        await t.dragFrom(Offset(60, top - 150), const Offset(0, 140));
        await settle(t);
      }
      expect(t.getTopLeft(lifted).dy, greaterThanOrEqualTo(0));
      expect(t.getTopLeft(find.ancestor(of: find.text('Reply'), matching: find.byType(Material)).first).dy, top);
      await close(t);
    });

    testWidgets('Medien lassen sich aus dem Menü speichern, ein Stapel im Ganzen', (t) async {
      final disk = _Disk(t);
      final r = rooms[0];
      Event file(String id, String type, String name, int minute) => Event.fromJson({
            ...text(r, id, name, minute).toJson(),
            'content': {
              'msgtype': type,
              'body': name,
              'url': 'mxc://example.org/$name',
              'info': {'size': 10}
            }
          }, r);
      c.db.events[r.id] = [
        for (var i = 3; i > 0; i--) file('\$s$i', 'm.image', 's$i.png', 20 + i),
        text(r, r'$text', 'Hallo', 12),
        file(r'$pdf', 'm.file', 'plan.pdf', 11),
        file(r'$bild', 'm.image', 'bild.png', 1),
      ];
      final png = Uint8List.fromList(img.encodePng(img.Image(width: 4, height: 4)));
      for (final name in ['s1.png', 's2.png', 's3.png', 'plan.pdf', 'bild.png']) {
        c.db.files[Uri.parse('mxc://example.org/$name')] = png;
      }
      Future<void> menuOf(String id) async {
        t.widget<MessageBubble>(bubble(id)).onActions!();
        await settle(t);
      }

      Future<void> tap(String label) async {
        await t.ensureVisible(find.text(label));
        await t.tap(find.text(label));
        await settle(t);
      }

      await chat(t);
      await menuOf(r'$bild');
      await tap('Save');
      await menuOf(r'$pdf');
      await tap('Save');
      expect(disk.names, ['bild.png', 'plan.pdf']);

      await menuOf(r'$text');
      expect(find.text('Save'), findsNothing);
      await t.tapAt(const Offset(200, 5));
      await settle(t);

      disk.names.clear();
      final stack = t.widgetList<MessageBubble>(find.byType(MessageBubble)).singleWhere((b) => b.stack.length == 3);
      stack.onActions!();
      await settle(t);
      await tap('Save all');
      expect(disk.names, ['s1.png', 's2.png', 's3.png'], reason: 'älteste zuerst');

      // Wer abbricht, wird nicht für jedes weitere Bild noch einmal gefragt.
      disk
        ..names.clear()
        ..cancel = true;
      stack.onActions!();
      await settle(t);
      await tap('Save all');
      expect(disk.names, ['s1.png']);
      await close(t);
    });

    testWidgets('Eine gespeicherte Datei öffnet sich beim Antippen, statt noch einmal zu speichern', (t) async {
      final disk = _Disk(t);
      final r = rooms[0];
      c.db.events[r.id] = [
        Event.fromJson({
          ...text(r, r'$plan', 'plan.pdf', 1).toJson(),
          'content': {
            'msgtype': 'm.file',
            'body': 'plan.pdf',
            'url': 'mxc://example.org/plan',
            'info': {'size': 10, 'mimetype': 'application/pdf'}
          }
        }, r),
      ];
      c.db.files[Uri.parse('mxc://example.org/plan')] = Uint8List(10);
      Future<void> tap() async {
        await t.tap(find.text('plan.pdf'));
        await settle(t);
      }

      disk.cancel = true;
      await chat(t);
      await tap();
      expect(find.textContaining('tap to save'), findsOneWidget, reason: 'abgebrochen');

      disk.cancel = false;
      await tap();
      expect(disk.names, hasLength(2));
      expect(disk.kept, disk.files);
      expect(find.textContaining('tap to open'), findsOneWidget);
      await tap();
      expect(disk.names, hasLength(2));
      expect(disk.opened, disk.kept);

      // Auch nach einem Neustart ist die Datei bekannt.
      expect(SavedFiles(prefs).has(r'$plan'), isTrue);

      // Über das Menü geht es trotzdem ein zweites Mal.
      t.widget<MessageBubble>(bubble(r'$plan')).onActions!();
      await settle(t);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(disk.names, hasLength(3));
      await tap();
      expect(disk.opened.last, disk.kept.last);

      disk.noApp = true;
      await tap();
      expect(find.text('No app on this device can open this file.'), findsOneWidget);
      expect(disk.names, hasLength(3));

      // Gelöscht: Antippen speichert wieder, und beim nächsten Öffnen des Chats steht es gleich da.
      disk.files.clear();
      await tap();
      expect(disk.names, hasLength(4));
      disk.files.clear();
      await chat(t);
      expect(find.textContaining('tap to save'), findsOneWidget);
      await close(t);
    });
  });

  testWidgets('Ein Lesezeichen ohne Verbindung ist nicht weg und lädt auf Tippen', (t) async {
    await t.runAsync(() => account.store.setBookmark(rooms[0].id, r'$0-b', true));
    rooms[0].offline = true;
    await t.pumpWidget(MaterialApp(home: BookmarksPage(account: account)));
    await settle(t);
    expect(find.text('Message no longer available'), findsNothing);
    rooms[0].offline = false;
    await t.tap(find.text('The message couldn\'t be loaded.'));
    await settle(t);
    expect(find.text('Zweite 0'), findsOneWidget);
    await close(t);
  });

  testWidgets('Wer lange schreibt, bleibt als schreibend sichtbar', (t) async {
    await chat(t);
    rooms[0].typing.clear();
    await t.enterText(field, 'a');
    await t.enterText(field, 'ab');
    expect(rooms[0].typing, [true]);
    await t.pump(const Duration(seconds: 15));
    await t.enterText(field, 'abc');
    expect(rooms[0].typing, [true, true]);
    await t.enterText(field, '');
    expect(rooms[0].typing, [true, true, false]);
    await close(t);
  });

  testWidgets('Zweimal aufs Mikrofon tippen nimmt nur einmal auf, die nächste Antwort bleibt', (t) async {
    final dir = Directory.systemTemp.createTempSync('a11');
    addTearDown(() => dir.deleteSync(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final before = RecordPlatform.instance, mic = RecordPlatform.instance = _Recorder();
    addTearDown(() => RecordPlatform.instance = before);
    var done = 0;
    final input = TextEditingController(), focus = FocusNode();
    Future<void> show(Event reply) => t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Composer(
                account: account,
                room: rooms[0],
                input: input,
                focus: focus,
                reply: reply,
                edit: null,
                onDone: () => done++))));
    Future<void> work() async {
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    final events = c.db.events[rooms[0].id]!;
    await show(events[1]);
    final button = find.byTooltip('Record a voice message');
    await t.tap(button);
    await t.tap(button);
    await work();
    expect(mic.started, hasLength(1));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
    await t.tap(find.byIcon(Icons.send_rounded));
    await show(events[2]);
    await work();
    expect(done, 0, reason: 'inzwischen wird auf etwas anderes geantwortet');
    final (file, answered, extra) = rooms[0].files.single;
    expect(file.bytes, [1, 2, 3]);
    expect((file.mimeType, answered), ('audio/ogg', events[1]));
    expect(extra, contains('org.matrix.msc3245.voice'));
    expect(mic.gone, mic.made);
    expect(dir.listSync(), isEmpty, reason: 'keine Aufnahme bleibt liegen');
    await close(t);
  });

  testWidgets('Geht die Uhr des Geräts vor, fragt die Planung nicht ununterbrochen', (t) async {
    c.delayed.add((
      id: 'alt',
      content: {'msgtype': 'm.text', 'body': 'x'},
      since: DateTime.now().subtract(const Duration(hours: 1)),
      delay: 60000
    ));
    var asked = 0;
    account.planned.addListener(() => asked++);
    await t.runAsync(account.planned.refresh);
    expect(account.planned.all, hasLength(1));
    for (var i = 0; i < 50; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
    }
    expect(asked, 1);
    await close(t);
  });

  test('Geplante Datei: hochgeladen, mit Beschriftung und lesbarer Zeile', () async {
    final r = rooms[0];
    final file = MatrixFile(bytes: Uint8List.fromList([1, 2, 3]), name: 'plan.pdf', mimeType: 'application/pdf');
    final p = Planned(
        '1',
        r,
        DateTime.now(),
        Event(
            content: {'msgtype': 'm.file', 'body': 'Der Plan', 'filename': file.name, 'file': {'url': 'mxc://example.org/1'}},
            type: EventTypes.Message,
            eventId: EventId(r'$p'),
            senderId: UserId(me),
            originServerTs: DateTime.now(),
            room: r));
    expect((p.isFile, p.text, p.label), (true, 'Der Plan', 'plan.pdf: Der Plan'));
    expect(() => c.plan(r, {}, DateTime.now()), throwsArgumentError);
  });

  testWidgets('Der eigene Standort geht erst nach der Bestätigung raus und nur, wo das Netzwerk ihn kennt', (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('a11chats/device'),
        (m) async => switch (m.method) {
              'askLocation' => true,
              'location' => {'lat': 52.5, 'lon': 13.4, 'accuracy': 8.0},
              _ => null,
            });
    await chat(t);
    await t.tap(find.byTooltip('Attach a file'));
    await settle(t);
    await t.tap(find.text('Location'));
    await settle(t);
    expect(find.text('Accurate to about 8 m'), findsOneWidget);
    expect(rooms[0].sent, isEmpty);
    await t.tap(find.text('Send'));
    await settle(t);
    expect(rooms[0].sent.single, {'msgtype': 'm.location', 'body': 'Location', 'geo_uri': 'geo:52.500000,13.400000'});

    // ignore: invalid_use_of_internal_member
    rooms[0].setState(StrippedStateEvent(
        type: 'com.beeper.room_features', content: {'poll': 2}, senderId: UserId(anna), stateKey: ''));
    await t.tap(find.byTooltip('Attach a file'));
    await settle(t);
    expect(find.text('Poll'), findsOneWidget);
    expect(find.text('Location'), findsNothing);
    await close(t);
  });

  test('Nur was sich weitergeben lässt, wird weitergeleitet', () {
    final r = rooms[0];
    Event of(Map<String, Object?> content) => Event(
        content: content,
        type: EventTypes.Message,
        eventId: EventId(r'$x'),
        senderId: UserId(anna),
        status: EventStatus.synced,
        originServerTs: DateTime(2026),
        room: r);
    expect(canForward(of({'msgtype': 'm.text', 'body': 'Hallo'})), isTrue);
    expect(canForward(of({'msgtype': 'm.image', 'body': 'a.png', 'url': 'mxc://example.org/a'})), isTrue);
    expect(canForward(of({'msgtype': 'm.location', 'body': 'Hier', 'geo_uri': 'geo:1,2'})), isFalse);
    expect(canForward(of({})), isFalse);
    expect(r.network?.id, 'whatsapp');
  });
}

class _Room extends Room {
  _Room(String id, Client client)
      : super(id: RoomId(id), client: client, summary: RoomSummary.fromJson({'m.joined_member_count': 4, 'm.invited_member_count': 0}));
  final sent = <Map<String, dynamic>>[];
  final calls = <String>[];
  @override
  bool get canSendDefaultMessages => true;
  @override
  Future<EventId?> sendEvent(Map<String, dynamic> content,
      {String type = EventTypes.Message,
      String? txid,
      Event? inReplyTo,
      EventId? editEventId,
      EventId? threadRootEventId,
      EventId? threadLastEventId,
      bool displayPendingEvent = true}) async {
    sent.add(content);
    return EventId('\$${sent.length}');
  }

  @override
  Future<void> setLowPriority(bool on) async => calls.add('archive $on');
  final typing = <bool>[], read = <String>[];
  final files = <(MatrixFile, Event?, Map<String, dynamic>?)>[];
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
    files.add((file, inReplyTo, extraContent));
    return EventId(r'$datei');
  }

  bool offline = false;
  @override
  Future<void> setTyping(bool isTyping, {int? timeout}) async => typing.add(isTyping);
  @override
  Future<void> setReadMarker(EventId? eventId, {String? mRead, bool? public}) async {
    if (offline) throw StateError('offline');
    read.add('$eventId');
  }

  @override
  Future<void> markUnread(bool unread) async =>
      roomAccountData['m.marked_unread'] = BasicEvent(type: 'm.marked_unread', content: {'unread': unread});
  @override
  Future<Event?> getEventById(EventId eventID) async =>
      offline ? throw StateError('offline') : (client as _Client).db.events[id]?.where((e) => e.eventId == '$eventID').firstOrNull;
  @override
  Future<Timeline> getTimeline(
          {void Function(int index)? onChange,
          void Function(int index)? onRemove,
          void Function(int insertID)? onInsert,
          void Function()? onNewEvent,
          void Function()? onUpdate,
          EventId? eventContextId,
          int? limit = Room.defaultHistoryCount}) =>
      offline && eventContextId != null
          ? Future.error(StateError('offline'))
          : super.getTimeline(
              onChange: onChange,
              onRemove: onRemove,
              onInsert: onInsert,
              onNewEvent: onNewEvent,
              onUpdate: onUpdate,
              eventContextId: eventContextId,
              limit: limit);
}

/// Ein Mikrofon, das eine leere Datei aufnimmt.
class _Recorder extends RecordPlatform {
  final made = <String>[], started = <String>[], gone = <String>[];
  String? _path;
  @override
  Future<void> create(String recorderId) async => made.add(recorderId);
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async => true;
  @override
  Future<bool> isEncoderSupported(String recorderId, AudioEncoder encoder) async => true;
  @override
  Future<void> start(String recorderId, RecordConfig config, {required String path}) async {
    File(_path = path).writeAsBytesSync([1, 2, 3]);
    started.add(recorderId);
  }

  @override
  Future<String?> stop(String recorderId) async => _path;
  @override
  Future<void> cancel(String recorderId) async {}
  @override
  Future<void> dispose(String recorderId) async => gone.add(recorderId);
  @override
  Future<bool> isRecording(String recorderId) async => true;
  @override
  Future<bool> isPaused(String recorderId) async => false;
  @override
  Future<Amplitude> getAmplitude(String recorderId) async => Amplitude(current: -20, max: 0);
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  void setOnConfigChanged(String recorderId, void Function(RecordConfig config)? handler) {}
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

typedef _Delayed = ({String id, Map<String, dynamic> content, DateTime since, int delay});

class _Client extends Client {
  _Client._(this.db, this.delayed)
      : super('test', database: db, httpClient: MockClient((r) => _answer(r, delayed)));
  factory _Client() => _Client._(_Database(), []);
  final _Database db;
  final List<_Delayed> delayed;
  static int _next = 0;

  /// Was vor dem liegt, was auf dem Gerät ist. Ohne Liste ist der Server nicht erreichbar.
  List<Event>? older;
  @override
  Future<GetRoomEventsResponse> getRoomEvents(RoomId roomId, Direction dir,
          {String? from, String? to, int? limit, String? filter}) async =>
      GetRoomEventsResponse(
          chunk: [for (final e in older ?? (throw StateError('offline'))) MatrixEvent.fromJson(e.toJson())], start: from!);

  /// Was zuletzt in den Kontodaten gelandet ist.
  static final saved = <String, String>{};

  static Future<http.Response> _answer(http.Request r, List<_Delayed> delayed) async {
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
    final path = r.url.path;
    if (r.url.queryParameters['org.matrix.msc4140.delay'] case final delay?) {
      delayed.add((
        id: 'd${_next++}',
        content: jsonDecode(r.body) as Map<String, dynamic>,
        since: DateTime.now(),
        delay: int.parse(delay)
      ));
      return json({'delay_id': delayed.last.id});
    }
    if (path.contains('/account_data/') && r.method == 'PUT') {
      saved[path.split('/').last] = r.body;
      return json({});
    }
    if (path.contains('delayed_events')) {
      if (r.method == 'POST') {
        final id = path.split('/').last;
        delayed.removeWhere((d) => path.contains(d.id) || r.body.contains(d.id) || d.id == id);
        return json({});
      }
      final list = [
        for (final d in delayed)
          {
            'delay_id': d.id,
            'room_id': '!0:example.org',
            'type': 'm.room.message',
            'delay': d.delay,
            'running_since': d.since.millisecondsSinceEpoch,
            'content': d.content,
          }
      ];
      return json({'delayed_events': list, 'scheduled': list});
    }
    return json({'errcode': 'M_NOT_FOUND', 'error': 'nein'}, 404);
  }

  @override
  Future<EventContext> getEventContext(RoomId roomId, EventId eventId, {int? limit, String? filter}) async {
    final all = db.events['$roomId'] ?? const <Event>[], at = all.indexWhere((e) => e.eventId == '$eventId');
    if (at < 0) throw StateError('unknown');
    List<MatrixEvent> raw(Iterable<Event> events) => [for (final e in events) MatrixEvent.fromJson(e.toJson())];
    return EventContext(
        event: raw([all[at]]).single,
        eventsAfter: raw(all.take(at).toList().reversed.take(5)),
        eventsBefore: raw(all.skip(at + 1).take(5)));
  }
}

class _Database extends Fake implements DatabaseApi {
  @override
  int get maxFileSize => 1 << 20;
  @override
  Future<Uint8List?> getFile(Uri mxcUri) async => files[mxcUri] ?? Uint8List(3);
  final files = <Uri, Uint8List>{};
  final events = <String, List<Event>>{};
  @override
  Future<List<Event>> getEventList(Room room, {int start = 0, bool onlySending = false, int? limit}) async =>
      (events[room.id] ?? const []).skip(start).take(limit ?? 30).toList();
  @override
  Future<List<EventId>> getEventIdList(Room room, {int start = 0, bool includeSending = false, int? limit}) async =>
      [for (final e in events[room.id] ?? const <Event>[]) if (e.status.isSynced) EventId('${e.eventId}')];
  @override
  Future<void> storeFile(Uri mxcUri, Uint8List bytes, int time) async => files[mxcUri] = bytes;
  @override
  Future<void> transaction(Future<void> Function() action) => action();
  @override
  Future<User?> getUser(UserId userId, Room room) async => null;
  @override
  Future<List<User>> getUsers(Room room) async => [];
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(List<String> events, Room room) async => [];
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

/// Steht für den Speicher des Geräts und merkt sich, was gespeichert und geöffnet wurde.
class _Disk {
  _Disk(WidgetTester t) {
    const channel = MethodChannel('a11chats/device');
    final m = t.binding.defaultBinaryMessenger;
    addTearDown(() => m.setMockMethodCallHandler(channel, null));
    m.setMockMethodCallHandler(channel, (c) async {
      final a = c.arguments is Map ? c.arguments as Map : const {};
      switch (c.method) {
        case 'saveFile':
          names.add(a['name'] as String);
          if (cancel) return null;
          final uri = 'content://saved/${names.length}';
          files.add(uri);
          if (a['keep'] as bool) kept.add(uri);
          return uri;
        case 'fileExists':
          return files.contains(a['uri']);
        case 'openFile':
          if (!files.contains(a['uri'])) return 'gone';
          opened.add(a['uri'] as String);
          return noApp ? 'noApp' : 'opened';
      }
      return null;
    });
  }
  final names = <String>[], kept = <String>[], opened = <String>[];
  final files = <String>{};
  bool cancel = false, noApp = false;
}
