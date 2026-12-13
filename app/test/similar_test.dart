import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/similar.dart';
import 'package:music/models.dart';

Track _t(String title, String artists, [String? id]) =>
    Track(id: id ?? '$title/$artists', title: title, artists: [for (final a in artists.split(', ')) ArtistRef(a)]);

List<String> _names(List<Track> ts) => [for (final t in ts) t.title];

void main() {
  test('a song’s name, whatever the version', () {
    const down = {'falling down'};
    expect(songNames(_t('Falling Down', 'Kyng')), down);
    expect(songNames(_t('Falling Down (Bonus Track)', 'Lil Peep, XXXTENTACION')), down);
    expect(songNames(_t('Falling Down (feat. AIDA)', 'MODИС')), down);
    expect(songNames(_t('Falling Down ft. Somebody', 'X')), down);
    expect(songNames(_t('Falling Down - Remastered 2009', 'Oasis')), down);
    expect(songNames(_t('Lil Peep & XXXTENTACION - Falling Down', 'Lil Peep')), down);
    expect(songNames(_t('Lil Peep - Falling Down (Official Video)', 'Some Channel')), contains('falling down'));
  });

  test('names that look like something else', () {
    expect(songNames(_t('Live Forever', 'Oasis')), {'live forever'});
    expect(songNames(_t('Live Forever - Oasis', 'Oasis')), {'live forever'});
    expect(songNames(_t('Video Killed the Radio Star', 'The Buggles')), {'video killed the radio star'});
    expect(songNames(_t('Black Sabbath', 'Black Sabbath')), {'black sabbath'});
    expect(songNames(_t('Down', 'Down')), {'down'});
    expect(songNames(_t('(sic)', 'Slipknot')), {'sic'});
    expect(songNames(_t("Don't Stop", 'A')), songNames(_t('Don’t Stop', 'B')));
    expect(songNames(_t('夜に駆ける', 'YOASOBI')), {'夜に駆ける'});
    expect(songNames(_t('???', 'X')), isEmpty);
  });

  final seed = _t('Falling Down (Bonus Track)', 'Lil Peep, XXXTENTACION', 'seed');

  test('no other songs or versions of the same name, nothing twice', () {
    final got = similarSongs(seed: seed, radio: [
      seed,
      _t('Falling Down', 'Kyng'),
      _t('Teen Romance', 'Lil Peep'),
      _t('Lil Peep - Falling Down (Lyrics)', 'Some Channel'),
      _t('Creep', 'Radiohead'),
      _t('Creep (Karaoke Version)', 'Karaoke Channel'),
      _t('505', 'Arctic Monkeys', 'queued'),
    ], queue: [seed, _t('505', 'Arctic Monkeys', 'queued')]);
    expect(_names(got), ['Teen Romance', 'Creep']);
  });

  test('different songs in uploads named after the same artist', () {
    final up = _t('Lil Peep - Falling Down (Lyrics)', 'Some Channel');
    final got = similarSongs(seed: up, radio: [_t('Lil Peep - Ghost Girl', 'Other Channel'), _t('Falling Down', 'Kyng'), _t('Lil Peep - Falling Down', 'Third Channel')]);
    expect(_names(got), ['Lil Peep - Ghost Girl']);
  });

  test('songs without a readable name are kept', () {
    final got = similarSongs(seed: _t('???', 'A'), radio: [_t('!!!', 'B'), _t('...', 'C')]);
    expect(got, hasLength(2));
  });

  final radio = [for (var i = 0; i < 12; i++) _t('Song $i', 'Artist $i')];

  test('YouTube’s order, with nothing known about the listener', () {
    expect(similarSongs(seed: seed, radio: radio), radio);
    expect(similarSongs(seed: seed, radio: radio, max: 3), radio.take(3));
  });

  test('artists they like come sooner, but not from the far end', () {
    final got = similarSongs(seed: seed, radio: radio, liked: [for (var i = 0; i < 30; i++) _t('Liked $i', 'artist 8')]);
    expect(_names(got).indexOf('Song 8'), inInclusiveRange(1, 3));
    expect(got.first.title, 'Song 0');
  });

  test('the song’s own artists get no head start', () {
    final r = [...radio.take(5), _t('Ghost Girl', 'Lil Peep')];
    expect(similarSongs(seed: seed, radio: r, liked: [for (var i = 0; i < 30; i++) _t('L$i', 'Lil Peep')]), r);
  });

  test('songs just heard come last', () {
    final got = similarSongs(seed: seed, radio: radio, justPlayed: {radio[0].id, radio[1].id});
    expect(_names(got).first, 'Song 2');
    expect(_names(got).sublist(10), ['Song 0', 'Song 1']);
  });

  test('not the same artist twice in a row, if another song fits', () {
    final got = similarSongs(seed: seed, radio: [_t('A', 'X'), _t('B', 'X'), _t('C', 'Y')]);
    expect(_names(got), ['A', 'C', 'B']);
    expect(_names(similarSongs(seed: seed, radio: [_t('A', 'X'), _t('B', 'X')])), ['A', 'B']);
  });
}
