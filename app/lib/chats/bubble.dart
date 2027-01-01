import 'package:matrix/matrix.dart' hide Visibility;
import 'package:material_ui/material_ui.dart';

import '../core/call.dart';
import '../core/format.dart';
import '../core/networks.dart';
import '../core/place.dart';
import '../core/poll.dart';
import '../core/reactions.dart';
import '../core/sender.dart';
import '../motion.dart';
import '../parts.dart';
import '../theme.dart';
import 'avatar.dart';
import 'gallery.dart';
import 'link_preview.dart';
import 'links.dart';
import 'media.dart';
import 'place_card.dart';
import 'swipe.dart';
import '../core/i18n.dart';

/// Aufsteigend, damit ein Stapel den schlechtesten Stand zeigen kann.
enum _Progress { failed, sent, delivered, read }

/// Wie weit die anderen in einem Verlauf sind. Wird einmal je Aufbau der Liste
/// berechnet und nicht für jede eigene Nachricht neu durch den ganzen Verlauf.
class ReadReceipts {
  ReadReceipts(Timeline t) {
    final own = t.room.client.userID;
    final state = t.room.receiptState;
    final seen = <String>{
      for (final MapEntry(:key, :value) in [...state.global.otherUsers.entries, ...?state.mainThread?.otherUsers.entries])
        if (key != own) value.eventId,
    };
    for (final (i, e) in t.events.indexed) {
      _index[e.eventId] = i;
      if (_read == null && seen.contains(e.eventId)) _read = i;
      if (_answer == null && e.type == EventTypes.Message && e.senderId != own) _answer = i;
    }
  }
  final _index = <String, int>{};

  /// Stelle der neuesten Nachricht mit einer Lesebestätigung der anderen und
  /// der neuesten Nachricht von jemand anderem. 0 ist die neueste im Verlauf.
  int? _read, _answer;

  int _at(Event e) => _index[e.eventId] ?? _index.length;

  /// Was gelesen wurde, gilt auch für alles davor.
  bool read(Event e) => _read != null && _read! <= _at(e);

  /// Wer später geschrieben hat, hat die Nachricht bekommen.
  bool answered(Event e) => _answer != null && _answer! < _at(e);
}

class MessageBubble extends StatelessWidget {
  const MessageBubble(
      {super.key,
      required this.event,
      this.stack = const [],
      required this.timeline,
      required this.receipts,
      required this.theme,
      required this.first,
      this.last = true,
      required this.showName,
      this.network,
      this.showNetwork = false,
      this.transcript,
      this.wording = false,
      this.onWording,
      this.translation,
      this.collapsed = false,
      this.bookmarked = false,
      this.selectable = false,
      this.free = false,
      this.title,
      this.onName,
      this.onLive,
      this.quoting = true,
      this.onQuote,
      required this.onReply,
      this.onActions,
      this.onTap,
      required this.onOpen,
      required this.onReact});
  final Event event;

  /// Alle Bilder eines Stapels, ältestes zuerst. [event] ist dann das erste.
  final List<Event> stack;
  final Timeline timeline;
  final ReadReceipts receipts;
  final ThemeSettings theme;

  /// Erste Nachricht einer Folge derselben Person.
  final bool first;

  /// Ob darunter eine andere Person schreibt oder ein neuer Tag beginnt.
  final bool last;
  final bool showName;

  /// Netzwerk, wenn mehrere Chats zusammen angezeigt werden. Der Screenreader
  /// nennt es an jeder Nachricht, sichtbar ist nur das Logo, wo es wechselt.
  final NetworkStyle? network;
  final bool showNetwork;
  final String? transcript;

  /// Zeigt [transcript] den Wortlaut? [onWording] wechselt zur Kurzfassung und zurück, falls es eine gibt.
  final bool wording;
  final VoidCallback? onWording;

  /// Übersetzung, die jemand angefordert hat. Sie steht unter dem Original.
  final String? translation;

  /// Linkvorschauen in diesem Chat nur einzeilig zeigen.
  final bool collapsed;
  final bool bookmarked;

  /// Der Text lässt sich markieren und kopieren. Das braucht langes Drücken, [onActions] bleibt dann leer.
  final bool selectable;

  /// Steht außerhalb des Verlaufs auf dunklem Grund. Ohne Blase braucht sie dort eine eigene Fläche.
  final bool free;

