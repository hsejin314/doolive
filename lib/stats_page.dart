import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'widgets.dart';

enum Period { week, month, year, all }

class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.store});
  final ActivityStore store;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  var period = Period.week;

  DateTime? _from(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    return switch (period) {
      Period.week => today.subtract(Duration(days: today.weekday - 1)), // since Monday
      Period.month => DateTime(now.year, now.month),
      Period.year => DateTime(now.year),
      Period.all => null,
    };
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('통계')),
        body: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final from = _from(DateTime.now());
            final list = [for (final a in widget.store.items) if (from == null || !a.start.isBefore(from)) a];
            double dist(Iterable<Activity> xs) => xs.fold(0.0, (s, a) => s + a.stats.distance);
            final time = list.fold(Duration.zero, (s, a) => s + a.stats.moving);
            final gain = list.fold(0.0, (s, a) => s + a.stats.gain);
            return ListView(padding: const EdgeInsets.all(16), children: [
              SegmentedButton<Period>(
                segments: const [
                  ButtonSegment(value: Period.week, label: Text('이번 주')),
                  ButtonSegment(value: Period.month, label: Text('이번 달')),
                  ButtonSegment(value: Period.year, label: Text('올해')),
                  ButtonSegment(value: Period.all, label: Text('전체')),
                ],
                selected: {period},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => period = s.first),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.2,
                    children: [
                      StatTile('활동', '${list.length}회', big: true),
                      StatTile('거리', fmtDistance(dist(list)), big: true),
                      StatTile('이동 시간', fmtDuration(time), big: true),
                      StatTile('상승 고도', '${gain.round()} m', big: true),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final t in ActivityType.values)
                if (list.any((a) => a.type == t))
                  ListTile(
                    leading: Icon(typeIcon(t), color: brand),
                    title: Text(t.label),
                    subtitle: Text('${list.where((a) => a.type == t).length}회'),
                    trailing: Text(fmtDistance(dist(list.where((a) => a.type == t))),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
            ]);
          },
        ),
      );
}
