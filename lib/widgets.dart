import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// The Doolive wordmark, drawn rather than typed. Its D is the app icon's D (a loop route with the heading arrow in
/// it and the orange "me" dot of the 3D story riding it) and the other letters are the same round line.
/// [size] is its height.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 24, this.color = brand});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Doolive',
        child: CustomPaint(size: Size(size * 252 / 68, size), painter: _WordmarkPainter(color)),
      );
}

/// In the units of android/.../drawable/ic_launcher_foreground.xml, so the D has the same numbers as the icon.
class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const box = Rect.fromLTWH(26, 20, 252, 68), me = Offset(67.6, 39.2);
    canvas.scale(size.height / box.height);
    canvas.translate(-box.left, -box.top);
    final fill = Paint()..color = color;
    Paint pen(double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // D, with room cut out of it around the dot.
    canvas.save();
    canvas.clipPath(Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(box)
      ..addOval(Rect.fromCircle(center: me, radius: 12.5)));
    canvas.drawPath(
        Path()
          ..moveTo(35, 31)
          ..lineTo(50, 31)
          ..arcToPoint(const Offset(50, 77), radius: const Radius.circular(23))
          ..lineTo(35, 77)
          ..close(),
        pen(9));
    canvas.restore();
    canvas.drawCircle(me, 7.5, Paint()..color = routeColor);

    // Heading arrow in the middle of the D.
    canvas.save();
    canvas.translate(52.5, 58.5);
    canvas.rotate(math.pi / 4);
    final arrow = Path()
      ..moveTo(0, -8.1)
      ..lineTo(6.4, 6.8)
      ..lineTo(0, 3)
      ..lineTo(-6.4, 6.8)
      ..close();
    canvas.drawPath(arrow, fill);
    canvas.drawPath(arrow, pen(2.2));
    canvas.restore();

    // o o l i v e
    canvas.drawCircle(const Offset(102, 62), 15, pen(9));
    canvas.drawCircle(const Offset(146, 62), 15, pen(9));
    canvas.drawPath(
        Path()
          ..moveTo(176, 31)
          ..lineTo(176, 77)
          ..moveTo(191, 47)
          ..lineTo(191, 77)
          ..moveTo(204, 47)
          ..lineTo(217, 77)
          ..lineTo(230, 47)
          ..moveTo(239, 62)
          ..lineTo(269, 62)
          ..arcToPoint(const Offset(264.6, 72.6), radius: const Radius.circular(15), largeArc: true, clockwise: false),
        pen(9));
    canvas.drawCircle(const Offset(191, 32.5), 5.2, fill);
  }

  @override
  bool shouldRepaint(_WordmarkPainter old) => old.color != color;
}

const _mapsKey = MethodChannel('doolive/mapskey');

/// Whether the Google maps (record and detail screens) have a key: one the user typed in, or one built into the
/// APK. Null until [loadMapsKey] has asked.
final mapsKeyReady = ValueNotifier<bool?>(null);

Future<void> loadMapsKey() async => mapsKeyReady.value = await _mapsKey.invokeMethod<bool>('has') ?? false;

/// Where the user types or changes their Google Maps key.
Future<void> showMapsKeyDialog(BuildContext context) async {
  final had = mapsKeyReady.value == true;
  final text = TextEditingController();
  final typed = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Google 지도 키'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('기록 화면과 활동 상세 화면의 지도는 Google 지도예요. 내 Google 계정에서 받은 '
            'Maps SDK for Android 키를 붙여 넣으세요.\n\n받는 방법: github.com/hsejin314/doolive'),
        const SizedBox(height: 12),
        TextField(
          controller: text,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'API 키',
            hintText: 'AIza…',
            helperText: had ? '비워 두고 저장하면 넣었던 키를 지워요' : null,
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(onPressed: () => Navigator.pop(context, text.text), child: const Text('저장')),
      ],
    ),
  );
  if (typed == null) return;
  final ready = await _mapsKey.invokeMethod<bool>('set', typed) ?? false;
  if (!had) {
    mapsKeyReady.value = ready;
  } else if (context.mounted) {
    // The maps that are already up keep the key they started with.
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('앱을 완전히 껐다 켜면 바뀐 키가 적용돼요')));
  }
}

/// A Google map, or the way to the key while the app has none. A map made without a key stays empty until the app
/// is restarted, so none is made before there is a key.
class KeyedMap extends StatelessWidget {
  const KeyedMap({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: mapsKeyReady,
        builder: (context, ready, _) => ready == true
            ? builder(context)
            : ColoredBox(
                color: const Color(0xFFE6EAE8),
                child: ready == null
                    ? const SizedBox.expand()
                    : Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.map_outlined, size: 40, color: Colors.grey.shade600),
                          const SizedBox(height: 8),
                          const Text('Google 지도 키를 넣으면 지도가 보여요'),
                          const SizedBox(height: 8),
                          FilledButton.tonal(onPressed: () => showMapsKeyDialog(context), child: const Text('키 넣기')),
                        ]),
                      ),
              ),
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
      p.dayStart ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy); // no line between the days of a trip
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
