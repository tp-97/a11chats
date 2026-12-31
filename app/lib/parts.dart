import 'package:material_ui/material_ui.dart';

import 'designs.dart';

export 'designs.dart' show DesignParts;

/// Rundung einer Zeile in einer Gruppe: außen groß, zwischen den Zeilen klein.
BorderRadius groupCorners({required bool first, required bool last}) =>
    BorderRadius.vertical(top: Radius.circular(first ? 22 : 5), bottom: Radius.circular(last ? 22 : 5));

/// Zusammengehörige Zeilen einer Seite. Im Standard-Theme stehen sie einfach
/// untereinander, abgetrennt durch [divider]. Material 3 Expressive fasst sie
/// in einer abgerundeten Gruppe zusammen.
List<Widget> section(BuildContext context, List<Widget> children, {Widget? divider}) {
  final parts = DesignParts.of(context), raised = parts.raised;
  if (children.isEmpty) return const [];
  if (raised == null) return [?divider, ...children];
  // Schwebende Chips haben die Farbe der Gruppe und wären auf ihr nicht zu sehen.
  Widget chips(Widget child) => !parts.floating
      ? child
      : ChipTheme(
          data: ChipTheme.of(context).copyWith(backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest),
          child: child);
  return [
    Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        // Die Gruppe schneidet außen zu. So stimmen die Ecken auch, wenn eine Zeile gerade leer ist.
        child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: parts.floating ? 0 : 2, children: [
              for (final c in children)
                Material(color: raised, borderRadius: BorderRadius.circular(parts.floating ? 0 : 5), clipBehavior: Clip.antiAlias, child: chips(c)),
            ]))),
  ];
}

/// Die betonten Schriftstile von Material 3 Expressive. Das Standard-Theme hat
/// keine, dort bleibt es beim normalen Stil.
extension Emphasis on TextTheme {
  TextStyle? get titleLargeStrong => titleLargeEmphasized ?? titleLarge;
  TextStyle? get titleMediumStrong => titleMediumEmphasized ?? titleMedium;
  TextStyle? get titleSmallStrong => titleSmallEmphasized ?? titleSmall;
  TextStyle? get labelLargeStrong => labelLargeEmphasized ?? labelLarge;
  TextStyle? get labelMediumStrong => labelMediumEmphasized ?? labelMedium;
  TextStyle? get bodySmallStrong => bodySmallEmphasized ?? bodySmall;
}

/// Zeigt, dass etwas lädt.
class Busy extends StatelessWidget {
  const Busy({super.key});
  @override
  Widget build(BuildContext context) =>
      DesignParts.of(context).expressive ? const LoadingIndicator() : const CircularProgressIndicator();
}

/// Rundung eckiger Profilbilder.
BorderRadius squareAvatar(double size) => BorderRadius.circular(size * 0.22);

/// Farbige Fläche für einen Buchstaben oder ein Symbol: Kreis, Blütenform oder abgerundetes Quadrat.
class Emblem extends StatelessWidget {
  const Emblem({super.key, required this.size, required this.color, required this.onColor, required this.child});
  final double size;
  final Color color, onColor;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final parts = DesignParts.of(context);
    if (!parts.expressive && !parts.stream) {
      return CircleAvatar(radius: size / 2, backgroundColor: color, foregroundColor: onColor, child: child);
    }
    return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
            color: color,
            shape: parts.stream
                ? RoundedRectangleBorder(borderRadius: squareAvatar(size))
                : MaterialShapeBorder(shape: MaterialShapes.cookie9Sided)),
        child: IconTheme.merge(data: IconThemeData(color: onColor), child: child));
  }
}

/// Eine schwebende Leiste mit runden Enden.
class Hovering extends StatelessWidget {
  const Hovering({super.key, this.radius = 30, required this.child});
  final double radius;
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
      color: DesignParts.of(context).raised,
      elevation: 4,
      shadowColor: DesignParts.shadow,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: child);
}

/// Zeile eines Dreipunktmenüs: Symbol und Text.
PopupMenuItem<Future<void> Function()> menuEntry(IconData icon, String label, Future<void> Function() action) =>
    PopupMenuItem(
        value: action,
        child: Builder(
            builder: (context) => Row(spacing: 12, children: [
                  Icon(icon, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  Flexible(child: Text(label)),
                ])));
