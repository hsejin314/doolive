import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Sends one command to the map (`setCamera`, `flyTo`, `reset`, ...). Completes when the map has taken it.
typedef MapCommand = Future<void> Function(String method, Object? args);

/// Keyless 3D map for the story: MapLibre GL JS in a WebView (assets/story_map.html) with free
/// OpenFreeMap map tiles and AWS terrain tiles. Works anywhere WebGL does, including the emulator.
class StoryMap extends StatefulWidget {
  const StoryMap({super.key, required this.path, required this.color, required this.onReady, required this.onError});

  /// [[lat, lng, 1 where a later day of a trip starts (no route is drawn to it from the point before) or 0], ...];
  /// `setCamera` positions are (fractional) indexes into this list.
  final List<List<double>> path;
  final Color color;
  final void Function(MapCommand send) onReady;
  final void Function(String message) onError;

  @override
  State<StoryMap> createState() => _StoryMapState();
}

class _StoryMapState extends State<StoryMap> {
  late final WebViewController _web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(const Color(0xFFCFD8DC))
    ..addJavaScriptChannel('Doolive', onMessageReceived: _onMessage)
    ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) => _init()))
    ..loadFlutterAsset('assets/story_map.html');

  Future<void> _init() {
    final hex = '#${(widget.color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    return _web.runJavaScript('init(${jsonEncode(widget.path)}, "$hex")');
  }

  void _onMessage(JavaScriptMessage m) {
    final msg = jsonDecode(m.message) as Map<String, dynamic>;
    switch (msg['type']) {
      case 'ready':
        widget.onReady(_send);
      case 'error':
        widget.onError(msg['data'] as String);
    }
  }

  final _queue = <(String, Object?, Completer<void>)>[];
  bool _sending = false;

  /// One call into the page at a time; the future completes once the page has run it. A newer `setCamera`
  /// replaces one still waiting, so a slow WebView skips targets instead of building a backlog that leaves the
  /// camera seconds behind the story.
  Future<void> _send(String method, Object? args) {
    if (method == 'setCamera') _queue.removeWhere((c) => c.$1 == method);
    final done = Completer<void>();
    _queue.add((method, args, done));
    if (!_sending) _drain();
    return done.future;
  }

  Future<void> _drain() async {
    _sending = true;
    while (_queue.isNotEmpty) {
      final (m, a, done) = _queue.removeAt(0);
      try {
        await _web.runJavaScript('cmd(${jsonEncode(m)}, ${jsonEncode(a)})');
      } catch (e) {
        debugPrint('story map $m: $e');
      }
      done.complete();
    }
    _sending = false;
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _web);
}
