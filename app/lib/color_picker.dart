import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/i18n.dart';
import 'theme.dart';

/// Lässt eine eigene Farbe mischen. Null, wenn jemand abbricht.
Future<Color?> pickColor(BuildContext context, Color start) =>
    showDialog<Color>(context: context, builder: (_) => _ColorDialog(start));

class _ColorDialog extends StatefulWidget {
  const _ColorDialog(this.start);
  final Color start;
  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late HSVColor _color = HSVColor.fromColor(widget.start);
  late final _text = TextEditingController(text: hexOf(widget.start));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set(HSVColor c) => setState(() {
        _color = c;
        _text.text = hexOf(c.toColor());
      });

  static Color? _read(String text) => ownColor('#${text.replaceAll('#', '').toUpperCase()}');

  void _typed(String text) {
    final c = _read(text);
    setState(() {
      if (c == null) return;
      final next = HSVColor.fromColor(c);
      // Grau hat keinen Farbton, der Regler soll dabei stehen bleiben.
      _color = next.saturation == 0 ? next.withHue(_color.hue) : next;
    });
  }

  void _done() => Navigator.pop(context, _read(_text.text));

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), ok = _read(_text.text) != null;
    return AlertDialog(
      title: Text(tr('Custom color')),
      scrollable: true,
      content: SizedBox(
          width: 320,
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
            // Mit Bedienhilfen geht es über den Regler und den Farbwert darunter.
            ExcludeSemantics(child: SizedBox(height: 190, width: 320, child: _Shade(color: _color, onChanged: _set))),
            SliderTheme(
                data: t.sliderTheme.copyWith(
                    trackHeight: 14,
                    trackShape: const _Rainbow(),
                    thumbColor: HSVColor.fromAHSV(1, _color.hue, 1, 1).toColor()),
                child: Slider(
                    value: _color.hue.clamp(0, 359),
                    max: 359,
                    semanticFormatterCallback: (v) => tr('Hue {0}', [v.round()]),
                    onChanged: (v) => _set(_color.withHue(v)))),
            TextField(
                controller: _text,
                onChanged: _typed,
                onSubmitted: (_) => ok ? _done() : null,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
                  LengthLimitingTextInputFormatter(7),
                ],
                decoration: InputDecoration(
                    labelText: tr('Color code'),
                    errorText: ok ? null : tr('Six digits, for example #0066FF'),
                    prefixIcon: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                                color: _color.toColor(),
                                shape: BoxShape.circle,
                                border: Border.all(color: t.colorScheme.outline)))))),
          ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        TextButton(onPressed: ok ? _done : null, child: Text(tr('Use'))),
      ],
    );
  }
}

/// Fläche für einen Farbton: nach rechts kräftiger, nach unten dunkler.
class _Shade extends StatelessWidget {
  const _Shade({required this.color, required this.onChanged});
  final HSVColor color;
  final ValueChanged<HSVColor> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = box.biggest;
        void at(Offset p) => onChanged(color
            .withSaturation((p.dx / size.width).clamp(0, 1))
            .withValue(1 - (p.dy / size.height).clamp(0, 1)));
        return RawGestureDetector(
            gestures: {
              _Grab: GestureRecognizerFactoryWithHandlers<_Grab>(
                  _Grab.new,
                  (g) => g
                    ..dragStartBehavior = DragStartBehavior.down
                    ..onStart = ((d) => at(d.localPosition))
                    ..onUpdate = ((d) => at(d.localPosition))),
            },
            child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(children: [
                  Positioned.fill(
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              gradient: LinearGradient(
                                  colors: [Colors.white, HSVColor.fromAHSV(1, color.hue, 1, 1).toColor()])))),
                  const Positioned.fill(
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Color(0x00000000), Colors.black])))),
                  Positioned(
                      left: color.saturation * size.width - 12,
                      top: (1 - color.value) * size.height - 12,
                      child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                              color: color.toColor(),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 3),
                              boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 3)]))),
                ])));
      });
}

/// Gewinnt sofort, sonst würde der Dialog mit dem Finger scrollen.
class _Grab extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// Schiene des Reglers in allen Farbtönen.
class _Rainbow extends RoundedRectSliderTrackShape {
  const _Rainbow();
  static final _colors = [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h % 360, 1, 1).toColor()];

  @override
  void paint(PaintingContext context, Offset offset,
      {required RenderBox parentBox,
      required SliderThemeData sliderTheme,
      required Animation<double> enableAnimation,
      required TextDirection textDirection,
      required Offset thumbCenter,
      Offset? secondaryOffset,
      bool isDiscrete = false,
      bool isEnabled = false,
      double additionalActiveTrackHeight = 2}) {
    final rect = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    context.canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
        Paint()..shader = LinearGradient(colors: _colors).createShader(rect));
  }
}
