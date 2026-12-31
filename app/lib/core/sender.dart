import 'package:matrix/matrix.dart' hide Contact;

import 'contacts.dart';
import 'i18n.dart';
import 'networks.dart';

extension A11Sender on Event {
  /// Name über oder vor einer Nachricht. Man selbst ist „Du“, nicht der eigene Profilname.
  String get senderLabel => senderId == room.client.userID ? tr('You') : senderFromMemoryOrFallback.calcDisplayname();
}

/// So lange darf eine Benachrichtigung auf Name oder Bild warten.
const senderWait = Duration(seconds: 2);

/// Name und Profilbild für die Benachrichtigung zu [e].
///
/// Mitglieder eines Chats lädt das SDK erst nach und nach. Fehlt der Absender noch, bildet es
/// aus der internen Kennung einen Namen wie „Whatsapp Lid-123“. Deshalb wird er hier geholt.
/// Bei zusammengefassten Chats gilt mit [mainOf] zuerst das Hauptnetzwerk, sonst helfen die
/// anderen Netzwerke derselben Person aus.
Future<({String name, Uri? avatar})> senderOf(Event e, List<String> Function(String id) personOf,
    [Room Function(Room)? mainOf]) async {
  final r = e.room, id = e.senderId;
  final user = await _load(r, id);
  final partner = r.partner;
  if (partner == null || id == r.client.userID) {
    return (name: bestName([?user?.displayName]) ?? _plain([user?.displayName]) ?? _fallback(r, id), avatar: user?.avatarUrl);
  }
  // Im Direktchat gilt zuerst, was auch in der Chatliste steht.
  final own = partner == id ? user : await _load(r, UserId(partner));
  final main = mainOf?.call(r) ?? r, other = main.id == r.id ? null : main.partner;
  final chosen = other == null ? null : await _load(main, UserId(other));
  final names = [
    if (other != null) ...[main.name, chosen?.displayName],
    r.name, own?.displayName, user?.displayName, //
  ];
  var avatar = (other == null ? null : main.avatar ?? chosen?.avatarUrl) ?? r.avatar ?? own?.avatarUrl ?? user?.avatarUrl;
  if (bestName(names.nonNulls) == null || avatar == null) {
    final others = [
      for (final x in personOf(r.id))
        if (x != r.id)
          if (r.client.getRoomById(RoomId(x)) case final o? when o.partner != null) o,
    ];
    final people = await Future.wait([for (final o in others) _load(o, UserId(o.partner!))]);
    for (final (i, o) in others.indexed) {
      names.addAll([o.name, people[i]?.displayName]);
      avatar ??= o.avatar ?? people[i]?.avatarUrl;
    }
  }
  return (name: bestName(names.nonNulls) ?? _plain(names) ?? phoneFromId(partner) ?? _fallback(r, id), avatar: avatar);
}

Future<User?> _load(Room r, UserId id) async {
  User? user;
  try {
    user = await r.requestUser(id, ignoreErrors: true).timeout(senderWait);
  } catch (_) {
    // Dann gilt, was schon da ist.
  }
  return user ?? r.getState(EventTypes.RoomMember, id)?.asUser(r);
}

/// Der erste Eintrag, auch wenn er nur aus einer Nummer besteht.
String? _plain(List<String?> names) => names.nonNulls.map((n) => n.trim()).where((n) => n.isNotEmpty).firstOrNull;

/// Die interne Kennung einer Bridge sagt niemandem etwas.
String _fallback(Room r, UserId id) =>
    phoneFromId(id) ??
    (networkStyles.keys.any((n) => id.startsWith('@${n}_'))
        ? tr('Unknown contact')
        : r.unsafeGetUserFromMemoryOrFallback(id).calcDisplayname());
