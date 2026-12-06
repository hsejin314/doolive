import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'story_map.dart';
import 'widgets.dart';

/// A point the story reacts to: photos (the flight stops, closes in and shows them full screen) or a
/// highlight pill.
class _Moment {
  _Moment(this.dist, this.marker, {List<String>? photos, this.text, this.icon, this.hop}) : photos = photos ?? [];
  final double dist; // metres along the story's path
  final String marker;
  final List<String> photos;
  final String? text;
  final IconData? icon;
  final int? hop; // a later day of a trip starts here, at this point of the path: the story flies over to it
}

enum _Phase { loading, intro, run, hop, outro, end, done }

// Story timings in ms. Opening: the whole route under the title, then the dive to the start. A photo stop:
// close in on the dot, show the photo (the editor says how long), let it close, pull back out. The next day of
// a trip: its card comes up over where the day before ended, then the flight to where it starts. Closing: back
// out over the whole route with a slow turn, then the end card.
const _overviewMs = 4000, _diveMs = 4300, _closingMs = 12000, _endCardMs = 2500;
const _zoomInMs = 1200.0, _closeMs = 500.0, _zoomOutMs = 900.0;
const _dayCardMs = 900, _hopMs = 3300;

// The story doesn't follow the points as recorded: GPS trouble in them would shake the dot and, with it, the
// whole picture. Jumps come out first (despike: up to this many fixes in a row thrown off the line drop back
// into it), then the wobble (smoothRoute, two passes of this many metres, which cut a sharp corner by some
// 10 m; that doesn't show from the story's height).
const _jumpFixes = 5, _calmMetres = 20.0;

// What is left after that (a jump of more fixes can't be told from a detour) must not move the picture, so the
// camera doesn't look at the dot. It looks at a point that glides along a far calmer copy of the route: the
// same points, each averaged over what lies within this share of the camera's distance. It sweeps through a
// corner where the dot turns it, and the dot stays within about a twentieth of the screen of the middle.
const _glideShare = 0.15;

/// Seconds the flight along the route takes at speed 1, given the metres of each of its days: every day of a trip
/// gets the time it would have as a story of its own.
double _flightSeconds(Iterable<double> days) =>
    days.fold<double>(0, (s, m) => s + (18 + m / 1000 * 4).clamp(20, 60));

/// 3D flyover story of an activity over terrain (MapLibre, see [StoryMap]), shot in landscape so it
/// makes a wide video. Dart owns the timeline; the map follows it. The activity's
/// [StoryOptions] (set in the editor) say how fast, how close and how long on each photo.
class ReplayPage extends StatefulWidget {
  const ReplayPage({super.key, required this.activity, this.record = false});
  final Activity activity;
  final bool record; // make the video straight away and leave, instead of playing

