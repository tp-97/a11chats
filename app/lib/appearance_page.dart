import 'package:material_ui/material_ui.dart';

import 'color_choice.dart';
import 'core/account.dart';
import 'core/i18n.dart';
import 'parts.dart';
import 'theme.dart';
import 'theme_preview.dart';

/// Theme, Farben, Hintergrund und Textgröße. Oben steht groß, wie es zusammen aussieht.
class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key, required this.account, required this.theme});
  final AccountService account;
  final ThemeSettings theme;
  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  /// Was gerade gefärbt wird.
  Part _part = Part.accent;

  ThemeSettings get theme => widget.theme;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: Listenable.merge([theme, widget.account.store]), builder: (c, _) => _page(c));

  Widget _page(BuildContext context) {
    final t = Theme.of(context);
    final look = theme.theme(t.brightness);
    final parts = [for (final p in Part.values) if (!theme.stream || !p.needsBubbles) p];
    final part = parts.contains(_part) ? _part : Part.accent;
    Widget titled(String label, Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
          Text(label, style: t.textTheme.titleMediumEmphasized ?? t.textTheme.bodyLarge),
          child,
        ]));
    // Am Handy haben Chips schon selbst Rand zum Tippen.
    final gap = t.materialTapTargetSize == MaterialTapTargetSize.padded ? 0.0 : 8.0;
    Widget chips(List<Widget> children) => Wrap(spacing: 8, runSpacing: gap, children: children);
    Widget chip(String label, bool on, VoidCallback tap, [Color? color]) => ChoiceChip(
        avatar: color == null
            ? null
            : Container(
                decoration: BoxDecoration(
                    color: color, shape: BoxShape.circle, border: Border.all(color: t.colorScheme.outlineVariant))),
        showCheckmark: false,
        label: Text(label),
        selected: on,
        onSelected: (_) => tap());
    return SubPage(title: tr('Appearance'), children: [
      Free(
          child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: ThemePreview(account: widget.account, theme: theme))),
      titled(tr('Theme'), chips([
        for (final MapEntry(key: id, value: design) in designs.entries)
          chip(design.name, theme.design == id, () => theme.update(design: id)),
      ])),
      titled(
          tr('Colors'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            chips([
              for (final p in parts)
                chip(tr(p.label), p == part, () => setState(() => _part = p), theme.swatch(p, theme.colorOf(p), look)),
            ]),
            ColorChoice(
                // Jeder Bereich hat seine eigene Auswahl.
                key: ValueKey(part),
                account: widget.account,
                theme: theme,
                part: part,
                value: theme.colorOf(part),
                onPick: (name) => theme.paint(part, name)),
          ])),
      titled(tr('Mode'), chips([
        for (final (look, label) in [
          (Look.system, tr('Same as device')),
          (Look.light, tr('Light')),
          (Look.dark, tr('Dark')),
          (Look.black, tr('Black')),
        ])
          chip(label, theme.look == look, () => theme.update(look: look)),
      ])),
      if (!theme.stream) titled(tr('Bubble shape'), chips([
        for (final (shape, label) in [
          (BubbleShape.round, tr('Round')),
          (BubbleShape.soft, tr('Soft')),
          (BubbleShape.square, tr('Square')),
        ])
          chip(label, theme.shape == shape, () => theme.update(shape: shape)),
      ])),
      if (!theme.stream) SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(tr('Background pattern')),
          value: theme.pattern,
          onChanged: (v) => theme.update(pattern: v)),
      SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(tr('Compact chat list')),
          value: theme.dense,
          onChanged: (v) => theme.update(dense: v)),
      // Auf breiten Bildschirmen steht die Navigation immer an der Seite.
      if (MediaQuery.sizeOf(context).width < 760) titled(tr('Navigation'), chips([
        chip(tr('Bar at the bottom'), !theme.menu, () => theme.update(menu: false)),
        chip(tr('Menu at the top right'), theme.menu, () => theme.update(menu: true)),
      ])),
      Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(tr('Text size'), style: t.textTheme.titleMediumEmphasized ?? t.textTheme.bodyLarge)),
      Slider(
          value: theme.textScale,
          min: 0.8,
          max: 1.6,
          divisions: 8,
          label: '${(theme.textScale * 100).round()} %',
          onChanged: (v) => theme.update(textScale: v)),
    ]);
  }
}
