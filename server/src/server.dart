import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// the app's own code for finding and streaming songs
import '../../app/lib/core/proxy.dart';
import '../../app/lib/core/streams.dart';
import 'accounts.dart';
import 'pages.dart';

/// The music web app's server: serves the app, signs people in, keeps each person's
/// library, streams songs, and relays the app's requests to YouTube Music and the
/// tab and chord sites (a browser can't talk to them itself).
class MusicServer {
  MusicServer({required this.data, required this.web, required this.accounts});

  final Directory data;
  final Directory web;
  final Accounts accounts;

  late final resolver = StreamResolver(configFile: File('${data.path}/clients.json'));
  late final proxy = StreamProxy(resolver, localFile: (_) => null);
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..userAgent = null;
  final _throttle = Throttle();
  final _gzipped = <String, (String, List<int>)>{}; // path → (etag, gzipped bytes)
  final _writing = <String, Future<void>>{};

  static const cookie = 'music_session';

  /// Sites the app may reach through the relay.
  static bool relayAllowed(String host) {
    const exact = {
      'music.youtube.com', 'www.youtube.com', 'youtube.com', 'youtubei.googleapis.com',
      'www.songsterr.com', 'dqsljvtekg760.cloudfront.net', 'www.ultimate-guitar.com', 'tabs.ultimate-guitar.com',
    };
    const suffixes = ['.ytimg.com', '.googleusercontent.com', '.ggpht.com'];
    host = host.toLowerCase();
    return exact.contains(host) || suffixes.any(host.endsWith);
  }

  static final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  Future<HttpServer> start(String host, int port) async {
    final s = await HttpServer.bind(host, port);
    s.idleTimeout = const Duration(seconds: 60);
    s.listen(handle);
    resolver.refreshClients().ignore();
    Timer.periodic(const Duration(hours: 6), (_) => resolver.refreshClients().ignore());
    return s;
  }