  /// Roughly how long the story of [a] runs with its current options.
  static Duration lengthOf(Activity a) => Duration(
      milliseconds: (_overviewMs + _diveMs + _closingMs + _endCardMs +
              (a.dayDistances.length - 1) * (_dayCardMs + _hopMs) +
              _flightSeconds(a.dayDistances) / a.story.speed * 1000 +
              a.photos.length * (_zoomInMs + a.story.photoSeconds * 1000 + _closeMs + _zoomOutMs))
          .round());

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> with SingleTickerProviderStateMixin {
  static const _tilt = 62.0;
  static const _recorder = MethodChannel('doolive/recorder');

  Activity get a => widget.activity;
  // Each day of a trip by itself: one day isn't smoothed into the next, and a long trip keeps its detail.
  late final RoutePath path = RoutePath([
    for (final day in splitDays(a.points))
      ...smoothAltitude(
          downsample(smoothRoute(smoothRoute(despike(day, _jumpFixes), _calmMetres), _calmMetres), 400), 4),
  ]);
  late final List<TrackPoint> _glide = smoothRoute(path.pts, _range * _glideShare); // point for point with path
  // Where along the path the later days of a trip start.
  late final List<double> _dayStarts = [
    for (final (i, p) in path.pts.indexed) if (p.dayStart) path.cum[i],
  ];
  // The smoothed path is shorter than the distance recorded; the counter still has to end on that number.
  late final double _counted = path.length > 0 ? a.stats.distance / path.length : 1;
  late final double _photoMs = a.story.photoSeconds * 1000;
  late final double _runSeconds =
      _flightSeconds([for (final day in splitDays(path.pts)) cumulativeDistance(day).last]) / a.story.speed;
  late final double _range = (path.length * 0.12).clamp(900, 3000) * a.story.zoom;
  late final double _look = (path.length * 0.04).clamp(80, 600).toDouble();
  late final List<_Moment> _moments = _buildMoments();
  late final ({double lat, double lng, double range}) _overview = _wholeRoute();
  late final List<List<double>> _pathArgs = [for (final p in path.pts) [p.lat, p.lng, p.dayStart ? 1 : 0]];

  MapCommand? _send;
  late final Ticker _ticker = createTicker(_tick);
  _Phase _phase = _Phase.loading;
  String? _error;
  bool _playing = true, _title = false, _recording = false;
  int _gen = 0; // bumped on every (re)start so stale async steps bail out
  double _d = 0; // metres along the route
  double _heading = 0;
  double _stopMs = -1; // time into the current photo stop; negative while flying
  double _drawn = 0; // where the distance and the chart were last redrawn
  double _pillLeft = 0; // seconds
  Duration _last = Duration.zero;
  int _next = 0; // next moment index
  _Moment? _shown, _pill, _day;

  List<_Moment> _buildMoments() {
    final m = <_Moment>[];
    // By time, not by position: an out-and-back route passes the same spot twice.
    final photos = [for (final p in a.photos) (d: path.distanceAt(p.t), p: p)]
      ..sort((x, y) => x.d.compareTo(y.d));
    for (final x in photos) {
      // Two shots from almost the same spot share one screen, side by side.
      if (m.isNotEmpty && m.last.photos.length == 1 && x.d - m.last.dist < math.max(30, path.length * 0.01)) {
        m.last.photos.add(x.p.path);
      } else {
        m.add(_Moment(x.d, '📷', photos: [x.p.path]));
      }
    }
    // A trip says which day it is: the first in passing, the later ones with a stop and a flight ([_hop]).
    if (a.isTrip) {
      for (final (i, p) in path.pts.indexed) {
        if (i > 0 && !p.dayStart) continue;
        final day = '${dayOf(a.start, p.t)}일차';
        m.add(_Moment(path.cum[i], '🚩 $day',
            text: '$day · ${p.t.month}월 ${p.t.day}일', icon: Icons.flag_rounded, hop: i > 0 ? i : null));
      }
    }
    final s = a.stats;
    if (a.story.badges && (a.type == ActivityType.cycling || a.type == ActivityType.other) && s.maxSpeed > 0) {
      final p = a.points[s.maxSpeedIndex];
      m.add(_Moment(path.cum[path.nearest(p.lat, p.lng)], '🚀 ${fmtSpeed(s.maxSpeed)}',
          text: '최고 속도 ${fmtSpeed(s.maxSpeed)}', icon: Icons.speed));
    }
    if (a.story.badges && s.gain > 20) {
      final p = a.points[s.maxAltIndex];
      m.add(_Moment(path.cum[path.nearest(p.lat, p.lng)], '⛰ ${s.maxAlt.round()} m',
          text: '최고 지점 ${s.maxAlt.round()} m', icon: Icons.terrain));
    }
    // In the order the story meets them; a day starts before a photo taken where it starts.
    return m..sort((x, y) => x.dist != y.dist ? x.dist.compareTo(y.dist) : (y.hop ?? 0).compareTo(x.hop ?? 0));
  }

  ({double lat, double lng, double range}) _wholeRoute() {
    var s = path.pts.first.lat, n = s, w = path.pts.first.lng, e = w;
    for (final p in path.pts) {
      s = math.min(s, p.lat);
      n = math.max(n, p.lat);
      w = math.min(w, p.lng);
      e = math.max(e, p.lng);
    }
    return (lat: (s + n) / 2, lng: (w + e) / 2, range: math.max(haversine(s, w, n, e) * 1.6, 800.0));
  }

  /// Where the camera looks when the dot is [d] metres along the route (see [_glideShare]).
  ({double lat, double lng}) _eye(double d) {
    final p = path.at(d), a = _glide[p.index], b = _glide[math.min(p.index + 1, _glide.length - 1)];
    return (lat: a.lat + (b.lat - a.lat) * p.f, lng: a.lng + (b.lng - a.lng) * p.f);
  }

  /// 0 while flying, 1 when closed in on a photo spot.
  double get _zoom {
    if (_stopMs < 0) return 0;
    final out = (_stopMs - _zoomInMs - _photoMs - _closeMs) / _zoomOutMs;
    return Curves.easeInOutCubic.transform((_stopMs < _zoomInMs ? _stopMs / _zoomInMs : 1 - out).clamp(0.0, 1.0));
  }

  // Without a network the map style never loads, and nothing else reports it.
  late final Timer _loadTimeout = Timer(const Duration(seconds: 25), () {
    if (_phase == _Phase.loading && _error == null) _fail('지도가 25초 넘게 준비되지 않았어요. 인터넷 연결을 확인하세요.');
  });

  /// The map can't be shown. A video being made is given up: its progress screen would hide the message.
  void _fail(String message) {
    if (!mounted) return;
    if (_recording) {
      _recording = false;
      _recorder.invokeMethod('stop', {'keep': false});
    }
    setState(() => _error = message);
  }

  Future<void>? _setup; // getting the phone ready to make the video; null when the story is only played

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _loadTimeout; // start the timer
    _ticker; // made now: dispose() can't make it, and a story closed during its opening would get there first
    if (widget.record) _setup = _record();
  }