  /// Name des Gegenübers in einem Einzelchat, falls die Nachricht ihn zeigt.
  final String? title;

  /// Tipp auf den Namen über der Nachricht.
  final VoidCallback? onName;

  /// Öffnet den Chat in der Original-App, für Live-Standorte.
  final VoidCallback? onLive;

  /// Zeigt die zitierte Nachricht. In der Antwortkette steht sie schon darüber.
  final bool quoting;

  /// Springt zur zitierten Nachricht oder öffnet die Antwortkette.
  final VoidCallback? onQuote;
  final VoidCallback? onReply;
  final VoidCallback? onActions;

  /// Tipp irgendwo auf die Nachricht. Dann reagiert nichts darin selbst.
  final VoidCallback? onTap;

  /// Öffnet ein Foto oder Video im Vollbild.
  final VoidCallback onOpen;
  final void Function(Event event, String key) onReact;

  List<Event> get _all => stack.isEmpty ? [event] : stack;

  bool get _own => event.senderId == event.room.client.userID;

  /// Wie weit eine eigene Nachricht gekommen ist. Was danach gelesen wurde, gilt
  /// auch für sie, und wer später antwortet, hat sie bekommen.
  _Progress _progressOf(Event event) {
    if (receipts.read(event)) return _Progress.read;
    var delivered = event.room.isDirectChat && receipts.answered(event);
    for (final e in event.aggregatedEvents(timeline, RelationshipTypes.reference)) {
      if (e.type != 'com.beeper.message_send_status') continue;
      if ('${e.content['status']}'.startsWith('FAIL')) return _Progress.failed;
      if (e.content['delivered_to_users'] case final List<Object?> users when users.isNotEmpty) delivered = true;
    }
    return delivered ? _Progress.delivered : _Progress.sent;
  }

