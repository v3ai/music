// Which songs autoplay plays next: YouTube Music's similar songs (its "radio" for the
// song playing), without other songs or versions of the same name, and leaning towards
// what the listener likes.

import '../models.dart';

final _brackets = RegExp(r'\([^)]*\)|\[[^\]]*\]');
final _feat = RegExp(r'\s(feat|ft|featuring)\.?\s.*$');
final _notWord = RegExp(r"[^\p{L}\p{N}]+", unicode: true);
// "Creep - Remastered 2009", "Creep - Official Video"
final _version = RegExp(r'\b(remaster(ed)?|live|version|edit|mix|remix|official|video|audio|lyrics?|acoustic|karaoke|instrumental|mono|stereo|demo)\b');

String _plain(String s) => s.toLowerCase().replaceAll(RegExp("['’]"), '').replaceAll(_notWord, ' ').trim();

/// The name(s) a song goes by, whatever version it is: "Falling Down" for "Falling Down
/// (Bonus Track)", "Falling Down - Live" and "Lil Peep & XXXTENTACION - Falling Down".
/// (An upload by neither artist can't be told apart, so it has both halves.)
Set<String> songNames(Track t) {
  final artists = [for (final a in t.artists) _plain(a.name)].where((a) => a.isNotEmpty);
  final title = t.title.toLowerCase().replaceAll(_brackets, ' ').replaceAll(_feat, ' ');
  var parts = [for (final p in title.split(RegExp(r'\s[-–—|]\s'))) _plain(p)].where((p) => p.isNotEmpty);
  if (parts.isEmpty) parts = [_plain(t.title)].where((p) => p.isNotEmpty); // all in brackets
  // (unless that's all there is: "Live Forever", or a band's song named after itself)
  Iterable<String> without(Iterable<String> ps, bool Function(String) drop) {
    final rest = ps.where((p) => !drop(p));
    return rest.isEmpty ? ps : rest;
  }

  parts = without(parts, (p) => artists.any((a) => '$p '.startsWith('$a ')));
  return without(parts, _version.hasMatch).toSet();
}

/// Whether two songs go by the same name. Two uploads, "Lil Peep - Falling Down" and "Lil
/// Peep - Ghost Girl", share only the artist.
bool sameName(Set<String> a, Set<String> b) => a.isNotEmpty && b.isNotEmpty && (a.containsAll(b) || b.containsAll(a));

Set<String> _artists(Track t) => {for (final a in t.artists) _plain(a.name)}..remove('');

/// Picks songs to play after [seed] from [radio], YouTube Music's similar songs for it
/// (most fitting first).
///
/// Leaves out anything in [queue] and songs with the same name as one there. Artists in
/// [liked] and [played] move their songs up a few places (not [seed]'s own artists, who
/// have plenty already), songs in [justPlayed] go further back, and the same artist
/// twice in a row is avoided when another song fits about as well.
List<Track> similarSongs({
  required Track seed,
  required List<Track> radio,
  List<Track> queue = const [],
  Iterable<Track> liked = const [],
  Iterable<Track> played = const [],
  Set<String> justPlayed = const {},
  int max = 25,
}) {
  final ids = {seed.id, for (final t in queue) t.id};
  final names = [songNames(seed), for (final t in queue) songNames(t)];

  final taste = <String, double>{};
  void likes(Iterable<Track> ts, double much) {
    for (final t in ts) {
      for (final a in _artists(t)) {
        taste[a] = (taste[a] ?? 0) + much;
      }
    }
  }

  likes(liked, 1.5);
  likes(played, .5);
  _artists(seed).forEach(taste.remove);

  final left = <(Track, double)>[]; // and how many places down it is
  for (final t in radio) {
    final n = songNames(t);
    if (ids.contains(t.id) || names.any((o) => sameName(n, o))) continue;
    ids.add(t.id);
    names.add(n);
    var fan = 0.0;
    for (final a in _artists(t)) {
      if ((taste[a] ?? 0) > fan) fan = taste[a]!;
    }
    left.add((t, left.length - fan.clamp(0, 6) + (justPlayed.contains(t.id) ? 20 : 0)));
  }

  final out = <Track>[];
  while (left.isNotEmpty && out.length < max) {
    final last = out.isEmpty ? const <String>{} : _artists(out.last);
    var best = 0;
    var bestAt = double.infinity;
    for (var i = 0; i < left.length; i++) {
      final at = left[i].$2 + (_artists(left[i].$1).any(last.contains) ? 3 : 0);
      if (at < bestAt) (best, bestAt) = (i, at);
    }
    out.add(left.removeAt(best).$1);
  }
  return out;
}
