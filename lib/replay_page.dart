import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'widgets.dart';

/// A highlight the replay stops at: a photo, the top speed or the highest point.
class _Moment {
  _Moment(this.dist, this.lat, this.lng, this.marker, {this.photo, this.text});
  final double dist, lat, lng;
  final String marker;
  final String? photo, text;
  Duration get hold => Duration(milliseconds: photo != null ? 2800 : 1800);
}

enum _Phase { loading, intro, run, outro, done }

/// 3D flyover of an activity on Google's photorealistic map (native Map3DView).
/// Dart owns the timeline and sends one camera per frame; native only renders.
class ReplayPage extends StatefulWidget {
  const ReplayPage({super.key, required this.activity});
  final Activity activity;

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> with SingleTickerProviderStateMixin {
  static const _tilt = 62.0;

  Activity get a => widget.activity;
  late final RoutePath path = RoutePath(smoothAltitude(downsample(a.points, 400), 4));
  late final double _runSeconds = (18 + path.length / 1000 * 4).clamp(20, 60).toDouble();
  late final double _range = (path.length * 0.08).clamp(500, 2500).toDouble();
  late final double _look = (path.length * 0.04).clamp(80, 600).toDouble();
  late final List<_Moment> _moments = _buildMoments();

  MethodChannel? _ch;
  late final Ticker _ticker = createTicker(_tick);
  _Phase _phase = _Phase.loading;
  String? _error;
  bool _playing = true;
  double _d = 0; // metres along the route
  double _heading = 0, _altOffset = 0;
  Duration _last = Duration.zero, _lastPathSend = Duration.zero, _holdLeft = Duration.zero;
  int _next = 0; // next moment index
  _Moment? _shown;

  List<_Moment> _buildMoments() {
    final m = <_Moment>[
      for (final p in a.photos) _Moment(path.cum[path.nearest(p.lat, p.lng)], p.lat, p.lng, '📷', photo: p.path),
    ];
    final s = a.stats;
    if ((a.type == ActivityType.cycling || a.type == ActivityType.other) && s.maxSpeed > 0) {
      final p = a.points[s.maxSpeedIndex];
      final label = '최고 속도 ${fmtSpeed(s.maxSpeed)}';
      m.add(_Moment(path.cum[path.nearest(p.lat, p.lng)], p.lat, p.lng, '🚀 $label', text: '🚀 $label'));
    }
    if (s.gain > 20) {
      final p = a.points[s.maxAltIndex];
      final label = '최고 지점 ${s.maxAlt.round()} m';
      m.add(_Moment(path.cum[path.nearest(p.lat, p.lng)], p.lat, p.lng, '⛰ $label', text: '⛰ $label'));
    }
    return m..sort((x, y) => x.dist.compareTo(y.dist));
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
    _loadTimeout; // start the timer
  }

  @override
  void dispose() {
    _loadTimeout.cancel();
    _ticker.dispose();
    _ch?.setMethodCallHandler(null);
    super.dispose();
  }

  void _onCreated(int id) {
    _ch = MethodChannel('doolive/map3d_$id')
      ..setMethodCallHandler((call) async {
        if (call.method == 'ready') {
          await _ch!.invokeMethod('addMarkers', [
            for (final m in _moments) {'lat': m.lat, 'lng': m.lng, 'label': m.marker},
          ]);
          _start();
        } else if (call.method == 'error' && mounted) {
          setState(() => _error = call.arguments as String?);
        }
      });
  }

  Future<void> _start() async {
    _d = 0;
    _next = 0;
    _shown = null;
    _playing = true;
    final p0 = path.at(0), p1 = path.at(_look);
    _heading = bearing(p0.lat, p0.lng, p1.lat, p1.lng);
    setState(() => _phase = _Phase.intro);
    await _ch?.invokeMethod('flyTo', {
      'lat': p0.lat, 'lng': p0.lng, 'alt': 0.0, // relative to ground
      'heading': _heading, 'tilt': _tilt, 'range': _range, 'durationMs': 3000,
    });
    await Future<void>.delayed(const Duration(milliseconds: 3200));
    if (!mounted || _phase != _Phase.intro) return;
    // GPS altitude is noisy / ellipsoidal; anchor it to the map's ground height at the start.
    final ground = await _ch?.invokeMethod<double>('centerAltitude');
    _altOffset = ground == null ? 0 : ground - p0.alt;
    _last = Duration.zero;
    setState(() => _phase = _Phase.run);
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? Duration.zero : now - _last;
    _last = now;
    if (_phase != _Phase.run || !_playing) return;

    if (_holdLeft > Duration.zero) {
      _holdLeft -= dt;
      if (_holdLeft <= Duration.zero) setState(() => _shown = null);
      return;
    }

    _d += path.length / _runSeconds * dt.inMicroseconds / 1e6;
    if (_next < _moments.length && _d >= _moments[_next].dist) {
      _d = _moments[_next].dist;
      _holdLeft = _moments[_next].hold;
      setState(() => _shown = _moments[_next++]);
    }
    if (_d >= path.length) {
      _d = path.length;
      _sendFrame(now, force: true);
      _outro();
      return;
    }
    _sendFrame(now);
    setState(() {}); // overlay stats + elevation progress
  }

  void _sendFrame(Duration now, {bool force = false}) {
    final p = path.at(_d), ahead = path.at(_d + _look);
    if (haversine(p.lat, p.lng, ahead.lat, ahead.lng) > 1) {
      final target = bearing(p.lat, p.lng, ahead.lat, ahead.lng);
      final delta = ((target - _heading + 540) % 360) - 180; // shortest turn
      _heading = (_heading + delta * 0.04 + 360) % 360; // ease, so the camera never snaps
    }
    _ch?.invokeMethod('setCamera', {
      'lat': p.lat, 'lng': p.lng, 'alt': p.alt + _altOffset,
      'heading': _heading, 'tilt': _tilt, 'range': _range,
    });
    // Re-tessellating the bright line every frame is wasteful; ~12 updates/s looks continuous.
    if (force || now - _lastPathSend > const Duration(milliseconds: 80)) {
      _lastPathSend = now;
      _ch?.invokeMethod('setProgress', {'index': p.index, 'lat': p.lat, 'lng': p.lng});
    }
  }

  Future<void> _outro() async {
    setState(() {
      _phase = _Phase.outro;
      _shown = null;
    });
    var s = path.pts.first.lat, n = s, w = path.pts.first.lng, e = w;
    for (final p in path.pts) {
      s = math.min(s, p.lat);
      n = math.max(n, p.lat);
      w = math.min(w, p.lng);
      e = math.max(e, p.lng);
    }
    final diag = haversine(s, w, n, e);
    await _ch?.invokeMethod('flyAround', {
      'lat': (s + n) / 2, 'lng': (w + e) / 2,
      'heading': _heading, 'tilt': 55.0, 'range': math.max(diag * 1.6, 800.0),
      'durationMs': 9000, 'rounds': 0.4,
    });
    await Future<void>.delayed(const Duration(milliseconds: 9000));
    if (mounted && _phase == _Phase.outro) setState(() => _phase = _Phase.done);
  }

  void _togglePlay() {
    if (_phase == _Phase.done) {
      _start();
      return;
    }
    setState(() => _playing = !_playing);
  }

  @override
  Widget build(BuildContext context) {
    final p = path.at(_d);
    final s = a.stats;
    final done = _phase == _Phase.outro || _phase == _Phase.done;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        _Map3D(
          path: [for (final p in path.pts) [p.lat, p.lng, p.alt]],
          onCreated: _onCreated,
        ),
        if (_phase == _Phase.loading && _error == null) const Center(child: CircularProgressIndicator()),
        if (_error != null) _ErrorCard(message: _error!),

        // Top: title + live stats
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(a.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800, shadows: [Shadow(blurRadius: 6)])),
                ),
              ]),
              const SizedBox(height: 8),
              _Glass(
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  _OverlayStat(Icons.straighten, fmtDistance(done ? s.distance : _d)),
                  _OverlayStat(Icons.timer_outlined, fmtDuration(done ? s.duration : p.t.difference(path.pts.first.t))),
                  _OverlayStat(Icons.terrain, '${(done ? s.gain : p.alt).round()} m${done ? ' ↑' : ''}'),
                ]),
              ),
            ]),
          ),
        ),

        // Centre: photo / highlight moment, or the end summary
        Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            transitionBuilder: (c, anim) => ScaleTransition(scale: anim, child: FadeTransition(opacity: anim, child: c)),
            child: _phase == _Phase.done
                ? _Summary(key: const ValueKey('summary'), activity: a)
                : _shown == null
                    ? const SizedBox.shrink()
                    : _shown!.photo != null
                        ? _PhotoCard(key: ValueKey(_shown), path: _shown!.photo!)
                        : _Glass(key: ValueKey(_shown), child: Text(_shown!.text!, style: _bigWhite)),
          ),
        ),

        // Bottom: elevation profile with progress + controls
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: _Glass(
                child: Row(children: [
                  IconButton(
                    color: Colors.white,
                    iconSize: 32,
                    icon: Icon(_phase == _Phase.done
                        ? Icons.replay
                        : _playing
                            ? Icons.pause_circle
                            : Icons.play_circle),
                    onPressed: _phase == _Phase.run || _phase == _Phase.done ? _togglePlay : null,
                  ),
                  Expanded(
                    child: SizedBox(
                      height: 56,
                      child: CustomPaint(
                        painter: ElevationChart(path,
                            progress: done ? 1 : _d / path.length, color: routeColor, dark: true),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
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
  const _Glass({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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

class _PhotoCard extends StatelessWidget {
  const _PhotoCard({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8, maxHeight: 360),
        decoration: BoxDecoration(
          border: Border.all(color: routeColor, width: 4),
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [BoxShadow(blurRadius: 16, color: Colors.black54)],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.file(File(path), fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Padding(
                  padding: EdgeInsets.all(24), child: Icon(Icons.broken_image, color: Colors.white, size: 48))),
        ),
      );
}

class _Summary extends StatelessWidget {
  const _Summary({super.key, required this.activity});
  final Activity activity;

  @override
  Widget build(BuildContext context) {
    final s = activity.stats;
    return _Glass(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(activity.title, style: _bigWhite),
          const SizedBox(height: 4),
          Text('${activity.type.emoji} ${fmtDate(activity.start)}', style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 16),
          Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (label, value) in [
              ('거리', fmtDistance(s.distance)),
              ('시간', fmtDuration(s.moving)),
              ('상승', '${s.gain.round()} m'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Column(children: [
                  Text(value, style: _bigWhite),
                  Text(label, style: const TextStyle(color: Colors.white70)),
                ]),
              ),
          ]),
          const SizedBox(height: 8),
          const Text('Doolive', style: TextStyle(color: brand, fontWeight: FontWeight.w900)),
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
