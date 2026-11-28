// Moving chord sheets and tabs to another key, and chord shapes for any chord.

import '../core/ug.dart';

const _sharps = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
const _flats = ['C', 'Db', 'D', 'Eb', 'E', 'F', 'Gb', 'G', 'Ab', 'A', 'Bb', 'B'];
// what most sheets use when they don't lean either way
const _common = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];

final _chordRe = RegExp(r'^([A-G])([#b♯♭]?)(.*?)(?:/([A-G])([#b♯♭]?))?$');

int? noteIndex(String letter, [String acc = '']) {
  final base = const {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}[letter];
  if (base == null) return null;
  final shift = switch (acc) { '#' || '♯' => 1, 'b' || '♭' => -1, _ => 0 };
  return (base + shift) % 12;
}

/// Which spelling a sheet uses for black keys: 1 sharps, -1 flats, 0 no preference.
int spellingOf(Iterable<String> chords) {
  var s = 0;
  for (final c in chords) {
    final m = _chordRe.firstMatch(c.trim());
    if (m == null) continue;
    if (m.group(2) == '#' || m.group(2) == '♯') s++;
    if (m.group(2) == 'b' || m.group(2) == '♭') s--;
  }
  return s.sign;
}

String _name(int i, int spelling) => (spelling > 0 ? _sharps : spelling < 0 ? _flats : _common)[i % 12];

/// "F#m7/C#" up 2 → "G#m7/D#". Anything that isn't a chord comes back unchanged.
String transposeChord(String chord, int semis, {int spelling = 0}) {
  if (semis % 12 == 0) return chord;
  final t = chord.trim();
  final m = _chordRe.firstMatch(t);
  if (m == null) return chord;
  final root = noteIndex(m.group(1)!, m.group(2)!)!;
  var out = _name(root + semis + 120, spelling) + m.group(3)!;
  if (m.group(4) != null) out += '/${_name(noteIndex(m.group(4)!, m.group(5)!)! + semis + 120, spelling)}';
  return out;
}

/// A key like "Am" or "F#".
String transposeKey(String key, int semis, {int spelling = 0}) => transposeChord(key, semis, spelling: spelling);

final _chTag = RegExp(r'\[ch\](.*?)\[/ch\]');
final _tabLine = RegExp(r'^(\s*[A-Ga-g][#b]?\s*\|)(.*)$');

/// Transposes UG markup: chord names in [ch] tags (keeping what follows them in its
/// column) and fret numbers on tab lines.
String transposeSheet(String content, int semis) {
  if (semis % 12 == 0) return content;
  content = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n'); // many sheets have Windows line endings
  final spelling = spellingOf(_chTag.allMatches(content).map((m) => m.group(1)!));
  final out = StringBuffer();
  final lines = content.split('\n');
  for (var li = 0; li < lines.length; li++) {
    if (li > 0) out.write('\n');
    var line = lines[li];
    final plain = line.replaceAll(RegExp(r'\[/?tab\]'), '');
    final tm = _tabLine.firstMatch(plain);
    // (a tab line has dashes: "A | 2nd time only" is a lyric)
    if (tm != null && !line.contains('[ch]') && '-'.allMatches(tm.group(2)!).length >= 2) {
      final start = line.indexOf(tm.group(1)!) + tm.group(1)!.length;
      out.write(line.substring(0, start));
      out.write(_shiftFrets(line.substring(start), semis));
      continue;
    }
    // chords: a longer name takes the spaces after it, a shorter one leaves spaces
    final b = StringBuffer();
    var at = 0;
    for (final m in _chTag.allMatches(line)) {
      b.write(line.substring(at, m.start));
      final old = m.group(1)!;
      final now = transposeChord(old, semis, spelling: spelling);
      b.write('[ch]$now[/ch]');
      at = m.end;
      var extra = now.length - old.length;
      if (extra > 0) {
        // eat spaces after the chord, but always leave one before the next word
        var spaces = 0;
        while (at + spaces < line.length && line[at + spaces] == ' ') {
          spaces++;
        }
        final eat = (spaces - 1).clamp(0, extra);
        at += eat;
      } else if (extra < 0) {
        b.write(' ' * -extra);
      }
    }
    b.write(line.substring(at));
    out.write(b);
  }
  return out.toString();
}

