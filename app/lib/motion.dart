import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'designs.dart';

/// Ob das Gerät Animationen reduzieren soll. Federn laufen sonst trotzdem in voller Länge.
bool get stillDevice => WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;

/// Eine Feder als Kurve, für alles, was nur Kurven kennt. [seconds] reicht, bis sie ruht.
class SpringCurve extends Curve {
  SpringCurve(SpringDescription spring, this.seconds, {this.overshoot = true}) : _run = SpringSimulation(spring, 0, 1, 0);
  final double seconds;

  /// Ob die Feder über das Ziel hinausschwingt. Größen, die bis null gehen, dürfen das nicht.
  final bool overshoot;
  final SpringSimulation _run;

  @override
  double transformInternal(double t) {
    final x = _run.x(t * seconds);
    return overshoot ? x : x.clamp(0.0, 1.0);
  }
}

/// Dauer und Verlauf einer Bewegung.
class Motion {
  const Motion(this.time, this.curve);
  Motion._spring(SpringDescription spring, int ms, {bool overshoot = true})
      : this(Duration(milliseconds: ms), SpringCurve(spring, ms / 1000, overshoot: overshoot));

  final Duration time;
  final Curve curve;

  /// Kleines, das spürbar nachfedert.
  static final bouncy = Motion._spring(Springs.expressiveFastSpatial, 400);

  /// Größeres, das sanft nachfedert.
  static final smooth = Motion._spring(Springs.expressiveDefaultSpatial, 500);

  /// Federt an, schwingt aber nicht über.
  static final calm = Motion._spring(Springs.expressiveDefaultSpatial, 500, overshoot: false);

  /// Die Feder in Material 3 Expressive, sonst die Bewegung des Standard-Themes.
  static Motion of(BuildContext context, Motion spring, {required int ms, Curve curve = Curves.easeOutCubic}) =>
      DesignParts.of(context).expressive ? spring : Motion(Duration(milliseconds: ms), curve);
}

/// Fläche, deren Ecken und Farbe beim Ändern federnd ineinander übergehen.
class Morph extends ImplicitlyAnimatedWidget {
  Morph({super.key, required this.corners, required this.color, this.elevation = 0, required this.child})
      : super(duration: Motion.bouncy.time, curve: Motion.bouncy.curve);
  final BorderRadius corners;
  final Color color;
  final double elevation;
  final Widget child;
  @override
  AnimatedWidgetBaseState<Morph> createState() => _MorphState();
}

class _MorphState extends AnimatedWidgetBaseState<Morph> {
  BorderRadiusTween? _corners;
  ColorTween? _color;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _corners = visitor(_corners, widget.corners, (v) => BorderRadiusTween(begin: v as BorderRadius)) as BorderRadiusTween?;
    _color = visitor(_color, widget.color, (v) => ColorTween(begin: v as Color)) as ColorTween?;
  }

  @override
  Widget build(BuildContext context) => Material(
      color: _color!.transform(animation.value.clamp(0, 1)),
      borderRadius: _corners!.evaluate(animation),
      elevation: widget.elevation,
      shadowColor: DesignParts.shadow,
      animationDuration: Duration.zero,
      child: widget.child);
}

/// Lässt den Inhalt hereinfedern, sobald sich [page] ändert. Im Standard-Theme ist er sofort da.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.page, required this.child});
  final int page;
  final Widget child;
  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(vsync: this, duration: Motion.smooth.time, value: 1);
  late final _scale = _shown.drive(Tween(begin: 0.94, end: 1.0).chain(CurveTween(curve: Motion.smooth.curve)));
  late final _fade = _shown.drive(CurveTween(curve: const Interval(0, 0.35)));

  @override
  void didUpdateWidget(Entrance old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page && DesignParts.of(context).expressive && !stillDevice) _shown.forward(from: 0);
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _fade, child: ScaleTransition(scale: _scale, child: widget.child));
}

