import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../core/call.dart';
import '../core/account.dart';
import '../core/ai.dart';
import '../core/background.dart';
import '../core/contacts.dart';
import '../core/device.dart';
import '../core/drafts.dart';
import '../core/files.dart';
import '../core/format.dart';
import '../core/networks.dart';
import '../core/outbox.dart';
import '../core/poll.dart';
import '../core/reactions.dart';
import '../core/read_up_to.dart';
import '../core/schedule.dart';
import '../core/search.dart';
import '../core/share.dart' show shareNames;
import '../core/shortcuts.dart';
import '../motion.dart';
import '../parts.dart';
import '../planned_page.dart';
import '../sheet.dart';
import '../theme.dart';
import 'wallpaper.dart';
import 'avatar.dart';
import 'avatar_preview.dart';
import 'bubble.dart';
import 'chat_actions.dart';
import 'chat_scroll.dart';
import 'composer.dart';
import 'dialogs.dart';
import 'drop.dart';
import 'emoji_picker.dart';
import 'forward_page.dart';
import 'gallery.dart';
import 'reply_chain.dart';
import 'image_editor.dart';
import 'info_page.dart';
import 'media.dart';
import 'search_view.dart';
import 'stickers.dart';
import '../core/i18n.dart';
import '../core/store.dart';

/// Nachrichten, die im Verlauf eine eigene Zeile bekommen.
bool isVisible(Event e) {
  final rel = e.relationshipType;
  if (rel == RelationshipTypes.edit || rel == RelationshipTypes.reaction) return false;
  return e.type == EventTypes.Message ||
      e.type == EventTypes.Encrypted ||
      e.type == EventTypes.Sticker ||
      e.type.contains('poll.start');
}

/// Führt mehrere Verläufe zeitlich zusammen, neueste zuerst. Ein Verlauf, der
/// weiter zurückreicht als ein anderer noch unvollständiger, wird dort
/// abgeschnitten, damit später nichts dazwischenrutscht.
List<T> mergeTimelines<T>(List<({List<T> events, bool complete})> parts, DateTime Function(T) time) {
  if (parts.length == 1) return parts.single.events;
  DateTime? horizon;
  for (final p in parts) {
    if (p.complete || p.events.isEmpty) continue;
    final oldest = time(p.events.last);
    if (horizon == null || oldest.isAfter(horizon)) horizon = oldest;
  }
  return [
    for (final p in parts)
      for (final e in p.events)
        if (horizon == null || !time(e).isBefore(horizon)) e,
  ]..sort((a, b) => time(b).compareTo(time(a)));
}

