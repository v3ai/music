import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/proxy.dart';
import 'package:music/core/streams.dart';

List<int> _u32(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();
List<int> _box(String type, List<int> body) => [..._u32(body.length + 8), ...type.codeUnits, ...body];

const _parts = 6, _partSize = 160000;

/// A song of six parts, laid out like YouTube's.
final _song = Uint8List.fromList([
  ..._box('ftyp', List.filled(16, 7)),
  ..._box('moov', _box('mvhd', [0, 0, 0, 0, ..._u32(1), ..._u32(2), ..._u32(44100), ..._u32(2646000), ...List.filled(80, 7)])),
  ..._box('sidx', [
    0, 0, 0, 0, ..._u32(1), ..._u32(44100), ..._u32(0), ..._u32(0), 0, 0, 0, _parts, //
    for (var i = 0; i < _parts; i++) ...[..._u32(_partSize), ..._u32(441000), ..._u32(0x90000000)],
  ]),
  for (var i = 0; i < _parts; i++) ..._box('moof', List.filled(_partSize - 8, i + 1)),
]);

class _Resolver extends StreamResolver {
  _Resolver(this.url);
  final Uri url;
  @override
  Future<StreamInfo> resolve(String videoId, {bool fresh = false}) async =>
      StreamInfo(url, _song.length, 'audio/mp4', 'm4a', DateTime.now().add(const Duration(hours: 1)), const {}, lengthMs: 60000);
}

void main() {
  late HttpServer youtube;
  late StreamProxy proxy;
  final asked = <String>[];
  final client = HttpClient();

  setUp(() async {
    asked.clear();
    youtube = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    youtube.listen((req) {
      final range = req.headers.value('range')!;
      asked.add(range);
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
      req.response
        ..statusCode = 206
        ..add(Uint8List.sublistView(_song, int.parse(m[1]!), min(int.parse(m[2]!) + 1, _song.length)))
        ..close();
    });
    proxy = StreamProxy(_Resolver(Uri.parse('http://127.0.0.1:${youtube.port}/')), localFile: (_) => null);
    await proxy.start();
  });
  tearDown(() async {
    await proxy.close();
    await youtube.close(force: true);
  });

  Future<Uint8List> get(String path, [String? range]) async {
    final req = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/$path'));
    if (range != null) req.headers.set('range', 'bytes=$range');
    final res = await req.close();
    final b = BytesBuilder();
    await res.forEach(b.add);
    return b.takeBytes();
  }

  test('a playlist’s song starts from memory, with one fetch', () async {
    final list = String.fromCharCodes(await get('stream/abc.m3u8'));
    final header = int.parse(RegExp(r'BYTERANGE="(\d+)@0"').firstMatch(list)![1]!);
    final parts = [for (final m in RegExp(r'BYTERANGE:(\d+)@(\d+)').allMatches(list)) (int.parse(m[1]!), int.parse(m[2]!))];
    expect(parts, hasLength(_parts));
    final fixed = Uint8List.fromList(_song);
    StreamProxy.fixHeader(fixed);

    expect(await get('stream/abc', '0-${header - 1}'), fixed.sublist(0, header));
    final (size, at) = parts.first;
    expect(await get('stream/abc', '$at-${at + size - 1}'), fixed.sublist(at, at + size));
    expect(asked, ['bytes=0-${512 * 1024 - 1}'], reason: 'the header and first part were in memory');

    // all of them, also past what was fetched ahead
    for (final (size, at) in parts) {
      expect(await get('stream/abc', '$at-${at + size - 1}'), fixed.sublist(at, at + size));
    }
  });

  test('not fetched ahead: the header is fixed wherever it’s asked from', () async {
    final fixed = Uint8List.fromList(_song);
    expect(StreamProxy.fixHeader(fixed), isTrue);
    expect(await get('stream/abc'), fixed);
    expect(await get('stream/abc', '0-1'), fixed.sublist(0, 2));
    expect(await get('stream/abc', '40-9999'), fixed.sublist(40, 10000));
    expect(await get('stream/abc?fix=no'), _song);
  });
}
