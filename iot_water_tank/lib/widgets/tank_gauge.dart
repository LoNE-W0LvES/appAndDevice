import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_themes.dart';

/// Water tank view: a ring with the level in the middle, the pump state,
/// and (when the device has them) the lower/upper pump thresholds as a bar.
class TankGauge extends StatelessWidget {
  final double level; // 0-100
  final bool pumpOn;
  final double? lower;
  final double? upper;

  const TankGauge({super.key, required this.level, required this.pumpOn, this.lower, this.upper});

  Color _color(BuildContext context) {
    if (pumpOn) return AppThemes.good;
    if (lower != null && level <= lower!) return AppThemes.bad;
    return Theme.of(context).colorScheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final value = level.clamp(0.0, 100.0);
    final color = _color(context);
    final scheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(end: value),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => SizedBox(
                width: 200,
                height: 200,
                child: CustomPaint(
                  painter: _RingPainter(fraction: v / 100, color: color, track: scheme.outline),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${v.round()}%',
                          style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w600, letterSpacing: -1),
                        ),
                        Text('Water level', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.water_drop_outlined, size: 16, color: pumpOn ? AppThemes.good : scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(
                  pumpOn ? 'Pump on' : 'Pump off',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: pumpOn ? AppThemes.good : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (lower != null && upper != null) ...[
              const SizedBox(height: 20),
              _ThresholdBar(level: value, lower: lower!, upper: upper!, color: color),
            ],
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;
  final Color color;
  final Color track;

  _RingPainter({required this.fraction, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(stroke / 2);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arcRect, 0, math.pi * 2, false, base..color = track);
    if (fraction > 0) {
      canvas.drawArc(arcRect, -math.pi / 2, math.pi * 2 * fraction.clamp(0.0, 1.0), false, base..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction || old.color != color || old.track != track;
}

/// Thin bar 0-100 with the pump range highlighted and a dot at the level
class _ThresholdBar extends StatelessWidget {
  final double level;
  final double lower;
  final double upper;
  final Color color;

  const _ThresholdBar({required this.level, required this.lower, required this.upper, required this.color});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final lo = lower.clamp(0.0, 100.0);
    final hi = upper.clamp(lo, 100.0);

    return Column(
      children: [
        LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth;
          return SizedBox(
            height: 14,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 4,
                  decoration: BoxDecoration(color: scheme.outline, borderRadius: BorderRadius.circular(2)),
                ),
                Positioned(
                  left: w * lo / 100,
                  width: w * (hi - lo) / 100,
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOutCubic,
                  left: (w * level / 100).clamp(0.0, w) - 7,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: color, width: 3),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('Lower ${lo.round()}%', style: muted),
            const Spacer(),
            Text('Upper ${hi.round()}%', style: muted),
          ],
        ),
      ],
    );
  }
}
