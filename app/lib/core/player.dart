import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart' show ChangeNotifier;

import '../models.dart';
import '../yt/ytm.dart';
import 'env.dart';
import 'images.dart';
import 'library.dart';
import 'proxy.dart';
import 'similar.dart';
import 'streams.dart';

enum Repeat { off, all, one }

/// The playback engine: one queue, shuffle/repeat, autoplay radio, and the
/// OS integration (lock screen, notification, media keys) via audio_service.
class Player extends ChangeNotifier {
  Player(this.lib, this.ytm, this.resolver, this.proxy, this.art);

  final Library lib;
  final Ytm ytm;
  final StreamResolver resolver;
  final StreamProxy proxy;
  final AlbumArt art;
  final audio = AudioPlayer(handleInterruptions: true);
  late final MusicHandler handler;

  List<Track> queue = [];
  int index = -1;
  List<Track>? _unshuffled;
  bool shuffle = false;
  Repeat repeat = Repeat.off;
  final autoIds = <String>{}; // songs added by autoplay
  final _userIds = <String>{}; // songs added with "Add to queue"
  String? contextTitle; // "Playing from …"
  String? contextRoute;

  final _errors = StreamController<String>.broadcast();
  Stream<String> get errors => _errors.stream;

  bool get autoplay => lib.setting('autoplay', true);
  set autoplay(bool v) {
    lib.setSetting('autoplay', v);
    notifyListeners();
  }

  Track? get current => index >= 0 && index < queue.length ? queue[index] : null;
  /// While a song is loading, whether it will play when it's ready (what the last
  /// tap on play/pause asked for); otherwise whether it's playing.
  bool get playing => _switching ? _wantPlay : audio.playing;
  bool get loading => audio.processingState == ProcessingState.loading || audio.processingState == ProcessingState.buffering;
  // (the audio element still reports the last song's position until the next one loads)
  Duration get position => _switching ? (_switchingAt ?? Duration.zero) : audio.position;
  Duration get duration => _trueLength(audio.duration) ?? Duration(seconds: current?.duration ?? 0);

  /// Exact lengths of songs, from the music server (the web app).
  final _realLength = <String, Duration>{};

  /// How long the current song really is, as far as is known: from the music server,
  /// else (to the second) from the list it came from.
  Duration? get _known {
    final t = current;
    if (t == null) return null;
    return _realLength[t.id] ?? (t.duration != null && t.duration! > 0 ? Duration(seconds: t.duration!) : null);
  }

  /// Safari (iPhone and Mac) guesses the length of YouTube's audio, and guesses long
  /// (seen: 1.5 and 2 times): the progress bar ran past the middle only, and at the
  /// real end the song sat waiting for audio that never comes, so the next one never
  /// started. When the browser's length is clearly longer than the known one, the
  /// known one is used.
  bool get _overlong {
    final d = audio.duration, k = _known;
    if (d == null || k == null) return false;
    final slack = Duration(milliseconds: max(3000, k.inMilliseconds ~/ 33));
    return d > k + slack;
  }

  Duration? _trueLength(Duration? d) => d == null ? null : (_overlong ? _known : d);
  Stream<Duration> get positionStream => audio.positionStream;
  List<Track> get upNext => index + 1 < queue.length ? queue.sublist(index + 1) : const [];
  bool isUserQueued(String id) => _userIds.contains(id);

  int _loadSeq = 0, _loadedSeq = 0;
  bool _wantPlay = false;
  Duration? _switchingAt;
  bool get _switching => _loadSeq != _loadedSeq;

  /// For the web app's test hooks.
  String get debugState => 'state=${audio.processingState.name} audioPlaying=${audio.playing} load=$_loadSeq/$_loadedSeq want=$_wantPlay${_extendError == null ? '' : ' radio: $_extendError'}';
  int _attempt = 0, _failedInARow = 0;
  Timer? _saveTimer;

