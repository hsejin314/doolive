import 'package:flutter/material.dart';

import 'home_page.dart';
import 'record_page.dart';
import 'stats_page.dart';
import 'store.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = ActivityStore();
  await store.load();
  runApp(DooliveApp(store: store));
}

class DooliveApp extends StatelessWidget {
  const DooliveApp({super.key, required this.store});
  final ActivityStore store;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Doolive',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: brand, useMaterial3: true),
        home: Shell(store: store),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.store});
  final ActivityStore store;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final recorder = Recorder();
  var tab = 0;

  @override
  void dispose() {
    recorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: tab, children: [
          HomePage(store: widget.store),
          RecordPage(recorder: recorder, store: widget.store, onSaved: () => setState(() => tab = 0)),
          StatsPage(store: widget.store),
        ]),
        bottomNavigationBar: ListenableBuilder(
          listenable: recorder,
          builder: (context, _) => NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: [
              const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '홈'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: recorder.state != RecState.idle,
                  backgroundColor: Colors.red,
                  child: const Icon(Icons.radio_button_checked),
                ),
                label: '기록',
              ),
              const NavigationDestination(
                  icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart), label: '통계'),
            ],
          ),
        ),
      );
}
