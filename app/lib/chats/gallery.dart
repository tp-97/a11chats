import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/networks.dart';
import '../core/sender.dart';
import '../parts.dart';
import 'emoji_picker.dart';
import 'links.dart';
import 'media.dart';
import 'video.dart';

// Fotos und Videos im Verlauf: einzeln, als Stapel und im Vollbild.

/// Wird als Bild gezeigt.
bool isVisual(Event e) =>
    e.type == EventTypes.Message &&
    !e.redacted &&
    hasFile(e) &&
    (e.messageType == MessageTypes.Image && !isStickerImage(e) || e.messageType == MessageTypes.Video);

/// Ein Video ohne Standbild. Für eines müsste der ganze Film geladen werden.
bool _blank(Event e) => e.messageType == MessageTypes.Video && !e.hasThumbnail;

/// So viele Bilder müssen es sein, damit ein Stapel daraus wird.
const stackFrom = 3;

/// Fasst aufeinanderfolgende Bilder derselben Person zu Stapeln zusammen.
/// [events] und das Ergebnis stehen mit dem Neuesten zuerst.
List<List<Event>> groupMedia(List<Event> events, Event Function(Event) display) {
  final rows = <List<Event>>[];
  var run = <Event>[];
  var captions = 0;
  void close() {
    if (run.length >= stackFrom) {
      rows.add(run);
    } else {
      rows.addAll([for (final e in run) [e]]);
    }
    run = [];
    captions = 0;
  }

  for (final e in events) {
    final d = display(e);
    // Antworten zeigen ihr Zitat, geteilte Beiträge ihren Knopf, Fehlgeschlagenes muss sich einzeln erneut senden lassen.
    if (!isVisual(d) || e.status.isError || e.inReplyToEventId() != null || SharedPost.of(d) != null) {
      close();
      rows.add([e]);
      continue;
    }
    final caption = captionOf(d) == null ? 0 : 1;
    if (run.isNotEmpty) {
      final newer = run.last;
      final joins = newer.senderId == e.senderId &&
          newer.room.id == e.room.id &&
          dayOf(newer.originServerTs) == dayOf(e.originServerTs) &&
          newer.originServerTs.difference(e.originServerTs).abs() <= const Duration(minutes: 10) &&
          // Bei mehreren Texten wäre nicht mehr klar, welcher zu welchem Bild gehört.
          captions + caption <= 1;
      if (!joins) close();
    }
    run.add(e);
    captions += caption;
  }
  close();
  return rows;
}

/// Größe im Verlauf: das ganze Bild in seinem Format, nur extrem schmale
/// oder breite Bilder werden beschnitten.
Size mediaSize(double w, double h, {required double maxWidth, required double maxHeight}) {
  final ratio = (w > 0 && h > 0 ? w / h : 4 / 3).clamp(0.4, 3.0);
  final width = math.min(maxWidth, maxHeight * ratio);
  return Size(width, width / ratio);
}

/// Beim Senden bekommt die Nachricht eine neue Kennung, das Bild soll dabei nicht neu laden.
Key _pictureKey(Event e) => ValueKey(e.transactionId ?? e.eventId);

/// Ein Foto oder Standbild, das seinen Rahmen füllt.
class _Picture extends StatefulWidget {
  const _Picture(this.event, {super.key, required this.size, this.onSize});
  final Event event;
  final Size size;

  /// Meldet das Format, wenn es nicht in der Nachricht steht.
  final ValueChanged<Size>? onSize;
  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  late Future<MatrixFile>? _file = _blank(widget.event) ? null : _load();

  Future<MatrixFile> _load() async {
    final f = await loadAttachment(widget.event, thumbnail: useThumbnail(widget.event));
    final report = widget.onSize;
    if (report != null) {
      try {
        final image = await decodeImageFromList(f.bytes);
        final size = Size(image.width.toDouble(), image.height.toDouble());
        image.dispose();
        if (mounted) report(size);
      } catch (_) {
        // Unlesbares meldet gleich die Anzeige selbst.
      }
    }
    return f;
  }

