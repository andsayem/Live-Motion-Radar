import 'dart:math' as math;
import 'package:flutter/material.dart';

class AltitudeGauge extends StatefulWidget {
  final double value; // Height difference
  final double maxValue;
  final Color activeColor;

  const AltitudeGauge({
    super.key,
    required this.value,
    this.maxValue = 10.0,
    this.activeColor = Colors.cyanAccent,
  });

  @override
  State<AltitudeGauge> createState() => _AltitudeGaugeState();
}

class _AltitudeGaugeState extends State<AltitudeGauge>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  double _lastValue = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _animation = Tween<double>(begin: 0, end: 0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );
  }

  @override
  void didUpdateWidget(AltitudeGauge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _animation = Tween<double>(begin: _lastValue, end: widget.value).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
      );
      _lastValue = widget.value;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return CustomPaint(
          size: const Size(200, 200),
          painter: _GaugePainter(
            value: _animation.value,
            maxValue: widget.maxValue,
            color: widget.activeColor,
          ),
        );
      },
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double value;
  final double maxValue;
  final Color color;

  _GaugePainter({
    required this.value,
    required this.maxValue,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    final strokeWidth = 12.0;

    // Background track
    final bgPaint = Paint()
      ..color = Colors.white10
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - strokeWidth),
      math.pi * 0.75,
      math.pi * 1.5,
      false,
      bgPaint,
    );

    // Active track
    final activePaint = Paint()
      ..shader = SweepGradient(
        colors: [color.withAlpha(50), color],
        stops: const [0.0, 1.0],
        startAngle: math.pi * 0.75,
        endAngle: math.pi * 2.25,
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    double sweepAngle = (value.abs() / maxValue).clamp(0.0, 1.0) * math.pi * 1.5;
    
    // Directional arc
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (value < 0) {
      canvas.scale(-1, 1); // Flip for negative values? No, let's just use different logic.
    }
    
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: radius - strokeWidth),
      math.pi * 0.75,
      sweepAngle,
      false,
      activePaint,
    );
    canvas.restore();

    // Value text is handled outside usually, but we could add ticks
    final tickPaint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 2;

    for (int i = 0; i <= 10; i++) {
      double angle = math.pi * 0.75 + (i / 10) * math.pi * 1.5;
      final start = Offset(
        center.dx + (radius - 25) * math.cos(angle),
        center.dy + (radius - 25) * math.sin(angle),
      );
      final end = Offset(
        center.dx + (radius - 35) * math.cos(angle),
        center.dy + (radius - 35) * math.sin(angle),
      );
      canvas.drawLine(start, end, tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) {
    return oldDelegate.value != value || oldDelegate.color != color;
  }
}
