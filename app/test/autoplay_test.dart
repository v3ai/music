// What plays after a song: the real player and search page, with no sound and no YouTube.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music/core/app.dart';
import 'package:music/core/images.dart';
import 'package:music/core/library.dart';
import 'package:music/core/player.dart';
import 'package:music/core/proxy.dart';
import 'package:music/core/store.dart';
import 'package:music/core/streams.dart';
import 'package:music/models.dart';
import 'package:music/ui/pages/search.dart';
import 'package:music/ui/theme.dart';
import 'package:music/yt/ytm.dart';

class _Audio extends JustAudioPlatform {
  @override
  Future<AudioPlayerPlatform> init(InitRequest r) async => _AudioPlayer(r.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async => DisposePlayerResponse();
  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(DisposeAllPlayersRequest r) async => DisposeAllPlayersResponse();
}

class _AudioPlayer extends AudioPlayerPlatform {
  _AudioPlayer(super.id);
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    const d = Duration(minutes: 3);
    _events.add(PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: d,
      duration: d,
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ));
    return LoadResponse(duration: d);
  }

  @override
  Future<PlayResponse> play(PlayRequest r) async => PlayResponse();
  @override
  Future<PauseResponse> pause(PauseRequest r) async => PauseResponse();
  @override
  Future<SeekResponse> seek(SeekRequest r) async => SeekResponse();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async => SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async => SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest r) async => SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(SetSkipSilenceRequest r) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async => SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(SetShuffleModeRequest r) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(SetShuffleOrderRequest r) async => SetShuffleOrderResponse();
}

class _Store extends LibraryStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<bool> write(String text) async => true;
}

class _Streams extends StreamResolver {
  @override
  Future<StreamInfo> resolve(String videoId, {bool fresh = false}) async => throw StateError('no YouTube in tests');
}

Track _t(String id, String title, String artist) => Track(id: id, title: title, artists: [ArtistRef(artist)], duration: 180);

final _peep = _t('peep', 'Falling Down (Bonus Track)', 'Lil Peep');
final _kyng = _t('kyng', 'Falling Down', 'Kyng');

class _Music extends Ytm {
  final waits = <String, Completer<void>>{};
  @override
  Future<SearchResults> search(String q) async => SearchResults(top: null, songs: [_peep, _kyng], videos: const [], albums: const [], artists: const [], playlists: const []);
  @override
  Future<List<Track>> radio(String videoId, {String? playlistId}) async {
    await waits[videoId]?.future;
    return [
      for (final t in [_peep, _kyng]) if (t.id == videoId) t,
      _t('$videoId-other', 'Falling Down', 'Somebody Else'),
      for (var i = 0; i < 5; i++) _t('$videoId-$i', 'Like $videoId $i', 'Artist $i'),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Music music;
  late Player p;

  // (the search page's test needs the shared ones, which can be set only once)
  Future<void> setUpPlayer({bool shared = false}) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final c in ['com.ryanheise.audio_session', 'com.ryanheise.just_audio.methods']) {
      messenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    JustAudioPlatform.instance = _Audio();
    final lib = Library(_Store());
    music = _Music();
    final streams = _Streams();
    final proxy = StreamProxy(streams, localFile: (_) => null);
    await proxy.start();
    final art = AlbumArt(lib, music);
    p = Player(lib, music, streams, proxy, art);
    p.handler = MusicHandler()..player = p;
    if (shared) {
      App.lib = lib;
      App.ytm = music;
      App.art = art;
      App.player = p;
    }
  }

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 100));
  List<String> ids() => [for (final t in p.queue) t.id];

  test('a song, then songs like it', () async {
    await setUpPlayer();
    await p.playTrack(_peep);
    await settle();
    expect(ids(), ['peep', for (var i = 0; i < 5; i++) 'peep-$i']);
  });

  test('another song played before the first one’s similar songs arrive', () async {
    await setUpPlayer();
    music.waits['peep'] = Completer();
    await p.playTrack(_peep);
    await p.playTrack(_kyng);
    await settle();
    music.waits['peep']!.complete();
    await settle();
    expect(ids(), ['kyng', for (var i = 0; i < 5; i++) 'kyng-$i']);
  });

  test('next, pressed before the similar songs arrive, waits for them', () async {
    await setUpPlayer();
    music.waits['peep'] = Completer();
    await p.playTrack(_peep);
    final next = p.next();
    music.waits['peep']!.complete();
    await next;
    expect(p.current?.id, 'peep-0');
  });

  test('autoplay off: just the song', () async {
    await setUpPlayer();
    p.autoplay = false;
    await p.playTrack(_peep);
    await settle();
    expect(ids(), ['peep']);
    await p.startRadio(_peep); // asked for by name
    await settle();
    expect(ids(), hasLength(6));
  });

  testWidgets('a tapped search result isn’t followed by the other results', (t) async {
    await t.runAsync(() => setUpPlayer(shared: true));
    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: const Scaffold(body: SearchPage())));
    SearchPage.testSearch!('falling down');
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() async {
      await t.tap(find.text('Falling Down (Bonus Track)').first);
      await settle();
    });
    await t.pump(const Duration(seconds: 1));
    expect(p.current?.id, 'peep');
    expect(ids(), isNot(contains('kyng')));
    expect(ids().skip(1).first, 'peep-0');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });
}
