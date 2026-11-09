import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'widgets.dart';

/// `--dart-define=FAKE_3D=true` runs the story without a working 3D map (the emulator's Play services
/// can't load it), so the overlays and video recording can still be tested there.
const _fake3d = bool.fromEnvironment('FAKE_3D');

/// A point the story reacts to: photos (shown full screen, the flight pauses) or a highlight pill.
class _Moment {
  _Moment(this.dist, this.lat, this.lng, this.marker, {List<String>? photos, this.text, this.icon})
      : photos = photos ?? [];
  final double dist, lat, lng;
  final String marker;
  final List<String> photos;
  final String? text;
  final IconData? icon;
}

enum _Phase { loading, intro, run, outro, end, done }

/// 3D flyover story of an activity on Google's photorealistic map (native Map3DView), shot in landscape
/// so it can be screen-recorded into a wide video. Dart owns the timeline; native only renders.
class ReplayPage extends StatefulWidget {
  const ReplayPage({super.key, required this.activity});
  final Activity activity;

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> with SingleTickerProviderStateMixin {
  static const _tilt = 62.0;
  static const _recorder = MethodChannel('doolive/recorder');

  Activity get a => widget.activity;
  late final RoutePath path = RoutePath(smoothAltitude(downsample(a.points, 400), 4));
  late final double _runSeconds = (18 + path.length / 1000 * 4).clamp(20, 60).toDouble();
  late final double _range = (path.length * 0.08).clamp(500, 2500).toDouble();
  late final double _look = (path.length * 0.04).clamp(80, 600).toDouble();
  late final List<_Moment> _moments = _buildMoments();
  late final ({double lat, double lng, double range}) _overview = _wholeRoute();

  MethodChannel? _ch;
  late final Ticker _ticker = createTicker(_tick);
  _Phase _phase = _Phase.loading;
  String? _error;
  bool _playing = true, _title = false, _recording = false;
  int _gen = 0; // bumped on every (re)start so stale async steps bail out
  double _d = 0; // metres along the route
  double _heading = 0, _altOffset = 0;
  Duration _last = Duration.zero, _lastPathSend = Duration.zero;
  Duration _holdLeft = Duration.zero, _pillLeft = Duration.zero;
  int _next = 0; // next moment index
  _Moment? _shown, _pill;

  List<_Moment> _buildMoments() {
    final m = <_Moment>[];
    final photos = [for (final p in a.photos) (d: path.cum[path.nearest(p.lat, p.lng)], p: p)]
      ..sort((x, y) => x.d.compareTo(y.d));
    for (final x in photos) {
      // Two shots from almost the same spot share one screen, side by side.
      if (m.isNotEmpty && m.last.photos.length == 1 && x.d - m.last.dist < math.max(30, path.length * 0.01)) {
        m.last.photos.add(x.p.path);
      } else {
        m.add(_Moment(x.d, x.p.lat, x.p.lng, '📷', photos: [x.p.path]));
      }
    }
    final s = a.stats;
    if ((a.type == ActivityType.cycling || a.type == ActivityType.other) && s.maxSpeed > 0) {
      final p = a.points[s.maxSpeedIndex];
      m.add(_Moment(path.cum[path.nearest(p.lat, p.lng)], p.lat, p.lng, '🚀 ${fmtSpeed(s.maxSpeed)}',
          text: '최고 속도 ${fmtSpeed(s.maxSpeed)}', icon: Icons.speed));
    }
    if (s.gain > 20) {
      final p = a.points[s.maxAltIndex];
      m.add(_Moment(path.cum[path.nearest(p.lat, p.lng)], p.lat, p.lng, '⛰ ${s.maxAlt.round()} m',
          text: '최고 지점 ${s.maxAlt.round()} m', icon: Icons.terrain));
    }
    return m..sort((x, y) => x.dist.compareTo(y.dist));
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

  // The SDK reports bad keys via onError, but an outdated Play services just keeps loading forever.
  late final Timer _loadTimeout = Timer(const Duration(seconds: 25), () {
    if (mounted && _phase == _Phase.loading && _error == null) {
      setState(() => _error = '3D 지도가 25초 넘게 준비되지 않았어요. 인터넷 연결과 Google Play 서비스 업데이트를 확인하세요.');
    }
  });

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _loadTimeout; // start the timer
  }

  @override
  void dispose() {
    if (_recording) _recorder.invokeMethod('stop', {'keep': false});
    _loadTimeout.cancel();
    _ticker.dispose();
    _ch?.setMethodCallHandler(null);
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _onCreated(int id) {
    _ch = MethodChannel('doolive/map3d_$id')
      ..setMethodCallHandler((call) async {
        if (_fake3d) return;
        if (call.method == 'ready') {
          _ready();
        } else if (call.method == 'error' && mounted) {
          setState(() => _error = call.arguments as String?);
        }
      });
    if (_fake3d) _ready();
  }

  Future<void> _ready() async {
    await _call('addMarkers', [
      for (final m in _moments) {'lat': m.lat, 'lng': m.lng, 'label': m.marker},
    ]);
    _start();
  }

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _ch?.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      if (!_fake3d) debugPrint('map3d $method: ${e.message}');
      return null;
    }
  }