  Future<void> handle(HttpRequest req) async {
    final res = req.response;
    try {
      res.headers
        ..set('x-content-type-options', 'nosniff')
        ..set('referrer-policy', 'same-origin');
      await _route(req);
    } catch (e) {
      log('error: ${req.method} ${req.uri.path}: $e');
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _route(HttpRequest req) async {
    final path = req.uri.path;
    if (path == '/login') return req.method == 'POST' ? _login(req) : _page(req.response, loginPage(next: _next(req)));
    final user = accounts.user(_token(req));

    final api = path.startsWith('/api/') || path == '/relay' || path == '/logout';
    final stream = path.startsWith('/stream/');
    if (api || stream) {
      if (user == null) return _text(req.response, HttpStatus.unauthorized, 'Sign in first');
      // only the app itself (other sites can't add this header without asking first)
      if (api && req.headers.value('x-music') != '1') return _text(req.response, HttpStatus.forbidden, 'Not allowed');
      if (path == '/logout') return _logout(req);
      if (path == '/api/me') return _json(req.response, {'user': user});
      if (path == '/api/library') return _library(req, user);
      if (path == '/relay') return _relay(req);
      final id = req.uri.pathSegments.length == 2 ? req.uri.pathSegments[1] : '';
      if (!_videoId.hasMatch(id)) return _text(req.response, HttpStatus.notFound, 'No such song');
      return proxy.handle(req);
    }
    return _static(req, user);
  }

  // ---------------------------------------------------------------- signing in

  String? _token(HttpRequest req) {
    for (final c in req.cookies) {
      if (c.name == cookie) return c.value;
    }
    return null;
  }

  /// Where someone was going before being sent to sign in (a path on this server).
  static String _next(HttpRequest req) {
    final n = req.uri.queryParameters['next'] ?? '/';
    return n.startsWith('/') && !n.startsWith('//') && !n.contains('\\') ? n : '/';
  }

  /// Who's asking: behind a tunnel (Tailscale Funnel, Cloudflare) everyone arrives
  /// from this computer, and the tunnel says who it really is.
  static String _from(HttpRequest req) {
    final remote = req.connectionInfo?.remoteAddress;
    if (remote != null && !remote.isLoopback) return remote.address;
    return req.headers.value('cf-connecting-ip') ?? req.headers.value('x-forwarded-for')?.split(',').first.trim() ?? 'tunnel';
  }

  bool _secure(HttpRequest req) {
    if (req.headers.value('x-forwarded-proto') == 'https') return true;
    final host = req.headers.host ?? '';
    return host == 'localhost' || host.endsWith('.ts.net');
  }

  Future<void> _login(HttpRequest req) async {
    final body = await _read(req, 10000);
    final form = body == null ? const <String, String>{} : Uri.splitQueryString(utf8.decode(body, allowMalformed: true));
    final name = (form['user'] ?? '').trim().toLowerCase();
    final password = form['password'] ?? '';
    final hash = form['hash'] ?? '';
    var next = form['next'] ?? '/';
    if (!next.startsWith('/') || next.startsWith('//') || next.contains('\\')) next = '/';
    final from = _from(req);
    // a lot of tries from one place, or at one name
    if (_throttle.blocked('ip:$from', from == 'tunnel' ? 40 : 10) || _throttle.blocked('user:$name', 10)) {
      log('sign-in refused (too many tries): "$name" from $from');
      return _page(req.response, loginPage(next: next, error: 'Too many tries. Wait 15 minutes and try again.'), status: HttpStatus.tooManyRequests);
    }
    if (name.isEmpty || !accounts.check(name, password)) {
      _throttle
        ..fail('ip:$from')
        ..fail('user:$name');
      log('sign-in failed: "$name" from $from');
      await Future.delayed(const Duration(milliseconds: 400));
      return _page(req.response, loginPage(next: next, user: name, error: 'That name and password don’t match.'), status: HttpStatus.unauthorized);
    }
    _throttle.clear('user:$name');
    log('signed in: $name from $from');
    final token = accounts.signIn(name);
    final c = Cookie(cookie, token)
      ..httpOnly = true
      ..path = '/'
      ..maxAge = Accounts.sessionDays * 86400
      ..sameSite = SameSite.lax
      ..secure = _secure(req);
    final res = req.response
      ..statusCode = HttpStatus.seeOther
      ..cookies.add(c)
      ..headers.set(HttpHeaders.locationHeader, next + (RegExp(r'^#[A-Za-z0-9_%=&?/.-]*$').hasMatch(hash) ? hash : ''))
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    await res.close();
  }

  Future<void> _logout(HttpRequest req) async {
    final t = _token(req);
    if (t != null) accounts.signOut(t);
    final res = req.response
      ..cookies.add(Cookie(cookie, '')
        ..path = '/'
        ..maxAge = 0
        ..httpOnly = true)
      ..statusCode = HttpStatus.noContent;
    await res.close();
  }

  // ---------------------------------------------------------------- library

  File _libFile(String user) => File('${data.path}/libraries/$user.json');

  static String _etagOf(List<int> bytes) => '"${sha256.convert(bytes).toString().substring(0, 32)}"';

  Future<void> _library(HttpRequest req, String user) async {
    final f = _libFile(user);
    final res = req.response..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (req.method == 'GET') {
      if (!f.existsSync()) return _text(res, HttpStatus.notFound, 'No library yet');
      final bytes = await f.readAsBytes();
      final etag = _etagOf(bytes);
      res.headers.set(HttpHeaders.etagHeader, etag);
      if (req.headers.value(HttpHeaders.ifNoneMatchHeader) == etag) {
        res.statusCode = HttpStatus.notModified;
        return res.close();
      }
      return _send(req, 'application/json; charset=utf-8', bytes);
    }
    if (req.method != 'PUT') return _text(res, HttpStatus.methodNotAllowed, 'GET or PUT');
    final body = await _read(req, 64 << 20);
    if (body == null) return _text(res, HttpStatus.requestEntityTooLarge, 'Too big');
    try {
      if (jsonDecode(utf8.decode(body)) is! Map) throw const FormatException();
    } catch (_) {
      return _text(res, HttpStatus.badRequest, 'Not a library');
    }
    // one save at a time per person
    final before = _writing[user] ?? Future.value();
    final done = Completer<void>();
    _writing[user] = done.future;
    try {
      await before;
      final exists = f.existsSync();
      final current = exists ? _etagOf(await f.readAsBytes()) : null;
      final ifMatch = req.headers.value(HttpHeaders.ifMatchHeader);
      final ifNone = req.headers.value(HttpHeaders.ifNoneMatchHeader);
      // saved from an older copy: the app reads the new one, merges, and saves again
      if ((ifMatch != null && ifMatch != current) || (ifNone == '*' && exists)) {
        if (current != null) res.headers.set(HttpHeaders.etagHeader, current);
        await _text(res, HttpStatus.preconditionFailed, 'Changed elsewhere');
        return;
      }
      await f.parent.create(recursive: true);
      if (exists) await f.copy('${f.path}.previous'); // one step back, just in case
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(body, flush: true);
      await tmp.rename(f.path);
      res.headers.set(HttpHeaders.etagHeader, _etagOf(body));
      await _text(res, HttpStatus.ok, 'Saved');
    } finally {
      done.complete();
      if (_writing[user] == done.future) _writing.remove(user);
    }
  }

  // ---------------------------------------------------------------- relay

  static const _dropHeaders = {
    'host', 'connection', 'content-length', 'transfer-encoding', 'cookie', 'accept-encoding', 'keep-alive', 'upgrade', 'te', 'trailer',
    'proxy-authorization', 'proxy-connection',
  };

  Future<void> _relay(HttpRequest req) async {
    final res = req.response;
    var url = Uri.tryParse(req.uri.queryParameters['u'] ?? '');
    if (url == null || url.scheme != 'https' || !relayAllowed(url.host)) return _text(res, HttpStatus.forbidden, 'Not a site the app uses');
    var method = req.method;
    if (!const {'GET', 'POST', 'HEAD'}.contains(method)) return _text(res, HttpStatus.methodNotAllowed, 'GET, POST or HEAD');
    final headers = <String, String>{};
    try {
      final h = req.headers.value('x-relay-headers');
      if (h != null) {
        for (final e in (jsonDecode(h) as Map).entries) {
          final k = '${e.key}'.toLowerCase();
          if (!_dropHeaders.contains(k) && !k.startsWith('sec-')) headers[k] = '${e.value}';
        }
      }
    } catch (_) {
      return _text(res, HttpStatus.badRequest, 'Bad headers');
    }
    var body = method == 'POST' ? await _read(req, 4 << 20) : null;
    if (method == 'POST' && body == null) return _text(res, HttpStatus.requestEntityTooLarge, 'Too big');

    HttpClientResponse up;
    for (var hop = 0;; hop++) {
      final r = await _client.openUrl(method, url!).timeout(const Duration(seconds: 20));
      r.followRedirects = false;
      headers.forEach(r.headers.set);
      if (body != null && body.isNotEmpty) r.add(body);
      up = await r.close().timeout(const Duration(seconds: 30));
      if (!up.isRedirect || hop == 5) break;
      // follow redirects here, and only to sites the app uses
      final loc = up.headers.value(HttpHeaders.locationHeader);
      await up.drain<void>();
      final to = loc == null ? null : url.resolve(loc);
      if (to == null || to.scheme != 'https' || !relayAllowed(to.host)) return _text(res, HttpStatus.badGateway, 'Redirected elsewhere');
      if (up.statusCode == 303 || ((up.statusCode == 301 || up.statusCode == 302) && method == 'POST')) {
        method = 'GET';
        body = null;
        headers.remove('content-type');
      }
      url = to;
    }
    final type = up.headers.contentType?.toString() ?? 'application/octet-stream';
    final image = type.startsWith('image/');
    res
      ..statusCode = up.statusCode
      ..headers.set(HttpHeaders.cacheControlHeader, image && up.statusCode == 200 ? 'private, max-age=2592000, immutable' : 'no-store');
    if (image || method == 'HEAD') {
      res.headers.contentType = ContentType.parse(type);
      await res.addStream(up);
      return res.close();
    }
    final bytes = await up.fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d));
    return _send(req, type, bytes.takeBytes());
  }