/// Gleitet auf die neue Größe, wenn sich die des Inhalts ändert.
class Resize extends StatelessWidget {
  const Resize({super.key, this.alignment = AlignmentDirectional.topStart, required this.child});
  final AlignmentGeometry alignment;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final m = Motion.of(context, Motion.calm, ms: 160);
    return AnimatedSize(duration: m.time, curve: m.curve, alignment: alignment, clipBehavior: Clip.none, child: child);
  }
}

/// Blendet um, sobald [child] ein anderes ist, also Art oder Schlüssel wechseln.
///
/// Der alte Inhalt nimmt dabei schon keine Tipps mehr an und wird nicht mehr vorgelesen. Solange sich
/// nichts ändert, kostet es keine Animation. Das zählt in langen Listen.
class Swap extends StatefulWidget {
  const Swap(
      {super.key,
      this.scale = 1,
      this.turn = 0,
      this.slide = Offset.zero,
      this.alignment = Alignment.center,
      this.fill = false,
      this.cover = false,
      required this.child});

  /// Größe, Drehung und Versatz, mit denen der neue Inhalt beginnt.
  final double scale, turn;
  final Offset slide;
  final AlignmentGeometry alignment;

  /// Der alte Inhalt richtet sich nach der Breite des neuen und hält keinen Platz mehr frei. Für Texte.
  final bool fill;

  /// Der neue Inhalt ist deckend und legt sich über den alten.
  final bool cover;
  final Widget child;
  @override
  State<Swap> createState() => _SwapState();
}

class _SwapState extends State<Swap> with SingleTickerProviderStateMixin {
  AnimationController? _run;
  Widget? _old;

  /// Zählt die Inhalte. Daran bleibt ihr Zustand erhalten, wenn sie vom neuen zum alten werden.
  int _count = 0;
  Animation<double> _in = kAlwaysCompleteAnimation, _out = kAlwaysCompleteAnimation, _move = kAlwaysCompleteAnimation;

  @override
  void didUpdateWidget(Swap old) {
    super.didUpdateWidget(old);
    if (Widget.canUpdate(old.child, widget.child)) return;
    _count++;
    if (stillDevice) {
      _old = null;
      _run?.value = 1;
      return;
    }
    _old = old.child;
    final m = Motion.of(context, widget.scale == 1 ? Motion.calm : Motion.bouncy, ms: 160);
    final run = _run ??= AnimationController(vsync: this)
      ..addStatusListener((s) => s.isCompleted && mounted ? setState(() => _old = null) : null);
    run.duration = m.time;
    final ms = m.time.inMilliseconds;
    _in = run.drive(CurveTween(curve: Interval(30 / ms, 150 / ms)));
    _out = widget.cover
        ? kAlwaysCompleteAnimation
        : run.drive(Tween(begin: 1.0, end: 0.0).chain(CurveTween(curve: Interval(0, 90 / ms))));
    _move = run.drive(CurveTween(curve: m.curve));
    run.forward(from: 0);
  }

  @override
  void dispose() {
    _run?.dispose();
    super.dispose();
  }

  Widget _layer(int id, Widget child, {required bool leaving}) {
    final fade = leaving ? _out : _in, move = leaving ? kAlwaysCompleteAnimation : _move;
    var w = child;
    if (widget.slide != Offset.zero) {
      w = SlideTransition(position: move.drive(Tween(begin: widget.slide, end: Offset.zero)), child: w);
    }
    if (widget.turn != 0) w = RotationTransition(turns: move.drive(Tween(begin: widget.turn, end: 0.0)), child: w);
    // Der alte Inhalt schrumpft, während er verblasst.
    if (widget.scale != 1) {
      w = ScaleTransition(scale: (leaving ? fade : move).drive(Tween(begin: widget.scale, end: 1.0)), child: w);
    }
    final edge = leaving && widget.fill ? 0.0 : null;
    return Positioned(
        key: ValueKey(id),
        left: edge,
        right: edge,
        child: IgnorePointer(
            ignoring: leaving,
            child: ExcludeSemantics(excluding: leaving, child: FadeTransition(opacity: fade, child: w))));
  }

