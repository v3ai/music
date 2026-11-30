import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/proxy.dart';

// A fragmented MP4 header like YouTube's (lengths 10435584 at 44100/s, 236.6 s), with
// sizes and fields where Safari reads them.
Uint8List _box(String type, List<int> body) {
  final b = BytesBuilder()
    ..add((ByteData(4)..setUint32(0, body.length + 8)).buffer.asUint8List())
    ..add(type.codeUnits)
    ..add(body);
  return b.takeBytes();
}

List<int> _u32(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();

Uint8List _file() {
  const len = 10435584;
  final mvhd = _box('mvhd', [0, 0, 0, 0, ..._u32(1), ..._u32(2), ..._u32(44100), ..._u32(len), ...List.filled(80, 7)]);
  final tkhd = _box('tkhd', [0, 0, 0, 3, ..._u32(1), ..._u32(2), ..._u32(1), ..._u32(0), ..._u32(len), ...List.filled(60, 7)]);
  final mdhd = _box('mdhd', [0, 0, 0, 0, ..._u32(1), ..._u32(2), ..._u32(44100), ..._u32(len), 0x55, 0xc4, 0, 0]);
  final mdia = _box('mdia', [...mdhd, ..._box('hdlr', List.filled(20, 7))]);
  final trak = _box('trak', [...tkhd, ...mdia]);
  final moov = _box('moov', [...mvhd, ..._box('mvex', List.filled(32, 7)), ...trak]);
  return Uint8List.fromList([..._box('ftyp', List.filled(16, 7)), ...moov, ..._box('sidx', List.filled(40, 9)), ..._box('mdat', List.filled(100, 9))]);
}

int _at(Uint8List b, String type, int offset) {
  final i = String.fromCharCodes(b).indexOf(type);
  return ByteData.sublistView(b, i + 4 + offset, i + 8 + offset).getUint32(0);
}

void main() {
  test('zeroes the three header lengths, nothing else', () {
    final orig = _file(), b = Uint8List.fromList(orig);
    expect(StreamProxy.fixHeader(b), isTrue);
    expect(_at(b, 'mvhd', 16), 0);
    expect(_at(b, 'tkhd', 20), 0);
    expect(_at(b, 'mdhd', 16), 0);
    expect(_at(b, 'mvhd', 12), 44100); // timescale kept
    var diff = 0;
    for (var i = 0; i < b.length; i++) {
      if (b[i] != orig[i]) diff++;
    }
    expect(diff, 6); // the non-zero bytes of three lengths (0x009F3C00)
    expect(b.length, orig.length);
  });

  test('a part of the file from its start: fixes what is there', () {
    final whole = _file();
    final part = Uint8List.fromList(whole.sublist(0, 70)); // cut inside mvhd, after its length
    StreamProxy.fixHeader(part);
    final fixed = Uint8List.fromList(whole)..let(StreamProxy.fixHeader);
    expect(part, fixed.sublist(0, 70));
    final tiny = Uint8List.fromList(whole.sublist(0, 2));
    expect(StreamProxy.fixHeader(tiny), isFalse);
  });

  test('already fixed, or not MP4: unchanged', () {
    final b = _file()..let(StreamProxy.fixHeader);
    expect(StreamProxy.fixHeader(b), isFalse);
    final webm = Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, ...List.filled(200, 1)]);
    expect(StreamProxy.fixHeader(Uint8List.fromList(webm)), isFalse);
  });
}

extension<T> on T {
  void let(void Function(T) f) => f(this);
}
