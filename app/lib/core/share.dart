import 'dart:convert';
import 'dart:math' as math;

import 'package:matrix/matrix.dart' hide Device;
import 'package:shared_preferences/shared_preferences.dart';

import '../chats/avatar.dart';
import '../chats/chats_page.dart' show filterRooms, groupPeople;
import 'device.dart';
import 'networks.dart';
import 'store.dart';

/// Wie oft in einen Chat geschrieben wird. Neues zählt mehr: Nach 30 Tagen ist
/// eine Nachricht noch halb so viel wert.
class Usage {
  Usage(this._prefs) {
    try {
      final saved = jsonDecode(_prefs.getString(_prefKey) ?? '{}') as Map<String, dynamic>;
      _scores.addAll(saved.map((k, v) => MapEntry(k, (v as num).toDouble())));
    } catch (_) {
      // Dann wird neu gezählt.
    }
  }
  static const _prefKey = 'chatUsage';
  static final _start = DateTime.utc(2026);
  final SharedPreferences _prefs;
  final _scores = <String, double>{};

  /// Noch nie gezählt, etwa gleich nach dem Update auf diese Version.
  bool get isNew => !_prefs.containsKey(_prefKey);
  double operator [](String room) => _scores[room] ?? 0;

  /// Statt Altes abzuwerten, zählt jede spätere Nachricht mehr. Die Reihenfolge ist
  /// dieselbe, und es ist egal, wann und in welcher Folge gezählt wird.
  void add(String room, DateTime at) =>
      _scores[room] = this[room] + math.pow(2, at.difference(_start).inMinutes / const Duration(days: 30).inMinutes);

  Future<void> save() => _prefs.setString(_prefKey, jsonEncode(_scores));

  Future<void> clear() async {
    _scores.clear();
    await _prefs.remove(_prefKey);
  }
}

/// Die meistgenutzten Chats, in die man schreiben kann. Zusammengefasste Personen kommen
/// einmal vor. Bei Gleichstand gilt die Reihenfolge der Chatliste.
List<Room> topChats(Iterable<Room> all, Usage usage, List<String> Function(String id) personOf, {int limit = 8}) {
  final list = <(Room, double)>[];
  for (final person in groupPeople(filterRooms(all), all, personOf)) {
    final open = [for (final r in person) if (r.canSendDefaultMessages) r];
    if (open.isEmpty) continue;
    final best = open.reduce((a, b) => usage[b.id] > usage[a.id] ? b : a);
    list.add((best, open.fold(0, (n, r) => n + usage[r.id])));
  }
  final place = {for (final (i, (r, _)) in list.indexed) r: i};
  list.sort((a, b) => a.$2 == b.$2 ? place[a.$1]!.compareTo(place[b.$1]!) : b.$2.compareTo(a.$2));
  return [for (final (r, _) in list.take(limit)) r];
}

/// Namen für das Teilen-Menü. Bei gleichen Namen steht das Netzwerk dabei, wenn nötig mit dem Konto.
/// Mit [mainOf] heißen zusammengefasste Chats wie im Hauptnetzwerk.
List<String> shareNames(List<Room> rooms, [Room Function(Room)? mainOf]) {
  final titles = [for (final r in rooms) (mainOf?.call(r) ?? r).title];
  return [
    for (final (i, r) in rooms.indexed)
      switch (r.network) {
        final n? when titles.where((t) => t == titles[i]).length > 1 =>
          '${titles[i]} (${[n.name, ?r.accountName].join(', ')})',
        _ => titles[i],
      },
  ];
}

/// Hält die Chats im Teilen-Menü von Android aktuell.
class ShareTargets {
  ShareTargets(this._client, this._store, this._usage);
  final Client _client;
  final Store _store;
  final Usage _usage;
  bool _due = true, _busy = false, _closed = false;
  DateTime? _checked;
  String? _sent;

  static bool _counts(Event e, String? me) =>
      e.senderId == me &&
      e.status.isSynced &&
      const {EventTypes.Message, EventTypes.Encrypted, EventTypes.Sticker}.contains(e.type) &&
      e.relationshipType != RelationshipTypes.edit;

  /// Zählt eine eigene Nachricht, auch wenn sie auf einem anderen Gerät geschrieben wurde.
  void count(Event e) {
    if (!Device.android || !_counts(e, _client.userID) || e.room.isBridgeControl) return;
    _usage.add(e.room.id, e.originServerTs);
    _due = true;
    if (DateTime.now().difference(e.originServerTs) < const Duration(minutes: 10)) {
      Device.instance.chatUsed(e.room.id).ignore();
    }
  }

  /// Beim ersten Mal zählt, was schon auf dem Gerät liegt.
  Future<void> _countSaved() async {
    final rooms = filterRooms(_client.rooms);
    for (final r in rooms.take(60)) {
      for (final e in await _client.database.getEventList(r, limit: 100)) {
        if (_counts(e, _client.userID)) _usage.add(r.id, e.originServerTs);
      }
    }
  }

  /// Meldet die Chats an Android, sobald sich etwas geändert haben kann.
  Future<void> refresh() async {
    if (!Device.android || _busy || _closed) return;
    // Namen, Bilder und Archiv ändern sich selten, dafür reicht ein Blick alle zehn Minuten.
    final last = _checked;
    if (!_due && last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return;
    _busy = true;
    try {
      await _client.roomsLoading;
      if (_client.rooms.isEmpty) return;
      _due = false;
      if (_usage.isNew) await _countSaved();
      final rooms = topChats(_client.rooms, _usage, _store.personOf);
      final names = shareNames(rooms, _store.mainOf), avatars = [for (final r in rooms) _store.mainOf(r).avatar];
      final pictures = [for (final a in avatars) switch (a) { final a? => await loadAvatar(_client, a), null => null }];
      final state = jsonEncode([for (final (i, r) in rooms.indexed) [r.id, names[i], pictures[i] == null ? null : '${avatars[i]}']]);
      if (_closed) return;
      if (state != _sent) {
        final ok = await Device.instance.setShareTargets([
          for (final (i, r) in rooms.indexed) {'room': r.id, 'name': names[i], 'picture': pictures[i]},
        ]);
        if (ok) _sent = state;
      }
      if (_closed) return;
      await _usage.save();
      _checked = DateTime.now();
    } catch (e) {
      Logs().w('Share targets could not be updated', e);
    } finally {
      _busy = false;
    }
  }

  void dispose() => _closed = true;
}
