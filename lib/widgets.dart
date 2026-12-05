import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'models.dart';

const brand = Color(0xFF00A86B); // Doolive green
const routeColor = Color(0xFFFF6A13); // route orange, readable on satellite imagery
const photoColor = Color(0xFF1E88E5); // photo spots on the route

IconData typeIcon(ActivityType t) => switch (t) {
      ActivityType.running => Icons.directions_run,
      ActivityType.cycling => Icons.directions_bike,
      ActivityType.hiking => Icons.hiking,
      ActivityType.walking => Icons.directions_walk,
      ActivityType.other => Icons.place,
    };

/// The Doolive wordmark. Its orange dot is the "me" dot that leads the route in the 3D story.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 24, this.color = brand});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Text.rich(
        const TextSpan(text: 'Doolive', children: [TextSpan(text: '.', style: TextStyle(color: routeColor))]),
        style: TextStyle(color: color, fontSize: size, height: 1, fontWeight: FontWeight.w900, letterSpacing: -0.5),
      );
}

class StatTile extends StatelessWidget {
  const StatTile(this.label, this.value, {super.key, this.big = false});
  final String label, value;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value,
            style: (big ? t.headlineMedium : t.titleMedium)
                ?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
        Text(label, style: t.labelSmall?.copyWith(color: Colors.grey.shade600)),
      ],
    );
  }
}

/// Small white pill laid over a thumbnail or the map: an optional icon and a few words.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.icon, this.iconColor = brand});
  final String text;
  final IconData? icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6, offset: Offset(0, 1))],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 16, color: iconColor), const SizedBox(width: 4)],
          Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black87)),
        ]),
      );
}

/// Background behind a [RoutePainter] thumbnail.
const thumbBackground = BoxDecoration(
  gradient: LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFEAF5EF), Color(0xFFD8E9DF)]),
);

/// Route drawn without any map tiles (cheap thumbnail for cards).
class RoutePainter extends CustomPainter {
  RoutePainter(this.points, {this.color = routeColor, this.marks = const []});
  final List<TrackPoint> points;
  final Color color;
  final List<PhotoMoment> marks; // where photos sit on the route

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final k = math.cos(points.first.lat * math.pi / 180); // equirectangular x-scale
    var minX = double.infinity, maxX = -double.infinity, minY = double.infinity, maxY = -double.infinity;
    for (final p in points) {
      final x = p.lng * k, y = p.lat;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    const pad = 16.0;
    final w = size.width - pad * 2, h = size.height - pad * 2;
    if (w <= 0 || h <= 0) return; // a negative scale would draw the route tiny and flipped
    final scale = math.min(w / math.max(maxX - minX, 1e-9), h / math.max(maxY - minY, 1e-9));
    final ox = pad + (w - (maxX - minX) * scale) / 2, oy = pad + (h - (maxY - minY) * scale) / 2;
    Offset xy(double lat, double lng) => Offset(ox + (lng * k - minX) * scale, oy + (maxY - lat) * scale);
    Offset at(TrackPoint p) => xy(p.lat, p.lng);

    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, stroke..color = Colors.white..strokeWidth = 7); // casing
    canvas.drawPath(path, stroke..color = color..strokeWidth = 4);
    // Start in green; the end is the story's "me" dot.
    for (final (p, c) in [(points.first, brand), (points.last, color)]) {
      canvas.drawCircle(at(p), 7, Paint()..color = Colors.white);
      canvas.drawCircle(at(p), 4.5, Paint()..color = c);
    }
    for (final m in marks) {
      canvas.drawCircle(xy(m.lat, m.lng), 9, Paint()..color = Colors.white);
      canvas.drawCircle(xy(m.lat, m.lng), 6.5, Paint()..color = photoColor);
    }
  }

  @override
  bool shouldRepaint(RoutePainter old) => old.points != points || old.marks != marks;
}

/// Altitude profile over distance, with an optional progress marker (0..1).
class ElevationChart extends CustomPainter {
  ElevationChart(this.path, {this.progress, this.color = brand, this.dark = false});
  final RoutePath path;
  final double? progress;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = path.pts;
    if (pts.length < 2 || path.length == 0) return;
    var lo = pts.first.alt, hi = pts.first.alt;
    for (final p in pts) {
      lo = math.min(lo, p.alt);
      hi = math.max(hi, p.alt);
    }
    final span = math.max(hi - lo, 10);
    Offset at(int i) => Offset(path.cum[i] / path.length * size.width,
        size.height - 4 - (pts[i].alt - lo) / span * (size.height - 12));

    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < pts.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: dark ? 0.35 : 0.18));
    canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);

    final p = progress;
    if (p != null) {
      final x = p.clamp(0.0, 1.0) * size.width;
      canvas.drawRect(Rect.fromLTWH(x, 0, size.width - x, size.height),
          Paint()..color = (dark ? Colors.black : Colors.white).withValues(alpha: 0.45));
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()..color = Colors.white..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(ElevationChart old) => old.progress != progress || old.path != path;
}

Future<bool> confirm(BuildContext context, String title, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      ),
    ) ??
    false;
