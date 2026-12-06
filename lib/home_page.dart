import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'detail_page.dart';
import 'models.dart';
import 'store.dart';
import 'widgets.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.store, required this.onRecord});
  final ActivityStore store;
  final VoidCallback onRecord; // opens the record tab

  Future<void> _importGpx(BuildContext context) async {
    final path = (await FilePicker.pickFile())?.path;
    if (path == null || !context.mounted) return;
    try {
      final gpx = parseGpx(utf8.decode(await File(path).readAsBytes(), allowMalformed: true));
      final a = Activity(
        id: gpx.points.first.t.millisecondsSinceEpoch.toString(),
        title: gpx.name ?? autoTitle(gpx.points.first.t, ActivityType.hiking),
        type: ActivityType.hiking,
        points: gpx.points,
      );
      await store.save(a);
      if (context.mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => DetailPage(store: store, activity: a)));
      }
    } on FormatException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('가져오지 못했어요: ${e.message}')));
      }
    }
  }

  /// Several days picked from the list become one trip, whose story is one video. The days themselves stay.
  Future<void> _joinDays(BuildContext context) async {
    final picked = <Activity>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          title: const Text('여러 날을 한 여행으로'),
          contentPadding: const EdgeInsets.only(top: 12),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(shrinkWrap: true, children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text('합칠 활동을 고르세요. 날짜순으로 이어서 영상 하나로 만들 수 있어요. 원래 활동은 그대로 남아요.'),
              ),
              for (final a in store.items)
                CheckboxListTile(
                  value: picked.contains(a),
                  onChanged: (v) => setLocal(() => v! ? picked.add(a) : picked.remove(a)),
                  title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${fmtDate(a.start)} · ${fmtDistance(a.stats.distance)}'),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
            FilledButton(
                onPressed: picked.length < 2 ? null : () => Navigator.pop(c, true), child: const Text('합치기')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final trip = joinDays(picked.toList(), 'trip${DateTime.now().millisecondsSinceEpoch}');
      await store.save(trip);
      if (context.mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => DetailPage(store: store, activity: trip)));
      }
    } on FormatException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Wordmark(size: 26),
          actions: [
            IconButton(
              tooltip: '여러 날 합치기',
              icon: const Icon(Icons.merge_rounded),
              onPressed: () => _joinDays(context),
            ),
            IconButton(
              tooltip: 'Google 지도 키',
              icon: const Icon(Icons.key_outlined),
              onPressed: () => showMapsKeyDialog(context),
            ),
            IconButton(
              tooltip: 'GPX 가져오기',
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: () => _importGpx(context),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) => store.items.isEmpty
              ? _empty(context)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: store.items.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, i) => i == 0
                      ? _WeekCard(store.counted)
                      : ActivityCard(
                          activity: store.items[i - 1],
                          onTap: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => DetailPage(store: store, activity: store.items[i - 1]))),
                        ),
                ),
        ),
      );

  Widget _empty(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(
              radius: 48,
              backgroundColor: brand.withValues(alpha: 0.12),
              child: const Icon(Icons.terrain_rounded, size: 48, color: brand),
            ),
            const SizedBox(height: 20),
            Text('첫 활동을 기록해 보세요',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text('달리기·하이킹·자전거 경로를 기록하면\n3D 스토리로 다시 볼 수 있어요.',
                textAlign: TextAlign.center, style: TextStyle(height: 1.5, color: Colors.grey.shade700)),
            const SizedBox(height: 24),
            FilledButton.icon(
                onPressed: onRecord, icon: const Icon(Icons.play_arrow_rounded), label: const Text('기록 시작')),
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () => _importGpx(context),
              icon: const Icon(Icons.file_upload_outlined),
              label: const Text('GPX 파일 가져오기'),
            ),
          ]),
        ),
      );
}

/// This week at a glance.
class _WeekCard extends StatelessWidget {
  const _WeekCard(this.items);
  final Iterable<Activity> items;

  @override
  Widget build(BuildContext context) {
    final from = weekStart(DateTime.now());
    final week = [for (final a in items) if (!a.start.isBefore(from)) a];
    final time = week.fold(Duration.zero, (s, a) => s + a.stats.moving);
    const soft = TextStyle(color: Colors.white70, fontWeight: FontWeight.w700);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [brand, Color(0xFF007A55)]),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('이번 주', style: soft),
            const SizedBox(height: 4),
            Text(fmtDistance(week.fold(0.0, (s, a) => s + a.stats.distance)),
                style: const TextStyle(color: Colors.white, fontSize: 34, height: 1.15, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text(week.isEmpty ? '이번 주 첫 활동을 기록해 보세요' : '활동 ${week.length}회 · ${fmtDuration(time)}',
                style: soft),
          ]),
        ),
        const Icon(Icons.terrain_rounded, size: 76, color: Colors.white24),
      ]),
    );
  }
}

class ActivityCard extends StatelessWidget {
  const ActivityCard({super.key, required this.activity, required this.onTap});
  final Activity activity;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = activity, s = a.stats;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 160,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: Stack(fit: StackFit.expand, children: [
                  DecoratedBox(
                    decoration: thumbBackground,
                    child: CustomPaint(painter: RoutePainter(downsample(a.points, 300))),
                  ),
                  Positioned(left: 12, top: 12, child: Tag(a.kind, icon: typeIcon(a.type))),
                ]),
              ),
              if (a.photos.isNotEmpty)
                SizedBox(
                  width: 130,
                  child: Stack(fit: StackFit.expand, children: [
                    Image.file(File(a.photos.first.path), fit: BoxFit.cover, cacheWidth: 400,
                        errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black12)),
                    if (a.photos.length > 1)
                      Positioned(right: 8, bottom: 8, child: Tag('+${a.photos.length - 1}', icon: Icons.photo)),
                  ]),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
            child: Text(a.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(fmtDate(a.start), style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 16),
            child: Row(children: [
              Expanded(child: StatTile('거리', fmtDistance(s.distance))),
              Expanded(child: StatTile('시간', fmtDuration(s.moving))),
              Expanded(child: StatTile('상승 고도', '${s.gain.round()} m')),
            ]),
          ),
        ]),
      ),
    );
  }
}
