import 'package:flutter/material.dart';

import '../models/inventory.dart';

/// Thin cabinet walls reserve the centre for real inventory with subtle interior depth.
class StorageInterior extends StatelessWidget {
  const StorageInterior({
    super.key,
    required this.storage,
    required this.children,
    this.firstSegment = true,
    this.lastSegment = true,
  });
  final StorageType storage;
  final List<Widget> children;
  final bool firstSegment, lastSegment;

  @override
  Widget build(BuildContext context) {
    final pantry = storage == StorageType.pantry;
    final cold = storage == StorageType.freezer;
    final wall = pantry
        ? const Color(0xFFE0D5C1)
        : cold
        ? const Color(0xFFD0DFEA)
        : const Color(0xFFD9DFD7);
    final back = pantry
        ? const Color(0xFFF7EFE1)
        : cold
        ? const Color(0xFFEFF5FA)
        : const Color(0xFFFCFBF7);
    final borderColor = pantry
        ? const Color(0xFFE2D4BD)
        : cold
        ? const Color(0xFFD3E1EB)
        : const Color(0xFFE1DDD0);
    final radius = BorderRadius.vertical(
      top: firstSegment ? const Radius.circular(24) : Radius.zero,
      bottom: lastSegment ? const Radius.circular(24) : Radius.zero,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: firstSegment || lastSegment
            ? const [
                BoxShadow(
                  color: Color(0x0D1A2E25),
                  blurRadius: 16,
                  offset: Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: borderColor, width: 1),
              right: BorderSide(color: borderColor, width: 1),
              top: firstSegment
                  ? BorderSide(color: borderColor, width: 1)
                  : BorderSide.none,
              bottom: lastSegment
                  ? BorderSide(color: borderColor, width: 1)
                  : BorderSide.none,
            ),
            gradient: LinearGradient(
              colors: [wall, back, back, wall],
              stops: const [0, .034, .966, 1],
            ),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _CabinetAmbientPainter(
                      storage: storage,
                      firstSegment: firstSegment,
                      back: back,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  10,
                  firstSegment ? 12 : 0,
                  10,
                  lastSegment ? 10 : 0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CabinetAmbientPainter extends CustomPainter {
  const _CabinetAmbientPainter({
    required this.storage,
    required this.firstSegment,
    required this.back,
  });

  final StorageType storage;
  final bool firstSegment;
  final Color back;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Subtle inner vertical cabinet bevel highlights on both side rails.
    final bevelPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(w * 0.036, 0), Offset(w * 0.036, h), bevelPaint);
    canvas.drawLine(Offset(w * 0.964, 0), Offset(w * 0.964, h), bevelPaint);

    if (!firstSegment) return;

    final pantry = storage == StorageType.pantry;
    final cold = storage == StorageType.freezer;
    final coneColor = pantry
        ? const Color(0x45FFF1D6)
        : cold
        ? const Color(0x66FFFFFF)
        : const Color(0x70FFFDF2);
    final coneRect = Rect.fromLTWH(w * 0.08, 0, w * 0.84, h.clamp(40.0, 96.0));
    canvas.drawRect(
      coneRect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -1),
          radius: 1.0,
          colors: [coneColor, back.withValues(alpha: 0)],
        ).createShader(coneRect),
    );

    // Recessed LED light bar at the top ceiling of the cabinet.
    final stripWidth = (w * 0.24).clamp(64.0, 96.0);
    final strip = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(w * 0.5, 4.5),
        width: stripWidth,
        height: 3.2,
      ),
      const Radius.circular(999),
    );
    canvas.drawRRect(
      strip.inflate(3),
      Paint()
        ..color = pantry
            ? const Color(0x38FFDFA6)
            : const Color(0x55FFFFFF)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawRRect(
      strip,
      Paint()
        ..color = pantry
            ? const Color(0xFFFFF5DE)
            : const Color(0xFFFFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _CabinetAmbientPainter oldDelegate) =>
      storage != oldDelegate.storage ||
      firstSegment != oldDelegate.firstSegment ||
      back != oldDelegate.back;
}

/// Crisp translucent tempered-glass or warm oak front edge shared by shelf rows.
class GlassShelfLip extends StatelessWidget {
  const GlassShelfLip({
    super.key,
    this.pantry = false,
    this.highlighted = false,
  });
  final bool pantry, highlighted;

  @override
  Widget build(BuildContext context) => Container(
    height: 8.5,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: pantry
            ? const [
                Color(0xFFF8EEDC),
                Color(0xFFE3CEA9),
                Color(0xFFCAAE82),
              ]
            : const [
                Color(0xFFFFFFFF),
                Color(0xFFE8F1EC),
                Color(0xFFCFDFD6),
              ],
        stops: const [0.0, 0.48, 1.0],
      ),
      border: Border(
        top: BorderSide(
          color: pantry ? const Color(0xFFFDF6E9) : Colors.white,
          width: 1.1,
        ),
        bottom: BorderSide(
          color: highlighted
              ? const Color(0xFF20513C)
              : pantry
              ? const Color(0xFFB3966C)
              : const Color(0xFFBFCBC3),
          width: highlighted ? 1.5 : 1.0,
        ),
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x201A2E25),
          blurRadius: 8,
          offset: Offset(0, 4),
        ),
      ],
    ),
  );
}