/// Lädt Verlauf nach, bis [want] weitere Nachrichten zu sehen sind oder nichts mehr kommt.
///
/// Eine einzelne Seite reicht nicht: Bearbeitungen, Reaktionen und nachgereichte
/// Medien haben keine eigene Zeile und können in großen Chats Hunderte Einträge
/// am Stück füllen. Nach einem Neustart kommt zudem erst schon Bekanntes noch einmal.
Future<void> loadOlder(Iterable<Timeline> Function() shown, int Function() visible,
    {int want = 20, int page = 50, bool Function()? stopped}) async {
  final target = visible() + want;
  final stuck = <Timeline>{};
  var count = page;
  while (visible() < target && !(stopped?.call() ?? false)) {
    final open = shown().where((t) => t.canRequestHistory && !stuck.contains(t)).toList();
    if (open.isEmpty) return;
    // Zuerst der Verlauf, der am wenigsten weit zurückreicht. Ein leerer kommt vor allen anderen.
    final t = open.reduce((a, b) =>
        a.events.isEmpty || (b.events.isNotEmpty && !b.events.last.originServerTs.isAfter(a.events.last.originServerTs))
            ? a
            : b);
    final before = (t.events.length, t.room.prev_batch, visible());
    await t.requestHistory(historyCount: count);
    if (t.events.length == before.$1 && t.room.prev_batch == before.$2) stuck.add(t);
    count = visible() == before.$3 ? 200 : page;
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage(
      {super.key,
      required this.rooms,
      required this.account,
      required this.theme,
      this.embedded = false,
      this.active = true,
      this.write = false,
      this.focus});

  /// Meist ein Chat, bei zusammengefassten Personen mehrere. Der erste ist der aktuellste.
  final List<Room> rooms;
  final AccountService account;
  final ThemeSettings theme;
  final bool embedded;

  /// Gelten hier gerade die Tastenkürzel?
  final bool active;

  /// Gleich ins Textfeld, weil der Chat mit der Tastatur geöffnet wurde.
  final bool write;

  /// Fundstelle aus der Suche, die angezeigt werden soll.
  final Event? focus;
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _focusNode = FocusNode();
  final _scroll = ChatScroll();
  final _target = GlobalKey();

  /// Findet jede aufgebaute Zeile wieder, damit ein Zitat zu ihr springen kann.
  final _spots = <String, GlobalKey>{};

  /// Zeile, zu der zuletzt ein Zitat gesprungen ist. Sie ist nur kurz hervorgehoben.
  String? _hit;
  Timer? _hitEnd;
  final _timelines = <String, Timeline>{};
  final _lastRead = <String, String>{};

  /// Der Chat mit der neuesten Nachricht, egal von wem.
  late Room _latest = widget.rooms.first;
  late Event? _found = widget.focus;
  Event? _reply;

  /// Worauf die Nachricht antwortet, auf die gerade geantwortet wird, älteste zuerst.
  ({Event of, List<Event> events, bool whole})? _history;

  /// Soll die Kette über dem abgedunkelten Verlauf stehen? Ein Tipp daneben blendet sie aus.
  bool _shaded = false;
  Event? _edit;
  bool _loadingMore = false;

  /// Älteres ließ sich nicht laden, etwa ohne Verbindung.
  bool _moreFailed = false;
  final _atEnd = ValueNotifier(true);

  /// Fertige Zeilen und woraus sie entstanden sind. Hat sich nichts davon
  /// geändert, überspringt Flutter die Zeile beim nächsten Aufbau.
  final _rows = <String, (List<Object?>, Widget)>{};

  /// Neueste Zeile beim letzten Aufbau und Zeilen, die gerade erst dazukamen.
  Event? _newest;
  final _fresh = <String>{};

  /// Älteste ungelesene Nachricht beim Öffnen und wie viele es waren. [more] heißt: mindestens.
  ({String event, int count, bool more})? _unread;

  /// Der Verlauf wächst von [_unread] aus nach oben und unten, statt vom Ende aus nur nach oben.
  bool _split = false;

  /// Noch ist nicht klar, wo das Ungelesene beginnt.
  bool _finding = false;

  /// Mehr Ungelesenes lädt die App beim Öffnen nicht.
  static const _mostUnread = 1000;

  /// Der Übergang in den Chat ist fertig.
  bool _entered = false;
  Animation<double>? _entering;

  /// So viele Zeilen sind währenddessen schon aufgebaut. Alle in einem Bild
  /// würden den Übergang sichtbar anhalten.
  int _revealed = _step;
  static const _step = 4;

  /// Nur der Verlauf dieses Chats, wenn mehrere zusammengefasst sind.
  String? _only;
  bool _thinking = false;
  Contact? _contact;
  Map<String, Transcript> _transcripts = const {};

  /// Sprachnachrichten, die gerade im Wortlaut statt gekürzt zu sehen sind.
  final _wording = <String>{};

  /// Übersetzungen, solange der Chat offen ist.
  Map<String, String> _translations = const {};
  late final StreamSubscription<SyncUpdate> _sync;
  late final List<String> _present;

  /// Was im Hintergrund ankam, gilt erst als gelesen, wenn man es wieder sieht.
  late final AppLifecycleListener _resumed;
  bool _away = false;

  /// Zählt das Laden mit. Beginnt es neu, gehört das Ergebnis des alten nicht mehr dazu.
  int _loads = 0;

  /// Ausgewählte Nachrichten. Leer heißt: keine Auswahl.
  final _marked = <String>{};
  ModalRoute<Object?>? _route;
  Timer? _saving;

  /// Der Entwurf, solange im Textfeld eine ältere Nachricht bearbeitet wird.
  Draft? _aside;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _restoreDraft();
    _input.addListener(_saveSoon);
    widget.account.planned.refresh().catchError((Object e) => Logs().w('Scheduled messages not available', e)).ignore();
    if (widget.write) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focusNode.requestFocus() : null);
    _present = [for (final r in widget.rooms) r.id]..forEach(Background.enter);
    _resumed = AppLifecycleListener(onHide: () => _away = true, onResume: _back);
    _load(opening: true).catchError((Object e, StackTrace s) => Logs().e('Chat could not be loaded', e, s));
    _loadTranscripts();
    if (widget.rooms.first.isDirectChat) {
      widget.account.contacts.forRoom(_room).then((c) => mounted ? setState(() => _contact = c) : null).ignore();
    }
    _scroll.addListener(() {
      _moreIfNear();
      if (_found != null && _scroll.position.pixels < 400) _newer();
      _checkEnd();
    });
    widget.account.store.addListener(_changed);
    // Nur was diese Chats betrifft: sonst baut jede Nachricht, Lesebestätigung
    // oder Tippanzeige in irgendeinem anderen Chat den ganzen Verlauf neu auf.
    _sync = widget.account.client.onSync.stream.listen((s) {
      if (!mounted) return;
      final mine = [for (final r in widget.rooms) s.rooms?.join?[r.id]].nonNulls;
      if (mine.isEmpty) return;
      setState(() {});
      if (mine.any((r) => r.accountData?.isNotEmpty ?? false)) _loadTranscripts();
      // Nach einer Lücke beginnt der Verlauf mit wenigen Einträgen neu.
      if (_found == null && mine.any((r) => r.timeline?.limited ?? false)) _refill();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_entered || _entering != null) return;
    final route = ModalRoute.of(context), a = route?.animation;
    // Im ersten Bild misst Flutter die Seite unsichtbar aus und meldet den
    // Übergang so lange als fertig.
    if (a == null || a.isCompleted && !route!.offstage) {
      _entered = true;
    } else {
      _entering = a..addStatusListener(_onEntering);
    }
  }

  void _onEntering(AnimationStatus s) {
    if (s != AnimationStatus.completed) return;
    _entering?.removeStatusListener(_onEntering);
    _entering = null;
    if (mounted) setState(() => _entered = true);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _entering?.removeStatusListener(_onEntering);
    _atEnd.dispose();
    _saving?.cancel();
    _hitEnd?.cancel();
    _saveDraft();
    _present.forEach(Background.leave);
    _resumed.dispose();
    widget.account.store.removeListener(_changed);
    _sync.cancel();
    for (final t in _timelines.values) {
      t.cancelSubscriptions();
    }
    _input.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Draft get _draft => (text: _input.text, replyRoom: _reply?.room.id, replyEvent: _reply?.eventId.toString());

  void _restoreDraft() {
    final draft = widget.account.drafts.of(widget.rooms);
    if (draft == null) return;
    _input.text = draft.text;
    final room = widget.rooms.where((r) => r.id == draft.replyRoom).firstOrNull, id = draft.replyEvent;
    if (room == null || id == null) return;
    room.getEventById(EventId(id)).then((e) {
      if (mounted && e != null && !e.redacted && _reply == null && _edit == null && _input.text.isNotEmpty) {
        // Der Chat öffnet sich mit dem Verlauf. Zur Kette geht es über das Zitat am Eingabefeld.
        setState(() => (_reply = e, _shaded = false));
        _loadHistory(e);
      }
    }).ignore();
  }

  void _saveSoon() {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 400), _saveDraft);
  }

  void _saveDraft() => widget.account.drafts.save(widget.rooms, _aside ?? _draft);

  void _startEdit(Event e, String text) {
    _aside ??= _draft;
    setState(() => (_edit = e, _reply = null));
    _input.text = text;
    _focusNode.requestFocus();
  }

  /// Antwort oder Bearbeitung ist erledigt. Danach steht wieder der Entwurf da.
  void _done() {
    if (!mounted) return;
    final aside = _aside;
    _aside = null;
    setState(() => _reply = _edit = null);
    if (aside != null) _input.text = aside.text;
    _saveSoon();
  }

  /// Liegt nichts über dem Chat und ist er der gezeigte Tab?
  bool get _inFront => mounted && widget.active && (_route?.isCurrent ?? true);

  /// An wen abgelegte Dateien gehen. Bei zusammengefassten Chats steht das Netzwerk dabei.
  String get _receiver {
    final room = _room, at = widget.rooms.indexWhere((r) => r.id == room.id);
    return at < 0 ? room.title : shareNames(widget.rooms)[at];
  }

  /// Schon Getipptes bleibt stehen, auch eine angefangene Bearbeitung.
  Future<void> _dropped(List<LocalFile> files, {required bool folders}) async {
    final messenger = ScaffoldMessenger.of(context), outbox = widget.account.outbox;
    void say(String text) => messenger.mounted ? messenger.showSnackBar(SnackBar(content: Text(text))) : null;
    if (folders) say(tr('Folders can\'t be sent.'));
    if (files.isEmpty) return;
    final room = _room, reply = _reply;
    if (!await confirmFiles(context, files, _receiver)) return;
    if (reply != null) _done();
    await sendFiles(outbox, room, files, inReplyTo: reply, say: say);
  }

  bool _onKey(KeyEvent e) {
    if (!_inFront) return false;
    switch (shortcutOf(e)) {
      case Shortcut.find:
        _search();
      case Shortcut.close when _marked.isNotEmpty:
        setState(_marked.clear);
      default:
        return false;
    }
    return true;
  }

  void _mark(List<Event> row) => setState(() {
        final ids = {for (final e in row) e.eventId.toString()};
        ids.any(_marked.contains) ? _marked.removeAll(ids) : _marked.addAll(ids);
      });

  /// Die Auswahl in der Reihenfolge des Verlaufs, älteste zuerst.
  List<Event> get _chosen => [for (final e in _events.reversed) if (_marked.contains(e.eventId)) e];

  Future<void> _copyMarked(List<Event> chosen) async {
    final text = [for (final e in chosen) ?_words(e)].join('\n');
    setState(_marked.clear);
    await Clipboard.setData(ClipboardData(text: text));
    _say(tr('Copied.'));
  }

  Future<void> _deleteMarked(List<Event> chosen) async {
    final everyone = chosen.every((e) => e.room.can('delete'));
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('Delete {0} messages?', [chosen.length])),
              content: Text(everyone
                  ? tr('They are deleted for everyone in the chat.')
                  : tr('They are only deleted here. The others keep them.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                TextButton(
                    style: TextButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(tr('Delete'))),
              ],
            ));
    if (yes != true || !mounted) return;
    setState(_marked.clear);
    await _try(() async {
      for (final e in chosen) {
        await e.redactEvent();
      }
    });
  }

  AppBar _markBar() {
    final chosen = _chosen, own = widget.account.client.userID;
    return AppBar(
        key: const ValueKey('marks'),
        leading: IconButton(
            tooltip: tr('End selection'), icon: const Icon(Icons.close), onPressed: () => setState(_marked.clear)),
        title: Text(tr('{0} selected', [chosen.length])),
        actions: [
          if (chosen.any((e) => _words(e) != null))
            IconButton(tooltip: tr('Copy'), icon: const Icon(Icons.copy_outlined), onPressed: () => _copyMarked(chosen)),
          if (chosen.isNotEmpty && chosen.every((e) => canForward(_display(e))))
            IconButton(
                tooltip: tr('Forward'), icon: const Icon(Icons.forward), onPressed: () => _forwardAll(chosen)),
          if (chosen.isNotEmpty && chosen.every((e) => e.senderId == own && e.canRedact && !e.redacted && e.status.isSent))
            IconButton(tooltip: tr('Delete'), icon: const Icon(Icons.delete_outline), onPressed: () => _deleteMarked(chosen)),
        ]);
  }

  /// Der Text einer Sprachnachricht, so wie er gerade zu sehen ist.
  String? _heard(Event e) => switch (_transcripts[e.eventId]) {
        (:final text, :final short) => _wording.contains(e.eventId) ? text : short ?? text,
        null => null,
      };

  void _switchWording(Event e) => setState(() => _wording.remove(e.eventId) || _wording.add(e.eventId));

  /// Was sich an einer Nachricht lesen, kopieren und übersetzen lässt.
  String? _words(Event e) {
    final d = _display(e);
    if (d.redacted || d.type == EventTypes.Encrypted) return null;
    if (_heard(e) case final heard?) return heard;
    if (Poll.of(d) case final poll?) return poll.text;
    return forwardsText(d) ? d.plaintextBody : captionOf(d);
  }

  Future<void> _translate(Event e, String text) async {
    final ai = Ai(_needKey());
    setState(() => _translations = {..._translations, e.eventId: tr('Translating …')});
    try {
      final done = (await ai.translate(text)).trim();
      if (done.isEmpty) throw StateError('Empty translation');
      if (mounted) setState(() => _translations = {..._translations, e.eventId: done});
    } catch (_) {
      if (mounted) setState(() => _translations = {..._translations}..remove(e.eventId));
      rethrow;
    }
  }

  Future<void> _loadTranscripts() async {
    final all = <String, Transcript>{};
    for (final r in widget.rooms) {
      all.addAll(await widget.account.store.transcripts(r));
    }
    if (mounted) setState(() => _transcripts = all);
  }

  /// Liegt unten noch Ungelesenes, zeigt sich der Pfeil schon bei einem kurzen Stück.
  void _checkEnd() {
    if (_scroll.hasClients) _atEnd.value = _scroll.fromEnd < (_split ? 40 : 300);
  }

  void _moreIfNear() {
    if (_scroll.hasClients && _scroll.position.pixels > _scroll.position.maxScrollExtent - 600) _more();
  }

  /// Zurück in der App. Kam im Hintergrund etwas an, geht es dort weiter wie beim Öffnen.
  void _back() {
    final away = _away, load = _loads;
    _away = false;
    final unread = [if (away && _found == null && !_finding && _atEnd.value) for (final r in widget.rooms) ?ReadUpTo.of(r)];
    _markRead();
    if (unread.isNotEmpty) _findUnread(unread, () => !mounted || load != _loads).ignore();
  }

  /// Sucht die älteste ungelesene Nachricht und lädt dafür so weit zurück wie nötig.
  Future<void> _findUnread(List<ReadUpTo> unread, bool Function() gone) async {
    var late = false;
    ({Set<String> ids, bool complete}) look() {
      final ids = <String>{};
      var complete = true;
      for (final u in unread) {
        final t = _timelines[u.room.id];
        if (t == null) continue;
        final part = u.after(t.events, isVisible);
        ids.addAll([for (final e in part.unread) e.eventId]);
        if (!part.reached && t.canRequestHistory) complete = false;
      }
      return (ids: ids, complete: complete);
    }

    // Bei mehreren Chats muss auch der Verlauf der anderen so weit zurückreichen.
    bool done() {
      final now = look();
      return now.complete && _events.where((e) => now.ids.contains(e.eventId)).length == now.ids.length;
    }

    try {
      await Future.wait([for (final u in unread) u.locate()]);
      if (!done()) {
        await loadOlder(() => _timelines.values, () => _events.length,
            want: _mostUnread, page: 100, stopped: () => late || gone() || done()).timeout(const Duration(seconds: 8));
      }
    } catch (e) {
      // Etwa ohne Verbindung. Dann geht es so weit zurück, wie der Verlauf schon da ist.
      Logs().w('Unread messages could not all be loaded', e);
    }
    late = true;
    if (gone()) return;
    final now = look(), fresh = _events.where((e) => now.ids.contains(e.eventId)).toList();
    if (fresh.isEmpty) return;
    setState(() {
      _unread = (event: fresh.last.eventId, count: fresh.length, more: !now.complete || fresh.length < now.ids.length);
      _split = _scroll.opening = true;
    });
  }

  Future<void> _load({bool opening = false}) async {
    final found = _found, load = ++_loads;
    bool gone() => !mounted || load != _loads;
    // Festhalten, bevor gleich alles als gelesen gilt.
    final unread = [if (opening && found == null) for (final r in widget.rooms) ?ReadUpTo.of(r)];
    _finding = unread.isNotEmpty;
    for (final r in found == null ? widget.rooms : [found.room]) {
      final Timeline t;
      try {
        t = await r.getTimeline(
            eventContextId: found == null ? null : EventId(found.eventId),
            onUpdate: () {
              if (gone()) return;
              setState(_follow);
              _markRead();
            });
      } catch (e, s) {
        if (gone()) return;
        if (found == null) {
          setState(() => _finding = false);
          rethrow;
        }
        // Die Stelle kommt vom Server, die neuesten Nachrichten liegen auf dem Gerät.
        Logs().w('Message could not be shown in its context', e, s);
        _say(tr('This part of the chat couldn\'t be loaded.'));
        setState(() => _found = null);
        return _load();
      }
      if (gone()) return t.cancelSubscriptions();
      setState(() => _timelines[r.id] = t);
      t.requestKeys(onlineKeyBackupOnly: false);
    }
    if (found != null) {
      // Der Server liefert rundherum nur wenige Nachrichten, das füllt keinen Bildschirm.
      final t = _timelines[found.room.id];
      try {
        if (t != null && t.canRequestFuture) await t.requestFuture(historyCount: 30);
        if (t != null && t.canRequestHistory) await t.requestHistory(historyCount: 30);
      } catch (_) {
        // Beim Scrollen wird erneut geladen.
      }
      if (gone()) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _target.currentContext;
        if (c != null) Scrollable.ensureVisible(c, alignment: 0.5);
      });
      return;
    }
    if (_finding) {
      await _findUnread(unread, gone);
      if (gone()) return;
      _finding = false;
    }
    setState(_follow);
    _markRead();
    if (_events.length < 20) await _more();
  }

  /// Hierüber wird geschrieben: bei einer Antwort im Chat der Nachricht, sonst
  /// im oben gewählten, sonst in dem mit der neuesten Nachricht, auch einer eigenen.
  Room get _room =>
      (_reply ?? _edit)?.room ?? widget.rooms.where((r) => r.id == _only).firstOrNull ?? _latest;

  void _follow() {
    // Rund um eine Fundstelle sind die neuesten Nachrichten nicht geladen.
    if (widget.rooms.length < 2 || _found != null) return;
    final last = _merge(_timelines.values).firstOrNull;
    if (last != null) _latest = last.room;
  }

  /// Zeigt nur den Verlauf eines Chats oder mit null wieder alle.
  Future<void> _filter(Room? r) async {
    setState(() {
      _only = r?.id;
      _newest = null;
      _split = _scroll.opening = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_found != null) {
      _drop();
      setState(() => _found = null);
      await _load();
    } else if (_events.length < 20) {
      await _more();
    }
  }

  Iterable<Timeline> get _shown => _timelines.values.where((t) => _only == null || t.room.id == _only);

  /// Von einer Fundstelle zurück zu den neuesten Nachrichten.
  Future<void> _toEnd() async {
    if (_found != null) {
      _drop();
      setState(() => _found = null);
      await _load();
    }
    if (!_scroll.hasClients) return;
    if (_split && _scroll.fromEnd > 3 * _scroll.position.viewportDimension) {
      // Alles dazwischen aufzubauen, würde stocken. Der Verlauf beginnt neu am Ende und gleitet nur das letzte Stück.
      setState(() => _split = _scroll.opening = false);
      _scroll.jumpTo(_scroll.position.viewportDimension);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
    }
    await _scroll.animateTo(_scroll.position.minScrollExtent,
        duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  List<Event> get _events => _merge(_shown);

  List<Event> _merge(Iterable<Timeline> timelines) => mergeTimelines([
        for (final t in timelines) (events: t.events.where(isVisible).toList(), complete: !t.canRequestHistory),
      ], widget.account.outbox.order);

  Future<void> _more() async {
    if (_loadingMore || _finding || !_shown.any((t) => t.canRequestHistory)) return;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    var failed = false;
    try {
      await loadOlder(() => _shown, () => _events.length, stopped: () => !mounted);
    } catch (e) {
      Logs().w('Loading older messages failed', e);
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      _moreFailed = failed;
      _follow();
    });
  }

  Future<void> _refill() async {
    // Erst räumt der Verlauf selbst auf.
    await Future<void>.delayed(Duration.zero);
    if (mounted && _found == null && _events.length < 20) await _more();
  }

  bool _loadingNewer = false;

  /// Hinter einer Fundstelle weiterlesen. Neues kommt unten dazu, der sichtbare Teil bleibt stehen.
  Future<void> _newer() async {
    final t = _timelines.values.firstOrNull;
    if (_loadingNewer || t == null || !t.canRequestFuture) return;
    _loadingNewer = true;
    try {
      final before = _scroll.position.maxScrollExtent;
      await t.requestFuture(historyCount: 50);
      if (!mounted) return;
      setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (_scroll.hasClients) {
        final grown = _scroll.position.maxScrollExtent - before;
        if (grown > 0) _scroll.jumpTo(_scroll.position.pixels + grown);
      }
    } catch (_) {
      // Beim nächsten Scrollen erneut versuchen.
    } finally {
      _loadingNewer = false;
    }
  }

  void _markRead() {
    if (_found != null || _finding) return;
    if (WidgetsBinding.instance.lifecycleState case final s? when s != AppLifecycleState.resumed) return;
    for (final MapEntry(key: id, value: t) in _timelines.entries) {
      // Was gerade ausgeblendet ist, hat niemand gelesen.
      if (_only != null && id != _only) continue;
      final last = t.events.where((e) => e.status.isSynced).firstOrNull;
      if (last == null || last.eventId == _lastRead[id]) continue;
      _lastRead[id] = last.eventId;
      t.room.setReadMarker(EventId(last.eventId), mRead: last.eventId).catchError((Object e) {
        // Etwa ohne Verbindung. Beim nächsten Anlass wird es noch einmal versucht.
        Logs().w('Chat could not be marked as read', e);
        if (_lastRead[id] == last.eventId) _lastRead.remove(id);
      });
      if (t.room.markedUnread) t.room.markUnread(false).ignore();
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _try(Future<void> Function() action) async {
    try {
      await action();
    } on ApiException catch (e) {
      _say(e.message);
    } catch (e, s) {
      Logs().e('Action failed', e, s);
      _say(tr('That didn\'t work. Please try again.'));
    }
  }

  Future<void> _actions(Event e, List<Event> row) async {
    final stack = row.length > 1;
    final tl = _timelines[e.room.id]!;
    final own = e.senderId == e.room.client.userID;
    final display = e.getDisplayEvent(tl);
    final poll = Poll.of(display);
    // Eine Antwort oder Reaktion darauf käme nicht an, im Netzwerk ist ein Anruf keine Nachricht.
    final call = Call.of(display) != null;
    final text = poll == null && !call && display.messageType == MessageTypes.Text;
    final store = widget.account.store;
    // Erst beim Antippen gefragt, denn im Menü lässt sich noch zwischen Kurzfassung und Wortlaut wechseln.
    String? words() => poll == null && !stack && _transcripts[e.eventId]?.text != tr('Converting …') ? _words(e) : null;
    String? copied() => poll?.text ?? (text ? display.plaintextBody : words());
    final quick = e.room.reactions(const ['👍', '❤️', '😂', '😮', '😢', '🙏']);
    await showSheet<void>(context,
        above: (_) => StatefulBuilder(builder: (c, redraw) {
              VoidCallback closing(VoidCallback f) => () {
                    Navigator.pop(c);
                    f();
                  };
              return MessageBubble(
                  event: e,
                  stack: stack ? row.reversed.toList() : const [],
                  timeline: tl,
                  receipts: ReadReceipts(tl),
                  theme: widget.theme,
                  first: true,
                  showName: e.room.isGroup,
                  transcript: _heard(e),
                  wording: _wording.contains(e.eventId),
                  onWording: _transcripts[e.eventId]?.short == null
                      ? null
                      : () {
                          _switchWording(e);
                          redraw(() {});
                        },
                  translation: _translations[e.eventId],
                  collapsed: store.collapsed.contains(e.room.id),
                  bookmarked: row.any((x) => store.isBookmarked(x.eventId)),
                  selectable: true,
                  free: true,
                  title: _titleOf(e.room),
                  onLive: _live(e) ? closing(() => _showLive(e)) : null,
                  onQuote: e.inReplyToEventId() == null ? null : closing(() => _toQuoted(e)),
                  onReply: null,
                  onOpen: closing(() => _open(e)),
                  onReact: (on, key) => closing(() => _react(on, key))());
            }),
        builder: (c) {
          Widget item(IconData i, String t, Future<void> Function() f) => ListTile(
              leading: Icon(i),
              title: Text(t),
              onTap: () {
                Navigator.pop(c);
                _try(f);
              });
          return SafeArea(
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!call && e.room.can('reaction'))
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                for (final emoji in quick)
                  Flexible(
                      child: IconButton(
                          tooltip: tr('React with {0}', [emoji]),
                          onPressed: () {
                            Navigator.pop(c);
                            _react(e, emoji);
                          },
                          icon: Text(emoji, style: const TextStyle(fontSize: 26)))),
                if (e.room.allowedReactions?.length != quick.length)
                  Flexible(
                      child: IconButton(
                          tooltip: tr('More reactions'),
                          onPressed: () async {
                            Navigator.pop(c);
                            final pick = await pickReaction(context, e.room);
                            if (pick != null) await _react(e, pick);
                          },
                          icon: const Icon(Icons.add))),
              ]),
            if (e.status.isError) item(Icons.refresh, tr('Send again'), () => widget.account.outbox.retry(e)),
            if (!call && e.room.can('reply')) item(Icons.reply, tr('Reply'), () async => _startReply(e)),
            if (copied() != null)
              item(Icons.copy_outlined, tr('Copy'), () => Clipboard.setData(ClipboardData(text: copied() ?? ''))),
            if (display.messageType == MessageTypes.Audio && !_transcripts.containsKey(e.eventId))
              item(Icons.notes, tr('Convert to text'), () => _transcribe(e)),
            if (_transcripts[e.eventId] case (:final text, short: null) when Ai.worthShortening(text))
              item(Icons.short_text, tr('Shorten'), () => _shorten(e, text)),
            if (words() != null)
              _translations.containsKey(e.eventId)
                  ? item(Icons.translate, tr('Hide translation'),
                      () async => setState(() => _translations = {..._translations}..remove(e.eventId)))
                  : item(Icons.translate, tr('Translate'), () => _translate(e, words() ?? '')),
            if (hasFile(display))
              item(Icons.download_outlined, stack ? tr('Save all') : tr('Save'), () => _save(row)),
            if (!stack && canForward(display)) item(Icons.forward, tr('Forward'), () => _forward(e)),
            if (e.status.isSynced)
              item(store.isBookmarked(e.eventId) ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
                  store.isBookmarked(e.eventId) ? tr('Remove bookmark') : tr('Bookmark'),
                  () => store.setBookmark(e.room.id, e.eventId, !store.isBookmarked(e.eventId))),
            if (e.messageType == MessageTypes.Sticker || isGif(e))
              item(Icons.add_reaction_outlined, tr('Add to collection'), () async {
                await rememberSticker(widget.account, e);
                _say(tr('Saved. You\'ll find it under Stickers when writing.'));
              }),
            if (own && text && e.room.can('edit'))
              item(Icons.edit_outlined, tr('Edit'), () async => _startEdit(e, display.plaintextBody)),
            // Bei einem Stapel wäre nicht klar, welches Bild gemeint ist. Einzeln geht es im Vollbild.
            if (own && e.canRedact && !stack)
              e.room.can('delete')
                  ? item(Icons.delete_outline, tr('Delete for everyone'), () async => e.redactEvent())
                  : item(Icons.delete_outline, tr('Delete only here'), () async => e.redactEvent()),
            item(Icons.checklist, tr('Select several'), () async => _mark(row)),
            if (store.groqKey.isEmpty && display.messageType == MessageTypes.Audio)
              Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(tr('To convert voice messages to text, add your Groq key in the settings.'))),
          ])));
        });
  }

  /// Speichert nacheinander, ältestes zuerst. Wer beim Speicherort abbricht, will auch den Rest nicht.
  Future<void> _save(List<Event> row) async {
    for (final e in row.reversed) {
      if (!mounted || !await saveAttachment(context, _display(e))) return;
    }
  }

  Event _display(Event e) => switch (_timelines[e.room.id]) { final t? => e.getDisplayEvent(t), null => e };

  List<Event> _visuals() => _events.where((e) => isVisual(_display(e))).toList();

  /// Öffnet ein Bild im Vollbild, von dort geht es zu allen anderen im Verlauf.
  Future<void> _open(Event e) async {
    final all = _visuals();
    final at = all.indexWhere((x) => x.eventId == e.eventId);
    if (at < 0) return;
    await Navigator.of(context).push(PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        pageBuilder: (_, _, _) => MediaViewer(
            events: all, start: at, display: _display, actions: _mediaActions, older: _olderVisuals,
            onForward: _forward,
            canReply: (e) => e.room.canSendDefaultMessages && e.room.can('reply') && e.status.isSent,
            onReply: _replyTo,
            canReact: (e) => e.room.can('reaction') && e.status.isSent,
            reactions: _ownReactions,
            onReact: _react)));
  }

  /// Lädt den Verlauf weiter, bis wieder Bilder dabei sind.
  Future<List<Event>> _olderVisuals(Event oldest) async {
    while (mounted) {
      final all = _visuals();
      final at = all.indexWhere((x) => x.eventId == oldest.eventId);
      if (at >= 0 && at < all.length - 1) return all.sublist(at + 1);
      int loaded() => _shown.fold(0, (n, t) => n + t.events.length);
      final before = loaded();
      if (_loadingMore) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        continue;
      }
      if (!_shown.any((t) => t.canRequestHistory)) break;
      await _more();
      // Ohne Verbindung kommt nichts dazu, dann beim nächsten Wischen erneut.
      if (loaded() == before && _shown.any((t) => t.canRequestHistory)) throw TimeoutException('No older messages');
    }
    return const [];
  }

  Future<bool> _replyTo(Event e, String text) async {
    var ok = false;
    await _try(() async {
      await e.room.sendTextEvent(text, inReplyTo: e, parseCommands: false);
      ok = true;
      _say(tr('Reply sent.'));
    });
    return ok;
  }

  Set<String> _ownReactions(Event e) => switch (_timelines[e.room.id]) {
        final t? => {
            for (final r in e.aggregatedEvents(t, RelationshipTypes.reaction))
              if (!r.redacted && r.senderId == e.room.client.userID) ?reactionKey(r),
          },
        null => const {},
      };

  Future<void> _forward(Event e) => _forwardAll([e]);

  /// Danach geht es bei einem Empfänger in dessen Chat, bei mehreren zur Chatliste.
  Future<void> _forwardAll(List<Event> chosen) async {
    final all = [for (final e in chosen) _display(e)];
    final types = {for (final d in all) if (!forwardsText(d)) d.messageType};
    final rooms = await Navigator.of(context).push<List<Room>>(
        MaterialPageRoute(builder: (_) => ForwardPage(client: widget.account.client, types: types)));
    if (rooms == null || !mounted) return;
    setState(_marked.clear);
    // Diese Seite ist beim Senden schon zu, Meldungen erscheinen dort, wo man dann ist.
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger.mounted ? messenger.showSnackBar(SnackBar(content: Text(text))) : null;
    final single = rooms.length == 1;
    single ? Device.instance.openChat(rooms.single.id) : Device.instance.showChats();
    try {
      for (final r in rooms) {
        for (final d in all) {
          await forwardTo(d, r);
        }
      }
      // Im geöffneten Chat ist die Nachricht selbst zu sehen.
      if (!single) say(tr('Forwarded.'));
    } catch (e, s) {
      Logs().e('Forwarding failed', e, s);
      say(e is ApiException ? e.message : tr('That didn\'t work. Please try again.'));
    }
  }

  /// Das bearbeitete Bild geht als neues Foto in denselben Chat.
  Future<void> _editImage(Event e) => _try(() async {
        final bytes = (await loadAttachment(_display(e))).bytes;
        if (!mounted) return;
        final file = await Navigator.of(context)
            .push<MatrixImageFile>(MaterialPageRoute(builder: (_) => ImageEditor(bytes: bytes)));
        if (file == null) return;
        final ok = await widget.account.outbox.file(e.room, file).sent;
        _say(ok ? tr('Edited photo sent.') : notAllSent);
      });

  Future<void> _share(Event e) => _try(() async {
        final f = await loadAttachment(_display(e));
        await Device.instance.share(f.name, f.mimeType, f.bytes);
      });

  List<MediaAction> _mediaActions(Event e) {
    final store = widget.account.store;
    final marked = store.isBookmarked(e.eventId);
    final own = e.senderId == e.room.client.userID;
    final d = _display(e);
    return [
      if (d.messageType == MessageTypes.Image && !isGif(d) && e.room.canSendDefaultMessages && e.room.canSendType('m.image'))
        MediaAction(Icons.edit_outlined, tr('Edit'), () => _editImage(e)),
      if (Device.instance.canShare(d.attachmentMimetype)) MediaAction(Icons.share_outlined, tr('Share'), () => _share(e)),
      if (e.status.isSynced)
        MediaAction(marked ? Icons.star : Icons.star_outline, marked ? tr('Remove bookmark') : tr('Bookmark'),
            () => _try(() => store.setBookmark(e.room.id, e.eventId, !marked))),
      MediaAction(Icons.chat_outlined, tr('Show in chat'), () => _try(() => _goTo(e)), closes: true),
      if (own && e.canRedact && e.status.isSent)
        MediaAction(Icons.delete_outline, e.room.can('delete') ? tr('Delete for everyone') : tr('Delete only here'),
            () => _try(() async => e.redactEvent()),
            closes: true, apart: true),
    ];
  }

  void _startReply(Event e) {
    if (_edit != null) _done();
    setState(() => (_reply = e, _shaded = true));
    _loadHistory(e);
    _saveSoon();
    _focusNode.requestFocus();
  }

  Future<void> _loadHistory(Event e) async {
    final (:events, :whole) = await replyChain(e, _timelines[e.room.id]);
    if (mounted && identical(_reply, e)) setState(() => _history = (of: e, events: events, whole: whole));
  }

  /// Die Kette samt der Nachricht, auf die gerade geantwortet wird. Ohne Vorgeschichte gibt es keine.
  ({List<Event> events, bool whole})? get _chain => switch (_history) {
        (:final of, :final events, :final whole)
            when identical(of, _reply) && events.isNotEmpty && _timelines.containsKey(of.room.id) =>
          (events: [...events, of], whole: whole),
        _ => null,
      };

  Widget _chainBubble(Event e, VoidCallback onTap) {
    final t = _timelines[e.room.id]!;
    return MessageBubble(
        event: e,
        timeline: t,
        receipts: ReadReceipts(t),
        theme: widget.theme,
        first: true,
        showName: e.room.isGroup,
        transcript: _heard(e),
        translation: _translations[e.eventId],
        collapsed: true,
        quoting: false,
        free: true,
        title: _titleOf(e.room),
        onReply: null,
        onTap: onTap,
        onOpen: () {},
        onReact: (_, _) {});
  }

  /// Zusammengefasste Chats heißen alle wie die Person.
  String? _titleOf(Room r) => r.isGroup ? null : _title;

  String get _title => widget.account.store.mainOf(widget.rooms.first).title;

  void _unshade() => setState(() => _shaded = false);

  /// Die Kette frei über dem Verlauf, das Neueste gleich über dem Eingabefeld.
  Widget _shadedChain(({List<Event> events, bool whole}) chain) => GestureDetector(
      key: const ValueKey('chain'),
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _unshade,
      child: Align(
          alignment: Alignment.bottomCenter,
          child: Semantics(
              container: true,
              explicitChildNodes: true,
              label: tr('Reply chain'),
              onDismiss: _unshade,
              child: SingleChildScrollView(
                  primary: false,
                  reverse: true,
                  padding: const EdgeInsets.only(bottom: 4),
                  child: ChainBubbles(chain.events, whole: chain.whole, bubble: _chainBubble, onPick: (e) {
                    final from = _reply;
                    _unshade();
                    if (from != null) _show(EventId(e.eventId), from);
                  })))));

  Future<void> _react(Event e, String emoji) => _try(() async {
        final mine = e
            .aggregatedEvents(_timelines[e.room.id]!, RelationshipTypes.reaction)
            .where((r) => r.senderId == e.room.client.userID && reactionKey(r) == emoji)
            .firstOrNull;
        mine != null ? await mine.redactEvent() : await e.room.sendReaction(EventId(e.eventId), emoji);
      });

  String _needKey() {
    final key = widget.account.store.groqKey;
    if (key.isEmpty) throw ApiException(tr('First add your Groq key in the settings.'));
    return key;
  }

  Future<void> _transcribe(Event e) async {
    _needKey();
    setState(() => _transcripts = {..._transcripts, e.eventId: (text: tr('Converting …'), short: null)});
    try {
      final text = await transcribe(widget.account, e);
      if (mounted) setState(() => _transcripts = {..._transcripts, e.eventId: text});
    } catch (_) {
      if (mounted) setState(() => _transcripts = {..._transcripts}..remove(e.eventId));
      rethrow;
    }
  }

  /// Für Texte von früher und wenn das Kürzen beim Umwandeln nicht geklappt hat.
  Future<void> _shorten(Event e, String text) => _ask((ai) async {
        final short = await ai.shorten(text);
        if (short == null) return _say(tr('This message can\'t be shortened any further.'));
        final done = (text: text, short: short);
        await widget.account.store.saveTranscript(e.room, e.eventId, done);
        if (mounted) setState(() => _transcripts = {..._transcripts, e.eventId: done});
      });

  /// Die letzten Nachrichten als Text für die KI, ohne Medien.
  String _material(int count) {
    final own = widget.account.client.userID;
    return [
      for (final e in _events.take(count).toList().reversed)
        if (!e.redacted && e.type == EventTypes.Message)
          '${e.senderId == own ? 'Me' : e.senderFromMemoryOrFallback.calcDisplayname()}: '
              '${_transcripts[e.eventId]?.text ?? preview(e.getDisplayEvent(_timelines[e.room.id]!))}',
    ].join('\n');
  }

  Future<void> _ask(Future<void> Function(Ai ai) action) => _try(() async {
        final ai = Ai(_needKey());
        setState(() => _thinking = true);
        try {
          await action(ai);
        } finally {
          if (mounted) setState(() => _thinking = false);
        }
      });

  bool _previewing = false;

  /// Vom Namen in einer Gruppe zur Vorschau der Person.
  Future<void> _sender(Event e) async {
    if (_previewing) return;
    _previewing = true;
    try {
      var user = e.senderFromMemoryOrFallback;
      // Mitglieder werden erst nach und nach geladen, dann fehlt hier noch das Bild.
      if (user.avatarUrl == null) {
        user = await e.fetchSenderUser().timeout(const Duration(seconds: 1), onTimeout: () => null).catchError((Object _) => null) ?? user;
      }
      if (!mounted) return;
      await showMemberPreview(context,
          account: widget.account, theme: widget.theme, group: e.room, user: user, onMessage: () => _private(e), run: _try);
    } finally {
      _previewing = false;
    }
  }

  /// Von dort weiter zum Direktchat mit der Person.
  Future<void> _private(Event e) => _try(() async {
        if (_thinking) return;
        setState(() => _thinking = true);
        try {
          await writePrivately(widget.account, e.room, e.senderId);
        } finally {
          if (mounted) setState(() => _thinking = false);
        }
      });

  Future<void> _call({required bool video}) => _try(() => callContact(_room.network?.id, _contact, video: video));

  /// Lässt sich ein Live-Standort im Original verfolgen? Im Browser geht das nur bei Telegram, und eine App,
  /// die sich ohne den Chat öffnen ließe, gibt es dort nicht.
  bool _live(Event e) => Device.android || kIsWeb && e.room.network?.id == 'telegram' && e.room.isDirectChat;

  /// Einen Live-Standort zeigt nur die Original-App.
  Future<void> _showLive(Event e) => _try(() async {
        final net = e.room.network;
        if (net == null) return;
        // Ohne Kontakt, etwa in einer Gruppe, öffnet sich nur die App.
        final c = e.room.isDirectChat ? await widget.account.contacts.forRoom(e.room).catchError((Object _) => null) : null;
        if (!await Device.instance.showIn(net.id, phone: c?.phone, username: c?.username, id: c?.remoteId)) {
          _say(tr('{0} couldn\'t be opened.', [net.name]));
        }
      });

  bool _chaining = false;

  /// Von einem Zitat zur zitierten Nachricht. War sie selbst schon eine Antwort, geht es zu ihr in der
  /// Antwortkette und erst von dort in den Verlauf.
  Future<void> _toQuoted(Event from) => _try(() async {
        final t = _timelines[from.room.id];
        if (t == null || _chaining) return;
        var id = from.inReplyToEventId();
        _chaining = true;
        try {
          final quoted = await answeredBy(from, t);
          if (quoted != null && await answeredBy(quoted, t) != null) {
            if (!mounted) return;
            final pick =
                await showReplyChain(context, from: from, quoted: quoted, timeline: t, bubble: _chainBubble);
            id = pick == null ? null : EventId(pick.eventId);
          }
        } finally {
          _chaining = false;
        }
        if (id != null && mounted) await _show(id, from);
      });

  /// Zeigt eine Nachricht im Verlauf, ausgehend von [from]. Ist sie schon geladen, bleibt er, wie er ist.
  Future<void> _show(EventId id, Event from) => _try(() async {
        final t = _timelines[from.room.id];
        if (t == null) return;
        final rows = _rowsOf(_events);
        int at(EventId id) => rows.indexWhere((r) => r.any((e) => e.eventId == id));
        final to = at(id);
        if (to < 0) {
          final e = await t.getEventById(id).catchError((Object e) {
            Logs().w('Quoted message could not be loaded', e);
            return null;
          });
          if (!mounted) return;
          if (e == null) return _say(tr('The message couldn\'t be loaded.'));
          return _goTo(e, keep: true);
        }
        final row = _rowId(rows[to]), up = to > at(EventId(from.eventId));
        _hitEnd?.cancel();
        setState(() => _hit = row);
        // Weit entfernte Zeilen gibt es noch nicht. Die Liste rückt vor, bis die gesuchte aufgebaut ist.
        while (_spots[row]?.currentContext == null) {
          final p = _scroll.position;
          final next = (p.pixels + (up ? 1000 : -1000)).clamp(p.minScrollExtent, p.maxScrollExtent);
          if (next == p.pixels) break;
          _scroll.jumpTo(next);
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || _hit != row || !_scroll.hasClients) return;
        }
        if (_spots[row]?.currentContext case final c? when c.mounted) {
          await Scrollable.ensureVisible(c,
              alignment: 0.5,
              duration: stillDevice ? Duration.zero : const Duration(milliseconds: 250),
              curve: Curves.easeOut);
        }
        if (!mounted || _hit != row) return;
        _hitEnd?.cancel();
        _hitEnd = Timer(const Duration(milliseconds: 1500), () => setState(() => _hit = null));
      });

  /// Zeigt den Verlauf rund um eine Nachricht. Mit [keep] bleibt stehen, worauf gerade geantwortet
  /// oder was gerade bearbeitet wird.
  Future<void> _goTo(Event e, {bool keep = false}) async {
    _drop();
    if (_edit != null && !keep) _done();
    setState(() {
      _found = e;
      if (!keep) _reply = null;
      // Sonst bliebe eine Fundstelle aus einem ausgeblendeten Chat unsichtbar.
      if (_only != e.room.id) _only = null;
    });
    await _load();
  }

  void _drop() {
    for (final t in _timelines.values) {
      t.cancelSubscriptions();
    }
    _timelines.clear();
    _rows.clear();
    _spots.clear();
    _hitEnd?.cancel();
    _hit = null;
    _marked.clear();
    _fresh.clear();
    _newest = null;
    _split = _scroll.opening = false;
  }

  Future<void> _info() async {
    final e = await Navigator.of(context).push<Event>(MaterialPageRoute(
        builder: (_) => InfoPage(
            rooms: widget.rooms,
            account: widget.account,
            theme: widget.theme,
            contact: _contact,
            onCall: _call)));
    if (e != null && mounted) await _try(() => _goTo(e));
  }

  Future<void> _search() async {
    final e = await Navigator.of(context)
        .push<Event>(MaterialPageRoute(builder: (_) => SearchPage(history: widget.account.history, rooms: widget.rooms, title: _title)));
    if (e != null && mounted) await _try(() => _goTo(e));
  }

  Future<void> _toDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(
        context: context, firstDate: DateTime(2005), lastDate: now, initialDate: _found?.originServerTs ?? now);
    if (day == null) return;
    await _try(() async {
      Event? first;
      for (final r in widget.rooms) {
        // Die Stelle kann auch eine unsichtbare Änderung sein, dann ist sie nur der Anker.
        final id = await eventAt(r, dayOf(day), Direction.f) ?? await eventAt(r, dayOf(day), Direction.b);
        final e = id == null ? null : await r.getEventById(EventId(id));
        if (e == null) continue;
        final near = (e.originServerTs.difference(day)).abs();
        if (first == null || near < first.originServerTs.difference(day).abs()) first = e;
      }
      if (first == null) throw ApiException(tr('No messages were found around this day.'));
      if (mounted) await _goTo(first);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = t.colorScheme;
    final store = widget.account.store;
    final typing = widget.rooms.any((r) => r.othersTyping);
    // Ohne Hauptnetzwerk zeigt das Bild, worüber gerade geschrieben wird.
    final face = store.mainOf(_room);
    final names = {for (final r in store.mainFirst(widget.rooms)) ?r.networkName}.join(', ');
    final members = _room.isGroup ? tr('{0} members', [_room.summary.mJoinedMemberCount ?? 0]) : '';
    final sub = typing ? tr('typing …') : [names, members].where((x) => x.isNotEmpty).join(', ');
    final canCall = _room.isDirectChat && _room.network != null;
    final calls = _room.network?.calls ?? false;
    final top = DesignParts.of(context).topBar;
    final onBar = top == null ? t : onColor(t, top);
    final bar = _marked.isNotEmpty ? _markBar() : AppBar(
          key: const ValueKey('chat'),
          automaticallyImplyLeading: !widget.embedded,
          titleSpacing: widget.embedded ? 16 : 0,
          bottom: _thinking
              ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3))
              : null,
          title: InkWell(onTap: _info, child: Row(children: [
            A11Avatar(client: face.client, name: face.title, uri: face.avatar, size: 40),
            const SizedBox(width: 12),
            Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: onBar.textTheme.titleMediumEmphasized ?? onBar.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              Unfold(
                  child: sub.isEmpty
                      ? null
                      : Swap(
                          alignment: AlignmentDirectional.centerStart,
                          fill: true,
                          child: Text(
                              key: ValueKey(typing),
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: onBar.textTheme.bodySmall?.copyWith(
                                  color: typing ? onBar.colorScheme.primary : onBar.colorScheme.onSurfaceVariant)))),
            ])),
          ])),
          actions: [
            if (canCall && _room.network!.video)
              IconButton(
                  tooltip: tr('Video call'), onPressed: () => _call(video: true), icon: const Icon(Icons.videocam_outlined)),
            if (canCall)
              IconButton(
                  tooltip: calls ? tr('Call') : tr('Open in the original app'),
                  onPressed: () => _call(video: false),
                  icon: Icon(calls ? Icons.call_outlined : Icons.open_in_new)),
            PopupMenuButton<Future<void> Function()>(
                tooltip: tr('More'),
                onSelected: (f) => f(),
                itemBuilder: (_) => [
                      menuEntry(Icons.info_outline, _room.isGroup ? tr('Group info') : tr('Contact info'), _info),
                      menuEntry(Icons.search, tr('Search'), _search),
                      menuEntry(Icons.calendar_today_outlined, tr('Go to date'), _toDate),
                      menuEntry(
                          Icons.summarize_outlined,
                          tr('Summarize'),
                          () => _ask((ai) async {
                                final text = await ai.summarize(_material(150));
                                if (context.mounted) await showText(context, tr('Summary'), text);
                              })),
                      menuEntry(
                          Icons.auto_awesome_outlined,
                          tr('Suggest a reply'),
                          () => _ask((ai) async {
                                final text = await ai.reply(_material(30));
                                if (mounted) _input.text = text.trim();
                              })),
                    ]),
          ]);
    final chain = _chain, shaded = _shaded && chain != null;
    final floating = DesignParts.of(context).floating;
    final chosen = widget.theme.backgroundOf(store.backgrounds[widget.rooms.first.id]);
    final background = widget.theme.chatBackground(s, chosen), picture = wallpaperOf(store, chosen);
    // Ohne Blasen steht der Text direkt auf dem Hintergrund und richtet sich nach ihm.
    Widget readable(Widget child) => widget.theme.stream ? Theme(data: onColor(t, background), child: child) : child;
    final planned = ListenableBuilder(
        listenable: widget.account.planned,
        builder: (context, _) => Unfold(child: switch (widget.account.planned.of(widget.rooms)) {
              [] => null,
              final list => _PlannedLine(list, onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => PlannedPage(account: widget.account, rooms: widget.rooms)));
                }),
            }));
    final composer = Composer(
        account: widget.account,
        room: _room,
        input: _input,
        focus: _focusNode,
        reply: _reply,
        edit: _edit,
        timeline: _timelines[_reply?.room.id],
        merged: widget.rooms.length > 1,
        onQuote: chain == null ? null : () => setState(() => _shaded = !_shaded),
        onDone: _done);
    final toEnd = ValueListenableBuilder(
        valueListenable: _atEnd,
        builder: (_, end, _) => AnimatedSwitcher(
            duration: Motion.of(context, Motion.bouncy, ms: 160).time,
            reverseDuration: const Duration(milliseconds: 160),
            switchInCurve: Motion.of(context, Motion.bouncy, ms: 160).curve,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
            child: end && _found == null
                ? const SizedBox.shrink()
                : FloatingActionButton.small(
                    heroTag: null,
                    tooltip: tr('To the latest messages'),
                    backgroundColor: s.surface,
                    foregroundColor: s.onSurface,
                    onPressed: _toEnd,
                    child: const Icon(Icons.keyboard_arrow_down))));
    // Der dunkle Grund einer Antwortkette und die Kette selbst, zwischen Kopfzeile und Eingabefeld.
    List<Widget> shades(EdgeInsets edge) => [
          Positioned.fill(top: edge.top, bottom: edge.bottom, child: IgnorePointer(child: _Shade(shaded))),
          Positioned.fill(
              top: edge.top,
              bottom: edge.bottom,
              child: IgnorePointer(
                  ignoring: !shaded,
                  child: AnimatedSwitcher(
                      duration: _Shade.time, child: shaded ? _shadedChain(chain) : const SizedBox.shrink()))),
        ];
    final page = Scaffold(
      // Schweben die Leisten, geht der Verlauf hinter ihnen durch. Ihre Höhe kommt als Rand bei ihm an.
      extendBody: floating,
      extendBodyBehindAppBar: floating,
      bottomNavigationBar: !floating
          ? null
          : Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: _Shade(shaded, child: Column(mainAxisSize: MainAxisSize.min, children: [planned, composer]))),
      appBar: PreferredSize(
          preferredSize: floating ? Size.fromHeight(bar.preferredSize.height + 10) : bar.preferredSize,
          child: Stack(fit: StackFit.passthrough, children: [
            ExcludeSemantics(excluding: shaded, child: _hover(context, Swap(cover: true, child: bar))),
            Positioned.fill(
                child: IgnorePointer(
                    ignoring: !shaded,
                    child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: _unshade,
                        child: _Shade(shaded)))),
          ])),
      body: ChatBackdrop(
        color: background,
        pattern: widget.theme.pattern && !widget.theme.stream,
        picture: picture == null ? null : Wallpaper(account: widget.account, id: picture),
        busy: picture != null || ownColor(chosen) != null,
        child: floating
            ? Builder(builder: (context) {
                final bars = MediaQuery.paddingOf(context), status = MediaQuery.viewPaddingOf(context).top;
                final several = widget.rooms.length > 1;
                return Stack(children: [
                  Positioned.fill(
                      child: ExcludeSemantics(
                          excluding: shaded, child: _messages(bars.copyWith(top: bars.top + (several ? 52 : 0))))),
                  // Unter der Uhr des Geräts läuft der Verlauf aus, sonst wäre beides nicht zu lesen.
                  Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: status + 16,
                      child: IgnorePointer(
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.5, 1],
                                      colors: [background, background.withValues(alpha: 0)]))))),
                  if (several)
                    Positioned(
                        left: 0,
                        right: 0,
                        top: bars.top,
                        child: ExcludeSemantics(excluding: shaded, child: Center(
                                heightFactor: 1,
                                child: Padding(
                                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                                    child: Hovering(radius: 22, child: _filters(s)))))),
                  Positioned(right: 12, bottom: bars.bottom + 8, child: ExcludeSemantics(excluding: shaded, child: toEnd)),
                  ...shades(bars),
                ]);
              })
            : Column(children: [
                Expanded(
                    child: Stack(children: [
                  Positioned.fill(
                      child: ExcludeSemantics(
                          excluding: shaded,
                          child: Column(children: [
                            if (widget.rooms.length > 1) _filters(s),
                            Expanded(
                                child: Stack(children: [
                              Positioned.fill(child: readable(_messages())),
                              Positioned(right: 12, bottom: 12, child: toEnd),
                            ])),
                            planned,
                          ]))),
                  ...shades(EdgeInsets.zero),
                ])),
                _Shade(shaded, child: composer),
              ]),
      ),
    );
    return PopScope(
        canPop: _marked.isEmpty && !shaded,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          shaded ? _unshade() : setState(_marked.clear);
        },
        child: DropArea(
            enabled: () => _inFront && _room.canSendDefaultMessages,
            label: tr('Drop files here to send them to {0}', [_receiver]),
            onDrop: _dropped,
            child: page));
  }

  /// Setzt die Kopfzeile in eine schwebende Leiste, wo das Theme es so will.
  Widget _hover(BuildContext context, Widget bar) {
    final t = Theme.of(context);
    if (!DesignParts.of(context).floating) return bar;
    return SafeArea(
        bottom: false,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
            child: Hovering(
                radius: 28,
                color: DesignParts.of(context).topBar,
                child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: Theme(
                        data: t.copyWith(appBarTheme: t.appBarTheme.copyWith(backgroundColor: DesignParts.of(context).topBar ?? t.colorScheme.surface)),
                        child: bar)))));
  }

  /// Schmale Leiste über dem Verlauf, um nur ein Netzwerk zu zeigen und darüber zu schreiben.
  Widget _filters(ColorScheme s) {
    Widget chip(String label, Widget? logo, bool on, Future<void> Function() tap) => ChoiceChip(
        label: Text(label),
        avatar: logo == null ? null : ExcludeSemantics(child: logo),
        selected: on,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        labelStyle: Theme.of(context).textTheme.labelMedium,
        side: BorderSide.none,
        backgroundColor: s.surface.withValues(alpha: DesignParts.of(context).floating ? 1 : 0.7),
        selectedColor: s.secondaryContainer,
        onSelected: (_) => _try(tap));
    return Semantics(
        container: true,
        label: tr('Show messages from'),
        child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: DesignParts.of(context).floating
                ? const EdgeInsets.symmetric(horizontal: 6)
                : const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Row(spacing: 6, children: [
              chip(tr('All'), null, _only == null, () => _filter(null)),
              for (final r in widget.account.store.mainFirst(widget.rooms))
                chip(r.networkName ?? r.title, switch (r.network) { final n? => NetworkLogo(n, size: 14), null => null },
                    _only == r.id, () => _filter(r)),
            ])));
  }

  Widget _retryMore() => _Grounded(Column(mainAxisSize: MainAxisSize.min, children: [
        Text(tr('Older messages couldn\'t be loaded.')),
        TextButton(onPressed: _more, child: Text(tr('Try again'))),
      ]));

  /// [edge] ist, was schwebende Leisten oben und unten verdecken.
  Widget _messages([EdgeInsets edge = EdgeInsets.zero]) {
    _scroll.covered = edge.top;
    if (_timelines.isEmpty || _finding) return const Center(child: Busy());
    final events = _events;
    // Bei einem Datum kann die Stelle unsichtbar sein, dann gilt die nächste sichtbare Nachricht.
    final focus = switch (_found) {
      null => null,
      final f when events.any((e) => e.eventId == f.eventId) => f.eventId,
      final f => events.where((e) => !e.originServerTs.isBefore(f.originServerTs)).lastOrNull?.eventId,
    };
    if (events.isEmpty) {
      return Center(
          child: _loadingMore
              ? const Busy()
              : _moreFailed
                  ? _retryMore()
                  : _Grounded(Text(tr('No messages yet.'))));
    }
    final many = widget.rooms.length > 1 && _only == null;
    final store = widget.account.store;
    final marks = {for (final b in store.bookmarks) b.event};
    final small = store.collapsed;
    final receipts = <String, ReadReceipts>{};
    final rows = _rowsOf(events);
    _notice(rows);
    final all = _entered || _found != null || _revealed >= rows.length;
    if (!all) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(rows.length));
    final unread = _unread;
    final border = unread == null ? -1 : rows.indexWhere((r) => r.last.eventId == unread.event);
    // Eine einzelne neue Nachricht braucht keinen Hinweis, der Chat öffnet trotzdem dort.
    final marker = unread != null && (unread.count > 1 || unread.more) ? border : -1;
    // So viele Zeilen wachsen von der Grenze aus nach unten.
    final below = _split ? border + 1 : 0;
    final extra = _loadingMore || _moreFailed ? 1 : 0;
    final shown = all ? rows.length + extra : _revealed;
    if (all && _scroll.opening) WidgetsBinding.instance.addPostFrameCallback((_) => _opened());
    Map<Key, int>? places;
    int? place(Key k) => (places ??= {for (final (i, r) in rows.indexed) ValueKey(_rowId(r)): i})[k];
    Widget line(int i) {
        if (i == rows.length) {
          return Padding(
              padding: const EdgeInsets.all(16),
              child: Center(child: _loadingMore ? const Busy() : _retryMore()));
        }
        final row = rows[i];
        // Ein Stapel steht für sein ältestes Bild, das liegt auch vorn.
        final e = row.last;
        final older = i + 1 < rows.length ? rows[i + 1].first : null;
        final newDay = older == null || dayOf(older.originServerTs) != dayOf(e.originServerTs);
        final found = focus != null && row.any((x) => x.eventId == focus);
        final timeline = _timelines[e.room.id]!;
        final read = receipts[e.room.id] ??= ReadReceipts(timeline);
        final id = _rowId(row), hit = id == _hit;
        final day = newDay ? dayLabel(e.originServerTs) : null;
        final banner = i == marker ? unread : null;
        final first = newDay || banner != null || older.senderId != e.senderId;
        // Nur wo Blasen zusammenrücken, hängt die Zeile auch an der nächsten.
        final newer = widget.theme.joined && i > 0 ? rows[i - 1].last : null;
        final last = newer == null || i - 1 == marker ||
            newer.senderId != e.senderId || dayOf(newer.originServerTs) != dayOf(e.originServerTs);
        final showNetwork = newDay || older.room.id != e.room.id;
        final bookmarked = row.any((x) => marks.contains(x.eventId));
        final marked = row.any((x) => _marked.contains(x.eventId)), choosing = _marked.isNotEmpty;
        final title = widget.theme.stream ? _titleOf(e.room) : null;
        final private = canWritePrivately(e.room, e.senderId), canReply = e.room.can('reply') && Call.of(e) == null;
        // Alles, wovon das Aussehen der Zeile abhängt.
        final from = <Object?>[
          for (final x in row) ...[
            x, x.status, x.redacted, read.read(x), read.answered(x), //
            for (final MapEntry(:key, :value) in (timeline.aggregatedEvents[x.eventId] ?? const {}).entries) ...[
              key,
              for (final y in value) ...[y, y.status, y.redacted],
            ],
          ],
          timeline, day, banner, first, many, showNetwork, bookmarked, private, canReply, //
          e.room.isGroup, e.senderFromMemoryOrFallback.calcDisplayname(), _transcripts[e.eventId], _wording.contains(e.eventId),
          _translations[e.eventId], marked, choosing, hit, //
          small.contains(e.room.id), last, title, widget.theme.design, widget.theme.radius, ...widget.theme.colors, language,
        ];
        // Ein Zitat hängt auch an der zitierten Nachricht, die Fundstelle an den Farben der Liste.
        final keep = !found && e.inReplyToEventId() == null;
        if (keep) {
          if (_rows[id] case (final had, final widget) when listEquals(had, from)) return widget;
        }
        final content = Column(children: [
          if (day != null) DayMark(day),
          if (banner != null) _UnreadMark(banner.count, more: banner.more),
          _Choosable(
              on: choosing,
              marked: marked,
              onTap: () => _mark(row),
              child: ColoredBox(
              key: _spots[id] ??= GlobalKey(),
              color: found || hit ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.18) : Colors.transparent,
              child: MessageBubble(
                  event: e,
                  stack: row.length > 1 ? row.reversed.toList() : const [],
                  timeline: timeline,
                  receipts: read,
                  theme: widget.theme,
                  first: first,
                  last: last,
                  showName: e.room.isGroup,
                  network: many ? e.room.network : null,
                  showNetwork: showNetwork,
                  transcript: _heard(e),
                  wording: _wording.contains(e.eventId),
                  onWording: _transcripts[e.eventId]?.short == null
                      ? null
                      : () => _switchWording(e),
                  translation: _translations[e.eventId],
                  collapsed: small.contains(e.room.id),
                  bookmarked: bookmarked,
                  title: title,
                  onName: private ? () => _sender(e) : null,
                  onLive: _live(e) ? () => _showLive(e) : null,
                  onQuote: e.inReplyToEventId() == null ? null : () => _toQuoted(e),
                  onReply: canReply ? () => _startReply(e) : null,
                  onActions: () => _actions(e, row),
                  onOpen: () => _open(e),
                  onReact: _react))),
        ]);
        final built = Arriving(
            key: found ? _target : ValueKey(id), isNew: () => _fresh.remove(id), own: e.senderId == e.room.client.userID, child: content);
        if (keep) _rows[id] = (from, built);
        return built;
    }

    return NotificationListener<ScrollMetricsNotification>(
        // Kommt unten etwas dazu, ändert sich der Abstand zum Ende auch ohne Scrollen.
        onNotification: (n) {
          if (n.depth == 0) _checkEnd();
          return false;
        },
        child: Opacity(
            // Bis die Stelle erreicht ist, würden die Zeilen nur springen.
            opacity: below > 0 && !all ? 0 : 1,
            child: CustomScrollView(
                controller: _scroll,
                reverse: true,
                center: _scroll.older,
                semanticChildCount: shown,
                // Rund um eine Fundstelle wird alles aufgebaut, damit sie anspringbar ist.
                // Sonst etwas mehr als üblich im Voraus, damit Bilder schon geladen sind,
                // wenn sie ins Bild kommen. Während der Chat hereinkommt, erst nur das
                // Sichtbare, damit der Übergang nicht stockt.
                scrollCacheExtent: ScrollCacheExtent.pixels(_found != null ? 20000 : _entered ? 1000 : 0),
                slivers: [
                  SliverPadding(
                      padding: EdgeInsets.only(bottom: below > 0 ? 8 + edge.bottom : 0),
                      sliver: SliverList.builder(
                          itemCount: math.min(below, shown),
                          // Kommt eine Nachricht dazu, wandern die Zeilen mit, statt alle neu
                          // aufgebaut zu werden und ihre Bilder neu zu laden.
                          findChildIndexCallback: (k) =>
                              switch (place(k)) { final i? when i < below => below - 1 - i, _ => null },
                          itemBuilder: (_, i) => line(below - 1 - i))),
                  SliverPadding(
                      key: _scroll.older,
                      padding: EdgeInsets.only(top: 8 + edge.top, bottom: below > 0 ? 0 : 8 + edge.bottom),
                      sliver: SliverList.builder(
                          itemCount: math.max(0, shown - below),
                          findChildIndexCallback: (k) =>
                              switch (place(k)) { final i? when i >= below => i - below, _ => null },
                          itemBuilder: (_, i) => line(below + i))),
                ])));
  }

  /// Die Zeilen des Verlaufs, neueste zuerst. Ein Stapel endet an der Grenze zum Ungelesenen.
  List<List<Event>> _rowsOf(List<Event> events) {
    final at = _unread == null ? -1 : events.indexWhere((e) => e.eventId == _unread!.event);
    if (at < 0) return groupMedia(events, _display);
    return [...groupMedia(events.sublist(0, at + 1), _display), ...groupMedia(events.sublist(at + 1), _display)];
  }

  /// Die Stelle zum Weiterlesen ist erreicht, ab jetzt bestimmt der Nutzer.
  void _opened() {
    if (!mounted || !_scroll.opening) return;
    _scroll.opening = false;
    _checkEnd();
    _moreIfNear();
  }

  void _reveal(int rows) {
    if (!mounted || _entered || _revealed >= rows) return;
    // Ist der Bildschirm voll, baut die Liste von selbst nichts weiter auf.
    final full = _scroll.hasClients && _scroll.position.maxScrollExtent > _scroll.position.minScrollExtent;
    setState(() => _revealed = full ? rows : math.min(rows, _revealed + _step));
  }

  /// Bleibt gleich, wenn eine eigene Nachricht beim Senden ihre endgültige Kennung bekommt.
  static String _rowId(List<Event> row) => row.last.transactionId ?? row.last.eventId.toString();

  /// Merkt sich, was seit dem letzten Aufbau unten dazukam. Nur das gleitet
  /// herein, nicht nachgeladener Verlauf und nicht viel auf einmal.
  void _notice(List<List<Event>> rows) {
    final before = _newest;
    _newest = rows.first.first;
    if (before == null || _found != null) return;
    if (!_atEnd.value) {
      // Wer mitten im Ungelesenen antwortet, will die eigene Nachricht auch sehen.
      final sent = _newest!;
      if (sent.status.isSending && _rowId([sent]) != _rowId([before])) {
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _toEnd() : null);
      }
      return;
    }
    final added = rows.takeWhile((r) => r.last.originServerTs.isAfter(before.originServerTs)).map(_rowId).toList();
    if (added.length <= 3) _fresh.addAll(added.where((id) => !_rows.containsKey(id)));
  }
}

