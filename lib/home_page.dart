import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'detail_page.dart';
import 'models.dart';
import 'store.dart';
import 'widgets.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.store});
  final ActivityStore store;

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

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Doolive', style: TextStyle(fontWeight: FontWeight.w900, color: brand)),
          actions: [
            IconButton(
              tooltip: 'GPX 가져오기',
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: () => _importGpx(context),
            ),
          ],
        ),
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) => store.items.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('아직 활동이 없어요.\n기록 탭에서 시작하거나 GPX 파일을 가져오세요.',
                        textAlign: TextAlign.center, style: TextStyle(height: 1.6)),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: store.items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, i) => ActivityCard(
                    activity: store.items[i],
                    onTap: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => DetailPage(store: store, activity: store.items[i]))),
                  ),
                ),
        ),
      );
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
          ListTile(
            leading: CircleAvatar(
                backgroundColor: brand.withValues(alpha: 0.15), child: Icon(typeIcon(a.type), color: brand)),
            title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('${fmtDate(a.start)} · ${a.type.label}'),
          ),
          SizedBox(
            height: 150,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: Container(
                  color: const Color(0xFFEFF3EE),
                  child: CustomPaint(painter: RoutePainter(downsample(a.points, 300))),
                ),
              ),
              if (a.photos.isNotEmpty)
                SizedBox(
                  width: 130,
                  child: Stack(fit: StackFit.expand, children: [
                    Image.file(File(a.photos.first.path), fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black12)),
                    if (a.photos.length > 1)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Chip(label: Text('+${a.photos.length - 1}'), visualDensity: VisualDensity.compact),
                      ),
                  ]),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              StatTile('거리', fmtDistance(s.distance)),
              StatTile('시간', fmtDuration(s.moving)),
              StatTile('상승 고도', '${s.gain.round()} m'),
            ]),
          ),
        ]),
      ),
    );
  }
}
