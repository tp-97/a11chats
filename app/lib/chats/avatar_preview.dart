import 'dart:typed_data';

import 'package:matrix/matrix.dart' hide Contact;
import 'package:material_ui/material_ui.dart';

import '../core/account.dart';
import '../core/contacts.dart';
import '../core/i18n.dart';
import '../core/networks.dart';
import '../theme.dart';
import 'avatar.dart';
import 'chat_actions.dart';
import 'chat_page.dart';
import 'info_page.dart';

/// Was sich aus der Vorschau heraus tun lässt.
enum Quick { message, call, video, notify, info }

/// Zeigt die Vorschau und führt aus, was darin gewählt wird.
///
/// [rooms] sind die Chats dazu, der erste ist der, für den die Funktionen gelten. Leer heißt: jemand
/// aus einer Gruppe, mit dem es noch keinen Direktchat gibt. [run] meldet Fehler auf der Seite dahinter.
Future<void> showPreview(BuildContext context,
    {required AccountService account,
    required ThemeSettings theme,
    required String name,
    required Uri? avatar,
    required NetworkStyle? network,
    required List<Room> rooms,
    required Future<Contact?> contact,
    required Future<void> Function() onMessage,
    required void Function(Event) onFound,
    required Future<void> Function(Future<void> Function()) run}) async {
  final room = rooms.firstOrNull;
  // Ohne Netz fehlen nur Nummer und Benutzername.
  final known = contact.then<Contact?>((c) => c, onError: (Object _) => null);
  final pick = await showDialog<Quick>(
      context: context,
      builder: (_) => AvatarPreview(
          client: account.client,
          name: name,
          avatar: avatar,
          network: network,
          rooms: account.store.mainFirst(rooms),
          contact: known,
          notify: room == null ? null : notifyOf(account, room)));
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case Quick.message:
      await onMessage();
    case Quick.call || Quick.video:
      await run(() async => callContact(network?.id, await known, video: pick == Quick.video));
    case Quick.notify:
      await run(() => chooseNotify(context, account, room!));
    case Quick.info:
      final c = await known;
      if (!context.mounted) return;
      final e = await Navigator.of(context).push<Event>(MaterialPageRoute(
          builder: (_) => InfoPage(
              rooms: rooms,
              account: account,
              theme: theme,
              contact: c,
              onCall: ({required video}) => run(() => callContact(network?.id, c, video: video)))));
      if (e != null && context.mounted) onFound(e);
  }
}

/// Vorschau zu jemandem aus einer Gruppe. [onMessage] öffnet den Direktchat oder legt ihn an.
Future<void> showMemberPreview(BuildContext context,
    {required AccountService account,
    required ThemeSettings theme,
    required Room group,
    required User user,
    required Future<void> Function() onMessage,
    required Future<void> Function(Future<void> Function()) run}) {
  final client = group.client, net = group.network!, name = user.calcDisplayname();
  final direct = group.directWith(user.id);
  final rooms = [
    if (direct != null) ...[
      direct,
      for (final other in account.store.personOf(direct.id))
        if (other != direct.id)
          if (client.getRoomById(RoomId(other)) case final r? when r.membership == Membership.join) r,
    ],
  ];
  return showPreview(context,
      account: account,
      theme: theme,
      name: name,
      avatar: user.avatarUrl ?? direct?.avatar,
      network: net,
      rooms: rooms,
      contact: account.contacts.forMember(group, user.id, name),
      onMessage: onMessage,
      onFound: (e) => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => ChatPage(rooms: rooms, account: account, theme: theme, focus: e))),
      run: run);
}

/// Kleines Fenster zu einem Chat oder einer Person: Profilbild, Name und die wichtigsten Funktionen.
/// Liefert die gewählte Funktion, ein Tipp aufs Bild zeigt es im Vollbild.
class AvatarPreview extends StatefulWidget {
  const AvatarPreview(
      {super.key,
      required this.client,
      required this.name,
      this.avatar,
      this.network,
      this.rooms = const [],
      required this.contact,
      this.notify});
  final Client client;
  final String name;
  final Uri? avatar;
  final NetworkStyle? network;
  final List<Room> rooms;
  final Future<Contact?> contact;

