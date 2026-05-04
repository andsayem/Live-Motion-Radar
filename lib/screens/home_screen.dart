import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:upmeter/utils/filters.dart';
import 'package:upmeter/widgets/glass_card.dart';
import 'package:upmeter/widgets/altitude_gauge.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  double baseAltitude = 0;
  double currentAltitude = 0;
  double diff = 0;
  bool isTracking = false;
  bool isMetric = true;

  double accuracy = 0;
  DateTime? lastUpdate;
  bool hasBarometer = true;
  double maxHeight = -double.infinity;
  double minHeight = double.infinity;
  List<double> altitudeHistory = [];
  final int maxHistoryPoints = 50;

  List<Offset> motionPath = []; // Desktop/Small scale
  List<Offset> gpsPath = [];    // Long distance scale
  final int maxPathPoints = 200;
  Position? startPosition;

  final MovingAverageFilter _filter = MovingAverageFilter(windowSize: 10);
  StreamSubscription<Position>? _gpsSub;
  StreamSubscription<BarometerEvent>? _baroSub;
  StreamSubscription<UserAccelerometerEvent>? _accelSub;

  double xAcc = 0, yAcc = 0, zAcc = 0;
  double xVel = 0, yVel = 0, zVel = 0;
  double xPos = 0, yPos = 0, zPos = 0;
  DateTime? _lastAccelTime;
  int _lastUiUpdate = 0;

  String get direction {
    if (diff > 0.05) return "ASCENDING";
    if (diff < -0.05) return "DESCENDING";
    return "STABLE";
  }

  Color get statusColor {
    if (diff > 0.05) return Colors.cyanAccent;
    if (diff < -0.05) return Colors.orangeAccent;
    return Colors.white70;
  }

  double calculateBaroAltitude(double pressure) {
    return 44330 * (1 - pow(pressure / 1013.25, 1 / 5.255)).toDouble();
  }

  String formatAltitude(double value) {
    if (isMetric) {
      return "${value.toStringAsFixed(2)} m";
    } else {
      double feet = value * 3.28084;
      return "${feet.toStringAsFixed(2)} ft";
    }
  }

  void startTracking() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) return;

    setState(() {
      isTracking = true;
      baseAltitude = 0;
      diff = 0;
      accuracy = 0;
      lastUpdate = null;
      maxHeight = -double.infinity;
      minHeight = double.infinity;
      altitudeHistory.clear();
      motionPath.clear();
      _filter.clear();
    });

    // 1. Barometer Tracking (High-Res)
    _baroSub = barometerEventStream().listen((event) {
      double pressure = event.pressure;
      double alt = calculateBaroAltitude(pressure);
      double filteredAlt = _filter.add(alt);

      if (baseAltitude == 0) {
        setState(() {
          baseAltitude = filteredAlt;
          currentAltitude = filteredAlt;
        });
        return;
      }

      setState(() {
        currentAltitude = filteredAlt;
        lastUpdate = DateTime.now();
        double newDiff = filteredAlt - baseAltitude;
        if (newDiff.abs() < 0.03) {
          diff = 0;
        } else {
          // Trigger Haptic feedback on significant change (e.g. every 0.5m)
          if ((newDiff - diff).abs() > 0.5) {
            _triggerHaptic();
          }
          diff = newDiff;
        }

        // Track Peaks
        if (diff > maxHeight) maxHeight = diff;
        if (diff < minHeight) minHeight = diff;

        // Update history for sparkline
        altitudeHistory.add(diff);
        if (altitudeHistory.length > maxHistoryPoints) altitudeHistory.removeAt(0);
      });
    }, onError: (e) {
      setState(() => hasBarometer = false);
    });

    // 1.5 Motion Tracking (Displacement Calculation)
    _accelSub = userAccelerometerEventStream().listen((event) {
      final now = DateTime.now();
      if (_lastAccelTime == null) {
        _lastAccelTime = now;
        return;
      }

      double dt = now.difference(_lastAccelTime!).inMicroseconds / 1000000.0;
      _lastAccelTime = now;

      // 1. Integration (Acceleration -> Velocity -> Position)
      // Filter noise with a small threshold
      double ax = event.x.abs() > 0.15 ? event.x : 0;
      double ay = event.y.abs() > 0.15 ? event.y : 0;
      double az = event.z.abs() > 0.15 ? event.z : 0;

      // Apply velocity integration
      xVel += ax * dt;
      yVel += ay * dt;
      zVel += az * dt;

      // Apply Friction/Decay to prevent drift explosion
      xVel *= 0.92;
      yVel *= 0.92;
      zVel *= 0.92;

      // Apply Position integration
      xPos += xVel * dt * 200; // Scaling for visible movement
      yPos += yVel * dt * 200;
      zPos += zVel * dt * 200;

      // Return to center decay (elastic effect)
      xPos *= 0.98;
      yPos *= 0.98;
      zPos *= 0.98;

      // Update path for radar
      motionPath.add(Offset(xPos, yPos));
      if (motionPath.length > maxPathPoints) motionPath.removeAt(0);

      // 2. Throttled UI Update (Max ~60fps)
      int currentMs = now.millisecondsSinceEpoch;
      if (currentMs - _lastUiUpdate > 16) {
        setState(() {
          xAcc = ax;
          yAcc = ay;
          zAcc = az;
          _lastUiUpdate = currentMs;
        });
      }
    });

    _gpsSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 1, // Update every 1m
      ),
    ).listen((pos) {
      setState(() {
        accuracy = pos.accuracy;
        
        if (startPosition == null) {
          startPosition = pos;
        } else {
          // Calculate displacement in meters
          double x = Geolocator.distanceBetween(startPosition!.latitude, startPosition!.longitude, startPosition!.latitude, pos.longitude);
          double y = Geolocator.distanceBetween(startPosition!.latitude, startPosition!.longitude, pos.latitude, startPosition!.longitude);
          
          // Determine sign
          if (pos.longitude < startPosition!.longitude) x = -x;
          if (pos.latitude < startPosition!.latitude) y = -y;
          
          gpsPath.add(Offset(x, y));
          if (gpsPath.length > maxPathPoints) gpsPath.removeAt(0);
        }

        if (!hasBarometer) {
          double filteredAlt = _filter.add(pos.altitude);
          if (baseAltitude == 0) baseAltitude = filteredAlt;
          currentAltitude = filteredAlt;
          diff = filteredAlt - baseAltitude;
        }
      });
    });
  }

  void stopTracking() {
    _gpsSub?.cancel();
    _baroSub?.cancel();
    _accelSub?.cancel();
    setState(() => isTracking = false);
  }

  void reset() {
    stopTracking();
    setState(() {
      baseAltitude = 0;
      currentAltitude = 0;
      diff = 0;
      xPos = 0; yPos = 0; zPos = 0;
      xVel = 0; yVel = 0; zVel = 0;
      maxHeight = -double.infinity;
      minHeight = double.infinity;
      altitudeHistory.clear();
      motionPath.clear();
      gpsPath.clear();
      startPosition = null;
      _filter.clear();
    });
  }

  void _triggerHaptic() {
    HapticFeedback.lightImpact();
  }

  void _showRadar() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Container(
            height: MediaQuery.of(context).size.height * 0.8,
            decoration: const BoxDecoration(
              color: Color(0xff0d1117),
              borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
                const SizedBox(height: 24),
                const Text("LIVE MOTION RADAR", style: TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 2)),
                const Text("PINCH TO RELATIVE SCALE (0.1m - 50km)", style: TextStyle(color: Colors.white24, fontSize: 10)),
                const Spacer(),
                Expanded(
                  flex: 10,
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.black,
                          border: Border.all(color: Colors.white10),
                        ),
                        child: InteractiveViewer(
                          minScale: 0.0001, // Support massive zoom out
                          maxScale: 50.0,   // Support extreme zoom in
                          boundaryMargin: const EdgeInsets.all(5000),
                          child: StreamBuilder(
                            stream: Stream.periodic(const Duration(milliseconds: 100)),
                            builder: (context, snapshot) {
                              return CustomPaint(
                                size: const Size(2000, 2000), 
                                painter: RadarPainter(motionPath, gpsPath, statusColor),
                                child: Container(),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildRadarMetric("X DISTANCE", xPos.abs()),
                      const SizedBox(width: 40),
                      _buildRadarMetric("Y DISTANCE", yPos.abs()),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildRadarMetric(String label, double val) {
    return Column(
      children: [
        Text(label, style: const TextStyle(color: Colors.white38, fontSize: 10, fontWeight: FontWeight.bold)),
        Text("${(val/10).toStringAsFixed(2)}m", style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
      ],
    );
  }

  void setZero() {
    if (!isTracking) return;
    setState(() {
      baseAltitude = currentAltitude;
      diff = 0;
    });
  }

  @override
  void dispose() {
    _gpsSub?.cancel();
    _baroSub?.cancel();
    _accelSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xff080B10),
      body: Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment.topRight,
            radius: 1.5,
            colors: [Colors.cyan.withAlpha(30), Colors.transparent],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              children: [
                _buildHeader(),
                const Spacer(),
                _buildGaugeSection(),
                const Spacer(),
                _buildMotionSection(),
                const Spacer(),
                _buildStatsSection(),
                const SizedBox(height: 32),
                _buildControls(),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Live Motion Radar", style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Colors.white)),
            Row(
              children: [
                Text(isTracking ? "LIVE TRACKING" : "READY", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isTracking ? Colors.cyanAccent : Colors.white38)),
                if (isTracking) ...[
                  const SizedBox(width: 8),
                  Text("ACCURACY: ±${accuracy.toStringAsFixed(1)}m", style: const TextStyle(fontSize: 10, color: Colors.white38)),
                ],
              ],
            ),
          ],
        ),
        IconButton(
          onPressed: () => setState(() => isMetric = !isMetric),
          icon: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)),
            child: Text(isMetric ? "METRIC" : "IMPERIAL", style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white70)),
          ),
        ),
      ],
    );
  }

  Widget _buildGaugeSection() {
    return Column(
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            AltitudeGauge(value: diff, activeColor: statusColor, maxValue: 10),
            _buildSparkline(),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(diff >= 0 ? "+${formatAltitude(diff)}" : formatAltitude(diff), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: Colors.white)),
                Text(direction, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: statusColor, letterSpacing: 2)),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSparkline() {
    if (altitudeHistory.length < 2) return const SizedBox.shrink();
    return Positioned(
      bottom: 20,
      child: SizedBox(
        width: 150,
        height: 30,
        child: CustomPaint(
          painter: SparklinePainter(altitudeHistory, statusColor),
        ),
      ),
    );
  }

  Widget _buildStatsSection() {
    String maxStr = maxHeight == -double.infinity ? "---" : formatAltitude(maxHeight);
    String minStr = minHeight == double.infinity ? "---" : formatAltitude(minHeight);

    return GlassCard(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildStatItem("BASE", formatAltitude(baseAltitude)),
              Container(height: 30, width: 1, color: Colors.white10),
              _buildStatItem("CURRENT", formatAltitude(currentAltitude)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            child: Divider(color: Colors.white.withAlpha(15), height: 1),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildStatItem("SESSION MAX", maxStr, small: true),
              _buildStatItem("SESSION MIN", minStr, small: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(String label, String value, {bool small = false}) {
    return Column(
      children: [
        Text(label, style: TextStyle(fontSize: small ? 8 : 10, color: Colors.white38, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(value, style: TextStyle(fontSize: small ? 14 : 18, fontWeight: FontWeight.bold, color: Colors.white)),
      ],
    );
  }

  Widget _buildControls() {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _buildActionButton(
                label: isTracking ? "STOP" : "START",
                onPressed: isTracking ? stopTracking : startTracking,
                color: isTracking ? Colors.redAccent.withAlpha(40) : Colors.cyanAccent.withAlpha(40),
                textColor: isTracking ? Colors.redAccent : Colors.cyanAccent,
                icon: isTracking ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
            ),
            if (isTracking) ...[
              const SizedBox(width: 16),
              _buildCompactActionButton(onPressed: _showRadar, icon: Icons.track_changes_rounded),
              const SizedBox(width: 16),
              Expanded(child: _buildActionButton(label: "SET ZERO", onPressed: setZero, color: Colors.white10, textColor: Colors.white, icon: Icons.exposure_zero_rounded)),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: _buildActionButton(label: "RESET SESSION", onPressed: reset, color: Colors.white10, textColor: Colors.white38, icon: Icons.refresh_rounded)),
      ],
    );
  }

  Widget _buildCompactActionButton({required VoidCallback onPressed, required IconData icon}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          height: 64,
          width: 64,
          decoration: BoxDecoration(color: Colors.white.withAlpha(10), borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.white24)),
          child: Center(child: Icon(icon, color: Colors.white70)),
        ),
      ),
    );
  }

  Widget _buildMotionSection() {
    return Column(
      children: [
        const Text("6-AXIS DISPLACEMENT", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white38, letterSpacing: 2)),
        const SizedBox(height: 16),
        SizedBox(
          height: 120,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildDirectionIndicator("LEFT", xPos < -5, xPos.abs()),
              _buildDirectionIndicator("RIGHT", xPos > 5, xPos.abs()),
              const VerticalDivider(color: Colors.white10, indent: 20, endIndent: 20),
              _buildDirectionIndicator("BACK", yPos < -5, yPos.abs()),
              _buildDirectionIndicator("FONT", yPos > 5, yPos.abs()),
              const VerticalDivider(color: Colors.white10, indent: 20, endIndent: 20),
              _buildDirectionIndicator("DOWN", zPos < -5, zPos.abs()),
              _buildDirectionIndicator("UP", zPos > 5, zPos.abs()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDirectionIndicator(String label, bool isActive, double val) {
    // Show value based on direction
    double displayVal = val / 10; // Normalized for display
    
    return AnimatedContainer(
      duration: const Duration(milliseconds: 50),
      curve: Curves.easeOut,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isActive ? statusColor.withAlpha(80) : Colors.white.withAlpha(5),
              border: Border.all(color: isActive ? statusColor : Colors.white10),
              boxShadow: isActive ? [BoxShadow(color: statusColor.withAlpha(120), blurRadius: 15, spreadRadius: 1)] : [],
            ),
            child: Icon(
              _getIconForDirection(label),
              size: 22,
              color: isActive ? Colors.white : Colors.white12,
            ),
          ),
          const SizedBox(height: 8),
          Text(label, style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: isActive ? statusColor : Colors.white24)),
          const SizedBox(height: 2),
          Text(displayVal.toStringAsFixed(1), style: TextStyle(fontSize: 8, fontFamily: 'monospace', color: isActive ? Colors.white70 : Colors.white10)),
        ],
      ),
    );
  }

  IconData _getIconForDirection(String direction) {
    switch (direction) {
      case "LEFT": return Icons.arrow_back_rounded;
      case "RIGHT": return Icons.arrow_forward_rounded;
      case "UP": return Icons.keyboard_double_arrow_up_rounded;
      case "DOWN": return Icons.keyboard_double_arrow_down_rounded;
      case "FONT": return Icons.arrow_upward_rounded;
      case "BACK": return Icons.arrow_downward_rounded;
      default: return Icons.circle;
    }
  }

  Widget _buildActionButton({required String label, required VoidCallback onPressed, required Color color, required Color textColor, required IconData icon, bool isSquare = false}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          height: 64,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20), border: Border.all(color: textColor.withAlpha(80))),
          child: Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: textColor),
                const SizedBox(width: 8),
                Text(label, style: TextStyle(color: textColor, fontWeight: FontWeight.bold, fontSize: 16)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SparklinePainter extends CustomPainter {
  final List<double> data;
  final Color color;

  SparklinePainter(this.data, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2) return;

    final paint = Paint()
      ..color = color.withAlpha(150)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final path = Path();
    double maxX = size.width;
    double maxY = size.height;

    double minVal = data.reduce(min);
    double maxVal = data.reduce(max);
    double range = maxVal - minVal;
    if (range == 0) range = 1;

    for (int i = 0; i < data.length; i++) {
      double x = (i / (data.length - 1)) * maxX;
      double y = maxY - ((data[i] - minVal) / range) * maxY;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
    
    // Gradient fill
    final fillPath = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withAlpha(50), Colors.transparent],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    
    canvas.drawPath(fillPath, fillPaint);
  }

  @override
  bool shouldRepaint(covariant SparklinePainter oldDelegate) => true;
}

