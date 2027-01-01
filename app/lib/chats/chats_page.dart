import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../core/call.dart';
import '../core/account.dart';
import '../core/accounts.dart';
import '../core/device.dart';
import '../core/format.dart';
import '../core/fuzzy.dart';
import '../core/imports.dart';
import '../core/networks.dart';
import '../core/quiet_unread.dart';
import '../core/reactions.dart';
import '../core/search.dart';
import '../core/shortcuts.dart';
import '../motion.dart';
import '../parts.dart';
import '../sheet.dart';
import '../theme.dart';
import '../update_page.dart';
import 'avatar.dart';
import 'avatar_preview.dart';
import 'chat_actions.dart';
import 'chat_page.dart';
import 'dialogs.dart';
import 'forward_page.dart';
import 'new_chat_page.dart';
import 'search_view.dart';
import 'share_page.dart';
import 'swipe.dart';
import '../core/i18n.dart';

/// Auswahl und Reihenfolge der Chatliste, getrennt von der Anzeige. Netzwerke, einzelne
/// Konten darin und Labels ergänzen sich untereinander, alles andere schränkt weiter ein.
List<Room> filterRooms(Iterable<Room> rooms,
    {Set<String> filters = const {}, String query = '', Set<String> snoozed = const {}, bool Function(Room)? unread}) {
  final find = Fuzzy(query);
  final score = <String, int>{};
  Set<String> named(String kind) => {for (final f in filters) if (f.startsWith(kind)) f.substring(kind.length)};
  final nets = named('net:'), labels = named('label:');
  final archive = filters.contains('archive'), later = filters.contains('snoozed');
  final list = rooms.where((r) {
    if (r.membership != Membership.join || r.isSpace || r.isBridgeControl) return false;
    if (archive || later) {
      if (!(archive && r.archived || later && snoozed.contains(r.id))) return false;
    } else if (find.isEmpty && (r.archived || snoozed.contains(r.id))) {
      return false;
    }
    if (filters.contains('unread') && !(unread?.call(r) ?? r.isUnread) || filters.contains('groups') && !r.isGroup) return false;
    if (nets.isNotEmpty) {
      final net = r.network?.id;
      if (!nets.contains(net) && !nets.contains('$net/${r.login}')) return false;
    }
    if (labels.isNotEmpty && !r.labels.any(labels.contains)) return false;
    if (find.isEmpty) return true;
    final n = find.score(r.title);
    if (n != null) score[r.id] = n;
    return n != null;
  }).toList();
  list.sort((a, b) {
    final d = (score[a.id] ?? 0).compareTo(score[b.id] ?? 0);
    if (d != 0) return d;
    if (a.isFavourite != b.isFavourite) return a.isFavourite ? -1 : 1;
    return b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime);
  });
  return list;
}

/// Fasst Chats derselben Person zu einer Zeile zusammen, der aktuellste steht vorn.
List<List<Room>> groupPeople(List<Room> shown, Iterable<Room> all, List<String> Function(String id) personOf) {
  final byId = {for (final r in all) r.id.toString(): r};
  final seen = <String>{};
  final out = <List<Room>>[];
  for (final r in shown) {
    if (seen.contains(r.id)) continue;
    final group = [
      for (final id in personOf(r.id))
        if (byId[id] case final x? when x.membership == Membership.join) x,
    ]..sort((a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime));
    if (group.isEmpty) group.add(r);
    seen.addAll([for (final g in group) g.id]);
    out.add(group);
  }
  return out;
}

class ChatsPage extends StatefulWidget {
  const ChatsPage(
      {super.key, required this.account, required this.theme, required this.onOpenNetworks, this.active = true, this.menu});
  final AccountService account;
  final ThemeSettings theme;
  final VoidCallback onOpenNetworks;

  /// Liegt gerade kein anderer Tab darüber? Nur dann gelten die Tastenkürzel.
  final bool active;

