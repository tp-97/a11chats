import 'dart:async';

import 'package:intl/intl.dart';
import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:material_ui/material_ui.dart';

import '../core/call.dart';
import '../core/format.dart';
import '../core/fuzzy.dart';
import '../core/history.dart';
import '../core/i18n.dart';
import '../core/networks.dart';
import '../core/poll.dart';
import '../core/search.dart';
import '../core/sender.dart';
import '../motion.dart';
import '../parts.dart';
import 'avatar.dart';
import 'media.dart';

/// Auswahl, welche Art von Nachricht gesucht wird.
List<Widget> kindChips(Kind now, ValueChanged<Kind> onChanged) => [
      for (final (kind, label) in [
        (Kind.media, tr('Photos and videos')),
        (Kind.files, tr('Files')),
        (Kind.links, tr('Links')),
      ])
        FilterChip(
            showCheckmark: false,
            label: Text(label),
            selected: now == kind,
            onSelected: (v) => onChanged(v ? kind : Kind.any)),
    ];

/// Zeitraum der Suche. Zeigt nach der Auswahl die Tage und lässt sich wieder entfernen.
class DateChip extends StatelessWidget {
  const DateChip({super.key, required this.range, required this.onChanged});
  final DateTimeRange? range;
  final ValueChanged<DateTimeRange?> onChanged;

  @override
  Widget build(BuildContext context) {
    final f = DateFormat(language == 'de' ? 'dd.MM.yy' : 'dd/MM/yy');
    final r = range;
    return InputChip(
        showCheckmark: false,
        avatar: const Icon(Icons.calendar_today_outlined, size: 18),
        label: Text(r == null
            ? tr('Date')
            : r.start == r.end
                ? f.format(r.start)
                : '${f.format(r.start)} – ${f.format(r.end)}'),
        selected: r != null,
        deleteButtonTooltipMessage: tr('Remove date'),
        onDeleted: r == null ? null : () => onChanged(null),
        onPressed: () async {
          final now = DateTime.now();
          final pick = await showDateRangePicker(
              context: context, firstDate: DateTime(2005), lastDate: now, currentDate: now, initialDateRange: r);
          if (pick != null) onChanged(DateTimeRange(start: dayOf(pick.start), end: dayOf(pick.end)));
        });
  }
}

/// Trefferliste: erst passende Chats, darunter passende Nachrichten. Ändert sich, was gesucht wird,
/// bleiben die bisherigen Treffer stehen, bis es neue gibt.
class SearchView extends StatefulWidget {
  const SearchView(
      {super.key,
      required this.history,
      required this.query,
      this.kind = Kind.any,
      this.range,
      this.scope = '',
      this.chats = const [],
      required this.rooms,
      this.single = false,
      this.mainOf,
      required this.onOpen});
  final History history;
  final String query;
  final Kind kind;
  final DateTimeRange? range;

  /// Wechselt, wenn in anderen [rooms] gesucht werden soll.
  final String scope;
  final List<Widget> chats;
  final List<Room> rooms;

  /// In nur einem Chat steht statt des Chatnamens, wer geschrieben hat.
  final bool single;

  /// Der Chat, dessen Name und Bild für zusammengefasste Chats stehen.
  final Room Function(Room)? mainOf;
  final ValueChanged<Event> onOpen;
  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late MessageSearch _search;
  late Timer _wait;

  /// Treffer der vorigen Suche. Findet die neue nicht bald etwas, verschwinden sie trotzdem.
  ({List<Hit> hits, String query, Kind kind})? _kept;

  /// Treffer, die schon zu sehen waren. Nur andere blenden sich ein.
  final _drawn = <String>{};

  /// Etwas in der Liste, sobald darin gescrollt wurde.
  BuildContext? _scrolled;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  void _begin() {
    // Ohne Suchtext passt fast alles, dann kommt es in Portionen.
    final search = _search = MessageSearch(widget.history, widget.rooms, widget.query,
        range: widget.range, kind: widget.kind, page: widget.query.isEmpty ? 60 : null)
      ..addListener(_changed);
    // Erst suchen, wenn beim Tippen eine kurze Pause entsteht.
    _wait = Timer(const Duration(milliseconds: 450), () {
      unawaited(search.run());
      _wait = Timer(const Duration(milliseconds: 800), _renew);
    });
  }

  @override
  void didUpdateWidget(SearchView old) {
    super.didUpdateWidget(old);
    if ((old.query, old.kind, old.range, old.scope) == (widget.query, widget.kind, widget.range, widget.scope)) return;
    _wait.cancel();
    final before = _search;
    if (_kept == null && before.hits.isNotEmpty) _kept = (hits: before.hits, query: old.query, kind: old.kind);
    // Die neue zuerst, sonst liefe das Einlesen dazwischen kurz an.
    _begin();
    before.dispose();
  }

  void _changed() => _search.hits.isNotEmpty || !_search.running || _search.paused ? _renew() : setState(() {});

