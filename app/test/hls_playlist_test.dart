import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/proxy.dart';

List<int> _u32(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();
List<int> _u64(int v) => [..._u32(v >> 32), ..._u32(v & 0xffffffff)];
List<int> _box(String type, List<int> body) => [..._u32(body.length + 8), ...type.codeUnits, ...body];

/// The start of a file like YouTube's: 24 + 108 bytes of header, then the index.
Uint8List _head(List<(int, int)> parts, {bool wide = false, int gap = 0}) => Uint8List.fromList([
      ..._box('ftyp', List.filled(16, 7)),
      ..._box('moov', List.filled(100, 7)),
      ..._box('sidx', [
        wide ? 1 : 0, 0, 0, 0, ..._u32(1), ..._u32(44100), //
        ...(wide ? [..._u64(0), ..._u64(gap)] : [..._u32(0), ..._u32(gap)]),
        0, 0, 0, parts.length,
        for (final (size, time) in parts) ...[..._u32(size), ..._u32(time), ..._u32(0x90000000)],
      ]),
      ..._box('moof', List.filled(50, 9)),
    ]);

void main() {
  test('one entry a fragment, with its place in the file and exact length', () {
    final b = _head([(1000, 440320), (900, 440320), (300, 44100)]);
    final first = 132 + 32 + 36; // after the index
    expect(StreamProxy.playlist(b, 'abc'), '''
#EXTM3U
#EXT-X-VERSION:7
#EXT-X-TARGETDURATION:10
#EXT-X-PLAYLIST-TYPE:VOD
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-MAP:URI="abc",BYTERANGE="132@0"
#EXTINF:9.984580,
#EXT-X-BYTERANGE:1000@$first
abc
#EXTINF:9.984580,
#EXT-X-BYTERANGE:900@${first + 1000}
abc
#EXTINF:1.000000,
#EXT-X-BYTERANGE:300@${first + 1900}
abc
#EXT-X-ENDLIST
''');
  });

  test('64-bit times, and fragments that start after a gap', () {
    final s = StreamProxy.playlist(_head([(1000, 44100)], wide: true, gap: 64), 'abc')!;
    expect(s, contains('#EXT-X-BYTERANGE:1000@${132 + 40 + 12 + 64}\n'));
  });

  test('no index, a cut-off one, or not MP4: no playlist', () {
    final b = _head([(1000, 440320), (900, 440320)]);
    expect(StreamProxy.playlist(Uint8List.sublistView(b, 0, 132), 'abc'), isNull);
    expect(StreamProxy.playlist(Uint8List.sublistView(b, 0, 170), 'abc'), isNull);
    expect(StreamProxy.playlist(_head([]), 'abc'), isNull);
    expect(StreamProxy.playlist(Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, ...List.filled(200, 1)]), 'abc'), isNull);
    expect(StreamProxy.playlist(Uint8List(0), 'abc'), isNull);
  });
}