  @override
  void dispose() {
    if (_recording) _recorder.invokeMethod('stop', {'keep': false});
    _loadTimeout.cancel();
    _ticker.dispose();
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _ready(MapCommand send) async {
    _send = send;
    _loadTimeout.cancel();
    if (_error != null) setState(() => _error = null); // slow, not gone: it made it after the timeout said otherwise
    // On the story's path, which the smoothing has moved a little from where the points were recorded.
    _call('addMarkers', [
      for (final (m, p) in _moments.map((m) => (m, path.at(m.dist)))) {'lat': p.lat, 'lng': p.lng, 'label': m.marker},
    ]);
    await _setup;
    if (!mounted) return;
    _start();
    if (!_recording) return;
    // Write frames only once the map has been put at the story's opening.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (mounted && _recording) await _recorder.invokeMethod('go');
  }

  /// Completes when the map has taken the command. A page busy loading tiles takes it late, so the story's
  /// set pieces await it: counted from the send, a late fly would eat into the time its shot is held.
  /// Not for ever, though: a map that has stopped answering must not keep the story, or a recording, from ending.
  Future<void>? _call(String method, [Object? args]) =>
      _send?.call(method, args).timeout(const Duration(seconds: 5), onTimeout: () {});

  Future<bool> _wait(int gen, int ms) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    return mounted && gen == _gen;
  }

