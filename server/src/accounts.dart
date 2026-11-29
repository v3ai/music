import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Who may use the server, and who's signed in. Kept in two files in the data folder
/// (readable only by you), so the `music-server adduser` etc. commands can change them
/// while the server runs; the server notices.
class Accounts {
  Accounts(this.dir);
  final Directory dir;

  File get _usersFile => File('${dir.path}/users.json');
  File get _sessionsFile => File('${dir.path}/sessions.json');

  var _users = <String, Map<String, dynamic>>{};
  var _sessions = <String, Map<String, dynamic>>{}; // sha256(token) → {user, created}
  DateTime? _usersAt, _sessionsAt;

  static final nameOk = RegExp(r'^[a-z0-9][a-z0-9._-]{0,31}$');
  static const _iterations = 300000;
  static const sessionDays = 400; // the longest browsers keep a cookie
  static final _random = Random.secure();

  List<String> get names => (_fresh()._users.keys.toList()..sort());
  bool exists(String name) => _fresh()._users.containsKey(name);

  /// Add someone, or change their password (which signs them out everywhere).
  void setPassword(String name, String password) {
    _fresh();
    final salt = _bytes(16);
    _users[name] = {
      'salt': base64.encode(salt),
      'iterations': _iterations,
      'hash': base64.encode(_pbkdf2(password, salt, _iterations)),
      'created': _users[name]?['created'] ?? DateTime.now().toIso8601String(),
    };
    _sessions.removeWhere((_, s) => s['user'] == name);
    _save();
  }

  bool remove(String name) {
    _fresh();
    if (_users.remove(name) == null) return false;
    _sessions.removeWhere((_, s) => s['user'] == name);
    _save();
    return true;
  }

  /// [check] on another thread (it takes about half a second).
  Future<bool> checkAsync(String name, String password) {
    final u = _fresh()._users[name];
    return Isolate.run(() => _verify(u, password));
  }

  bool check(String name, String password) => _verify(_fresh()._users[name], password);

  static bool _verify(Map<String, dynamic>? u, String password) {
    if (u == null) {
      _pbkdf2(password, Uint8List(16), _iterations); // take as long as a real check
      return false;
    }
    final want = base64.decode(u['hash'] as String);
    final got = _pbkdf2(password, base64.decode(u['salt'] as String), u['iterations'] as int);
    var diff = want.length ^ got.length;
    for (var i = 0; i < min(want.length, got.length); i++) {
      diff |= want[i] ^ got[i];
    }
    return diff == 0;
  }

  /// A new sign-in for [user]: the token goes in their cookie; only its hash is kept.
  String signIn(String user) {
    _fresh();
    final token = base64Url.encode(_bytes(32)).replaceAll('=', '');
    _sessions[_hash(token)] = {'user': user, 'created': DateTime.now().millisecondsSinceEpoch};
    _save();
    return token;
  }

  void signOut(String token) {
    if (_fresh()._sessions.remove(_hash(token)) != null) _save();
  }

  /// Who [token] belongs to, if it's a current sign-in.
  String? user(String? token) {
    if (token == null || token.length < 20) return null;
    final s = _fresh()._sessions[_hash(token)];
    if (s == null) return null;
    final age = DateTime.now().millisecondsSinceEpoch - (s['created'] as int);
    if (age > sessionDays * Duration.millisecondsPerDay) return null;
    final name = s['user'] as String;
    return _users.containsKey(name) ? name : null;
  }

  // ---------------------------------------------------------------- files

  Accounts _fresh() {
    _usersAt = _reload(_usersFile, _usersAt, (j) => _users = j);
    _sessionsAt = _reload(_sessionsFile, _sessionsAt, (j) => _sessions = j);
    return this;
  }

  static DateTime? _reload(File f, DateTime? seen, void Function(Map<String, Map<String, dynamic>>) set) {
    try {
      final at = f.lastModifiedSync();
      if (at == seen) return seen;
      final j = jsonDecode(f.readAsStringSync()) as Map;
      set({for (final e in j.entries) e.key as String: Map<String, dynamic>.from(e.value as Map)});
      return at;
    } on PathNotFoundException {
      set({});
      return null;
    }
  }

  void _save() {
    ensurePrivate(dir);
    _usersAt = _write(_usersFile, _users);
    _sessionsAt = _write(_sessionsFile, _sessions);
  }

  static DateTime _write(File f, Object data) {
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(data), flush: true);
    if (!Platform.isWindows) Process.runSync('chmod', ['600', tmp.path]);
    tmp.renameSync(f.path);
    return f.lastModifiedSync();
  }

  /// The data folder: yours only.
  static void ensurePrivate(Directory dir) {
    if (!dir.existsSync()) dir.createSync(recursive: true);
    if (!Platform.isWindows) Process.runSync('chmod', ['700', dir.path]);
  }

  // ---------------------------------------------------------------- crypto

  static Uint8List _bytes(int n) => Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

  static String _hash(String token) => sha256.convert(utf8.encode(token)).toString();

  // PBKDF2-HMAC-SHA256, one 32-byte block
  static List<int> _pbkdf2(String password, List<int> salt, int iterations) {
    final mac = Hmac(sha256, utf8.encode(password));
    var u = mac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = List<int>.of(u);
    for (var i = 1; i < iterations; i++) {
      u = mac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return out;
  }
}

/// Slows down password guessing: after too many wrong passwords for a name or from
/// one place, sign-ins there wait a while.
class Throttle {
  final _fails = <String, List<DateTime>>{};
  static const window = Duration(minutes: 15);

  bool blocked(String key, int limit) {
    final now = DateTime.now();
    final l = _fails[key]?..removeWhere((t) => now.difference(t) > window);
    return (l?.length ?? 0) >= limit;
  }

  int count(String key) {
    final now = DateTime.now();
    return (_fails[key]?..removeWhere((t) => now.difference(t) > window))?.length ?? 0;
  }

  void fail(String key) => (_fails[key] ??= []).add(DateTime.now());
  void clear(String key) => _fails.remove(key);
}
