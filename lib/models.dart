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
  const TrackPoint(this.lat, this.lng, this.alt, this.t, [this.dayStart = false]);
  final double lat, lng, alt;
  final DateTime t;

  /// First point of a later day of a trip ([joinDays]). The way here from the point before it, the end of the day
  /// before, wasn't travelled: it counts no distance and nothing is drawn or smoothed across it.
  final bool dayStart;

  List<num> toJson() => [lat, lng, alt, t.millisecondsSinceEpoch, if (dayStart) 1];
  factory TrackPoint.fromJson(List<dynamic> j) => TrackPoint(
      (j[0] as num).toDouble(), (j[1] as num).toDouble(), (j[2] as num).toDouble(),
      DateTime.fromMillisecondsSinceEpoch(j[3] as int), j.length > 4);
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
    List<PhotoMoment>? photos,
    this.movingSeconds,
    StoryOptions? story,
  })  : photos = photos ?? [],
        story = story ?? StoryOptions();

  final String id;
  String title;
  ActivityType type;
  final List<TrackPoint> points;
  final List<PhotoMoment> photos; // kept in time order; the story editor adds and removes them
  final StoryOptions story;

  /// Recorder elapsed time without pauses. Null for imported activities (estimated instead).
  final int? movingSeconds;

  late final Stats stats = Stats.of(points, movingSeconds);
  DateTime get start => points.first.t;

  /// Metres travelled on each day: one entry, unless this is a trip made of several days ([joinDays]).
  late final List<double> dayDistances = [for (final d in splitDays(points)) cumulativeDistance(d).last];
  bool get isTrip => dayDistances.length > 1;

  /// "하이킹", or "하이킹 · 3일" for a trip.
  String get kind => isTrip ? '${type.label} · ${dayOf(start, points.last.t)}일' : type.label;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'type': type.name,
        'movingSeconds': movingSeconds,
        'points': [for (final p in points) p.toJson()],
        'photos': [for (final p in photos) p.toJson()],
        'story': story.toJson(),
      };

  factory Activity.fromJson(Map<String, dynamic> j) => Activity(
        id: j['id'] as String,
        title: j['title'] as String,
        type: ActivityType.values.asNameMap()[j['type']] ?? ActivityType.other,
        movingSeconds: j['movingSeconds'] as int?,
        points: [for (final p in j['points'] as List) TrackPoint.fromJson(p as List)],
        photos: [for (final p in j['photos'] as List) PhotoMoment.fromJson(p as Map<String, dynamic>)],
        story: StoryOptions.fromJson(j['story'] as Map<String, dynamic>? ?? const {}),
      );
}

/// What the story editor lets the user tune; saved with the activity.
class StoryOptions {
  StoryOptions({this.photoSeconds = 3, this.speed = 1, this.zoom = 1, this.badges = true});
  double photoSeconds; // how long each photo stays on screen
  double speed; // flight along the route; 1 is the automatic pace
  double zoom; // camera distance; below 1 is closer
  bool badges; // highest point and top speed

  Map<String, dynamic> toJson() => {'photoSeconds': photoSeconds, 'speed': speed, 'zoom': zoom, 'badges': badges};
  factory StoryOptions.fromJson(Map<String, dynamic> j) => StoryOptions(
        photoSeconds: (j['photoSeconds'] as num?)?.toDouble() ?? 3,
        speed: (j['speed'] as num?)?.toDouble() ?? 1,
        zoom: (j['zoom'] as num?)?.toDouble() ?? 1,
        badges: j['badges'] as bool? ?? true,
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

    // Elevation gain with a 3 m hysteresis to ignore GPS altitude noise. Between the days of a trip nothing
    // counts: not the climb to where the next day starts, and not the night.
    var gain = 0.0, ref = pts.first.alt, maxAlt = pts.first.alt, maxAltIndex = 0;
    var span = pts.last.t.difference(pts.first.t);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i].alt;
      if (pts[i].dayStart) {
        ref = a;
        span -= pts[i].t.difference(pts[i - 1].t);
      } else if (a > ref + 3) {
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
    cum[i] = cum[i - 1] + (pts[i].dayStart ? 0 : haversine(pts[i - 1].lat, pts[i - 1].lng, pts[i].lat, pts[i].lng));
  }
  return cum;
}

