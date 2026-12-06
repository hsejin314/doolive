import 'dart:io';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' hide ActivityType;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';

import 'models.dart';
import 'store.dart';
import 'widgets.dart';

class RecordPage extends StatefulWidget {
  const RecordPage({super.key, required this.recorder, required this.store, required this.onSaved});
  final Recorder recorder;
  final ActivityStore store;
  final VoidCallback onSaved;

  @override
  State<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends State<RecordPage> {
  GoogleMapController? _map;
  bool _located = false; // permission granted -> show the blue dot
  bool _following = false; // the camera stays on the user until they touch the map
  Position? _shown; // the last fix the camera was offered

  Recorder get r => widget.recorder;

  @override
  void initState() {
    super.initState();
    r.addListener(_follow);
  }

  @override
  void dispose() {
    r.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    final p = r.current;
    if (p == null || identical(p, _shown)) return; // the recorder also notifies every second for the clock
    _shown = p;
    _center(p);
  }

  void _center(Position p) {
    if (mounted && _following) {
      _map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(p.latitude, p.longitude), 16));
    }
  }

  /// "My location": centres the map on the user and keeps following. [ask]: may show the permission prompt.
  Future<void> _locate({bool ask = true}) async {
    final err = await r.ensurePermission(ask: ask);
    if (!mounted) return;
    if (err != null) return ask ? _snack(err) : null;
    setState(() => _located = _following = true);
    if (r.state != RecState.idle) {
      // The recorder's stream already brings fixes, and _follow moves the camera on each one. Asking
      // for one more here only makes the GPS restart (that hung the emulator's GPS).
      final p = r.current;
      if (p != null) _center(p);
      return;
    }
    // ponytail: before recording this centres once and the camera then stays put (the blue dot still
    // moves). Listen to a position stream here if the map should keep following before the start too.
    try {
      final last = await Geolocator.getLastKnownPosition(); // answers at once, but may be old
      if (last != null) _center(last);
      _center(await Geolocator.getCurrentPosition()); // a fresh fix can take a few seconds
    } on Exception catch (_) {
      // No fix (location was switched off meanwhile): the map stays where it is.
    }
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _start() async {
    final err = await r.start();
    if (err == null) return _locate();
    if (mounted) _snack(err);
  }

  Future<void> _photo() async {
    final shot = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 2048);
    if (shot == null) return;
    r.addPhoto(await widget.store.keepPhoto(shot.path));
    if (mounted) _snack('사진을 경로에 추가했어요');
  }

  Future<void> _finish() async {
    r.pause();
    final a = r.finish();
    if (a == null) {
      _snack('기록된 경로가 너무 짧아서 저장하지 않았어요.');
      return;
    }
    final saved = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => SaveActivityPage(store: widget.store, activity: a)));
    if (saved == true) widget.onSaved();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(toolbarHeight: 0), // keeps the status bar readable: the map starts below it
        body: ListenableBuilder(
          listenable: r,
          builder: (context, _) => Stack(children: [
            Listener(
              // Touching the map hands the camera to the user; the "my location" button takes it back.
              onPointerDown: (_) => _following ? setState(() => _following = false) : null,
              child: KeyedMap(
                  builder: (_) => GoogleMap(
                initialCameraPosition: const CameraPosition(target: LatLng(37.5665, 126.9780), zoom: 11),
                // Roughly the panel's height: the user sits in the middle of the map that is left above the
                // panel, and the Google logo stays visible.
                padding: const EdgeInsets.only(bottom: 250),
                myLocationEnabled: _located,
                myLocationButtonEnabled: false, // ours is below: this one can't be moved off the top right
                zoomControlsEnabled: false,
                // ponytail: this runs at app start, because the tabs are all built then, so the map and its
                // blue dot use location behind the other tabs too. Build this tab on first visit if that
                // ever costs too much battery.
                onMapCreated: (c) {
                  _map = c;
                  _locate(ask: false);
                },
                polylines: {
                  if (r.points.length > 1)
                    Polyline(
                      polylineId: const PolylineId('track'),
                      points: [for (final p in r.points) LatLng(p.lat, p.lng)],
                      color: routeColor,
                      width: 6,
                    ),
                },
                markers: {
                  for (final (i, p) in r.photos.indexed)
                    Marker(
                      markerId: MarkerId('photo$i'),
                      position: LatLng(p.lat, p.lng),
                      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
                    ),
                },
              )),
            ),
            if (r.state == RecState.idle)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final t in ActivityType.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            avatar: Icon(typeIcon(t), size: 18),
                            label: Text(t.label),
                            selected: r.type == t,
                            onSelected: (_) => setState(() => r.type = t),
                          ),
                        ),
                    ]),
                  ),
                ),
              )
            else
              SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: r.state == RecState.recording
                        ? const Tag('기록 중', icon: Icons.circle, iconColor: Colors.red)
                        : const Tag('일시정지', icon: Icons.pause_circle, iconColor: routeColor),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: IconButton.filled(
                    tooltip: '내 위치',
                    onPressed: _locate,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: _following ? brand : Colors.black54,
                      fixedSize: const Size.square(48),
                      elevation: 4,
                      shadowColor: Colors.black38,
                    ),
                    icon: Icon(_following ? Icons.my_location : Icons.location_searching),
                  ),
                ),
                _panel(context),
              ]),
            ),
          ]),
        ),
      );

  Widget _panel(BuildContext context) {
    // No fix for a while (distanceFilter suppresses them when standing still) means we're stopped.
    final fresh = r.current != null && DateTime.now().difference(r.current!.timestamp).inSeconds < 5;
    final speed = r.state == RecState.recording && fresh ? r.speed : 0.0;
    return Card(
      margin: const EdgeInsets.all(12),
      elevation: 8,
      shadowColor: Colors.black38,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            StatTile('거리 (km)', (r.distance / 1000).toStringAsFixed(2), big: true),
            StatTile('시간', fmtDuration(r.elapsed), big: true),
            StatTile('속도 (km/h)', (speed * 3.6).toStringAsFixed(1), big: true),
          ]),
          const SizedBox(height: 18),
          switch (r.state) {
            RecState.idle => _roundButton(Icons.play_arrow_rounded, '시작', brand, _start),
            RecState.recording => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filledTonal(onPressed: _photo, icon: const Icon(Icons.photo_camera), iconSize: 28),
                const SizedBox(width: 24),
                _roundButton(Icons.pause_rounded, '일시정지', routeColor, r.pause),
                const SizedBox(width: 72),
              ]),
            RecState.paused => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _roundButton(Icons.play_arrow_rounded, '계속', brand, r.resume),
                const SizedBox(width: 24),
                _roundButton(Icons.stop_rounded, '완료', Colors.black87, _finish),
              ]),
          },
        ]),
      ),
    );
  }

  Widget _roundButton(IconData icon, String label, Color color, VoidCallback onTap) => SizedBox.square(
        dimension: 88,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: color, shape: const CircleBorder(), padding: EdgeInsets.zero),
          onPressed: onTap,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 32),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ]),
        ),
      );
}