  Widget _broken() => Center(
      child: IconButton(
          tooltip: tr('Load again'),
          onPressed: () {
            forgetAttachment(widget.event);
            setState(() => _file = _load());
          },
          icon: const Icon(Icons.refresh)));

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final w = info.tryGet<num>('w') ?? 0, h = info.tryGet<num>('h') ?? 0;
    final box = widget.size;
    // Dunkel, damit das Zeichen zum Abspielen darauf zu sehen ist.
    if (_file == null) return SizedBox.fromSize(size: box, child: const ColoredBox(color: Color(0xFF263238)));
    // Nur so groß entpacken, wie das Bild gezeigt wird. Fotos kommen oft in
    // voller Kameraauflösung, das kostet beim Scrollen viel Zeit und Speicher.
    // Ist ein Foto breiter als sein Rahmen, füllt es ihn in der Höhe und
    // braucht entsprechend mehr Breite.
    final wider = w > 0 && h > 0 ? (w / h / box.aspectRatio).clamp(1, 4) : 1;
    final decode = (box.width * wider * MediaQuery.devicePixelRatioOf(context)).round();
    return SizedBox.fromSize(
        size: box,
        child: ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: FutureBuilder(
                future: _file,
                builder: (_, d) => d.hasError
                    ? _broken()
                    : d.data == null
                        ? const Center(child: Busy())
                        : Image.memory(d.data!.bytes,
                            cacheWidth: decode,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => _broken()))));
  }
}

/// Ein einzelnes Bild, das selbst die Sprechblase ist. [below] hängt unten daran.
class MediaFrame extends StatefulWidget {
  const MediaFrame(
      {super.key, required this.event, required this.radius, required this.onOpen, this.above, this.below});
  final Event event;
  final double radius;
  final VoidCallback onOpen;
  final Widget? above, below;
  @override
  State<MediaFrame> createState() => _MediaFrameState();
}

class _MediaFrameState extends State<MediaFrame> {
  Size? _real;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final info = widget.event.infoMap;
        final w = info.tryGet<num>('w')?.toDouble() ?? 0, h = info.tryGet<num>('h')?.toDouble() ?? 0;
        final known = w > 0 && h > 0;
        final size = mediaSize(known ? w : _real?.width ?? 0, known ? h : _real?.height ?? 0,
            maxWidth: math.min(box.maxWidth * 0.83, 400),
            maxHeight: math.min(MediaQuery.sizeOf(context).height * 0.6, 480));
        final video = widget.event.messageType == MessageTypes.Video;
        final gif = isGifVideo(widget.event);
        final length = info.tryGet<num>('duration')?.round() ?? 0, bytes = info.tryGet<int>('size');
        // Ohne Standbild sagt wenigstens die Größe etwas über das Video.
        final facts = [
          if (length > 0) duration(Duration(milliseconds: length)),
          if (_blank(widget.event) && bytes != null) fileSize(bytes),
        ].join(', ');
        final round = Radius.circular(widget.radius);
        return SizedBox(
            width: size.width,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ?widget.above,
              Semantics(
                  image: true,
                  button: true,
                  label: gif ? tr('GIF') : video ? tr('Video') : tr('Photo'),
                  child: GestureDetector(
                      onTap: widget.onOpen,
                      child: ClipRRect(
                          borderRadius: BorderRadius.vertical(
                              top: widget.above == null ? round : Radius.zero,
                              bottom: widget.below == null ? round : Radius.zero),
                          child: Stack(alignment: Alignment.center, children: [
                            _Picture(widget.event,
                                key: _pictureKey(widget.event),
                                size: size,
                                onSize: known ? null : (s) => setState(() => _real = s)),
                            if (gif)
                              Positioned.fill(
                                  child: GifClip(widget.event, key: ValueKey(('gif', _pictureKey(widget.event)))))
                            else if (video)
                              const VideoMark(size: 48),
                            if (video && !gif && facts.isNotEmpty)
                              Positioned(
                                  left: 10,
                                  bottom: 8,
                                  child: Text(facts,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(color: Colors.white, shadows: videoShadow))),
                          ])))),
              ?widget.below,
            ]));
      });
}

