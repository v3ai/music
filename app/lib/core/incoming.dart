import 'dart:async';

import 'package:flutter/services.dart';

/// Links and playlist files handed to the app from outside: a v3ai-music:// link
/// from the website, "Share → music" or "Open with music" on Android, or a link
/// given to a second launch on the desktop (passed on to this copy).
class Incoming {
  static const _channel = MethodChannel('music/links');
  static final _queue = <String>[];
  static void Function(String)? _handler;
  static String? _last;
  static DateTime _lastAt = DateTime(2000);

  static void start(List<String> args) {
    for (final a in args) {
      if (a.contains('://')) _add(a);
    }
    _channel.setMethodCallHandler((c) async {
      if (c.method == 'incoming') await _pull();
      return null;
    });
    _pull();
  }

  static Future<void> _pull() async {
    try {
      final got = await _channel.invokeListMethod<Object?>('incoming');
      for (final s in got ?? const []) {
        if (s != null) _add('$s');
      }
    } catch (_) {
      // platform without the channel
    }
  }

  static void _add(String s) {
    s = s.trim();
    if (s.isEmpty) return;
    // the same link can arrive twice (command line and the platform's own event)
    final now = DateTime.now();
    if (s == _last && now.difference(_lastAt).inSeconds < 10) return;
    _last = s;
    _lastAt = now;
    if (_handler != null) {
      _handler!(s);
    } else {
      _queue.add(s);
    }
  }

  /// The UI's handler; gets anything that arrived before it was ready, too.
  static void listen(void Function(String) handler) {
    _handler = handler;
    final early = List.of(_queue);
    _queue.clear();
    early.forEach(handler);
  }
}