  /// Steht neben der Suche, wenn es unten keine Leiste gibt.
  final Widget? menu;
  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> with WidgetsBindingObserver {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final StreamSubscription<SyncUpdate> _sync;
  final _on = <String>{};
  Kind _kind = Kind.any;
  DateTimeRange? _range;
  String? _selected;
  Event? _focus;
  bool _wide = false;

  /// Mit der Tastatur geöffnet, dann geht es dort gleich mit dem Schreiben weiter.
  bool _write = false;

  /// Ausgewählte Chats, bei zusammengefassten der vorderste. Leer heißt: keine Auswahl.
  final _marked = <String>{};

  /// Die Liste, wie sie zuletzt zu sehen war.
  List<List<Room>> _order = const [];
  ModalRoute<Object?>? _route;
  final _filterRow = GlobalKey();
  late final StreamSubscription<String> _opened;
  late final StreamSubscription<void> _shared;

  Client get _client => widget.account.client;
  late final _health = widget.account.health;
  late final _backup = widget.account.backup;
  late final _reactions = LastReactions(_client);
  late final _unread = QuietUnread(_client);
  late final _watched = Listenable.merge([widget.account.store, widget.account.drafts, _health, _backup, _reactions, _unread]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
    _sync = _client.onSync.stream.listen((_) => mounted ? setState(() {}) : null);
    _watched.addListener(_changed);
    _opened = Device.instance.opened.listen(_openId);
    _shared = Device.instance.shared.listen((_) => _receive());
    _receive();
    Device.instance.initialRoom().then((id) => id == null ? null : _openId(id)).ignore();
  }

  void _changed() => mounted ? setState(() {}) : null;

  bool _keyboard = false;

  /// Zurück schließt unter Android zuerst nur die Tastatur. Der Cursor bliebe sonst in der Suche stehen.
  @override
  void didChangeMetrics() {
    final open = View.of(context).viewInsets.bottom > 0;
    if (_keyboard && !open) _searchFocus.unfocus();
    _keyboard = open;
  }

  bool get _searching => _search.text.trim().length > 1 || _range != null || _kind != Kind.any;

  void _endSearch() {
    _searchFocus.unfocus();
    setState(() {
      _search.clear();
      _kind = Kind.any;
      _range = null;
    });
  }

  Future<void> _openId(String id) async {
    // Ein neuer Chat erscheint erst mit der nächsten Synchronisierung.
    for (var i = 0; i < 40 && _client.getRoomById(RoomId(id)) == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final room = _client.getRoomById(RoomId(id));
    if (room == null || !mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    _open(_person(room));
  }

  /// Nimmt an, was eine andere App geteilt hat. Ohne gewählten Chat kommt zuerst die Auswahl.
  Future<void> _receive() async {
    final shared = await Device.instance.takeShared();
    if (shared == null) return;
    await _client.roomsLoading;
    if (!mounted) return;
    void say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    if (shared.text.isEmpty && shared.files.isEmpty) return say(tr('This can\'t be shared with A11Chats.'));
    final nav = Navigator.of(context)..popUntil((r) => r.isFirst);
    final types = {for (final f in shared.files) f.type};
    final chosen = switch (shared.room) { final id? => _client.getRoomById(RoomId(id)), null => null };
    final fits = chosen != null && chosen.canSendDefaultMessages && types.every(chosen.canSendType);
    if (chosen != null && !fits) say(tr('That can\'t be sent to {0}. Please choose another chat.', [chosen.title]));
    final rooms = fits
        ? [chosen]
        : await nav.push<List<Room>>(MaterialPageRoute(
            builder: (_) => ForwardPage(client: _client, types: types, hint: tr('Share with …'), next: true)));
    if (rooms == null || !mounted) return;
    final sent = await nav.push<bool>(MaterialPageRoute(builder: (_) => SharePage(outbox: widget.account.outbox, shared: shared, rooms: rooms)));
    if (sent == true && rooms.length == 1 && mounted) _open(_person(rooms.single));
  }

  List<Room> _person(Room r) => groupPeople([r], _client.rooms, widget.account.store.personOf).first;

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    _watched.removeListener(_changed);
    _reactions.dispose();
    _unread.dispose();
    _opened.cancel();
    _shared.cancel();
    _sync.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _open(List<Room> rooms, {Event? focus, bool write = false}) {
    // Das Feld selbst, nicht die Seite. Sonst merkt sie es sich und springt nach dem Chat wieder hinein.
    FocusManager.instance.primaryFocus?.unfocus();
    if (_wide) {
      setState(() => (_selected = rooms.first.id, _focus = focus, _write = write));
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ChatPage(rooms: rooms, account: widget.account, theme: widget.theme, focus: focus)));
    }
  }

  bool _onKey(KeyEvent e) {
    if (!mounted || !widget.active || !(_route?.isCurrent ?? true)) return false;
    final key = shortcutOf(e);
    final room = _wide && _selected != null ? _client.getRoomById(RoomId(_selected!)) : null;
    switch (key) {
      case Shortcut.search:
        setState(_marked.clear);
        // Nach einer Auswahl ist das Feld erst im nächsten Bild wieder da.
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _searchFocus.requestFocus() : null);
      case Shortcut.previous || Shortcut.next when _wide && _order.isNotEmpty:
        final at = _order.indexWhere((p) => p.any((r) => r.id == _selected));
        final to = at < 0 ? 0 : (at + (key == Shortcut.next ? 1 : -1)).clamp(0, _order.length - 1);
        if (to != at) _open(_order[to], write: true);
      case Shortcut.archive when room != null:
        _do(() => room.setLowPriority(!room.archived));
      case Shortcut.read when room != null:
        _do(() => _toggleRead(room));
      case Shortcut.mute when room != null:
        _do(() => toggleMute(room));
      case Shortcut.create:
        _newChat();
      case Shortcut.help:
        showShortcuts(context);
      case Shortcut.close when _marked.isNotEmpty:
        setState(_marked.clear);
      case Shortcut.close when _searchFocus.hasFocus && _search.text.isNotEmpty:
        setState(_search.clear);
      default:
        return false;
    }
    return true;
  }