/// The days of a trip, each with its own points. An ordinary activity is one day.
List<List<TrackPoint>> splitDays(List<TrackPoint> pts) {
  final days = <List<TrackPoint>>[];
  for (final p in pts) {
    if (days.isEmpty || p.dayStart) days.add([]);
    days.last.add(p);
  }
  return days;
}

/// Which day of a trip that began at [start] the time [t] falls on, by the calendar; the first day is 1.
int dayOf(DateTime start, DateTime t) {
  DateTime date(DateTime x) => DateTime(x.year, x.month, x.day);
  // Hours, rounded: a day with a daylight-saving change is an hour longer or shorter.
  return (date(t).difference(date(start)).inHours / 24).round() + 1;
}

/// Several activities as one trip, to be told as one story: their points and photos end to end in time order,
/// each later one's first point marked [TrackPoint.dayStart]. The activities themselves stay as they are.
Activity joinDays(List<Activity> days, String id) {
  final d = [...days]..sort((a, b) => a.start.compareTo(b.start));
  for (var i = 1; i < d.length; i++) {
    // Photos find their place on the route by their time, so time has to run forwards along it.
    if (d[i].start.isBefore(d[i - 1].points.last.t)) throw const FormatException('시간이 겹치는 활동은 합칠 수 없어요.');
  }
  return Activity(
    id: id,
    title: '${dayOf(d.first.start, d.last.points.last.t)}일 여행',
    type: d.first.type,
    movingSeconds: d.fold<int>(0, (s, a) => s + a.stats.moving.inSeconds),
    points: [
      for (final (i, a) in d.indexed)
        for (final (j, p) in a.points.indexed) j == 0 ? TrackPoint(p.lat, p.lng, p.alt, p.t, i > 0) : p,
    ],
    photos: [for (final a in d) ...a.photos],
  );
}

/// A polyline you can sample by distance (used by the 3D replay and charts).
class RoutePath {
  RoutePath(this.pts) : cum = cumulativeDistance(pts);
  final List<TrackPoint> pts;
  final List<double> cum;
  double get length => cum.last;

