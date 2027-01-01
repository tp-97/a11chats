import 'package:a11chats/core/account.dart';
import 'package:a11chats/core/device.dart';
import 'package:a11chats/home.dart';
import 'package:a11chats/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Device, Visibility;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(initializeDateFormatting);

  for (final (name, size) in [('Handy', const Size(400, 800)), ('Breit', const Size(1200, 800))]) {
    testWidgets('$name: Zurück führt zu den Chats, erst von dort aus der App', (t) async {
      SharedPreferences.setMockInitialValues({'permissionsSeen': true});
      final prefs = await SharedPreferences.getInstance();
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var left = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.pop') left++;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final client = _Client(_Database())
        ..userID = UserId('@me:example.org')
        ..homeserver = Uri.parse('https://example.org')
        ..accessToken = 'token';
      final account = AccountService(client, prefs);
      await t.pumpWidget(MaterialApp(home: Home(account: account, theme: ThemeSettings(prefs, client))));
      await t.pump();
      int tab() => t.widget<IndexedStack>(find.byType(IndexedStack).first).index!;
      expect(tab(), 0);

      for (final (i, icon) in [(1, Icons.hub_outlined), (2, Icons.tune_outlined)]) {
        await t.tap(find.byIcon(icon).last);
        await t.pump();
        expect(tab(), i);
        await t.binding.handlePopRoute();
        await t.pump();
        expect((tab(), left), (0, 0));
      }

      await t.tap(find.byIcon(Icons.tune_outlined).last);
      await t.pump();
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
          AppLifecycleState.detached, AppLifecycleState.resumed]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await t.pump();
      expect(tab(), 0, reason: 'nach dem Schließen beginnt die App wieder bei den Chats');

      await t.tap(find.byIcon(Icons.tune_outlined).last);
      await t.pump();
      Device.instance.openChat('!x:example.org');
      await t.pump();
      expect(tab(), 0, reason: 'hinter einem Chat aus einer Benachrichtigung liegt die Chatliste');

      await t.tap(find.byIcon(Icons.tune_outlined).last);
      await t.pump();
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(builder: (_) => const Text('Chat'))).ignore();
      nav.push(MaterialPageRoute<void>(builder: (_) => const Text('Bild'))).ignore();
      await t.pump(const Duration(seconds: 1));
      Device.instance.showChats();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect((tab(), nav.canPop()), (0, false), reason: 'nach dem Weiterleiten an mehrere liegt nichts mehr über der Liste');

      await t.binding.handlePopRoute();
      expect(left, 1);

      await t.pumpWidget(const SizedBox());
      account.imports.dispose();
      await t.pump(const Duration(minutes: 1));
    });
  }

  testWidgets('Statt der Leiste unten gibt es auf Wunsch ein Menü oben rechts', (t) async {
    SharedPreferences.setMockInitialValues({'permissionsSeen': true});
    final prefs = await SharedPreferences.getInstance();
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final client = _Client(_Database())
      ..userID = UserId('@me:example.org')
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    final account = AccountService(client, prefs);
    final theme = ThemeSettings(prefs);
    await t.pumpWidget(MaterialApp(home: Home(account: account, theme: theme)));
    await t.pump();
    int tab() => t.widget<IndexedStack>(find.byType(IndexedStack).first).index!;
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byIcon(Icons.menu), findsNothing);

    await t.tap(find.byIcon(Icons.tune_outlined).last);
    await t.pump();
    await t.tap(find.text('Appearance'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Menu at the top right'), 200, scrollable: find.byType(Scrollable).last);
    await t.ensureVisible(find.text('Menu at the top right'));
    await t.pumpAndSettle();
    await t.tap(find.text('Menu at the top right'));
    await t.pumpAndSettle();
    expect(prefs.getBool('menu'), true);
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(NavigationBar), findsNothing);
    expect(tab(), 2, reason: 'das Umstellen wechselt nicht die Seite');

    for (final (i, label) in [(0, 'Chats'), (1, 'Networks'), (2, 'Settings')]) {
      await t.tap(find.byIcon(Icons.menu));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.descendant(of: find.byType(PopupMenuItem<int>), matching: find.text(label)));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(tab(), i);
    }
    await t.binding.handlePopRoute();
    await t.pump();
    expect(tab(), 0);

    // Breit steht die Navigation weiter an der Seite.
    t.view.physicalSize = const Size(1200, 800);
    await t.pump();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byIcon(Icons.menu), findsNothing);

    await t.pumpWidget(const SizedBox());
    account.imports.dispose();
    await t.pump(const Duration(minutes: 1));
  });

  testWidgets('In der Darstellung lässt sich das Theme wechseln und bleibt gespeichert', (t) async {
    SharedPreferences.setMockInitialValues({'permissionsSeen': true});
    final prefs = await SharedPreferences.getInstance();
    t.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final client = _Client(_Database())
      ..userID = UserId('@me:example.org')
      ..homeserver = Uri.parse('https://example.org')
      ..accessToken = 'token';
    final account = AccountService(client, prefs);
    final theme = ThemeSettings(prefs);
    await t.pumpWidget(ListenableBuilder(
        listenable: theme,
        builder: (_, _) => MaterialApp(theme: theme.theme(Brightness.light), home: Home(account: account, theme: theme))));
    await t.pump();
    await t.tap(find.byIcon(Icons.tune_outlined).last);
    await t.pump();
    await t.tap(find.text('Appearance'));
    await t.pumpAndSettle();
    final handle = t.ensureSemantics();
    expect(t.getSemantics(find.widgetWithText(ChoiceChip, 'Standard')), isSemantics(isButton: true, isSelected: true));

    await t.tap(find.text('Material 3 Expressive'));
    await t.pumpAndSettle();
    expect(theme.design, 'expressive');
    expect(prefs.getString('design'), 'expressive');
    expect(t.getSemantics(find.widgetWithText(ChoiceChip, 'Material 3 Expressive')), isSemantics(isButton: true, isSelected: true));
    expect(t.getSemantics(find.widgetWithText(ChoiceChip, 'Standard')), isSemantics(isButton: true, isSelected: false));
    handle.dispose();

    await t.pumpWidget(const SizedBox());
    account.imports.dispose();
    await t.pump(const Duration(minutes: 1));
  });
}

class _Client extends Client {
  _Client(DatabaseApi database) : super('test', database: database);
}

class _Database extends Fake implements DatabaseApi {}