/// Lässt eine neue Zeile einmal von unten hereingleiten. Sind Animationen am
/// Gerät ausgeschaltet, ist sie sofort da.
class Arriving extends StatefulWidget {
  const Arriving({super.key, required this.isNew, this.own = false, required this.child});

  /// Wird einmal gefragt, wenn die Zeile zum ersten Mal erscheint.
  final bool Function() isNew;

  /// Aus welcher Ecke die Blase in Material 3 Expressive aufgeht.
  final bool own;
  final Widget child;
  @override
  State<Arriving> createState() => _ArrivingState();
}

class _ArrivingState extends State<Arriving> with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(vsync: this, value: 1);
  late Animation<double> _size, _fade, _scale;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final spring = DesignParts.of(context).expressive;
    final move = Motion.of(context, Motion.smooth, ms: 200);
    Animation<double> along(Curve c, [double from = 0]) => _shown.drive(Tween(begin: from, end: 1.0).chain(CurveTween(curve: c)));
    _shown.duration = move.time;
    _size = along(move.curve);
    _fade = spring ? along(const Interval(0, 0.4)) : _size;
    _scale = spring ? along(Motion.bouncy.curve, 0.7) : kAlwaysCompleteAnimation;
    if (_asked) return;
    _asked = true;
    if (widget.isNew() && !stillDevice) _shown.forward(from: 0);
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _shown,
      // Nach der Bewegung wird nichts mehr beschnitten, sonst fehlte der Schatten der Blase.
      builder: (_, child) => ClipRect(
          clipBehavior: _shown.isCompleted ? Clip.none : Clip.hardEdge,
          child: Align(alignment: Alignment.topCenter, heightFactor: _size.value, child: child)),
      child: FadeTransition(
          opacity: _fade,
          child: ScaleTransition(
              scale: _scale, alignment: widget.own ? Alignment.bottomRight : Alignment.bottomLeft, child: widget.child)));
}