  /// Null ohne Chat, dann gibt es weder Benachrichtigungen noch eine Infoseite.
  final Notify? notify;
  @override
  State<AvatarPreview> createState() => _AvatarPreviewState();
}

class _AvatarPreviewState extends State<AvatarPreview> {
  late final Uri? _uri = widget.avatar;
  // Bis das Original da ist, steht dort das kleine Bild. Lädt es nicht, bleibt das kleine.
  late final _small = _uri == null ? null : loadAvatar(widget.client, _uri);
  late final _full = _uri == null ? null : loadFullAvatar(widget.client, _uri);

  Widget _picture(ColorScheme s) {
    final letters = widget.name.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    final fallback = ColoredBox(
        color: s.secondaryContainer,
        child: Center(
            child: ExcludeSemantics(
                child: Text(letters.isEmpty ? '#' : letters.characters.first.toUpperCase(),
                    style: TextStyle(fontSize: 112, fontWeight: FontWeight.w600, color: s.onSecondaryContainer)))));
    final uri = _uri;
    if (uri == null) return fallback;
    return Semantics(
      button: true,
      label: tr('View profile picture'),
      child: Stack(fit: StackFit.expand, children: [
        ColoredBox(color: s.secondaryContainer),
        FutureBuilder(
            // Aus der Liste ist es meist schon da, sonst blitzt erst der Buchstabe auf.
            initialData: readyAvatar(uri),
            future: _small,
            builder: (_, small) => FutureBuilder(
                future: _full,
                builder: (_, full) => switch (full.data ?? small.data) {
                      final Uint8List bytes => Image.memory(bytes,
                          fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => fallback),
                      null => fallback,
                    })),
        Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: () => showFullAvatar(context, widget.client, widget.name, uri, full: _full))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = t.colorScheme;
    final net = widget.network, room = widget.rooms.firstOrNull, notify = widget.notify;
    final group = room != null && room.isGroup;
    final calls = net?.calls ?? false;
    final names = {if (widget.rooms.isEmpty) ?net?.name, for (final r in widget.rooms) ?r.networkName}.join(', ');
    final muted = notify == Notify.none;
    Widget line(String text) => Text(text,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant));
    Widget button(IconData i, String label, Quick q) =>
        IconButton(tooltip: label, color: s.primary, icon: Icon(i), onPressed: () => Navigator.pop(context, q));

    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 340,
        // Im Querformat und bei großer Schrift passt nicht alles auf einmal.
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(aspectRatio: 1, child: _picture(s)),
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                if (group)
                  line([names, tr('{0} members', [room.summary.mJoinedMemberCount ?? 0])].where((x) => x.isNotEmpty).join(', '))
                else
                  // Die Nummer kommt nach, die Zeile steht schon.
                  FutureBuilder(
                      future: widget.contact,
                      builder: (_, d) {
                        final who = d.data?.phone ?? d.data?.username;
                        final same = who == widget.name || who == normalPhone(widget.name);
                        return line([names, if (who != null && !same) who].where((x) => x.isNotEmpty).join(', '));
                      }),
              ])),
          Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                button(Icons.chat_outlined, tr('Message'), Quick.message),
                if (!group && net != null)
                  button(calls ? Icons.call_outlined : Icons.open_in_new, calls ? tr('Call') : tr('Open in the original app'),
                      Quick.call),
                if (!group && (net?.video ?? false)) button(Icons.videocam_outlined, tr('Video call'), Quick.video),
                if (notify != null) ...[
                  group
                      ? button(describeNotify(notify).$1, tr('Notifications'), Quick.notify)
                      : button(muted ? Icons.notifications_off_outlined : Icons.notifications_outlined,
                          muted ? tr('Unmute') : tr('Mute'), Quick.notify),
                  button(Icons.info_outline, group ? tr('Group info') : tr('Contact info'), Quick.info),
                ],
              ])),
        ])),
      ),
    );
  }
}
