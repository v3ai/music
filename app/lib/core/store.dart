import 'dart:io';

/// Where the library is kept: a file in the app's folder, or (the web app) the
/// music server.
abstract class LibraryStore {
  /// The saved library, or null if there isn't one yet.
  Future<String?> read();

  /// Save it. False if another device saved first: read, merge, and try again.
  Future<bool> write(String text);

  /// The saved library, if another device changed it since the last read or write.
  /// (Whatever this returns, the library takes in.)
  Future<String?> changed() async => null;

  /// Shared between devices (the web app's, on the server).
  bool get shared => false;

  /// The saved copy couldn't be read: keep it somewhere before it's replaced.
  Future<void> keepBroken() async {}
}

class FileStore extends LibraryStore {
  FileStore(this.dir);
  final Directory dir;
  File get _file => File('${dir.path}/library.json');

  @override
  Future<String?> read() async => await _file.exists() ? _file.readAsString() : null;

  @override
  Future<bool> write(String text) async {
    await dir.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(_file.path);
    return true;
  }

  @override
  Future<void> keepBroken() async {
    try {
      await _file.copy('${_file.path}.broken');
    } catch (_) {}
  }
}
