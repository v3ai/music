// Checks that YouTube Music works from this machine with the app's own code:
// browsing, search, and streaming (finding each song's audio and downloading the
// start of it through the app's stream proxy). Used to see whether a server (for
// example a cloud VPS) gets blocked.
//
//   dart run tool/yt_check.dart [number of songs]
//
// With MUSIC_HTTP_PROXY=host:port, everything going to YouTube goes through that
// HTTP proxy (to see whether a proxy gets past a block).
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:music/core/proxy.dart';
import 'package:music/core/streams.dart';
import 'package:music/yt/innertube.dart';
import 'package:music/yt/ytm.dart';

class _Proxied extends HttpOverrides {
  _Proxied(this.proxy);
  final String proxy;
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)
    ..findProxy = (uri) => uri.host == '127.0.0.1' || uri.host == 'localhost' ? 'DIRECT' : 'PROXY $proxy';
}

Future<void> main(List<String> args) async {
  final via = Platform.environment['MUSIC_HTTP_PROXY'];
  if (via != null && via.isNotEmpty) {
    HttpOverrides.global = _Proxied(via);
    stdout.writeln('through the proxy at $via');
  }
  final n = args.isEmpty ? 10 : int.parse(args.first);
  final ytm = Ytm(client: InnerTube());
  final resolver = StreamResolver();
  await resolver.refreshClients().catchError((_) {});
  final proxy = StreamProxy(resolver, localFile: (_) => null);
  await proxy.start();

  var ok = true;
  Future<T?> step<T>(String what, Future<T> Function() f) async {
    final sw = Stopwatch()..start();
    try {
      final r = await f();
      stdout.writeln('ok    $what (${sw.elapsedMilliseconds} ms)');
      return r;
    } catch (e) {
      stdout.writeln('FAIL  $what: $e');
      ok = false;
      return null;
    }
  }

  final home = await step('home feed', ytm.home);
  stdout.writeln('      ${home?.length ?? 0} shelves');
  final ids = <String>{};
  for (final q in ['bohemian rhapsody', 'blinding lights', 'taylor swift', 'bad bunny', 'nirvana', 'daft punk']) {
    final songs = await step('search "$q"', () => ytm.searchSongs(q));
    ids.addAll((songs ?? const []).take(3).map((t) => t.id));
  }

  final client = http.Client();
  var played = 0;
  final tried = ids.take(n).toList();
  for (final id in tried) {
    final got = await step('stream $id', () async {
      final res = await client.send(http.Request('GET', proxy.urlFor(id))..headers['range'] = 'bytes=0-1048575');
      final body = <int>[];
      await for (final c in res.stream) {
        if (body.length < 2000000) body.addAll(c);
      }
      if (res.statusCode >= 300 || body.length < 100000) {
        // what YouTube said, straight from the resolver
        var why = String.fromCharCodes(body.take(300));
        try {
          await resolver.resolve(id, fresh: true);
        } catch (e) {
          why = '$e';
        }
        throw 'HTTP ${res.statusCode}: $why';
      }
      final bytes = body.length;
      return bytes;
    });
    if (got != null) played++;
  }
  stdout.writeln('\n$played of ${tried.length} songs streamed');
  await proxy.close();
  client.close();
  exit(ok && played == tried.length ? 0 : 1);
}