  Future<void> _toggleRead(Room r) => toggleRead(r, unread: _unread.has(r));

  void _mark(Room r) => setState(() => _marked.remove(r.id) ? null : _marked.add(r.id));

  /// Alle Chats hinter der Auswahl, auch die mit zusammengefassten.
  List<Room> _chosen() => [
        for (final id in _marked)
          if (_client.getRoomById(RoomId(id)) case final r?) ..._person(r),
      ];

  /// Führt [action] für jeden aus, der sie noch braucht. Die Auswahl endet damit.
  Future<void> _forMarked(Iterable<Room> rooms, Future<void> Function(Room) action) {
    final list = [...rooms];
    setState(_marked.clear);
    return _do(() async {
      for (final r in list) {
        await action(r);
      }
    });
  }

  /// Steht während einer Auswahl an der Stelle der Suche.
  Widget _markBar(BuildContext context) {
    final chosen = _chosen();
    final unread = chosen.any(_unread.has), open = chosen.any((r) => !r.archived), loud = chosen.any((r) => !r.muted);
    Widget button(IconData i, String label, VoidCallback f) => IconButton(tooltip: label, icon: Icon(i), onPressed: f);
    return SizedBox(
        height: 66,
        child: Row(children: [
          const SizedBox(width: 8),
          button(Icons.close, tr('End selection'), () => setState(_marked.clear)),
          Expanded(
              child: Text(tr('{0} selected', [_marked.length]),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium)),
          button(Icons.select_all, tr('Select all'), () => setState(() => _marked.addAll([for (final p in _order) p.first.id]))),
          button(
              unread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined,
              unread ? tr('Mark as read') : tr('Mark as unread'),
              // Ungelesen wird bei zusammengefassten Chats nur der vorderste.
              () => _forMarked(
                  unread ? chosen.where(_unread.has) : [for (final id in _marked) ?_client.getRoomById(RoomId(id))],
                  (r) => toggleRead(r, unread: unread))),
          button(loud ? Icons.notifications_off_outlined : Icons.notifications_outlined, loud ? tr('Mute') : tr('Unmute'),
              () => _forMarked(chosen.where((r) => r.muted != loud), toggleMute)),
          button(open ? Icons.archive_outlined : Icons.unarchive_outlined, open ? tr('Archive') : tr('Unarchive'),
              () => _forMarked(chosen.where((r) => r.archived != open), (r) => r.setLowPriority(open))),
          const SizedBox(width: 8),
        ]));
  }

