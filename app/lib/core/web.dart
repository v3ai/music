// What the web app does differently, in one place: requests to other sites go
// through the music server, the library is kept on the server, and sharing and
// saving use the browser. The apps get the plain versions.
export 'web_stub.dart' if (dart.library.js_interop) 'web_impl.dart';
