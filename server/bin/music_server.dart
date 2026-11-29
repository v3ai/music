import 'dart:io';

import '../src/accounts.dart';
import '../src/server.dart';

/// Set when a release is built (-Dversion=1.2.3).
const version = String.fromEnvironment('version', defaultValue: 'dev');

const _usage = '''
music-server: the music web app, served from your own computer.

  music-server [serve]        run it (Ctrl+C to stop)
  music-server adduser NAME   let someone sign in (asks for their password)
  music-server passwd NAME    change a password (signs them out everywhere)
  music-server deluser NAME   remove someone (their library is kept)
  music-server users          who can sign in
  music-server update         get the newest version (the web app updates with it)
  music-server version

Options for serve:
  --port N      default 8484 (or MUSIC_PORT)
  --host ADDR   default 127.0.0.1: only this computer (and a tunnel running on it).
                0.0.0.0 also lets other devices on your network in (or MUSIC_HOST)
  --data DIR    where accounts and libraries are kept (or MUSIC_SERVER_DATA)
                default ~/.local/share/music-server
  --web DIR     the web app's files (default: "web" next to this program)
  --proxy H:P   reach YouTube and the other sites through this HTTP proxy, e.g.
                Cloudflare WARP on a cloud server (or MUSIC_PROXY)
''';

Future<void> main(List<String> argv) async {
  final args = List.of(argv);
  String? opt(String name) {
    final i = args.indexOf('--$name');
    if (i < 0) return null;
    if (i + 1 >= args.length) _fail('--$name needs a value');
    final v = args[i + 1];
    args.removeRange(i, i + 2);
    return v;
  }

  if (args.contains('-h') || args.contains('--help') || args.contains('help')) {
    stdout.write(_usage);
    return;
  }
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
  final data = Directory(opt('data') ?? env['MUSIC_SERVER_DATA'] ?? '${env['XDG_DATA_HOME'] ?? '$home/.local/share'}/music-server');
  final port = int.tryParse(opt('port') ?? env['MUSIC_PORT'] ?? '8484') ?? _fail('--port needs a number');
  final host = opt('host') ?? env['MUSIC_HOST'] ?? '127.0.0.1';
  final webDir = opt('web');
  final proxy = (opt('proxy') ?? env['MUSIC_PROXY'] ?? '').replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'/$'), '');
  if (proxy.isNotEmpty && !RegExp(r'^[A-Za-z0-9.\-\[\]:]+:\d+$').hasMatch(proxy)) _fail('--proxy should look like 127.0.0.1:8118');
  final accounts = Accounts(data);

  final cmd = args.isEmpty ? 'serve' : args.removeAt(0);
  String nameArg() {
    if (args.isEmpty) _fail('Which name? e.g. music-server $cmd alex');
    final n = args.first.trim().toLowerCase();
    if (!Accounts.nameOk.hasMatch(n)) _fail('Names are up to 32 lowercase letters, numbers, dots, dashes and underscores.');
    return n;
  }

  switch (cmd) {
    case 'serve':
      final web = Directory(webDir ?? _besideProgram('web'));
      if (!File('${web.path}/index.html').existsSync()) _fail('The web app isn’t at ${web.path} (use --web DIR).');
      Accounts.ensurePrivate(data);
      if (proxy.isNotEmpty) HttpOverrides.global = _Proxied(proxy);
      final server = MusicServer(data: data, web: web, accounts: accounts);
      try {
        await server.start(host, port);
      } on SocketException catch (e) {
        _fail('Couldn’t listen on $host:$port (${e.osError?.message ?? e.message}). Is it already running?');
      }
      log('music-server $version');
      log('music server on http://${host == '0.0.0.0' ? 'localhost' : host}:$port');
      log('accounts and libraries: ${data.path}');
      if (proxy.isNotEmpty) log('reaching other sites through the proxy at $proxy');
      if (accounts.names.isEmpty) log('nobody can sign in yet: run  music-server adduser NAME');
      ProcessSignal.sigint.watch().listen((_) => exit(0));
      if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen((_) => exit(0));
    case 'adduser':
      final n = nameArg();
      if (accounts.exists(n)) _fail('$n can already sign in. To change the password: music-server passwd $n');
      accounts.setPassword(n, _askPassword());
      stdout.writeln('$n can sign in now.');
    case 'passwd':
      final n = nameArg();
      if (!accounts.exists(n)) _fail('Nobody called $n. Add them: music-server adduser $n');
      accounts.setPassword(n, _askPassword());
      stdout.writeln('Changed. $n is signed out everywhere and signs in with the new password.');
    case 'deluser':
      final n = nameArg();
      if (!accounts.remove(n)) _fail('Nobody called $n.');
      stdout.writeln('$n can’t sign in any more. Their library is still in ${data.path}/libraries.');
    case 'version':
      stdout.writeln(version);
    case 'update':
      await _update();
    case 'users':
      final names = accounts.names;
      stdout.writeln(names.isEmpty ? 'Nobody yet. Add someone: music-server adduser NAME' : names.join('\n'));
    default:
      stderr.write(_usage);
      exit(64);
  }
}