  Future<void> _newChat() async {
    final id = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => NewChatPage(account: widget.account)));
    if (id != null && mounted) await _openId(id);
  }

  Future<void> _do(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e is ApiException ? e.message : tr('That didn\'t work. Please try again.'))));
      }
    }
    if (mounted) setState(() {});
  }

  /// Ein Tipp aufs Profilbild zeigt es größer, mit dem Wichtigsten zum Chat.
  Future<void> _preview(List<Room> person) {
    final r = person.first, main = widget.account.store.mainOf(r);
    return showPreview(context,
        account: widget.account,
        theme: widget.theme,
        name: main.title,
        avatar: main.avatar,
        network: r.network,
        rooms: person,
        contact: r.isDirectChat ? widget.account.contacts.forRoom(r) : Future.value(),
        onMessage: () async => _open(person, write: true),
        onFound: (e) => _open(person, focus: e),
        run: _do);
  }

  Future<void> _menu(Room r) => showSheet<void>(context,
        isScrollControlled: true,
        builder: (c) {
          final snoozed = widget.account.store.isSnoozed(r.id), unread = _unread.has(r);
          Widget item(IconData i, String t, Future<void> Function() f) => ListTile(
              leading: Icon(i),
              title: Text(t),
              onTap: () {
                Navigator.pop(c);
                _do(f);
              });
          return SafeArea(
              child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            item(Icons.push_pin_outlined, r.isFavourite ? tr('Unpin') : tr('Pin'),
                () => r.setFavourite(!r.isFavourite)),
            item(unread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined,
                unread ? tr('Mark as read') : tr('Mark as unread'), () => toggleRead(r, unread: unread)),
            r.isGroup
                ? item(describeNotify(notifyOf(widget.account, r)).$1, tr('Notifications'),
                    () => chooseNotify(context, widget.account, r))
                : item(r.muted ? Icons.notifications_outlined : Icons.notifications_off_outlined,
                    r.muted ? tr('Unmute') : tr('Mute'), () => toggleMute(r)),
            item(Icons.snooze, snoozed ? tr('Bring back now') : tr('Snooze'), () => snoozeChat(context, widget.account, r)),
            item(r.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                r.archived ? tr('Unarchive') : tr('Archive'), () => r.setLowPriority(!r.archived)),
            item(Icons.sell_outlined, tr('Edit labels'), () => editLabels(context, r)),
            if (r.isDirectChat) item(Icons.merge, tr('Merge with another chat'), () => mergeChat(context, widget.account, r)),
            if (widget.account.store.personOf(r.id).length > 1)
              item(Icons.call_split, tr('Split merged chats'), () => widget.account.store.splitPerson(r.id)),
            item(Icons.checklist, tr('Select several'), () async => _mark(_person(r).first)),
          ])));
        },
      );

  @override
  Widget build(BuildContext context) {
    // Geht die Tastatur auf, ändert sich in jedem Bild nur die Höhe. Dieselbe
    // Liste wird dann neu angeordnet, aber nicht neu gefiltert und aufgebaut.
    final lists = <bool, Widget>{};
    final layout = LayoutBuilder(builder: (context, box) {
        final wide = _wide = box.maxWidth >= 760;
        final list = lists[wide] ??= _list(wide);
        if (!wide) return list;
        final room = _selected == null ? null : _client.getRoomById(RoomId(_selected!));
        return Row(children: [
          SizedBox(width: 380, child: list),
          if (!DesignParts.of(context).floating) const VerticalDivider(width: 1),
          Expanded(
              child: room == null
                  ? Center(child: Text(tr('Select a chat on the left.')))
                  : ChatPage(
                      key: ValueKey('${room.id}${_focus?.eventId}'),
                      rooms: _person(room),
                      account: widget.account,
                      theme: widget.theme,
                      focus: _focus,
                      active: widget.active,
                      write: _write,
                      embedded: true)),
        ]);
      });
    // Zurück beendet erst die Auswahl, dann die Suche. Unter einem anderen Tab bleibt beides stehen.
    return ListenableBuilder(
        listenable: _searchFocus,
        child: layout,
        builder: (_, child) {
          final search = _searching || _search.text.isNotEmpty || _searchFocus.hasFocus;
          return PopScope(
              canPop: !widget.active || _marked.isEmpty && !search,
              onPopInvokedWithResult: (popped, _) {
                if (popped || !widget.active) return;
                if (_marked.isNotEmpty) {
                  setState(_marked.clear);
                } else if (search) {
                  _endSearch();
                }
              },
              child: child!);
        });
  }

  Widget _list(bool wide) {
    final t = Theme.of(context);
    final all = _client.rooms;
    final now = DateTime.now();
    final snoozed = {
      for (final MapEntry(:key, :value) in widget.account.store.snoozed.entries)
        if (value.isAfter(now)) key
    };
    final active = filterRooms(all, snoozed: snoozed);
    final query = _search.text.trim();
    final searching = _searching;
    final shown = groupPeople(
        _on.isEmpty && query.isEmpty ? active : filterRooms(all, filters: _on, query: query, snoozed: snoozed, unread: _unread.has),
        all,
        widget.account.store.personOf);
    _order = shown;
    final archived = filterRooms(all, filters: {'archive'}).length;
    final later = filterRooms(all, filters: {'snoozed'}, snoozed: snoozed).length;
    // Gibt es in einem Netzwerk mehrere Konten, lässt sich jedes für sich wählen.
    final nets = <String, String>{};
    for (final r in active) {
      final n = r.network, own = r.accountName;
      if (n == null) continue;
      if (own == null || _on.contains('net:${n.id}')) nets['net:${n.id}'] = n.name;
      if (own != null) nets['net:${n.id}/${r.login}'] = '${n.name} ${shortAccount(own)}';
    }
    final labels = {for (final r in active) ...r.labels}.toList()..sort();
    final chips = <(String, String)>[
      ('unread', tr('Unread')),
      ('groups', tr('Groups')),
      for (final MapEntry(:key, :value) in nets.entries) (key, value),
      for (final l in labels) ('label:$l', l),
      if (later > 0 || _on.contains('snoozed')) ('snoozed', tr('Snoozed ({0})', [later])),
      if (archived > 0 || _on.contains('archive')) ('archive', tr('Archive ({0})', [archived])),
    ];
    final row = <Widget>[
      // Während einer Suche geht es zuerst darum, was gesucht wird.
      if (searching) ...kindChips(_kind, (k) => setState(() => _kind = k)),
      ChoiceChip(
          showCheckmark: false,
          label: Text(tr('All')),
          selected: _on.isEmpty && !searching,
          onSelected: (_) => setState(() {
                _on.clear();
                _kind = Kind.any;
                _range = null;
              })),
      DateChip(range: _range, onChanged: (r) => setState(() => _range = r)),
      for (final (id, label) in chips)
        FilterChip(
            showCheckmark: false,
            label: Text(label),
            selected: _on.contains(id),
            onSelected: (v) => setState(() => v ? _on.add(id) : _on.remove(id))),
    ];
    // Der Schlüssel hält die Zeile seitlich an ihrem Platz, wenn sie zwischen Liste und Suche wechselt.
    final filters = SizedBox(
        key: _filterRow,
        height: 48,
        child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: row.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => Center(child: row[i])));
    final scrolls = !searching && shown.isNotEmpty;
    final parts = DesignParts.of(context), top = parts.topBar;
    final onTop = top == null ? t : onColor(t, top);
    final field = BorderRadius.circular(parts.stream ? 6 : 26);
    return Scaffold(
      floatingActionButton: Padding(
          // Über der schwebenden Navigation. Den Rand des Geräts hält der Knopf schon selbst ein.
          padding: EdgeInsets.only(
              bottom: math.max(0, MediaQuery.paddingOf(context).bottom - MediaQuery.viewPaddingOf(context).bottom)),
          child: FloatingActionButton(
              heroTag: null, tooltip: tr('New chat'), onPressed: _newChat, child: const Icon(Icons.add_comment_outlined))),
      // Der Startfokus liegt auf der Seite. Sonst bekäme ihn das Suchfeld, und im Browser
      // würde ein Tipp darauf mit Bedienhilfen nichts mehr bewirken.
      body: Focus(autofocus: true, child: SafeArea(bottom: false, child: Column(children: [
        _colored(top, onTop, Swap(
            child: _marked.isNotEmpty ? Builder(builder: _markBar) : Padding(
                padding: EdgeInsets.fromLTRB(16, 10, widget.menu == null ? 16 : 0, 8),
                child: Row(spacing: 4, children: [Expanded(child: _hovering(TextField(
                    controller: _search,
                    focusNode: _searchFocus,
                    onChanged: (_) => setState(() {}),
                    onTapOutside: (_) => _searchFocus.unfocus(),
                    decoration: InputDecoration(
                        hintText: tr('Search chats and messages'),
                        isDense: true,
                        filled: true,
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : Appear(
                                scale: 0.5,
                                child: IconButton(
                                    tooltip: tr('Clear search'),
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(_search.clear))),
                        fillColor: top == null
                            ? parts.raised ?? t.colorScheme.surfaceContainerHigh
                            : onTop.colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(borderRadius: field, borderSide: BorderSide.none))))), ?widget.menu])))),
        const UpdateLine(),
        ReloadLine(sending: () => widget.account.outbox.busy),
        _ImportLine(widget.account.imports, onTap: widget.onOpenNetworks),
        FoldList(builder: (list) => Column(children: list), children: [
          for (final key in _health.down)
            _Warning(key: ValueKey(key), _health.describe(key), onTap: widget.onOpenNetworks),
          if (_backup.problem)
            _Warning(
                key: const ValueKey('backup'),
                tr('There is no recent backup of your server.'),
                onTap: () => showText(context, tr('Backup'), '${_backup.summary}\n\n${_backup.advice}')),
          if (widget.account.cryptoProblem case final problem?)
            Padding(
                key: const ValueKey('crypto'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(problem, style: TextStyle(color: t.colorScheme.error))),
        ]),
        if (!scrolls) filters,
        Expanded(
            child: FadeOn(
                value: searching ? 2 : shown.isEmpty ? 1 : 0,
                builder: (fade) => searching
                    ? FadeTransition(opacity: fade, child: SearchView(
                        scope: _on.join(' '),
                        history: widget.account.history,
                        mainOf: widget.account.store.mainOf,
                        query: query,
                        kind: _kind,
                        range: _range,
                        chats: [if (query.length > 1 && _range == null && _kind == Kind.any) for (final (i, p) in shown.indexed) _tile(p, wide, i == 0, i == shown.length - 1)],
                        rooms: _on.isEmpty
                            ? [for (final r in all) if (r.membership == Membership.join && !r.isSpace && !r.isBridgeControl) r]
                            : filterRooms(all, filters: _on, snoozed: snoozed, unread: _unread.has),
                        onOpen: (e) => _open(_person(e.room), focus: e)))
                    : shown.isEmpty
                    ? FadeTransition(opacity: fade, child: _empty(active.isEmpty))
                    : HeaderList(
                        header: filters,
                        shown: fade,
                        keys: [for (final p in shown) _tileKey(p.first)],
                        itemCount: shown.length,
                        itemBuilder: (_, i) => _tile(shown[i], wide, i == 0, i == shown.length - 1)))),
      ]))),
    );
  }

  /// Färbt die Zeile mit der Suche bis unter die Uhr des Geräts.
  Widget _colored(Color? color, ThemeData on, Widget head) => color == null
      ? head
      : AnnotatedRegion<SystemUiOverlayStyle>(
          value: ThemeData.estimateBrightnessForColor(color) == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
                left: 0,
                right: 0,
                top: -MediaQuery.paddingOf(context).top,
                bottom: 0,
                child: ColoredBox(color: color)),
            Theme(data: on, child: head),
          ]));

  Widget _hovering(Widget field) => DesignParts.of(context).floating ? Hovering(radius: 26, child: field) : field;

  Widget _empty(bool none) => Center(
      child: Padding(
          padding: const EdgeInsets.all(32),
          child: none && _client.prevBatch == null
              ? const Busy()
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(none ? tr('No chats yet. Connect a network first.') : tr('No matching chats.'),
                      textAlign: TextAlign.center),
                  if (none) ...[
                    const SizedBox(height: 16),
                    FilledButton(onPressed: widget.onOpenNetworks, child: Text(tr('Connect a network'))),
                  ],
                ])));

  Key _tileKey(Room r) => ValueKey('${r.id}${r.archived}');

  Widget _tile(List<Room> person, bool wide, bool top, bool bottom) {
    final r = person.first, main = widget.account.store.mainOf(r);
    final t = Theme.of(context);
    final s = t.colorScheme;
    final last = r.lastEvent;
    final unread = person.any(_unread.has);
    final count = person.fold(0, (n, x) => n + _unread.of(x));
    final typing = person.any((x) => x.othersTyping);
    final own = last != null && last.senderId == _client.userID;
    final open = wide && person.any((x) => x.id == _selected);
    final marked = _marked.contains(r.id), choosing = _marked.isNotEmpty;
    final reaction = _reactions.of(r);
    // Im offenen Chat steht der Entwurf schon daneben.
    final draft = open ? null : widget.account.drafts.of(person)?.text.replaceAll('\n', ' ');
    final text = typing
        ? tr('typing …')
        : person.any((x) => widget.account.store.obscured.contains(x.id))
            ? tr('Message hidden')
        : draft != null
            ? tr('Draft: {0}', [draft])
        : last == null
            ? ''
        : reaction != null
            ? _reacted(r, reaction, preview(last))
            : '${own ? (Call.of(last) == null ? tr('You: ') : '') : r.isGroup ? '${last.senderFromMemoryOrFallback.calcDisplayname()}: ' : ''}${preview(last)}';
    final number = count > 0 ? QuietUnread.label(count) : null;
    final signs = [
      if (r.isFavourite) Icon(Icons.push_pin, size: 16, color: s.onSurfaceVariant, semanticLabel: tr('pinned')),
      if (r.muted) Icon(Icons.notifications_off_outlined, size: 16, color: s.onSurfaceVariant, semanticLabel: tr('muted'))
      else if (notifyOf(widget.account, r) == Notify.mentions)
        Icon(Icons.alternate_email, size: 16, color: s.onSurfaceVariant, semanticLabel: tr('only mentions')),
    ];
    final parts = DesignParts.of(context), raised = parts.raised;
    final small = widget.theme.dense;
    final face = parts.stream ? (small ? 32.0 : 40.0) : (small ? 42.0 : 52.0);
    final corners = raised == null ? null : parts.floating ? BorderRadius.circular(22) : open || marked ? BorderRadius.circular(30) : groupCorners(first: top, last: bottom);
    return _framed(_tileKey(r), corners, open || marked ? s.secondaryContainer : raised, (key, frame) => Swipe(
      key: key,
      threshold: 0.4,
      direction: choosing ? DismissDirection.none : DismissDirection.horizontal,
      background: _swipe(Alignment.centerLeft, Icons.mark_chat_read_outlined, s.secondaryContainer, corners),
      secondaryBackground: _swipe(Alignment.centerRight, Icons.archive_outlined, s.tertiaryContainer, corners),
      onSwipe: (d) => _do(() => d == DismissDirection.startToEnd ? _toggleRead(r) : r.setLowPriority(!r.archived)),
      child: GestureDetector(
        onSecondaryTap: () => choosing ? _mark(r) : _menu(r),
        child: frame(ListTile(
        selected: open || marked,
        shape: corners == null ? null : RoundedRectangleBorder(borderRadius: corners),
        // In Gruppen färbt schon die Fläche darunter.
        selectedTileColor: corners != null ? Colors.transparent : marked ? s.secondaryContainer : s.surfaceContainerHigh,
        selectedColor: s.onSurface,
        visualDensity: VisualDensity.standard,
        minTileHeight: parts.stream ? (small ? 46 : 58) : (small ? 56 : 72),
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: small || parts.stream ? 0 : 4),
        leading: marked
            ? Emblem(
                size: face,
                color: s.primary,
                onColor: s.onPrimary,
                child: Icon(Icons.check, semanticLabel: tr('selected')))
            : TappableAvatar(
                // Während einer Auswahl zählt der Tipp für die ganze Zeile.
                onTap: choosing ? null : () => _preview(person),
                label: tr('Preview of {0}', [main.title]),
                child: A11Avatar(
                    client: _client, name: main.title, uri: main.avatar, network: main.network, size: face)),
        title: Row(spacing: 6, children: [
          Flexible(
              child: Text(main.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: unread ? FontWeight.w700 : FontWeight.w500))),
          // Zusammengefasste Personen laufen über mehrere Konten.
          if (r.accountName case final own? when person.length == 1)
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 96),
                child: Text(shortAccount(own),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant))),
        ]),
        subtitle: Swap(
            alignment: AlignmentDirectional.centerStart,
            fill: true,
            child: Text(
                key: ValueKey(typing),
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: typing ? s.primary : s.onSurfaceVariant))),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(last == null ? '' : listTime(last.originServerTs),
              style: (unread ? t.textTheme.bodySmallStrong : t.textTheme.bodySmall)
                  ?.copyWith(color: unread ? s.primary : s.onSurfaceVariant)),
          const SizedBox(height: 4),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: signs),
            Unfold(
                axis: Axis.horizontal,
                alignment: AlignmentDirectional.centerStart,
                pop: true,
                child: !unread
                    ? null
                    : Padding(
                        padding: EdgeInsetsDirectional.only(start: signs.isEmpty ? 0 : 4),
                        child: Badge(
                            backgroundColor: s.primary,
                            textColor: s.onPrimary,
                            label: number == null
                                ? null
                                : Swap(slide: const Offset(0, 0.6), child: Text(key: ValueKey(number), number))))),
          ]),
        ]),
        onTap: () => choosing ? _mark(r) : _open(person),
        onLongPress: () => choosing ? _mark(r) : _menu(r),
        )),
      ),
    ));
  }

  /// Gibt der Zeile in Gruppen Abstand, Fläche und Ecken. Ohne [corners] bleibt sie, wie sie ist.
  /// Der Schlüssel gehört immer nach außen, daran erkennt die Liste ihre Zeilen wieder.
  Widget _framed(Key key, BorderRadius? corners, Color? color, Widget Function(Key?, Widget Function(Widget)) build) =>
      corners == null
          ? build(key, DesignParts.of(context).stream ? _ruled : (tile) => tile)
          : DesignParts.of(context).floating
              ? Padding(
                  key: key,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: build(null, (tile) => Morph(color: color!, corners: corners, elevation: 2, child: tile)))
              : Padding(
                  key: key,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
                  child: build(null, (tile) => Morph(color: color!, corners: corners, child: tile)));

  Widget _ruled(Widget tile) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
      child: tile);

  String _reacted(Room r, Event reaction, String text) {
    final key = reactionKey(reaction)!;
    final emoji = key.startsWith('mxc://') ? tr('Custom emoji') : key;
    if (reaction.senderId == _client.userID) return tr('You reacted {0} to: {1}', [emoji, text]);
    if (!r.isGroup) return tr('Reacted {0} to: {1}', [emoji, text]);
    return tr('{0} reacted {1} to: {2}', [reaction.senderFromMemoryOrFallback.calcDisplayname(), emoji, text]);
  }

  Widget _swipe(Alignment a, IconData i, Color c, BorderRadius? corners) =>
      Container(decoration: BoxDecoration(color: c, borderRadius: corners), alignment: a, padding: const EdgeInsets.symmetric(horizontal: 24), child: Icon(i));
}

