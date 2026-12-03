import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';

/// Responsive tactile press scale using a transparent [Listener] so taps and
/// drags on nested [InkWell], [ListTile], or [LongPressDraggable] work intact.
class TactilePress extends StatefulWidget {
  const TactilePress({
    super.key,
    required this.child,
    this.enabled = true,
    this.scaleDown = 0.972,
    this.haptic = true,
  });

  final Widget child;
  final bool enabled;
  final double scaleDown;
  final bool haptic;

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _down = false;

  void _setPressed(bool next) {
    if (!mounted || _down == next) return;
    if (next && (!widget.enabled || MediaQuery.disableAnimationsOf(context))) {
      return;
    }
    if (next && widget.haptic) {
      HapticFeedback.selectionClick();
    }
    setState(() => _down = next);
  }

  @override
  Widget build(BuildContext context) {
    final disabled =
        !widget.enabled || MediaQuery.disableAnimationsOf(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: disabled || !_down ? 1.0 : widget.scaleDown,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Primary deep-emerald CTA preserving [FilledButton] semantics & tap targets.
class EmeraldGradientButton extends StatelessWidget {
  const EmeraldGradientButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.minHeight = 52,
    this.radius = 16,
    this.padding,
  });

  final VoidCallback? onPressed;
  final Widget label;
  final Widget? icon;
  final double minHeight;
  final double radius;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final borderRadius = BorderRadius.circular(radius);
    final style = FilledButton.styleFrom(
      backgroundColor: Colors.transparent,
      disabledBackgroundColor: Colors.transparent,
      foregroundColor: enabled ? Colors.white : const Color(0xFF6B736E),
      disabledForegroundColor: const Color(0xFF6B736E),
      shadowColor: Colors.transparent,
      elevation: 0,
      minimumSize: Size(48, minHeight),
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      shape: RoundedRectangleBorder(borderRadius: borderRadius),
    );

    final button = icon != null
        ? FilledButton.icon(
            onPressed: onPressed,
            style: style,
            icon: icon!,
            label: label,
          )
        : FilledButton(
            onPressed: onPressed,
            style: style,
            child: label,
          );

    return TactilePress(
      enabled: enabled,
      scaleDown: 0.98,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: enabled
                ? const [
                    FridgeTheme.emeraldDeep,
                    FridgeTheme.emeraldMid,
                    Color(0xFF255D47),
                  ]
                : const [Color(0xFFE0E2DD), Color(0xFFD4D7D1)],
          ),
          border: Border.all(
            color: enabled
                ? const Color(0x2EFFFFFF)
                : const Color(0x22000000),
            width: 1,
          ),
          boxShadow: enabled
              ? const [
                  BoxShadow(
                    color: Color(0x30143528),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: button,
      ),
    );
  }
}

/// Tabular-figure freshness indicator pill used on shelf tiles, list items,
/// and detail headers.
class FreshnessPill extends StatelessWidget {
  const FreshnessPill({
    super.key,
    required this.label,
    required this.daysRemaining,
    this.compact = false,
  });

  final String label;
  final int? daysRemaining;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final urgent = daysRemaining != null && daysRemaining! <= 3;
    final fresh = daysRemaining != null && daysRemaining! > 3;

    final bg = urgent
        ? FridgeTheme.terracottaSoft
        : fresh
        ? FridgeTheme.sageSoft
        : FridgeTheme.ivory;
    final border = urgent
        ? const Color(0xFFEBC6B4)
        : fresh
        ? const Color(0xFFCFE0D4)
        : FridgeTheme.line;
    final fg = urgent
        ? FridgeTheme.terracotta
        : fresh
        ? FridgeTheme.sage
        : FridgeTheme.muted;
    final dot = urgent
        ? FridgeTheme.terracotta
        : fresh
        ? const Color(0xFF28894B)
        : FridgeTheme.muted.withValues(alpha: 0.55);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 10,
        vertical: compact ? 2 : 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 5.5 : 6.5,
            height: compact ? 5.5 : 6.5,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          SizedBox(width: compact ? 4 : 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 10.5 : 12,
                height: 1.25,
                fontWeight: urgent ? FontWeight.w700 : FontWeight.w600,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Deep botanical silk card with an ambient spotlight glow for AI hero
/// entry points and editorial showcase surfaces.
class AtelierHeroCard extends StatelessWidget {
  const AtelierHeroCard({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding,
    this.onTap,
    this.enabled = true,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    final content = padding != null
        ? Padding(padding: padding!, child: child)
        : child;

    final card = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x28133326),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                FridgeTheme.emeraldDeep,
                FridgeTheme.emeraldMid,
                Color(0xFF235842),
              ],
              stops: [0.0, 0.55, 1.0],
            ),
            border: Border.all(color: const Color(0x29FFFFFF), width: 1),
          ),
          child: Stack(
            children: [
              const Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(painter: _AtelierGlowPainter()),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                borderRadius: borderRadius,
                clipBehavior: Clip.antiAlias,
                child: onTap != null
                    ? InkWell(
                        onTap: enabled ? onTap : null,
                        borderRadius: borderRadius,
                        splashColor: const Color(0x22FFFFFF),
                        highlightColor: const Color(0x14FFFFFF),
                        child: content,
                      )
                    : content,
              ),
            ],
          ),
        ),
      ),
    );

    if (onTap == null) return card;
    return TactilePress(enabled: enabled, scaleDown: 0.985, child: card);
  }
}

class _AtelierGlowPainter extends CustomPainter {
  const _AtelierGlowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final topRightGlow = Rect.fromCircle(
      center: Offset(size.width * 0.88, size.height * 0.14),
      radius: size.width * 0.58,
    );
    canvas.drawOval(
      topRightGlow,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x288CE0AE), Color(0x008CE0AE)],
        ).createShader(topRightGlow),
    );
    final bottomLeftGlow = Rect.fromCircle(
      center: Offset(size.width * 0.12, size.height * 1.05),
      radius: size.width * 0.45,
    );
    canvas.drawOval(
      bottomLeftGlow,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x1AD6C8AE), Color(0x00D6C8AE)],
        ).createShader(bottomLeftGlow),
    );
  }

  @override
  bool shouldRepaint(covariant _AtelierGlowPainter oldDelegate) => false;
}

/// True elliptical contact shadow that scales a smooth radial gradient across
/// wide/flat bounds so it never collapses into a small dot on the shortest side.
class GroundShadow extends StatelessWidget {
  const GroundShadow({
    super.key,
    this.opacity = 0.22,
    this.color = FridgeTheme.ink,
  });

  final double opacity;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _GroundShadowPainter(opacity: opacity, color: color),
  );
}

class _GroundShadowPainter extends CustomPainter {
  const _GroundShadowPainter({required this.opacity, required this.color});

  final double opacity;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final radius = size.width * 0.5;
    final scaleY = (size.height / size.width).clamp(0.04, 1.0);
    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(1.0, scaleY);
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: opacity),
            color.withValues(alpha: opacity * 0.45),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GroundShadowPainter oldDelegate) =>
      opacity != oldDelegate.opacity || color != oldDelegate.color;
}
