import 'package:material_ui/material_ui.dart';

import 'chats/reply_chain.dart' show DayMark;
import 'chats/wallpaper.dart';
import 'core/account.dart';
import 'core/i18n.dart';
import 'parts.dart';
import 'theme.dart';

/// Chatliste und Chat im Kleinen, mit allen Einstellungen, die gerade gelten.
class ThemePreview extends StatelessWidget {
  const ThemePreview({super.key, required this.account, required this.theme});
  final AccountService account;
  final ThemeSettings theme;

  /// Größe eines gezeigten Bildschirms, bevor er verkleinert wird.
  static const _size = Size(300, 520);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final look = theme.theme(t.brightness);
    Widget screen(Widget child) => Container(
        width: _size.width,
        height: _size.height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: look.scaffoldBackgroundColor, borderRadius: BorderRadius.circular(26)),
        foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26), border: Border.all(color: t.colorScheme.outlineVariant, width: 2)),
        child: Material(type: MaterialType.transparency, child: child));
    return Semantics(
        image: true,
        label: tr('Preview of the theme'),
        child: ExcludeSemantics(
            child: IgnorePointer(
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 340),
                        child: FittedBox(
                            child: MediaQuery(
                                data: MediaQueryData(size: _size, textScaler: TextScaler.linear(theme.textScale)),
                                child: Theme(
                                    data: look,
                                    child: Row(spacing: 20, children: [
                                      screen(_Chats(theme)),
                                      screen(_Chat(account, theme)),
                                    ])))))))));
  }
}

/// Was nicht auf den Bildschirm passt, wird unten abgeschnitten.
Widget _cut(List<Widget> children, {EdgeInsets padding = EdgeInsets.zero}) =>
    ClipRect(
        child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: 0,
            maxHeight: double.infinity,
            child: Padding(
                padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))));

Widget _face(ColorScheme s, String name, double size) => Emblem(
    size: size,
    color: s.secondaryContainer,
    onColor: s.onSecondaryContainer,
    child: Text(name[0],
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w600, color: s.onSecondaryContainer)));

class _Chats extends StatelessWidget {
  const _Chats(this.theme);
  final ThemeSettings theme;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), parts = DesignParts.of(context);
    final top = parts.topBar;
    final b = top == null ? t : onColor(t, top), s = b.colorScheme;
    final search = Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
            color: top == null ? parts.raised ?? s.surfaceContainerHigh : s.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(parts.stream ? 6 : 26),
            boxShadow: parts.floating ? const [BoxShadow(color: DesignParts.shadow, offset: Offset(0, 2), blurRadius: 5)] : null),
        child: Row(spacing: 10, children: [
          Icon(Icons.search, size: 22, color: s.onSurfaceVariant),
          Expanded(
              child: Text(tr('Search chats and messages'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant))),
        ]));
    final list = _cut(padding: EdgeInsets.only(top: 4, bottom: parts.floating ? 80 : 0), [
      for (final (i, (name, text, time, unread)) in [
        ('Mia Keller', tr('The train leaves at 8:12'), '19:40', 2),
        ('Anton', tr('See you on Saturday!'), '19:26', 0),
        ('Priya Nair', tr('Thursday works for me'), '16:05', 1),
        ('Lukas', tr('Thanks!'), '14:48', 0),
        ('Emma Lind', tr('See you on Saturday!'), '12:20', 0),
        ('Ruth', tr('Thanks!'), '10:07', 0),
        ('Omar', tr('Thursday works for me'), '9:31', 0),
        ('Kai', tr('Thanks!'), '8:55', 0),
      ].indexed)
        _row(t, parts, name, text, time, unread, first: i == 0, last: i == 7),
    ]);
    final bar = NavigationBar(destinations: [
      for (final (icon, active, label) in [
        (Icons.forum_outlined, Icons.forum, tr('Chats')),
        (Icons.hub_outlined, Icons.hub, tr('Networks')),
        (Icons.tune_outlined, Icons.tune, tr('Settings')),
      ])
        NavigationDestination(icon: Icon(icon), selectedIcon: Icon(active), label: label, tooltip: ''),
    ]);
    final head = ColoredBox(
        color: top ?? Colors.transparent,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: Row(spacing: 10, children: [
              Expanded(child: search),
              if (theme.menu) Icon(Icons.menu, color: s.onSurfaceVariant),
            ])));
    return Column(children: [
      head,
      Expanded(
          child: Stack(children: [
        Positioned.fill(child: list),
        if (parts.floating && !theme.menu)
          Positioned(
              left: 20, right: 20, bottom: 12, child: Hovering(radius: 31, color: parts.navigation, child: bar)),
      ])),
      if (!parts.floating && !theme.menu) bar,
    ]);
  }

  Widget _row(ThemeData t, DesignParts parts, String name, String text, String time, int unread,
      {required bool first, required bool last}) {
    final s = t.colorScheme, small = theme.dense;
    final size = parts.stream ? (small ? 30.0 : 38.0) : (small ? 38.0 : 46.0);
    final row = Container(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: small ? 5 : 9),
        decoration: BoxDecoration(
            color: parts.raised,
            borderRadius: parts.raised == null
                ? null
                : parts.floating
                    ? BorderRadius.circular(20)
                    : groupCorners(first: first, last: last),
            border: parts.stream ? Border(bottom: BorderSide(color: s.outlineVariant)) : null),
        child: Row(spacing: 12, children: [
          _face(s, name, size),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyLarge?.copyWith(fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w500)),
            Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 4, children: [
            Text(time, style: t.textTheme.bodySmall?.copyWith(color: unread > 0 ? s.primary : s.onSurfaceVariant)),
            if (unread > 0) Badge(backgroundColor: s.primary, textColor: s.onPrimary, label: Text('$unread')),
          ]),
        ]));
    return parts.raised == null
        ? row
        : Padding(
            padding: parts.floating ? const EdgeInsets.fromLTRB(12, 0, 12, 7) : const EdgeInsets.fromLTRB(8, 0, 8, 2),
            child: row);
  }
}