/// Every connection to another site goes through an HTTP proxy (the server's own
/// address is fine; YouTube refuses to play songs to cloud servers' addresses).
class _Proxied extends HttpOverrides {
  _Proxied(this.proxy);
  final String proxy;
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)
    ..findProxy = (uri) => const {'127.0.0.1', 'localhost', '::1'}.contains(uri.host) ? 'DIRECT' : 'PROXY $proxy';
}

/// Replace this program (and the web app next to it) with the newest release, then
/// restart the service if it's running as one.
Future<void> _update() async {
  try {
    await _updateNow();
  } on _UpdateError catch (e) {
    _fail(e.message);
  }
}

class _UpdateError {
  _UpdateError(this.message);
  final String message;
}

Future<void> _updateNow() async {
  final exe = File(Platform.resolvedExecutable);
  if (version == 'dev' || !Platform.isLinux) throw _UpdateError('Only an installed music-server (Linux) can update itself.');
  final dir = exe.parent;
  final http = HttpClient()..userAgent = 'music-server/$version';
  try {
    final q = await http.getUrl(Uri.parse('https://github.com/v3ai/music/releases/latest'));
    q.followRedirects = false;
    final r = await q.close();
    await r.drain<void>();
    final tag = r.headers.value(HttpHeaders.locationHeader)?.split('/').last ?? '';
    if (!RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) throw _UpdateError('Couldn’t find the newest version.');
    if (tag == 'v$version') {
      stdout.writeln('Up to date ($version).');
      return;
    }
    final m = (await Process.run('uname', ['-m'])).stdout.toString().trim();
    final arch = m == 'aarch64' || m == 'arm64' ? 'arm64' : 'x64';
    final url = 'https://github.com/v3ai/music/releases/download/$tag/music-server-linux-$arch.tar.gz';
    stdout.writeln('Getting $tag…');
    final tmp = await Directory.systemTemp.createTemp('music-server-');
    try {
      final d = await http.getUrl(Uri.parse(url));
      final res = await d.close();
      if (res.statusCode != 200) throw _UpdateError('Download failed (${res.statusCode}): $url');
      final tgz = File('${tmp.path}/s.tar.gz');
      await res.pipe(tgz.openWrite());
      final x = await Process.run('tar', ['-xzf', tgz.path, '-C', tmp.path]);
      final got = Directory('${tmp.path}/music-server');
      if (x.exitCode != 0 || !File('${got.path}/music-server').existsSync() || !File('${got.path}/web/index.html').existsSync()) {
        throw _UpdateError('That download didn’t look right; nothing changed.');
      }
      // swap the whole folder, so the program and the web app always match
      final next = Directory('${dir.path}.new'), old = Directory('${dir.path}.old');
      for (final d in [next, old]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
      final cp = await Process.run('cp', ['-a', got.path, next.path]);
      if (cp.exitCode != 0) throw _UpdateError('Couldn’t copy the new version (${cp.stderr.toString().trim()}); nothing changed.');
      dir.renameSync(old.path);
      next.renameSync(dir.path);
      old.deleteSync(recursive: true);
    } finally {
      tmp.deleteSync(recursive: true);
    }
    stdout.writeln('Updated to $tag.');
    final active = await Process.run('systemctl', ['--user', 'is-active', 'music-server']);
    if (active.stdout.toString().trim() == 'active') {
      await Process.run('systemctl', ['--user', 'restart', 'music-server']);
      stdout.writeln('Restarted the music-server service.');
    } else {
      stdout.writeln('Restart music-server to use it.');
    }
  } finally {
    http.close();
  }
}

String _besideProgram(String name) {
  final exe = File(Platform.resolvedExecutable);
  // compiled: next to the program; `dart run`: the app's web build
  if (!exe.path.endsWith('/dart') && !exe.path.endsWith(r'\dart.exe')) return '${exe.parent.path}/$name';
  return '${File.fromUri(Platform.script).parent.parent.parent.path}/app/build/web';
}

String _askPassword() {
  if (!stdin.hasTerminal) {
    // piped in (for scripts): one line
    final p = stdin.readLineSync() ?? '';
    if (p.length < 8) _fail('Passwords need at least 8 characters.');
    return p;
  }
  String read(String prompt) {
    stdout.write(prompt);
    stdin.echoMode = false;
    try {
      return stdin.readLineSync() ?? '';
    } finally {
      stdin.echoMode = true;
      stdout.writeln();
    }
  }

  for (;;) {
    final a = read('Password (at least 8 characters): ');
    if (a.length < 8) {
      stdout.writeln('Too short.');
      continue;
    }
    if (read('Again: ') == a) return a;
    stdout.writeln('Those didn’t match. Try again.');
  }
}

Never _fail(String msg) {
  stderr.writeln(msg);
  exit(1);
}
