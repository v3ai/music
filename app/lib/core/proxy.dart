import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'env.dart';
import 'streams.dart';
import 'web.dart';

/// A tiny HTTP server on 127.0.0.1 that the audio player streams from.
///
/// YouTube throttles or rejects open-ended requests for audio, so this fetches
/// the stream in ranged chunks and hands the player a normal seekable file.
/// Downloaded songs are served straight from disk.
class StreamProxy {
  StreamProxy(this.resolver, {required this.localFile});

  final StreamResolver resolver;

  /// Path of a downloaded copy of a song, if there is one.
  final String? Function(String videoId) localFile;

  static const _chunk = 2 * 1024 * 1024;

  /// How much of a song is fetched ahead of time (about 30 s of audio): enough to
  /// start playing at once, and to cover YouTube's reply for the rest.
  static const _headSize = 512 * 1024;
  final _heads = <String, Future<({StreamInfo info, Uint8List bytes})?>>{};
  final _http = http.Client();
  HttpServer? _server;

  int get port => _server!.port;

  /// Where the player gets a song (the web app: from the music server). Safari gets a
  /// playlist (see [playlist]); if that won't play, the second try is the plain file.
  Uri urlFor(String videoId, {int attempt = 0}) {
    if (isWeb && attempt == 0 && webPlaysHls()) return serverUrl('stream/$videoId.m3u8');
    final path = 'stream/$videoId${attempt > 0 ? '?r=$attempt' : ''}';
    return isWeb ? serverUrl(path) : Uri.parse('http://127.0.0.1:$port/$path');
  }

  Future<void> start() async {
    if (isWeb) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((req) => handle(req).catchError((_) {}));
  }

  /// Gets a song ready to start the moment it's asked for: where its audio is, and its
  /// first half-megabyte, kept in memory (for the songs most likely to be played next:
  /// the next in the queue, the top search result, one a finger has just landed on).
  Future<void> warm(String videoId) async {
    if (localFile(videoId) case final p? when File(p).existsSync()) return;
    final have = _heads.remove(videoId);
    if (have != null) {
      _heads[videoId] = have; // most recently wanted
      await have;
      return;
    }
    final f = _fetchHead(videoId);
    _heads[videoId] = f;
    while (_heads.length > 24) {
      _heads.remove(_heads.keys.first);
    }
    await f;
  }