  @override
  Widget build(BuildContext context) => Stack(alignment: widget.alignment, clipBehavior: Clip.none, children: [
        if (_old case final old?) _layer(_count - 1, old, leaving: true),
        _layer(_count, widget.child, leaving: false),
      ]);
}

/// Klappt [child] auf, wenn es dazukommt, und zu, wenn es `null` wird. Beim ersten Aufbau ist es einfach da.
class Unfold extends StatefulWidget {
  const Unfold(
      {super.key,
      this.axis = Axis.vertical,
      this.alignment = AlignmentDirectional.topStart,
      this.pop = false,
      this.appear = false,
      this.onGone,
      required this.child});
  final Axis axis;

  /// Diese Seite des Inhalts ist beim Aufklappen zuerst zu sehen.
  final AlignmentGeometry alignment;

  /// Wächst zugleich aus der Mitte heraus.
  final bool pop;

  /// Klappt auch beim ersten Aufbau auf.
  final bool appear;

  /// Ist ganz zugeklappt.
  final VoidCallback? onGone;
  final Widget? child;
  @override
  State<Unfold> createState() => _UnfoldState();
}

class _UnfoldState extends State<Unfold> with SingleTickerProviderStateMixin {
  AnimationController? _run;
  CurvedAnimation? _curved;
  Animation<double> _scale = kAlwaysCompleteAnimation;
  late Widget? _last = widget.child;
  late bool _waiting = widget.appear && widget.child != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_waiting) _go(true);
    _waiting = false;
  }

  @override
  void didUpdateWidget(Unfold old) {
    super.didUpdateWidget(old);
    final child = widget.child;
    if (child != null) _last = child;
    if ((child == null) != (old.child == null)) _go(child != null);
  }

  void _go(bool show) {
    if (stillDevice) {
      if (!show) _last = null;
      _run?.value = show ? 1 : 0;
      return;
    }
    final m = Motion.of(context, Motion.calm, ms: 160);
    final run = _run ??= AnimationController(vsync: this, value: show ? 0 : 1)..addStatusListener(_status);
    run
      ..duration = m.time
      ..reverseDuration = const Duration(milliseconds: 140);
    final curved = _curved ??= CurvedAnimation(parent: run, curve: m.curve, reverseCurve: Curves.easeInCubic);
    curved.curve = m.curve;
    final spring = show && DesignParts.of(context).expressive;
    _scale = (spring ? run.drive(CurveTween(curve: Motion.bouncy.curve)) : curved).drive(Tween(begin: 0.5, end: 1.0));
    show ? run.forward() : run.reverse();
  }

  void _status(AnimationStatus s) {
    if (!s.isDismissed || !mounted || widget.child != null) return;
    setState(() => _last = null);
    widget.onGone?.call();
  }

  @override
  void dispose() {
    _curved?.dispose();
    _run?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final last = _last;
    if (last == null) return const SizedBox.shrink();
    final gone = widget.child == null, upright = widget.axis == Axis.vertical;
    final Animation<double> size = _curved ?? kAlwaysCompleteAnimation;
    return AnimatedBuilder(
        animation: size,
        builder: (_, child) => ClipRect(
            clipBehavior: size.value == 1 ? Clip.none : Clip.hardEdge,
            child: Align(
                alignment: widget.alignment,
                heightFactor: upright ? size.value : 1,
                widthFactor: upright ? 1 : size.value,
                child: child)),
        child: IgnorePointer(
            ignoring: gone,
            child: ExcludeSemantics(
                excluding: gone,
                child: FadeTransition(
                    opacity: size, child: widget.pop ? ScaleTransition(scale: _scale, child: last) : last))));
  }
}

