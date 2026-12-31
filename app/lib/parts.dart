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
  final raised = DesignParts.of(context).raised;
  if (children.isEmpty) return const [];
  if (raised == null) return [?divider, ...children];
  return [
    Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
        // Die Gruppe schneidet außen zu. So stimmen die Ecken auch, wenn eine Zeile gerade leer ist.
        child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 2, children: [
              for (final c in children)
                Material(color: raised, borderRadius: BorderRadius.circular(5), clipBehavior: Clip.antiAlias, child: c),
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

/// Farbige Fläche für einen Buchstaben oder ein Symbol: Kreis oder Blütenform.
class Emblem extends StatelessWidget {
  const Emblem({super.key, required this.size, required this.color, required this.onColor, required this.child});
  final double size;
  final Color color, onColor;
  final Widget child;
  @override
  Widget build(BuildContext context) => !DesignParts.of(context).expressive
      ? CircleAvatar(radius: size / 2, backgroundColor: color, foregroundColor: onColor, child: child)
      : Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: ShapeDecoration(color: color, shape: MaterialShapeBorder(shape: MaterialShapes.cookie9Sided)),
          child: IconTheme.merge(data: IconThemeData(color: onColor), child: child));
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
