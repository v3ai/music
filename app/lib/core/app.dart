import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import '../yt/innertube.dart';
import '../yt/ytm.dart';
import 'desktop_integration.dart';
import 'downloads.dart';
import 'images.dart';
import 'library.dart';
import 'player.dart';
import 'proxy.dart';
import 'streams.dart';
import 'tabs.dart';
import 'ug.dart';
import 'updater.dart';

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
  static late final Directory dataDir;

  static bool get isDesktop => Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  static Future<void> init() async {
    if (Platform.isLinux || Platform.isWindows) JustAudioMediaKit.ensureInitialized(linux: true, windows: true);

    final support = await getApplicationSupportDirectory();
    final cache = await getApplicationCacheDirectory();
    dataDir = support;
    NetArt.dir = Directory('${cache.path}/art');

    final locale = Platform.localeName; // e.g. en_US
    final parts = locale.split(RegExp(r'[_.-]'));
    final gl = parts.length > 1 && parts[1].length == 2 ? parts[1].toUpperCase() : 'US';

    lib = Library(support);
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
    if (Platform.isIOS) {
      try {
        await (await AudioSession.instance).configure(const AudioSessionConfiguration.music());
      } catch (_) {}
    }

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