  _Progress get _progress =>
      _all.map(_progressOf).reduce((a, b) => a.index < b.index ? a : b);

  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context), page = outer.colorScheme;
    final stream = DesignParts.of(context).stream, floating = DesignParts.of(context).floating;
    final bg = stream ? Colors.transparent : _own ? theme.ownBubble(page) : theme.otherBubble(page);
    // In der Blase gelten Farben, die auf ihr zu lesen sind. Daneben gelten die der Seite.
    final t = stream ? outer : onColor(outer, bg);
    final s = t.colorScheme;
    final dark = s.brightness == Brightness.dark;
    final fg = s.onSurface;
    final loose = !stream && (!identical(t, outer) || ChatBackdrop.busyOf(context));
    final display = event.getDisplayEvent(timeline);
    final edited = event.hasAggregatedEvents(timeline, RelationshipTypes.edit) && lostMedia(display) == null;
    final reactions = <String, ({int count, bool mine, Event on})>{};
    for (final e in _all) {
      for (final r in e.aggregatedEvents(timeline, RelationshipTypes.reaction)) {
        final k = reactionKey(r);
        if (k == null || r.redacted) continue;
        final old = reactions[k];
        final mine = r.senderId == event.room.client.userID;
        // Antippen nimmt die eigene Reaktion dort zurück, wo sie steht.
        reactions[k] = (count: (old?.count ?? 0) + 1, mine: (old?.mine ?? false) || mine, on: mine ? e : old?.on ?? e);
      }
    }
    final big = Radius.circular(theme.radius);
    // Die Ecke oben zeigt sonst den Anfang, in Gruppen rücken die Blasen dort zusammen.
    final small = Radius.circular(theme.joined ? 5 : 3);
    final top = first != theme.joined && !floating ? small : big, bottom = theme.joined && !last ? small : big;
    final meta = t.textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.7));
    final sticker = hasFile(display) && isStickerImage(display) && !event.redacted;
    final link = event.redacted ? null : LinkPreview.of(display);
    final text = _isText(display);
    final post = SharedPost.of(display);
    final visual = !event.redacted && isVisual(display);
    final at = _all.last.originServerTs;
    final quote = quoting && event.inReplyToEventId() != null;
    final info = Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
      if (network case final n? when showNetwork) NetworkLogo(n, size: 12),
      if (bookmarked) Icon(Icons.bookmark, size: 13, color: meta?.color, semanticLabel: tr('Bookmarked')),
      if (edited) Text(tr('edited'), style: meta),
      Text(clock(at),
          style: meta,
          semanticsLabel: switch (network) {
            final n? => '${clock(at)}, ${tr('via {0}', [n.name])}',
            _ => null,
          }),
      if (_own) _status(s, fg),
    ]);

    // Ohne Blasen steht die Uhrzeit der ersten Nachricht oben neben dem Namen.
    final end = stream && first ? null : info;

    final name = showName && first && !_own && !stream
        ? Semantics(
            button: onName != null,
            onTapHint: onName == null ? null : tr('show preview'),
            child: InkWell(
                onTap: onName,
                child: Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(event.senderFromMemoryOrFallback.calcDisplayname(),
                        style: t.textTheme.labelLargeStrong?.copyWith(color: _nameColor(dark))))))
        : null;
    final quoted = quote ? _Quote(event: event, timeline: timeline, color: fg, onTap: onQuote) : null;

    final body = _timed(text && post == null ? end : null, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ?name,
      ?quoted,
      if (link != null) LinkPreviewCard(event: event, preview: link, color: fg, small: collapsed),
      if (text && post != null) ...[
        if (post.rest.isNotEmpty) _text(post.rest, t, fg),
        ?_translated(t, fg),
        _postBar(post, fg, end),
      ] else if (text && translation != null) ...[
        _text(display.plaintextBody, t, fg),
        _translated(t, fg, end)!,
      ] else if (text)
        _text(display.plaintextBody, t, fg, end)
      else ...[
        _content(display, t, fg),
        if (transcript != null)
          ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: _linked(transcript!, t.textTheme.bodyMedium?.copyWith(color: fg))),
        if (transcript != null && onWording != null)
          Semantics(
              button: true,
              child: InkWell(
                  onTap: onWording,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(wording ? tr('Show short version') : tr('Show full transcript'),
                          style: t.textTheme.labelMedium?.copyWith(color: s.primary))))),
        if (_translated(t, fg) case final x?)
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 280), child: x),
        if (post != null)
          _postBar(post, fg, end)
        else if (end != null)
          Align(alignment: Alignment.centerRight, child: end),
      ],
    ]));

    Widget held(Widget child) => GestureDetector(
        // Ohne Blase zählt die ganze Zeile, auch rechts neben kurzem Text.
        behavior: stream ? HitTestBehavior.opaque : null,
        onLongPress: onActions,
        onSecondaryTap: onActions,
        // Sonst gälte ein Tipp auf die Blase als Tipp daneben und schlösse das Menü.
        onTap: selectable ? () {} : null,
        excludeFromSemantics: selectable,
        child: child);

    return Swipe(
      key: ValueKey('s${event.eventId}'),
      direction: onReply == null ? DismissDirection.none : DismissDirection.startToEnd,
      threshold: 0.3,
      background: Container(
          alignment: Alignment.centerLeft, padding: const EdgeInsets.only(left: 20), child: const Icon(Icons.reply)),
      onSwipe: (_) async => onReply?.call(),
      child: Align(
        alignment: _own && !stream ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, first ? (stream ? 12 : 8) : 2, 12, 0),
          child: _whole((stream ? held : (Widget w) => w)(_beside(context, info, Column(crossAxisAlignment: _own && !stream ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
            (stream ? (Widget w) => w : held)(
              Theme(data: t, child: visual
                  ? _visual(t, bg, fg, end, name: name, quote: quoted, loose: loose)
                  : stream
                      ? SizedBox(width: double.infinity, child: body)
                      : Container(
                constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width * 0.8).clamp(0, 520)),
                padding: sticker ? EdgeInsets.zero : const EdgeInsets.fromLTRB(10, 6, 10, 5),
                decoration: BoxDecoration(
                    color: sticker ? Colors.transparent : bg,
                    borderRadius: BorderRadius.only(
                        topLeft: _own ? big : top,
                        topRight: _own ? top : big,
                        bottomLeft: _own ? big : bottom,
                        bottomRight: _own ? bottom : big),
                    boxShadow: sticker || page.brightness == Brightness.dark || theme.joined
                        ? null
                        : floating
                            ? const [BoxShadow(color: Color(0x14000000), offset: Offset(0, 2), blurRadius: 8)]
                            : [BoxShadow(color: Colors.black.withValues(alpha: 0.08), offset: const Offset(0, 1), blurRadius: 1)]),
                // Ein Zitat und die Uhrzeit unter Medien gehen über die ganze Blase.
                // Dafür muss erst ihre Breite feststehen, was einen zweiten
                // Durchgang kostet. Reiner Text kommt ohne aus.
                child: _intrinsic(
                  !text || quote || post != null,
                  body,
                ),
              )),
            ),
            Unfold(
                pop: true,
                child: reactions.isEmpty
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: FoldList(
                            axis: Axis.horizontal,
                            alignment: Alignment.center,
                            pop: true,
                            builder: (list) => Wrap(spacing: 4, children: list),
                            children: [
                              for (final MapEntry(:key, :value) in reactions.entries)
                                InkWell(
                                    key: ValueKey(key),
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => onReact(value.on, key),
                                    child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                            color: value.mine
                                                ? page.secondaryContainer
                                                : stream
                                                    ? page.surfaceContainerHighest
                                                    : page.surface,
                                            borderRadius: BorderRadius.circular(10)),
                                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                                          key.startsWith('mxc://') ? _customEmoji(Uri.parse(key)) : Flexible(child: Text(key)),
                                          Unfold(
                                              axis: Axis.horizontal,
                                              child: value.count < 2
                                                  ? null
                                                  : Padding(
                                                      padding: const EdgeInsets.only(left: 4),
                                                      child: Swap(
                                                          slide: const Offset(0, 0.6),
                                                          child: Text(key: ValueKey(value.count), '${value.count}')))),
                                        ]))),
                            ]))),
          ])))),
        ),
      ),
    );
  }

  /// Ohne Blasen: links das Bild, darüber Name und Uhrzeit, beides nur am Anfang einer Folge.
  Widget _beside(BuildContext context, Widget info, Widget content) {
    if (!DesignParts.of(context).stream) return content;
    final t = Theme.of(context), s = t.colorScheme;
    final sender = event.senderFromMemoryOrFallback, group = event.room.isGroup;
    final name = _own ? tr('You') : (group ? null : title) ?? sender.calcDisplayname();
    final face = A11Avatar(
        client: event.room.client,
        name: name,
        uri: sender.avatarUrl ?? (_own || group ? null : event.room.avatar),
        size: 34);
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 34, child: first ? GestureDetector(onTap: onName, child: face) : null),
      const SizedBox(width: 10),
      Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (first)
          Row(crossAxisAlignment: CrossAxisAlignment.center, spacing: 8, children: [
            Flexible(
                child: Semantics(
                    button: onName != null,
                    onTapHint: onName == null ? null : tr('show preview'),
                    child: InkWell(
                        onTap: onName,
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: _own
                                    ? s.primary
                                    : group
                                        ? _nameColor(s.brightness == Brightness.dark)
                                        : s.onSurface))))),
            info,
          ]),
        content,
      ])),
    ]);
    return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: free
            ? Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: s.surface, borderRadius: BorderRadius.circular(8)),
                child: row)
            : row);
  }

  Widget _whole(Widget child) =>
      onTap == null ? child : GestureDetector(onTap: onTap, child: AbsorbPointer(child: child));

  /// Telegram und Discord kennen eigene Emojis, die als Bild kommen.
  Widget _customEmoji(Uri uri) {
    final blank = Icon(Icons.emoji_emotions_outlined, size: 18, semanticLabel: tr('Custom emoji'));
    return FutureBuilder(
        initialData: readyAvatar(uri),
        future: loadAvatar(event.room.client, uri),
        builder: (_, d) => d.data == null
            ? blank
            : Image.memory(d.data!,
                width: 18,
                height: 18,
                gaplessPlayback: true,
                semanticLabel: tr('Custom emoji'),
                errorBuilder: (_, _, _) => blank));
  }

  /// Die Uhrzeit liegt unten rechts in der Blase, nicht am Ende des Textes: Zitat,
  /// Name oder Linkvorschau können breiter sein als er.
  static Widget _timed(Widget? info, Widget child) =>
      info == null ? child : Stack(children: [child, Positioned(right: 0, bottom: 0, child: info)]);

  static Widget _intrinsic(bool on, Widget child) => on ? IntrinsicWidth(child: child) : child;

  /// Feste Farbe je Person, damit Gruppen übersichtlich bleiben.
  Color _nameColor(bool dark) => HSLColor.fromAHSL(
          1, (event.senderId.hashCode.abs() % 12) * 30.0, 0.55, dark ? 0.7 : 0.34)
      .toColor();

  Widget _status(ColorScheme s, Color fg) {
    final failed = (Icons.error_outline, tr('not sent'), s.error);
    final (icon, label, color) = switch (event.status) {
      EventStatus.error => failed,
      _ when _all.any((e) => e.status.isSending) => (Icons.schedule, tr('sending'), fg),
      _ => switch (_progress) {
          _Progress.failed => failed,
          _Progress.sent => (Icons.done, tr('sent'), fg),
          _Progress.delivered => (Icons.done_all, tr('delivered'), fg),
          _Progress.read => (
              Icons.done_all,
              tr('read'),
              s.brightness == Brightness.dark ? const Color(0xFF5CC8FF) : logoBlue
            ),
        },
    };
    return Swap(scale: 0.7, child: Icon(key: ValueKey(label), icon, size: 15, color: color, semanticLabel: label));
  }

  Widget _content(Event e, ThemeData t, Color fg) {
    final style = t.textTheme.bodyLarge?.copyWith(color: fg);
    final soft = style?.copyWith(fontStyle: FontStyle.italic, color: fg.withValues(alpha: 0.75));
    if (event.redacted) return Text(tr('Message deleted'), style: soft);
    if (e.type == EventTypes.Encrypted || e.messageType == MessageTypes.BadEncrypted) {
      return Text(tr('This message can\'t be decrypted yet.'), style: soft);
    }
    if (hasFile(e)) {
      final media = MediaContent(event: e, color: fg);
      final caption = SharedPost.of(e)?.rest ?? captionOf(e) ?? '';
      if (caption.isEmpty) return media;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        media,
        const SizedBox(height: 6),
        _text(caption, t, fg),
      ]);
    }
    if (lostMedia(e) case final lost?) {
      // Nach einer Leerzeile folgt die Bildunterschrift.
      final caption = e.text.split('\n\n').skip(1).join('\n\n');
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
          Icon(Icons.hide_image_outlined, size: 20, color: soft?.color),
          Flexible(child: Text(lost, style: soft)),
        ]),
        if (caption.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: _linked(caption, style)),
      ]);
    }
    if (Call.of(e) case final call?) {
      return Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
        Icon(
            switch (call.state) {
              CallStage.missed => call.own ? Icons.call_missed_outgoing : Icons.call_missed,
              CallStage.declined => Icons.call_end_outlined,
              _ when call.video => Icons.videocam_outlined,
              CallStage.ringing => call.own ? Icons.call_made : Icons.call_received,
              _ => Icons.call_outlined,
            },
            size: 20,
            color: call.state == CallStage.missed && !call.own ? t.colorScheme.error : fg),
        Flexible(child: Text(call.label, style: style)),
      ]);
    }
    if (Poll.of(e) case final poll?) return PollContent(event: event, poll: poll, timeline: timeline, color: fg);
    if (Place.of(e) case final place?) return PlaceCard(event: event, place: place, color: fg, onLive: onLive);
    return _linked(e.text, style);
  }

  bool _isText(Event e) =>
      !event.redacted &&
      e.type == EventTypes.Message &&
      e.messageType != MessageTypes.BadEncrypted &&
      !hasFile(e) &&
      Call.of(e) == null &&
      Poll.of(e) == null &&
      Place.of(e) == null &&
      lostMedia(e) == null;

  /// Fotos und Videos sind selbst die Blase, ohne Rand. Ein Zitat hängt oben
  /// daran, der mitgeschickte Text unten. Ohne Text steht die Uhrzeit darunter.
  Widget _visual(ThemeData t, Color bg, Color fg, Widget? info, {Widget? name, Widget? quote, bool loose = false}) {
    // Name und Uhrzeit stehen ohne Text neben dem Bild. Ist der Hintergrund dort unruhig, bekommen sie die Farbe der Blase.
    Widget grounded(Widget w) => !loose
        ? w
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: w);
    final shown = [for (final e in _all) e.getDisplayEvent(timeline)];
    final (caption, link, post) = shown
            .map((e) => (captionOf(e), LinkPreview.of(e), SharedPost.of(e)))
            .where((c) => c.$1 != null)
            .firstOrNull ??
        (null, null, null);
    final round = Radius.circular(theme.radius);
    final side = theme.stream ? 0.0 : 10.0;
    final below = caption == null
        ? null
        : Container(
            padding: EdgeInsets.fromLTRB(side, 6, side, 5),
            decoration: BoxDecoration(
                color: bg,
                borderRadius:
                    BorderRadius.vertical(top: stack.isEmpty ? Radius.zero : round, bottom: round)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (link != null) LinkPreviewCard(event: event, preview: link, color: fg, small: collapsed),
              if (post != null) ...[
                if (post.rest.isNotEmpty) _text(post.rest, t, fg),
                ?_translated(t, fg),
                _postBar(post, fg, info),
              ] else if (translation != null) ...[
                _text(caption, t, fg),
                SizedBox(width: double.infinity, child: _timed(info, _translated(t, fg, info)!)),
              ] else
                SizedBox(width: double.infinity, child: _timed(info, _text(caption, t, fg, info))),
            ]));
    final above = quote == null
        ? null
        : Container(
            padding: EdgeInsets.fromLTRB(side, 6, side, 0),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.vertical(top: round)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [?name, quote]));
    return Column(crossAxisAlignment: _own && !theme.stream ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
      if (above == null && name != null) Padding(padding: EdgeInsets.only(bottom: loose ? 2 : 0), child: grounded(name)),
      if (stack.isEmpty)
        MediaFrame(event: shown.first, radius: theme.radius, onOpen: onOpen, above: above, below: below)
      else
        MediaStack(events: shown, radius: theme.radius, onOpen: onOpen, below: below),
      if (below == null && info != null) Padding(padding: const EdgeInsets.only(top: 3), child: grounded(info)),
    ]);
  }

  Widget? _translated(ThemeData t, Color fg, [Widget? info]) {
    final words = translation;
    if (words == null) return null;
    return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Translation'), style: t.textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.7))),
          _text(words, t, fg, info),
        ]));
  }

  /// Knopf zum Beitrag, rechts daneben die Uhrzeit. Ist es zu eng, steht sie darunter.
  Widget _postBar(SharedPost post, Color fg, Widget? info) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 12,
          overflowSpacing: 4,
          children: [PostButton(post, color: fg), ?info]));

  Widget _linked(String text, TextStyle? style) =>
      _marking(Text.rich(TextSpan(children: linkSpans(text, style)), style: style));

  /// Jeder Text für sich, damit Name, Uhrzeit und Knöpfe nicht mitkopiert werden.
  Widget _marking(Widget text) => selectable ? SelectionArea(child: text) : text;

  /// Mit [info] bleibt am Ende Platz für die Uhrzeit, die unten rechts darüberliegt.
  Widget _text(String text, ThemeData t, Color fg, [Widget? info]) {
    final style = t.textTheme.bodyLarge?.copyWith(color: fg);
    return _marking(Text.rich(
        TextSpan(children: [
          ...linkSpans(text, style),
          if (info != null)
            WidgetSpan(
                child: SelectionContainer.disabled(
                    child: ExcludeSemantics(
                        child: Visibility.maintain(
                            visible: false, child: Padding(padding: const EdgeInsets.only(left: 10), child: info))))),
        ]),
        style: style));
  }
}

