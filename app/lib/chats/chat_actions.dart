import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../core/account.dart';
import '../core/contacts.dart';
import '../core/device.dart';
import '../core/format.dart';
import '../core/fuzzy.dart';
import '../core/i18n.dart';
import '../core/networks.dart';
import '../sheet.dart';
import '../color_choice.dart';
import '../theme.dart';
import 'avatar.dart';
import 'chats_page.dart' show filterRooms;
import 'dialogs.dart';

// Was sich mit einem Chat machen lässt, aus der Chatliste und aus den Infos.

Future<void> toggleRead(Room r, {required bool unread}) async {
  if (!unread) return r.markUnread(true);
  if (r.markedUnread) await r.markUnread(false);
  final last = r.lastEvent;
  if (last != null) await r.setReadMarker(EventId(last.eventId), mRead: last.eventId);
}

Future<void> toggleMute(Room r) => r.setPushRuleState(r.muted ? PushRuleState.notify : PushRuleState.dontNotify);

/// Was ein Chat meldet.
enum Notify { all, mentions, none }

Notify notifyOf(AccountService account, Room r) => r.muted
    ? Notify.none
    : r.isGroup && account.store.mentionsOnly.contains(r.id)
        ? Notify.mentions
        : Notify.all;

/// Ob jemand erwähnt wird, kann der Server nicht lesen. Er weckt die App also weiter, und sie entscheidet.
Future<void> setNotify(AccountService account, Room r, Notify n) async {
  final only = n == Notify.mentions, none = n == Notify.none;
  if (account.store.mentionsOnly.contains(r.id) != only) await account.store.setMentionsOnly(r.id, only);
  if (r.muted != none) await r.setPushRuleState(none ? PushRuleState.dontNotify : PushRuleState.notify);
}

(IconData, String) describeNotify(Notify n) => switch (n) {
      Notify.all => (Icons.notifications_outlined, tr('All messages')),
      Notify.mentions => (Icons.alternate_email, tr('Only when I\'m mentioned')),
      Notify.none => (Icons.notifications_off_outlined, tr('Nothing')),
    };

/// In Gruppen gibt es auch die Wahl, nur Erwähnungen zu melden.
Future<void> chooseNotify(BuildContext context, AccountService account, Room r) async {
  if (!r.isGroup) return toggleMute(r);
  final now = notifyOf(account, r);
  final pick = await showSheet<Notify>(context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final n in Notify.values)
              ListTile(
                  leading: Icon(describeNotify(n).$1),
                  title: Text(describeNotify(n).$2),
                  subtitle: n == Notify.mentions ? Text(tr('Also replies to you and messages to everyone')) : null,
                  trailing: n == now ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(c, n)),
          ])));
  if (pick != null && pick != now) await setNotify(account, r, pick);
}

/// Ist [user] jemand aus dem Netzwerk der Gruppe, also weder man selbst noch die Bridge?
bool canWritePrivately(Room group, String user) {
  final net = group.network?.id;
  return net != null && user != group.client.userID && user.startsWith('@${net}_');
}

/// Öffnet den Direktchat mit jemandem aus einer Gruppe. Er läuft über dasselbe
/// eigene Konto wie die Gruppe. Gibt es noch keinen, legt die Bridge ihn an.
Future<void> writePrivately(AccountService account, Room group, String user) async {
  if (!canWritePrivately(group, user)) return;
  final known = group.directWith(user)?.id;
  Device.instance.openChat(known ?? await account.api.createDm(group.network!.id, user, login: group.login));
}

/// Ruft in der Original-App an. Kennt das Netzwerk dort keine Anrufe, öffnet sich nur der Chat.
Future<void> callContact(String? network, Contact? c, {required bool video}) async {
  final ok = await Device.instance.call(network ?? '', phone: c?.phone, username: c?.username, id: c?.remoteId, video: video);
  if (!ok) throw ApiException(tr('No phone number is known for this contact.'));
}

/// Labels eines Chats wählen oder neu anlegen.
Future<void> editLabels(BuildContext context, Room r) async {
  final known = {for (final x in r.client.rooms) ...x.labels};
  final chosen = {...r.labels};
  final input = TextEditingController();
  final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
          builder: (c, update) => AlertDialog(
                title: Text(tr('Labels')),
                content: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, children: [
                    for (final l in {...known, ...chosen}.toList()..sort())
                      FilterChip(
                          label: Text(l),
                          selected: chosen.contains(l),
                          onSelected: (v) => update(() => v ? chosen.add(l) : chosen.remove(l))),
                  ]),
                  TextField(controller: input, decoration: InputDecoration(labelText: tr('New label'))),
                ])),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                  TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Save'))),
                ],
              )));
  final added = input.text.trim();
  input.dispose();
  if (ok != true) return;
  if (added.isNotEmpty) chosen.add(added);
  for (final l in chosen.difference(r.labels.toSet())) {
    await r.addTag('$labelPrefix$l');
  }
  for (final l in r.labels.toSet().difference(chosen)) {
    await r.removeTag('$labelPrefix$l');
  }
}

