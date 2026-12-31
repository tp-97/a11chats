import 'dart:async';

import 'package:matrix/matrix.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../sheet.dart';
import '../parts.dart';

/// Die Nachricht, auf die [e] antwortet. Null, wenn es keine gibt oder sie sich nicht laden lässt.
Future<Event?> answeredBy(Event e, Timeline? timeline) async {
  final id = e.inReplyToEventId();
  if (id == null) return null;
  try {
    return await (timeline?.getEventById(id) ?? e.room.getEventById(id)).timeout(const Duration(seconds: 5));
  } catch (error) {
    Logs().w('Quoted message could not be loaded', error);
    return null;
  }
}

/// Worauf [e] antwortet, worauf das wiederum antwortet und so weiter, älteste zuerst und ohne [e].
/// [whole] ist falsch, wenn sich der Anfang nicht laden ließ.
Future<({List<Event> events, bool whole})> replyChain(Event e, Timeline? timeline) async {
  final chain = <Event>[];
  // Eine fehlerhafte Bridge könnte Nachrichten im Kreis aufeinander antworten lassen.
  final seen = {'${e.eventId}'};
  var last = e;
  while (chain.length < 100) {
    final id = last.inReplyToEventId();
    if (id == null || !seen.add('$id')) break;
    final next = await answeredBy(last, timeline);
    if (next == null) return (events: chain.reversed.toList(), whole: false);
    chain.add(last = next);
  }
  return (events: chain.reversed.toList(), whole: true);
}

/// Eine Nachricht in einer Zeile, davor der Name.
class QuoteLine extends StatelessWidget {
  const QuoteLine(this.event, {super.key, this.timeline, this.style});
  final Event event;
  final Timeline? timeline;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final t = timeline;
    final name = event.senderId == event.room.client.userID
        ? tr('You: ')
        : '${event.senderFromMemoryOrFallback.calcDisplayname()}: ';
    return Text.rich(
        TextSpan(children: [
          TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.w600)),
          TextSpan(text: preview(t == null ? event : event.getDisplayEvent(t)).replaceAll('\n', ' ')),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style);
  }
}

/// Die Nachrichten einer Kette als Blasen, älteste zuerst. Sie stehen frei auf dunklem Grund.
class ChainBubbles extends StatelessWidget {
  const ChainBubbles(this.events,
      {super.key, required this.whole, required this.bubble, required this.onPick, this.quoted, this.target, this.lit = false});
  final List<Event> events;

  /// Ob die Kette bis zu ihrem Anfang geladen ist.
  final bool whole;
  final Widget Function(Event event, VoidCallback onTap) bubble;
  final void Function(Event) onPick;

  /// Diese Nachricht bekommt [target] und ist hervorgehoben, solange [lit] gilt.
  final Event? quoted;
  final Key? target;
  final bool lit;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!whole) DayMark(tr('The beginning couldn\'t be loaded.'), free: true),
        for (final (i, e) in events.indexed) ...[
          if (i == 0 || dayOf(events[i - 1].originServerTs) != dayOf(e.originServerTs)) DayMark(dayLabel(e.originServerTs), free: true),
          ColoredBox(
              key: identical(e, quoted) ? target : null,
              color: lit && identical(e, quoted) ? Colors.white.withValues(alpha: 0.18) : Colors.transparent,
              child: Semantics(
                  button: true,
                  onTapHint: tr('go to this message'),
                  child: Padding(padding: const EdgeInsets.only(bottom: 4), child: bubble(e, () => onPick(e))))),
        ],
      ]);
}

/// Der Tag oder ein kurzer Hinweis zwischen den Nachrichten.
class DayMark extends StatelessWidget {
  const DayMark(this.text, {super.key, this.free = false});
  final String text;

  /// Steht auf dunklem Grund und braucht immer eine eigene Fläche.
  final bool free;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (DesignParts.of(context).stream && !free) return RuledLabel(text, color: t.colorScheme.onSurfaceVariant);
    return Center(
        heightFactor: 1,
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: DecoratedBox(
                decoration: BoxDecoration(color: t.colorScheme.surface, borderRadius: BorderRadius.circular(8)),
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: Text(text,
                        textAlign: TextAlign.center,
                        style: t.textTheme.labelMediumStrong?.copyWith(color: t.colorScheme.onSurfaceVariant))))));
  }
}

/// Beschriftung mitten in einer Linie über die ganze Breite.
class RuledLabel extends StatelessWidget {
  const RuledLabel(this.text, {super.key, required this.color, this.line});
  final String text;
  final Color color;
  final Color? line;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 2),
      child: Row(spacing: 10, children: [
        Expanded(child: Divider(height: 1, color: line)),
        Flexible(
            flex: 0,
            child: Text(text,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w600))),
        Expanded(child: Divider(height: 1, color: line)),
      ]));
}

/// Zeigt die Antwortkette von [from] und springt darin zur zitierten Nachricht [quoted].
/// Liefert die Nachricht, die im Verlauf gezeigt werden soll.
Future<Event?> showReplyChain(BuildContext context,
        {required Event from,
        required Event quoted,
        required Timeline timeline,
        required Widget Function(Event event, VoidCallback onTap) bubble}) =>
    showSheet<Event>(context,
        floating: true, builder: (_) => _Chain(from: from, quoted: quoted, timeline: timeline, bubble: bubble));

class _Chain extends StatefulWidget {
  const _Chain({required this.from, required this.quoted, required this.timeline, required this.bubble});
  final Event from, quoted;
  final Timeline timeline;
  final Widget Function(Event event, VoidCallback onTap) bubble;
  @override
  State<_Chain> createState() => _ChainState();
}

class _ChainState extends State<_Chain> {
  final _target = GlobalKey();
  late List<Event> _events = [widget.quoted, widget.from];
  bool _loading = true, _whole = true, _lit = true;
  Timer? _dim;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _dim?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final (:events, :whole) = await replyChain(widget.quoted, widget.timeline);
    if (!mounted) return;
    setState(() {
      _events = [...events, widget.quoted, widget.from];
      _whole = whole;
      _loading = false;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (_target.currentContext case final c? when c.mounted) await Scrollable.ensureVisible(c, alignment: 0.5);
    if (mounted) _dim = Timer(const Duration(milliseconds: 1500), () => setState(() => _lit = false));
  }

  @override
  Widget build(BuildContext context) => Semantics(
      container: true,
      explicitChildNodes: true,
      label: tr('Reply chain'),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_loading) const LinearProgressIndicator(minHeight: 3),
        Flexible(
            child: SingleChildScrollView(
                child: SafeArea(
                    top: false,
                    minimum: const EdgeInsets.only(bottom: 12),
                    child: ChainBubbles(_events,
                        whole: _whole,
                        bubble: widget.bubble,
                        quoted: widget.quoted,
                        target: _target,
                        lit: _lit,
                        onPick: (e) => Navigator.pop(context, e))))),
      ]));
}