/// Mehrere Teile, von denen jeder für sich auf- und zuklappt. Jeder braucht einen Schlüssel.
class FoldList extends StatefulWidget {
  const FoldList(
      {super.key,
      this.axis = Axis.vertical,
      this.alignment = AlignmentDirectional.topStart,
      this.pop = false,
      required this.builder,
      required this.children});
  final Axis axis;
  final AlignmentGeometry alignment;
  final bool pop;

  /// Ordnet die Teile an.
  final Widget Function(List<Widget> children) builder;
  final List<Widget> children;
  @override
  State<FoldList> createState() => _FoldListState();
}

class _FoldListState extends State<FoldList> {
  /// Ein Teil ohne Inhalt klappt gerade zu.
  late var _parts = <(Key, Widget?)>[for (final c in widget.children) (c.key!, c)];

  /// Diese waren von Anfang an da.
  late final _first = {for (final (k, _) in _parts) k};

  @override
  void didUpdateWidget(FoldList old) {
    super.didUpdateWidget(old);
    final next = <(Key, Widget?)>[for (final c in widget.children) (c.key!, c)];
    final here = {for (final (k, _) in next) k};
    if (!stillDevice) {
      // Was wegfällt, bleibt bis zum Zuklappen hinter seinem bisherigen Vorgänger.
      Key? before;
      for (final (k, _) in _parts) {
        if (!here.contains(k)) next.insert(before == null ? 0 : next.indexWhere((p) => p.$1 == before) + 1, (k, null));
        before = k;
      }
    }
    _first.retainAll({for (final (k, _) in next) k});
    _parts = next;
  }

  void _gone(Key key) => setState(() {
        _parts = [for (final p in _parts) if (p.$1 != key) p];
        _first.remove(key);
      });

  @override
  Widget build(BuildContext context) => widget.builder([
        for (final (k, w) in _parts)
          Unfold(
              key: k,
              axis: widget.axis,
              alignment: widget.alignment,
              pop: widget.pop,
              appear: !_first.contains(k),
              onGone: () => _gone(k),
              child: w),
      ]);
}

/// Blendet den Inhalt ein, sobald sich [value] ändert. Der alte ist sofort weg.
class FadeOn extends StatefulWidget {
  const FadeOn({super.key, required this.value, required this.builder});
  final Object value;
  final Widget Function(Animation<double> shown) builder;
  @override
  State<FadeOn> createState() => _FadeOnState();
}

class _FadeOnState extends State<FadeOn> with SingleTickerProviderStateMixin {
  late final AnimationController _shown;

  /// Nicht ganz von vorn, sonst blitzt die leere Fläche auf.
  late final _opacity = _shown.drive(Tween(begin: 0.4, end: 1.0).chain(CurveTween(curve: Curves.easeOut)));

  @override
  void initState() {
    super.initState();
    _shown = AnimationController(vsync: this, duration: const Duration(milliseconds: 140), value: 1);
  }

  @override
  void didUpdateWidget(FadeOn old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !stillDevice) _shown.forward(from: 0);
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_opacity);
}

/// Blendet sich beim ersten Aufbau ein, wenn es [fresh] ist, und wächst dabei von [scale] an.
class Appear extends StatefulWidget {
  const Appear({super.key, this.fresh = true, this.scale = 1, required this.child});
  final bool fresh;
  final double scale;
  final Widget child;
  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  AnimationController? _run;

  @override
  void initState() {
    super.initState();
    if (!widget.fresh || stillDevice) return;
    _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 140))..forward();
  }

  @override
  void dispose() {
    _run?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double> a = _run?.drive(CurveTween(curve: Curves.easeOutCubic)) ?? kAlwaysCompleteAnimation;
    return FadeTransition(
        opacity: a,
        child: widget.scale == 1
            ? widget.child
            : ScaleTransition(scale: a.drive(Tween(begin: widget.scale, end: 1.0)), child: widget.child));
  }
}