  // ---------------------------------------------------------------- the app's files

  static const _types = {
    'html': 'text/html; charset=utf-8', 'js': 'text/javascript; charset=utf-8', 'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json; charset=utf-8', 'webmanifest': 'application/manifest+json', 'wasm': 'application/wasm',
    'css': 'text/css; charset=utf-8', 'png': 'image/png', 'jpg': 'image/jpeg', 'svg': 'image/svg+xml', 'ico': 'image/x-icon',
    'otf': 'font/otf', 'ttf': 'font/ttf', 'woff2': 'font/woff2', 'map': 'application/json', 'symbols': 'text/plain; charset=utf-8',
    'txt': 'text/plain; charset=utf-8', 'bin': 'application/octet-stream', 'frag': 'text/plain; charset=utf-8',
  };

  Future<void> _static(HttpRequest req, String? user) async {
    final res = req.response;
    if (req.method != 'GET' && req.method != 'HEAD') return _text(res, HttpStatus.methodNotAllowed, 'GET');
    final segs = req.uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segs.any((s) => s.startsWith('.') || s.contains('\\'))) return _text(res, HttpStatus.notFound, 'Not found');
    var file = File([web.path, ...segs].join('/'));
    final isFile = segs.isNotEmpty && file.existsSync() && segs.last != 'index.html';
    if (!isFile) {
      // the app itself: any other path is a page inside it (e.g. /playlist#…)
      if (segs.isNotEmpty && segs.last.contains('.')) return _text(res, HttpStatus.notFound, 'Not found');
      if (user == null) {
        res
          ..statusCode = HttpStatus.seeOther
          ..headers.set(HttpHeaders.locationHeader, '/login${req.uri.path == '/' ? '' : '?next=${Uri.encodeQueryComponent(req.uri.path)}'}');
        return res.close();
      }
      file = File('${web.path}/index.html');
      res.headers
        ..set('x-frame-options', 'DENY')
        ..set(HttpHeaders.cacheControlHeader, 'no-cache');
    } else {
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache'); // checked each time, sent again only if changed
    }
    final stat = file.statSync();
    if (stat.type != FileSystemEntityType.file) return _text(res, HttpStatus.notFound, 'Not found');
    final etag = '"${stat.modified.millisecondsSinceEpoch.toRadixString(36)}-${stat.size.toRadixString(36)}"';
    res.headers.set(HttpHeaders.etagHeader, etag);
    if (req.headers.value(HttpHeaders.ifNoneMatchHeader) == etag) {
      res.statusCode = HttpStatus.notModified;
      return res.close();
    }
    final ext = file.path.split('.').last.toLowerCase();
    final type = _types[ext] ?? 'application/octet-stream';
    if (_compressible(type) && _acceptsGzip(req)) {
      var z = _gzipped[file.path];
      if (z == null || z.$1 != etag) _gzipped[file.path] = z = (etag, gzip.encode(await file.readAsBytes()));
      res.headers
        ..contentType = ContentType.parse(type)
        ..set(HttpHeaders.contentEncodingHeader, 'gzip')
        ..set(HttpHeaders.varyHeader, 'accept-encoding')
        ..contentLength = z.$2.length;
      if (req.method == 'GET') res.add(z.$2);
      return res.close();
    }
    res.headers
      ..contentType = ContentType.parse(type)
      ..contentLength = stat.size;
    if (req.method == 'GET') await res.addStream(file.openRead());
    return res.close();
  }

  // ---------------------------------------------------------------- helpers

  static bool _compressible(String type) =>
      type.startsWith('text/') || type.contains('json') || type.contains('javascript') || type == 'application/wasm' || type == 'image/svg+xml' || type.startsWith('font/');

  static bool _acceptsGzip(HttpRequest req) => (req.headers.value(HttpHeaders.acceptEncodingHeader) ?? '').contains('gzip');

  /// The request's body, or null if it's longer than [max] bytes.
  static Future<List<int>?> _read(HttpRequest req, int max) async {
    final b = BytesBuilder(copy: false);
    await for (final d in req) {
      b.add(d);
      if (b.length > max) return null;
    }
    return b.takeBytes();
  }

  Future<void> _send(HttpRequest req, String type, List<int> bytes) async {
    final res = req.response..headers.contentType = ContentType.parse(type);
    if (bytes.length > 1000 && _compressible(type) && _acceptsGzip(req)) {
      bytes = gzip.encode(bytes);
      res.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    }
    res.headers.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }

  static Future<void> _text(HttpResponse res, int status, String text) async {
    res
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..write(text);
    await res.close();
  }

  static Future<void> _json(HttpResponse res, Object data) async {
    res
      ..headers.contentType = ContentType.json
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..write(jsonEncode(data));
    await res.close();
  }

  static Future<void> _page(HttpResponse res, String html, {int status = HttpStatus.ok}) async {
    res
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('x-frame-options', 'DENY')
      ..headers.set('content-security-policy', "default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:")
      ..write(html);
    await res.close();
  }
}

void log(String s) => stdout.writeln('${DateTime.now().toIso8601String().substring(0, 19)} $s');
