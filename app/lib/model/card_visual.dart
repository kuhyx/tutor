/// A card's `visual`: one drawing on one of its sides
/// (`DOCS-contract-card-code.md` "A card can hold a `visual`").
library;

import 'package:tutor/model/figure.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/media.dart';

/// One drawing: a [figure] or a [shader], never both.
class CardVisual {
  const new _({required this.onFront, this.figure, this.shader});

  /// Parses a `visual`; null when nothing of it can be drawn (the card is
  /// then shown without it rather than failing).
  static CardVisual? parse(Object? v) {
    if (v is! Map) return null;
    final onFront = v['side'] == 'front';
    if (Fig.parse(v['figure']) case final f?) {
      return CardVisual._(onFront: onFront, figure: f);
    }
    if (Shd.parse(v['shader']) case final s?) {
      return CardVisual._(onFront: onFront, shader: s);
    }
    return null;
  }

  /// It belongs to the question; else it shows with the answer only.
  final bool onFront;

  /// The figure.
  final Fig? figure;

  /// The shader.
  final Shd? shader;

  /// Wire form.
  Json toJson() => compact({
    'side': onFront ? 'front' : 'back',
    'figure': figure?.toJson(),
    'shader': shader?.toJson(),
  });
}