  Future<void> init(MusicHandler h) async {
    handler = h..player = this;
    volume = lib.setting<num>('volume', 1.0).toDouble().clamp(0.0, 1.0);
    await audio.setVolume(_gain(volume));
    // "completed" can be reported more than once for the same ending (e.g. again when
    // playing/paused changes); act on it once, or a song gets skipped
    var ended = false;
    audio.playerStateStream.listen((s) {
      var done = s.processingState == ProcessingState.completed;
      // Safari with a too-long length: at the real end it waits for more audio (an
      // event, which arrives even when the phone is locked and timers barely run)
      final k = _known;
      if (!done && s.playing && s.processingState == ProcessingState.buffering && !_switching && _overlong && k != null) {
        done = audio.position >= k - const Duration(seconds: 4);
      }
      if (done && !ended) _onComplete();
      ended = done;
      notifyListeners();
    });
    audio.playbackEventStream.listen((_) => handler.sync(), onError: (Object e, StackTrace _) => _onError(e));
    // The web app doesn't count on the browser saying a song ended (Safari has guessed
    // lengths wrong and stayed "playing" at the end, saying nothing): checked twice a
    // second here, with a timer (the position stream goes quiet when nothing moves).
    if (isWeb) {
      var endedEarly = '';
      var lastPos = Duration.zero;
      var movedAt = DateTime.now();
      Timer.periodic(const Duration(milliseconds: 500), (_) {
        final id = current?.id ?? '';
        final pos = audio.position;
        if (pos != lastPos) {
          lastPos = pos;
          movedAt = DateTime.now();
        }
        if (_switching || !audio.playing || audio.duration == null) return;
        final left = duration - pos;
        final still = DateTime.now().difference(movedAt);
        // at the end (and, unless the length was known to be wrong, sitting there a
        // moment, so the browser's own word normally comes first), or stuck just
        // short of the end of a too-long length (out of audio)
        final atEnd = left < const Duration(milliseconds: 300) && (_overlong || still > const Duration(milliseconds: 1500));
        final stuck = _overlong && still > const Duration(seconds: 2) && left < const Duration(seconds: 4);
        if (atEnd || stuck) {
          if (endedEarly != id) {
            endedEarly = id;
            _onComplete();
          }
        } else if (endedEarly == id && left > const Duration(seconds: 2)) {
          endedEarly = ''; // played again from earlier (repeat one, or a seek back)
        }
      });
    }
    audio.durationStream.listen((_) {
      handler.sync(mediaChanged: true);
      notifyListeners();
    });
    art.addListener(_artChanged);
    _restore();
    _saveTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (playing) _saveState();
    });
  }

  // ---------------------------------------------------------------- public API

  final _warmed = <String, DateTime>{};

  /// Gets a song ready to start the moment it's played (a song likely to be played
  /// soon: the next one, the top search result, one a finger has just touched).
  void warm(String id) {
    if (id.isEmpty || lib.isDownloaded(id) || current?.id == id) return;
    final now = DateTime.now();
    final last = _warmed[id];
    if (last != null && now.difference(last) < const Duration(minutes: 5)) return;
    _warmed[id] = now;
    if (_warmed.length > 100) _warmed.remove(_warmed.keys.first);
    if (isWeb) {
      resolver.prefetch(id).then((d) {
        if (d != null) _realLength[id] = d;
      }).ignore();
    } else {
      proxy.warm(id).ignore();
    }
  }

  Future<void> playList(List<Track> tracks, {int start = 0, bool? shuffled, String? context, String? route}) async {
    if (tracks.isEmpty) return;
    lib.remember(tracks);
    _queueSeq++;
    _extending = null; // (similar songs on their way are for the old queue)
    queue = List.of(tracks);
    index = start.clamp(0, queue.length - 1);
    autoIds.clear();
    _userIds.clear();
    contextTitle = context;
    contextRoute = route;
    _unshuffled = null;
    if (shuffled != null) shuffle = shuffled;
    if (shuffle) {
      final first = shuffled == true && start == 0 ? queue[Random().nextInt(queue.length)] : queue[index];
      _unshuffled = List.of(queue);
      final rest = List.of(queue)..remove(first);
      rest.shuffle();
      queue = [first, ...rest];
      index = 0;
    }
    await _load();
  }

  /// Play one song, then (with autoplay on) keep going with similar songs.
  Future<void> playTrack(Track t, {String? context, String? route}) async {
    await playList([t], context: context, route: route);
    if (autoplay) _extend(force: true);
  }

  Future<void> startRadio(Track t) async {
    await playList([t], context: '${t.title} Radio');
    _extend(force: true);
  }

  void playNext(List<Track> ts) {
    if (current == null) {
      playList(ts);
      return;
    }
    lib.remember(ts);
    final ids = ts.map((t) => t.id).toSet();
    _removeLater(ids);
    queue.insertAll(index + 1, ts);
    _userIds.addAll(ids);
    _changed();
  }

  void addToQueue(List<Track> ts) {
    if (current == null) {
      playList(ts);
      return;
    }
    lib.remember(ts);
    final ids = ts.map((t) => t.id).toSet();
    _removeLater(ids);
    // after the songs already added by the user, before the rest of the context
    var at = index + 1;
    while (at < queue.length && _userIds.contains(queue[at].id)) {
      at++;
    }
    queue.insertAll(at, ts);
    _userIds.addAll(ids);
    _changed();
  }

  void _removeLater(Set<String> ids) {
    for (var i = queue.length - 1; i > index; i--) {
      if (ids.contains(queue[i].id)) queue.removeAt(i);
    }
  }

  void removeAt(int i) {
    if (i < 0 || i >= queue.length || i == index) return;
    queue.removeAt(i);
    if (i < index) index--;
    _changed();
  }

  void move(int from, int to) {
    if (from == index || from < 0 || from >= queue.length) return;
    final t = queue.removeAt(from);
    if (to > from) to--;
    to = to.clamp(index + 1, queue.length);
    queue.insert(to, t);
    if (from < index) index--;
    _changed();
  }

  void clearUpNext() {
    queue = queue.sublist(0, index + 1);
    _userIds.clear();
    _changed();
  }

  Future<void> jump(int i) async {
    if (i < 0 || i >= queue.length) return;
    index = i;
    await _load();
  }

  Future<void> toggle() async {
    if (current == null) return;
    if (_switching) {
      // still loading: remember the choice for when it's ready
      _wantPlay = !_wantPlay;
      if (!_wantPlay) audio.pause();
      notifyListeners();
      return;
    }
    if (playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    if (current == null) return;
    _wantPlay = true;
    if (_switching) return notifyListeners();
    if (audio.audioSource == null || audio.processingState == ProcessingState.idle) {
      final at = _restorePosition ?? audio.position;
      _restorePosition = null;
      await _load(startAt: at);
      return;
    }
    if (audio.processingState == ProcessingState.completed) await audio.seek(Duration.zero);
    audio.play();
  }

  Future<void> pause() async {
    _wantPlay = false;
    if (_switching) notifyListeners();
    await audio.pause();
    _saveState();
  }

  Future<void> next() => _advance(user: true);

  Future<void> prev() async {
    if (audio.position > const Duration(seconds: 3) || index <= 0) {
      await seek(Duration.zero);
      if (!playing) play();
      return;
    }
    index--;
    await _load();
  }

  Future<void> seek(Duration d) => audio.seek(d);

  /// Where the volume slider sits, 0..1. Changes show at once; the player catches up.
  double volume = 1;

  Future<void> setVolume(double v) async {
    volume = v.clamp(0.0, 1.0);
    notifyListeners();
    lib.setSetting('volume', volume);
    await audio.setVolume(_gain(volume));
  }

  // Slider position -> what the audio engine wants, so the slider feels the same everywhere:
  // loudness follows position², i.e. half way is -12 dB, a quarter -24 dB. mpv (Linux,
  // Windows) cubes its volume itself; the Android and macOS players take it as is.
  static double _gain(double s) => (Env.linux || Env.windows) ? pow(s, 2 / 3).toDouble() : s * s;

  void toggleShuffle() {
    shuffle = !shuffle;
    final cur = current;
    if (cur == null) {
      notifyListeners();
      return;
    }
    if (shuffle) {
      _unshuffled = List.of(queue);
      final before = queue.sublist(0, index + 1);
      final after = queue.sublist(index + 1)..shuffle();
      queue = [...before, ...after];
    } else if (_unshuffled != null) {
      // keep anything added since shuffling
      final extra = queue.where((t) => !_unshuffled!.contains(t)).toList();
      queue = [..._unshuffled!, ...extra];
      index = queue.indexOf(cur).clamp(0, queue.length - 1);
      _unshuffled = null;
    }
    _changed();
  }

  /// Shuffle what's coming up again (songs you queued yourself stay first).
  void reshuffle() {
    if (index + 2 >= queue.length) return;
    final after = queue.sublist(index + 1);
    final mine = after.where((t) => _userIds.contains(t.id)).toList();
    final rest = after.where((t) => !_userIds.contains(t.id)).toList()..shuffle();
    queue = [...queue.sublist(0, index + 1), ...mine, ...rest];
    _changed();
  }

  // ---------------------------------------------------------------- sleep timer

  DateTime? sleepAt; // pause at this time
  bool sleepAtEnd = false; // or when the current song ends
  Timer? _sleepTimer;

  bool get sleeping => sleepAt != null || sleepAtEnd;

  int _sleepGen = 0; // a newer setting (or turning it off) stops a fade that's under way

  void setSleep(Duration? after, {bool endOfSong = false}) {
    _sleepTimer?.cancel();
    _sleepGen++;
    sleepAt = after == null ? null : DateTime.now().add(after);
    sleepAtEnd = endOfSong;
    if (after != null) _sleepTimer = Timer(after, _sleepNow);
    notifyListeners();
  }

  Future<void> _sleepNow() async {
    sleepAt = null;
    sleepAtEnd = false;
    // fade out over a few seconds rather than stopping dead
    final gen = _sleepGen;
    final v = volume;
    for (var i = 1; i <= 20 && playing; i++) {
      await audio.setVolume(_gain(v * (1 - i / 20)));
      await Future.delayed(const Duration(milliseconds: 200));
      if (gen != _sleepGen) break;
    }
    if (gen == _sleepGen) {
      _loadSeq++; // a song still loading (one just ended, or a skip) mustn't start playing again
      await audio.pause();
    }
    await audio.setVolume(_gain(volume));
    notifyListeners();
  }

  // ---------------------------------------------------------------- blocked artists

  /// Artists you never want autoplay or radio to pick (name and, if known, channel id).
  List<ArtistRef> get blocked => [
        for (final a in lib.setting<List>('blockedArtists', const []))
          if (a is Map) ArtistRef('${a['name']}', a['id'] as String?),
      ];

  bool isBlocked(Track t) {
    final b = blocked;
    if (b.isEmpty) return false;
    return t.artists.any((a) => b.any((x) => (x.id != null && x.id == a.id) || x.name.toLowerCase() == a.name.toLowerCase()));
  }

  void block(ArtistRef a, [bool on = true]) {
    final list = [
      for (final x in blocked)
        if (!((x.id != null && x.id == a.id) || x.name.toLowerCase() == a.name.toLowerCase())) {'name': x.name, 'id': x.id},
      if (on) {'name': a.name, 'id': a.id},
    ];
    lib.setSetting('blockedArtists', list);
    if (on) {
      // take their songs out of what autoplay already lined up
      for (var i = queue.length - 1; i > index; i--) {
        if (autoIds.contains(queue[i].id) && isBlocked(queue[i])) queue.removeAt(i);
      }
      // and from the order shuffle goes back to
      _unshuffled?.removeWhere((t) => autoIds.contains(t.id) && isBlocked(t) && t.id != current?.id);
      _changed();
    }
  }

  void cycleRepeat() {
    repeat = Repeat.values[(repeat.index + 1) % Repeat.values.length];
    _changed();
  }

  // ---------------------------------------------------------------- internals

  Future<void> _advance({bool user = false}) async {
    if (current == null) return;
    if (index + 1 < queue.length) {
      index++;
      return _load();
    }
    if (repeat == Repeat.all && queue.isNotEmpty) {
      index = 0;
      return _load();
    }
    if (autoplay) {
      final seq = _queueSeq;
      final added = await _extend(force: true);
      if (seq != _queueSeq) return; // something else was played meanwhile
      if (added > 0) {
        index++;
        return _load();
      }
    }
    // end of the queue
    await audio.pause();
    await audio.seek(Duration.zero);
    notifyListeners();
  }

  void _onComplete() {
    if (sleepAtEnd) {
      sleepAtEnd = false;
      audio.pause();
      audio.seek(Duration.zero);
      notifyListeners();
      return;
    }
    if (repeat == Repeat.one) {
      audio.seek(Duration.zero);
      audio.play();
      return;
    }
    _advance();
  }

  Future<void> _load({Duration? startAt, bool autoplayNow = true, int attempt = 0}) async {
    final t = current;
    if (t == null) return;
    final seq = ++_loadSeq;
    _wantPlay = autoplayNow;
    _switchingAt = startAt;
    _attempt = attempt;
    lib.remember([t]);
    handler.sync(mediaChanged: true);
    notifyListeners();
    try {
      final source = AudioSource.uri(proxy.urlFor(t.id, attempt: attempt));
      await audio.setAudioSource(source, initialPosition: startAt, preload: true);
      if (seq != _loadSeq) return;
      _loadedSeq = seq;
      if (_wantPlay) audio.play();
      notifyListeners();
      if (attempt == 0) lib.played(t);
      _attempt = 0;
      _failedInARow = 0;
      // the web app needs the song's exact length (see [_overlong])
      if (isWeb) {
        void learned(Duration? d) {
          if (d == null) return;
          _realLength[t.id] = d;
          if (_realLength.length > 300) _realLength.remove(_realLength.keys.first);
          if (current?.id != t.id) return;
          final i = queue.indexWhere((q) => q.id == t.id);
          if (i >= 0 && queue[i].duration == null) queue[i] = queue[i].copyWith(duration: (d.inMilliseconds / 1000).round());
          handler.sync(mediaChanged: true);
          notifyListeners();
        }

        final have = _realLength[t.id];
        have != null ? learned(have) : resolver.lengthOf(t.id).then(learned).ignore();
      }
    } on PlayerInterruptedException {
      return;
    } catch (e) {
      if (seq != _loadSeq) return;
      _loadedSeq = seq;
      _onError(e);
      return;
    }
    // get ready for what's next
    final n = index + 1 < queue.length ? queue[index + 1] : null;
    if (n != null && !lib.isDownloaded(n.id)) warm(n.id);
    if (index >= queue.length - 2 && autoplay && repeat == Repeat.off) _extend();
    if (Ytm.isVideoArt(t.art)) art.artFor(t);
    _saveState();
  }

  void _onError(Object e) {
    final t = current;
    if (t == null) return;
    if (_attempt < 1) {
      // most failures are an expired or blocked link: try once more with a fresh one
      resolver.forget(t.id);
      _load(startAt: audio.position, attempt: _attempt + 1);
      return;
    }
    _attempt = 0;
    // one song that won't play: skip it. Several in a row: something's wrong with the
    // connection, not the songs, so stop rather than run through the whole queue.
    if (++_failedInARow >= 3) {
      _failedInARow = 0;
      _wantPlay = false;
      _errors.add('Songs aren’t playing right now. Check your connection, then press play.');
      notifyListeners();
      return;
    }
    _errors.add('Couldn’t play “${t.title}”');
    if (index + 1 < queue.length) {
      Future.delayed(const Duration(milliseconds: 800), () {
        if (current == t) next();
      });
    }
  }


  /// Append similar songs (YouTube Music radio) when the queue is about to run out.
  Future<int>? _extending;
  int _queueSeq = 0; // goes up when a new queue replaces the old one
  String? _extendError;

  /// Adds similar songs to the end of the queue. One already on its way is waited
  /// for; a failed one is tried again (twice, a few seconds apart) before giving up.
  Future<int> _extend({bool force = false}) {
    final seed = current;
    if (seed == null || (!force && !autoplay)) return Future.value(0);
    if (_extending case final f?) return f;
    final seq = _queueSeq;
    return _extending = () async {
      try {
        for (var attempt = 0;; attempt++) {
          try {
            final radio = await ytm.radio(seed.id);
            _extendError = null;
            if (seq != _queueSeq || (current != seed && !force)) return 0;
            final lately = DateTime.now().subtract(const Duration(hours: 3)).millisecondsSinceEpoch;
            final add = similarSongs(
              seed: seed,
              radio: radio.where((t) => !isBlocked(t)).toList(),
              queue: queue,
              liked: lib.likedTracks,
              played: lib.recentTracks(100),
              justPlayed: {for (final (id, at) in lib.history) if (at > lately) id},
            );
            queue.addAll(add);
            autoIds.addAll(add.map((t) => t.id));
            lib.remember(add);
            _changed();
            final n = index + 1 < queue.length ? queue[index + 1] : null;
            if (n != null) warm(n.id);
            return add.length;
          } catch (e) {
            _extendError = '$e'.split('\n').first;
            if (attempt >= 2 || seq != _queueSeq) return 0;
            await Future.delayed(Duration(seconds: attempt == 0 ? 2 : 6));
          }
        }
      } finally {
        if (seq == _queueSeq) _extending = null;
      }
    }();
  }

  void _artChanged() {
    // swap in album covers found for music videos
    var changed = false;
    for (var i = 0; i < queue.length; i++) {
      final up = art.upgrade(queue[i]);
      if (!identical(up, queue[i]) && up.art != queue[i].art) {
        queue[i] = up;
        changed = true;
      }
    }
    if (changed) {
      handler.sync(mediaChanged: true);
      notifyListeners();
    }
  }

  void _changed() {
    handler.sync(mediaChanged: true);
    notifyListeners();
    _saveState();
  }

  void _saveState() {
    if (queue.isEmpty) return;
    // keep the saved queue small: a window around the current song
    final from = max(0, index - 20);
    final to = min(queue.length, index + 100);
    lib.savePlayerState({
      'queue': [for (final t in queue.sublist(from, to)) t.toJson()],
      'index': index - from,
      'position': audio.position.inMilliseconds,
      'shuffle': shuffle,
      'repeat': repeat.name,
      'context': contextTitle,
      'route': contextRoute,
    });
  }

  void _restore() {
    final s = lib.playerState;
    if (s == null) return;
    try {
      queue = [for (final t in (s['queue'] as List)) Track.fromJson(Map<String, dynamic>.from(t))];
      index = (s['index'] as int).clamp(-1, queue.length - 1);
      shuffle = s['shuffle'] ?? false;
      repeat = Repeat.values.firstWhere((r) => r.name == s['repeat'], orElse: () => Repeat.off);
      contextTitle = s['context'];
      contextRoute = s['route'];
      final pos = Duration(milliseconds: s['position'] ?? 0);
      if (current != null) {
        // ready to resume, but don't start playing on launch
        _restorePosition = pos;
        handler.sync(mediaChanged: true);
      }
    } catch (_) {
      queue = [];
      index = -1;
    }
  }

  Duration? _restorePosition;
  Duration get restoredPosition => _restorePosition ?? Duration.zero;

  /// First press of play after launch: load the restored song at its old position.
  Future<void> resume() async {
    final p = _restorePosition;
    _restorePosition = null;
    await _load(startAt: p);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    audio.dispose();
    super.dispose();
  }
}

