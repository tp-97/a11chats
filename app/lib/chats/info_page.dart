import 'dart:async';

import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../core/account.dart';
import '../core/contacts.dart';
import '../core/device.dart';
import '../core/format.dart';
import '../core/fuzzy.dart';
import '../core/i18n.dart';
import '../core/networks.dart';
import '../core/search.dart';
import '../core/updates.dart' show repo;
import '../parts.dart';
import '../theme.dart';
import 'avatar.dart';
import 'avatar_preview.dart';
import 'bookmarks_page.dart';
import 'chat_actions.dart';
import 'chats_page.dart' show groupPeople;
import 'search_view.dart';

const problemUrl = 'https://github.com/$repo/issues/new';

/// "24 Stunden" oder "7 Tage"
String timerLabel(Duration d) =>
    d.inHours <= 24 ? tr('{0} hours', [d.inHours]) : tr('{0} days', [d.inDays]);

/// Alles zu einem Chat oder einer Gruppe. Liefert eine Nachricht, wenn zu ihr gesprungen werden soll.
class InfoPage extends StatefulWidget {
  const InfoPage({super.key, required this.rooms, required this.account, required this.theme, this.contact, required this.onCall});
  final List<Room> rooms;
  final AccountService account;
  final ThemeSettings theme;
  final Contact? contact;
  final void Function({required bool video}) onCall;
  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage> {
  late final StreamSubscription<SyncUpdate> _sync;
  bool _busy = false;

  Room get _room => widget.rooms.first;

  @override
  void initState() {
    super.initState();
    _sync = widget.account.client.onSync.stream.listen((_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _sync.cancel();
    super.dispose();
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _try(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } catch (e, s) {
      Logs().e('Chat setting failed', e, s);
      if (mounted) _say(e is ApiException ? e.message : tr('That didn\'t work. Please try again.'));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _jump(Widget page) async {
    final e = await Navigator.of(context).push<Event>(MaterialPageRoute(builder: (_) => page));
    if (e != null && mounted) Navigator.pop(context, e);
  }

  Future<bool> _sure(String title, String text, String action) async =>
      await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(title: Text(title), content: Text(text), actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                TextButton(
                    style: TextButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(action)),
              ])) ??
      false;

  /// Mögliche Zeiten für selbstlöschende Nachrichten, leer wenn das Netzwerk sie nicht kennt.
  List<Duration> get _timers => switch (_room.features?['disappearing_timer']) {
        {'timers': final List<Object?> t} => [for (final n in t.whereType<num>()) Duration(milliseconds: n.toInt())],
        _ => const [],
      };
  Duration? get _timer => switch (_room.getState('com.beeper.disappearing_timer')?.content['timer']) {
        final num n when n > 0 => Duration(milliseconds: n.toInt()),
        _ => null,
      };

  Future<void> _pickTimer() async {
    final pick = await showDialog<Duration>(
        context: context,
        builder: (c) => SimpleDialog(title: Text(tr('Disappearing messages')), children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(tr('New messages are deleted for everyone in this chat after this time.'))),
              for (final d in [Duration.zero, ..._timers])
                ListTile(
                    title: Text(d == Duration.zero ? tr('Off') : timerLabel(d)),
                    trailing: d == (_timer ?? Duration.zero) ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(c, d)),
            ]));
    if (pick == null) return;
    await _try(() => _room.client.setRoomStateWithKey(RoomId(_room.id), 'com.beeper.disappearing_timer', '',
        pick == Duration.zero ? {} : {'type': 'after_send', 'timer': pick.inMilliseconds}));
  }

  Future<void> _block(bool on) async {
    final name = _room.title;
    if (on && !await _sure(tr('Block {0}?', [name]), tr('This person can no longer write to you or call you. The block also applies in {0}.', [_room.network?.name]), tr('Block'))) {
      return;
    }
    await _try(() async {
      await _room.sendEvent({'block': on}, type: 'com.beeper.block_user', displayPendingEvent: false);
      await widget.account.store.setBlocked(_room.id, on);
    });
  }

  Future<void> _leave() async {
    if (!await _sure(
        tr('Leave “{0}”?', [_room.title]),
        tr('You leave the group in {0} too, and the chat with its history is deleted there and here. This can\'t be undone.', [_room.network?.name]),
        tr('Leave'))) {
      return;
    }
    final ok = await _try(() => _room.sendEvent({}, type: 'com.beeper.delete_chat', displayPendingEvent: false));
    if (ok && mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Gilt bei zusammengeführten Chats für alle, denn hier ist keiner davon ausgewählt.
  Future<void> _autoTranscribe(bool on) async {
    final store = widget.account.store;
    if (on && store.groqKey.isEmpty) throw ApiException(tr('First add your Groq key in the settings.'));
    for (final r in widget.rooms) {
      await store.setAutoTranscribe(r.id, on);
    }
  }

  /// Alle Chats der Person, auch gerade erst auf dieser Seite dazugekommene.
  /// Vorn steht der dieser Seite, auch wenn inzwischen ein anderer eine neuere Nachricht hat.
  List<Room> get _person => [
        _room,
        for (final r in groupPeople([_room], _room.client.rooms, widget.account.store.personOf).first)
          if (r.id != _room.id) r,
      ];

  /// Wählt, welches Netzwerk Name und Bild der zusammengefassten Chats bestimmt.
  Future<void> _pickMain() async {
    final store = widget.account.store, person = _person;
    final now = person.where((r) => store.main.contains(r.id)).firstOrNull;
    final pick = await showDialog<({Room? room})>(
        context: context,
        builder: (c) => SimpleDialog(title: Text(tr('Main network')), children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(tr('Its name and picture are shown for the merged chats. This doesn\'t change where your messages are sent.'))),
              ListTile(
                  leading: const Icon(Icons.schedule),
                  title: Text(tr('Automatic')),
                  subtitle: Text(tr('The network with the latest message')),
                  trailing: now == null ? Icon(Icons.check, semanticLabel: tr('selected')) : null,
                  onTap: () => Navigator.pop(c, (room: null))),
              for (final r in person)
                ListTile(
                    leading: A11Avatar(client: r.client, name: r.title, uri: r.avatar, network: r.network, size: 40),
                    title: Text(r.networkName ?? r.title),
                    subtitle: r.networkName == null ? null : Text(r.title),
                    trailing: r.id == now?.id ? Icon(Icons.check, semanticLabel: tr('selected')) : null,
                    onTap: () => Navigator.pop(c, (room: r))),
            ]));
    if (pick == null || pick.room?.id == now?.id) return;
    await _try(() => store.setMain((pick.room ?? _room).id, on: pick.room != null));
  }

  Future<void> _pin() => _try(() async {
        final main = widget.account.store.mainOf(_room), uri = main.avatar;
        final picture = uri == null ? null : await loadAvatar(main.client, uri);
        if (!await Device.instance.pinChat(_room.id, main.title, picture) && mounted) {
          _say(tr('Your home screen doesn\'t allow this.'));
        }
      });

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.account.store, builder: (c, _) => _page(c));

