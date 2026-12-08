import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_themes.dart';

/// Round tank: water level in a circle with a moving wave, a ring showing
/// the level, and the pump state in the middle. Tap to switch the pump
/// (when [onTap] is given). Same look as the website's "roundtank".
class RoundTank extends StatefulWidget {
  final num? level;
  final String valueText; // level with unit and decimals, e.g. "64 %"
  final String? unit;
  final num min;
  final num max;
  final num lower;
  final num upper;
  final bool? pumpOn; // null: no switch bound (no pill)
  final bool busy; // a switch is being sent
  final String label;
  final VoidCallback? onTap;
  final String? note; // under the circle, e.g. "View only"
  final Color? onColor;
  final Color lowColor;
  final Color highColor;
  final double size;

  const RoundTank({
    super.key,
    required this.level,
    required this.valueText,
    this.unit,
    this.min = 0,
    this.max = 100,
    required this.lower,
    required this.upper,
    this.pumpOn,
    this.busy = false,
    required this.label,
    this.onTap,
    this.note,
    this.onColor,
    this.lowColor = defaultLow,
    this.highColor = defaultHigh,
    this.size = 240,
  });

  static const Color defaultLow = Color(0xFFE5484D);
  static const Color defaultHigh = Color(0xFF22D3EE);

  /// 0..1 of min..max (null without a value)
  double? get fraction {
    final v = level;
    if (v == null || max <= min) return null;
    return ((v - min) / (max - min)).clamp(0.0, 1.0).toDouble();
  }

  /// State colour: green while the pump runs; else red at/below [lower],
  /// cyan at/above [upper], hue-blended in between; grey with no value.
  Color stateColor(BuildContext context) {
    if (pumpOn == true) return onColor ?? AppThemes.good;
    final v = level;
    if (v == null) return AppThemes.idle;
    if (v <= lower) return lowColor;
    if (v >= upper || upper <= lower) return highColor;
    return hueBlend(lowColor, highColor, ((v - lower) / (upper - lower)).toDouble());
  }

  /// HSL blend going up the hue wheel from [a] to [b] (red -> orange ->
  /// yellow -> green -> cyan), not a straight RGB mix
  static Color hueBlend(Color a, Color b, double t) {
    final x = HSLColor.fromColor(a);
    final y = HSLColor.fromColor(b);
    var end = y.hue;
    if (end < x.hue) end += 360;
    final hue = (x.hue + (end - x.hue) * t) % 360;
    return HSLColor.fromAHSL(
      1,
      hue,
      x.saturation + (y.saturation - x.saturation) * t,
      x.lightness + (y.lightness - x.lightness) * t,
    ).toColor();
  }

  String semanticsLabel() {
    final parts = ['$label ${level == null ? 'unknown' : valueText}'];
    if (pumpOn != null) parts.add('Pump ${pumpOn! ? 'on' : 'off'}');
    if (onTap != null && pumpOn != null) parts.add('Tap to turn the pump ${pumpOn! ? 'off' : 'on'}');
    return '${parts.join(', ')}.';
  }

  @override
  State<RoundTank> createState() => _RoundTankState();
}

