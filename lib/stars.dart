import 'package:flutter/material.dart';

const Color starColor = Color(0xFFF5C518);

/// 5 estrellas con medias. Se toca o se desliza para puntuar.
class StarRating extends StatelessWidget {
  const StarRating({super.key, required this.value, this.onChanged, this.size = 32, this.allowDrag = true});

  final double? value;
  final ValueChanged<double>? onChanged;
  final double size;

  /// Con false solo se puntúa al levantar el dedo (sin deslizar): útil cuando
  /// puntuar hace desaparecer la tarjeta y no queremos puntuar la siguiente.
  final bool allowDrag;

  double _fromDx(double dx) {
    final v = ((dx / size) * 2).ceil() / 2;
    return v.clamp(0.5, 5.0).toDouble();
  }

  IconData _icon(int i) {
    final v = value ?? 0;
    if (v >= i) return Icons.star_rounded;
    if (v >= i - 0.5) return Icons.star_half_rounded;
    return Icons.star_outline_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Icon(_icon(i), size: size, color: value == null ? Colors.white38 : starColor),
      ],
    );
    final cb = onChanged;
    if (cb == null) return row;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: allowDrag ? (d) => cb(_fromDx(d.localPosition.dx)) : null,
      onTapUp: allowDrag ? null : (d) => cb(_fromDx(d.localPosition.dx)),
      onHorizontalDragUpdate: allowDrag ? (d) => cb(_fromDx(d.localPosition.dx)) : null,
      child: row,
    );
  }
}

String formatStars(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceAll('.', ',');
