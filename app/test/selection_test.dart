import 'package:flutter_test/flutter_test.dart';
import 'package:music/models.dart';
import 'package:music/ui/selection.dart';

List<Track> songs(List<String> ids) => [for (final id in ids) Track(id: id, title: id)];

void main() {
  test('a rebuilt copy of the same list keeps its picks', () {
    final s = TrackSelection();
    final a = songs(['a', 'b', 'c']);
    s.toggle(a[0], a, key: 'liked');
    final rebuilt = songs(['a', 'b', 'c']); // a library change makes a new list
    s.toggle(rebuilt[1], rebuilt, key: 'liked');
    expect(s.count, 2);
    expect(s.tracks.map((t) => t.id), ['a', 'b']);
  });

  test('a different list starts over', () {
    final s = TrackSelection();
    final a = songs(['a', 'b']);
    s.toggle(a[0], a, key: 'liked');
    final other = songs(['x', 'y']);
    s.toggle(other[0], other, key: 'album:1');
    expect(s.tracks.map((t) => t.id), ['x']);
  });

  test('songs that leave the list are let go', () {
    final s = TrackSelection();
    final a = songs(['a', 'b', 'c']);
    s.toggle(a[0], a, key: 'p');
    s.toggle(a[1], a, key: 'p');
    s.refresh('p', songs(['b', 'c'])); // "a" was removed from the playlist
    expect(s.tracks.map((t) => t.id), ['b']);
    s.refresh('p', songs(['c']));
    expect(s.active, false);
  });

  test('a cancelled selection leaves no Shift-click anchor', () {
    final s = TrackSelection();
    final a = songs(['a', 'b', 'c', 'd']);
    s.toggle(a[0], a, key: 'p');
    s.clear();
    s.range(a[3], a, key: 'p');
    expect(s.tracks.map((t) => t.id), ['d']);
  });

  test('unpicking the last song ends picking', () {
    final s = TrackSelection();
    final a = songs(['a']);
    s.toggle(a[0], a, key: 'p');
    s.toggle(a[0], a, key: 'p');
    expect(s.active, false);
  });
}