Future<void> mergeChat(BuildContext context, AccountService account, Room r) async {
  final same = await account.contacts.samePerson(r);
  if (!context.mounted) return;
  final other = await showDialog<Room>(
      context: context, builder: (_) => _PickRoom(client: account.client, self: r, suggested: same));
  if (other != null) await account.store.mergePeople([r.id, other.id]);
}

/// Vorschläge zum Zurückstellen, passend zur Uhrzeit.
List<(String, DateTime)> snoozeChoices(DateTime now) {
  DateTime at(int days, int hour) => DateTime(now.year, now.month, now.day + days, hour);
  final monday = 8 - now.weekday;
  return [
    (tr('In 1 hour'), now.add(const Duration(hours: 1))),
    if (now.hour < 17) (tr('This evening'), at(0, 19)),
    (tr('Tomorrow morning'), at(1, 8)),
    if (monday > 1) (tr('Next Monday'), at(monday, 8)),
  ];
}

/// Blendet den Chat bis zu einem Zeitpunkt aus, danach kommt er ungelesen zurück.
Future<void> snoozeChat(BuildContext context, AccountService account, Room r) async {
  final store = account.store;
  final ids = store.personOf(r.id);
  if (ids.any(store.isSnoozed)) {
    for (final id in ids) {
      await store.setSnooze(id, null);
    }
    return;
  }
  final pick = await showSheet<DateTime Function()?>(context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (label, at) in snoozeChoices(DateTime.now()))
              ListTile(
                  leading: const Icon(Icons.snooze),
                  title: Text(label),
                  trailing: Text('${futureDay(at)}, ${clock(at)}'),
                  onTap: () => Navigator.pop(c, () => at)),
            ListTile(
                leading: const Icon(Icons.edit_calendar_outlined),
                title: Text(tr('Choose date and time')),
                onTap: () => Navigator.pop(c, () => DateTime(0))),
          ])));
  if (pick == null || !context.mounted) return;
  var at = pick();
  if (at.year == 0) {
    final own = await pickMoment(context, tr('When should the chat come back?'));
    if (own == null) return;
    at = own;
  }
  for (final id in ids) {
    await store.setSnooze(id, at);
  }
}

/// Hintergrund nur für diesen Chat.
Future<void> pickBackground(BuildContext context, AccountService account, ThemeSettings theme, Room r) async {
  final store = account.store;
  final current = store.backgrounds[r.id];
  final pick = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
            title: Text(tr('Background of this chat')),
            scrollable: true,
            content: SizedBox(
                width: 320,
                child: ColorChoice(
                    account: account,
                    theme: theme,
                    part: Part.background,
                    value: current == null ? '' : theme.backgroundOf(current),
                    none: tr('Same as in settings'),
                    onPick: (name) => Navigator.pop(c, name))),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel')))],
          ));
  if (pick == null) return;
  theme.remember(pick);
  await store.setBackground(r.id, pick.isEmpty ? null : pick);
}

/// Auswahl eines zweiten Chats derselben Person.
class _PickRoom extends StatefulWidget {
  const _PickRoom({required this.client, required this.self, required this.suggested});
  final Client client;
  final Room self;
  final List<Room> suggested;
  @override
  State<_PickRoom> createState() => _PickRoomState();
}

class _PickRoomState extends State<_PickRoom> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final rooms = [
      ...widget.suggested,
      for (final r in filterRooms(widget.client.rooms, query: _query))
        if (r.isDirectChat && !widget.suggested.contains(r)) r,
    ].where((r) => r.id != widget.self.id && Fuzzy(_query).matches(r.title)).toList();
    return AlertDialog(
      title: Text(tr('Merge with {0}', [widget.self.title])),
      content: SizedBox(
          width: 400,
          height: 420,
          child: Column(children: [
            TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: tr('Search chat'))),
            const SizedBox(height: 8),
            Expanded(
                child: ListView(children: [
              for (final r in rooms)
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: A11Avatar(client: widget.client, name: r.title, uri: r.avatar, network: r.network, size: 40),
                    title: Text(r.title),
                    subtitle: Text(widget.suggested.contains(r) ? [tr('Same phone number'), ?r.accountName].join(', ') : r.networkName ?? ''),
                    onTap: () => Navigator.pop(context, r)),
            ])),
          ])),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel')))],
    );
  }
}
