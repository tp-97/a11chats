import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:matrix/matrix.dart' show Room;
import 'package:material_ui/material_ui.dart';

import 'chats/dialogs.dart';
import 'core/account.dart';
import 'core/format.dart';
import 'core/i18n.dart';
import 'core/link_draft.dart';
import 'core/mentions.dart';
import 'core/networks.dart';
import 'core/schedule.dart';
import 'parts.dart';

/// Alle Nachrichten, die später hinausgehen, oder nur die einer Person.
class PlannedPage extends StatefulWidget {
  const PlannedPage({super.key, required this.account, this.rooms});
  final AccountService account;
  final List<Room>? rooms;
  @override
  State<PlannedPage> createState() => _PlannedPageState();
}

class _PlannedPageState extends State<PlannedPage> {
  late final _planned = widget.account.planned;
  late Future<void> _loading = _planned.refresh();

  Future<void> _do(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('That didn\'t work. Please try again.'))));
      }
    }
    if (mounted) setState(() => _loading = _planned.refresh());
  }

  Future<void> _edit(Planned p) async {
    final text = await showDialog<String>(context: context, builder: (_) => _TextDialog(p));
    if (text == null || text == p.text || text.isEmpty && !p.isFile) return;
    final old = p.event!.content;
    await _do(() => widget.account.client.replacePlanned(p,
        content: p.isFile
            // Ohne Unterschrift steht im Text wieder nur der Dateiname.
            ? {...old, 'body': text.isEmpty ? old['filename'] : text}
            : {...textContent(p.room!, text), previewKey: ?keptPreviews(old, text)}));
  }

  Future<void> _move(Planned p) async {
    final at = await pickMoment(context);
    if (at != null) await _do(() => widget.account.client.replacePlanned(p, at: at));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Scheduled messages'))),
        body: FutureBuilder(
          future: _loading,
          builder: (context, d) {
            if (d.hasError) return Center(child: Text(tr('The scheduled messages couldn\'t be loaded.')));
            if (d.connectionState != ConnectionState.done && _planned.all.isEmpty) {
              return const Center(child: Busy());
            }
            return ListenableBuilder(listenable: _planned, builder: (context, _) => _list(context));
          },
        ),
      );

  Widget _list(BuildContext context) {
    final list = switch (widget.rooms) { final r? => _planned.of(r), null => _planned.all };
    if (list.isEmpty) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                  kIsWeb
                      ? tr('Nothing scheduled. Write a message and right-click or long press the send button.')
                      : tr('Nothing scheduled. Write a message and long press the send button.'),
                  textAlign: TextAlign.center)));
    }
    final client = widget.account.client;
    return ListView(children: [
      for (final p in list)
        ListTile(
            leading: p.isFile ? const Icon(Icons.attach_file) : null,
            title: Text(p.label, maxLines: 3, overflow: TextOverflow.ellipsis),
            subtitle: Text('${p.room?.title ?? tr('Unknown chat')}, ${tr('{0} at {1}', [futureDay(p.at), clock(p.at)])}'),
            trailing: PopupMenuButton<Future<void> Function()>(
                tooltip: tr('More'),
                onSelected: (f) => f(),
                itemBuilder: (_) => [
                      menuEntry(Icons.send_outlined, tr('Send now'), () => _do(() => client.sendPlannedNow(p))),
                      // Was sich hier nicht lesen lässt, lässt sich auch nicht neu verschicken.
                      if (p.room != null && p.event != null) ...[
                        menuEntry(Icons.edit_outlined, p.isFile ? tr('Change caption') : tr('Change text'), () => _edit(p)),
                        menuEntry(Icons.schedule, tr('Change time'), () => _move(p)),
                      ],
                      menuEntry(Icons.delete_outline, tr('Delete'), () => _do(() => client.cancelPlanned(p))),
                    ])),
    ]);
  }
}

class _TextDialog extends StatefulWidget {
  const _TextDialog(this.planned);
  final Planned planned;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _input = TextEditingController(text: widget.planned.text);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.planned.isFile ? tr('Change caption') : tr('Edit message')),
        content: TextField(controller: _input, minLines: 2, maxLines: 8, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(context, _input.text.trim()), child: Text(tr('Save'))),
        ],
      );
}
