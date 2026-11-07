import 'dart:math' as math;

import 'package:xml/xml.dart';

enum ActivityType {
  running('달리기', '🏃'),
  cycling('자전거', '🚴'),
  hiking('하이킹', '🥾'),
  walking('걷기', '🚶'),
  other('기타', '📍');

  const ActivityType(this.label, this.emoji);
  final String label;
  final String emoji;
}

class TrackPoint {
  const TrackPoint(this.lat, this.lng, this.alt, this.t);
  final double lat, lng, alt;
  final DateTime t;

  List<num> toJson() => [lat, lng, alt, t.millisecondsSinceEpoch];
  factory TrackPoint.fromJson(List<dynamic> j) => TrackPoint(
      (j[0] as num).toDouble(), (j[1] as num).toDouble(), (j[2] as num).toDouble(),
      DateTime.fromMillisecondsSinceEpoch(j[3] as int));
}

class PhotoMoment {
  const PhotoMoment(this.path, this.lat, this.lng, this.t);
  final String path;
  final double lat, lng;
  final DateTime t;

  Map<String, dynamic> toJson() => {'path': path, 'lat': lat, 'lng': lng, 't': t.millisecondsSinceEpoch};
  factory PhotoMoment.fromJson(Map<String, dynamic> j) => PhotoMoment(j['path'] as String,
      (j['lat'] as num).toDouble(), (j['lng'] as num).toDouble(), DateTime.fromMillisecondsSinceEpoch(j['t'] as int));
}

class Activity {
  Activity({
    required this.id,
    required this.title,
    required this.type,
    required this.points,
    this.photos = const [],
    this.movingSeconds,
  });

  final String id;
  String title;
  ActivityType type;
  final List<TrackPoint> points;
  final List<PhotoMoment> photos;

  /// Recorder elapsed time without pauses. Null for imported activities (estimated instead).
  final int? movingSeconds;

  late final Stats stats = Stats.of(points, movingSeconds);
  DateTime get start => points.first.t;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'type': type.name,
        'movingSeconds': movingSeconds,
        'points': [for (final p in points) p.toJson()],
        'photos': [for (final p in photos) p.toJson()],
      };

  factory Activity.fromJson(Map<String, dynamic> j) => Activity(
        id: j['id'] as String,
        title: j['title'] as String,
        type: ActivityType.values.asNameMap()[j['type']] ?? ActivityType.other,
        movingSeconds: j['movingSeconds'] as int?,
        points: [for (final p in j['points'] as List) TrackPoint.fromJson(p as List)],
        photos: [for (final p in j['photos'] as List) PhotoMoment.fromJson(p as Map<String, dynamic>)],
      );
}

class Stats {
  Stats._({
    required this.distance,
    required this.duration,
    required this.moving,
    required this.maxSpeed,
    required this.maxSpeedIndex,
    required this.gain,
    required this.maxAlt,
    required this.maxAltIndex,
  });

  final double distance; // m
  final Duration duration, moving;
  final double maxSpeed; // m/s
  final int maxSpeedIndex;
  final double gain; // m
  final double maxAlt; // m
  final int maxAltIndex;

  double get avgSpeed => moving.inSeconds == 0 ? 0 : distance / moving.inSeconds;

  factory Stats.of(List<TrackPoint> pts, int? movingSeconds) {
    final cum = cumulativeDistance(pts);

    // Max speed over >=10 s windows so single GPS spikes don't count.
    var maxSpeed = 0.0, maxSpeedIndex = 0, j = 0;
    for (var i = 0; i < pts.length; i++) {
      while (j < pts.length - 1 && pts[j].t.difference(pts[i].t).inSeconds < 10) {
        j++;
      }
      final dt = pts[j].t.difference(pts[i].t).inMilliseconds / 1000;
      if (dt < 10) break;
      final v = (cum[j] - cum[i]) / dt;
      if (v > maxSpeed) {
        maxSpeed = v;
        maxSpeedIndex = (i + j) ~/ 2;
      }
    }

    // Moving time estimate for imports: segments faster than 0.5 m/s with sane gaps.
    var moving = movingSeconds ?? 0;
    if (movingSeconds == null) {
      var ms = 0;
      for (var i = 1; i < pts.length; i++) {
        final dt = pts[i].t.difference(pts[i - 1].t).inMilliseconds;
        if (dt > 0 && dt < 60000 && (cum[i] - cum[i - 1]) / (dt / 1000) >= 0.5) ms += dt;
      }
      moving = ms ~/ 1000;
    }

    // Elevation gain with a 3 m hysteresis to ignore GPS altitude noise.
    var gain = 0.0, ref = pts.first.alt, maxAlt = pts.first.alt, maxAltIndex = 0;
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i].alt;
      if (a > ref + 3) {
        gain += a - ref;
        ref = a;
      } else if (a < ref - 3) {
        ref = a;
      }
      if (a > maxAlt) {
        maxAlt = a;
        maxAltIndex = i;
      }
    }

    // The recorder's timer also counts the wait for the first fix, so it can exceed the point span.
    final span = pts.last.t.difference(pts.first.t);
    return Stats._(
      distance: cum.last,
      duration: Duration(seconds: math.max(span.inSeconds, moving)),
      moving: Duration(seconds: moving),
      maxSpeed: maxSpeed,
      maxSpeedIndex: maxSpeedIndex,
      gain: gain,
      maxAlt: maxAlt,
      maxAltIndex: maxAltIndex,
    );
  }
}

// ---------- geo ----------

const _earthR = 6371000.0;
double _rad(double d) => d * math.pi / 180;

