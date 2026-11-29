import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import '../yt/innertube.dart';
import '../yt/ytm.dart';
import 'desktop_integration.dart';
import 'downloads.dart';
import 'env.dart';
import 'images.dart';
import 'library.dart';
import 'player.dart';
import 'proxy.dart';
import 'store.dart';
import 'streams.dart';
import 'tabs.dart';
import 'ug.dart';
import 'updater.dart';
import 'web.dart';

/// The app's services, created once at startup.
class App {
  static late final Library lib;
  static late final Ytm ytm;
  static late final StreamResolver resolver;
  static late final StreamProxy proxy;
  static late final Player player;
  static late final Downloads downloads;
  static late final AlbumArt art;
  static late final Tabs tabs;
  static late final UltimateGuitar ug;
  static late final Updater updater;
  static late final Directory dataDir; // not in the web app

  static bool get isDesktop => Env.desktop;

  /// Downloads, the art cache and updates: the apps only (the web app streams from
  /// its server and is always up to date).
  static bool get local => !isWeb;

  static Future<void> init() async {
    if (isWeb) return _initWeb();
    if (Env.linux || Env.windows) JustAudioMediaKit.ensureInitialized(linux: true, windows: true);

    final support = await getApplicationSupportDirectory();
    final cache = await getApplicationCacheDirectory();
    dataDir = support;
    NetArt.dir = Directory('${cache.path}/art');

    final parts = Platform.localeName.split(RegExp(r'[_.-]')); // e.g. en_US
    final gl = _country(parts.length > 1 ? parts[1] : null);

    lib = Library(FileStore(support));
    await lib.load();
    NetArt.limit = lib.setting<num>('artCacheMB', 300).toInt() << 20;
    Future.delayed(const Duration(seconds: 20), NetArt.trim);
    ytm = Ytm(client: InnerTube(hl: 'en', gl: gl));
    resolver = StreamResolver(configFile: File('${support.path}/clients.json'));
    resolver.refreshClients().ignore();
    proxy = StreamProxy(resolver, localFile: (id) => lib.localFile(id));
    await proxy.start();
    art = AlbumArt(lib, ytm);
    tabs = Tabs(Directory('${cache.path}/tabs'));
    ug = UltimateGuitar(Directory('${cache.path}/tabs'));
    downloads = Downloads(lib, resolver, proxy, ytm, Directory('${support.path}/downloads'));
    player = Player(lib, ytm, resolver, proxy, art);

    // iPhone: a music app's sound (plays with the mute switch on, and in the background)
    if (Env.ios) {
      try {
        await (await AudioSession.instance).configure(const AudioSessionConfiguration.music());
      } catch (_) {}
    }

    await _startPlayer();
    downloads.start();
    integrateAppImage().ignore();
    updater = Updater(Directory('${support.path}/updates'));
    updater.start().ignore();

    // for automated tests: start playing a song as soon as the app opens
    // (a video id, "q:" and something to search for, or "open:" and a link)
    // (or a "test-play" file in the app's folder, where there's no way to set one: iPhone)
    var test = Platform.environment['MUSIC_TEST_PLAY'];
    final testFile = File('${support.path}/test-play');
    if (testFile.existsSync()) {
      test = testFile.readAsStringSync().trim();
      testFile.deleteSync();
    }
    if (test != null && test.isNotEmpty) _testPlay(test).ignore();
  }

  /// The web app: the music server keeps the library and finds the streams; everything
  /// else is the same app.
  static Future<void> _initWeb() async {
    final gl = _country(PlatformDispatcher.instance.locale.countryCode);
    lib = Library(serverStore()!);
    await lib.load();
    onVisible(() => lib.sync());
    Timer.periodic(const Duration(minutes: 1), (_) => lib.sync());
    ytm = Ytm(client: InnerTube(hl: 'en', gl: gl));
    resolver = StreamResolver();
    proxy = StreamProxy(resolver, localFile: (_) => null);
    art = AlbumArt(lib, ytm);
    tabs = Tabs(null);
    ug = UltimateGuitar(null);
    downloads = Downloads(lib, resolver, proxy, ytm, Directory('downloads'));
    player = Player(lib, ytm, resolver, proxy, art);
    await _startPlayer();
    updater = Updater(Directory('updates'));
    final test = Uri.base.queryParameters['test-play'];
    if (test != null && test.isNotEmpty) _testPlay(test).ignore();
  }

  static String _country(String? c) => c != null && c.length == 2 ? c.toUpperCase() : 'US';

  static Future<void> _startPlayer() async {
    MusicHandler handler;
    try {
      handler = await AudioService.init(
        builder: () => MusicHandler(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'io.github.v3ai.music.playback',
          androidNotificationChannelName: 'Playback',
          androidNotificationIcon: 'drawable/ic_stat_music',
          androidNotificationOngoing: true,
          androidStopForegroundOnPause: true,
        ),
      );
    } catch (_) {
      // platforms without media-session support (e.g. Windows): play without OS controls
      handler = MusicHandler();
    }
    await player.init(handler);
  }

  static Future<void> _testPlay(String what) async {
    // "open:" and a link: open it the way the system would (it comes back to this app)
    if (what.startsWith('open:')) {
      await Future.delayed(const Duration(seconds: 5));
      return openUrl(what.substring(5));
    }
    Track? t;
    try {
      t = what.startsWith('q:') ? (await ytm.searchSongs(what.substring(2))).firstOrNull : (await ytm.radio(what)).where((r) => r.id == what).firstOrNull;
    } catch (_) {}
    await player.playTrack(t ?? Track(id: what, title: 'Test'));
  }
}
