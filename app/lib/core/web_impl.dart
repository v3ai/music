import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'store.dart';

String get _origin => web.window.location.origin;

Uri serverUrl(String path) => Uri.parse('$_origin/$path');

http.Client newHttp() => _Relay();

// The browser won't let a page talk to YouTube and other sites, so requests to them
// go through the music server's relay, with the headers the browser won't send
// itself (user agent, origin, …) packed into one of its own.
class _Relay extends http.BaseClient {
  final _inner = BrowserClient();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    if (r.url.origin == _origin) {
      r.headers['x-music'] = '1';
      return _checked(await _inner.send(r));
    }
    final body = await r.finalize().toBytes();
    final q = http.Request(r.method, serverUrl('relay?u=${Uri.encodeQueryComponent(r.url.toString())}'))
      ..headers['x-music'] = '1'
      ..bodyBytes = body;
    if (r.headers.isNotEmpty) q.headers['x-relay-headers'] = jsonEncode(r.headers);
    final res = _checked(await _inner.send(q));
    return http.StreamedResponse(res.stream, res.statusCode, contentLength: res.contentLength, request: r, headers: res.headers, reasonPhrase: res.reasonPhrase);
  }

  @override
  void close() => _inner.close();
}

/// Signed out (or the sign-in was removed): back to the sign-in page.
http.StreamedResponse _checked(http.StreamedResponse r) {
  if (r.statusCode == 401) web.window.location.assign('/login');
  return r;
}

LibraryStore? serverStore() => _ServerStore();

class _ServerStore extends LibraryStore {
  final _http = BrowserClient();
  String? _etag;
  Uri get _url => serverUrl('api/library');

  Future<http.Response> _get(Map<String, String> headers) async {
    final r = await _http.get(_url, headers: {'x-music': '1', ...headers});
    if (r.statusCode == 401) web.window.location.assign('/login');
    return r;
  }

  @override
  Future<String?> read() async {
    final r = await _get(const {});
    if (r.statusCode == 404) {
      _etag = null;
      return null;
    }
    if (r.statusCode != 200) throw http.ClientException('library ${r.statusCode}');
    _etag = r.headers['etag'];
    return utf8.decode(r.bodyBytes);
  }

  @override
  Future<bool> write(String text) async {
    final r = await _http.put(
      _url,
      headers: {
        'x-music': '1',
        'content-type': 'application/json; charset=utf-8',
        ...(_etag == null ? {'if-none-match': '*'} : {'if-match': _etag!}),
      },
      body: utf8.encode(text),
    );
    if (r.statusCode == 401) web.window.location.assign('/login');
    if (r.statusCode == 412) return false;
    if (r.statusCode >= 300) throw http.ClientException('library ${r.statusCode}');
    _etag = r.headers['etag'];
    return true;
  }

  @override
  bool get shared => true;

  @override
  Future<String?> changed() async {
    final r = await _get({'if-none-match': ?_etag});
    if (r.statusCode != 200) return null;
    if (r.headers['etag'] == _etag) return null;
    _etag = r.headers['etag'];
    return utf8.decode(r.bodyBytes);
  }
}

bool webOnPhone() {
  final ua = web.window.navigator.userAgent;
  // iPads say they're Macs; they have touch screens, Macs don't
  return RegExp('Android|iPhone|iPad|iPod|Mobile').hasMatch(ua) || (ua.contains('Macintosh') && web.window.navigator.maxTouchPoints > 1);
}

void onVisible(void Function() f) {
  web.document.addEventListener(
    'visibilitychange',
    ((web.Event _) {
      if (web.document.visibilityState == 'visible') f();
    }).toJS,
  );
}

@JS('musicStartLink')
external String? get _startLink;

// (index.html keeps it: Flutter changes the address as it starts)
String? startLink() => _startLink;

Future<bool> webShare({String? text, String? title, String? fileName, String? fileText}) async {
  final nav = web.window.navigator;
  final data = web.ShareData();
  if (title != null) data.title = title;
  if (text != null) data.text = text;
  if (fileName != null) {
    data.files = [
      web.File([(fileText ?? '').toJS].toJS, fileName, web.FilePropertyBag(type: 'application/json')),
    ].toJS;
  }
  try {
    if (!nav.canShare(data)) return false;
  } catch (_) {
    return false; // no share sheet in this browser
  }
  try {
    await nav.share(data).toDart;
  } catch (_) {
    // cancelled
  }
  return true;
}

void webDownload(String name, String text) {
  final blob = web.Blob([text.toJS].toJS, web.BlobPropertyBag(type: 'application/json'));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body!.append(a);
  a.click();
  a.remove();
  Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
}

Future<String?> signedInAs() async {
  try {
    final r = await BrowserClient().get(serverUrl('api/me'), headers: {'x-music': '1'});
    return r.statusCode == 200 ? (jsonDecode(r.body) as Map)['user'] as String? : null;
  } catch (_) {
    return null;
  }
}

void signOut() {
  BrowserClient().post(serverUrl('logout'), headers: {'x-music': '1'}).whenComplete(() => web.window.location.assign('/login')).ignore();
}
