import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'app.dart';
import '../ui/pages/search.dart';
import 'web.dart';

/// For automated tests of the web app (opened with `?test`): `window.musicTest(cmd,
/// arg)` reports what's playing and where things are on screen, so a test can tap
/// them like a person would (see tool/ui_test.py).
void installTestHooks() {
  final errors = <String>[];
  final flutterError = FlutterError.onError;
  FlutterError.onError = (d) {
    errors.add(d.exceptionAsString());
    flutterError?.call(d);
  };
  final platformError = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (e, s) {
    errors.add('$e');
    return platformError?.call(e, s) ?? false;
  };
  App.player.errors.listen((e) => errors.add('player: $e'));

  exposeTest((cmd, arg) {
    switch (cmd) {
      case 'find':
        return jsonEncode(_find(arg));
      case 'texts':
        return jsonEncode(_find(null));
      case 'state':
        final p = App.player, t = p.current;
        return jsonEncode({
          'id': t?.id,
          'title': t?.title,
          'playing': p.playing,
          'loading': p.loading,
          'position': p.position.inMilliseconds,
          'duration': p.audio.duration == null ? null : p.duration.inMilliseconds,
          'rawDuration': p.audio.duration?.inMilliseconds,
          'knownDuration': t?.duration,
          'index': p.index,
          'queue': p.queue.length,
          'next': p.upNext.take(3).map((t) => t.title).toList(),
          'liked': t != null && App.lib.isLiked(t.id),
          'errors': errors,
          'debug': p.debugState,
        });
      case 'playBare': // a song with no length known, as some lists give them
        App.player.playTrack(Track(id: arg, title: 'Test $arg', artists: const []));
        return '"ok"';
      case 'search':
        final f = SearchPage.testSearch;
        if (f == null) return '"no search page"';
        f(arg);
        return '"ok"';
      case 'seekEnd':
        final d = App.player.audio.duration == null ? null : App.player.duration;
        if (d != null) App.player.audio.seek(d - Duration(seconds: int.tryParse(arg) ?? 5));
        return '"ok"';
    }
    return 'unknown command';
  });
}

/// Visible texts, tooltips and icon labels matching [q] (exactly, or containing it if
/// it starts with ~), or all of them if [q] is null, top to bottom.
List<Map<String, Object>> _find(String? q) {
  final contains = q != null && q.startsWith('~');
  final s = contains ? q.substring(1) : q;
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  final screen = view == null ? Size.zero : view.physicalSize / view.devicePixelRatio;
  final out = <Map<String, Object>>[];
  final seen = <String>{};

  bool onScreen(Offset p) => view != null && p.dx >= 0 && p.dy >= 0 && p.dx <= screen.width && p.dy <= screen.height;
  // drawn on top, where a tap lands (not under another screen or a sheet)
  bool onTop(RenderBox ro, Offset p) {
    final r = HitTestResult();
    WidgetsBinding.instance.hitTestInView(r, p, view!.viewId);
    return r.path.any((e) => e.target == ro);
  }

  void visit(Element e) {
    final w = e.widget;
    final label = switch (w) {
      Text() => w.data ?? w.textSpan?.toPlainText(),
      RichText() => w.text.toPlainText(),
      Tooltip() => w.message,
      Icon() => w.semanticLabel,
      _ => null,
    };
    if (label != null && label.isNotEmpty && (s == null || (contains ? label.contains(s) : label == s))) {
      final ro = e.findRenderObject();
      if (ro is RenderBox && ro.attached && ro.hasSize) {
        final o = ro.localToGlobal(Offset.zero);
        final c = o + ro.size.center(Offset.zero);
        final key = '$label@${o.dx.round()},${o.dy.round()}';
        if (seen.add(key) && onScreen(c)) {
          out.add({'text': label, 'x': c.dx, 'y': c.dy, 'w': ro.size.width, 'h': ro.size.height, 'top': onTop(ro, c)});
        }
      }
    }
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  out.sort((a, b) => (a['y'] as double).compareTo(b['y'] as double));
  return out;
}