  Future<bool> _wait(int gen, int ms) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    return mounted && gen == _gen;
  }

  Future<void> _start() async {
    final gen = ++_gen;
    _d = 0;
    _next = 0;
    _holdLeft = _pillLeft = Duration.zero;
    final o = _overview, p0 = path.at(0), p1 = path.at(_look);
    _heading = bearing(p0.lat, p0.lng, p1.lat, p1.lng);
    setState(() {
      _phase = _Phase.intro;
      _shown = _pill = null;
      _playing = _title = true;
    });
    _call('setProgress', {'index': 0, 'lat': p0.lat, 'lng': p0.lng});
    // Opening shot: the whole route from high up under the title, then dive to the start.
    _call('flyTo', {
      'lat': o.lat, 'lng': o.lng, 'alt': 0.0, // relative to ground
      'heading': _heading, 'tilt': 45.0, 'range': o.range, 'durationMs': 1500,
    });
    if (!await _wait(gen, 3000)) return;
    setState(() => _title = false);
    _call('flyTo', {
      'lat': p0.lat, 'lng': p0.lng, 'alt': 0.0,
      'heading': _heading, 'tilt': _tilt, 'range': _range, 'durationMs': 3000,
    });
    if (!await _wait(gen, 3200)) return;
    // GPS altitude is noisy / ellipsoidal; anchor it to the map's ground height at the start.
    final ground = await _call<double>('centerAltitude');
    if (!mounted || gen != _gen) return;
    _altOffset = ground == null ? 0 : ground - p0.alt;
    _last = Duration.zero;
    setState(() => _phase = _Phase.run);
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? Duration.zero : now - _last;
    _last = now;
    if (_phase != _Phase.run || !_playing) return;

    if (_pill != null) {
      _pillLeft -= dt;
      if (_pillLeft <= Duration.zero) setState(() => _pill = null);
    }
    if (_holdLeft > Duration.zero) {
      _holdLeft -= dt;
      if (_holdLeft <= Duration.zero) setState(() => _shown = null);
      return;
    }

    _d += path.length / _runSeconds * dt.inMicroseconds / 1e6;
    while (_next < _moments.length && _d >= _moments[_next].dist) {
      final m = _moments[_next++];
      if (m.photos.isEmpty) {
        _pill = m; // highlights don't stop the flight
        _pillLeft = const Duration(seconds: 3);
        continue;
      }
      _d = m.dist;
      _holdLeft = const Duration(milliseconds: 3200);
      _shown = m;
      break;
    }
    if (_d >= path.length) {
      _d = path.length;
      _sendFrame(now, force: true);
      _outro();
      return;
    }
    _sendFrame(now);
    setState(() {}); // elevation progress
  }

  void _sendFrame(Duration now, {bool force = false}) {
    final p = path.at(_d), ahead = path.at(_d + _look);
    if (haversine(p.lat, p.lng, ahead.lat, ahead.lng) > 1) {
      final target = bearing(p.lat, p.lng, ahead.lat, ahead.lng);
      final delta = ((target - _heading + 540) % 360) - 180; // shortest turn
      _heading = (_heading + delta * 0.04 + 360) % 360; // ease, so the camera never snaps
    }
    _call('setCamera', {
      'lat': p.lat, 'lng': p.lng, 'alt': p.alt + _altOffset,
      'heading': _heading, 'tilt': _tilt, 'range': _range,
    });
    // Re-tessellating the bright line every frame is wasteful; ~12 updates/s looks continuous.
    if (force || now - _lastPathSend > const Duration(milliseconds: 80)) {
      _lastPathSend = now;
      _call('setProgress', {'index': p.index, 'lat': p.lat, 'lng': p.lng});
    }
  }

  Future<void> _outro() async {
    final gen = _gen;
    setState(() {
      _phase = _Phase.outro;
      _shown = _pill = null;
    });
    final o = _overview;
    _call('flyAround', {
      'lat': o.lat, 'lng': o.lng,
      'heading': _heading, 'tilt': 50.0, 'range': o.range,
      'durationMs': 7000, 'rounds': 0.15,
    });
    if (!await _wait(gen, 6000)) return;
    setState(() => _phase = _Phase.end);
    if (!await _wait(gen, 2500)) return;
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

  /// Asks for screen-capture consent, then replays the story from the top while recording it.
  Future<void> _record() async {
    final ok = await _recorder.invokeMethod<bool>('start') ?? false;
    if (!ok || !mounted) return;
    setState(() => _recording = true); // hides the controls
    _start();
    // Write frames only once the consent dialog has faded and the story is back at its opening.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (mounted) await _recorder.invokeMethod('go');
  }

  Future<void> _stopRecording() async {
    final where = await _recorder.invokeMethod<String>('stop', {'keep': true});
    if (!mounted) return;
    setState(() => _recording = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(where == null ? '영상 녹화가 중간에 멈췄어요.' : '영상을 저장했어요: $where')));
  }

  @override
  Widget build(BuildContext context) {
    final s = a.stats;
    final loading = _phase == _Phase.loading;
    final ended = _phase == _Phase.outro || _phase == _Phase.end || _phase == _Phase.done;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        _Map3D(
          path: [for (final p in path.pts) [p.lat, p.lng, p.alt]],
          onCreated: _onCreated,
        ),
        if (loading && _error == null) const Center(child: CircularProgressIndicator()),
        if (_error != null) _ErrorCard(message: _error!),

        // Top-left: elevation profile with progress; the totals once the route is done.
        if (!loading)
          Positioned(
            left: 16,
            top: 16,
            child: _Glass(
              child: ended
                  ? Wrap(spacing: 20, children: [
                      _OverlayStat(Icons.straighten, fmtDistance(s.distance)),
                      _OverlayStat(Icons.timer_outlined, fmtDuration(s.moving)),
                      _OverlayStat(Icons.terrain, '${s.gain.round()} m'),
                      _OverlayStat(Icons.speed, fmtSpeed(s.avgSpeed)),
                    ])
                  : SizedBox(
                      width: 240,
                      height: 34,
                      child: CustomPaint(
                        painter: ElevationChart(path, progress: _d / path.length, color: routeColor, dark: true),
                      ),
                    ),
            ),
          ),
        Positioned(
          right: 16,
          top: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(color: brand, borderRadius: BorderRadius.circular(8)),
            child: const Text('Doolive',
                style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
          ),
        ),

        // Opening title.
        Positioned(
          left: 32,
          right: 32,
          bottom: 56,
          child: AnimatedOpacity(
            opacity: _title ? 1 : 0,
            duration: const Duration(milliseconds: 600),
            child: _TitleCard(activity: a),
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

        // Full-screen photos and the end card, revealed by a circle growing from the bottom-left corner.
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 550),
            transitionBuilder: (child, anim) => AnimatedBuilder(
              animation: anim,
              builder: (_, c) => ClipPath(clipper: _CircleReveal(Curves.easeInOutCubic.transform(anim.value)), child: c),
              child: child,
            ),
            child: _phase == _Phase.end
                ? const _EndCard(key: ValueKey('end'))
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
              padding: EdgeInsets.zero,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  color: Colors.white,
                  icon: Icon(_phase == _Phase.done
                      ? Icons.replay
                      : _playing
                          ? Icons.pause
                          : Icons.play_arrow),
                  onPressed: _phase == _Phase.run || _phase == _Phase.done ? _togglePlay : null,
                ),
                IconButton(
                  color: Colors.white,
                  tooltip: '영상으로 저장',
                  icon: const Icon(Icons.videocam),
                  onPressed: loading ? null : _record,
                ),
                IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

const _bigWhite = TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800);