/// Während einer Auswahl zählt ein Tipp irgendwo in der Zeile, und nichts darin reagiert selbst.
class _Choosable extends StatelessWidget {
  const _Choosable({required this.on, required this.marked, required this.onTap, required this.child});
  final bool on, marked;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    // Der Aufbau bleibt gleich, sonst verlören Bilder und Sprachnachrichten ihren Zustand.
    return Semantics(
        selected: on ? marked : null,
        button: on ? true : null,
        child: GestureDetector(
            behavior: on ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
            onTap: on ? onTap : null,
            onSecondaryTap: on ? onTap : null,
            child: ColoredBox(
                color: marked ? s.primary.withValues(alpha: 0.18) : Colors.transparent,
                child: Row(children: [
                  Unfold(
                      axis: Axis.horizontal,
                      alignment: Alignment.centerRight,
                      child: !on
                          ? null
                          : Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Swap(
                                  scale: 0.5,
                                  child: Icon(
                                      key: ValueKey(marked),
                                      marked ? Icons.check_circle : Icons.circle_outlined,
                                      size: 22,
                                      color: marked ? s.primary : s.onSurfaceVariant)))),
                  Expanded(key: const ValueKey('row'), child: AbsorbPointer(absorbing: on, child: child)),
                ]))));
  }
}

