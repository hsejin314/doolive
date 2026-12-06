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
    expect(path.distanceAt(mid.t), closeTo(15, 0.01));
    expect(path.distanceAt(_t0.subtract(const Duration(hours: 1))), 0);
    expect(path.distanceAt(_t0.add(const Duration(hours: 1))), closeTo(20, 0.01));
  });

  test('placePhoto: position first, time picks the pass, else time alone, else nobody knows', () {
    // 100 m north and back again: points 0..10 go out, 11..20 come back over the same ground.
    final out = line(List.filled(11, 0));
    final pts = [
      ...out,
      for (var i = 1; i <= 10; i++) TrackPoint(out[10 - i].lat, 127.0, 0, _t0.add(Duration(seconds: (10 + i) * 5))),
    ];
    final spot = out[3]; // passed at point 3 and again at point 17
    expect(placePhoto(pts, lat: spot.lat, lng: spot.lng), 3);
    expect(placePhoto(pts, lat: spot.lat, lng: spot.lng, t: pts[17].t), 17);
    expect(placePhoto(pts, lat: spot.lat, lng: spot.lng, t: DateTime(2020)), 3); // clock is off: position only
    expect(placePhoto(pts, t: pts[12].t.subtract(const Duration(seconds: 1))), 12);
    expect(placePhoto(pts, lat: 35, lng: 129, t: pts[5].t), 5); // taken elsewhere, during the activity
    expect(placePhoto(pts, lat: 35, lng: 129, t: DateTime(2020)), null);
    expect(placePhoto(pts), null);
  });

  test('parseExifTime reads EXIF dates as local time', () {
    expect(parseExifTime('2026:11:05 07:30:09'), DateTime(2026, 11, 5, 7, 30, 9));
    expect(parseExifTime('not a date'), null);
    expect(parseExifTime(null), null);
  });

  test('downsample keeps endpoints and roughly the requested count', () {
    final pts = line(List.filled(1000, 0));
    final d = downsample(pts, 100);
    expect(d.first, pts.first);
    expect(d.last, pts.last);
    expect(d.length, inInclusiveRange(95, 102));
  });

  test('smoothRoute calms GPS wobble, keeps both ends and barely cuts a corner', () {
    // 400 m north with every point 4 m off to one side or the other, the way a noisy track zigzags.
    final noisy = [
      for (final (i, p) in line(List.filled(81, 0), stepM: 5).indexed)
        TrackPoint(p.lat, p.lng + (i == 0 || i == 80 ? 0 : (i.isEven ? 4 : -4) / 88200), 0, p.t),
    ];
    final calm = smoothRoute(smoothRoute(noisy, 20), 20);
    double off(TrackPoint p) => haversine(p.lat, 127, p.lat, p.lng); // metres sideways
    // Towards an end the reach shrinks, so more is left there; the point next to an end has nothing in reach.
    expect(calm.sublist(8, 73).map(off).reduce((a, b) => a > b ? a : b), lessThan(0.5));
    expect(calm.sublist(2, 79).map(off).reduce((a, b) => a > b ? a : b), lessThan(1.5));
    expect(RoutePath(noisy).length, greaterThan(600));
    expect(RoutePath(calm).length, closeTo(400, 5));
    expect([calm.first.lat, calm.first.lng, calm.last.lat, calm.last.lng],
        [noisy.first.lat, noisy.first.lng, noisy.last.lat, noisy.last.lng]);
    expect(calm[40].t, noisy[40].t);

    // A clean right-angle turn: 200 m north, then 200 m east.
    final north = line(List.filled(41, 0), stepM: 5);
    final turn = [
      ...north,
      for (var i = 1; i <= 40; i++) TrackPoint(north.last.lat, 127 + i * 5 / 88200, 0, north.last.t),
    ];
    final cut = smoothRoute(smoothRoute(turn, 20), 20)[40];
    expect(haversine(cut.lat, cut.lng, turn[40].lat, turn[40].lng), lessThan(12));
  });

  test('smoothRoute folds the knot a standstill leaves into one place', () {
    // 200 m north, sixty restless fixes within a few metres of where it stopped, 200 m north again.
    final north = line(List.filled(81, 0), stepM: 5);
    final knot = [
      ...north.sublist(0, 41),
      for (var i = 0; i < 60; i++)
        TrackPoint(north[40].lat + (i % 3 - 1) * 4 / 111195, 127 + (i % 4 - 1.5) * 4 / 88200, 0, north[40].t),
      ...north.sublist(41),
    ];
    expect(RoutePath(knot).length, greaterThan(700));
    expect(RoutePath(smoothRoute(smoothRoute(knot, 20), 20)).length, closeTo(400, 10));
  });

  test('despike drops thrown-off fixes back into line and leaves a turn alone', () {
    // 400 m north, then 200 m east; on the way north three fixes in a row land 40 m off to the side.
    final north = line(List.filled(81, 0), stepM: 5);
    final route = [
      for (final (i, p) in north.indexed) TrackPoint(p.lat, p.lng + (i >= 30 && i < 33 ? 40 / 88200 : 0), 0, p.t),
      for (var i = 1; i <= 40; i++) TrackPoint(north.last.lat, 127 + i * 5 / 88200, 0, north.last.t),
    ];
    final clean = despike(route, 5);
    expect(clean.sublist(0, 81).every((p) => p.lng == 127), true);
    expect([for (final i in [29, 31, 78, 80, 82, 120]) clean[i].lat], [for (final i in [29, 31, 78, 80, 82, 120]) route[i].lat]);
    expect([for (final i in [78, 80, 82, 120]) clean[i].lng], [for (final i in [78, 80, 82, 120]) route[i].lng]);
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
    )..story.speed = 2;
    final b = Activity.fromJson(a.toJson());
    expect(b.story.speed, 2);
    expect(b.story.photoSeconds, 3);
    expect(Activity.fromJson(a.toJson()..remove('story')).story.badges, true); // saved before the editor existed
    expect(b.title, a.title);
    expect(b.type, ActivityType.hiking);
    expect(b.points.length, 3);
    expect(b.points.last.t, a.points.last.t);
    expect(b.photos.single.path, '/x.jpg');
    expect(b.stats.distance, closeTo(a.stats.distance, 1e-6));
  });

  test('joinDays: days end to end as one trip, with nothing counted between them', () {
    // Each day: 20 m north in 10 s, climbing 20 m. Day [n] is n days later, half a degree further north and
    // 500 m higher up.
    Activity day(int n) => Activity(id: '$n', title: '', type: ActivityType.hiking, movingSeconds: 10, points: [
          for (final p in line([n * 500, n * 500 + 10, n * 500 + 20]))
            TrackPoint(p.lat + n * 0.5, p.lng, p.alt, p.t.add(Duration(days: n))),
        ], photos: [PhotoMoment('/$n.jpg', 0, 0, _t0.add(Duration(days: n, seconds: 5)))]);

    final trip = joinDays([day(1), day(0)], 't'); // in any order
    expect([for (final p in trip.points) p.dayStart], [false, false, false, true, false, false]);
    expect(trip.title, '2일 여행');
    expect(trip.kind, '하이킹 · 2일');
    expect([for (final p in trip.photos) p.path], ['/0.jpg', '/1.jpg']);
    expect(trip.dayDistances, [closeTo(20, 0.1), closeTo(20, 0.1)]);
    expect(trip.stats.distance, closeTo(40, 0.2)); // not the 55 km in between
    expect(trip.stats.gain, closeTo(40, 0.01)); // nor the 500 m
    expect(trip.stats.duration, const Duration(seconds: 20)); // nor the night
    expect(trip.stats.moving, const Duration(seconds: 20));
    expect(Activity.fromJson(trip.toJson()).dayDistances.length, 2);
    expect(day(0).isTrip, false);

    // The route jumps from the end of one day to the start of the next.
    final path = RoutePath(trip.points);
    expect(path.at(path.cum[2] - 0.1).lat, closeTo(trip.points[2].lat, 1e-5));
    expect(path.at(path.cum[2]).lat, trip.points[3].lat);
    expect(path.distanceAt(_t0.add(const Duration(hours: 12))), closeTo(20, 0.1)); // a photo of the evening
    // Every day keeps both its ends, and smoothing keeps the days apart.
    expect([for (final p in downsample(trip.points, 1)) trip.points.indexOf(p)], [0, 2, 3, 5]);
    expect([for (final d in splitDays(smoothRoute(despike(trip.points, 5), 20))) d.length], [3, 3]);

    expect(() => joinDays([day(0), day(0)], 't'), throwsFormatException); // the same hours twice
  });

  test('autoTitle uses time of day', () {
    expect(autoTitle(DateTime(2026, 1, 1, 7), ActivityType.hiking), '아침 하이킹');
    expect(autoTitle(DateTime(2026, 1, 1, 19), ActivityType.cycling), '저녁 자전거');
  });

  test('weeklyDistance puts activities into Monday-based weeks, oldest first', () {
    Activity on(DateTime day) => Activity(id: '$day', title: '', type: ActivityType.hiking, points: [
          TrackPoint(37.5, 127.0, 0, day),
          TrackPoint(37.5 + 100 / 111195, 127.0, 0, day.add(const Duration(minutes: 1))),
        ]);
    final now = DateTime(2026, 11, 11, 9); // Wednesday
    expect(weekStart(now), DateTime(2026, 11, 9));
    final weeks = weeklyDistance(
        [on(DateTime(2026, 11, 9)), on(now), on(DateTime(2026, 11, 8, 23)), on(DateTime(2026, 1, 1))], now, weeks: 3);
    expect(weeks[0], 0);
    expect(weeks[1], closeTo(100, 1)); // Sunday night belongs to last week
    expect(weeks[2], closeTo(200, 1));
  });
}