/// Hybrid-composition platform view so Flutter overlays draw above the native GL surface.
class _Map3D extends StatelessWidget {
  const _Map3D({required this.path, required this.onCreated});
  final List<List<double>> path;
  final void Function(int id) onCreated;

  @override
  Widget build(BuildContext context) => PlatformViewLink(
        viewType: 'doolive/map3d',
        surfaceFactory: (context, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: {Factory(() => EagerGestureRecognizer())},
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        ),
        onCreatePlatformView: (params) => PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: 'doolive/map3d',
          layoutDirection: TextDirection.ltr,
          creationParams: {'path': path, 'color': routeColor.toARGB32()},
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..addOnPlatformViewCreatedListener(onCreated)
          ..create(),
      );
}

class _Glass extends StatelessWidget {
  const _Glass({required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16)),
        child: child,
      );
}

class _OverlayStat extends StatelessWidget {
  const _OverlayStat(this.icon, this.value);
  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white70, size: 18),
        const SizedBox(width: 6),
        Text(value,
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
      ]);
}

class _TitleCard extends StatelessWidget {
  const _TitleCard({required this.activity});
  final Activity activity;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(activity.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900, shadows: [Shadow(blurRadius: 12)])),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          color: brand,
          child: Text('${activity.type.label}  ·  ${fmtDate(activity.start)}',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        ),
      ]);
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
  Path getClip(Size size) => Path()
    ..addOval(Rect.fromCircle(center: Offset(36, size.height - 36), radius: size.longestSide * 1.15 * t));

  @override
  bool shouldReclip(_CircleReveal old) => old.t != t;
}