/// Dunkler Grund hinter einer Antwortkette. Kopfzeile, Verlauf und Eingabefeld haben je einen eigenen.
class _Shade extends StatelessWidget {
  const _Shade(this.on, {this.child});
  final bool on;
  final Widget? child;
  static const time = Duration(milliseconds: 200);
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
      tween: ColorTween(end: on ? shade : Colors.transparent),
      duration: time,
      // Mit Kantenglättung bliebe zwischen den Flächen eine helle Linie.
      builder: (_, color, child) => ColoredBox(color: color ?? Colors.transparent, isAntiAlias: false, child: child),
      child: child);
}

/// Zeile über dem Textfeld, solange für diesen Chat noch etwas geplant ist.
class _PlannedLine extends StatelessWidget {
  const _PlannedLine(this.planned, {required this.onTap});
  final List<Planned> planned;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), s = t.colorScheme;
    final next = planned.first;
    return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Material(
            color: s.surface,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                onTap: onTap,
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(spacing: 10, children: [
                      Icon(Icons.schedule_send_outlined, size: 20, color: s.primary, semanticLabel: tr('Scheduled')),
                      Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr('{0} at {1}', [futureDay(next.at), clock(next.at)]), style: t.textTheme.labelMedium),
                        Text(next.label.replaceAll('\n', ' '),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                      ])),
                      if (planned.length > 1) Text(tr('{0} more', [planned.length - 1]), style: t.textTheme.labelMedium),
                      Icon(Icons.chevron_right, size: 20, color: s.onSurfaceVariant),
                    ])))));
  }
}

/// Steht zwischen der letzten gelesenen und der ersten ungelesenen Nachricht.
/// Text, der frei auf dem Hintergrund steht. Über einem Bild oder einer eigenen Farbe bekommt er eine Fläche.
class _Grounded extends StatelessWidget {
  const _Grounded(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) => !ChatBackdrop.busyOf(context) || DesignParts.of(context).stream
      ? child
      : DecoratedBox(
          decoration:
              BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(12)),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: child));
}

class _UnreadMark extends StatelessWidget {
  const _UnreadMark(this.count, {required this.more});
  final int count;
  final bool more;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), s = t.colorScheme;
    final text = tr('{0} new messages', ['$count${more ? '+' : ''}']);
    if (DesignParts.of(context).stream) return RuledLabel(text, color: s.primary, line: s.primary);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: DecoratedBox(
            decoration: ShapeDecoration(color: s.surface, shape: const StadiumBorder()),
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Text(text,
                    textAlign: TextAlign.center,
                    style: t.textTheme.labelMediumStrong?.copyWith(color: s.primary)))));
  }
}
