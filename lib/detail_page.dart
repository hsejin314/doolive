import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'models.dart';
import 'replay_page.dart';
import 'store.dart';
import 'widgets.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({super.key, required this.store, required this.activity});
  final ActivityStore store;
  final Activity activity;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  Activity get a => widget.activity;
  late final _profile = RoutePath(smoothAltitude(downsample(a.points, 300), 2));

  Future<void> _fit(GoogleMapController c) async {
    var s = a.points.first.lat, n = s, w = a.points.first.lng, e = w;
    for (final p in a.points) {
      if (p.lat < s) s = p.lat;
      if (p.lat > n) n = p.lat;
      if (p.lng < w) w = p.lng;
      if (p.lng > e) e = p.lng;
    }
    await Future<void>.delayed(const Duration(milliseconds: 300)); // map needs a laid-out size first
    await c.moveCamera(CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(s - 1e-4, w - 1e-4), northeast: LatLng(n + 1e-4, e + 1e-4)), 40));
  }

  Future<void> _edit() async {
    final title = TextEditingController(text: a.title);
    var type = a.type;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          title: const Text('활동 편집'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: '제목')),
            const SizedBox(height: 12),
            Wrap(spacing: 6, children: [
              for (final t in ActivityType.values)
                ChoiceChip(label: Text(t.label), selected: type == t, onSelected: (_) => setLocal(() => type = t)),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('저장')),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    a
      ..title = title.text.trim()
      ..type = type;
    await widget.store.save(a);
    setState(() {});
  }

  Future<void> _delete() async {
    if (!await confirm(context, '이 활동을 삭제할까요? 되돌릴 수 없어요.', '삭제')) return;
    await widget.store.delete(a);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = a.stats;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(a.title),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) => v == 'edit' ? _edit() : _delete(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('편집')),
              PopupMenuItem(value: 'delete', child: Text('삭제')),
            ],
          ),
        ],
      ),
      body: ListView(children: [
        SizedBox(
          height: 280,
          child: GoogleMap(
            initialCameraPosition: CameraPosition(target: LatLng(a.points.first.lat, a.points.first.lng), zoom: 13),
            mapType: MapType.terrain,
            zoomControlsEnabled: false,
            myLocationButtonEnabled: false,
            gestureRecognizers: {Factory(() => EagerGestureRecognizer())},
            onMapCreated: _fit,
            polylines: {
              Polyline(
                polylineId: const PolylineId('route'),
                points: [for (final p in downsample(a.points, 1500)) LatLng(p.lat, p.lng)],
                color: routeColor,
                width: 5,
              ),
            },
            markers: {
              Marker(
                markerId: const MarkerId('start'),
                position: LatLng(a.points.first.lat, a.points.first.lng),
                icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
                infoWindow: const InfoWindow(title: '출발'),
              ),
              Marker(
                markerId: const MarkerId('end'),
                position: LatLng(a.points.last.lat, a.points.last.lng),
                infoWindow: const InfoWindow(title: '도착'),
              ),
              for (final (i, p) in a.photos.indexed)
                Marker(
                  markerId: MarkerId('photo$i'),
                  position: LatLng(p.lat, p.lng),
                  icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
                ),
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(typeIcon(a.type), color: brand),
              const SizedBox(width: 6),
              Text('${a.type.label} · ${fmtDate(a.start)}', style: t.bodyMedium),
            ]),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              icon: const Icon(Icons.threed_rotation),
              label: const Text('3D 스토리 보기', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReplayPage(activity: a))),
            ),
            const SizedBox(height: 20),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.6,
              children: [
                StatTile('거리', fmtDistance(s.distance)),
                StatTile('이동 시간', fmtDuration(s.moving)),
                StatTile('전체 시간', fmtDuration(s.duration)),
                StatTile('평균 속도', fmtSpeed(s.avgSpeed)),
                StatTile('최고 속도', fmtSpeed(s.maxSpeed)),
                StatTile('상승 고도', '${s.gain.round()} m'),
              ],
            ),
            const SizedBox(height: 8),
            Text('고도  (최고 ${s.maxAlt.round()} m)', style: t.titleSmall),
            const SizedBox(height: 8),
            SizedBox(height: 120, width: double.infinity, child: CustomPaint(painter: ElevationChart(_profile))),
            if (a.photos.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('사진 ${a.photos.length}장', style: t.titleSmall),
              const SizedBox(height: 8),
              SizedBox(
                height: 110,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: a.photos.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(File(a.photos[i].path), width: 110, height: 110, fit: BoxFit.cover),
                  ),
                ),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}
