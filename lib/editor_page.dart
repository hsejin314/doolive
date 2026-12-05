import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'replay_page.dart';
import 'store.dart';
import 'widgets.dart';

/// Where a finished activity becomes a video: choose its photos and where on the route each one shows,
/// tune the story, then preview it or record it. Every change is saved with the activity straight away.
class EditorPage extends StatefulWidget {
  const EditorPage({super.key, required this.store, required this.activity});
  final ActivityStore store;
  final Activity activity;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  static const _exif = MethodChannel('doolive/photos');

  Activity get a => widget.activity;
  late final _route = RoutePath(a.points);
  late final _thumb = downsample(a.points, 300);

  void _changed() {
    if (mounted) setState(() {});
    widget.store.save(a);
  }

  void _put(String photo, double d) {
    final p = _route.at(d);
    a.photos
      ..add(PhotoMoment(photo, p.lat, p.lng, p.t))
      ..sort((x, y) => x.t.compareTo(y.t));
  }

  Future<void> _add() async {
    // Not FileType.image: that opens Android's photo picker, which hands photos over without their GPS position.
    final picked = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif']);
    var added = 0, auto = 0;
    for (final f in picked) {
      if (f.path == null) continue;
      final photo = await widget.store.keepPhoto(f.path!);
      final exif = await _exif.invokeMapMethod<String, dynamic>('exif', photo) ?? const {};
      final i = placePhoto(a.points,
          lat: exif['lat'] as double?, lng: exif['lng'] as double?, t: parseExifTime(exif['time'] as String?));
      // The photo doesn't say where it belongs: ask.
      final d = i != null ? _route.cum[i] : (mounted ? await _pickSpot(photo) : null);
      if (d == null) {
        await File(photo).delete();
        continue;
      }
      _put(photo, d);
      added++;
      if (i != null) auto++;
    }
    if (added == 0) return;
    _changed();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('사진 $added장을 넣었어요${auto > 0 ? ' · $auto장은 찍은 위치와 시각에 맞춰 자동으로 놓았어요' : ''}')));
  }

  Future<void> _move(PhotoMoment p) async {
    final d = await _pickSpot(p.path, from: _route.distanceAt(p.t));
    if (d == null || !mounted) return;
    if (d < 0 && !await confirm(context, '이 사진을 활동에서 뺄까요? 기록 중에 찍은 사진은 되돌릴 수 없어요.', '빼기')) return;
    a.photos.remove(p);
    if (d < 0) {
      final f = File(p.path);
      if (await f.exists()) await f.delete();
    } else {
      _put(p.path, d);
    }
    _changed();
  }

  /// Bottom sheet for sliding a photo along the route. Gives the distance chosen, a negative number for
  /// "take this photo out" (offered only for a photo already on the route, [from]), or null when dismissed.
  Future<double?> _pickSpot(String photo, {double? from}) {
    var d = from ?? _route.length / 2;
    return showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (c) => StatefulBuilder(builder: (c, setLocal) {
        final p = _route.at(d);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                _Photo(photo, 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(from == null ? '위치 정보가 없는 사진이에요' : '사진 위치',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('막대를 움직여 영상에서 이 사진이 나올 곳을 정해 주세요.',
                        style: TextStyle(fontSize: 13, color: Colors.grey.shade700)),
                  ]),
                ),
              ]),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: DecoratedBox(
                  decoration: thumbBackground,
                  child: SizedBox(
                    height: 200,
                    width: double.infinity,
                    child: CustomPaint(
                        painter: RoutePainter(_thumb, marks: [PhotoMoment(photo, p.lat, p.lng, p.t)])),
                  ),
                ),
              ),
              Slider(value: d, max: _route.length, onChanged: (v) => setLocal(() => d = v)),
              Text('출발 후 ${fmtDistance(d)} · ${_clock(p.t)}', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Row(children: [
                if (from != null)
                  TextButton(
                    onPressed: () => Navigator.pop(c, -1.0),
                    style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
                    child: const Text('사진 빼기'),
                  ),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(c, d), child: Text(from == null ? '여기에 넣기' : '여기로 옮기기')),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  void _play({bool record = false}) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => ReplayPage(activity: a, record: record)));

  @override
  Widget build(BuildContext context) {
    final o = a.story;
    const bold = TextStyle(fontWeight: FontWeight.w800);
    final soft = TextStyle(fontSize: 13, color: Colors.grey.shade700);
    Widget choice(String label, double value, Map<double, String> options, ValueChanged<double> set) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: bold),
          const SizedBox(height: 8),
          SegmentedButton<double>(
            segments: [for (final e in options.entries) ButtonSegment(value: e.key, label: Text(e.value))],
            selected: {value},
            showSelectedIcon: false,
            onSelectionChanged: (s) {
              set(s.first);
              _changed();
            },
          ),
        ]);

    return Scaffold(
      appBar: AppBar(title: const Text('영상 만들기')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: DecoratedBox(
            decoration: thumbBackground,
            // A fresh list each time, so the painter sees photos coming and going.
            child: SizedBox(height: 180, child: CustomPaint(painter: RoutePainter(_thumb, marks: List.of(a.photos)))),
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text('사진 ${a.photos.length}장', style: bold.copyWith(fontSize: 16))),
          TextButton.icon(
              onPressed: _add, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('사진 추가')),
        ]),
        if (a.photos.isEmpty)
          Text('갤러리에서 사진을 고르면 찍은 위치와 시각을 읽어 경로 위에 자동으로 놓아요. 위치 정보가 없는 사진은 놓을 곳을 직접 정할 수 있어요.',
              style: soft.copyWith(height: 1.5))
        else
          SizedBox(
            height: 122,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: a.photos.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final p = a.photos[i];
                return GestureDetector(
                  onTap: () => _move(p),
                  child: Column(children: [
                    _Photo(p.path, 96),
                    const SizedBox(height: 6),
                    Text(fmtDistance(_route.distanceAt(p.t)), style: soft),
                  ]),
                );
              },
            ),
          ),
        if (a.photos.isNotEmpty) Text('사진을 누르면 나올 곳을 옮기거나 뺄 수 있어요.', style: soft),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('사진 보여 주는 시간', style: bold),
                Text('${o.photoSeconds.toStringAsFixed(1)}초', style: bold.copyWith(color: brand)),
              ]),
              Slider(
                value: o.photoSeconds,
                min: 1,
                max: 8,
                divisions: 14,
                onChanged: (v) => setState(() => o.photoSeconds = v),
                onChangeEnd: (_) => _changed(),
              ),
              choice('경로 재생 속도', o.speed, {0.5: '0.5×', 1: '1×', 1.5: '1.5×', 2: '2×', 3: '3×'},
                  (v) => o.speed = v),
              const SizedBox(height: 16),
              choice('카메라 거리', o.zoom, {0.7: '가깝게', 1: '보통', 1.5: '멀리'}, (v) => o.zoom = v),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('하이라이트 표시', style: bold.copyWith(fontSize: 14)), // a list tile's own size is bigger
                subtitle: Text('최고 지점과 최고 속도를 알려 줘요', style: soft),
                value: o.badges,
                onChanged: (v) {
                  o.badges = v;
                  _changed();
                },
              ),
              const Divider(height: 24),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('예상 영상 길이', style: bold),
                Text('약 ${fmtDuration(ReplayPage.lengthOf(a))}', style: bold),
              ]),
            ]),
          ),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _play,
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('미리 보기'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                  onPressed: () => _play(record: true),
                  icon: const Icon(Icons.videocam_rounded),
                  label: const Text('영상으로 저장')),
            ),
          ]),
        ),
      ),
    );
  }
}

String _clock(DateTime t) => fmtDate(t).split(' ').last;

/// Square photo thumbnail with rounded corners.
class _Photo extends StatelessWidget {
  const _Photo(this.path, this.size);
  final String path;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.file(File(path),
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: 300,
            errorBuilder: (_, _, _) => SizedBox.square(dimension: size, child: const ColoredBox(color: Colors.black12))),
      );
}
