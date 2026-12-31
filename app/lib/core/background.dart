import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:matrix/matrix.dart' hide Contact, Device;
import 'package:shared_preferences/shared_preferences.dart';

import '../chats/avatar.dart';
import '../chats/chats_page.dart' show filterRooms, groupPeople;
import '../chats/media.dart';
import 'account.dart';
import 'ai.dart';
import 'call.dart';
import 'device.dart';
import 'format.dart';
import 'networks.dart';
import 'sender.dart';
import 'share.dart';
import 'i18n.dart';
import 'mentions.dart';
import 'store.dart';

/// Läuft, solange jemand angemeldet ist: Benachrichtigungen, Regeln und
/// automatische Umwandlung von Sprachnachrichten.
class Background {
  /// [missed] kam an, während die App noch startete.
  Background(this.account, this._prefs, {List<Event> missed = const []}) {
    _since = switch (_prefs.getInt(_sinceKey)) { final ms? => DateTime.fromMillisecondsSinceEpoch(ms), null => null };
    _subs = [
      account.client.onNotification.stream.listen((e) => _track(_notify(e))),
      account.client.onTimelineEvent.stream.where(isQuietCall).listen((e) => _track(_notify(e))),
      account.client.onTimelineEvent.stream.listen((e) => _track(_incoming(e))),
      account.client.onTimelineEvent.stream.listen(_targets.count),
      // Die Bridges schreiben in ihren Verwaltungschat, wenn sich an der Verbindung etwas ändert.
      account.client.onTimelineEvent.stream.listen((e) {
        if (e.senderId != account.client.userID && e.room.isBridgeControl && isFresh(e, since: _since)) _checkNetworks();
      }),
      account.client.onSync.stream.listen(_clear),
      account.client.onSync.stream.listen((_) => _seen()),
      account.client.onSync.stream.listen((_) => _previews()),
      if (kIsWeb) account.client.onSync.stream.listen((_) => _badge()),
    ];
    for (final e in missed) {
      _track(_notify(e));
    }
    _track(_restoreShown());
    account.store.addListener(_setAlarm);
    _setAlarm();
    if (kIsWeb) {
      account.store.addListener(_badge);
      account.client.roomsLoading?.then((_) => _badge()).ignore();
    }
    _previews();
    _targets.refresh();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      _wake();
      _targets.refresh();
      if (!_inFront) _checkNetworks(const Duration(minutes: 10));
    });
    Device.instance
      ..onReply = (room, text) async {
        await account.client.roomsLoading;
        final r = account.client.getRoomById(RoomId(room));
        await r?.sendTextEvent(text, parseCommands: false);
        if (r != null) await _markRead(r);
      }
      ..onRead = (room) async {
        await account.client.roomsLoading;
        final r = account.client.getRoomById(RoomId(room));
        if (r != null) await _markRead(r);
      };
  }
  final AccountService account;
  final SharedPreferences _prefs;
  late final _targets = ShareTargets(account.client, account.store, account.usage);
  late final List<StreamSubscription<Object?>> _subs;
  final _shown = <String>{};
  late final Timer _clock;
  bool _waking = false;

  static const _sinceKey = 'lastSync';

  /// Wann zuletzt Nachrichten abgeholt wurden, auch vor einem Neustart der App.
  DateTime? _since;
  int _saved = 0;

  void _seen() {
    final now = DateTime.now();
    _since = now;
    if (now.millisecondsSinceEpoch - _saved < 30000) return;
    _saved = now.millisecondsSinceEpoch;
    _prefs.setInt(_sinceKey, _saved).ignore();
  }

  /// Es wird noch etwas verschickt, und zuletzt ging es dabei um diese Zeit voran.
  bool get sending => account.outbox.busy;
  DateTime? get sendingMoved => account.outbox.moved;

  final _open = <Future<void>>{};
  void _track(Future<void> work) {
    final done = work.catchError((Object e) => Logs().w('Background work failed', e));
    _open.add(done);
    done.whenComplete(() => _open.remove(done));
  }

  /// Meldet getrennte Netzwerke. Ist die App offen, steht der Hinweis über der Chatliste.
  void _checkNetworks([Duration? older]) {
    final last = account.health.checked;
    if (older != null && last != null && DateTime.now().difference(last) < older) return;
    _track(account.health.check(notify: !_inFront));
  }

  /// Wartet, bis alles gemeldet und verarbeitet ist. Danach darf Android die App anhalten.
  Future<void> settle() async {
    if (!_inFront) _checkNetworks(const Duration(hours: 1));
    await _wake();
    final end = DateTime.now().add(const Duration(seconds: 40));
    // Neue Ereignisse liefern die Streams erst nach dem laufenden Schritt.
    await Future<void>.delayed(Duration.zero);
    while (_open.isNotEmpty && DateTime.now().isBefore(end)) {
      await Future.wait([..._open]).timeout(end.difference(DateTime.now()), onTimeout: () => const []);
    }
  }

  void _badge() => _closed ? null : Device.instance.badge(unreadChats(account.client.rooms,
      snoozed: {...account.store.snoozed.keys.where(account.store.isSnoozed)}, personOf: account.store.personOf));

  /// Chats, in denen etwas Neues wartet, ohne stumme, archivierte und zurückgestellte. Zusammengefasste zählen einmal.
  static int unreadChats(List<Room> all, {required Set<String> snoozed, required List<String> Function(String id) personOf}) =>
      groupPeople([for (final r in filterRooms(all, snoozed: snoozed)) if (r.isUnread && !r.muted) r], all, personOf).length;

  DateTime? _alarm;

  /// Stellt den Wecker für den nächsten zurückgestellten Chat, falls die App dann nicht läuft.
  void _setAlarm() {
    final next = account.store.snoozed.values.fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    if (next == _alarm) return;
    _alarm = next;
    Device.instance.setAlarm(next).ignore();
  }

  /// Benachrichtigungen von vor einem Neustart verschwinden sonst nicht, wenn der Chat woanders gelesen wird.
  Future<void> _restoreShown() async {
    _shown.addAll(await Device.instance.shownNotifications());
    await account.client.roomsLoading;
    _clearRead();
  }

  /// Holt zurückgestellte Chats zurück, sobald ihre Zeit gekommen ist.
  Future<void> _wake() async {
    if (_waking) return;
    _waking = true;
    try {
      for (final MapEntry(key: id, value: until) in account.store.snoozed.entries) {
        if (until.isAfter(DateTime.now())) continue;
        await account.store.setSnooze(id, null);
        final r = account.client.getRoomById(RoomId(id));
        final last = r?.lastEvent;
        if (r == null) continue;
        if (!r.isUnread) await r.markUnread(true);
        if (last != null) await _show(r, last, DateTime.now());
      }
    } catch (e) {
      Logs().w('Snoozed chat could not be restored', e);
    } finally {
      _waking = false;
    }
  }

  /// Gerade sichtbare Chats, sie brauchen keine Benachrichtigung. Gezählt, weil dieselbe
  /// Unterhaltung kurz zweimal offen sein kann, wenn eine Seite die andere ablöst.
  static final _visible = <String, int>{};
  static bool isVisible(String room) => _visible.containsKey(room);
  static void enter(String room) => _visible.update(room, (n) => n + 1, ifAbsent: () => 1);
  static void leave(String room) {
    final n = _visible[room] ?? 0;
    n > 1 ? _visible[room] = n - 1 : _visible.remove(room);
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed => true,
        _ => false,
      };

  /// Beim ersten Verbinden kommen alte Nachrichten an, die niemand mehr melden will.
  /// War das Gerät länger offline, zählt alles seit dem letzten Abholen als neu.
  static bool isFresh(Event e, {DateTime? since}) =>
      e.originServerTs.isAfter((since ?? DateTime.now()).subtract(const Duration(minutes: 10)));

  /// Telegram und Signal schreiben Anrufe teils als Hinweis. Dafür gibt es nach den Push-Regeln keine Meldung.
  static bool isQuietCall(Event e) =>
      e.messageType == MessageTypes.Notice && e.senderId != e.room.client.userID && Call.of(e) != null;

  Future<void> _notify(Event e) async {
    final r = e.room;
    if (r.isBridgeControl || r.archived || !isFresh(e, since: _since)) return;
    if (e.relationshipType == RelationshipTypes.edit || preview(e).isEmpty) return;
    if (_inFront && isVisible(r.id) || account.store.isSnoozed(r.id)) return;
    if (r.isGroup && account.store.mentionsOnly.contains(r.id) && !mentionsMe(e)) return;
    if (Call.of(e) case final call?) {
      if (call.handled) return _answered(r);
      if (r.muted || !call.news) return;
    }
    await _show(r, e, e.originServerTs);
  }

  /// Die letzte Meldung je Chat. Namen und Bilder laden verschieden lange, die Reihenfolge bleibt.
  final _posting = <String, Future<void>>{};
  bool _closed = false;

  Future<void> _show(Room r, Event e, DateTime at) {
    final sender = _sender(r, e), before = _posting[r.id], unread = r.notificationCount > 0;
    return _posting[r.id] = _post(r, e, at, sender, before, unread);
  }

  /// Der Anruf ist angenommen oder abgelehnt, „Eingehender Anruf“ stimmt nicht mehr.
  Future<void> _answered(Room r) {
    final before = _posting[r.id];
    return _posting[r.id] = () async {
      await before?.catchError((Object _) {});
      await Device.instance.cancelCall(r.id);
    }();
  }

  Future<({String name, Uint8List? picture})> _sender(Room r, Event e) async {
    final s = await senderOf(e, account.store.personOf, account.store.mainOf);
    if (r.isGroup && r.name.isEmpty) {
      await r.loadHeroUsers().timeout(senderWait).then<void>((_) {}, onError: (Object _) {});
    }
    final picture = switch (s.avatar) {
      final a? => await loadAvatar(account.client, a).timeout(senderWait, onTimeout: () => null),
      null => null,
    };
    return (name: s.name, picture: picture);
  }

  Future<void> _post(Room r, Event e, DateTime at, Future<({String name, Uint8List? picture})> sender,
      Future<void>? before, bool unread) async {
    final s = await sender;
    await before?.catchError((Object _) {});
    // Inzwischen abgemeldet oder woanders gelesen.
    if (_closed || unread && r.notificationCount == 0) return;
    _shown.add(r.id);
    final title = r.partner == null || e.senderId == r.client.userID ? account.store.mainOf(r).title : s.name;
    if (Call.of(e) case final call?) {
      return Device.instance.notifyCall(
          room: r.id,
          title: title,
          text: r.isGroup ? '${s.name}: ${call.label}' : call.label,
          at: at,
          network: r.network,
          account: r.accountName,
          picture: s.picture);
    }
    await Device.instance.notify(
        room: r.id,
        title: title,
        sender: s.name,
        picture: s.picture,
        text: e.type == EventTypes.Encrypted || account.store.obscured.contains(r.id) ? tr('New message') : preview(e),
        at: at,
        group: r.isGroup,
        account: r.accountName);
  }

  void _clear(SyncUpdate _) => _clearRead();

  void _clearRead() {
    for (final id in [..._shown]) {
      // Zurückgeholte Chats sind nur als ungelesen markiert, ohne neue Nachrichten.
      if (account.client.getRoomById(RoomId(id))?.isUnread ?? false) continue;
      _shown.remove(id);
      Device.instance.cancelNotification(id).ignore();
    }
  }

  final _tried = <String, DateTime>{};
  final _named = <String>{};
  bool _decrypting = false;

  /// Namen und Vorschau der Chatliste. Die Vorschau ist nach einem Neustart oder auf einem neuen
  /// Gerät noch verschlüsselt. Holt den Schlüssel nach, höchstens einmal pro Minute.
  /// Nach dem Einrichten der Schlüssel sofort noch einmal lesen.
  void retryPreviews() {
    _tried.clear();
    _previews();
  }

  Future<void> _previews() async {
    if (_decrypting) return;
    _decrypting = true;
    try {
      for (final r in [...account.client.rooms]) {
        if (r.name.isEmpty && _named.add(r.id)) {
          await r.loadHeroUsers();
          account.store.touch();
        }
      }
      for (final r in [...account.client.rooms]) {
        final last = r.lastEvent;
        if (last == null || last.type != EventTypes.Encrypted && !_isEdit(last)) continue;
        final before = _tried[last.eventId];
        if (before != null && DateTime.now().difference(before) < const Duration(minutes: 1)) continue;
        _tried[last.eventId] = DateTime.now();
        if (last.type == EventTypes.Encrypted) {
          final open = await account.client.encryption?.decryptRoomEvent(last, waitForKeyBackupAndRetry: true);
          if (open != null && open.type != EventTypes.Encrypted && r.lastEvent?.eventId == open.eventId) {
            // Der Schlüssel ist jetzt da, damit liest und speichert das SDK sie neu.
            await r.refreshLastEvent();
            account.store.touch();
          }
        }
        if (r.lastEvent case final e? when _isEdit(e)) await _skipEdits(r, e);
      }
    } catch (e) {
      Logs().w('Preview could not be decrypted', e);
    } finally {
      _decrypting = false;
    }
  }

  static bool _isEdit(Event e) => e.relationshipType == RelationshipTypes.edit;

  /// Eine Bearbeitung trägt die Zeit, zu der sie ankam. Meldet WhatsApp alte Medien als verloren,
  /// stünde der Chat sonst mit der heutigen Uhrzeit ganz oben. Es zählt die letzte echte Nachricht.
  Future<void> _skipEdits(Room r, Event edit) async {
    final client = r.client;
    final filter = jsonEncode(StateFilter(types: client.roomPreviewLastEvents.toList()).toJson());
    String? from;
    for (var page = 0; page < 20; page++) {
      final part = await client.getRoomEvents(r.id, Direction.b, from: from, limit: 100, filter: filter);
      for (final m in part.chunk) {
        var e = Event.fromMatrixEvent(m, r, status: EventStatus.synced);
        if (_isEdit(e)) continue;
        if (e.type == EventTypes.Encrypted) {
          e = await client.encryption?.decryptRoomEvent(e, waitForKeyBackupAndRetry: true) ?? e;
        }
        // Inzwischen kam etwas Neues.
        if (r.lastEvent?.eventId != edit.eventId) return;
        // ignore: invalid_use_of_internal_member
        r.lastEvent = withEdit(e, edit);
        // ignore: invalid_use_of_internal_member
        await client.database.transaction(() => client.storeFetchedLastEvents([r]));
        account.store.touch();
        return;
      }
      from = part.end;
      if (from == null) return;
    }
  }

  Future<void> _markRead(Room r) async {
    final last = r.lastEvent;
    if (last != null) await r.setReadMarker(EventId(last.eventId), mRead: last.eventId);
    if (r.markedUnread) await r.markUnread(false);
  }

  Future<void> _incoming(Event e) async {
    final r = e.room;
    if (e.type != EventTypes.Message || e.senderId == account.client.userID || r.isBridgeControl || !isFresh(e, since: _since)) return;
    if (e.relationshipType == RelationshipTypes.edit) return;
    try {
      for (final rule in account.store.rules) {
        if (!rule.matches(e.body, r.network?.id)) continue;
        switch (rule.action) {
          case 'archive':
            if (!r.archived) await r.setLowPriority(true);
          case 'mute':
            if (!r.muted) await r.setPushRuleState(PushRuleState.dontNotify);
          default:
            if (rule.label.isNotEmpty && !r.labels.contains(rule.label)) await r.addTag('$labelPrefix${rule.label}');
        }
      }
      if (e.messageType == MessageTypes.Audio && account.store.autoTranscribe.contains(r.id)) {
        await transcribe(account, e);
      }
    } catch (x) {
      Logs().w('Automation failed', x);
    }
  }

  void dispose() {
    _closed = true;
    _clock.cancel();
    account.store.removeListener(_setAlarm);
    if (kIsWeb) {
      account.store.removeListener(_badge);
      Device.instance.badge(0);
    }
    _prefs.remove(_sinceKey).ignore();
    _targets.dispose();
    for (final s in _subs) {
      s.cancel();
    }
  }
}

final _running = <String, Future<Transcript>>{};

/// Wandelt eine Sprachnachricht einmal um, kürzt sie und merkt sich beides.
Future<Transcript> transcribe(AccountService account, Event e) => _running.putIfAbsent(e.eventId, () async {
      try {
        final known = (await account.store.transcripts(e.room))[e.eventId];
        if (known != null) return known;
        final f = await loadAttachment(e);
        final ai = Ai(account.store.groqKey);
        final text = await ai.transcribe(f.bytes, f.mimeType);
        String? short;
        try {
          short = await ai.shorten(text).timeout(const Duration(seconds: 20));
        } catch (x) {
          // Der Wortlaut ist da, kürzen lässt er sich auch später.
          Logs().w('Shortening failed', x);
        }
        final done = (text: text, short: short);
        await account.store.saveTranscript(e.room, e.eventId, done);
        return done;
      } finally {
        _running.remove(e.eventId)?.ignore();
      }
    });