  Future<void> _start() async {
    final gen = ++_gen;
    _d = _drawn = _pillLeft = 0;
    _next = 0;
    _stopMs = -1;
    final o = _overview, p0 = path.at(0), p1 = _eye(_look);
    _heading = bearing(p0.lat, p0.lng, p1.lat, p1.lng);
    setState(() {
      _phase = _Phase.intro;
      _shown = _pill = _day = null;
      _playing = _title = true;
    });
    _call('reset');
    _call('markers', false); // they'd only clutter the two shots of the whole route
    // Opening shot: the whole route from high up under the title, then dive to the start.
    await _call('flyTo', {
      'lat': o.lat, 'lng': o.lng,
      'heading': _heading, 'tilt': 45.0, 'range': o.range, 'durationMs': 2000,
    });
    if (!await _wait(gen, _overviewMs)) return;
    setState(() => _title = false);
    _call('markers', true);
    await _call('flyTo', {
      'lat': p0.lat, 'lng': p0.lng,
      'heading': _heading, 'tilt': _tilt, 'range': _range, 'durationMs': 4000,
    });
    if (!await _wait(gen, _diveMs)) return;
    _last = Duration.zero;
    setState(() => _phase = _Phase.run);
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 0.0 : (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (_phase != _Phase.run || !_playing) return;

    if (_pill != null && (_pillLeft -= dt) <= 0) setState(() => _pill = null);

    if (_stopMs >= 0) {
      // Photo stop: the dot waits while the camera closes in, the photo opens out of it, then back.
      _stopMs += dt * 1000;
      final shown = _stopMs >= _zoomInMs && _stopMs < _zoomInMs + _photoMs ? _moments[_next - 1] : null;
      if (shown != _shown) setState(() => _shown = shown);
      if (_stopMs >= _zoomInMs + _photoMs + _closeMs + _zoomOutMs) _stopMs = -1;
      if (shown == null) _sendFrame(); // while the photo covers the map there is nothing to move
      return;
    }

    _d += path.length / _runSeconds * dt;
    while (_next < _moments.length && _d >= _moments[_next].dist) {
      final m = _moments[_next++];
      if (m.hop != null) {
        _d = m.dist - 0.01; // the dot comes to rest on the last point of the day before
        _sendFrame();
        _hop(m);
        return;
      }
      if (m.photos.isEmpty) {
        _pill = m; // highlights don't stop the flight
        _pillLeft = 3;
        continue;
      }
      _d = m.dist;
      _stopMs = 0;
      for (final p in m.photos) {
        precacheImage(_PhotoFrame.image(p), context, onError: (_, _) {}); // decoded by the time the zoom ends
      }
      break;
    }
    if (_stopMs < 0 && _d >= path.length) {
      _d = path.length;
      _sendFrame();
      _outro();
      return;
    }
    _sendFrame();
    // The distance and the chart barely change within a frame, and rebuilding the page costs the map frames.
    if (_d - _drawn > path.length / 300) setState(() => _drawn = _d);
  }

  /// The next day of a trip: its card comes up over where the day before ended, then the camera flies to where
  /// it starts, which may be next door or a train ride away. The route isn't drawn in between.
  Future<void> _hop(_Moment m) async {
    final gen = _gen;
    setState(() {
      _phase = _Phase.hop;
      _day = m;
      _pill = null;
    });
    if (!await _wait(gen, _dayCardMs)) return;
    _d = m.dist;
    final p = path.at(_d), ahead = _eye(_d + _look);
    _heading = bearing(p.lat, p.lng, ahead.lat, ahead.lng);
    await _call('flyTo', {
      'pos': m.hop, // the dot goes ahead, under the card
      'lat': p.lat, 'lng': p.lng,
      'heading': _heading, 'tilt': _tilt, 'range': _range, 'durationMs': _hopMs - 500,
    });
    if (!await _wait(gen, _hopMs)) return;
    _last = Duration.zero;
    setState(() {
      _phase = _Phase.run;
      _day = null;
    });
  }

  void _sendFrame() {
    // The camera turns to where the route goes next, but not towards the next day of a trip.
    final dayEnd = _dayStarts.firstWhere((s) => s > _d, orElse: () => path.length + 1) - 1;
    final p = path.at(_d), eye = _eye(_d), ahead = _eye(math.max(_d, math.min(_d + _look, dayEnd))), zoom = _zoom;
    if (haversine(eye.lat, eye.lng, ahead.lat, ahead.lng) > 1) {
      final target = bearing(eye.lat, eye.lng, ahead.lat, ahead.lng);
      final delta = ((target - _heading + 540) % 360) - 180; // shortest turn
      _heading = (_heading + delta * 0.04 + 360) % 360; // ease, so the camera never snaps
    }
    // Only where the story is now; the map eases its camera, the dot and the line there every frame.
    // Closing in on a photo spot the camera turns to the dot itself: the photo opens from the middle.
    _call('setCamera', {
      'pos': p.index + p.f,
      'lat': eye.lat + (p.lat - eye.lat) * zoom, 'lng': eye.lng + (p.lng - eye.lng) * zoom,
      'heading': _heading, 'tilt': _tilt, 'range': _range * math.pow(0.4, zoom),
    });
  }

  Future<void> _outro() async {
    final gen = _gen;
    setState(() {
      _phase = _Phase.outro;
      _shown = _pill = null;
    });
    final o = _overview;
    _call('markers', false); // nothing over the route in its last, full view
    await _call('flyAround', {
      'lat': o.lat, 'lng': o.lng,
      'heading': _heading, 'tilt': 50.0, 'range': o.range,
      'durationMs': 14000, 'rounds': 0.15,
    });
    if (!await _wait(gen, _closingMs)) return;
    setState(() => _phase = _Phase.end);
    if (!await _wait(gen, _endCardMs)) return;
    if (_recording) await _stopRecording();
    if (mounted) setState(() => _phase = _Phase.done);
  }

  void _togglePlay() {
    if (_phase == _Phase.done) {
      _start();
      return;
    }
    setState(() => _playing = !_playing);
  }

  /// Has the phone make a video of the story: it moves the story off the screen to where the frames are taken and
  /// covers the app with a progress screen (StoryRecorder.kt). Asked before the map exists, so that the map is made
  /// where it will be filmed. Moved there afterwards, it draws nothing for the first second of the video.
  Future<void> _record() async {
    final ok = await _recorder.invokeMethod<bool>('start', ReplayPage.lengthOf(a).inMilliseconds) ?? false;
    if (ok && (!mounted || _error != null)) {
      _recorder.invokeMethod('stop', {'keep': false}); // or the progress screen would stay up for good
    } else if (ok) {
      setState(() => _recording = true); // hides the controls
    } else if (mounted) {
      // The phone wouldn't set up the video. Without a word it looks like a save that saves nothing. Just play.
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이 기기에서는 영상을 만들지 못했어요.')));
    }
  }

  Future<void> _stopRecording() async {
    _recording = false; // from here the video is kept, whatever becomes of this page
    final messenger = ScaffoldMessenger.of(context);
    final where = await _recorder.invokeMethod<String>('stop', {'keep': true});
    messenger.showSnackBar(
        SnackBar(content: Text(where == null ? '영상을 저장하지 못했어요.' : '영상을 저장했어요: $where')));
    if (!mounted || !widget.record) return;
    // Not left to dispose(): that waits for this page's closing animation, which doesn't run while the app is out
    // of sight, and the app would come back lying down.
    SystemChrome.setPreferredOrientations([]);
    Navigator.pop(context); // came only to make the video
  }

  @override
  Widget build(BuildContext context) {
    final s = a.stats;
    final loading = _phase == _Phase.loading;
    final ended = _phase == _Phase.outro || _phase == _Phase.end || _phase == _Phase.done;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        StoryMap(
          path: _pathArgs,
          color: routeColor,
          onReady: _ready,
          onError: _fail,
        ),
        if (loading && _error == null)
          const Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: brand),
              SizedBox(height: 14),
              Text('3D 지도를 준비하고 있어요', style: TextStyle(color: Colors.black54, fontWeight: FontWeight.w700)),
            ]),
          ),
        if (_error != null) _ErrorCard(message: _error!),

        // Opening title over a scrim.
        Positioned.fill(
          child: AnimatedOpacity(
            opacity: _title ? 1 : 0,
            duration: const Duration(milliseconds: 600),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.35, 1],
                    colors: [Colors.transparent, Colors.black87]),
              ),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Padding(padding: const EdgeInsets.fromLTRB(32, 0, 32, 44), child: _TitleCard(activity: a)),
              ),
            ),
          ),
        ),

        // Top-left: distance so far and the elevation profile; the totals once the route is done.
        if (!loading)
          Positioned(
            left: 16,
            top: 16,
            child: _Glass(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 350),
                alignment: Alignment.topLeft,
                curve: Curves.easeOutCubic,
                child: ended
                    ? Row(mainAxisSize: MainAxisSize.min, spacing: 26, children: [
                        _OverlayStat('거리', fmtDistance(s.distance)),
                        _OverlayStat('이동 시간', fmtDuration(s.moving)),
                        _OverlayStat('상승 고도', '${s.gain.round()} m'),
                        _OverlayStat('평균 속도', fmtSpeed(s.avgSpeed)),
                      ])
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 92, child: Text(fmtDistance(_d * _counted), style: _bigWhite)),
                        SizedBox(
                          width: 190,
                          height: 34,
                          child: CustomPaint(
                            painter: ElevationChart(path, progress: _d / path.length, color: routeColor, dark: true),
                          ),
                        ),
                      ]),
              ),
            ),
          ),
        Positioned(
          right: 16,
          top: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            decoration: BoxDecoration(
              color: brand,
              borderRadius: BorderRadius.circular(22),
              boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black26)],
            ),
            child: const Wordmark(size: 20, color: Colors.white),
          ),
        ),

        // Highlight pill; the flight keeps going.
        Positioned(
          left: 16,
          bottom: 16,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: _pill == null ? const SizedBox.shrink() : _Pill(key: ValueKey(_pill), moment: _pill!),
          ),
        ),

        // The next day of a trip, while the story moves over to it.
        Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: _day == null
                ? const SizedBox.shrink()
                : _Glass(
                    key: ValueKey(_day),
                    padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 16),
                    child: Text(_day!.text!,
                        style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900)),
                  ),
          ),
        ),

        // Full-screen photos and the end card open as a circle from the middle of the screen, which is where
        // the camera has the "me" dot once it has closed in on a photo spot.
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 550),
            transitionBuilder: (child, anim) => AnimatedBuilder(
              animation: anim,
              builder: (_, c) => ClipPath(clipper: _CircleReveal(Curves.easeInOutCubic.transform(anim.value)), child: c),
              child: child,
            ),
            child: _phase == _Phase.end
                ? _EndCard(key: const ValueKey('end'), activity: a)
                : _shown != null
                    ? _PhotoFrame(key: ValueKey(_shown), paths: _shown!.photos)
                    : const SizedBox.shrink(),
          ),
        ),

        // Controls; hidden while recording so they stay out of the video.
        if (!_recording)
          Positioned(
            right: 12,
            bottom: 12,
            child: _Glass(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  color: Colors.white,
                  disabledColor: Colors.white38,
                  icon: Icon(_phase == _Phase.done
                      ? Icons.replay_rounded
                      : _playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded),
                  onPressed: _phase == _Phase.run || _phase == _Phase.done ? _togglePlay : null,
                ),
                IconButton(
                  color: Colors.white,
                  disabledColor: Colors.white38,
                  tooltip: '영상으로 저장',
                  icon: const Icon(Icons.videocam_rounded),
                  onPressed: loading ? null : _record,
                ),
                IconButton(
                  color: Colors.white,
                  tooltip: '닫기',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

const _bigWhite = TextStyle(
    color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]);
const _softShadow = [Shadow(blurRadius: 12, color: Colors.black54)];

class _Glass extends StatelessWidget {
  const _Glass(
      {super.key, required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: child,
      );
}

class _OverlayStat extends StatelessWidget {
  const _OverlayStat(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: _bigWhite),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
      ]);
}

