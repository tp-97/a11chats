import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'chats/chats_page.dart';
import 'core/account.dart';
import 'core/device.dart';
import 'core/updates.dart';
import 'core/web_version.dart';
import 'motion.dart';
import 'networks_page.dart';
import 'parts.dart';
import 'permissions_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'core/i18n.dart';

class Home extends StatefulWidget {
  const Home({super.key, required this.account, required this.theme});
  final AccountService account;
  final ThemeSettings theme;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int _tab = 0;
  late final List<StreamSubscription<void>> _incoming;
  late final _api = widget.account.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Wer über eine Benachrichtigung oder das Teilen kommt, landet danach bei den Chats.
    _incoming = [
      Device.instance.opened.listen((_) => _show(0)),
      Device.instance.shared.listen((_) => _show(0)),
      Device.instance.chats.listen((_) => _backTo(0)),
      Device.instance.networks.listen((_) => _backTo(1)),
    ];
    _prepare();
    Updates.instance.start();
    if (kIsWeb) {
      WebVersion.instance.start();
      widget.account.serverUpdate.addListener(_serverUpdated);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? PermissionsPage.showOnce(context, widget.account.connection?.settled) : null);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _later?.cancel();
    if (kIsWeb) widget.account.serverUpdate.removeListener(_serverUpdated);
    for (final s in _incoming) {
      s.cancel();
    }
    super.dispose();
  }

  /// Der Hintergrunddienst hält die App am Leben, auch wenn sie geschlossen wurde.
  /// Beim nächsten Öffnen soll sie trotzdem mit den Chats beginnen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) _show(0);
    if (state == AppLifecycleState.resumed) _prepare();
  }

  /// Mit dem Server ist auch die Web-App neu.
  void _serverUpdated() => widget.account.serverUpdate.finished ? WebVersion.instance.check().ignore() : null;

  Timer? _later;

  /// Fragt nach dem Stand der Sicherung und liest in Ruhe alte Nachrichten für die Suche ein.
  void _prepare() {
    widget.account.backup.load().ignore();
    _later?.cancel();
    // Zuerst sollen neue Nachrichten ankommen.
    _later = Timer(const Duration(seconds: 20), () => widget.account.history.build(_mayPrepare).ignore());
  }

  /// Nur solange die App vorn ist und nicht über mobile Daten.
  Future<bool> _mayPrepare() async =>
      mounted &&
      const {null, AppLifecycleState.resumed}.contains(WidgetsBinding.instance.lifecycleState) &&
      !await Device.instance.metered();

  /// Schließt alles, was über den Tabs liegt.
  void _backTo(int tab) {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    _show(tab);
  }

  void _show(int tab) => mounted && tab != _tab ? setState(() => _tab = tab) : null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.theme, builder: (c, _) => _page(c));

  Widget _page(BuildContext context) {
    final items = [
      (Icons.forum_outlined, Icons.forum, tr('Chats')),
      (Icons.hub_outlined, Icons.hub, tr('Networks')),
      (Icons.tune_outlined, Icons.tune, tr('Settings')),
    ];
    final menu = PopupMenuButton<int>(
        tooltip: tr('Menu'),
        icon: const Icon(Icons.menu),
        position: PopupMenuPosition.under,
        onSelected: _show,
        itemBuilder: (context) => [
              for (final (i, (icon, active, label)) in items.indexed)
                PopupMenuItem(value: i, child: _entry(context, i == _tab ? active : icon, label, i == _tab)),
            ]);
    Widget pages([Widget? menu]) => Entrance(page: _tab, child: IndexedStack(index: _tab, children: [
      ChatsPage(account: widget.account, theme: widget.theme, onOpenNetworks: () => _show(1), active: _tab == 0, menu: menu),
      NetworksPage(
          api: _api,
          onLogout: widget.account.logout,
          chatsLeft: (id, accounts) => chatsWithout(widget.account.client.rooms, id, accounts),
          changes: widget.account.client.onSync.stream,
          imports: widget.account.imports,
          health: widget.account.health,
          active: _tab == 1,
          menu: menu),
      SettingsPage(account: widget.account, theme: widget.theme, menu: menu),
    ]));
    final parts = DesignParts.of(context);
    final layout = LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 760) {
        final rail = NavigationRail(
              selectedIndex: _tab,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: _show,
              destinations: [
                for (final (icon, active, label) in items)
                  NavigationRailDestination(icon: Icon(icon), selectedIcon: Icon(active), label: Text(label)),
              ]);
        return Scaffold(
            body: Row(children: [
          if (parts.floating)
            Padding(padding: const EdgeInsets.fromLTRB(12, 12, 4, 12), child: Hovering(color: parts.navigation, child: rail))
          else ...[
            rail,
            const VerticalDivider(width: 1),
          ],
          Expanded(child: pages()),
        ]));
      }
      if (widget.theme.menu) return Scaffold(body: pages(menu));
      final bar = NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _show,
          destinations: [
            for (final (icon, active, label) in items)
              NavigationDestination(icon: Icon(icon), selectedIcon: Icon(active), label: label),
          ]);
      return Scaffold(
          // Schwebt die Leiste, laufen die Listen dahinter weiter und bekommen ihre Höhe als Rand.
          extendBody: parts.floating,
          body: pages(),
          bottomNavigationBar: parts.floating
              ? SafeArea(
                  minimum: const EdgeInsets.only(bottom: 14),
                  child: Center(
                      heightFactor: 1,
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 312),
                          child: Hovering(
                              radius: 31,
                              color: parts.navigation,
                              child: MediaQuery.removePadding(
                                  context: context, removeTop: true, removeBottom: true, child: bar)))))
              : parts.stream
                  ? DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                          border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
                      child: bar)
                  : bar);
    });
    // Zurück führt erst zu den Chats und verlässt die App nur von dort.
    return PopScope(canPop: _tab == 0, onPopInvokedWithResult: (popped, _) => popped ? null : _show(0), child: layout);
  }

  Widget _entry(BuildContext context, IconData icon, String label, bool selected) {
    final s = Theme.of(context).colorScheme;
    return Semantics(
        selected: selected,
        child: Row(spacing: 12, children: [
          Icon(icon, color: selected ? s.primary : s.onSurfaceVariant),
          Flexible(child: Text(label, style: selected ? TextStyle(color: s.primary) : null)),
        ]));
  }
}
