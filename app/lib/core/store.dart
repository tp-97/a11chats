import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vodozemac/vodozemac.dart' show CryptoUtils;

/// Automatische Regel für eingehende Nachrichten.
class Rule {
  const Rule({this.text = '', this.network = '', required this.action, this.label = ''});
  Rule.fromJson(Map<String, dynamic> j)
      : text = j['text'] as String? ?? '',
        network = j['network'] as String? ?? '',
        action = j['action'] as String? ?? 'label',
        label = j['label'] as String? ?? '';

  /// Kommt dieser Text vor (leer: immer) und stimmt das Netzwerk (leer: alle)?
  final String text, network;

  /// label, archive oder mute
  final String action;
  final String label;

  Map<String, dynamic> toJson() => {'text': text, 'network': network, 'action': action, 'label': label};

  bool matches(String body, String? net) =>
      (network.isEmpty || network == net) && (text.isEmpty || body.toLowerCase().contains(text.toLowerCase()));
}

/// Das SDK liest beim Entschlüsseln jedes Byte als eigenes Zeichen, aus „ü“ wird „Ã¼“. Frühere
/// Versionen haben das wieder gespeichert, bei jeder Änderung eine Ebene mehr. Deshalb so oft
/// zurück, bis der Text kein UTF-8 in Einzelbytes mehr ist.
@visibleForTesting
String readable(String s) {
  while (s.codeUnits.any((c) => c > 0x7f)) {
    try {
      s = utf8.decode(latin1.encode(s));
    } catch (_) {
      break;
    }
  }
  return s;
}

/// Text einer Sprachnachricht im Wortlaut und, wenn es eine gibt, die Kurzfassung ohne Füllwörter.
typedef Transcript = ({String text, String? short});

/// Einstellungen, die auf allen Geräten gleich sind. Der Server speichert sie
/// verschlüsselt, der Schlüssel entsteht aus dem Passwort in der App.
class Store extends ChangeNotifier {
  Store(this._client, this._prefs) {
    _sub = _client.onSync.stream.listen((s) {
      if (s.accountData?.any((e) => e.type == type) ?? false) reload();
    });
  }
  static const type = 'org.a11chats.private', transcriptType = 'org.a11chats.transcripts', _prefKey = 'dataKey';
  final Client _client;
  final SharedPreferences _prefs;
  late final StreamSubscription<SyncUpdate> _sub;
  Map<String, dynamic> _data = {};

  Uint8List? get _key {
    final s = _prefs.getString(_prefKey);
    return s == null ? null : base64Decode(s);
  }

  Future<void> setKey(Uint8List? key) async {
    key == null ? await _prefs.remove(_prefKey) : await _prefs.setString(_prefKey, base64Encode(key));
    if (key == null) _data = {};
  }

  /// Eigener Schlüssel für Daten, die nur auf diesem Gerät liegen. Null, solange niemand angemeldet ist.
  Uint8List? derive(String purpose) => switch (_key) {
        final k? => CryptoUtils.hmac(key: k, input: utf8.encode('a11chats/$purpose')),
        null => null,
      };

