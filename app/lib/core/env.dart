import 'dart:io' show Platform;

import 'web.dart';

/// Running in a browser (the web app). `dart:io`'s Platform doesn't work there, so
/// platform checks go through [Env].
const isWeb = bool.fromEnvironment('dart.library.js_interop');

abstract final class Env {
  static bool get android => !isWeb && Platform.isAndroid;
  static bool get ios => !isWeb && Platform.isIOS;
  static bool get linux => !isWeb && Platform.isLinux;
  static bool get windows => !isWeb && Platform.isWindows;
  static bool get macos => !isWeb && Platform.isMacOS;

  /// The desktop apps (not the web app, even on a computer).
  static bool get desktop => linux || windows || macos;

  /// A phone or tablet: the apps, or the web app opened on one.
  static bool get phone => android || ios || (isWeb && webOnPhone());
}