  Widget _page(BuildContext context) {
    final t = Theme.of(context);
    final s = t.colorScheme;
    final r = _room;
    final store = widget.account.store;
    final main = store.mainOf(r), person = _person;
    final net = r.network;
    final group = r.isGroup;
    final phone = widget.contact?.phone ?? widget.contact?.username;
    final snoozed = store.snoozed[r.id];
    final away = snoozed != null && snoozed.isAfter(DateTime.now());
    final status = [
      r.archived ? tr('archived') : tr('in the chat list'),
      if (r.isFavourite) tr('pinned'),
      if (r.muted) tr('muted') else if (notifyOf(widget.account, r) == Notify.mentions) tr('only mentions'),
      if (away) tr('snoozed until {0}', ['${futureDay(snoozed)}, ${clock(snoozed)}']),
    ].join(', ');
    final marks = store.bookmarks.where((b) => widget.rooms.any((x) => x.id == b.room)).length;
    final timers = _timers;
    final blocked = store.blocked.contains(r.id);

    Widget row(IconData i, String title, VoidCallback? tap, {String? sub, bool danger = false}) => ListTile(
        leading: Icon(i, color: danger ? s.error : null),
        title: Text(title, style: danger ? TextStyle(color: s.error) : null),
        subtitle: sub == null || sub.isEmpty ? null : Text(sub),
        onTap: tap);
    Widget toggle(IconData i, String title, bool on, Future<void> Function(bool) f, {String? sub}) => SwitchListTile(
        secondary: Icon(i), title: Text(title), subtitle: sub == null ? null : Text(sub), value: on, onChanged: (v) => _try(() => f(v)));
    final parts = DesignParts.of(context);
    Widget button(IconData i, String label, VoidCallback tap) => Expanded(
        child: Material(
            color: parts.raised ?? s.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(parts.expressive ? 22 : 14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                onTap: tap,
                child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                    child: Column(spacing: 6, children: [
                      Icon(i, color: s.primary),
                      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.labelMediumStrong),
                    ])))));
    const gap = Divider(height: 24);

    return Scaffold(
      appBar: AppBar(
          title: Text(group ? tr('Group info') : tr('Contact info')),
          bottom: _busy
              ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3))
              : null),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            const SizedBox(height: 12),
            Center(child: ZoomableAvatar(client: main.client, name: main.title, uri: main.avatar, network: main.network, size: 104)),
            const SizedBox(height: 14),
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(children: [
                  Text(main.title,
                      textAlign: TextAlign.center, style: t.textTheme.headlineMediumEmphasized ?? t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  if (group)
                    Text(tr('{0} members', [r.summary.mJoinedMemberCount ?? 0]), style: t.textTheme.bodyLarge)
                  else if (phone != null && phone != main.title)
                    SelectableText(phone, style: t.textTheme.bodyLarge),
                  Text([...{for (final x in store.mainFirst(person)) ?x.networkName}, status].join(', '),
                      textAlign: TextAlign.center,
                      style: t.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)),
                ])),
            const SizedBox(height: 18),
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(spacing: 10, children: [
                  if (!group && net != null)
                    button(net.calls ? Icons.call_outlined : Icons.open_in_new,
                        net.calls ? tr('Call') : tr('Open'), () => widget.onCall(video: false)),
                  if (!group && (net?.video ?? false)) button(Icons.videocam_outlined, tr('Video'), () => widget.onCall(video: true)),
                  button(Icons.search, tr('Search'), () => _jump(SearchPage(history: widget.account.history, rooms: widget.rooms, title: main.title))),
                  if (!group)
                    button(r.muted ? Icons.notifications_off_outlined : Icons.notifications_outlined,
                        r.muted ? tr('Unmute') : tr('Mute'), () => _try(() => toggleMute(r)))
                  else
                    button(describeNotify(notifyOf(widget.account, r)).$1, tr('Notifications'),
                        () => _try(() => chooseNotify(context, widget.account, r))),
                ])),
            const SizedBox(height: 12),
            ...section(context, [
              if (group)
                row(Icons.group_outlined, tr('Members'),
                    () => Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => MembersPage(room: r, account: widget.account, theme: widget.theme))),
                    sub: '${r.summary.mJoinedMemberCount ?? 0}'),
              row(Icons.photo_library_outlined, tr('Media, files and links'),
                  () => _jump(SearchPage(history: widget.account.history, rooms: widget.rooms, title: main.title, kind: Kind.media))),
              row(Icons.bookmark_outline, tr('Bookmarks'),
                  () => _jump(BookmarksPage(account: widget.account, rooms: widget.rooms)), sub: '$marks'),
              row(Icons.sell_outlined, tr('Labels'), () => _try(() => editLabels(context, r)), sub: r.labels.join(', ')),
            ]),
            ...section(context, [
              row(Icons.snooze, away ? tr('Bring back now') : tr('Snooze'),
                  () => _try(() => snoozeChat(context, widget.account, r)),
                  sub: away ? tr('Until {0}', ['${futureDay(snoozed)}, ${clock(snoozed)}']) : null),
              row(r.isFavourite ? Icons.push_pin : Icons.push_pin_outlined, r.isFavourite ? tr('Unpin') : tr('Pin'),
                  () => _try(() => r.setFavourite(!r.isFavourite))),
              row(r.archived ? Icons.unarchive_outlined : Icons.archive_outlined, r.archived ? tr('Unarchive') : tr('Archive'),
                  () => _try(() => r.setLowPriority(!r.archived)),
                  sub: r.archived ? null : tr('Out of the chat list and without notifications')),
              if (Device.android)
                row(Icons.settings_outlined, tr('System notification settings'),
                    () => Device.instance.openSettings(notifications: true)),
            ], divider: gap),
            ...section(context, [
              row(Icons.wallpaper_outlined, tr('Chat background'),
                  () => _try(() => pickBackground(context, widget.account, widget.theme, r))),
              toggle(Icons.visibility_off_outlined, tr('Hide messages'), store.obscured.contains(r.id),
                  (v) => store.setObscured(r.id, v),
                  sub: tr('No text in the chat list and in notifications')),
              toggle(Icons.unfold_less, tr('Small link previews'), store.collapsed.contains(r.id),
                  (v) => store.setCollapsed(r.id, v)),
              toggle(Icons.notes, tr('Always convert voice messages'),
                  widget.rooms.any((x) => store.autoTranscribe.contains(x.id)), _autoTranscribe),
              if (timers.isNotEmpty)
                row(Icons.timer_outlined, tr('Disappearing messages'),
                    r.canChangeStateEvent('com.beeper.disappearing_timer') ? _pickTimer : null,
                    sub: _timer == null ? tr('Off') : timerLabel(_timer!)),
              if (Device.android) row(Icons.add_to_home_screen, tr('Add to home screen'), _pin),
              if (r.isDirectChat)
                row(Icons.merge, tr('Merge with another chat'), () => _try(() => mergeChat(context, widget.account, r))),
              if (person.length > 1)
                row(Icons.star_outline, tr('Main network'), _pickMain,
                    sub: store.main.contains(main.id) ? main.networkName ?? main.title : tr('Automatic')),
              if (store.personOf(r.id).length > 1)
                row(Icons.call_split, tr('Split merged chats'), () => _try(() => store.splitPerson(r.id))),
            ], divider: gap),
            ...section(context, [
              row(Icons.flag_outlined, tr('Report a problem'),
                  () => launchUrl(Uri.parse(problemUrl), mode: LaunchMode.externalApplication),
                  sub: tr('On GitHub, visible to everyone. Don\'t include private data.')),
              if (r.isDirectChat && r.features?['block_user'] == true)
                row(Icons.block, blocked ? tr('Unblock') : tr('Block'), () => _block(!blocked), danger: !blocked),
              if (group && r.features?['delete_chat'] == true)
                row(Icons.logout, tr('Leave group'), _leave, danger: true),
            ], divider: gap),
          ]),
        ),
      ),
    );
  }
}