  /// Interpolated point at distance [d]; [index] is the segment start (pts[index]..pts[index+1]) and [f] how
  /// far along that segment the point is (0..1).
  ({double lat, double lng, double alt, DateTime t, int index, double f}) at(double d) {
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
      f: f,
    );
  }

  /// Distance along the route at time [t]; before the start it is 0, after the end the whole length.
  double distanceAt(DateTime t) {
    final i = pts.indexWhere((p) => !p.t.isBefore(t));
    if (i <= 0) return i == 0 ? 0 : length;
    final a = pts[i - 1], span = pts[i].t.difference(a.t).inMilliseconds;
    return cum[i - 1] + (cum[i] - cum[i - 1]) * t.difference(a.t).inMilliseconds / span; // span > 0: a is before t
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

/// Keeps roughly [maxPoints] points, evenly spaced by distance, always keeping first and last (of every day,
/// for a trip).
List<TrackPoint> downsample(List<TrackPoint> pts, int maxPoints) {
  if (pts.length <= maxPoints) return pts;
  final cum = cumulativeDistance(pts);
  final step = cum.last / maxPoints;
  final out = <TrackPoint>[pts.first];
  var next = step;
  for (var i = 1; i < pts.length - 1; i++) {
    if (cum[i] >= next || pts[i].dayStart || pts[i + 1].dayStart) {
      out.add(pts[i]);
      next = cum[i] + step;
    }
  }
  out.add(pts.last);
  return out;
}

/// Takes GPS jumps out of a route: every point moves to the median position (latitude and longitude apart) of
/// the [radius] points either side of it. A few fixes thrown far off drop back into line, where an average
/// would only spread the jump out. A turn stays where it is; the tip of a U-turn is clipped by about half of
/// [radius] points. Towards the ends the window shrinks, so the start and the finish stay where they are.
List<TrackPoint> despike(List<TrackPoint> pts, int radius) {
  double median(Iterable<double> values) {
    final v = values.toList()..sort();
    return v[v.length ~/ 2];
  }

  return [
    for (final (i, p) in pts.indexed)
      () {
        final r = math.min(radius, math.min(i, pts.length - 1 - i)), near = pts.sublist(i - r, i + r + 1);
        return TrackPoint(median(near.map((q) => q.lat)), median(near.map((q) => q.lng)), p.alt, p.t, p.dayStart);
      }(),
  ];
}

/// Takes the GPS wobble out of a route: every point moves to the average position of the run of points around
/// it that stay within [metres] of it, the nearer ones counting for more. Within [metres] as the crow flies,
/// not along the route: the knot of points a standstill leaves is hundreds of metres of route in one small
/// place, and this folds all of it into that place. Towards the ends the reach shrinks, so the start and the
/// finish stay where they are.
List<TrackPoint> smoothRoute(List<TrackPoint> pts, double metres) {
  final cum = cumulativeDistance(pts);
  return [
    for (final (i, p) in pts.indexed)
      () {
        final reach = math.min(metres, math.min(cum[i], cum.last - cum[i]));
        var lat = p.lat, lng = p.lng, sum = 1.0;
        // ponytail: a standstill of n points costs n² here (an hour of restless fixes: a second or two).
        // Thin the knot out first if longer ones turn up.
        for (final step in const [-1, 1]) {
          for (var k = i + step; k >= 0 && k < pts.length; k += step) {
            // Fading to nothing at the edge of the reach: a point coming into it or leaving it doesn't tug.
            final w = 1 - haversine(p.lat, p.lng, pts[k].lat, pts[k].lng) / reach;
            if (!(w > 0)) break; // out of reach (or no reach at all: the ends)
            lat += pts[k].lat * w;
            lng += pts[k].lng * w;
            sum += w;
          }
        }
        return TrackPoint(lat / sum, lng / sum, p.alt, p.t, p.dayStart);
      }(),
  ];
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
        }(), pts[i].t, pts[i].dayStart),
    ];

// ---------- photos ----------

/// Index of the route point where a photo belongs, or null when its metadata can't tell (the user places it
/// then). The position decides. The capture time only picks between passes when the route goes through the
/// same place twice (out and back), and stands in when there is no position on this route.
int? placePhoto(List<TrackPoint> pts, {double? lat, double? lng, DateTime? t}) {
  final timed = t != null && !t.isBefore(pts.first.t) && !t.isAfter(pts.last.t);
  if (lat != null && lng != null) {
    final off = [for (final p in pts) haversine(lat, lng, p.lat, p.lng)];
    final closest = off.reduce(math.min);
    if (closest <= 300) {
      // Every point about as close as the closest one is a candidate.
      int? best;
      for (var i = 0; i < pts.length; i++) {
        if (off[i] > closest + 30) continue;
        final better = best == null ||
            (timed
                ? pts[i].t.difference(t).abs() < pts[best].t.difference(t).abs()
                : off[i] < off[best]);
        if (better) best = i;
      }
      return best;
    }
  }
  return timed ? pts.indexWhere((p) => !p.t.isBefore(t)) : null;
}

/// EXIF writes "2026:11:05 07:30:00", without a time zone: read as this phone's local time.
DateTime? parseExifTime(String? s) =>
    s == null ? null : DateTime.tryParse(s.replaceFirst(':', '-').replaceFirst(':', '-'));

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

/// Monday 00:00 of the week [t] is in.
DateTime weekStart(DateTime t) => DateTime(t.year, t.month, t.day - (t.weekday - 1));

/// Distance per week over the last [weeks] weeks, oldest first; the last entry is the week [now] is in.
List<double> weeklyDistance(Iterable<Activity> items, DateTime now, {int weeks = 8}) {
  final out = List.filled(weeks, 0.0), start = weekStart(now);
  for (final a in items) {
    // Hours, rounded: a week with a daylight-saving change is an hour longer or shorter.
    final i = weeks - 1 - (start.difference(weekStart(a.start)).inHours / 168).round();
    if (i >= 0 && i < weeks) out[i] += a.stats.distance;
  }
  return out;
}