double haversine(double lat1, double lng1, double lat2, double lng2) {
  final dLat = _rad(lat2 - lat1), dLng = _rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * _earthR * math.asin(math.min(1, math.sqrt(a)));
}

/// Compass bearing in degrees (0 = north, clockwise).
double bearing(double lat1, double lng1, double lat2, double lng2) {
  final y = math.sin(_rad(lng2 - lng1)) * math.cos(_rad(lat2));
  final x = math.cos(_rad(lat1)) * math.sin(_rad(lat2)) -
      math.sin(_rad(lat1)) * math.cos(_rad(lat2)) * math.cos(_rad(lng2 - lng1));
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

List<double> cumulativeDistance(List<TrackPoint> pts) {
  final cum = List<double>.filled(pts.length, 0);
  for (var i = 1; i < pts.length; i++) {
    cum[i] = cum[i - 1] + haversine(pts[i - 1].lat, pts[i - 1].lng, pts[i].lat, pts[i].lng);
  }
  return cum;
}

/// A polyline you can sample by distance (used by the 3D replay and charts).
class RoutePath {
  RoutePath(this.pts) : cum = cumulativeDistance(pts);
  final List<TrackPoint> pts;
  final List<double> cum;
  double get length => cum.last;

  /// Interpolated point at distance [d]; [index] is the segment start (pts[index]..pts[index+1]).
  ({double lat, double lng, double alt, DateTime t, int index}) at(double d) {
    d = d.clamp(0, length);
    var lo = 0, hi = cum.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (cum[mid] <= d) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final a = pts[lo], b = pts[hi];
    final seg = cum[hi] - cum[lo];
    final f = seg == 0 ? 0.0 : (d - cum[lo]) / seg;
    double lerp(double x, double y) => x + (y - x) * f;
    final ms = a.t.millisecondsSinceEpoch + ((b.t.millisecondsSinceEpoch - a.t.millisecondsSinceEpoch) * f).round();
    return (
      lat: lerp(a.lat, b.lat),
      lng: lerp(a.lng, b.lng),
      alt: lerp(a.alt, b.alt),
      t: DateTime.fromMillisecondsSinceEpoch(ms),
      index: lo,
    );
  }

  /// Index of the point closest to (lat, lng).
  int nearest(double lat, double lng) {
    var best = 0, bestD = double.infinity;
    for (var i = 0; i < pts.length; i++) {
      final d = haversine(lat, lng, pts[i].lat, pts[i].lng);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }
}

/// Keeps roughly [maxPoints] points, evenly spaced by distance, always keeping first and last.
List<TrackPoint> downsample(List<TrackPoint> pts, int maxPoints) {
  if (pts.length <= maxPoints) return pts;
  final cum = cumulativeDistance(pts);
  final step = cum.last / maxPoints;
  final out = <TrackPoint>[pts.first];
  var next = step;
  for (var i = 1; i < pts.length - 1; i++) {
    if (cum[i] >= next) {
      out.add(pts[i]);
      next = cum[i] + step;
    }
  }
  out.add(pts.last);
  return out;
}

/// Moving-average altitude (window of 2*[radius]+1 points) so the 3D camera doesn't bob.
List<TrackPoint> smoothAltitude(List<TrackPoint> pts, int radius) => [
      for (var i = 0; i < pts.length; i++)
        TrackPoint(pts[i].lat, pts[i].lng, () {
          final from = math.max(0, i - radius), to = math.min(pts.length - 1, i + radius);
          var sum = 0.0;
          for (var k = from; k <= to; k++) {
            sum += pts[k].alt;
          }
          return sum / (to - from + 1);
        }(), pts[i].t),
    ];

// ---------- GPX ----------

/// Parses track/route points from a GPX file. Points without position or time are skipped.
({String? name, List<TrackPoint> points}) parseGpx(String source) {
  final doc = XmlDocument.parse(source);
  String? child(XmlElement e, String name) {
    for (final c in e.childElements) {
      if (c.name.local == name) return c.innerText.trim();
    }
    return null;
  }

  String? name;
  final pts = <TrackPoint>[];
  for (final e in doc.descendants.whereType<XmlElement>()) {
    final tag = e.name.local;
    if (name == null && (tag == 'trk' || tag == 'rte')) name = child(e, 'name');
    if (tag != 'trkpt' && tag != 'rtept') continue;
    final lat = double.tryParse(e.getAttribute('lat') ?? '');
    final lng = double.tryParse(e.getAttribute('lon') ?? '');
    final t = DateTime.tryParse(child(e, 'time') ?? '');
    if (lat == null || lng == null || t == null) continue;
    pts.add(TrackPoint(lat, lng, double.tryParse(child(e, 'ele') ?? '') ?? 0, t.toLocal()));
  }
  if (pts.length < 2) {
    throw const FormatException('경로와 시간 정보가 들어 있는 GPX 파일이 아니에요.');
  }
  return (name: (name == null || name.isEmpty) ? null : name, points: pts);
}

// ---------- text ----------

String autoTitle(DateTime start, ActivityType type) {
  final h = start.hour;
  final part = h < 5
      ? '새벽'
      : h < 11
          ? '아침'
          : h < 14
              ? '점심'
              : h < 18
                  ? '오후'
                  : h < 22
                      ? '저녁'
                      : '밤';
  return '$part ${type.label}';
}

String fmtDistance(double m) => m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(2)} km';

String fmtDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

String fmtSpeed(double mps) => '${(mps * 3.6).toStringAsFixed(1)} km/h';

String fmtDate(DateTime t) =>
    '${t.year}.${t.month}.${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
