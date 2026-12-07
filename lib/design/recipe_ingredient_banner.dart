import 'package:flutter/material.dart';

import 'food_illustration.dart';
import 'kitchen_motion.dart';

/// Culinary studio prep tabletop displaying up to three distinct ingredient cutouts.
class RecipeIngredientBanner extends StatelessWidget {
  const RecipeIngredientBanner({
    super.key,
    required this.names,
    this.height = 114,
  });
  final List<String> names;
  final double height;

  @override
  Widget build(BuildContext context) {
    final visible = names
        .where((name) => name.trim().isNotEmpty)
        .toSet()
        .take(3)
        .toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = (box.maxWidth / (visible.length + 0.65)).clamp(
            24.0,
            height * 0.72,
          );
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFF5F6F7), Color(0xFFDAE0E5)],
                      ),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFCED4DB)),
                    ),
                    child: const CustomPaint(painter: _TabletopPainter()),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: visible
                      .map(
                        (name) => SizedBox(
                          width: size,
                          height: size + 6,
                          child: Stack(
                            alignment: Alignment.bottomCenter,
                            children: [
                              Positioned(
                                left: size * 0.14,
                                right: size * 0.14,
                                bottom: 1,
                                height: (size * 0.13).clamp(4.0, 10.0),
                                child: const IgnorePointer(
                                  child: GroundShadow(opacity: 0.22),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: FoodIllustration(name: name, size: size),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TabletopPainter extends CustomPainter {
  const _TabletopPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Soft top-center culinary studio overhead spotlight.
    final spotlight = Rect.fromLTWH(w * 0.1, -h * 0.25, w * 0.8, h * 0.95);
    canvas.drawOval(
      spotlight,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x70FFFFFF), Color(0x00FFFFFF)],
        ).createShader(spotlight),
    );

    // Subtle tabletop plane dividing backdrop wall and prep counter surface.
    final edgeY = h * 0.72;
    canvas.drawRect(
      Rect.fromLTRB(0, edgeY, w, h),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x22C5B496), Color(0x45D9CCB4)],
        ).createShader(Rect.fromLTRB(0, edgeY, w, h)),
    );
    canvas.drawLine(
      Offset(12, edgeY),
      Offset(w - 12, edgeY),
      Paint()
        ..color = const Color(0x88FFFFFF)
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _TabletopPainter oldDelegate) => false;
}