/// Shown after finishing a recording: name it, pick the type, review photos.
class SaveActivityPage extends StatefulWidget {
  const SaveActivityPage({super.key, required this.store, required this.activity});
  final ActivityStore store;
  final Activity activity;

  @override
  State<SaveActivityPage> createState() => _SaveActivityPageState();
}

class _SaveActivityPageState extends State<SaveActivityPage> {
  late final _title = TextEditingController(text: widget.activity.title);
  late var _type = widget.activity.type;
  late final _photos = List.of(widget.activity.photos);

  Future<void> _save() async {
    final a = widget.activity;
    final title = _title.text.trim();
    final out = Activity(
      id: a.id,
      title: title.isEmpty || title == a.title ? autoTitle(a.start, _type) : title,
      type: _type,
      points: a.points,
      photos: _photos,
      movingSeconds: a.movingSeconds,
    );
    await widget.store.save(out);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _discard() async {
    if (!await confirm(context, '이 활동을 버릴까요?', '버리기')) return;
    for (final p in widget.activity.photos) {
      final f = File(p.path);
      if (await f.exists()) await f.delete();
    }
    if (mounted) Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.activity.stats;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _discard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('새 활동'),
          actions: [TextButton(onPressed: _save, child: const Text('저장'))],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: brand.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: const Text('3D 스토리는 저장한 뒤 언제든 볼 수 있어요 😊'),
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Container(
                height: 180,
                width: double.infinity,
                decoration: thumbBackground,
                child: CustomPaint(painter: RoutePainter(downsample(widget.activity.points, 300))),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(children: [
                  Expanded(child: StatTile('거리', fmtDistance(s.distance))),
                  Expanded(child: StatTile('시간', fmtDuration(s.moving))),
                  Expanded(child: StatTile('상승 고도', '${s.gain.round()} m')),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: '제목'),
          ),
          const SizedBox(height: 16),
          Wrap(spacing: 8, children: [
            for (final t in ActivityType.values)
              ChoiceChip(
                avatar: Icon(typeIcon(t), size: 18),
                label: Text(t.label),
                selected: _type == t,
                onSelected: (_) => setState(() => _type = t),
              ),
          ]),
          const SizedBox(height: 16),
          Text('활동 중 찍은 사진 ${_photos.length}장',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            children: [
              for (final p in _photos)
                Stack(fit: StackFit.expand, children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(14), child: Image.file(File(p.path), fit: BoxFit.cover)),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: IconButton(
                      style: IconButton.styleFrom(backgroundColor: Colors.black54),
                      icon: const Icon(Icons.close, color: Colors.white, size: 18),
                      onPressed: () => setState(() => _photos.remove(p)),
                    ),
                  ),
                ]),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('저장')),
          TextButton(onPressed: _discard, child: const Text('버리기', style: TextStyle(color: Colors.red))),
        ]),
      ),
    );
  }
}