/// Liste, deren Kopfzeile beim Lesen nach unten mit hinausscrollt und beim
/// Hochscrollen von überall wieder hereinkommt.
///
/// Die Kopfzeile folgt dabei dem Finger. Die Liste behält ihre Höhe, sonst
/// würden sich die Zeilen beim Scrollen zusätzlich verschieben und es ruckelt.
class HeaderList extends StatelessWidget {
  const HeaderList(
      {super.key,
      required this.header,
      required this.itemCount,
      required this.itemBuilder,
      this.keys = const [],
      this.shown = kAlwaysCompleteAnimation});
  final Widget header;

  /// Blendet die Zeilen ein, aber nicht die Kopfzeile.
  final Animation<double> shown;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  /// Schlüssel der Zeilen in ihrer Reihenfolge. Damit wandern Zeilen mit, wenn
  /// ein Chat nach oben rückt, statt alle neu aufgebaut zu werden.
  final List<Key> keys;

  @override
  Widget build(BuildContext context) {
    Map<Key, int>? places;
    return CustomScrollView(slivers: [
      // Deckend, weil die Kopfzeile beim Hochscrollen über den Zeilen liegt.
      SliverFloatingHeader(child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor, child: header)),
      SliverFadeTransition(
          opacity: shown,
          sliver: SliverPadding(
              // Die Höhe einer schwebenden Navigation kommt als Rand dazu.
              padding: EdgeInsets.only(bottom: 88 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverList.builder(
                  findChildIndexCallback: (k) => (places ??= {for (final (i, k) in keys.indexed) k: i})[k],
                  itemCount: itemCount,
                  itemBuilder: itemBuilder))),
    ]);
  }
}

