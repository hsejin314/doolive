import 'dart:io';

import 'package:flutter/material.dart';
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
  int _followed = 0; // number of points the camera has followed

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
    if (p == null || _map == null) return;
    if (!_located) setState(() => _located = true);
    if (r.points.length != _followed || _followed == 0) {
      _followed = r.points.length;
      _map!.animateCamera(CameraUpdate.newLatLngZoom(LatLng(p.latitude, p.longitude), 16));
    }
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _start() async {
    final err = await r.start();
    if (err != null && mounted) _snack(err);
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
    _followed = 0;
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
        body: ListenableBuilder(
          listenable: r,
          builder: (context, _) => Stack(children: [
            GoogleMap(
              initialCameraPosition: const CameraPosition(target: LatLng(37.5665, 126.9780), zoom: 11),
              myLocationEnabled: _located,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              onMapCreated: (c) => _map = c,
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
              ),
            Align(alignment: Alignment.bottomCenter, child: _panel(context)),
          ]),
        ),
      );

  Widget _panel(BuildContext context) {
    // No fix for a while (distanceFilter suppresses them when standing still) means we're stopped.
    final fresh = r.current != null && DateTime.now().difference(r.current!.timestamp).inSeconds < 5;
    final speed = r.state == RecState.recording && fresh ? r.speed : 0.0;
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            StatTile('KM', (r.distance / 1000).toStringAsFixed(2), big: true),
            StatTile('시간', fmtDuration(r.elapsed), big: true),
            StatTile('KM/H', (speed * 3.6).toStringAsFixed(1), big: true),
          ]),
          const SizedBox(height: 16),
          switch (r.state) {
            RecState.idle => _roundButton('START', brand, _start),
            RecState.recording => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filledTonal(onPressed: _photo, icon: const Icon(Icons.photo_camera), iconSize: 28),
                const SizedBox(width: 24),
                _roundButton('PAUSE', Colors.orange, r.pause),
                const SizedBox(width: 72),
              ]),
            RecState.paused => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _roundButton('계속', brand, r.resume),
                const SizedBox(width: 24),
                _roundButton('완료', Colors.black87, _finish),
              ]),
          },
        ]),
      ),
    );
  }

  Widget _roundButton(String label, Color color, VoidCallback onTap) => SizedBox.square(
        dimension: 84,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: color, shape: const CircleBorder(), padding: EdgeInsets.zero),
          onPressed: onTap,
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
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
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 180,
              color: const Color(0xFFEFF3EE),
              child: CustomPaint(painter: RoutePainter(downsample(widget.activity.points, 300))),
            ),
          ),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            StatTile('거리', fmtDistance(s.distance)),
            StatTile('시간', fmtDuration(s.moving)),
            StatTile('상승 고도', '${s.gain.round()} m'),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: '제목', border: OutlineInputBorder()),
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
          Text('활동 중 찍은 사진 ${_photos.length}장', style: Theme.of(context).textTheme.titleSmall),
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
                      borderRadius: BorderRadius.circular(8), child: Image.file(File(p.path), fit: BoxFit.cover)),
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