/// Mehrere Bilder als Stapel: vorn das erste, dahinter gedreht die nächsten.
class MediaStack extends StatelessWidget {
  const MediaStack(
      {super.key, required this.events, required this.radius, required this.onOpen, this.below});

  /// Ältestes zuerst.
  final List<Event> events;
  final double radius;
  final VoidCallback onOpen;
  final Widget? below;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = math.min(box.maxWidth * 0.45, 210.0);
        // So weit ragen die gedrehten Bilder über das vordere hinaus.
        final edge = side * 0.13;
        Widget card(Event e, BorderRadius shape) => ClipRRect(
            borderRadius: shape,
            child: Stack(alignment: Alignment.center, children: [
              _Picture(e, key: _pictureKey(e), size: Size.square(side)),
              if (e.messageType == MessageTypes.Video) const VideoMark(size: 40),
            ]));
        final round = Radius.circular(radius);
        return Semantics(
            image: true,
            button: true,
            label: tr('{0} photos and videos', [events.length]),
            child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onOpen,
                child: SizedBox(
                    width: side + 2 * edge,
                    child: Stack(children: [
                      for (final (i, e) in events.take(3).indexed.toList().reversed)
                        if (i > 0)
                          Positioned(
                              left: edge,
                              top: edge,
                              child: Transform.rotate(angle: i * math.pi / 18, child: card(e, BorderRadius.all(round)))),
                      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        SizedBox(height: edge),
                        Center(
                            child: card(events.first,
                                BorderRadius.vertical(top: round, bottom: below == null ? round : Radius.zero))),
                        below ?? SizedBox(height: edge),
                      ]),
                    ]))));
      });
}

/// Was sich mit einem geöffneten Bild machen lässt.
class MediaAction {
  const MediaAction(this.icon, this.label, this.run, {this.closes = false, this.apart = false});
  final IconData icon;
  final String label;
  final Future<void> Function() run;

  /// Danach geht es zurück in den Chat.
  final bool closes;

  /// Im Menü durch eine Linie abgesetzt.
  final bool apart;
}

/// Bilder im Vollbild. Zuerst ist nur das Bild zu sehen, ein Tippen blendet
/// oben die Leiste mit Absender, Speichern, Weiterleiten und Menü ein und
/// unten das Antwortfeld mit den Reaktionen. Videos spielen gleich los, bei
/// ihnen kommen Pause und Spulen dazu.
class MediaViewer extends StatefulWidget {
  const MediaViewer(
      {super.key,
      required this.events,
      required this.start,
      required this.display,
      required this.actions,
      required this.older,
      required this.onForward,
      required this.canReply,
      required this.onReply,
      required this.canReact,
      required this.reactions,
      required this.onReact});

  /// Neuestes zuerst. So kommt Älteres hinten dazu und nichts verrutscht.
  final List<Event> events;
  final int start;
  final Event Function(Event) display;
  final List<MediaAction> Function(Event) actions;

  /// Lädt die Bilder vor dem ältesten bekannten, leer am Anfang des Verlaufs.
  final Future<List<Event>> Function(Event oldest) older;
  final Future<void> Function(Event) onForward;
  final bool Function(Event) canReply, canReact;

  /// Schickt eine Antwort auf das Bild. Liefert false, wenn das nicht ging.
  final Future<bool> Function(Event, String text) onReply;

