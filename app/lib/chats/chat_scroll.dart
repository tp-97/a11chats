import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Scrollt einen Verlauf, der von einer Stelle mittendrin nach oben und unten wächst.
///
/// So lässt er sich an der ältesten ungelesenen Nachricht öffnen, ohne alles darunter aufzubauen,
/// und was unten dazukommt, verschiebt nicht, was man gerade liest. Das Ende liegt dann nicht bei
/// null, sondern bei `minScrollExtent`.
class ChatScroll extends ScrollController {
  /// Der Teil, der von der Stelle aus nach oben wächst.
  final older = GlobalKey();

  /// Solange wahr, steht die Stelle bei jedem Layout oben im Bild, oder das Ende unten, wenn das näher ist.
  bool opening = false;

  /// So viel bleibt von der letzten gelesenen Nachricht zu sehen.
  static const _context = 48.0;

  /// So viel verdeckt eine schwebende Kopfzeile oben vom Verlauf.
  double covered = 0;

  double get fromEnd => position.pixels - position.minScrollExtent;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _ChatPosition(this, physics: physics, context: context, oldPosition: oldPosition);
}

class _ChatPosition extends ScrollPositionWithSingleContext {
  _ChatPosition(this._scroll, {required super.physics, required super.context, super.oldPosition});
  final ChatScroll _scroll;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    var max = maxScrollExtent;
    if (minScrollExtent < 0 && max == 0) {
      // Füllt der obere Teil den Bildschirm nicht, bliebe darüber sonst eine Lücke.
      final part = _scroll.older.currentContext?.findRenderObject() as RenderSliver?;
      max = math.max(minScrollExtent, math.min(0, (part?.geometry?.scrollExtent ?? 0) - viewportDimension));
    }
    if (_scroll.opening) {
      final to = (ChatScroll._context + _scroll.covered - viewportDimension).clamp(minScrollExtent, max);
      if ((to - pixels).abs() > precisionErrorTolerance) {
        correctPixels(to);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, max);
  }

  /// Zuletzt selbst ans Ende nachgerückt.
  double? _followed;

  @override
  bool correctForNewDimensions(ScrollMetrics oldPosition, ScrollMetrics newPosition) {
    // Wer ganz unten ist, bleibt dort, auch wenn etwas dazukommt. Wer gerade wegscrollt, nicht.
    final end = newPosition.minScrollExtent;
    final still = pixels == oldPosition.pixels || pixels == _followed;
    if (!_scroll.opening &&
        still &&
        end < 0 &&
        oldPosition.minScrollExtent < 0 &&
        oldPosition.pixels <= oldPosition.minScrollExtent + 1 &&
        (pixels - end).abs() > precisionErrorTolerance) {
      correctPixels(_followed = end);
      return false;
    }
    _followed = null;
    return super.correctForNewDimensions(oldPosition, newPosition);
  }
}