/// Alle Mitglieder einer Gruppe. Ein Tipp öffnet den Chat mit der Person, einer aufs Bild die Vorschau.
class MembersPage extends StatefulWidget {
  const MembersPage({super.key, required this.room, required this.account, required this.theme});
  final Room room;
  final AccountService account;
  final ThemeSettings theme;
  @override
  State<MembersPage> createState() => _MembersPageState();
}

class _MembersPageState extends State<MembersPage> {
  late final Future<List<User>> _people = _load();
  String _query = '';
  bool _busy = false;

  Future<List<User>> _load() async {
    final all = await widget.room.requestParticipants([Membership.join], true);
    final net = widget.room.network?.id;
    return all.where((u) => net == null || !u.id.startsWith('@${net}bot:')).toList()
      ..sort((a, b) => a.calcDisplayname().toLowerCase().compareTo(b.calcDisplayname().toLowerCase()));
  }

  Future<void> _open(User u) => _try(() => writePrivately(widget.account, widget.room, u.id));

  Future<void> _try(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e, s) {
      Logs().e('Member action failed', e, s);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e is ApiException ? e.message : tr('That didn\'t work. Please try again.'))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview(User u) => showMemberPreview(context,
      account: widget.account, theme: widget.theme, group: widget.room, user: u, onMessage: () => _open(u), run: _try);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(tr('Members')),
            bottom: _busy
                ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3))
                : null),
        body: FutureBuilder(
            future: _people,
            builder: (context, d) {
              if (d.hasError) return Center(child: Text(tr('That didn\'t work. Please try again.')));
              if (!d.hasData) return const Center(child: Busy());
              final find = Fuzzy(_query);
              final list = [for (final u in d.data!) if (find.matches(u.calcDisplayname())) u];
              return Column(children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextField(
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                            isDense: true, prefixIcon: const Icon(Icons.search), hintText: tr('Search members')))),
                Expanded(
                    child: ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final u = list[i];
                          final me = u.id == widget.room.client.userID;
                          return ListTile(
                              leading: TappableAvatar(
                                  label: tr('Preview of {0}', [u.calcDisplayname()]),
                                  onTap: canWritePrivately(widget.room, u.id) ? () => _preview(u) : null,
                                  child: A11Avatar(
                                      client: widget.room.client, name: u.calcDisplayname(), uri: u.avatarUrl, size: 42)),
                              title: Text(me ? tr('You') : u.calcDisplayname()),
                              subtitle: u.powerLevel.level >= 50 && !me ? Text(tr('Admin')) : null,
                              onTap: me ? null : () => _open(u));
                        })),
              ]);
            }),
      );
}
