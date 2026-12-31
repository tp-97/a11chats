import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:material_ui/material_ui.dart';

import '../core/account.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/networks.dart';
import '../core/sender.dart';
import 'avatar.dart';

/// Gemerkte Nachrichten, wahlweise nur aus bestimmten Chats. Liefert die angetippte Nachricht.
class BookmarksPage extends StatefulWidget {
  const BookmarksPage({super.key, required this.account, this.rooms, this.onOpen});
  final AccountService account;
  final List<Room>? rooms;
  final ValueChanged<Event>? onOpen;
  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  final _events = <String, Future<Event?>>{};

  /// Lädt die Nachricht erst, wenn ihre Zeile zu sehen ist.
  Future<Event?> _event(({String room, String event}) b) => _events[b.event] ??= () async {
        final e = await widget.account.client.getRoomById(RoomId(b.room))?.getEventById(EventId(b.event));
        if (e == null || e.type != EventTypes.Encrypted) return e;
        return await e.room.client.encryption?.decryptRoomEvent(e, waitForKeyBackupAndRetry: true) ?? e;
      }();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Bookmarks'))),
        body: ListenableBuilder(
            listenable: widget.account.store,
            builder: (context, _) {
              final list = [
                for (final b in widget.account.store.bookmarks)
                  if (widget.rooms == null || widget.rooms!.any((r) => r.id == b.room)) b
              ];
              if (list.isEmpty) {
                return Center(
                    child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(tr('No bookmarks yet. Press and hold a message to bookmark it.'),
                            textAlign: TextAlign.center)));
              }
              return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) => FutureBuilder(
                      key: ValueKey(list[i].event),
                      future: _event(list[i]),
                      builder: (context, d) {
                        final e = d.data;
                        final main = e == null ? null : widget.account.store.mainOf(e.room);
                        final wait = d.connectionState != ConnectionState.done;
                        // Nur wenn der Server sie nicht mehr kennt, ist sie wirklich weg.
                        final failed = !wait && d.hasError;
                        return ListTile(
                            leading: e == null
                                ? const SizedBox(width: 42)
                                : A11Avatar(
                                    client: widget.account.client,
                                    name: main!.title,
                                    uri: main.avatar,
                                    network: e.room.network,
                                    size: 42),
                            title: Text(
                                e == null
                                    ? (wait ? '' : failed ? tr('The message couldn\'t be loaded.') : tr('Message no longer available'))
                                    : '${e.senderLabel}, ${listTime(e.originServerTs)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            subtitle: e == null ? (failed ? Text(tr('Tap to try again.')) : null) : Text(preview(e), maxLines: 2, overflow: TextOverflow.ellipsis),
                            trailing: IconButton(
                                tooltip: tr('Remove bookmark'),
                                icon: const Icon(Icons.bookmark_remove_outlined),
                                onPressed: () async {
                                  final text = ScaffoldMessenger.of(context);
                                  try {
                                    await widget.account.store.setBookmark(list[i].room, list[i].event, false);
                                  } catch (_) {
                                    text.showSnackBar(
                                        SnackBar(content: Text(tr('That didn\'t work. Please try again.'))));
                                  }
                                }),
                            onTap: e == null
                                ? (failed ? () => setState(() {
                                          _events.remove(list[i].event);
                                        }) : null)
                                : () => widget.onOpen == null ? Navigator.pop(context, e) : widget.onOpen!(e));
                      }));
            }),
      );
}