  Future<({StreamInfo info, Uint8List bytes})?> _fetchHead(String id) async {
    try {
      final info = await resolver.resolve(id);
      final r = await _http
          .send(http.Request('GET', info.url)
            ..headers.addAll(info.headers)
            ..headers['range'] = 'bytes=0-${min(_headSize, info.size) - 1}')
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 206 && r.statusCode != 200) {
        await r.stream.drain<void>();
        throw HttpException('upstream ${r.statusCode}');
      }
      final b = BytesBuilder(copy: false);
      await for (final d in r.stream) {
        b.add(d);
      }
      return (info: info, bytes: b.takeBytes());
    } catch (_) {
      _heads.remove(id);
      return null;
    }
  }

  /// The start of songs, with [fixHeader] applied.
  final _fixed = <String, Uint8List>{};

  /// How far into a file its MP4 header (moov) can be: YouTube's is in the first KB.
  static const _headerSpan = 8192;

  /// YouTube's audio is fragmented MP4 whose header (moov) states the whole length,
  /// though the fragments after it hold all the audio. Safari adds the two up, thinks
  /// a song is twice as long as it is, and at the real end waits for audio that never
  /// comes, so the next song never starts. This zeroes those lengths in place (the
  /// same size, so nothing moves); the fragments still say how long it is, and other
  /// browsers read it the same either way. [b] is the file from its first byte, whole
  /// or not. Returns whether anything changed.
  static bool fixHeader(Uint8List b) {
    var changed = false;
    void walk(int off, int end) {
      while (off + 8 <= end) {
        final size = ByteData.sublistView(b, off, off + 4).getUint32(0);
        final type = String.fromCharCodes(b.sublist(off + 4, off + 8));
        if (size < 8) return;
        final boxEnd = min(off + size, end);
        final body = off + 8;
        void zero(int at, int len) {
          if (at + len > b.length) return;
          for (var i = 0; i < len; i++) {
            if (b[at + i] != 0) changed = true;
            b[at + i] = 0;
          }
        }

        if (body < b.length) {
          final v = b[body];
          switch (type) {
            case 'mvhd' || 'mdhd':
              v == 0 ? zero(body + 16, 4) : zero(body + 24, 8);
            case 'tkhd':
              v == 0 ? zero(body + 20, 4) : zero(body + 28, 8);
            case 'moov' || 'trak' || 'mdia':
              walk(body, boxEnd);
          }
        }
        if (type == 'moov' || off + size > end) return;
        off += size;
      }
    }

    walk(0, b.length);
    return changed;
  }

  /// An HLS playlist for a fragmented MP4, made from the index (sidx) at its start:
  /// each fragment is a part of the file at [url], with its exact length. Null if
  /// [head], the start of the file, has no such index.
  ///
  /// For Safari: given the file itself, it takes the fragments that have arrived when
  /// it first looks for the whole song (40 s of a 237 s one, on a slow connection) and
  /// never looks again, so the song stopped early or got stuck. The playlist says how
  /// long the song is before any audio arrives.
  static String? playlist(Uint8List head, String url) {
    final d = ByteData.sublistView(head);
    var off = 0, moovEnd = 0;
    while (off + 8 <= head.length) {
      final size = d.getUint32(off);
      final type = String.fromCharCodes(head, off + 4, off + 8);
      if (size < 8 || off + size > head.length) return null;
      if (type == 'moov') moovEnd = off + size;
      if (type != 'sidx') {
        off += size;
        continue;
      }
      if (moovEnd == 0 || size < 32) return null;
      final wide = head[off + 8] != 0; // version 1: 64-bit times
      final timescale = d.getUint32(off + 16);
      var at = off + (wide ? 28 : 24);
      if (timescale == 0 || off + size < at + (wide ? 12 : 8)) return null;
      var pos = off + size + (wide ? d.getUint64(at) : d.getUint32(at));
      at += wide ? 8 : 4;
      final count = d.getUint16(at + 2);
      at += 4;
      if (count == 0 || at + count * 12 > off + size) return null;
      var longest = 0.0;
      final parts = StringBuffer();
      for (var i = 0; i < count; i++, at += 12) {
        final ref = d.getUint32(at);
        if (ref & 0x80000000 != 0) return null; // an index of indexes
        final secs = d.getUint32(at + 4) / timescale;
        longest = max(longest, secs);
        parts.write('#EXTINF:${secs.toStringAsFixed(6)},\n#EXT-X-BYTERANGE:$ref@$pos\n$url\n');
        pos += ref;
      }
      return '#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:${longest.ceil()}\n'
          '#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n'
          '#EXT-X-MAP:URI="$url",BYTERANGE="$moovEnd@0"\n$parts#EXT-X-ENDLIST\n';
    }
    return null;
  }

  Future<void> _servePlaylist(HttpResponse res, String id, bool head) async {
    await warm(id); // (the first parts come from here too)
    final start = await _heads[id];
    if (start == null) {
      res.statusCode = HttpStatus.badGateway;
      return res.close();
    }
    final list = start.info.mime == 'audio/mp4' ? playlist(start.bytes, id) : null;
    if (list == null) {
      // no index to make one from: the plain file
      res.statusCode = HttpStatus.found;
      res.headers.set(HttpHeaders.locationHeader, '/stream/$id');
      return res.close();
    }
    res.headers
      ..contentType = ContentType('application', 'vnd.apple.mpegurl')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..contentLength = list.length;
    if (!head) res.write(list);
    return res.close();
  }

  /// Serves `/stream/<video id>` (with ranges, for seeking): the downloaded copy if
  /// there is one, otherwise the audio from YouTube. The music server uses it too.
  /// `/stream/<video id>.m3u8` is the same song as a [playlist].
  Future<void> handle(HttpRequest req) async {
    final res = req.response;
    final seg = req.uri.pathSegments;
    if (seg.length != 2 || seg[0] != 'stream' || (req.method != 'GET' && req.method != 'HEAD')) {
      res.statusCode = HttpStatus.notFound;
      return res.close();
    }
    final head = req.method == 'HEAD';
    if (seg[1].endsWith('.m3u8')) return _servePlaylist(res, seg[1].substring(0, seg[1].length - 5), head);
    final id = seg[1];
    final range = _parseRange(req.headers.value(HttpHeaders.rangeHeader));

    final path = localFile(id);
    if (path != null && File(path).existsSync()) {
      return _serveFile(res, File(path), range, head);
    }

    StreamInfo info;
    try {
      info = await resolver.resolve(id, fresh: req.uri.queryParameters.containsKey('r'));
    } catch (e) {
      res.statusCode = HttpStatus.badGateway;
      res.write(e.toString());
      return res.close();
    }

    final size = info.size;
    final start = range?.$1 ?? 0;
    final end = (range?.$2 == null || range!.$2! >= size) ? size - 1 : range.$2!;
    if (start >= size) {
      res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
      return res.close();
    }
    res.statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent;
    res.headers
      ..contentType = ContentType.parse(info.mime)
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..contentLength = end - start + 1;
    if (range != null) res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
    if (info.lengthMs != null) res.headers.set('x-music-length', '${info.lengthMs}');
    if (head) {
      if (req.uri.queryParameters.containsKey('warm')) warm(id).ignore();
      return res.close();
    }

    var pos = start;
    var refreshed = false;
    try {
      // MP4: the header's lengths zeroed (see [fixHeader]); ?fix=no for the file as is
      final fix = info.mime == 'audio/mp4' && req.uri.queryParameters['fix'] != 'no';
      // the start of the song, if it was fetched ahead (and is the same file)
      var ahead = await _heads[id];
      if (fix && ahead != null) {
        if (_fixed.length > 24) _fixed.clear();
        final b = _fixed[id] ??= () {
          final c = Uint8List.fromList(ahead!.bytes);
          fixHeader(c);
          return c;
        }();
        ahead = (info: ahead.info, bytes: b);
      }
      if (ahead != null && ahead.info.size == size && ahead.info.mime == info.mime && pos < ahead.bytes.length) {
        final stop = min(end + 1, ahead.bytes.length);
        res.add(Uint8List.sublistView(ahead.bytes, pos, stop));
        pos = stop;
      }
      // not fetched ahead: the header part is fetched from the first byte, fixed, and
      // sent from where it was asked for
      var skip = 0;
      BytesBuilder? hold;
      if (fix && pos <= end && pos < _headerSpan) {
        skip = pos;
        pos = 0;
        hold = BytesBuilder(copy: false);
      }
      void release() {
        final b = hold!.takeBytes();
        hold = null;
        fixHeader(b);
        if (skip < b.length) res.add(Uint8List.sublistView(b, skip));
      }

      while (pos <= end) {
        final to = (pos + _chunk - 1).clamp(pos, end);
        final up = http.Request('GET', info.url)
          ..headers.addAll(info.headers)
          ..headers['range'] = 'bytes=$pos-$to';
        final r = await _http.send(up).timeout(const Duration(seconds: 20));
        if (r.statusCode == 403 && !refreshed) {
          // the link expired or was revoked: get a new one and carry on
          await r.stream.drain<void>();
          refreshed = true;
          info = await resolver.resolve(id, fresh: true);
          continue;
        }
        if (r.statusCode != 206 && r.statusCode != 200) throw HttpException('upstream ${r.statusCode}');
        await for (final data in r.stream) {
          pos += data.length;
          if (hold != null) {
            hold!.add(data);
            if (pos >= _headerSpan) release();
          } else {
            res.add(data);
          }
        }
        if (hold != null && pos > end) release();
        await res.flush();
      }
    } catch (e) {
      // client went away (seek/skip) or upstream failed; the player will retry
      resolver.forget(id);
    } finally {
      await res.close().catchError((_) {});
    }
  }

  Future<void> _serveFile(HttpResponse res, File f, (int, int?)? range, bool head) async {
    final size = await f.length();
    final start = range?.$1 ?? 0;
    final end = (range?.$2 == null || range!.$2! >= size) ? size - 1 : range.$2!;
    res.statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent;
    res.headers
      ..contentType = ContentType.parse(f.path.endsWith('.webm') ? 'audio/webm' : 'audio/mp4')
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..contentLength = end - start + 1;
    if (range != null) res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
    if (!head) {
      var from = start;
      if (!f.path.endsWith('.webm') && start < _headerSpan) {
        // (see [fixHeader])
        final raf = await f.open();
        final b = await raf.read(min(_headerSpan, size));
        await raf.close();
        fixHeader(b);
        final stop = min(end + 1, b.length);
        res.add(Uint8List.sublistView(b, start, stop));
        from = stop;
      }
      if (from <= end) await res.addStream(f.openRead(from, end + 1)).catchError((_) {});
    }
    await res.close().catchError((_) {});
  }

  static (int, int?)? _parseRange(String? h) {
    if (h == null) return null;
    final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(h);
    if (m == null) return null;
    final s = int.tryParse(m.group(1)!) ?? 0;
    final e = int.tryParse(m.group(2)!);
    return (s, e);
  }

  /// Fetch a whole stream to a file (for downloads), reporting progress 0..1.
  Future<void> download(String videoId, File out, void Function(double) progress) async {
    var info = await resolver.resolve(videoId);
    final sink = out.openWrite();
    var pos = 0;
    var refreshed = false;
    try {
      while (pos < info.size) {
        final to = (pos + _chunk - 1).clamp(pos, info.size - 1);
        final r = await _http
            .send(http.Request('GET', info.url)
              ..headers.addAll(info.headers)
              ..headers['range'] = 'bytes=$pos-$to')
            .timeout(const Duration(seconds: 30));
        if (r.statusCode == 403 && !refreshed) {
          await r.stream.drain<void>();
          refreshed = true;
          info = await resolver.resolve(videoId, fresh: true);
          continue;
        }
        if (r.statusCode != 206 && r.statusCode != 200) throw HttpException('download failed (${r.statusCode})');
        await for (final data in r.stream) {
          sink.add(data);
          pos += data.length;
        }
        progress(pos / info.size);
      }
    } finally {
      await sink.close();
    }
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _http.close();
  }
}
