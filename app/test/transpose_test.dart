import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/transpose.dart';

void main() {
  test('chords', () {
    expect(transposeChord('G', 2), 'A');
    expect(transposeChord('F#m7/C#', 2, spelling: 1), 'G#m7/D#');
    expect(transposeChord('Bb', 1, spelling: -1), 'B');
    expect(transposeChord('C', -1), 'B');
    expect(transposeChord('C', 1, spelling: -1), 'Db');
    expect(transposeChord('Am', 3), 'Cm');
    expect(transposeChord('N.C.', 3), 'N.C.');
    expect(transposeChord('Dsus4', 12), 'Dsus4');
  });

  test('chord lines keep their columns', () {
    const s = '[ch]C[/ch]       [ch]G[/ch]    [ch]Am[/ch]\nHello there my friend';
    final t = transposeSheet(s, 1);
    expect(t, '[ch]C#[/ch]      [ch]Ab[/ch]   [ch]Bbm[/ch]\nHello there my friend');
    final plain = t.split('\n').first.replaceAll(RegExp(r'\[/?ch\]'), '');
    final orig = s.split('\n').first.replaceAll(RegExp(r'\[/?ch\]'), '');
    expect(plain.indexOf('Ab'), orig.indexOf('G'));
    expect(plain.indexOf('Bbm'), orig.indexOf('Am'));
    // shorter names leave the gap
    expect(transposeSheet('[ch]C#[/ch] x', -1), '[ch]C[/ch]  x');
    // a long name right before a word still leaves a space
    expect(transposeSheet('[ch]C[/ch] [ch]G[/ch]', 1), '[ch]C#[/ch] [ch]Ab[/ch]');
  });

  test('tabs with Windows line endings', () {
    expect(transposeSheet('[tab]e|-3-5-|\r\nB|-0---|[/tab]\r\n', 2), '[tab]e|-5-7-|\nB|-2---|[/tab]\n');
  });

  test('tabs', () {
    const tab = '[tab]e|---0---3---|\nB|--1--10h12-|[/tab]';
    final t = transposeSheet(tab, 2);
    expect(t, '[tab]e|---2---5---|\nB|--3--12h14-|[/tab]');
    // 9 → 11 takes the dash after it; strings stay the same length
    final a = transposeSheet('e|--9--|\nB|--7--|', 2).split('\n');
    expect(a[0], 'e|--11-|');
    expect(a[0].length, a[1].length);
    // below 0 goes up an octave
    expect(transposeSheet('e|--0--|', -2), 'e|--10-|');
    // string names don't change
    expect(transposeSheet('D|--0--|', 1), 'D|--1--|');
  });

  test('tabs: separators, alignment and things that are not frets', () {
    // a single dash between notes is kept
    expect(transposeSheet('e|-7-9-10-12-|', 1), 'e|-8-10-11-13-|');
    expect(transposeSheet('e|--8-9--|', 2), 'e|--10-11-|');
    // longer and shorter frets are made up in the next dashes, so strings line up
    final up = transposeSheet('e|--9h10--|\nB|--5h7---|', 2).split('\n');
    expect(up[0].length, up[1].length);
    expect(transposeSheet('e|--10h12--|', -2), 'e|--8h10---|');
    expect(transposeSheet('e|--9|--5--|', 1), 'e|--10|-6--|'); // made up just after the bar
    // digits written together
    expect(transposeSheet('e|--1012--|', 1), 'e|--1113--|');
    expect(transposeSheet('e|--00--|', 2), 'e|--22--|');
    expect(transposeSheet('e|--99999999999999999999--|', 1), startsWith('e|--10'));
    // a repeat count after the bar, and a lyric that only looks like a string name
    expect(transposeSheet('e|--3--5--| x2', 2), 'e|--5--7--| x2');
    expect(transposeSheet('A | 2nd time only', 2), 'A | 2nd time only');
  });

  test('shapes', () {
    // kinds of chord that only the A-shape has aren't drawn as plain major
    expect(shapeFor('Fdim')!.frets, isNot([1, 3, 3, 2, 1, 1]));
    expect(shapeFor('Gsus2')!.frets, [-1, 10, 12, 12, 10, 10]);
    expect(shapeFor('C')!.frets, [-1, 3, 2, 0, 1, 0]);
    expect(shapeFor('F')!.frets, [1, 3, 3, 2, 1, 1]);
    expect(shapeFor('Bm')!.frets, [-1, 2, 4, 4, 3, 2]);
    expect(shapeFor('F#m7')!.frets, [2, 4, 2, 2, 2, 2]);
    expect(shapeFor('Cadd9')!.frets, [-1, 3, 2, 0, 1, 0]);
    expect(shapeFor('Bb/D')!.frets, [-1, 1, 3, 3, 3, 1]);
    expect(shapeFor('N.C.'), null);
  });
}
