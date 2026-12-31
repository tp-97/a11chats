import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' show MatrixFile;
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import 'accounts.dart';
import 'files.dart';
import 'i18n.dart';
import 'networks.dart';
import 'browser_stub.dart' if (dart.library.js_interop) 'browser.dart' as web;

/// Eine Datei, die eine andere App teilt. Gelesen wird sie erst beim Senden.
class SharedFile {
  const SharedFile(this.uri, this.name, this.mime) : local = null;

  /// Im Browser liegt die Datei schon bereit und hat keine Adresse.
  SharedFile.local(LocalFile this.local)
      : uri = '',
        name = local.name,
        mime = local.mime.isEmpty ? null : local.mime;
  final String uri, name;
  final String? mime;
  final LocalFile? local;

  /// Art der Nachricht, die daraus wird, etwa m.image.
  String get type => MatrixFile.msgTypeFromMime(mime ?? '');
}

/// Position des Geräts, die Genauigkeit in Metern.
typedef Position = ({double lat, double lon, double? accuracy});

/// Ein Sticker, den WhatsApp auf dem Gerät abgelegt hat.
typedef DeviceSticker = ({String uri, String name});

/// Was aus dem Öffnen einer gespeicherten Datei wurde.
enum FileOpening { opened, gone, noApp }

/// Was eine andere App über das Teilen-Menü geschickt hat.
class Shared {
  const Shared({this.room, this.text = '', this.files = const []});
  Shared.fromMap(Map<Object?, Object?> m)
      : room = m['room'] as String?,
        text = m['text'] as String? ?? '',
        files = [
          for (final f in (m['files'] as List).cast<Map<Object?, Object?>>())
            SharedFile(f['uri'] as String, f['name'] as String, f['mime'] as String?),
        ];

  /// Chat, der im Teilen-Menü direkt gewählt wurde.
  final String? room;
  final String text;
  final List<SharedFile> files;
}

/// Verbindung zu allem, was nur das Gerät kann. Im Browser fehlen Telefonbuch
/// und Hintergrunddienst, dort sind die Aufrufe wirkungslos.
class Device {
  Device._() {
    if (kIsWeb) {
      web.onShared(() => _shared.add(null));
      web.onNotification(clicked);
    }
    if (!android) return;
    _channel.setMethodCallHandler((c) async {
      final a = (c.arguments as Map?)?.cast<String, dynamic>() ?? const {};
      switch (c.method) {
        case 'open':
          _open(a['room'] as String);
        case 'shared':
          _shared.add(null);
        case 'reply':
          await onReply?.call(a['room'] as String, a['text'] as String);
        case 'read':
          await onRead?.call(a['room'] as String);
        case 'wake':
          return await onWake?.call() ?? true;
        case 'update':
          onUpdate?.call(a['state'] as String);
      }
      return null;
    });
  }
  static final Device instance = Device._();
  static const _channel = MethodChannel('a11chats/device');
  static bool get android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final _opened = StreamController<String>.broadcast();

  /// Chats, die über eine Benachrichtigung oder das Telefonbuch geöffnet werden.
  Stream<String> get opened => _opened.stream;
  void openChat(String room) => _opened.add(room);

  final _chats = StreamController<void>.broadcast();

  /// Zurück zur Chatliste, egal was gerade darüber liegt.
  Stream<void> get chats => _chats.stream;
  void showChats() => _chats.add(null);

  /// So nennt Android die Seite „Netzwerke“, wenn eine Meldung dazu angetippt wurde.
  static const _networksPage = 'a11:networks';
  final _networks = StreamController<void>.broadcast();

  /// Eine Meldung über ein getrenntes Netzwerk wurde angetippt.
  Stream<void> get networks => _networks.stream;
  void _open(String room) => room == _networksPage ? _networks.add(null) : _opened.add(room);

  final _shared = StreamController<void>.broadcast();

  /// Eine andere App hat etwas geteilt, abzuholen mit [takeShared].
  Stream<void> get shared => _shared.stream;
  Future<void> Function(String room, String text)? onReply;
  Future<void> Function(String room)? onRead;

