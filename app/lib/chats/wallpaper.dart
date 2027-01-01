import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:material_ui/material_ui.dart';

import '../core/account.dart';
import '../core/sticker.dart';
import '../core/store.dart';
import '../theme.dart';
import 'image_editor.dart' show decodeLimited, encodeJpeg;
import 'media.dart';

/// So groß wird ein Hintergrundbild gespeichert, längste Seite. Das reicht für jeden Bildschirm.
const _limit = 2560;

/// Lässt ein Bild vom Gerät wählen und legt es verschlüsselt auf den Server. Liefert den Namen des
/// Hintergrunds oder null, wenn niemand eines gewählt hat.
Future<String?> addWallpaper(AccountService account) async {
  final file = (await FilePicker.pickFiles(type: FileType.image)).firstOrNull;
  if (file == null) return null;
  return saveWallpaper(account, await file.readAsBytes());
}

@visibleForTesting
Future<String> saveWallpaper(AccountService account, Uint8List bytes) async {
  final content = await uploadPicture(account.client, await shrinkWallpaper(bytes), body: 'Background');
  final id = Store.pictureId(content);
  await account.store.addPicture(content);
  return '$picturePrefix$id';
}

/// Rechnet das Bild klein. Aufnahmeort und andere Angaben der Kamera sind danach nicht mehr dabei.
@visibleForTesting
Future<MatrixImageFile> shrinkWallpaper(Uint8List bytes) async {
  final image = await decodeLimited(bytes, _limit);
  final (w, h) = (image.width, image.height);
  final recorder = ui.PictureRecorder();
  // JPEG kennt keine Durchsicht, ohne Hintergrund würde sie schwarz.
  Canvas(recorder)
    ..drawColor(Colors.white, BlendMode.src)
    ..drawImage(image, Offset.zero, Paint());
  final picture = recorder.endRecording();
  final flat = await picture.toImage(w, h);
  final pixels = await flat.toByteData();
  picture.dispose();
  image.dispose();
  flat.dispose();
  final jpeg = await compute(encodeJpeg, (pixels: pixels!, width: w, height: h));
  return MatrixImageFile(bytes: jpeg, name: 'background.jpg', mimeType: 'image/jpeg', width: w, height: h);
}

/// Die Adresse des Bildes, wenn [background] eines ist, das es noch gibt.
String? wallpaperOf(Store store, String background) {
  if (!background.startsWith(picturePrefix)) return null;
  final id = background.substring(picturePrefix.length);
  return store.picture(id) == null ? null : id;
}

/// Schon geladene Bilder. So steht das Bild beim Öffnen eines Chats sofort da.
final _ready = <String, Uint8List>{};

/// Ein eigenes Hintergrundbild, das seine Fläche füllt. Bis es geladen ist, bleibt sie durchsichtig.
class Wallpaper extends StatefulWidget {
  const Wallpaper({super.key, required this.account, required this.id, this.small = false});
  final AccountService account;
  final String id;

  /// Für die Auswahl reicht eine kleine Fassung.
  final bool small;
  @override
  State<Wallpaper> createState() => _WallpaperState();
}

class _WallpaperState extends State<Wallpaper> {
  late Uint8List? _bytes = _ready[widget.id];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(Wallpaper old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id) return;
    _bytes = _ready[widget.id];
    _load();
  }

  Future<void> _load() async {
    final id = widget.id, content = widget.account.store.picture(id);
    if (_bytes != null || content == null) return;
    try {
      final bytes = await loadStored(widget.account.client, content);
      if (_ready.length > 7) _ready.remove(_ready.keys.first);
      _ready[id] = bytes;
      if (mounted && id == widget.id) setState(() => _bytes = bytes);
    } catch (e, s) {
      Logs().w('Background could not be loaded', e, s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return const SizedBox.expand();
    return Image.memory(bytes,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        cacheWidth: widget.small ? 200 : null,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.expand());
  }
}