class _TitleCard extends StatelessWidget {
  const _TitleCard({required this.activity});
  final Activity activity;

  @override
  Widget build(BuildContext context) {
    final s = activity.stats;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(10, 5, 14, 5),
        decoration: BoxDecoration(color: brand, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(typeIcon(activity.type), color: Colors.white, size: 16),
          const SizedBox(width: 6),
          Text('${activity.kind}  ·  ${fmtDate(activity.start)}',
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
        ]),
      ),
      const SizedBox(height: 10),
      Text(activity.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              color: Colors.white, fontSize: 42, height: 1.15, fontWeight: FontWeight.w900, shadows: _softShadow)),
      const SizedBox(height: 6),
      Text('${fmtDistance(s.distance)}  ·  ${fmtDuration(s.moving)}  ·  ↑ ${s.gain.round()} m',
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700, shadows: _softShadow)),
    ]);
  }
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.moment});
  final _Moment moment;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(30),
          boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black38)],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(radius: 16, backgroundColor: brand, child: Icon(moment.icon, color: Colors.white, size: 18)),
          const SizedBox(width: 8),
          Text(moment.text!, style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w800, fontSize: 15)),
        ]),
      );
}

class _CircleReveal extends CustomClipper<Path> {
  _CircleReveal(this.t);
  final double t;