class _Quote extends StatefulWidget {
  const _Quote({required this.event, required this.timeline, required this.color, this.onTap});
  final Event event;
  final Timeline timeline;
  final Color color;
  final VoidCallback? onTap;
  @override
  State<_Quote> createState() => _QuoteState();
}

/// Die zitierte Nachricht wird einmal gesucht, nicht bei jedem Neuaufbau.
class _QuoteState extends State<_Quote> {
  late Future<Event?> _reply = widget.event.getReplyEvent(widget.timeline);

  @override
  void didUpdateWidget(_Quote old) {
    super.didUpdateWidget(old);
    if (old.event.inReplyToEventId() != widget.event.inReplyToEventId() || old.timeline != widget.timeline) {
      _reply = widget.event.getReplyEvent(widget.timeline);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
      future: _reply,
      builder: (context, d) {
        final color = widget.color;
        final e = d.data?.getDisplayEvent(widget.timeline);
        final t = Theme.of(context).textTheme;
        return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Semantics(
                button: widget.onTap != null,
                onTapHint: widget.onTap == null ? null : tr('go to this message'),
                child: Material(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                        onTap: widget.onTap,
                        child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(e?.senderLabel ?? '…',
                                  style: t.labelMediumStrong?.copyWith(color: color)),
                              Text(e == null ? '' : preview(e),
                                  maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: color)),
                            ]))))));
      });
}
