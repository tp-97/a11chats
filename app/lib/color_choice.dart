import 'package:matrix/matrix.dart' show Logs;
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'chats/wallpaper.dart';
import 'color_picker.dart';
import 'core/account.dart';
import 'core/i18n.dart';
import 'core/store.dart';
import 'theme.dart';

/// Farben zum Antippen: die der Palette, eigene und ein Plus zum Mischen. Beim Hintergrund
/// kommen eigene Bilder dazu. Darunter steht, was gerade gilt.
class ColorChoice extends StatefulWidget {
  const ColorChoice(
      {super.key, required this.account, required this.theme, required this.part, required this.value, this.none, required this.onPick});
  final AccountService account;
  final ThemeSettings theme;
  final Part part;

  /// Was gilt, siehe [ThemeSettings.colorOf]. Leer, wenn [none] gilt.
  final String value;

  /// Beschriftung einer ersten Auswahl ohne eigenen Wert, für einzelne Chats.
  final String? none;
  final ValueChanged<String> onPick;
  @override
  State<ColorChoice> createState() => _ColorChoiceState();
}

class _ColorChoiceState extends State<ColorChoice> {
  bool _busy = false;

  Store get _store => widget.account.store;

  Future<void> _mix(Color start) async {
    final c = await pickColor(context, start);
    if (c == null || !mounted) return;
    widget.onPick(hexOf(c));
  }

  Future<void> _work(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      await action();
    } catch (e, s) {
      Logs().e('Background picture failed', e, s);
      messenger?.showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : tr('The image couldn\'t be used.'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() => _work(() async {
        final name = await addWallpaper(widget.account);
        if (name != null && mounted) widget.onPick(name);
      });

  Future<void> _remove(String id) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('Remove this picture?')),
              content: Text(tr('Chats that use it get the background from the settings again.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Remove'))),
              ],
            ));
    if (yes != true || !mounted) return;
    await _work(() async {
      await _store.removePicture(id);
      if (widget.theme.background == '$picturePrefix$id') widget.theme.paint(Part.background, backgrounds.keys.first);
      if (mounted) widget.onPick(widget.none == null ? widget.theme.background : '');
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _store, builder: (c, _) => _row(c));

  Widget _row(BuildContext context) {
    final t = Theme.of(context), s = t.colorScheme, theme = widget.theme, part = widget.part;
    final look = theme.theme(t.brightness);
    final pictures = part == Part.background ? _store.pictures : const <Map<String, dynamic>>[];
    final picture = wallpaperOf(_store, widget.value);
    // Ein Bild, das es nicht mehr gibt, gilt auch nicht mehr.
    final value = widget.value.startsWith(picturePrefix) && picture == null
        ? (widget.none == null ? backgrounds.keys.first : '')
        : widget.value;
    final names = theme.choices(part, [value, if (part == Part.background) ..._store.backgrounds.values]);
    final name = value.isEmpty ? widget.none! : colorLabel(part, value, t.brightness);
    final now = value.isEmpty || picture != null ? theme.chatBackground(look.colorScheme) : theme.swatch(part, value, look);

    Widget dot(String label, bool on, VoidCallback? tap, {Color? color, Widget? child}) => Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
            button: true,
            selected: on,
            enabled: tap != null,
            label: label,
            child: InkResponse(
                onTap: tap,
                radius: 26,
                child: SizedBox.square(
                    dimension: 48,
                    child: Center(
                        child: Container(
                            width: on ? 44 : 38,
                            height: on ? 44 : 38,
                            padding: EdgeInsets.all(on ? 3 : 0),
                            decoration: BoxDecoration(
                                shape: BoxShape.circle, border: on ? Border.all(color: s.primary, width: 2.5) : null),
                            child: Container(
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                                foregroundDecoration:
                                    BoxDecoration(shape: BoxShape.circle, border: Border.all(color: s.outlineVariant)),
                                alignment: Alignment.center,
                                child: child)))))));

    Widget swatch(String name, String label, Color color, {bool none = false}) {
      final on = value == name;
      final ink = iconOn(color);
      return dot(label, on, () => widget.onPick(name),
          color: color,
          child: on
              ? Icon(Icons.check, size: 20, color: ink)
              : none
                  ? Icon(Icons.format_color_reset_outlined, size: 18, color: ink)
                  : null);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 2, runSpacing: 2, children: [
        if (widget.none case final none?) swatch('', none, theme.chatBackground(look.colorScheme), none: true),
        for (final (i, n) in names.indexed)
          swatch(n, colorLabel(part, n, t.brightness), theme.swatch(part, n, look),
              none: i == 0 && part != Part.accent && widget.none == null),
        dot(tr('Custom color'), false, () => _mix(now), color: s.surfaceContainerHighest, child: Icon(Icons.add, color: s.onSurface)),
        for (final (i, p) in pictures.indexed)
          if (Store.pictureId(p) case final id)
            dot(tr('Picture {0}', [i + 1]), id == picture, () => widget.onPick('$picturePrefix$id'),
                color: s.surfaceContainerHighest, child: Wallpaper(account: widget.account, id: id, small: true)),
        if (part == Part.background)
          dot(tr('Add a picture'), false, _busy ? null : _add,
              color: s.surfaceContainerHighest,
              child: _busy
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.add_photo_alternate_outlined, size: 20, color: s.onSurface)),
      ]),
      Padding(
          padding: const EdgeInsets.only(left: 4, top: 2),
          child: Row(children: [
            Flexible(child: ExcludeSemantics(child: Text(name, style: t.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)))),
            if (picture != null)
              TextButton(onPressed: _busy ? null : () => _remove(picture), child: Text(tr('Remove picture'))),
          ])),
    ]);
  }
}
