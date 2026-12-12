import 'package:http/http.dart' as http;

import 'store.dart';

/// An HTTP client for talking to other sites.
http.Client newHttp() => http.Client();

/// An address on the music server (web app only).
Uri serverUrl(String path) => throw UnsupportedError('not the web app');

/// The library kept on the music server (web app only).
LibraryStore? serverStore() => null;

bool webOnPhone() => false;

/// Whether this is Safari (or another browser on an iPhone, all Safari inside), which
/// plays HLS playlists itself.
bool webPlaysHls() => false;

/// Calls [f] whenever the web app comes back into view.
void onVisible(void Function() f) {}

/// A playlist link the web app was opened with.
String? startLink() => null;

/// The browser's share sheet. False if there isn't one.
Future<bool> webShare({String? text, String? title, String? fileName, String? fileText}) async => false;

/// Save a file to the browser's downloads.
void webDownload(String name, String text) {}

/// Who's signed in to the music server (web app only).
Future<String?> signedInAs() async => null;

void signOut() {}

/// The space the notch and home bar take (web app only). (top, right, bottom, left)
(double, double, double, double) safeInsets() => (0, 0, 0, 0);

/// Calls [f] when the window changes size (web app only).
void onResize(void Function() f) {}

/// For automated tests of the web app.
void exposeTest(String Function(String cmd, String arg) handler) {}