  Future<Map<String, dynamic>?> _open(BasicEvent? e, String name) async {
    final key = _key;
    final c = e?.content;
    if (key == null || c == null || c['ciphertext'] is! String) return null;
    try {
      final text = await SSSS.decryptAes(
          EncryptedContent(iv: c['iv'] as String, ciphertext: c['ciphertext'] as String, mac: c['mac'] as String),
          key,
          name);
      return jsonDecode(text, reviver: (_, v) => v is String ? readable(v) : v) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>> _seal(Map<String, dynamic> data, String name) async {
    final key = _key;
    if (key == null) throw StateError('Please sign out and in again.');
    final e = await SSSS.encryptAes(jsonEncode(data), key, name);
    return {'iv': e.iv, 'ciphertext': e.ciphertext, 'mac': e.mac};
  }

  Future<void> reload() async {
    await _client.accountDataLoading;
    final d = await _open(_client.accountData[type], type);
    if (d == null) return;
    _data = d;
    notifyListeners();
  }

  Future<void> _last = Future.value();

  /// Ändert ein Feld. [change] bekommt den aktuellen Stand vom Server, damit
  /// Änderungen anderer Geräte erhalten bleiben. Ist er nicht lesbar, wird
  /// nichts überschrieben.
  Future<void> _update(void Function() change) {
    final next = _last.then((_) async {
      final user = UserId(_client.userID!);
      try {
        final content = await _client.getAccountData(user, type);
        final d = await _open(BasicEvent(type: type, content: content), type);
        if (d == null && content.isNotEmpty) throw StateError('Settings cannot be read on this device');
        if (d != null) _data = d;
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      }
      change();
      notifyListeners();
      await _client.setAccountData(user, type, await _seal(_data, type));
    });
    _last = next.catchError((_) {});
    return next;
  }

  Future<void> _set(String field, Object? Function() value) =>
      _update(() => _data = {..._data, field: value()});

  List<T> _list<T>(String field, T Function(Object?) map) => [for (final x in (_data[field] as List? ?? const [])) map(x)];

  String get groqKey => _data['groqKey'] as String? ?? '';
  Future<void> setGroqKey(String v) => _set('groqKey', v.trim);

  String get giphyKey => _data['giphyKey'] as String? ?? '';
  Future<void> setGiphyKey(String v) => _set('giphyKey', v.trim);

  /// Chats, in denen neue Sprachnachrichten von selbst zu Text werden.
  Set<String> get autoTranscribe => _list('autoTranscribe', (x) => x as String).toSet();
  Future<void> setAutoTranscribe(String room, bool on) =>
      _set('autoTranscribe', () => [...(on ? {...autoTranscribe, room} : ({...autoTranscribe}..remove(room)))]);

  List<Rule> get rules => _list('rules', (x) => Rule.fromJson((x as Map).cast()));
  Future<void> addRule(Rule r) => _set('rules', () => [for (final x in rules) x.toJson(), r.toJson()]);
  Future<void> removeRule(Rule r) {
    final id = jsonEncode(r.toJson());
    return _set('rules', () => [for (final x in rules) if (jsonEncode(x.toJson()) != id) x.toJson()]);
  }

  /// Gespeicherte Sticker und GIFs als fertiger Nachrichteninhalt, der zuletzt gesendete oder neu
  /// aufgenommene zuerst.
  List<Map<String, dynamic>> get stickers => _list('stickers', (x) => (x as Map).cast());
  Future<void> addStickers(List<Map<String, dynamic>> s) => _set('stickers', () {
        final all = [...s, ...stickers];
        // Ist die Sammlung voll, fallen die am längsten nicht benutzten heraus, Favoriten erst ganz zum Schluss.
        for (var i = all.length - 1; i >= s.length && all.length > stickerLimit; i--) {
          if (!isFavorite(all[i])) all.removeAt(i);
        }
        return all.take(stickerLimit).toList();
      });

  /// Die Sammlung geht bei jeder geänderten Einstellung mit an den Server.
  static const stickerLimit = 300;
  Future<void> removeSticker(Map<String, dynamic> s) {
    final id = _stickerId(s);
    return _set('stickers', () => [for (final x in stickers) if (_stickerId(x) != id) x]);
  }

  /// Rückt einen gerade gesendeten Sticker nach vorn. Was nicht in der Sammlung ist, etwa ein GIF
  /// aus der Suche, kommt dadurch nicht hinein.
  Future<void> stickerSent(Map<String, dynamic> s) async {
    final id = _stickerId(s);
    if (stickers.indexWhere((x) => _stickerId(x) == id) <= 0) return;
    await _set('stickers', () {
      final all = stickers;
      final sent = all.where((x) => _stickerId(x) == id).toList();
      return [...sent, for (final x in all) if (!sent.contains(x)) x];
    });
  }

  static bool isFavorite(Map<String, dynamic> s) => s['favorite'] == true;

  /// Favoriten stehen in der Sammlung oben.
  Future<void> setFavorite(Map<String, dynamic> s, bool on) {
    final id = _stickerId(s);
    return _set('stickers', () => [
          for (final x in stickers)
            if (_stickerId(x) != id) x else {...x, 'favorite': on},
        ]);
  }

  /// Ein anderes Gerät kann den Sticker inzwischen zum Favoriten gemacht haben.
  static String _stickerId(Map<String, dynamic> s) => jsonEncode({...s}..remove('favorite'));

  /// Zusammengefasste Chats derselben Person.
  List<List<String>> get people => _list('people', (x) => (x as List).cast<String>());

  List<String> personOf(String room) => people.where((p) => p.contains(room)).firstOrNull ?? [room];

  /// Macht aus [rooms] eine Person, samt allem, was mit ihnen schon zusammengefasst ist.
  Future<void> mergePeople(Iterable<String> rooms) => _set('people', () {
        final joined = {for (final r in rooms) ...personOf(r)};
        return [
          for (final p in people)
            if (!p.any(joined.contains)) p,
          joined.toList(),
        ];
      });

  Future<void> splitPerson(String room) => _set('people', () => [
        for (final p in people)
          if (!p.contains(room)) p,
      ]);

  /// Chats, die der Nutzer als Hauptnetzwerk ihrer Person gewählt hat.
  Set<String> get main => _rooms('main');

  /// Macht [room] zum Hauptnetzwerk seiner Person. Ohne [on] gibt es für sie keines mehr.
  Future<void> setMain(String room, {bool on = true}) => _set('main', () {
        final person = personOf(room);
        return [
          for (final m in main)
            if (!person.contains(m)) m,
          if (on) room,
        ];
      });

  /// Der Chat, dessen Name, Bild und Netzwerk für die Person hinter [r] stehen. Ohne gewähltes
  /// Hauptnetzwerk ist das [r] selbst. Wohin geschrieben wird, hängt nicht davon ab.
  Room mainOf(Room r) {
    final chosen = main;
    if (chosen.isEmpty) return r;
    for (final id in personOf(r.id)) {
      if (!chosen.contains(id)) continue;
      if (_client.getRoomById(RoomId(id)) case final m? when m.membership == Membership.join) return m;
    }
    return r;
  }

  /// Chats einer Person fürs Anzeigen, das Hauptnetzwerk zuerst.
  List<Room> mainFirst(List<Room> rooms) {
    if (rooms.length < 2) return rooms;
    final id = mainOf(rooms.first).id;
    return [
      for (final r in rooms) if (r.id == id) r,
      for (final r in rooms) if (r.id != id) r,
    ];
  }

  /// Chats, die der Nutzer als Vorschlag zum Zusammenfassen abgelehnt hat.
  List<List<String>> get notSame => _list('notSame', (x) => (x as List).cast<String>());
  Future<void> setNotSame(List<String> rooms, bool on) => _set('notSame', () => [
        for (final n in notSame)
          if (!setEquals(n.toSet(), rooms.toSet())) n,
        if (on) rooms,
      ]);

  /// Hintergrund je Chat, sonst gilt der allgemeine.
  Map<String, String> get backgrounds => (_data['backgrounds'] as Map? ?? const {}).cast();
  Future<void> setBackground(String room, String? name) =>
      _set('backgrounds', () => {...backgrounds, room: ?name}..removeWhere((k, _) => name == null && k == room));

  /// Eigene Hintergrundbilder, das neueste zuerst. Jedes ist ein fertiger Inhalt wie bei Stickern. Die Bilder
  /// liegen verschlüsselt auf dem Server, der Schlüssel steht nur hier.
  List<Map<String, dynamic>> get pictures => _list('pictures', (x) => (x as Map).cast());
  static String pictureId(Map<String, dynamic> p) => (p['file'] as Map)['url'] as String;
  Map<String, dynamic>? picture(String id) => pictures.where((p) => pictureId(p) == id).firstOrNull;
  Future<void> addPicture(Map<String, dynamic> p) => _set('pictures', () => [p, ...pictures]);
  Future<void> removePicture(String id) =>
      _set('pictures', () => [for (final p in pictures) if (pictureId(p) != id) p]);

  Set<String> _rooms(String field) => _list(field, (x) => x as String).toSet();
  Future<void> _toggle(String field, String room, bool on) =>
      _set(field, () => [...(on ? {..._rooms(field), room} : ({..._rooms(field)}..remove(room)))]);

  /// Chats, deren Text in Chatliste und Benachrichtigung verborgen bleibt.
  Set<String> get obscured => _rooms('obscured');
  Future<void> setObscured(String room, bool on) => _toggle('obscured', room, on);

  /// Chats, in denen Linkvorschauen nur eine Zeile groß sind.
  Set<String> get collapsed => _rooms('collapsed');
  Future<void> setCollapsed(String room, bool on) => _toggle('collapsed', room, on);

  /// Vom Nutzer blockierte Personen, damit die Info-Seite den Stand kennt.
  Set<String> get blocked => _rooms('blocked');
  Future<void> setBlocked(String room, bool on) => _toggle('blocked', room, on);

  /// Zurückgestellte Chats und wann sie wieder auftauchen.
  Map<String, DateTime> get snoozed => {
        for (final MapEntry(:key, :value) in (_data['snoozed'] as Map? ?? const {}).entries)
          key as String: DateTime.fromMillisecondsSinceEpoch(value as int)
      };
  bool isSnoozed(String room) => snoozed[room]?.isAfter(DateTime.now()) ?? false;
  Future<void> setSnooze(String room, DateTime? until) => _set('snoozed', () {
        final all = {for (final MapEntry(:key, :value) in snoozed.entries) key: value.millisecondsSinceEpoch}..remove(room);
        return {...all, room: ?until?.millisecondsSinceEpoch};
      });

  /// Gemerkte Nachrichten, die neueste zuerst. Der Text bleibt in der Nachricht selbst.
  List<({String room, String event})> get bookmarks =>
      _list('bookmarks', (x) => (room: (x as Map)['room'] as String, event: x['event'] as String));
  bool isBookmarked(String event) => bookmarks.any((b) => b.event == event);
  Future<void> setBookmark(String room, String event, bool on) => _set('bookmarks', () => [
        if (on) {'room': room, 'event': event},
        for (final b in bookmarks.take(300)) if (b.event != event) {'room': b.room, 'event': b.event},
      ]);

  /// Kurzfassungen liegen als eigener Eintrag daneben, damit ältere Versionen der App den Wortlaut weiter lesen.
  static const _short = 'short:';

  Future<Map<String, String>> _transcripts(Room room) async =>
      (await _open(room.roomAccountData[transcriptType], transcriptType))?.cast<String, String>() ?? {};

  Future<Map<String, Transcript>> transcripts(Room room) async {
    final all = await _transcripts(room);
    return {
      for (final MapEntry(:key, :value) in all.entries)
        if (!key.startsWith(_short)) key: (text: value, short: all['$_short$key']),
    };
  }

  Future<void> saveTranscript(Room room, String eventId, Transcript t) async {
    final all = await _transcripts(room)
      ..[eventId] = t.text;
    if (t.short case final short?) all['$_short$eventId'] = short;
    // Der Server begrenzt die Größe eines Eintrags, die ältesten fallen heraus.
    while (all.length > 1 && jsonEncode(all).length > 40000) {
      final oldest = all.keys.first;
      all
        ..remove(oldest)
        ..remove('$_short$oldest');
    }
    final sealed = await _seal(all, transcriptType);
    await _client.setAccountDataPerRoom(UserId(_client.userID!), RoomId(room.id), transcriptType, sealed);
  }

  /// Gruppen, in denen nur Nachrichten an einen selbst gemeldet werden. Der Server kann das nicht
  /// entscheiden, weil er die Nachrichten nicht lesen kann.
  Set<String> get mentionsOnly => _rooms('mentionsOnly');
  Future<void> setMentionsOnly(String room, bool on) => _toggle('mentionsOnly', room, on);

  /// Textbausteine, der neueste zuerst.
  List<String> get snippets => _list('snippets', (x) => x as String);

  /// Ersetzt [old] durch [text]. Ohne [old] kommt er dazu, ohne [text] fällt er weg.
  Future<void> setSnippet(String? old, String? text) => _set('snippets', () {
        final all = [...snippets];
        final at = old == null ? -1 : all.indexOf(old);
        if (at >= 0) all.removeAt(at);
        if (text != null && !all.contains(text)) all.insert(at < 0 ? 0 : at, text);
        return all;
      });

  /// Meldet der Oberfläche, dass sich Angezeigtes geändert hat.
  void touch() => notifyListeners();

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