class _RoundTankState extends State<RoundTank> with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(vsync: this, duration: const Duration(seconds: 4));
  bool _pressed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduce motion: a still wave
    if (MediaQuery.of(context).disableAnimations) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  void _tap() {
    HapticFeedback.lightImpact();
    widget.onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = widget.stateColor(context);
    final fraction = widget.fraction;
    final size = widget.size;
    final tappable = widget.onTap != null && !widget.busy;
    final percentText = fraction == null || widget.unit == '%' ? null : '${(fraction * 100).round()} %';

    final circle = SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        AnimatedBuilder(
          animation: _wave,
          builder: (_, __) => CustomPaint(
            size: Size.square(size),
            painter: _TankPainter(
              fraction: fraction,
              phase: _wave.value,
              color: color,
              track: scheme.outlineVariant,
              inside: scheme.surface,
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.pumpOn != null) _pill(color, scheme),
            SizedBox(height: size * 0.04),
            FittedBox(
              child: Text(
                widget.level == null ? '–' : widget.valueText,
                style: TextStyle(fontSize: size * 0.17, fontWeight: FontWeight.w700, color: scheme.onSurface),
              ),
            ),
            if (percentText != null)
              Text(percentText, style: TextStyle(fontSize: size * 0.06, color: scheme.onSurfaceVariant)),
            SizedBox(height: size * 0.02),
            Text(
              widget.label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: size * 0.05, letterSpacing: 1.4, color: scheme.onSurfaceVariant),
            ),
          ]),
        ),
      ]),
    );

    return Semantics(
      button: tappable,
      label: widget.semanticsLabel(),
      excludeSemantics: true,
      onTap: tappable ? _tap : null,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onTapDown: tappable ? (_) => setState(() => _pressed = true) : null,
          onTapUp: tappable ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: tappable ? () => setState(() => _pressed = false) : null,
          onTap: tappable ? _tap : null,
          child: AnimatedScale(
            scale: _pressed ? 0.96 : 1,
            duration: const Duration(milliseconds: 120),
            child: circle,
          ),
        ),
        if (widget.note != null) ...[
          const SizedBox(height: 8),
          Text(widget.note!, style: theme.textTheme.bodySmall),
        ],
      ]),
    );
  }

  Widget _pill(Color color, ColorScheme scheme) {
    final on = widget.pumpOn!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.power_settings_new, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          widget.busy ? '…' : (on ? 'ON' : 'OFF'),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color, letterSpacing: 0.8),
        ),
      ]),
    );
  }
}

class _TankPainter extends CustomPainter {
  final double? fraction;
  final double phase; // 0..1, one wave loop
  final Color color;
  final Color track;
  final Color inside;

  _TankPainter({required this.fraction, required this.phase, required this.color, required this.track, required this.inside});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final ringWidth = size.width * 0.035;
    final outer = size.width / 2 - ringWidth;
    final inner = outer - ringWidth * 2.2;

    // Inside of the tank
    canvas.drawCircle(center, inner, Paint()..color = inside);

    // Water
    final f = fraction;
    if (f != null && f > 0) {
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: inner)));
      final top = center.dy + inner - 2 * inner * f;
      final calm = f <= 0.02 || f >= 0.98;
      final left = center.dx - inner;
      final width = inner * 2;
      if (calm) {
        canvas.drawRect(Rect.fromLTRB(left, top, left + width, center.dy + inner), Paint()..color = color.withValues(alpha: 0.42));
      } else {
        final amp = inner * 0.05;
        Path wave(double shift) {
          final p = Path()..moveTo(left, center.dy + inner);
          for (var x = 0.0; x <= width; x += 2) {
            p.lineTo(left + x, top + amp * math.sin((x / width) * 2 * math.pi + shift));
          }
          return p
            ..lineTo(left + width, center.dy + inner)
            ..close();
        }

        final a = phase * 2 * math.pi;
        canvas.drawPath(wave(a), Paint()..color = color.withValues(alpha: 0.28));
        canvas.drawPath(wave(-a + math.pi / 2), Paint()..color = color.withValues(alpha: 0.42));
      }
      canvas.restore();
    }

    // Ring: faint track, then the level arc from 12 o'clock with a soft glow
    final rect = Rect.fromCircle(center: center, radius: outer);
    canvas.drawArc(rect, 0, 2 * math.pi, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ringWidth
          ..color = track.withValues(alpha: 0.6));
    if (f != null && f > 0) {
      final sweep = 2 * math.pi * f;
      canvas.drawArc(rect, -math.pi / 2, sweep, false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = ringWidth * 1.6
            ..strokeCap = StrokeCap.round
            ..color = color.withValues(alpha: 0.35)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, ringWidth));
      canvas.drawArc(rect, -math.pi / 2, sweep, false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = ringWidth
            ..strokeCap = StrokeCap.round
            ..color = color);
    }
  }

  @override
  bool shouldRepaint(_TankPainter old) =>
      old.fraction != fraction || old.phase != phase || old.color != color || old.track != track || old.inside != inside;
}