/// "--3--5h7--" up 2 → "--5--7h9--". A fret that gets longer or shorter is made up
/// for in the next run of dashes (never the only dash between two notes), so the
/// strings stay lined up. Frets that would go below 0 go up an octave.
String _shiftFrets(String body, int semis) {
  // a note after the last bar line (" x2", " (repeat)") isn't frets
  var tail = '';
  final lastBar = body.lastIndexOf('|');
  if (lastBar >= 0) {
    final sp = body.indexOf(RegExp(r'\s'), lastBar);
    if (sp >= 0) {
      tail = body.substring(sp);
      body = body.substring(0, sp);
    }
  }
  bool digit(int i) => body.codeUnitAt(i) >= 48 && body.codeUnitAt(i) <= 57;
  final out = StringBuffer();
  var debt = 0; // columns this line is longer (+) or shorter (−) than it was
  var i = 0;
  while (i < body.length) {
    if (digit(i)) {
      var j = i;
      while (j < body.length && digit(j)) {
        j++;
      }
      for (final note in _notes(body.substring(i, j))) {
        var f = int.parse(note) + semis;
        while (f < 0) {
          f += 12;
        }
        while (f > 24) {
          f -= 12;
        }
        out.write(f);
        debt += '$f'.length - note.length;
      }
      i = j;
      continue;
    }
    if (body[i] == '-') {
      var j = i;
      while (j < body.length && body[j] == '-') {
        j++;
      }
      var n = j - i;
      if (debt > 0) {
        final take = (n - 1).clamp(0, debt); // keep at least one dash between notes
        n -= take;
        debt -= take;
      } else if (debt < 0) {
        n -= debt;
        debt = 0;
      }
      out.write('-' * n);
      i = j;
      continue;
    }
    if (body[i] == '|' && debt < 0) {
      out.write('-' * -debt); // keep the bar lines where they were
      debt = 0;
    }
    out.write(body[i]);
    i++;
  }
  if (debt < 0) out.write('-' * -debt);
  return '$out$tail';
}

/// Digits written together are separate notes when they can't be one fret:
/// "1012" → 10, 12; "00" → 0, 0.
List<String> _notes(String run) {
  final notes = <String>[];
  var i = 0;
  while (i < run.length) {
    final two = i + 1 < run.length && run[i] != '0' && int.parse(run.substring(i, i + 2)) <= 24;
    notes.add(run.substring(i, i + (two ? 2 : 1)));
    i += two ? 2 : 1;
  }
  return notes;
}

// ---------------------------------------------------------------- chord shapes

// Open shapes, low E first; -1 = don't play.
const _open = <String, List<int>>{
  'C': [-1, 3, 2, 0, 1, 0],
  'A': [-1, 0, 2, 2, 2, 0],
  'G': [3, 2, 0, 0, 0, 3],
  'E': [0, 2, 2, 1, 0, 0],
  'D': [-1, -1, 0, 2, 3, 2],
  'Am': [-1, 0, 2, 2, 1, 0],
  'Em': [0, 2, 2, 0, 0, 0],
  'Dm': [-1, -1, 0, 2, 3, 1],
  'C7': [-1, 3, 2, 3, 1, 0],
  'A7': [-1, 0, 2, 0, 2, 0],
  'G7': [3, 2, 0, 0, 0, 1],
  'E7': [0, 2, 0, 1, 0, 0],
  'D7': [-1, -1, 0, 2, 1, 2],
  'B7': [-1, 2, 1, 2, 0, 2],
  'Am7': [-1, 0, 2, 0, 1, 0],
  'Em7': [0, 2, 0, 0, 0, 0],
  'Dm7': [-1, -1, 0, 2, 1, 1],
  'Cmaj7': [-1, 3, 2, 0, 0, 0],
  'Fmaj7': [-1, -1, 3, 2, 1, 0],
  'Amaj7': [-1, 0, 2, 1, 2, 0],
  'Dmaj7': [-1, -1, 0, 2, 2, 2],
  'Gmaj7': [3, 2, 0, 0, 0, 2],
  'Asus4': [-1, 0, 2, 2, 3, 0],
  'Dsus4': [-1, -1, 0, 2, 3, 3],
  'Esus4': [0, 2, 2, 2, 0, 0],
  'Asus2': [-1, 0, 2, 2, 0, 0],
  'Dsus2': [-1, -1, 0, 2, 3, 0],
};