  /// Wecksignal über Google oder ein fälliger zurückgestellter Chat.
  Future<bool> Function()? onWake;

  /// Rückmeldung zur Installation: confirm, aborted, conflict, storage oder failed.
  void Function(String state)? onUpdate;

  /// Im Browser wurde auf eine Meldung geklickt.
  @visibleForTesting
  void clicked(String tag, String action, String text) {
    if (tag.startsWith(_networkPrefix)) return _networks.add(null);
    tag = _roomOf(tag);
    switch (action) {
      case 'reply':
        onReply?.call(tag, text).ignore();
      case 'read':
        onRead?.call(tag).ignore();
      default:
        _opened.add(tag);
    }
  }

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!android) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  /// Chat, mit dem die App gestartet wurde. Im Browser kommt er über [opened].
  Future<String?> initialRoom() async {
    if (kIsWeb) {
      await web.takeClick();
      return null;
    }
    final room = await _call<String>('initialRoom');
    if (room != _networksPage) return room;
    _networks.add(null);
    return null;
  }

  Future<bool> askNotifications() async =>
      kIsWeb ? web.askPermission() : await _call<bool>('askNotifications') ?? false;

  Future<bool> askMicrophone() async => await _call<bool>('askMicrophone') ?? false;

  Future<bool> askCamera() async => await _call<bool>('askCamera') ?? false;

  Future<bool> askLocation() async => await _call<bool>('askLocation') ?? false;

  /// Wo das Gerät gerade ist und auf wie viele Meter genau. Null, wenn es sich nicht feststellen lässt.
  /// Der Browser fragt dabei selbst um Erlaubnis.
  Future<Position?> position() async {
    if (kIsWeb) return web.position();
    try {
      final m = await _call<Map<Object?, Object?>>('location');
      return m == null ? null : (lat: m['lat'] as double, lon: m['lon'] as double, accuracy: m['accuracy'] as double?);
    } on PlatformException catch (e) {
      if (e.code == 'off') throw ApiException(tr('Location is turned off on this device. Please turn it on and try again.'));
      rethrow;
    }
  }

  /// Erteilte Berechtigungen: notifications, battery, contacts, microphone, camera, location.
  Future<Map<String, bool>> permissions() async =>
      (await _call<Map<Object?, Object?>>('permissions'))?.cast<String, bool>() ?? const {};

  /// Öffnet die Systemeinstellungen der App, bei [notifications] gleich die Seite dafür.
  Future<void> openSettings({bool notifications = false}) =>
      _call('openSettings', {'page': notifications ? 'notifications' : 'app'});

  /// Bittet den Startbildschirm, den Chat dort abzulegen.
  Future<bool> pinChat(String room, String name, Uint8List? picture) async =>
      await _call<bool>('pinChat', {'room': room, 'name': name, 'picture': picture}) ?? false;

  /// Gibt es ein Teilen-Menü für diese Art Datei? Im Browser hängt das von ihm und vom System ab.
  bool canShare(String mime) => android || kIsWeb && web.canShare(mime);

  /// Öffnet das Teilen-Menü von Android oder vom Browser.
  Future<void> share(String name, String mime, Uint8List bytes) =>
      kIsWeb ? web.share(name, mime, bytes) : _call<bool>('share', {'name': name, 'mime': mime, 'bytes': bytes});

  /// Fragt nach dem Speicherort und liefert die Adresse der Datei, oder null, wenn jemand abbricht.
  /// Mit [keep] lässt sie sich später noch mit [openFile] öffnen. Nur für Android.
  Future<String?> saveFile(String name, String mime, Uint8List bytes, {required bool keep}) =>
      _call('saveFile', {'name': name, 'mime': mime, 'bytes': bytes, 'keep': keep});

  /// Damit sich eine gerade ausgewählte Datei auch später noch mit [openFile] öffnen lässt.
  /// Liefert false, wenn Android das für diese Datei nicht erlaubt.
  Future<bool> keepFile(String uri) async => await _call<bool>('keepFile', {'uri': uri}) ?? false;

  Future<bool> fileExists(String uri) async => await _call<bool>('fileExists', {'uri': uri}) ?? false;

  /// Zeigt eine gespeicherte Datei in der passenden App.
  Future<FileOpening> openFile(String uri, String mime) async =>
      FileOpening.values.asNameMap()[await _call<String>('openFile', {'uri': uri, 'mime': mime})] ?? FileOpening.gone;

  /// Lädt die Web-App neu, danach läuft die Version, die auf dem Server liegt.
  void reload() => web.reload();

  /// Im Browser öffnet ein Rechtsklick ab jetzt nur noch das Menü der App.
  void claimRightClick() => web.claimRightClick();

  /// Meldet im Browser eingefügte Bilder, solange [wanted] zutrifft. Android liefert sie über die Tastatur.
  void Function() onPastedPicture(bool Function() wanted, void Function(Uint8List) take) =>
      web.onPastedPicture(wanted, take);

  /// Im Browser öffnet eine Datei, die neben einen Chat fällt, ab jetzt nicht mehr sich selbst statt der App.
  void claimDrops() => web.claimDrops();

  /// Meldet im Browser Dateien, die ins Fenster gezogen werden, siehe browser.dart.
  void Function() onDroppedFiles(
          {required bool Function(double x, double y) over,
          required void Function() out,
          required void Function(List<LocalFile> files, {required bool folders}) take}) =>
      web.onDroppedFiles(over: over, out: out, take: take);

  /// Holt ab, was zuletzt geteilt wurde, höchstens einmal.
  Future<Shared?> takeShared() async {
    if (web.takeShared() case final s?) {
      return Shared(text: s.text, files: [for (final f in s.files) SharedFile.local(f)]);
    }
    return switch (await _call<Map<Object?, Object?>>('takeShared')) {
      final m? => Shared.fromMap(m),
      null => null,
    };
  }

  /// Liest eine geteilte Datei, oder liefert null, wenn sie größer als [limit] ist.
  Future<Uint8List?> readShared(SharedFile f, int limit) async {
    if (f.local case final l?) return (await l.length() ?? 0) > limit ? null : await l.read();
    final path = await _call<String>('copyShared', {'uri': f.uri, 'limit': limit});
    return path == null ? null : await takeFile(path);
  }

  Future<Uint8List?> sharedThumbnail(SharedFile f) async => switch (f.local) {
        final l? => l.picture ? await readShared(f, uploadLimit) : null,
        null => await _call('sharedThumbnail', {'uri': f.uri}),
      };

  /// Zeigt im Browser, wie viele Chats ungelesen sind. Android zählt am App-Symbol die Benachrichtigungen.
  void badge(int count) => web.badge(count);

  /// Zeigt der Browser diese Art Datei selbst an? Dann öffnet [viewPdf] sie in einem neuen Tab.
  bool canView(String mime) => web.canView(mime);
  Future<bool> viewPdf(Future<Uint8List> Function() load) => web.viewPdf(load);

  /// Erstes Bild eines aufgenommenen Videos als JPEG.
  Future<Uint8List?> videoFrame(String path) => _call('videoFrame', {'path': path});

  /// Fragt nach dem Ordner mit den Stickern von WhatsApp. Android merkt sich die Freigabe.
  Future<bool> askStickerFolder() async => await _call<bool>('askStickerFolder') ?? false;

  /// Sticker aus dem freigegebenen Ordner, der neueste zuerst. Ohne Freigabe null.
  Future<List<DeviceSticker>?> stickers() async => (await _call<List<Object?>>('stickers'))
      ?.cast<Map<Object?, Object?>>()
      .map((m) => (uri: m['uri'] as String, name: m['name'] as String))
      .toList();
  Future<Uint8List?> readSticker(DeviceSticker s) => _call('readSticker', {'uri': s.uri});

  /// Chats, die Android oben im Teilen-Menü anbietet, der wichtigste zuerst.
  Future<bool> setShareTargets(List<Map<String, Object?>> chats) async =>
      await _call<bool>('shareTargets', {'chats': chats}) ?? false;

  /// Meldet Android, dass in diesen Chat geschrieben wurde.
  Future<void> chatUsed(String room) => _call('chatUsed', {'room': room});

  /// Installierte Version und passende Prozessortypen, der beste zuerst.
  Future<(String, List<String>)?> appInfo() async {
    final i = await _call<Map<Object?, Object?>>('appInfo');
    return i == null ? null : (i['version'] as String, (i['abis'] as List).cast<String>());
  }

  /// Übergibt die Datei an Android. Liefert false, wenn sie beschädigt ist.
  Future<bool> installUpdate(String path, String? sha256) async =>
      await _call<bool>('installUpdate', {'path': path, 'sha256': sha256}) ?? false;

  Future<void> startBackground() => _call('startBackground');
  Future<void> stopBackground() async => kIsWeb ? await web.closeAll() : await _call<void>('stopBackground');

  /// Beendet die dauerhafte Verbindung, die Anmeldung bleibt.
  Future<void> pauseBackground() => _call('pauseBackground');

  /// Hält die App im Hintergrund vorübergehend am Laufen.
  Future<void> hold(bool on) => _call('hold', {'on': on});

  /// Ab jetzt nimmt die App Aufträge aus dem Hintergrund an.
  Future<void> ready() => _call('ready');

  /// Meldet das Gerät bei Google an. Liefert null ohne Google-Dienste.
  Future<String?> registerPush(Map<String, String> config) => _call('registerPush', {'config': config});
  Future<void> unregisterPush() => _call('unregisterPush');
  Future<void> setAlarm(DateTime? at) => _call('alarm', {'at': at?.millisecondsSinceEpoch});

  /// Chats, deren Benachrichtigung noch zu sehen ist.
  Future<List<String>> shownNotifications() async => kIsWeb
      ? [for (final tag in await web.shown()) if (!tag.startsWith(_networkPrefix)) _roomOf(tag)]
      : (await _call<List<Object?>>('shown'))?.cast<String>() ?? const [];

  Future<bool> batteryExempt() async => await _call<bool>('batteryExempt') ?? true;
  Future<void> askBatteryExempt() => _call('askBatteryExempt');

  Future<void> notify(
      {required String room,
      required String title,
      required String sender,
      required String text,
      required DateTime at,
      required bool group,
      String? account,
      Uint8List? picture}) async {
    if (kIsWeb) {
      return web.show(room, withAccount(title, account), group ? '$sender: $text' : text,
          picture: picture, reply: tr('Reply'), read: tr('Mark as read'));
    }
    await _call<void>('notify', {
      'room': room,
      'title': title,
      'sender': sender,
      'text': text,
      'time': at.millisecondsSinceEpoch,
      'group': group,
      'account': account,
      'picture': picture,
    });
  }

  /// Meldet einen Anruf, getrennt von den Nachrichten im selben Chat. Annehmen kann ihn nur die Original-App.
  Future<void> notifyCall(
      {required String room,
      required String title,
      required String text,
      required DateTime at,
      NetworkStyle? network,
      String? account,
      Uint8List? picture}) async {
    if (kIsWeb) {
      return web.show('$_callPrefix$room', withAccount(title, account), network == null ? text : '$text · ${network.name}',
          picture: picture, reply: tr('Reply'), read: tr('Mark as read'));
    }
    await _call<void>('notifyCall', {
      'room': room,
      'title': title,
      'text': text,
      'time': at.millisecondsSinceEpoch,
      'network': network?.id,
      'about': network == null ? account : withAccount(network.name, account),
      'open': network == null ? null : tr('Open {0}', [network.name]),
      'picture': picture,
    });
  }

  Future<void> cancelCall(String room) async =>
      kIsWeb ? await web.close('$_callPrefix$room') : await _call<void>('cancelCall', {'room': room});
  static const _callPrefix = 'call-';
  static String _roomOf(String tag) => tag.startsWith(_callPrefix) ? tag.substring(_callPrefix.length) : tag;

  /// Meldet, dass ein Netzwerk oder ein Konto dort nicht mehr verbunden ist. Eine neue Meldung ersetzt die alte.
  Future<void> notifyNetwork(String id, String title, String text) async => kIsWeb
      ? await web.show('$_networkPrefix$id', title, text)
      : await _call<void>('notifyNetwork', {'id': id, 'title': title, 'text': text});
  Future<void> cancelNetwork(String id) async =>
      kIsWeb ? await web.close('$_networkPrefix$id') : await _call<void>('cancelNetwork', {'id': id});
  static const _networkPrefix = 'network-';

  /// Kostet die Verbindung womöglich Datenvolumen? Der Browser verrät es nicht.
  Future<bool> metered() async => await _call<bool>('metered') ?? false;

  /// Entfernt die Meldungen eines Chats, auch die zu Anrufen.
  Future<void> cancelNotification(String room) async {
    if (!kIsWeb) return _call<void>('cancel', {'room': room});
    await web.close(room);
    await cancelCall(room);
  }

  Future<bool> askContacts() async => await _call<bool>('askContacts') ?? false;
  Future<int> syncContacts(List<Map<String, Object?>> contacts) async =>
      await _call<int>('syncContacts', {'contacts': contacts}) ?? 0;
  Future<void> removeContacts() => _call('removeContacts');

  /// Öffnet die Anmeldeseite des Netzwerks und liefert die nötigen Werte.
  Future<Map<String, String>?> webLogin(Map<String, dynamic> params) async {
    try {
      return (await _call<Map<Object?, Object?>>('webLogin', params))?.cast<String, String>();
    } on PlatformException {
      throw ApiException(tr('The sign-in page didn\'t respond. Please try again.'));
    }
  }

  /// Startet den Anruf in der Original-App, sonst öffnet sich dort der Chat.
  /// [id] ist die Kennung im Netzwerk selbst.
  Future<bool> call(String network, {String? phone, String? username, String? id, bool video = false}) async {
    // Telegram findet seinen Eintrag im Telefonbuch über die Kennung, die anderen über die Nummer.
    final key = network == 'telegram' ? id : phone;
    if (key != null && (networkStyles[network]?.video ?? false)) {
      if (await _call<bool>('call', {'network': network, 'phone': key, 'video': video}) ?? false) return true;
    }
    return _openChatIn(network, phone: phone, username: username, id: id);
  }

  /// Zeigt den Chat in der Original-App, zur Not nur die App. Gruppen haben keinen Link.
  Future<bool> showIn(String network, {String? phone, String? username, String? id}) async =>
      await _openChatIn(network, phone: phone, username: username, id: id) ||
      (await _call<bool>('launchApp', {'network': network}) ?? false);

  Future<bool> _openChatIn(String network, {String? phone, String? username, String? id}) async {
    final digits = phone?.replaceAll(RegExp(r'[^0-9]'), '');
    final url = switch (network) {
      'whatsapp' when digits != null => 'https://wa.me/$digits',
      'signal' when digits != null => 'https://signal.me/#p/+$digits',
      'gmessages' when digits != null => 'tel:+$digits',
      'instagram' => username == null ? 'https://www.instagram.com/direct/inbox/' : 'https://ig.me/m/$username',
      'linkedin' => username == null ? 'https://www.linkedin.com/messaging/' : 'https://www.linkedin.com/in/$username',
      'telegram' when username != null => 'https://t.me/$username',
      'telegram' when digits != null => 'https://t.me/+$digits',
      'telegram' when id != null => android ? 'tg://openmessage?user_id=$id' : 'https://web.telegram.org/a/#$id',
      'facebook' => id == null
          ? 'https://www.facebook.com/messages/'
          : android ? 'https://m.me/$id' : 'https://www.facebook.com/messages/t/$id',
      'discord' => id == null ? 'https://discord.com/channels/@me' : 'https://discord.com/users/$id',
      _ => null,
    };
    return url != null && await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}
