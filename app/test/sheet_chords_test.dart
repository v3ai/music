import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/sheet_chords.dart';
import 'package:music/ui/sheet_view.dart';

// Excerpts of the ways chord sheets on Ultimate Guitar write out their chord shapes.

Map<String, List<int>> frets(String content, {int strings = 6}) => {
  for (final e in sheetChordShapes(content, strings: strings).entries) e.key: e.value.frets,
};

const x = -1;

void main() {
  test('one character a string, in chord tags', () {
    const sheet = '''FAKE PLASTIC TREES

[ch]A[/ch]        x02220
[ch]Asus4[/ch]    x02230
[ch]Dmaj9/F#[/ch] 2x0220
[ch]E6[/ch]       022120
[ch]Bm7add11[/ch] x20230

[Verse 1]
[tab][ch]A[/ch]                    [ch]Asus4[/ch]  [ch]Dmaj9/F#[/ch]
Her green plastic watering can[/tab]''';
    expect(frets(sheet), {
      'A': [x, 0, 2, 2, 2, 0],
      'Asus4': [x, 0, 2, 2, 3, 0],
      'Dmaj9/F#': [2, x, 0, 2, 2, 0],
      'E6': [0, 2, 2, 1, 2, 0],
      'Bm7add11': [x, 2, 0, 2, 3, 0],
    });
  });

  test('separators, optional strings, alternatives, notes', () {
    const sheet = '''G     3-x-0-0-3(3)
Em    0-2-2-0-3(3) (= Em7)
Dsus4 x-x-0-2-3-3 or x-x-0-0-3-3 (= a D chord which is neither major nor minor)
D/F#  2-x-0-2-3-x  (= D chord with a "f#" as the root)
C     8-10-10-9-8-8
[ch]D[/ch]     = xx0232
Gsus2   : 3x0233
[ch]C*[/ch]: x32013
G*: 320003     Dadd4: x54035
B7  = x2120x in Hozier's version''';
    expect(frets(sheet), {
      'G': [3, x, 0, 0, 3, 3],
      'Em': [0, 2, 2, 0, 3, 3],
      'Dsus4': [x, x, 0, 2, 3, 3],
      'D/F#': [2, x, 0, 2, 3, x],
      'C': [8, 10, 10, 9, 8, 8],
      'D': [x, x, 0, 2, 3, 2],
      'Gsus2': [3, x, 0, 2, 3, 3],
      'C*': [x, 3, 2, 0, 1, 3],
      'G*': [3, 2, 0, 0, 0, 3],
      'Dadd4': [x, 5, 4, 0, 3, 5],
      'B7': [x, 2, 1, 2, 0, x],
    });
  });

  test('several to a line, in brackets, with commas', () {
    const sheet = '''[ch]Bm7[/ch]     (x20202)        [ch]Dm7[/ch]     (x57565)
D       (xx0232)        F       (x8,10,10,10,x)
Dsus2   (xx0230)        Fsus2   (x,8,10,10,8,x)
Dm7    x-x-0-2-1-1  (or Dm   x-x-0-2-3-1)''';
    expect(frets(sheet), {
      'Bm7': [x, 2, 0, 2, 0, 2],
      'Dm7': [x, 5, 7, 5, 6, 5],
      'D': [x, x, 0, 2, 3, 2],
      'F': [x, 8, 10, 10, 10, x],
      'Dsus2': [x, x, 0, 2, 3, 0],
      'Fsus2': [x, 8, 10, 10, 8, x],
      'Dm': [x, x, 0, 2, 3, 1],
    });
  });

  test('ukulele: four strings', () {
    const sheet = '''Am   (2 0 0 0) or (2 0 0 3)
A#m  (3 1 1 1) or (X 1 1 1) (correct name is Bbm)
C      0003
[tab]Fadd9  2-0-3-0 or 0-0-1-0[/tab]''';
    expect(frets(sheet, strings: 4), {
      'Am': [2, 0, 0, 0],
      'A#m': [3, 1, 1, 1],
      'C': [0, 0, 0, 3],
      'Fadd9': [2, 0, 3, 0],
    });
    expect(frets(sheet), isEmpty); // not guitar shapes
  });

  test('a chart: chord names over tab lines', () {
    const sheet = '''[tab]  [ch]Em7[/ch]  [ch]D/F#[/ch]  [ch]G[/ch]    [ch]Cadd9[/ch] [ch]A[/ch]
e|(3)--(2)--(3)--(0)---0----|
B|-3----3----3----3----2----|
G|-0----2----0----0----2----|
D|-2----0----0----2----2----|
A|-2---(0)--(2)---3----0----|
E|-0----2----3--------------|[/tab]''';
    expect(frets(sheet), {
      'Em7': [0, 2, 2, 0, 3, 3],
      'D/F#': [2, 0, 0, 2, 3, 2],
      'G': [3, 2, 0, 0, 3, 3],
      'Cadd9': [x, 3, 2, 0, 3, 0],
      'A': [x, 0, 2, 2, 2, 0],
    });
  });

  test('riffs, lyrics and tabs are not chord shapes', () {
    const sheet = '''Elvis Presley 1961 (Blue Hawaii)
Capo 2 x2
[tab]                  [ch]Em7[/ch]                [ch]G[/ch]
e|------------------3-3----------------3-3---------|
B|------------------3-3----------------3-3---------|
G|------------------0-0------0---------0-0---------|
D|---------0--2-----2-2---2-----2--0---0-0---------| x2
A|-----0h2-----------------------------2-2---------|
E|-(3)---------------------------------3-3---------|[/tab]
[tab][ch]A[/ch]                    [ch]Asus4[/ch]  [ch]Dmaj9/F#[/ch]
Her green plastic watering can[/tab]
E|-0-2-2-1-0-0-|
A great song, 4 3 2 1 0 2 at the end
When playing the D switch between D and Dsus2 (xx0230).''';
    // only the shape in the last line's prose, which is right
    expect(frets(sheet), {
      'Dsus2': [x, x, 0, 2, 3, 0],
    });
  });

  test('definition lines are not bars of the song', () {
    expect(isChordDefinitionLine('A        x02220', chords: 1), isTrue);
    expect(isChordDefinitionLine('Bm7     (x20202)        Dm7     (x57565)', chords: 2), isTrue);
    expect(isChordDefinitionLine('A           Asus4  Dmaj9/F#', chords: 3), isFalse);
    final lines = layoutSheet('[ch]A[/ch]        x02220\n[ch]Asus4[/ch]    x02230\n\n[ch]A[/ch]   [ch]Asus4[/ch]\nHer green plastic', 80);
    expect(sheetBeats(lines).fold<double>(0, (a, b) => a + b), 8); // the A Asus4 line only
  });

  test('moving a written shape to another key', () {
    expect(moveShape(sheetChordShapes('A   577655')['A']!, 2, 'B')!.frets, [7, 9, 9, 8, 7, 7]);
    expect(moveShape(sheetChordShapes('A   577655')['A']!, -6, 'Eb')!.frets, [11, 13, 13, 12, 11, 11]); // up, not off the neck
    expect(moveShape(sheetChordShapes('Bb5 x133xx')['Bb5']!, -1, 'A5')!.frets, [x, 12, 14, 14, x, x]);
    expect(moveShape(sheetChordShapes('C   x32010')['C']!, 2, 'D'), isNull); // open strings don't move
  });
}