  /// Eigene Reaktionen auf ein Bild.
  final Set<String> Function(Event) reactions;
  final Future<void> Function(Event, String emoji) onReact;

  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  late final _pages = PageController(initialPage: widget.start);
  late final _events = [...widget.events];
  late int _at = widget.start;
  bool _bars = false, _zoomed = false, _loading = false, _complete = false;
  final _fingers = <int>{};
  final _reply = TextEditingController();
  final _replyFocus = FocusNode();

  /// Das Video der gezeigten Seite, sobald es geladen ist. Beim Blättern fängt das nächste an.
  LoadedVideo? _clip;
  bool _unplayable = false;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _system();
    _preload();
    unawaited(_play());
    _replyFocus.addListener(() => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).ignore();
    _clip?.dispose();
    _pages.dispose();
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Beim Weiterleiten liegt eine andere Seite darüber, dort soll nichts weiterreden.
    if (!TickerMode.valuesOf(context).enabled) _clip?.player.pause().ignore();
  }

  Future<void> _play() async {
    final turn = ++_turn;
    _clip?.dispose();
    _clip = null;
    _unplayable = false;
    final e = widget.display(_events[_at]);
    if (e.messageType != MessageTypes.Video) return;
    bool current() => turn == _turn;
    try {
      final clip = await LoadedVideo.load(e, gif: isGifVideo(e));
      if (!mounted || !current()) return clip.dispose();
      setState(() => _clip = clip);
      if (TickerMode.valuesOf(context).enabled) await clip.player.play();
    } catch (e, s) {
      Logs().w('Video cannot be played', e, s);
      if (mounted && current()) setState(() => _unplayable = true);
    }
  }

  /// Der Spieler, wenn es an ihm etwas zu bedienen gibt. GIFs laufen einfach.
  VideoPlayerController? get _controls => isGifVideo(widget.display(_events[_at])) ? null : _clip?.player;

  /// Die Leertaste hält das Video an, außer sie gehört gerade einem Knopf oder dem Text.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final player = _controls;
    if (player == null || !node.hasPrimaryFocus || e.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    if (e is KeyDownEvent) togglePlay(player);
    return KeyEventResult.handled;
  }

  void _system() => SystemChrome.setEnabledSystemUIMode(_bars ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky)
      .ignore();

  void _toggle() {
    // Beim Schreiben schließt ein Tippen aufs Bild erst einmal nur die Tastatur.
    if (_replyFocus.hasFocus) return _replyFocus.unfocus();
    setState(() => _bars = !_bars);
    _system();
  }

  /// Holt Älteres, bevor das letzte bekannte Bild erreicht ist.
  Future<void> _preload() async {
    if (_loading || _complete || _at < _events.length - 3) return;
    _loading = true;
    try {
      final more = await widget.older(_events.last);
      if (!mounted) return;
      if (more.isEmpty) {
        _complete = true;
      } else {
        setState(() => _events.addAll(more));
      }
    } catch (_) {
      // Beim nächsten Wischen erneut versuchen.
    } finally {
      _loading = false;
    }
  }

  void _step(int by) {
    final to = _at + by;
    if (to < 0 || to >= _events.length) return;
    _pages.animateToPage(to, duration: const Duration(milliseconds: 220), curve: Curves.easeOut).ignore();
  }

  Future<void> _send(Event e) async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    _reply.clear();
    _replyFocus.unfocus();
    if (!await widget.onReply(e, text) && mounted && _reply.text.isEmpty) _reply.text = text;
  }

  Future<void> _react(Event e, String emoji) async {
    await widget.onReact(e, emoji);
    if (mounted) setState(() {});
  }

  Future<void> _moreEmojis(Event e) async {
    final pick = await pickReaction(context, e.room, background: _menu);
    if (pick != null) await _react(e, pick);
  }

  void _finger(PointerEvent e, {required bool down}) {
    final before = _fingers.length > 1;
    down ? _fingers.add(e.pointer) : _fingers.remove(e.pointer);
    if (before != _fingers.length > 1) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final event = _events[_at];
    final shown = widget.display(event);
    final post = SharedPost.of(shown);
    final caption = post == null ? captionOf(shown) : post.rest.isEmpty ? null : post.rest;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: CallbackShortcuts(
        bindings: {
          // Beim Schreiben gehören die Pfeiltasten dem Text.
          if (!_replyFocus.hasFocus) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(-1),
          },
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            backgroundColor: Colors.black,
            // Die Tastatur schiebt nur das Antwortfeld hoch, nicht das Bild.
            resizeToAvoidBottomInset: false,
            body: Stack(fit: StackFit.expand, children: [
              Listener(
                onPointerDown: (e) => _finger(e, down: true),
                onPointerUp: (e) => _finger(e, down: false),
                onPointerCancel: (e) => _finger(e, down: false),
                child: GestureDetector(
                  onTap: _toggle,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(dragDevices: PointerDeviceKind.values.toSet(), scrollbars: false),
                    child: PageView.builder(
                      controller: _pages,
                      // Rechts liegt das Neuere, wie im Verlauf weiter unten.
                      reverse: true,
                      allowImplicitScrolling: true,
                      // Im vergrößerten Bild und mit zwei Fingern wird nicht geblättert.
                      physics: _zoomed || _fingers.length > 1 ? const NeverScrollableScrollPhysics() : null,
                      itemCount: _events.length,
                      onPageChanged: (i) {
                        setState(() => (_at = i, _zoomed = false));
                        unawaited(_preload());
                        unawaited(_play());
                      },
                      itemBuilder: (_, i) => _FullMedia(
                          key: ValueKey(_events[i].eventId),
                          event: widget.display(_events[i]),
                          current: i == _at,
                          clip: i == _at ? _clip : null,
                          unplayable: i == _at && _unplayable,
                          bars: _bars,
                          onRetry: () => setState(() => unawaited(_play())),
                          onZoom: (z) => i == _at && z != _zoomed ? setState(() => _zoomed = z) : null),
                    ),
                  ),
                ),
              ),
              if (_bars) ...[
                Positioned(left: 0, right: 0, top: 0, child: _top(context, event)),
                Positioned(left: 0, right: 0, bottom: 0, child: _bottom(context, event, caption, post)),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  static const _bar = Color(0xFF0B1014), _menu = Color(0xFF111A1F), _field = Color(0xFF1F272C);
  static const _soft = Color(0xFF9BA5AA);

  Widget _top(BuildContext context, Event e) {
    final t = Theme.of(context).textTheme;
    return AppBar(
      backgroundColor: _bar,
      foregroundColor: Colors.white,
      shape: const Border(bottom: BorderSide(color: Colors.white12)),
      systemOverlayStyle: SystemUiOverlayStyle.light,
      titleSpacing: 0,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(e.senderLabel,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(color: Colors.white)),
        Text('${dayLabel(e.originServerTs)}, ${clock(e.originServerTs)}',
            style: t.bodySmall?.copyWith(color: Colors.white70)),
      ]),
      actions: [
        IconButton(
            tooltip: tr('Save'),
            icon: const Icon(Icons.download_outlined),
            onPressed: () => saveAttachment(context, widget.display(e))),
        if (e.status.isSent)
          IconButton(
              tooltip: tr('Forward'),
              // Doppelpfeil nach rechts, wie in WhatsApp.
              icon: Transform.flip(flipX: true, child: const Icon(Icons.reply_all)),
              onPressed: () => unawaited(widget.onForward(e))),
        PopupMenuButton<MediaAction>(
            tooltip: tr('More'),
            color: _menu,
            position: PopupMenuPosition.under,
            constraints: const BoxConstraints(minWidth: 230),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            onSelected: (a) {
              if (a.closes) Navigator.pop(context);
              unawaited(a.run().whenComplete(() => mounted ? setState(() {}) : null));
            },
            itemBuilder: (_) => [
                  for (final a in widget.actions(e)) ...[
                    if (a.apart) const PopupMenuDivider(color: Colors.white12),
                    PopupMenuItem(
                        value: a,
                        height: 54,
                        child: Row(spacing: 18, children: [
                          Icon(a.icon, color: _soft),
                          Flexible(child: Text(a.label, style: t.bodyLarge?.copyWith(color: Colors.white))),
                        ])),
                  ]
                ]),
      ],
    );
  }

  Widget _bottom(BuildContext context, Event e, String? caption, SharedPost? post) {
    final style = Theme.of(context).textTheme.bodyLarge?.copyWith(color: Colors.white);
    final reply = widget.canReply(e), react = widget.canReact(e);
    final player = _controls;
    if (caption == null && post == null && !reply && !react && player == null) return const SizedBox();
    final mine = react ? widget.reactions(e) : const <String>{};
    return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ColoredBox(
            color: _bar,
            child: SafeArea(
                top: false,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (player != null)
                    Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: SeekBar(player, key: ObjectKey(player))),
                  if (caption != null)
                    ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.25),
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: Text.rich(TextSpan(children: linkSpans(caption, style)), style: style))),
                  if (post != null)
                    Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: Align(
                            alignment: Alignment.centerLeft, child: PostButton(post, color: Colors.white))),
                  if (reply || react)
                    Padding(
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                        child: Material(
                            color: _field,
                            borderRadius: BorderRadius.circular(26),
                            clipBehavior: Clip.antiAlias,
                            child: ListenableBuilder(
                                listenable: _reply,
                                builder: (context, _) => Row(children: [
                                      if (reply)
                                        Expanded(
                                            child: TextField(
                                                controller: _reply,
                                                focusNode: _replyFocus,
                                                minLines: 1,
                                                maxLines: 4,
                                                style: style,
                                                cursorColor: Colors.white,
                                                textCapitalization: TextCapitalization.sentences,
                                                decoration: InputDecoration(
                                                    hintText: tr('Reply'),
                                                    hintStyle: style?.copyWith(color: _soft),
                                                    border: InputBorder.none,
                                                    contentPadding:
                                                        const EdgeInsets.symmetric(horizontal: 18, vertical: 14))))
                                      else
                                        const Spacer(),
                                      if (_reply.text.trim().isNotEmpty)
                                        IconButton(
                                            tooltip: tr('Send'),
                                            color: Colors.white,
                                            onPressed: () => _send(e),
                                            icon: const Icon(Icons.send_rounded))
                                      else if (react) ...[
                                        // Eigene Reaktionen sind hinterlegt, nochmal tippen nimmt sie zurück.
                                        for (final emoji in {...e.room.reactions(const ['❤️', '👍']), ...mine}.where((k) => !k.startsWith('mxc://')).take(4))
                                          IconButton(
                                              tooltip: tr('React with {0}', [emoji]),
                                              isSelected: mine.contains(emoji),
                                              style: mine.contains(emoji)
                                                  ? IconButton.styleFrom(backgroundColor: Colors.white24)
                                                  : null,
                                              onPressed: () => _react(e, emoji),
                                              icon: Text(emoji, style: const TextStyle(fontSize: 22))),
                                        IconButton(
                                            tooltip: tr('More reactions'),
                                            color: Colors.white,
                                            onPressed: () => _moreEmojis(e),
                                            icon: const Icon(Icons.add_reaction_outlined)),
                                      ],
                                      const SizedBox(width: 6),
                                    ])))),
                ]))));
  }
}

