// Chord shapes a sheet spells out for itself, so its diagrams show the way the song is
// played rather than a stock shape. Writers do it in a handful of ways:
//
//   [ch]Asus4[/ch]    x02230              one string a character, lowest first
//   Bm7  (x20202)     Dm7  (x57565)       several to a line, in brackets
//   D/F#: 2-x-0-2-3-x   G  3-x-0-0-3(3)   separated (frets past 9), (3) = optional
//   F  (x,8,10,10,10,x)   Am (2 0 0 0) or (2 0 0 3)   commas, spaces, alternatives
//
// and as a chart: chord names over tab lines, one stacked column of frets per name.

import 'ug.dart';

// A chord name: root, kind (m7, sus4, add9, maj7#11, 5, *, ...), bass note.
const _acc = r'(?:#|b|♯|♭)?';
const _kind = r"(?:maj|min|dim|aug|sus|add|no|m|M|\d|[+#b°ø*'-]|\((?:add|sus|maj|min|no|omit|b|#)[^()\s]{0,6}\))*";
final _nameRe = RegExp('(?<![\\w#/*\'.])[A-G]$_acc$_kind(?:/[A-G]$_acc)?');
final _chTag = RegExp(r'\[ch\](.*?)\[/ch\]');
final _tabTag = RegExp(r'\[/?tab\]');
final _tabLine = RegExp(r'^\s*([A-Ga-g])[#b]?\s*[|:]');
final _wordChar = RegExp(r'[\w#]');

/// Every chord shape [content] (UG markup) defines, by chord name. The first
/// definition of a name wins. [strings]: 6 for guitar, 4 for ukulele.
Map<String, ChordShape> sheetChordShapes(String content, {int strings = 6}) {
  final lines = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll(_tabTag, '').split('\n');
  final out = <String, ChordShape>{};
  for (var i = 0; i < lines.length; i++) {
    final text = lines[i].replaceAllMapped(_chTag, (m) => m.group(1)!);
    for (final (name, frets) in _inline(text, strings)) {
      out.putIfAbsent(name, () => ChordShape(name, frets, const [], 0));
    }
    final chart = _chart(lines, i, strings);
    if (chart != null) {
      for (final (name, frets) in chart) {
        out.putIfAbsent(name, () => ChordShape(name, frets, const [], 0));
      }
    }
  }
  return out;
}

/// Whether [text] (a display line, chord names untagged) only defines chords:
/// such lines aren't bars of the song.
bool isChordDefinitionLine(String text, {required int chords, int strings = 6}) {
  if (chords == 0) return false;
  return _inline(text, strings).length >= chords;
}

/// [s] moved [semis] semitones along the neck and renamed [name], if it can move:
/// shapes with open strings can't (that would take a capo).
ChordShape? moveShape(ChordShape s, int semis, String name) {
  if (s.frets.contains(0)) return null;
  List<int>? best;
  for (final d in [semis, semis + 12, semis - 12]) {
    final f = [for (final x in s.frets) x < 0 ? -1 : x + d];
    final played = f.where((x) => x >= 0);
    if (played.isEmpty || played.any((x) => x < 1 || x > 15)) continue;
    if (best == null || played.reduce((a, b) => a > b ? a : b) < best.where((x) => x >= 0).reduce((a, b) => a > b ? a : b)) best = f;
  }
  return best == null ? null : ChordShape(name, best, const [], 0);
}

// ---------------------------------------------------------------- "A  x02220"

List<(String, List<int>)> _inline(String text, int n) {
  final out = <(String, List<int>)>[];
  var from = 0;
  for (final m in _nameRe.allMatches(text)) {
    if (m.start < from) continue; // inside frets already read
    final start = m.start, end = m.end;
    final at = _afterName(text, end);
    if (at == null) continue;
    final got = _compact(text, at, n) ?? _separated(text, at, n);
    if (got == null || !_playable(got.$1)) continue;
    out.add((text.substring(start, end), got.$1));
    from = got.$2;
  }
  return out;
}

/// Where the frets start after a chord name: past spaces and one ":" "=" or " - ".
int? _afterName(String s, int i) {
  final start = i;
  while (i < s.length && (s[i] == ' ' || s[i] == '\t')) {
    i++;
  }
  final spaced = i > start;
  if (i < s.length && (s[i] == ':' || s[i] == '=' || (spaced && (s[i] == '-' || s[i] == '–') && i + 1 < s.length && s[i + 1] == ' '))) {
    i++;
    while (i < s.length && (s[i] == ' ' || s[i] == '\t')) {
      i++;
    }
    return i;
  }
  if (spaced || (i < s.length && s[i] == '(')) return i;
  return null;
}

int? _fret(String c) => switch (c) {
  'x' || 'X' => -1,
  'o' || 'O' => 0,
  _ => c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57 ? c.codeUnitAt(0) - 48 : null,
};

bool _digit(String s, int i) => i < s.length && s.codeUnitAt(i) >= 48 && s.codeUnitAt(i) <= 57;