/// Etwas, um das man sich kümmern sollte. Ein Tipp führt dorthin.
class _Warning extends StatelessWidget {
  const _Warning(this.text, {super.key, required this.onTap});
  final String text;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Material(
            color: s.errorContainer,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                onTap: onTap,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    child: Row(spacing: 10, children: [
                      Icon(Icons.warning_amber_rounded, size: 20, color: s.onErrorContainer),
                      Expanded(child: Text(text, style: TextStyle(color: s.onErrorContainer))),
                      Icon(Icons.chevron_right, size: 20, color: s.onErrorContainer),
                    ])))));
  }
}

/// Hinweis über der Liste, solange alte Nachrichten geladen werden.
class _ImportLine extends StatelessWidget {
  const _ImportLine(this.imports, {required this.onTap});
  final Imports imports;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: imports,
      builder: (context, _) {
        final active = imports.active;
        return Unfold(child: active.isEmpty ? null : _line(context, active));
      });

  Widget _line(BuildContext context, Map<String, ImportProgress> active) {
    final s = Theme.of(context).colorScheme;
    // Nur wenn alle Netzwerke ihr Ende kennen, lässt sich ein gemeinsamer Anteil nennen.
    final whole = active.values.every((p) => p.waiting != null);
    final done = active.values.fold(0, (n, p) => n + p.messages);
    final sum = active.values.fold(done, (n, p) => n + (p.waiting ?? 0));
    return InkWell(
        onTap: onTap,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(describeImports(active),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant)),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                  value: whole && sum > 0 ? done / sum : null, minHeight: 3, borderRadius: BorderRadius.circular(2)),
            ])));
  }
}