/// Eine Seite im Vollbild: das ganze Bild oder Video, mit zwei Fingern vergrößerbar.
class _FullMedia extends StatefulWidget {
  const _FullMedia(
      {super.key,
      required this.event,
      required this.current,
      required this.clip,
      required this.unplayable,
      required this.bars,
      required this.onRetry,
      required this.onZoom});
  final Event event;

  /// Ist diese Seite zu sehen? Die daneben sind schon da, spielen aber nichts ab.
  final bool current;
  final LoadedVideo? clip;
  final bool unplayable, bars;
  final VoidCallback onRetry;
  final ValueChanged<bool> onZoom;
  @override
  State<_FullMedia> createState() => _FullMediaState();
}

class _FullMediaState extends State<_FullMedia> {
  final _view = TransformationController();
  bool get _video => widget.event.messageType == MessageTypes.Video;

  /// Längste Seite in Bildpunkten. Das reicht auch vergrößert für jeden Bildschirm.
  static const _longest = 4096;

  // Bis das Original da ist, steht dort das Bild aus dem Verlauf.
  late final Future<MatrixFile>? _preview =
      _blank(widget.event) ? null : loadAttachment(widget.event, thumbnail: useThumbnail(widget.event));
  late Future<MatrixFile>? _full = _video ? _preview : loadAttachment(widget.event);
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _view.addListener(() {
      final z = _view.value.getMaxScaleOnAxis() > 1.01;
      if (z == _zoomed) return;
      setState(() => _zoomed = z);
      widget.onZoom(z);
    });
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  Widget _broken() => Center(
      child: IconButton(
          tooltip: tr('Load again'),
          color: Colors.white,
          onPressed: () {
            forgetAttachment(widget.event);
            setState(() => _full = loadAttachment(widget.event));
          },
          icon: const Icon(Icons.refresh)));

