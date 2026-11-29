import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/images.dart';
import '../models.dart' show artUrl;

/// A cover's main color, dark enough for white text on it: the backgrounds behind the
/// player and album pages take it on.
class ArtColor {
  static final _known = <String, Color>{};
  static final _busy = <String, Future<Color?>>{};

  static Color? known(String? url) => url == null ? null : _known[url];

  static Future<Color?> of(String? url) {
    if (url == null) return Future.value(null);
    final k = _known[url];
    if (k != null) return Future.value(k);
    return _busy[url] ??= _work(url).then((c) {
      _busy.remove(url);
      if (c != null) _known[url] = c;
      return c;
    });
  }

  static Future<Color?> _work(String url) async {
    final u = artUrl(url, 60);
    if (u == null) return null;
    final done = Completer<ui.Image?>();
    final stream = NetArt(u).resolve(ImageConfiguration.empty);
    late final ImageStreamListener l;
    l = ImageStreamListener((info, _) {
      if (!done.isCompleted) done.complete(info.image.clone());
      stream.removeListener(l);
    }, onError: (_, _) {
      if (!done.isCompleted) done.complete(null);
      stream.removeListener(l);
    });
    stream.addListener(l);
    final img = await done.future.timeout(const Duration(seconds: 15), onTimeout: () => null);
    if (img == null) return null;
    try {
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return pick(data.buffer.asUint8List(), img.width * img.height);
    } finally {
      img.dispose();
    }
  }

  /// The most common lively hue in [rgba] (or the average, for black-and-white
  /// covers), as a color that white text reads well on.
  static Color? pick(List<int> rgba, int pixels) {
    if (pixels == 0) return null;
    const bins = 18;
    final weight = List.filled(bins, 0.0), r = List.filled(bins, 0.0), g = List.filled(bins, 0.0), b = List.filled(bins, 0.0);
    var ar = 0.0, ag = 0.0, ab = 0.0, lively = 0.0;
    final step = pixels > 4000 ? pixels ~/ 4000 : 1;
    var n = 0;
    for (var i = 0; i < pixels; i += step) {
      final pr = rgba[i * 4], pg = rgba[i * 4 + 1], pb = rgba[i * 4 + 2];
      ar += pr;
      ag += pg;
      ab += pb;
      n++;
      final hsv = HSVColor.fromColor(Color.fromARGB(255, pr, pg, pb));
      if (hsv.saturation < .2 || hsv.value < .15) continue;
      final w = hsv.saturation * hsv.value;
      final bin = (hsv.hue / 360 * bins).floor() % bins;
      weight[bin] += w;
      r[bin] += pr * w;
      g[bin] += pg * w;
      b[bin] += pb * w;
      lively += w;
    }
    Color c;
    var best = 0;
    for (var i = 1; i < bins; i++) {
      if (weight[i] > weight[best]) best = i;
    }
    if (lively / n > .04 && weight[best] > 0) {
      final w = weight[best];
      c = Color.fromARGB(255, (r[best] / w).round(), (g[best] / w).round(), (b[best] / w).round());
    } else {
      c = Color.fromARGB(255, (ar / n).round(), (ag / n).round(), (ab / n).round());
    }
    final hsl = HSLColor.fromColor(c);
    return hsl.withSaturation(hsl.saturation.clamp(0, .7)).withLightness(hsl.lightness.clamp(.2, .36)).toColor();
  }
}

/// Builds with the color of [url]'s cover, fading when it changes (grey until known).
class ArtTint extends StatefulWidget {
  const ArtTint(this.url, {super.key, required this.builder, this.fallback = const Color(0xFF3A3A3A)});
  final String? url;
  final Color fallback;
  final Widget Function(BuildContext context, Color color) builder;

  @override
  State<ArtTint> createState() => _ArtTintState();
}

class _ArtTintState extends State<ArtTint> {
  late Color _color = ArtColor.known(widget.url) ?? widget.fallback;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(ArtTint old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _fetch();
  }

  void _fetch() {
    final url = widget.url;
    ArtColor.of(url).then((c) {
      if (mounted && url == widget.url && c != null && c != _color) setState(() => _color = c);
    });
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: _color),
        duration: const Duration(milliseconds: 450),
        builder: (c, v, _) => widget.builder(c, v ?? _color),
      );
}