class _Chat extends StatelessWidget {
  const _Chat(this.account, this.theme);
  final AccountService account;
  final ThemeSettings theme;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), s = t.colorScheme, parts = DesignParts.of(context);
    final top = parts.topBar ?? (parts.floating ? s.surface : t.appBarTheme.backgroundColor ?? s.surface);
    final b = parts.topBar == null ? t : onColor(t, top);
    Widget bar = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(spacing: 10, children: [
              Icon(Icons.arrow_back, size: 22, color: b.colorScheme.onSurface),
              _face(s, 'M', 36),
              Expanded(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Mia Keller', maxLines: 1, overflow: TextOverflow.ellipsis, style: b.textTheme.titleMediumStrong),
                    Text('Signal',
                        maxLines: 1, style: b.textTheme.bodySmall?.copyWith(color: b.colorScheme.onSurfaceVariant)),
                  ])),
              Icon(Icons.more_vert, size: 22, color: b.colorScheme.onSurfaceVariant),
            ])));
    bar = parts.floating
        ? Padding(padding: const EdgeInsets.fromLTRB(10, 10, 10, 0), child: Hovering(radius: 28, color: top, child: bar))
        : ColoredBox(color: top, child: bar);
    final picture = wallpaperOf(account.store, theme.background);
    final ground = theme.chatBackground(s);
    final free = theme.stream && picture == null ? onColor(t, ground) : t;
    return ChatBackdrop(
        color: ground,
        pattern: theme.pattern && !theme.stream,
        picture: picture == null ? null : Wallpaper(account: account, id: picture),
        child: Column(children: [
          bar,
          Expanded(
              child: Theme(
                  data: free,
                  child: _cut(padding: const EdgeInsets.symmetric(horizontal: 12), [
                    DayMark(tr('Today')),
                    _message(free, false, tr('Did the cabin work out?'), '19:31', last: false),
                    _message(free, false, tr('I can\'t wait!'), '19:31', first: false),
                    _message(free, true, tr('It did! I\'ll bring coffee'), '19:38'),
                    _message(free, false, tr('The train leaves at 8:12'), '19:40'),
                    _message(free, true, tr('See you on Saturday!'), '19:42'),
                  ]))),
          _composer(t, parts),
        ]));
  }

  Widget _message(ThemeData outer, bool own, String text, String time, {bool first = true, bool last = true}) {
    if (theme.stream) return _post(outer, own, text, time, first);
    final ground = own ? theme.ownBubble(outer.colorScheme) : theme.otherBubble(outer.colorScheme);
    final t = onColor(outer, ground), s = t.colorScheme;
    final big = Radius.circular(theme.radius), small = Radius.circular(theme.joined ? 5 : 3);
    final top = first != theme.joined && !DesignParts.ofTheme(outer).floating ? small : big;
    final bottom = theme.joined && !last ? small : big;
    return Align(
        alignment: own ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
            margin: EdgeInsets.only(top: first ? 8 : 2),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 5),
            constraints: const BoxConstraints(maxWidth: 230),
            decoration: BoxDecoration(
                color: ground,
                borderRadius: BorderRadius.only(
                    topLeft: own ? big : top,
                    topRight: own ? top : big,
                    bottomLeft: own ? big : bottom,
                    bottomRight: own ? bottom : big)),
            child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, children: [
              Text(text, style: t.textTheme.bodyLarge?.copyWith(color: s.onSurface)),
              Text(time, style: t.textTheme.labelSmall?.copyWith(color: s.onSurface.withValues(alpha: 0.7))),
            ])));
  }

  Widget _post(ThemeData t, bool own, String text, String time, bool first) {
    final s = t.colorScheme, name = own ? tr('You') : 'Mia Keller';
    return Padding(
        padding: EdgeInsets.only(top: first ? 10 : 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
          SizedBox(width: 32, child: first ? _face(s, name, 32) : null),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (first)
              Row(spacing: 8, children: [
                Flexible(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.labelLarge
                            ?.copyWith(fontWeight: FontWeight.w700, color: own ? s.primary : s.onSurface))),
                Text(time, style: t.textTheme.labelSmall?.copyWith(color: s.onSurfaceVariant)),
              ]),
            Text(text, style: t.textTheme.bodyLarge),
          ])),
        ]));
  }

  Widget _composer(ThemeData t, DesignParts parts) {
    final ground = parts.field ?? t.colorScheme.surface;
    final s = (parts.field == null ? t : onColor(t, ground)).colorScheme;
    final send = parts.send ?? t.colorScheme.primary;
    return Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
        child: Row(spacing: 6, children: [
          Expanded(
              child: Material(
                  color: ground,
                  elevation: parts.floating ? 4 : 0,
                  shadowColor: DesignParts.shadow,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(parts.stream ? 8 : 26),
                      side: parts.stream ? BorderSide(color: s.outline) : BorderSide.none),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(children: [
                        Expanded(
                            child: Text(tr('Message'),
                                maxLines: 1, style: t.textTheme.bodyLarge?.copyWith(color: s.onSurfaceVariant))),
                        Icon(Icons.attach_file, size: 22, color: s.onSurfaceVariant),
                      ])))),
          Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: send, shape: BoxShape.circle),
              child: Icon(Icons.mic, size: 24, color: parts.send == null ? t.colorScheme.onPrimary : iconOn(send))),
        ]));
  }
}
