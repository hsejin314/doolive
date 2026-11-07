import 'package:doolive/models.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime(2026, 11, 5, 7);

/// Straight line north, one point every [secs] seconds, [stepM] metres apart, with given altitudes.
List<TrackPoint> line(List<double> alts, {double stepM = 10, int secs = 5}) => [
      for (var i = 0; i < alts.length; i++)
        TrackPoint(37.5 + i * stepM / 111195, 127.0, alts[i], _t0.add(Duration(seconds: i * secs))),
    ];

void main() {
  test('haversine: 1 degree of latitude is about 111 km', () {
    expect(haversine(37, 127, 38, 127), closeTo(111195, 50));
  });

  test('bearing: north, east, south', () {
    expect(bearing(37, 127, 38, 127), closeTo(0, 0.01));
    expect(bearing(0, 0, 0, 1), closeTo(90, 0.01));
    expect(bearing(38, 127, 37, 127), closeTo(180, 0.01));
  });

  test('stats: distance, gain with 3 m hysteresis, moving time, max speed', () {
    // 2 m wiggles are noise; the +10 / +5 steps are real climbs.
    final pts = line([100, 102, 100, 110, 108, 110, 115, 115, 115, 115, 115]);
    final s = Stats.of(pts, null);
    expect(s.distance, closeTo(100, 0.5));
    expect(s.gain, closeTo(15, 0.01));
    expect(s.maxAlt, 115);
    expect(s.duration, const Duration(seconds: 50));
    expect(s.moving, const Duration(seconds: 50)); // 2 m/s everywhere
    expect(s.maxSpeed, closeTo(2, 0.05));
    expect(s.avgSpeed, closeTo(2, 0.05));
    // Recorder time wins over the estimate, and total time is never shorter than moving time.
    expect(Stats.of(pts, 40).moving, const Duration(seconds: 40));
    expect(Stats.of(pts, 70).duration, const Duration(seconds: 70));
  });

  test('stats: standing still is not moving time', () {
    final pts = [...line([0, 0, 0]), ...line([0, 0, 0], stepM: 0).map((p) => TrackPoint(
        p.lat + 20 / 111195, p.lng, p.alt, p.t.add(const Duration(seconds: 15))))];
    expect(Stats.of(pts, null).moving, const Duration(seconds: 10));
  });

  test('RoutePath.at interpolates position, time and segment index', () {
    final path = RoutePath(line([0, 10, 20])); // 0 m, 10 m, 20 m
    final mid = path.at(15);
    expect(mid.index, 1);
    expect(mid.alt, closeTo(15, 0.1));
    expect(mid.t, _t0.add(const Duration(milliseconds: 7500)));
    expect(path.at(-5).index, 0); // clamped
    expect(path.at(999).alt, closeTo(20, 0.01));
    expect(path.nearest(path.pts[2].lat, 127.0001), 2);
  });

  test('downsample keeps endpoints and roughly the requested count', () {
    final pts = line(List.filled(1000, 0));
    final d = downsample(pts, 100);
    expect(d.first, pts.first);
    expect(d.last, pts.last);
    expect(d.length, inInclusiveRange(95, 102));
  });

  test('parseGpx reads name, ele, time and skips points without time', () {
    const gpx = '''<?xml version="1.0"?>
<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
  <trk><name>북한산 산행</name><trkseg>
    <trkpt lat="37.6584" lon="126.9800"><ele>120.5</ele><time>2026-10-01T00:00:00Z</time></trkpt>
    <trkpt lat="37.6590" lon="126.9810"><ele>130</ele><time>2026-10-01T00:00:10Z</time></trkpt>
    <trkpt lat="37.6600" lon="126.9820"><ele>140</ele></trkpt>
  </trkseg></trk>
</gpx>''';
    final r = parseGpx(gpx);
    expect(r.name, '북한산 산행');
    expect(r.points.length, 2);
    expect(r.points.first.alt, 120.5);
    expect(r.points.last.t.difference(r.points.first.t), const Duration(seconds: 10));
  });

  test('parseGpx rejects files without timed points', () {
    expect(() => parseGpx('<gpx><trk><trkseg><trkpt lat="1" lon="2"/></trkseg></trk></gpx>'),
        throwsFormatException);
  });

  test('activity JSON round trip', () {
    final a = Activity(
      id: '1',
      title: '아침 하이킹',
      type: ActivityType.hiking,
      points: line([1, 2, 3]),
      photos: [PhotoMoment('/x.jpg', 37.5, 127, _t0)],
      movingSeconds: 9,
    );
    final b = Activity.fromJson(a.toJson());
    expect(b.title, a.title);
    expect(b.type, ActivityType.hiking);
    expect(b.points.length, 3);
    expect(b.points.last.t, a.points.last.t);
    expect(b.photos.single.path, '/x.jpg');
    expect(b.stats.distance, closeTo(a.stats.distance, 1e-6));
  });

  test('autoTitle uses time of day', () {
    expect(autoTitle(DateTime(2026, 1, 1, 7), ActivityType.hiking), '아침 하이킹');
    expect(autoTitle(DateTime(2026, 1, 1, 19), ActivityType.cycling), '저녁 자전거');
  });
}