  @override
  Path getClip(Size size) =>
      Path()..addOval(Rect.fromCircle(center: size.center(Offset.zero), radius: size.longestSide * 0.72 * t));

  @override
  bool shouldReclip(_CircleReveal old) => old.t != t;
}

/// One or two photos filling the frame; each sits on a blurred copy of itself so portrait and
/// landscape shots both fit the wide screen without cropping.
class _PhotoFrame extends StatelessWidget {
  const _PhotoFrame({super.key, required this.paths});
  final List<String> paths;

  static ImageProvider image(String p) => ResizeImage(FileImage(File(p)), width: 1920, policy: ResizeImagePolicy.fit);

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.black,
        child: Row(spacing: 4, children: [for (final p in paths) Expanded(child: _photo(p))]),
      );

  static Widget _photo(String p) => ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: Image(image: image(p), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox()),
          ),
          Image(
            image: image(p),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(Icons.broken_image, color: Colors.white54, size: 48),
          ),
        ]),
      );
}

class _EndCard extends StatelessWidget {
  const _EndCard({super.key, required this.activity});
  final Activity activity;

  @override
  Widget build(BuildContext context) {
    final s = activity.stats;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [brand, Color(0xFF007F51), Color(0xFF00573A)]),
      ),
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Wordmark(size: 128, color: Colors.white),
          const SizedBox(height: 12),
          const Text('Every journey, a beautiful memory.',
              style: TextStyle(color: Colors.white, fontSize: 19, letterSpacing: 0.4)),
          const SizedBox(height: 20),
          Text('${activity.title}  ·  ${fmtDistance(s.distance)}  ·  ${fmtDuration(s.moving)}',
              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xF2202124), borderRadius: BorderRadius.circular(16)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.error_outline, color: Colors.white, size: 40),
              const SizedBox(height: 8),
              const Text('3D 지도를 불러오지 못했어요', style: _bigWhite),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
            ]),
          ),
        ),
      );
}