  @override
  Widget build(BuildContext context) => Semantics(
      image: true,
      label: '${_video ? tr('Video') : tr('Photo')}, ${dayLabel(widget.event.originServerTs)}',
      child: Stack(fit: StackFit.expand, children: [
        InteractiveViewer(
            transformationController: _view,
            maxScale: 6,
            panEnabled: _zoomed,
            child: SizedBox.expand(
                child: Stack(fit: StackFit.expand, children: [
                  FutureBuilder(
                      future: _preview,
                      builder: (_, small) => FutureBuilder(
                          future: _full,
                          builder: (_, full) {
                            final bytes = full.data?.bytes ?? small.data?.bytes;
                            // Beim Video zeigt schon [_player], dass es lädt oder nicht geht.
                            if (bytes == null && _video) return const SizedBox();
                            if (bytes == null) {
                              return full.hasError ? _broken() : const Center(child: Busy());
                            }
                            // Kamerabilder mit 50 Megapixeln belegen entpackt 200 MB, und drei Seiten sind zugleich da.
                            return Image(
                                image: ResizeImage(MemoryImage(bytes),
                                    width: _longest, height: _longest, policy: ResizeImagePolicy.fit),
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) => _video ? const SizedBox() : _broken());
                          })),
                  // Das Standbild bleibt darunter, bis das erste Bild des Videos da ist.
                  if (widget.clip?.player case final p?)
                    Center(child: AspectRatio(aspectRatio: p.value.aspectRatio, child: VideoPlayer(p))),
                ]))),
        if (_video) Center(child: _player(context)),
      ]));

  /// Was über dem Video liegt: Laden, Knopf zum Abspielen oder was sich tun lässt, wenn es nicht geht.
  Widget _player(BuildContext context) {
    if (!widget.current) return isGifVideo(widget.event) ? const SizedBox() : const VideoMark(size: 64);
    final player = widget.clip?.player;
    if (player == null) return widget.unplayable ? _failed(context) : const Busy();
    return ValueListenableBuilder(
        valueListenable: player,
        builder: (context, v, _) => v.hasError
            ? _failed(context)
            : isGifVideo(widget.event)
                ? const SizedBox()
                : PlayButton(player, shown: widget.bars));
  }

  Widget _failed(BuildContext context) => DecoratedBox(
      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(18)),
      child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
            Text(tr('The video can\'t be played.'),
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
            FilledButton.icon(
                onPressed: () => saveAttachment(context, widget.event),
                icon: const Icon(Icons.download_outlined),
                label: Text(tr('Save video'))),
            TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: widget.onRetry,
                child: Text(tr('Load again'))),
          ])));
}
