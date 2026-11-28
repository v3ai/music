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

  test('shapes', () {
    expect(shapeFor('C')!.frets, [-1, 3, 2, 0, 1, 0]);
    expect(shapeFor('F')!.frets, [1, 3, 3, 2, 1, 1]);
    expect(shapeFor('Bm')!.frets, [-1, 2, 4, 4, 3, 2]);
    expect(shapeFor('F#m7')!.frets, [2, 4, 2, 2, 2, 2]);
    expect(shapeFor('Cadd9')!.frets, [-1, 3, 2, 0, 1, 0]);
    expect(shapeFor('Bb/D')!.frets, [-1, 1, 3, 3, 3, 1]);
    expect(shapeFor('N.C.'), null);
  });
}
