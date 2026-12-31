import 'package:flutter/gestures.dart' show Drag;
import 'package:material_ui/material_ui.dart';

/// Verdunkelt den Chat hinter Nachrichten, die gerade hervorgehoben sind.
final shade = Colors.black.withValues(alpha: 0.75);

/// Zeigt ein Menü, das von unten hochkommt. Es schließt sich beim Herunterstreichen, auch wenn der
/// Finger auf einer Liste liegt. Sonst würde die Liste die Geste für sich behalten.
///
/// Was [above] liefert, steht direkt auf dem Menü und kommt mit ihm hoch. Ist es zu hoch, ist zuerst
/// der untere Teil zu sehen und der Rest lässt sich scrollen. Ein Tipp daneben schließt das Menü.
///
/// Mit [floating] gibt es keine Fläche, der Inhalt steht frei über dem abgedunkelten Hintergrund.
Future<T?> showSheet<T>(BuildContext context,
        {required WidgetBuilder builder,
        WidgetBuilder? above,
        bool isScrollControlled = false,
        bool floating = false,
        Color? backgroundColor}) =>
    showModalBottomSheet<T>(
        context: context,
        isScrollControlled: isScrollControlled || floating || above != null,
        useSafeArea: floating || above != null,
        backgroundColor: floating || above != null ? Colors.transparent : backgroundColor,
        elevation: floating || above != null ? 0 : null,
        // Dahinter liegen weitere Nachrichten, davon soll sich die eine deutlich abheben.
        barrierColor: floating || above != null ? shade : null,
        builder: (c) {
          if (floating) {
            return _Pull(
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: () => Navigator.pop(c),
                    child: Builder(builder: builder)));
          }
          final menu = _Pull(
              child: ListTileTheme.merge(
                  minTileHeight: 44,
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [const _Handle(), Flexible(child: Builder(builder: builder))])));
          return above == null ? menu : _Attached(above: above, color: backgroundColor, menu: menu);
        });

/// Der Griff von Material nimmt mit seinem Rand 48 Pixel ein, das macht jedes Menü unnötig hoch.
class _Handle extends StatelessWidget {
  const _Handle();
  @override
  Widget build(BuildContext context) => Semantics(
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      container: true,
      button: true,
      onTap: () => Navigator.pop(context),
      child: SizedBox(
          width: double.infinity,
          height: 24,
          child: Center(
              child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.onSurfaceVariant, borderRadius: BorderRadius.circular(2))))));
}

class _Attached extends StatelessWidget {
  const _Attached({required this.above, required this.menu, this.color});
  final WidgetBuilder above;
  final Widget menu;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return LayoutBuilder(
        builder: (context, box) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Flexible(
                  child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: () => Navigator.pop(context),
                      child: SingleChildScrollView(
                          primary: false,
                          reverse: true,
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Builder(builder: above)))),
              // Auch neben einem langen Menü bleibt etwas Platz für das, was darüber steht.
              ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * 0.7),
                  child: Material(
                      color: color ?? t.bottomSheetTheme.backgroundColor ?? t.colorScheme.surfaceContainerLow,
                      shape: t.bottomSheetTheme.shape ??
                          const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
                      clipBehavior: Clip.antiAlias,
                      child: menu)),
            ]));
  }
}

class _Pull extends StatefulWidget {
  const _Pull({required this.child});
  final Widget child;
  @override
  State<_Pull> createState() => _PullState();
}

class _PullState extends State<_Pull> {
  late final _scroll = _PullController(this);

  BottomSheet? get _sheet => context.findAncestorWidgetOfExactType<BottomSheet>();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void start() => _sheet?.onDragStart?.call(DragStartDetails());

  /// Bewegt das Menü mit dem Finger. Liefert, was übrig bleibt, wenn es wieder ganz offen ist.
  double move(double delta) {
    final motion = _sheet?.animationController;
    final height = context.findAncestorStateOfType<State<BottomSheet>>()?.context.size?.height ?? 0;
    if (motion == null || height <= 0) return delta;
    if (motion.status == AnimationStatus.reverse) return 0;
    final to = motion.value - delta / height;
    motion.value = to;
    return to > 1 ? (1 - to) * height : 0;
  }

  /// Dieselben Grenzen wie beim Ziehen am Griff. [speed] zählt nach unten, in Pixeln je Sekunde.
  void end(double speed) {
    final sheet = _sheet, motion = sheet?.animationController;
    if (sheet == null || motion == null || motion.status == AnimationStatus.reverse) return;
    final closing = speed > 700 || motion.value < 0.5;
    if (!closing) motion.forward();
    sheet.onDragEnd?.call(DragEndDetails(), isClosing: closing);
    if (closing) sheet.onClosing();
  }

  @override
  Widget build(BuildContext context) => PrimaryScrollController(
      controller: _scroll,
      // Auch Computer mit Touchscreen.
      automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
      child: widget.child);
}

class _PullController extends ScrollController {
  _PullController(this.pull);
  final _PullState pull;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _PullPosition(pull, physics: physics, context: context, oldPosition: oldPosition);
}

class _PullPosition extends ScrollPositionWithSingleContext {
  _PullPosition(this.pull, {required super.physics, required super.context, super.oldPosition});
  final _PullState pull;

  /// Wer nur an den Anfang der Liste zurück will, soll das Menü nicht aus Versehen schließen.
  bool _fromTop = false;
  bool _pulling = false;

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    _fromTop = pixels <= minScrollExtent;
    return super.drag(details, dragCancelCallback);
  }

  @override
  void applyUserOffset(double delta) {
    if (!_pulling && _fromTop && delta > 0 && pixels <= minScrollExtent) {
      _pulling = true;
      pull.start();
    }
    // Zurück nach oben geht erst das Menü ganz auf, dann scrollt die Liste.
    final rest = _pulling && pixels <= minScrollExtent ? pull.move(delta) : delta;
    if (rest != 0) super.applyUserOffset(rest);
  }

  @override
  void goBallistic(double velocity) {
    if (!_pulling) return super.goBallistic(velocity);
    _pulling = false;
    // Ist die Liste schon weitergescrollt, war das Menü zuletzt ganz offen.
    final scrolled = pixels > minScrollExtent;
    pull.end(scrolled ? 0 : -velocity);
    super.goBallistic(scrolled ? velocity : 0);
  }
}