// Movable shapes as offsets from the root's fret; -1 = don't play.
const _eShape = <String, List<int>>{
  '': [0, 2, 2, 1, 0, 0],
  'm': [0, 2, 2, 0, 0, 0],
  '7': [0, 2, 0, 1, 0, 0],
  'm7': [0, 2, 0, 0, 0, 0],
  'maj7': [0, -1, 1, 1, 0, -1],
  'sus4': [0, 2, 2, 2, 0, 0],
};
const _aShape = <String, List<int>>{
  '': [-1, 0, 2, 2, 2, 0],
  'm': [-1, 0, 2, 2, 1, 0],
  '7': [-1, 0, 2, 0, 2, 0],
  'm7': [-1, 0, 2, 0, 1, 0],
  'maj7': [-1, 0, 2, 1, 2, 0],
  'sus2': [-1, 0, 2, 2, 0, 0],
  'sus4': [-1, 0, 2, 2, 3, 0],
  'dim': [-1, 0, 1, 2, 1, -1],
  'm7b5': [-1, 0, 1, 0, 1, -1],
};

String _quality(String q) {
  q = q.trim();
  if (q.isEmpty || q == 'maj' || q == 'M') return '';
  if (q == 'min' || q == '-') return 'm';
  if (q == 'M7' || q == 'Δ7' || q == 'Δ') return 'maj7';
  if (q == 'min7' || q == '-7') return 'm7';
  if (q == 'sus') return 'sus4';
  if (q == '°' || q == 'dim7' || q == 'o') return 'dim';
  if (q == 'ø' || q == 'ø7') return 'm7b5';
  if (_eShape.containsKey(q) || _aShape.containsKey(q)) return q;
  // add9, 6, 9, 5, 11… : the plain triad is close enough to play along
  if (q.startsWith('m') && !q.startsWith('maj')) return 'm';
  if (q.startsWith('7') || q == '9' || q == '13' || q == '11') return '7';
  return '';
}

/// A guitar shape for any chord name, for chord diagrams after transposing.
ChordShape? shapeFor(String chord) {
  final m = _chordRe.firstMatch(chord.trim());
  if (m == null) return null;
  final root = noteIndex(m.group(1)!, m.group(2)!)!;
  final q = _quality(m.group(3)!);
  // an open chord when there is one
  for (final e in _open.entries) {
    final om = _chordRe.firstMatch(e.key)!;
    if (noteIndex(om.group(1)!, om.group(2)!) == root && _quality(om.group(3)!) == q) {
      return ChordShape(chord, e.value, const [], 0);
    }
  }
  // otherwise a barre chord, as low on the neck as it goes
  List<int>? best;
  var bestFret = 99;
  // a shape for this kind of chord if either form has one; plain major only if neither does
  final known = _eShape.containsKey(q) || _aShape.containsKey(q);
  for (final (shape, open) in [(_eShape, 4), (_aShape, 9)]) {
    final t = known ? shape[q] : shape[''];
    if (t == null) continue;
    var fret = (root - open) % 12;
    if (fret == 0) fret = 12; // open forms are in the table above
    if (fret < bestFret) {
      bestFret = fret;
      best = [for (final o in t) o < 0 ? -1 : fret + o];
    }
  }
  if (best == null) return null;
  return ChordShape(chord, best, const [], bestFret);
}