  /// Zeigt ab jetzt die Treffer der laufenden Suche, von oben.
  void _renew() {
    if (_kept != null) {
      if (_scrolled case final c? when c.mounted) Scrollable.of(c).position.jumpTo(0);
      _scrolled = null;
    }
    setState(() => _kept = null);
  }

  @override
  void dispose() {
    _wait.cancel();
    _search.dispose();
    super.dispose();
  }

  /// Blendet einen neuen Treffer ein. Beim Scrollen soll dagegen alles sofort da sein.
  Widget _fresh(BuildContext context, Hit hit, Widget child) => Appear(
      key: ValueKey(hit.id),
      fresh: _drawn.add(hit.id) && !Scrollable.of(context).position.isScrollingNotifier.value,
      child: child);

  /// Ausschnitt rund um den Treffer.
  String _snippet(Event e, String query) {
    final text = (e.hasAttachment || Poll.of(e) != null || Call.of(e) != null ? preview(e) : e.plaintextBody).replaceAll('\n', ' ');
    final word = Fuzzy(query).words.firstOrNull;
    final at = word == null ? 0 : fold(text).indexOf(word);
    return at > 40 && at - 30 < text.length ? '… ${text.substring(at - 30)}' : text;
  }

  Widget _tile(Hit hit, String query, TextTheme t) {
    final e = hit.event;
    final main = widget.mainOf?.call(e.room) ?? e.room;
    final name = widget.single ? e.senderLabel : main.title;
    return ListTile(
        leading: widget.single
            ? null
            : A11Avatar(client: widget.history.client, name: name, uri: main.avatar, network: e.room.network, size: 42),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(_snippet(e, query), maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Text(listTime(e.originServerTs), style: t.bodySmall),
        onTap: () => widget.onOpen(e));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    Widget head(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(s, style: t.textTheme.labelLargeStrong?.copyWith(color: t.colorScheme.primary)));
    final (:hits, :query, :kind) = _kept ?? (hits: _search.hits, query: widget.query, kind: widget.kind);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _scrolled = n.context;
        if (_search.paused && n.metrics.extentAfter < 400) _search.more();
        return false;
      },
      child: CustomScrollView(slivers: [
        if (widget.chats.isNotEmpty) ...[
          SliverToBoxAdapter(child: head(tr('Chats'))),
          SliverList.list(children: widget.chats),
          SliverToBoxAdapter(child: head(tr('Messages'))),
        ],
        if (kind == Kind.media)
          SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 130, mainAxisSpacing: 2, crossAxisSpacing: 2),
              itemCount: hits.length,
              itemBuilder: (context, i) =>
                  _fresh(context, hits[i], MediaTile(hits[i].event, onTap: () => widget.onOpen(hits[i].event))))
        else
          SliverList.builder(
              itemCount: hits.length,
              itemBuilder: (context, i) => _fresh(context, hits[i], _tile(hits[i], query, t.textTheme))),
        SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
            sliver: SliverToBoxAdapter(
                child: Swap(
                    alignment: AlignmentDirectional.topStart,
                    child: _search.paused
                        ? Center(
                            key: const ValueKey('more'),
                            child: TextButton(onPressed: _search.more, child: Text(tr('Show more'))))
                        : _search.running
                            ? Row(key: const ValueKey('running'), children: [
                                const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                                const SizedBox(width: 12),
                                Text(widget.single
                                    ? tr('Searching …')
                                    : tr('{0} of {1} chats searched', [_search.done, widget.rooms.length])),
                              ])
                            : hits.isEmpty
                                ? Text(key: const ValueKey('none'), tr('No matching messages.'))
                                : const SizedBox.shrink()))),
      ]),
    );
  }
}

/// Suche innerhalb eines Chats oder aller Chats einer Person. Liefert die gewählte Nachricht.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.history, required this.rooms, required this.title, this.kind = Kind.any});
  final History history;
  final List<Room> rooms;

  /// Name des Chats oder der Person.
  final String title;
  final Kind kind;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _text = TextEditingController();
  late Kind _kind = widget.kind;
  DateTimeRange? _range;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _text.text.trim();
    return Scaffold(
      appBar: AppBar(
          titleSpacing: 0,
          title: TextField(
              controller: _text,
              autofocus: widget.kind == Kind.any,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  border: InputBorder.none, hintText: tr('Search in {0}', [widget.title])))),
      body: SafeArea(
          child: Column(children: [
        SizedBox(
            height: 52,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
              for (final c in [
                ...kindChips(_kind, (k) => setState(() => _kind = k)),
                DateChip(range: _range, onChanged: (r) => setState(() => _range = r)),
              ])
                Padding(padding: const EdgeInsets.only(right: 8), child: Center(child: c)),
            ])),
        Expanded(
            child: Swap(
                child: q.length < 2 && _kind == Kind.any && _range == null
                    ? Center(
                        child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(tr('Enter a word or choose photos, files, links or a date.'),
                                textAlign: TextAlign.center)))
                    : SearchView(
                        history: widget.history,
                        query: q,
                        kind: _kind,
                        range: _range,
                        rooms: widget.rooms,
                        single: true,
                        onOpen: (e) => Navigator.pop(context, e)))),
      ])),
    );
  }
}
