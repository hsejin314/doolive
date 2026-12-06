import 'dart:math' as math;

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

  DateTime? _from(DateTime now) => switch (period) {
        Period.week => weekStart(now),
        Period.month => DateTime(now.year, now.month),
        Period.year => DateTime(now.year),
        Period.all => null,
      };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('통계')),
        body: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final now = DateTime.now(), from = _from(now);
            final list = [for (final a in widget.store.counted) if (from == null || !a.start.isBefore(from)) a];
            double dist(Iterable<Activity> xs) => xs.fold(0.0, (s, a) => s + a.stats.distance);
            final time = list.fold(Duration.zero, (s, a) => s + a.stats.moving);
            final gain = list.fold(0.0, (s, a) => s + a.stats.gain);
            const bold = TextStyle(fontWeight: FontWeight.w800);
            return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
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
              Row(children: [
                Expanded(child: _StatCard(Icons.flag_rounded, '활동', '${list.length}회')),
                const SizedBox(width: 12),
                Expanded(child: _StatCard(Icons.route_rounded, '거리', fmtDistance(dist(list)))),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _StatCard(Icons.timer_outlined, '이동 시간', fmtDuration(time))),
                const SizedBox(width: 12),
                Expanded(child: _StatCard(Icons.terrain_rounded, '상승 고도', '${gain.round()} m')),
              ]),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('최근 8주 거리 (km)', style: bold),
                    const SizedBox(height: 12),
                    SizedBox(height: 120, child: _Bars(weeklyDistance(widget.store.counted, now))),
                  ]),
                ),
              ),
              if (list.isNotEmpty) ...[
                const SizedBox(height: 12),
                Card(
                  child: Column(children: [
                    for (final t in ActivityType.values)
                      if (list.any((a) => a.type == t))
                        ListTile(
                          leading: CircleAvatar(
                              backgroundColor: brand.withValues(alpha: 0.12), child: Icon(typeIcon(t), color: brand)),
                          title: Text(t.label, style: bold),
                          subtitle: Text('${list.where((a) => a.type == t).length}회'),
                          trailing: Text(fmtDistance(dist(list.where((a) => a.type == t))),
                              style: bold.copyWith(fontSize: 15)),
                        ),
                  ]),
                ),
              ],
            ]);
          },
        ),
      );
}

class _StatCard extends StatelessWidget {
  const _StatCard(this.icon, this.label, this.value);
  final IconData icon;
  final String label, value;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: brand),
            const SizedBox(height: 10),
            Text(value,
                // One line height for Latin and Korean values, so cards side by side are equally tall.
                strutStyle: const StrutStyle(fontSize: 24, height: 1.3, forceStrutHeight: true),
                style: const TextStyle(
                    fontSize: 24, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
            Text(label, style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
          ]),
        ),
      );
}

/// Distance per week as bars, oldest first; the last bar (this week) is the bright one.
class _Bars extends StatelessWidget {
  const _Bars(this.metres);
  final List<double> metres;

  @override
  Widget build(BuildContext context) {
    final top = metres.fold(1.0, math.max); // never 0, so an empty chart doesn't divide by it
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (final (i, m) in metres.indexed)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (m > 0)
                Text((m / 1000).toStringAsFixed(1), style: TextStyle(fontSize: 10, color: Colors.grey.shade700)),
              const SizedBox(height: 4),
              Container(
                height: math.max(4, 90 * m / top),
                decoration: BoxDecoration(
                  color: i == metres.length - 1 ? brand : brand.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ]),
          ),
        ),
    ]);
  }
}