/// Bridges the player to the OS: notification, lock screen, headset buttons, media keys.
class MusicHandler extends BaseAudioHandler with SeekHandler {
  Player? player;

  @override
  Future<void> play() async {
    final p = player;
    if (p == null) return;
    if (p.audio.audioSource == null) return p.resume();
    return p.play();
  }

  @override
  Future<void> pause() async => player?.pause();
  @override
  Future<void> stop() async => player?.pause();
  @override
  Future<void> seek(Duration position) async => player?.seek(position);
  @override
  Future<void> skipToNext() async => player?.next();
  @override
  Future<void> skipToPrevious() async => player?.prev();
  @override
  Future<void> skipToQueueItem(int index) async => player?.jump(index);
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        if (player?.playing ?? false) {
          await pause();
        } else {
          await play();
        }
      case MediaButton.next:
        await skipToNext();
      case MediaButton.previous:
        await skipToPrevious();
    }
  }

  String? _lastId;
  String? _lastArt;
  Duration? _lastDuration;

  void sync({bool mediaChanged = false}) {
    final p = player;
    if (p == null) return;
    final t = p.current;
    if (t != null && (mediaChanged || t.id != _lastId)) {
      final d = p._trueLength(p.audio.duration) ?? (t.duration != null ? Duration(seconds: t.duration!) : null);
      final shownArt = p.art.upgrade(t).art;
      if (t.id != _lastId || shownArt != _lastArt || d != _lastDuration) {
        _lastId = t.id;
        _lastArt = shownArt;
        _lastDuration = d;
        final cover = p.lib.download(t.id)?.cover;
        final a = artUrl(shownArt, 544);
        mediaItem.add(MediaItem(
          id: t.id,
          title: t.title,
          artist: t.artistNames,
          album: t.album?.name ?? '',
          duration: d,
          artUri: cover != null ? Uri.file(cover) : (a == null ? null : Uri.parse(a)),
        ));
      }
    }
    final ps = p.audio.processingState;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        if (p.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek, MediaAction.skipToNext, MediaAction.skipToPrevious, MediaAction.playPause},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: switch (ps) {
        ProcessingState.idle => t == null ? AudioProcessingState.idle : AudioProcessingState.ready,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: p.playing,
      updatePosition: p.audio.position,
      bufferedPosition: p.audio.bufferedPosition,
      speed: 1,
      queueIndex: p.index < 0 ? null : p.index,
      repeatMode: switch (p.repeat) {
        Repeat.off => AudioServiceRepeatMode.none,
        Repeat.all => AudioServiceRepeatMode.all,
        Repeat.one => AudioServiceRepeatMode.one,
      },
      shuffleMode: p.shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
    ));
  }
}