/// One or two photos filling the frame; each sits on a blurred copy of itself so portrait and
/// landscape shots both fit the wide screen without cropping.
class _PhotoFrame extends StatelessWidget {
  const _PhotoFrame({super.key, required this.paths});
  final List<String> paths;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          Row(children: [
            for (final (i, p) in paths.indexed) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(child: _photo(p)),
            ],
          ]),
          const Positioned(
            left: 16,
            bottom: 16,
            child: CircleAvatar(
                radius: 20,
                backgroundColor: Colors.white,
                child: Icon(Icons.photo_camera, color: Colors.black87, size: 20)),
          ),
        ]),
      );

  static Widget _photo(String p) {
    final image = ResizeImage(FileImage(File(p)), width: 1920, policy: ResizeImagePolicy.fit);
    return ClipRect(
      child: Stack(fit: StackFit.expand, children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Image(image: image, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox()),
        ),
        Image(
          image: image,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image, color: Colors.white54, size: 48),
        ),
      ]),
    );
  }
}

class _EndCard extends StatelessWidget {
  const _EndCard({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: brand,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Doolive', style: TextStyle(color: Colors.white, fontSize: 56, fontWeight: FontWeight.w900)),
            SizedBox(height: 4),
            Text('내 길을 3D로 다시 보기', style: TextStyle(color: Colors.white70, fontSize: 16)),
          ]),
        ),
      );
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
            // Opaque: the SDK's own loading spinner sits underneath.
            decoration: BoxDecoration(color: const Color(0xF2202124), borderRadius: BorderRadius.circular(16)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.error_outline, color: Colors.white, size: 40),
              const SizedBox(height: 8),
              const Text('3D 지도를 불러오지 못했어요', style: _bigWhite),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              const Text('android/secrets.properties의 MAPS_API_KEY와\n"Maps 3D SDK for Android" 사용 설정을 확인하세요.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 12)),
            ]),
          ),
        ),
      );
}
