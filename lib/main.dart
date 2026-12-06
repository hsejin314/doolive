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
  await loadMapsKey();
  runApp(DooliveApp(store: store));
}

const _page = Color(0xFFF3F5F4); // behind the white cards

/// The whole look in one place: white rounded cards on a light grey page, green accents.
final _theme = ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: brand, primary: brand, surface: Colors.white),
  scaffoldBackgroundColor: _page,
  appBarTheme: const AppBarTheme(
    backgroundColor: _page,
    surfaceTintColor: Colors.transparent,
    scrolledUnderElevation: 0,
    titleTextStyle: TextStyle(color: Colors.black87, fontSize: 20, fontWeight: FontWeight.w800),
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
  ),
  navigationBarTheme: NavigationBarThemeData(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    height: 68,
    indicatorColor: brand.withValues(alpha: 0.14),
    iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(color: s.contains(WidgetState.selected) ? brand : Colors.black45)),
    labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
        fontSize: 12, fontWeight: FontWeight.w700, color: s.contains(WidgetState.selected) ? brand : Colors.black45)),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(64, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
    ),
  ),
  chipTheme: const ChipThemeData(
    backgroundColor: Colors.white,
    selectedColor: Color(0xFFCDEEDF),
    showCheckmark: false,
    side: BorderSide(color: Color(0x1F000000)),
    shape: StadiumBorder(),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
  ),
  snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
);

class DooliveApp extends StatelessWidget {
  const DooliveApp({super.key, required this.store});
  final ActivityStore store;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Doolive',
        debugShowCheckedModeBanner: false,
        theme: _theme,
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
          HomePage(store: widget.store, onRecord: () => setState(() => tab = 1)),
          RecordPage(recorder: recorder, store: widget.store, onSaved: () => setState(() => tab = 0)),
          StatsPage(store: widget.store),
        ]),
        bottomNavigationBar: ListenableBuilder(
          listenable: recorder,
          builder: (context, _) => NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: [
              const NavigationDestination(
                  icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: '홈'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: recorder.state != RecState.idle,
                  backgroundColor: Colors.red,
                  child: const Icon(Icons.radio_button_checked),
                ),
                label: '기록',
              ),
              const NavigationDestination(
                  icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart_rounded), label: '통계'),
            ],
          ),
        ),
      );
}