/// "x02220", "(x20202)": one character a string.
(List<int>, int)? _compact(String s, int i, int n) {
  final paren = i < s.length && s[i] == '(';
  if (paren) i++;
  if (i + n > s.length) return null;
  final f = <int>[];
  for (var k = 0; k < n; k++) {
    final v = _fret(s[i + k]);
    if (v == null) return null;
    f.add(v);
  }
  i += n;
  if (paren) {
    if (i >= s.length || s[i] != ')') return null;
    i++;
  }
  if (i < s.length && _wordChar.hasMatch(s[i])) return null;
  return (f, i);
}

/// "x-3-2-0-1-0", "8-10-10-9-8-8", "(x,8,10,10,8,x)", "(2 0 0 0)", "3-x-0-0-3(3)".
(List<int>, int)? _separated(String s, int i, int n) {
  final open = i < s.length && s[i] == '(';
  if (open) i++;
  final f = <int>[];
  var seps = 0;
  while (f.length < n) {
    if (f.isNotEmpty) {
      final j = i;
      while (i < s.length && ' ,.-–'.contains(s[i])) {
        i++;
      }
      if (i > j) {
        seps++;
      } else if (!(i < s.length && (s[i] == '(' || (_digit(s, i) && 'xX'.contains(s[i - 1]))))) {
        return null; // "x8,10": an x may run into a fret
      }
    }
    final paren = i < s.length && s[i] == '(';
    if (paren) i++;
    if (i >= s.length) return null;
    if (_digit(s, i)) {
      final j = _digit(s, i + 1) ? i + 2 : i + 1;
      f.add(int.parse(s.substring(i, j)));
      i = j;
    } else {
      final v = _fret(s[i]);
      if (v == null) return null;
      f.add(v);
      i++;
    }
    if (paren) {
      if (i >= s.length || s[i] != ')') return null;
      i++;
    }
  }
  if (seps == 0) return null;
  if (open && i < s.length && s[i] == ')') i++;
  if (i < s.length && _wordChar.hasMatch(s[i])) return null;
  return (f, i);
}

/// Two strings or more, nothing past fret 24, and a stretch a hand can make.
bool _playable(List<int> f) {
  final played = f.where((x) => x >= 0).toList();
  if (played.length < 2 || played.any((x) => x > 24)) return false;
  final fretted = played.where((x) => x > 0);
  if (fretted.isEmpty) return true;
  return fretted.reduce((a, b) => a > b ? a : b) - fretted.reduce((a, b) => a < b ? a : b) <= 5;
}

// ---------------------------------------------------------------- charts

/// Chord names on line [i] over [n] tab lines, each name over one stacked column:
///
///     Em7  D/F#  G
///   e|(3)--(2)--(3)--
///   B|-3----3----3---
///   ...
///
/// Riffs under chord names don't count: their columns don't line up one to a name.
List<(String, List<int>)>? _chart(List<String> lines, int i, int n) {
  if (i + n >= lines.length || !_chTag.hasMatch(lines[i])) return null;
  final head = lines[i].replaceAllMapped(_chTag, (m) => m.group(1)!);
  final names = [for (final m in RegExp(r'\S+').allMatches(head)) (m.start, m.group(0)!)];
  if (names.isEmpty || names.any((x) => _nameRe.matchAsPrefix(x.$2)?.end != x.$2.length)) return null;
  final rows = <String>[];
  final labels = <String>[];
  for (var k = 1; k <= n; k++) {
    final m = _tabLine.firstMatch(lines[i + k]);
    if (m == null) return null;
    rows.add(lines[i + k]);
    labels.add(m.group(1)!);
  }
  if (i + n + 1 < lines.length && _tabLine.hasMatch(lines[i + n + 1])) return null; // more strings than we play

  // the column each note starts at ("(3)", an optional note, at its 3)
  Map<int, int> notes(String r) {
    final out = <int, int>{};
    final bar = r.indexOf(RegExp(r'[|:]'));
    for (var c = bar + 1; c < r.length; c++) {
      if (!_digit(r, c) || _digit(r, c - 1)) continue;
      out[c] = int.parse(r.substring(c, _digit(r, c + 1) ? c + 2 : c + 1));
    }
    return out;
  }

  final perRow = [for (final r in rows) notes(r)];
  final counts = <int, int>{};
  for (final r in perRow) {
    for (final c in r.keys) {
      counts[c] = (counts[c] ?? 0) + 1;
    }
  }
  final cols = [
    for (final e in counts.entries)
      if (e.value >= 3) e.key,
  ]..sort();
  if (cols.length != names.length) return null;
  for (var k = 0; k < cols.length; k++) {
    if ((cols[k] - names[k].$1).abs() > 2) return null;
  }
  // tab lines are written highest string first, unless they start from the lowest
  final lowFirst = n == 6 ? (labels[0] == 'E' && labels[1].toUpperCase() == 'A') : (labels[0].toUpperCase() == 'G' && labels[1].toUpperCase() == 'C');
  final out = <(String, List<int>)>[];
  for (var k = 0; k < cols.length; k++) {
    final f = [for (final r in perRow) r[cols[k]] ?? -1];
    final frets = lowFirst ? f : f.reversed.toList();
    if (_playable(frets)) out.add((names[k].$2, frets));
  }
  return out;
}
