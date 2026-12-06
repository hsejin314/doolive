import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart' hide ActivityType;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Activities stored as one JSON file each under `<app documents>/activities`.
class ActivityStore extends ChangeNotifier {
  late Directory _dir, _photoDir;
  final List<Activity> items = [];

  Future<void> load() async {
    final docs = await getApplicationDocumentsDirectory();
    _dir = await Directory('${docs.path}/activities').create(recursive: true);
    _photoDir = await Directory('${docs.path}/photos').create(recursive: true);
    for (final f in _dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      try {
        items.add(Activity.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      } catch (e) {
        debugPrint('Skipping unreadable activity ${f.path}: $e');
      }
    }
    _sort();
    notifyListeners();
  }

  Future<void> _saved = Future.value();

  /// Saves run one after another: two at once (quick taps in the story editor) would share a temp file.
  Future<void> save(Activity a) => _saved = _saved.catchError((_) {}).then((_) async {
        // Write-then-rename so a crash mid-write never corrupts an existing activity.
        final tmp = File('${_dir.path}/${a.id}.json.tmp');
        await tmp.writeAsString(jsonEncode(a.toJson()));
        await tmp.rename('${_dir.path}/${a.id}.json');
        items.removeWhere((x) => x.id == a.id);
        items.add(a);
        _sort();
        notifyListeners();
      });

  Future<void> delete(Activity a) async {
    final f = File('${_dir.path}/${a.id}.json');
    if (await f.exists()) await f.delete();
    for (final p in a.photos) {
      await dropPhoto(p.path, a);
    }
    items.removeWhere((x) => x.id == a.id);
    notifyListeners();
  }

  /// Deletes the file of a photo taken out of [from], unless another activity still shows it: a trip made of
  /// several days ([joinDays]) shares their photos.
  Future<void> dropPhoto(String path, Activity from) async {
    if (items.any((x) => x.id != from.id && x.photos.any((p) => p.path == path))) return;
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  /// What the statistics count. Not trips: their days are in here already.
  Iterable<Activity> get counted => items.where((a) => !a.isTrip);

  /// Copies a picked photo into app storage so it survives gallery/cache cleanup.
  Future<String> keepPhoto(String src) async {
    final dst = '${_photoDir.path}/${DateTime.now().microsecondsSinceEpoch}.jpg';
    await File(src).copy(dst);
    return dst;
  }

  void _sort() => items.sort((a, b) => b.start.compareTo(a.start));
}

enum RecState { idle, recording, paused }

/// Live GPS recording. Lives above the tabs so switching tabs never stops a recording.
class Recorder extends ChangeNotifier {
  RecState state = RecState.idle;
  ActivityType type = ActivityType.hiking;
  final List<TrackPoint> points = [];
  final List<PhotoMoment> photos = [];
  Position? current;
  double distance = 0, speed = 0;

  final _watch = Stopwatch();
  StreamSubscription<Position>? _sub;
  Timer? _ticker;

  Duration get elapsed => _watch.elapsed;

  /// Returns an error message, or null when location can be used. With [ask] false it never shows the prompt.
  Future<String?> ensurePermission({bool ask = true}) async {
    if (!await Geolocator.isLocationServiceEnabled()) return '휴대폰의 위치 서비스를 켜 주세요.';
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied && ask) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied) return '위치 권한이 필요해요.';
    if (p == LocationPermission.deniedForever) return '설정에서 Doolive의 위치 권한을 허용해 주세요.';
    return null;
  }

  Future<String?> start() async {
    final err = await ensurePermission();
    if (err != null) return err;
    state = RecState.recording;
    _watch
      ..reset()
      ..start();
    _sub = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 3,
        intervalDuration: const Duration(seconds: 1),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Doolive 기록 중',
          notificationText: '활동을 기록하고 있어요',
          enableWakeLock: true,
        ),
      ),
    ).listen(_onPosition);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => notifyListeners());
    notifyListeners();
    return null;
  }

  void pause() {
    state = RecState.paused;
    _watch.stop();
    notifyListeners();
  }

  void resume() {
    state = RecState.recording;
    _watch.start();
    notifyListeners();
  }

  void _onPosition(Position p) {
    if (p.accuracy > 35) return; // too inaccurate to draw
    current = p;
    if (state == RecState.recording) {
      if (points.isNotEmpty) {
        final last = points.last;
        final d = haversine(last.lat, last.lng, p.latitude, p.longitude);
        if (d < 2) return notifyListeners(); // standing still: GPS jitter
        // ponytail: a gap after pause/resume is joined with a straight line; store segments if that matters.
        distance += d;
      }
      points.add(TrackPoint(p.latitude, p.longitude, p.altitude, p.timestamp));
      speed = p.speed < 0 ? 0 : p.speed;
    }
    notifyListeners();
  }

  void addPhoto(String path) {
    final p = current;
    if (p == null) return;
    photos.add(PhotoMoment(path, p.latitude, p.longitude, DateTime.now()));
    notifyListeners();
  }

  /// Stops recording. Returns the finished activity, or null if too little was recorded.
  Activity? finish() {
    final a = points.length < 2
        ? null
        : Activity(
            id: points.first.t.millisecondsSinceEpoch.toString(),
            title: autoTitle(points.first.t, type),
            type: type,
            points: List.of(points),
            photos: List.of(photos),
            movingSeconds: elapsed.inSeconds,
          );
    _reset();
    return a;
  }

  void _reset() {
    _sub?.cancel();
    _ticker?.cancel();
    _sub = null;
    _ticker = null;
    _watch
      ..stop()
      ..reset();
    state = RecState.idle;
    points.clear();
    photos.clear();
    distance = 0;
    speed = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ticker?.cancel();
    super.dispose();
  }
}
