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

  /// Where the player gets a song (the web app: from the music server).
  Uri urlFor(String videoId, {int attempt = 0}) {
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

  /// The start of a song with the lengths in its MP4 header set to zero ([fixHeader]),
  /// for `?fix=0` (an experiment: which way Safari gets the length right).
  final _fixed = <String, Uint8List>{};

  /// YouTube's audio is fragmented MP4 whose header (moov) states the whole length,
  /// though the fragments after it hold all the audio; Safari seems to add the two
  /// up and think the song twice as long. This zeroes those header lengths in place
  /// (the same size, so nothing moves). Returns false if it found nothing to change.
  static bool fixHeader(Uint8List b) {
    var changed = false;
    void walk(int off, int end, List<String> path) {
      while (off + 8 <= end) {
        final size = ByteData.sublistView(b, off, off + 4).getUint32(0);
        final type = String.fromCharCodes(b.sublist(off + 4, off + 8));
        if (size < 8 || off + size > b.length) return;
        final body = off + 8;
        final v = b[body];
        void zero(int at, int len) {
          for (var i = 0; i < len; i++) {
            b[at + i] = 0;
          }
          changed = true;
        }

        switch (type) {
          case 'mvhd' || 'mdhd':
            v == 0 ? zero(body + 16, 4) : zero(body + 24, 8);
          case 'tkhd':
            v == 0 ? zero(body + 20, 4) : zero(body + 28, 8);
          case 'moov' || 'trak' || 'mdia':
            walk(body, off + size, [...path, type]);
        }
        if (path.isEmpty && type == 'moov') return;
        off += size;
      }
    }

    walk(0, b.length, const []);
    return changed;
  }

  /// Serves `/stream/<video id>` (with ranges, for seeking): the downloaded copy if
  /// there is one, otherwise the audio from YouTube. The music server uses it too.
  Future<void> handle(HttpRequest req) async {
    final res = req.response;
    final seg = req.uri.pathSegments;
    if (seg.length != 2 || seg[0] != 'stream' || (req.method != 'GET' && req.method != 'HEAD')) {
      res.statusCode = HttpStatus.notFound;
      return res.close();
    }
    final id = seg[1];
    final head = req.method == 'HEAD';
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
      // the start of the song, if it was fetched ahead (and is the same file)
      final fix = req.uri.queryParameters['fix'] == '0';
      if (fix && !_heads.containsKey(id)) await warm(id);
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
          res.add(data);
          pos += data.length;
        }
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
    if (!head) await res.addStream(f.openRead(start, end + 1)).catchError((_) {});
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
