import 'dart:typed_data';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:matrix/matrix.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/networks.dart';
import '../parts.dart';

final _cache = <String, Future<Uint8List?>>{};

/// Schon geladene Bilder. So stehen sie beim Scrollen im ersten Bild da und
/// nicht erst nach dem Buchstaben.
final _ready = <String, Uint8List>{};

/// Das kleine Bild, falls es schon geladen ist.
Uint8List? readyAvatar(Uri mxc) => _ready['$mxc'];

/// Bis wann ein Bild, das nicht zu laden war, nicht noch einmal angefragt wird.
/// Die Chatliste baut sich mit jeder Nachricht neu auf und fragte sonst jedes Mal.
final _failed = <String, DateTime>{};

/// Lädt ein kleines Profilbild. Es bleibt auch nach einem Neustart auf dem Gerät.
Future<Uint8List?> loadAvatar(Client client, Uri mxc) {
  final key = '$mxc';
  if (_failed[key] case final until?) {
    if (DateTime.now().isBefore(until)) return Future.value();
    _failed.remove(key);
  }
  return _cache.putIfAbsent(key, () async {
    final bytes = await _stored(client, mxc) ?? await _fetch(client, mxc);
    if (bytes == null) {
      _cache.remove(key)?.ignore();
    } else {
      _ready[key] = bytes;
    }
    return bytes;
  });
}

/// Eigener Name, damit das kleine Bild nie für das Original gehalten wird.
Uri _smallOf(Uri mxc) => mxc.replace(queryParameters: {'avatar': '128'});

Future<Uint8List?> _stored(Client client, Uri mxc) async {
  try {
    final bytes = await client.database.getFile(_smallOf(mxc));
    return bytes == null || bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> _fetch(Client client, Uri mxc) async {
  final Uint8List bytes;
  try {
    bytes = (await client.getContentThumbnail(mxc.host, mxc.pathSegments.first, 128, 128, method: Method.crop)).data;
  } catch (e) {
    // Hat der Server das Bild nicht, hilft Fragen nicht. Ohne Verbindung lohnt es sich bald wieder.
    final gone = e is MatrixException && e.errcode == 'M_NOT_FOUND';
    _failed['$mxc'] = DateTime.now().add(gone ? const Duration(minutes: 10) : const Duration(seconds: 20));
    return null;
  }
  try {
    await client.database.storeFile(_smallOf(mxc), bytes, DateTime.now().millisecondsSinceEpoch);
  } catch (_) {
    // Ohne Platz auf dem Gerät wird es beim nächsten Start wieder geladen.
  }
  return bytes;
}

/// Das Profilbild in voller Größe, null wenn es sich nicht laden lässt.
Future<Uint8List?> loadFullAvatar(Client client, Uri mxc) async {
  try {
    return (await client.getContent(mxc.host, mxc.pathSegments.first)).data;
  } catch (_) {
    return null;
  }
}

/// Profilbild mit kleinem Netzwerk-Zeichen, je nach Theme rund oder eckig.
class A11Avatar extends StatelessWidget {
  const A11Avatar({super.key, required this.client, required this.name, this.uri, this.network, this.size = 50});
  final Client client;
  final String name;
  final Uri? uri;
  final NetworkStyle? network;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final letters = name.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    final fallback = ColoredBox(
        color: s.secondaryContainer,
        child: Center(
            child: Text(letters.isEmpty ? '#' : letters.characters.first.toUpperCase(),
                style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w600, color: s.onSecondaryContainer))));
    final n = network;
    final square = DesignParts.of(context).stream;
    Widget clip(Widget image) =>
        square ? ClipRRect(borderRadius: squareAvatar(size), child: image) : ClipOval(child: image);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
              child: clip(uri == null
                      ? fallback
                      : FutureBuilder(
                          initialData: _ready['$uri'],
                          future: loadAvatar(client, uri!),
                          builder: (_, d) => d.data == null
                              ? fallback
                              : Image.memory(d.data!,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  frameBuilder: (_, image, frame, now) => now || frame != null ? image : fallback,
                                  errorBuilder: (_, _, _) => fallback)))),
          if (n != null)
            Positioned(
                right: -3,
                bottom: -3,
                child: Container(
                    width: size * 0.42,
                    height: size * 0.42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: s.surface, shape: BoxShape.circle, border: Border.all(color: s.surface, width: 2)),
                    child: NetworkLogo(n, size: size * 0.31))),
        ]),
      ),
    );
  }
}

/// Profilbild, das sich beim Antippen groß öffnet. Ohne Bild passiert nichts.
class ZoomableAvatar extends StatelessWidget {
  const ZoomableAvatar({super.key, required this.client, required this.name, this.uri, this.network, required this.size});
  final Client client;
  final String name;
  final Uri? uri;
  final NetworkStyle? network;
  final double size;

  @override
  Widget build(BuildContext context) {
    final avatar = A11Avatar(client: client, name: name, uri: uri, network: network, size: size);
    final u = uri;
    if (u == null) return avatar;
    return TappableAvatar(
        label: tr('View profile picture'), onTap: () => showFullAvatar(context, client, name, u), child: avatar);
  }
}

/// Runde Tippfläche über einem Profilbild. Ohne [onTap] bleibt nur das Bild.
class TappableAvatar extends StatelessWidget {
  const TappableAvatar({super.key, required this.label, required this.onTap, required this.child});
  final String label;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => onTap == null
      ? child
      : Semantics(
          button: true,
          label: label,
          child: Stack(clipBehavior: Clip.none, children: [
            child,
            Positioned.fill(
                child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                        customBorder: DesignParts.of(context).stream
                            ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))
                            : const CircleBorder(),
                        onTap: onTap))),
          ]));
}

Future<void> showFullAvatar(BuildContext context, Client client, String name, Uri uri, {Future<Uint8List?>? full}) =>
    Navigator.of(context).push(PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => AvatarViewer(client: client, name: name, uri: uri, full: full),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child)));

/// Das Profilbild im Vollbild, mit zwei Fingern vergrößerbar.
class AvatarViewer extends StatefulWidget {
  const AvatarViewer({super.key, required this.client, required this.name, required this.uri, this.full});
  final Client client;
  final String name;
  final Uri uri;

  /// Das Original, falls es schon geladen wird.
  final Future<Uint8List?>? full;
  @override
  State<AvatarViewer> createState() => _AvatarViewerState();
}

class _AvatarViewerState extends State<AvatarViewer> {
  // Bis das Original da ist, steht dort das kleine Bild. Lädt es nicht, bleibt das kleine.
  late final _small = loadAvatar(widget.client, widget.uri);
  late final _full = widget.full ?? loadFullAvatar(widget.client, widget.uri);

  static const _missing = Center(child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48));

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            systemOverlayStyle: SystemUiOverlayStyle.light,
            title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: Semantics(
          image: true,
          label: tr('Profile picture'),
          child: InteractiveViewer(
            maxScale: 6,
            child: SizedBox.expand(
              child: FutureBuilder(
                future: _small,
                builder: (_, small) => FutureBuilder(
                  future: _full,
                  builder: (_, full) {
                    final bytes = full.data ?? small.data;
                    if (bytes != null) {
                      return Image.memory(bytes,
                          fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => _missing);
                    }
                    final done =
                        full.connectionState == ConnectionState.done && small.connectionState == ConnectionState.done;
                    return done ? _missing : const Center(child: Busy());
                  },
                ),
              ),
            ),
          ),
        ),
      );
}