class RadarPainter extends CustomPainter {
  final List<Offset> motionPath;
  final List<Offset> gpsPath;
  final Color activeColor;

  RadarPainter(this.motionPath, this.gpsPath, this.activeColor);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final gridPaint = Paint()
      ..color = Colors.white.withAlpha(15)
      ..strokeWidth = 1.0;
    
    final axisPaint = Paint()
      ..color = Colors.white.withAlpha(40)
      ..strokeWidth = 2.0;

    // Draw Grid
    double step = 50;
    for (double i = 0; i < size.width; i += step) {
      canvas.drawLine(Offset(i, 0), Offset(i, size.height), gridPaint);
    }
    for (double i = 0; i < size.height; i += step) {
      canvas.drawLine(Offset(0, i), Offset(size.width, i), gridPaint);
    }

    // Draw Axes
    canvas.drawLine(Offset(0, center.dy), Offset(size.width, center.dy), axisPaint);
    canvas.drawLine(Offset(center.dx, 0), Offset(center.dx, size.height), axisPaint);

    // 1. Draw High-Range GPS Path (Meters scale)
    _drawPath(canvas, center, gpsPath, Colors.cyanAccent.withAlpha(180), 3.0);

    // 2. Draw Precision Accelerometer Path (Small scale)
    _drawPath(canvas, center, motionPath, Colors.greenAccent.withAlpha(150), 2.0);

    // Current Position Dot (Green)
    Offset? currentPos;
    if (gpsPath.isNotEmpty) {
      currentPos = Offset(center.dx + gpsPath.last.dx, center.dy - gpsPath.last.dy);
    } else if (motionPath.isNotEmpty) {
      currentPos = Offset(center.dx + motionPath.last.dx * 2, center.dy - motionPath.last.dy * 2);
    }

    if (currentPos != null) {
      canvas.drawCircle(currentPos, 12, Paint()..color = Colors.greenAccent.withAlpha(80)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
      canvas.drawCircle(currentPos, 6, Paint()..color = Colors.greenAccent);
    }
    
    // Origin Dot (Start Point)
    canvas.drawCircle(center, 7, Paint()..color = Colors.redAccent.withAlpha(100)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawCircle(center, 5, Paint()..color = Colors.redAccent);
  }

  void _drawPath(Canvas canvas, Offset center, List<Offset> points, Color color, double width) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    for (int i = 0; i < points.length; i++) {
      double px = center.dx + points[i].dx;
      double py = center.dy - points[i].dy;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant RadarPainter oldDelegate) => true;
}
