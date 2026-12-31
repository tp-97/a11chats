import 'package:matrix/matrix.dart' hide Contact;
import 'package:material_ui/material_ui.dart';

import 'chats/avatar.dart';
import 'chats/chat_page.dart';
import 'chats/chats_page.dart' show groupPeople;
import 'core/account.dart';
import 'core/contacts.dart';
import 'core/i18n.dart';
import 'core/networks.dart';
import 'parts.dart';
import 'theme.dart';

/// Zusammengefasste Chats auf einen Blick und Vorschläge, welche noch zusammengehören könnten.
class MergePage extends StatefulWidget {
  const MergePage({super.key, required this.account, required this.theme});
  final AccountService account;
  final ThemeSettings theme;
  @override
  State<MergePage> createState() => _MergePageState();
}

class _MergePageState extends State<MergePage> {
  late final _store = widget.account.store;
  late final _client = widget.account.client;

  /// Null, solange die Kontakte noch laden.
  List<Contact>? _contacts;
  bool _failed = false, _busy = false;

  /// Bei mehr als zwei Personen lässt sich wählen, wer dazugehört. Hier stehen die abgewählten Chats.
  final _off = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final all = await widget.account.contacts.direct();
      if (mounted) setState(() => _contacts = all);
    } catch (e, s) {
      Logs().e('Contacts could not be loaded', e, s);
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Mit [done] steht danach eine Meldung da, über die sich die Änderung mit [undo] zurücknehmen lässt.
  Future<void> _change(Future<void> Function() action, {String? done, Future<void> Function()? undo}) async {
    final messages = ScaffoldMessenger.of(context);
    void say(String text, [SnackBarAction? action]) => messages
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action, persist: false));
    Future<void> attempt(Future<void> Function() action) async {
      if (mounted) setState(() => _busy = true);
      try {
        await action();
      } catch (e, s) {
        Logs().e('Merged chats could not be changed', e, s);
        say(tr('That didn\'t work. Please try again.'));
        rethrow;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }

    try {
      await attempt(action);
    } catch (_) {
      return;
    }
    if (done == null) return;
    say(done, undo == null ? null : SnackBarAction(label: tr('Undo'), onPressed: () => attempt(undo).ignore()));
  }

  void _open(List<Room> rooms) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ChatPage(rooms: rooms, account: widget.account, theme: widget.theme)));

  List<List<Room>> get _merged {
    final ids = {for (final p in _store.people) ...p};
    final shown = [for (final r in _client.rooms) if (r.membership == Membership.join && ids.contains(r.id)) r];
    return groupPeople(shown, _client.rooms, _store.personOf).where((p) => p.length > 1).toList()
      ..sort((a, b) => _title(a).toLowerCase().compareTo(_title(b).toLowerCase()));
  }

  String _title(List<Room> person) => _store.mainOf(person.first).title;

  Widget _row(List<Room> person, {String? phone, Widget? trailing}) {
    final r = _store.mainOf(person.first);
    return ListTile(
        leading: A11Avatar(client: _client, name: r.title, uri: r.avatar, network: r.network, size: 42),
        title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text([
          ...{for (final x in _store.mainFirst(person)) ?x.networkName},
          if (phone != null && normalPhone(r.title) != phone) phone,
        ].join(', ')),
        trailing: trailing,
        onTap: () => _open(person));
  }

  Widget _mergedRow(List<Room> person) {
    final id = person.first.id.toString();
    // Auch Chats, die es gerade nicht gibt, sollen beim Rückgängigmachen wieder dabei sein.
    final all = _store.personOf(id);
    return _row(person,
        trailing: IconButton(
            tooltip: tr('Split merged chats'),
            icon: const Icon(Icons.call_split),
            onPressed: _busy
                ? null
                : () => _change(() => _store.splitPerson(id),
                    done: tr('The chats are separate again.'), undo: () => _store.mergePeople(all))));
  }

  List<Widget> _suggestion(Suggestion m) {
    final people = <(List<Room>, String?)>[
      for (final p in m.people)
        if (groupPeople([?_client.getRoomById(RoomId(p.first.room!))], _client.rooms, _store.personOf).firstOrNull
            case final rooms?)
          (rooms, p.map((c) => c.phone).nonNulls.firstOrNull),
    ];
    final choose = people.length > 2;
    final chosen = [for (final (rooms, _) in people) if (!choose || !_off.contains(rooms.first.id)) rooms.first.id.toString()];
    final all = [for (final p in m.people) for (final c in p) c.room!];
    final t = Theme.of(context);
    return section(
        context,
        [
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(m.phone ? tr('Same phone number') : tr('Same name'),
                  style: t.textTheme.labelLargeStrong?.copyWith(color: t.colorScheme.primary))),
          for (final (rooms, phone) in people)
            _row(rooms,
                phone: phone,
                trailing: !choose
                    ? null
                    : Checkbox(
                        semanticLabel: tr('Select {0}', [_title(rooms)]),
                        value: !_off.contains(rooms.first.id),
                        onChanged: (on) =>
                            setState(() => on! ? _off.remove(rooms.first.id) : _off.add(rooms.first.id)))),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: OverflowBar(alignment: MainAxisAlignment.end, overflowAlignment: OverflowBarAlignment.end, spacing: 8, children: [
                TextButton(
                    onPressed: _busy
                        ? null
                        : () => _change(() => _store.setNotSame(all, true),
                            done: tr('This won\'t be suggested again.'), undo: () => _store.setNotSame(all, false)),
                    child: Text(tr('Not the same person'))),
                FilledButton.tonal(
                    onPressed: _busy || chosen.length < 2 ? null : () => _change(() => _store.mergePeople(chosen)),
                    child: Text(tr('Merge'))),
              ])),
        ]);
  }

  Widget _note(String text, {Widget? action}) => Center(
      child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 16, children: [Text(text, textAlign: TextAlign.center), ?action])));

  Widget _list(int count, Widget Function(int i) item) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView.builder(
              padding: const EdgeInsets.only(top: 12, bottom: 32), itemCount: count, itemBuilder: (_, i) => item(i))));

  @override
  Widget build(BuildContext context) => DefaultTabController(
      length: 2,
      initialIndex: _merged.isEmpty ? 1 : 0,
      child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            final merged = _merged;
            final found = switch (_contacts) {
              final c? => suggestMerges(c, _store.personOf, _store.notSame),
              null => null,
            };
            return Scaffold(
                appBar: AppBar(
                    title: Text(tr('Merge chats')),
                    bottom: TabBar(tabs: [
                      Tab(text: tr('Merged ({0})', [merged.length])),
                      Tab(text: found == null ? tr('Suggestions') : tr('Suggestions ({0})', [found.length])),
                    ])),
                body: TabBarView(children: [
                  merged.isEmpty
                      ? _note(tr(
                          'No merged chats yet. You can also merge chats that aren\'t suggested here: press and hold a chat in the chat list.'))
                      // Als eine Gruppe, sonst hätte jede Zeile ihren eigenen Rahmen.
                      : _list(1, (_) => Column(children: section(context, [for (final p in merged) _mergedRow(p)]))),
                  if (_failed)
                    _note(tr('The suggestions couldn\'t be loaded.'),
                        action: FilledButton.tonal(onPressed: _load, child: Text(tr('Try again'))))
                  else if (found == null)
                    const Center(child: Busy())
                  else if (found.isEmpty)
                    _note(tr('No suggestions. Chats with the same phone number or the same full name appear here.'))
                  else
                    _list(
                        found.length,
                        (i) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              if (i > 0 && DesignParts.of(context).raised == null) const Divider(height: 1),
                              ..._suggestion(found[i]),
                            ])),
                ]));
          }));
}
