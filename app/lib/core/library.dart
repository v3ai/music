import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart' show ChangeNotifier;

import '../models.dart';
import 'store.dart';

class LocalPlaylist {
  final String id;
  String name;
  String description;
  final List<String> trackIds;
  final int created;
  int updated;
  LocalPlaylist({required this.id, required this.name, this.description = '', List<String>? trackIds, int? created, int? updated})
      : trackIds = trackIds ?? [],
        created = created ?? DateTime.now().millisecondsSinceEpoch,
        updated = updated ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'description': description, 'tracks': trackIds, 'created': created, 'updated': updated};
  factory LocalPlaylist.fromJson(Map<String, dynamic> j) => LocalPlaylist(
        id: j['id'],
        name: j['name'] ?? 'Playlist',
        description: j['description'] ?? '',
        trackIds: List<String>.from(j['tracks'] ?? const []),
        created: j['created'],
        updated: j['updated'],
      );
}

enum DlStatus { queued, downloading, done, error }

class DownloadState {
  DlStatus status;
  double progress;
  String? path; // audio file
  String? cover; // cover image file
  int? size;
  String? error;
  final int added;
  DownloadState({this.status = DlStatus.queued, this.progress = 0, this.path, this.cover, this.size, this.error, int? added})
      : added = added ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() =>
      {'status': status.name, 'progress': progress, 'path': path, 'cover': cover, 'size': size, 'error': error, 'added': added};
  factory DownloadState.fromJson(Map<String, dynamic> j) => DownloadState(
        status: DlStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => DlStatus.error),
        progress: (j['progress'] ?? 0).toDouble(),
        path: j['path'],
        cover: j['cover'],
        size: j['size'],
        error: j['error'],
        added: j['added'],
      );
}

/// A saved album / artist / YouTube Music playlist.
class SavedItem {
  final String kind; // album | artist | playlist
  final Item item;
  final int added;
  SavedItem(this.kind, this.item, [int? added]) : added = added ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'added': added,
        'item': switch (item) {
          AlbumCard a => a.toJson(),
          ArtistCard a => a.toJson(),
          PlaylistCard p => p.toJson(),
          Track t => t.toJson(),
        },
      };
  static SavedItem? fromJson(Map<String, dynamic> j) {
    final m = Map<String, dynamic>.from(j['item'] ?? const {});
    final Item? item = switch (j['kind']) {
      'album' => AlbumCard.fromJson(m),
      'artist' => ArtistCard.fromJson(m),
      'playlist' => PlaylistCard.fromJson(m),
      _ => null,
    };
    return item == null ? null : SavedItem(j['kind'], item, j['added']);
  }
}

/// Everything the user owns: likes, playlists, saved items, downloads, history, settings.
/// Stored as one JSON file, written shortly after each change.
class Library extends ChangeNotifier {
  Library(this.store);

  final LibraryStore store;

  final tracks = <String, Track>{}; // metadata for every track referenced below
  final liked = <String>[]; // newest first
  final playlists = <LocalPlaylist>[];
  final saved = <SavedItem>[];
  final downloads = <String, DownloadState>{};
  final history = <(String, int)>[]; // (trackId, playedAt ms), newest first
  final recentSearches = <String>[];
  final artMatches = <String, (String?, AlbumRef?, int)>{}; // videoId -> (album art, album, checkedAt)
  final settings = <String, dynamic>{'autoplay': true, 'volume': 1.0};
  Map<String, dynamic>? playerState;

  Future<void> load() async {
    String? text;
    try {
      text = await store.read();
    } catch (_) {
      return; // the server can't be reached: start empty; the first save merges
    }
    if (text == null) return;
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      _apply(j);
      if (store.shared) _base = j;
    } catch (e) {
      // corrupt file: keep a copy, start fresh
      await store.keepBroken();
    }
  }

  void _apply(Map<String, dynamic> j, {bool player = true}) {
    {
      for (final t in (j['tracks'] as Map? ?? const {}).values) {
        final tr = Track.fromJson(Map<String, dynamic>.from(t));
        tracks[tr.id] = tr;
      }
      liked.addAll(List<String>.from(j['liked'] ?? const []));
      for (final p in (j['playlists'] as List? ?? const [])) {
        playlists.add(LocalPlaylist.fromJson(Map<String, dynamic>.from(p)));
      }
      for (final s in (j['saved'] as List? ?? const [])) {
        final si = SavedItem.fromJson(Map<String, dynamic>.from(s));
        if (si != null) saved.add(si);
      }
      (j['downloads'] as Map? ?? const {}).forEach((k, v) {
        final d = DownloadState.fromJson(Map<String, dynamic>.from(v));
        // interrupted downloads restart
        if (d.status == DlStatus.downloading) d.status = DlStatus.queued;
        downloads[k] = d;
      });
      for (final h in (j['history'] as List? ?? const [])) {
        history.add((h[0] as String, h[1] as int));
      }
      recentSearches.addAll(List<String>.from(j['recentSearches'] ?? const []));
      (j['artMatches'] as Map? ?? const {}).forEach((k, v) {
        artMatches[k] = (v['art'], v['album'] == null ? null : AlbumRef.fromJson(Map<String, dynamic>.from(v['album'])), v['t'] ?? 0);
      });
      settings.addAll(Map<String, dynamic>.from(j['settings'] ?? const {}));
      if (player) playerState = j['player'] == null ? null : Map<String, dynamic>.from(j['player']);
    }
  }

  // ---------- keeping devices in step (the web app: the library is on the server)

  /// The library as last read from or saved to the server: what both this device's
  /// changes and another device's are measured from when they meet.
  Map<String, dynamic>? _base;

  /// One save or sync at a time.
  Future<void> _queue = Future.value();
  Future<void> _serial(Future<void> Function() f) => _queue = _queue.then((_) => f()).catchError((_) {});

  /// The web app: if another device changed the library, show its version, with any
  /// changes made here that aren't saved yet added on top.
  Future<void> sync() => _serial(() async {
        String? text;
        try {
          text = await store.changed();
        } catch (_) {
          return;
        }
        if (text == null) return;
        final theirs = jsonDecode(text) as Map<String, dynamic>;
        if (_saveTimer?.isActive == true) {
          _combine(theirs); // still saves: the server gets both
        } else {
          _replace(theirs);
        }
        _base = theirs;
        notifyListeners();
      });

  /// Everything from [j], keeping this device's own volume and what's playing.
  void _replace(Map<String, dynamic> j) {
    tracks.clear();
    liked.clear();
    playlists.clear();
    saved.clear();
    history.clear();
    recentSearches.clear();
    artMatches.clear();
    final volume = settings['volume'];
    settings
      ..clear()
      ..addAll({'autoplay': true});
    _apply(j, player: false);
    settings['volume'] = volume ?? 1.0;
  }

  /// This device's changes and another device's, both measured from [_base]: what was
  /// added on either side is kept, and what was removed on either side stays removed.
  void _combine(Map<String, dynamic> theirs) {
    final base = _base;
    if (base == null) {
      // nothing to measure from (the server couldn't be reached at start): keep everything
      _merge(theirs, notify: false);
      return;
    }
    final mine = _toJson();
    bool same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
    List<T> list<T>(Object? b, Object? m, Object? t, Object Function(T) key, {bool newFirst = true}) {
      final bl = List<T>.from((b as List?) ?? const []), ml = List<T>.from((m as List?) ?? const []), tl = List<T>.from((t as List?) ?? const []);
      final inBase = {for (final x in bl) key(x)}, inMine = {for (final x in ml) key(x)};
      final out = [for (final x in tl) if (!(inBase.contains(key(x)) && !inMine.contains(key(x)))) x]; // minus my removals
      final have = {for (final x in out) key(x)};
      final added = [for (final x in ml) if (!inBase.contains(key(x)) && !have.contains(key(x))) x]; // plus my additions
      return newFirst ? [...added, ...out] : [...out, ...added];
    }

    final merged = <String, dynamic>{...mine};
    merged['tracks'] = {...?(theirs['tracks'] as Map?), ...?(mine['tracks'] as Map?)};
    merged['liked'] = list<String>(base['liked'], mine['liked'], theirs['liked'], (x) => x);
    // playlists: added and deleted as above; one changed on both sides gets both sets of
    // song changes, and the name from whichever side renamed it
    final bp = {for (final p in (base['playlists'] as List? ?? const [])) p['id']: p};
    final mp = {for (final p in (mine['playlists'] as List? ?? const [])) p['id']: p};
    merged['playlists'] = [
      for (final p in list<Map>(base['playlists'], mine['playlists'], theirs['playlists'], (p) => p['id'], newFirst: false))
        if (mp[p['id']] case final Map m when bp[p['id']] != null)
          {
            ...p,
            for (final k in const ['name', 'description']) k: same(m[k], bp[p['id']]![k]) ? p[k] : m[k],
            'tracks': list<String>(bp[p['id']]!['tracks'], m['tracks'], p['tracks'], (x) => x, newFirst: false),
            'updated': max<int>((m['updated'] as int?) ?? 0, (p['updated'] as int?) ?? 0),
          }
        else
          p,
    ];
    merged['saved'] = list<Map>(base['saved'], mine['saved'], theirs['saved'], (s) => '${s['kind']}:${SavedItem.fromJson(Map<String, dynamic>.from(s))?.item.id}');
    // what was played, on both
    final when = <String, int>{};
    for (final h in [...(theirs['history'] as List? ?? const []), ...(mine['history'] as List? ?? const [])]) {
      if (h is List && h.length == 2 && h[1] is int) when[h[0] as String] = max(when[h[0]] ?? 0, h[1] as int);
    }
    merged['history'] = ((when.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(300).map((e) => [e.key, e.value])).toList();
    merged['recentSearches'] = same(mine['recentSearches'], base['recentSearches']) ? theirs['recentSearches'] : mine['recentSearches'];
    merged['artMatches'] = {...?(theirs['artMatches'] as Map?), ...?(mine['artMatches'] as Map?)};
    // settings: whichever side changed each one
    final bs = Map<String, dynamic>.from(base['settings'] ?? const {}), ms = Map<String, dynamic>.from(mine['settings'] ?? const {});
    final ts = Map<String, dynamic>.from(theirs['settings'] ?? const {});
    merged['settings'] = {
      for (final k in {...ms.keys, ...ts.keys})
        if (!same(ms[k], bs[k]) ? ms.containsKey(k) : ts.containsKey(k)) k: !same(ms[k], bs[k]) ? ms[k] : ts[k],
    };
    _replace(merged);
  }

  Timer? _saveTimer;
  void _changed({bool notify = true}) {
    if (notify) notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), save);
  }

  /// Persist now (also called on app pause/exit).
  Future<void> save() {
    _saveTimer?.cancel();
    return _serial(_saveNow);
  }

  Future<void> _saveNow() async {
    // only keep metadata that something still refers to
    final used = <String>{
      ...liked,
      for (final p in playlists) ...p.trackIds,
      ...downloads.keys,
      for (final h in history) h.$1,
      ...?(playerState?['queue'] as List?)?.map((t) => t['id'] as String),
    };
    tracks.removeWhere((k, _) => !used.contains(k));
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final text = jsonEncode(_toJson());
        if (await store.write(text)) {
          if (store.shared) _base = jsonDecode(text) as Map<String, dynamic>;
          return;
        }
        // another device saved first: put its changes and these together, and try again
        final theirs = await store.read();
        if (theirs != null) {
          final j = jsonDecode(theirs) as Map<String, dynamic>;
          _combine(j);
          _base = j;
          notifyListeners();
        }
      }
    } catch (_) {
      // offline, or the server is down
    }
    // not saved: try again in a little while
    if (store.shared && _saveTimer?.isActive != true) _saveTimer = Timer(const Duration(seconds: 15), save);
  }

  Map<String, dynamic> _toJson() => {
      'version': 1,
      'tracks': {for (final t in tracks.values) t.id: t.toJson()},
      'liked': liked,
      'playlists': playlists.map((p) => p.toJson()).toList(),
      'saved': saved.map((s) => s.toJson()).toList(),
      'downloads': downloads.map((k, v) => MapEntry(k, v.toJson())),
      'history': [for (final h in history) [h.$1, h.$2]],
      'recentSearches': recentSearches,
      'artMatches': artMatches.map((k, v) => MapEntry(k, {'art': v.$1, 'album': v.$2?.toJson(), 't': v.$3})),
      'settings': settings,
      'player': playerState,
    };

  // ---------- backup

  /// Everything worth keeping, as a file to save somewhere else.
  String backup() {
    final j = _toJson();
    j.remove('downloads'); // files on this device; listed below to get again
    j.remove('player');
    return const JsonEncoder.withIndent(' ').convert({
      'format': 'music-backup',
      'version': 1,
      'exported': DateTime.now().toIso8601String(),
      'downloaded': [for (final e in downloads.entries) if (e.value.status == DlStatus.done) e.key],
      'library': j,
    });
  }

  /// Adds a backup to this library (nothing here is removed). Returns what was added,
  /// and the songs that were downloaded on the old device.
  ({int playlists, int liked, int saved, List<Track> downloaded}) restore(String text) {
    final root = jsonDecode(text);
    if (root is! Map || root['format'] != 'music-backup' || root['library'] is! Map) throw const FormatException('not a backup');
    final r = _merge(Map<String, dynamic>.from(root['library']));
    _changed();
    final dl = [for (final id in List<String>.from(root['downloaded'] ?? const [])) if (tracks[id] != null && !isDownloaded(id)) tracks[id]!];
    return (playlists: r.playlists, liked: r.liked, saved: r.saved, downloaded: dl);
  }

  ({int playlists, int liked, int saved}) _merge(Map<String, dynamic> j, {bool notify = false}) {
    final theirs = <String, Track>{};
    for (final t in (j['tracks'] as Map? ?? const {}).values) {
      final tr = Track.fromJson(Map<String, dynamic>.from(t));
      theirs[tr.id] = tr;
    }
    for (final t in theirs.values) {
      tracks.putIfAbsent(t.id, () => t);
    }
    var nLiked = 0;
    for (final id in List<String>.from(j['liked'] ?? const [])) {
      if (!liked.contains(id) && tracks.containsKey(id)) {
        liked.add(id);
        nLiked++;
      }
    }
    var nPlaylists = 0;
    for (final p in (j['playlists'] as List? ?? const [])) {
      final b = LocalPlaylist.fromJson(Map<String, dynamic>.from(p));
      final mine = playlist(b.id);
      if (mine == null) {
        playlists.add(b);
        nPlaylists++;
      } else {
        // nothing is deleted: the newer copy's name and order, plus any songs only
        // the other one has
        final newer = b.updated > mine.updated;
        final first = newer ? b.trackIds : mine.trackIds;
        final merged = [...first, for (final id in newer ? mine.trackIds : b.trackIds) if (!first.contains(id)) id];
        final changed = newer && (mine.name != b.name || mine.description != b.description) || merged.length != mine.trackIds.length || !_sameOrder(merged, mine.trackIds);
        if (newer) {
          mine
            ..name = b.name
            ..description = b.description
            ..updated = b.updated;
        }
        mine.trackIds
          ..clear()
          ..addAll(merged);
        if (changed) nPlaylists++;
      }
    }
    var nSaved = 0;
    for (final x in (j['saved'] as List? ?? const [])) {
      final si = SavedItem.fromJson(Map<String, dynamic>.from(x));
      if (si != null && !isSaved(si.kind, si.item.id)) {
        saved.add(si);
        nSaved++;
      }
    }
    final seen = {for (final h in history) h.$1};
    for (final h in (j['history'] as List? ?? const [])) {
      if (h is List && h.length == 2 && !seen.contains(h[0]) && tracks.containsKey(h[0])) history.add((h[0] as String, h[1] as int));
    }
    history.sort((a, b) => b.$2.compareTo(a.$2));
    if (history.length > 300) history.removeRange(300, history.length);
    for (final q in List<String>.from(j['recentSearches'] ?? const [])) {
      if (!recentSearches.contains(q) && recentSearches.length < 20) recentSearches.add(q);
    }
    final s = Map<String, dynamic>.from(j['settings'] ?? const {})..remove('volume');
    for (final e in s.entries) {
      settings[e.key] = _mergeSetting(settings[e.key], e.value);
    }
    if (notify) notifyListeners();
    return (playlists: nPlaylists, liked: nLiked, saved: nSaved);
  }

  static bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// A restored setting: lists are combined (e.g. artists you don't want to hear),
  /// maps keep this device's entries and gain the backup's others (e.g. each sheet's
  /// key), and single values come from the backup.
  static Object? _mergeSetting(Object? mine, Object? theirs) {
    if (mine is List && theirs is List) {
      String key(Object? e) => e is Map && e['name'] != null ? 'name:${e['name'].toString().toLowerCase()}' : jsonEncode(e);
      final have = {for (final e in mine) key(e)};
      return [...mine, for (final e in theirs) if (have.add(key(e))) e];
    }
    if (mine is Map && theirs is Map) return {...theirs, ...mine};
    return theirs;
  }

  void remember(Iterable<Track> ts) {
    for (final t in ts) {
      final old = tracks[t.id];
      // never replace a real cover with a video frame
      if (old != null && t.art != null && t.art!.contains('i.ytimg.com') && old.art != null && !old.art!.contains('i.ytimg.com')) {
        continue;
      }
      tracks[t.id] = t;
    }
  }

  Track? track(String id) => tracks[id];
  List<Track> tracksFor(Iterable<String> ids) => [for (final id in ids) if (tracks[id] != null) tracks[id]!];

  // ---------- likes

  bool isLiked(String id) => liked.contains(id);
  List<Track> get likedTracks => tracksFor(liked);

  bool toggleLike(Track t, [bool? on]) {
    on ??= !isLiked(t.id);
    liked.remove(t.id);
    if (on) {
      remember([t]);
      liked.insert(0, t.id);
    }
    _changed();
    return on;
  }

  // ---------- playlists

  static String _newId() {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final r = Random.secure();
    return List.generate(10, (_) => chars[r.nextInt(chars.length)]).join();
  }

  LocalPlaylist? playlist(String id) => playlists.where((p) => p.id == id).firstOrNull;

  LocalPlaylist createPlaylist(String name, [List<Track> initial = const []]) {
    final p = LocalPlaylist(id: _newId(), name: name.trim().isEmpty ? 'My Playlist #${playlists.length + 1}' : name.trim());
    playlists.insert(0, p);
    addToPlaylist(p.id, initial);
    _changed();
    return p;
  }

  /// Returns how many were added (duplicates are skipped).
  int addToPlaylist(String pid, List<Track> ts) {
    final p = playlist(pid);
    if (p == null) return 0;
    remember(ts);
    var n = 0;
    for (final t in ts) {
      if (!p.trackIds.contains(t.id)) {
        p.trackIds.add(t.id);
        n++;
      }
    }
    p.updated = DateTime.now().millisecondsSinceEpoch;
    _touchPlaylist(p);
    _changed();
    return n;
  }

  void removeFromPlaylist(String pid, String tid) {
    final p = playlist(pid);
    if (p == null) return;
    p.trackIds.remove(tid);
    p.updated = DateTime.now().millisecondsSinceEpoch;
    _changed();
  }

  /// Move a track; [to] is its index after the move.
  void reorderPlaylist(String pid, int from, int to) {
    final p = playlist(pid);
    if (p == null) return;
    final id = p.trackIds.removeAt(from);
    p.trackIds.insert(to.clamp(0, p.trackIds.length), id);
    p.updated = DateTime.now().millisecondsSinceEpoch;
    _changed();
  }

  void renamePlaylist(String pid, String name, [String? description]) {
    final p = playlist(pid);
    if (p == null) return;
    p.name = name.trim().isEmpty ? p.name : name.trim();
    if (description != null) p.description = description;
    p.updated = DateTime.now().millisecondsSinceEpoch;
    _changed();
  }

  void deletePlaylist(String pid) {
    playlists.removeWhere((p) => p.id == pid);
    _changed();
  }

  void _touchPlaylist(LocalPlaylist p) {
    playlists.remove(p);
    playlists.insert(0, p);
  }

  List<String> playlistCovers(LocalPlaylist p) {
    final out = <String>[];
    for (final id in p.trackIds) {
      final a = tracks[id]?.art;
      if (a != null && !out.contains(a)) out.add(a);
      if (out.length == 4) break;
    }
    return out;
  }

  // ---------- saved albums / artists / playlists

  bool isSaved(String kind, String id) => saved.any((s) => s.kind == kind && s.item.id == id);

  bool toggleSave(String kind, Item item, [bool? on]) {
    on ??= !isSaved(kind, item.id);
    saved.removeWhere((s) => s.kind == kind && s.item.id == item.id);
    if (on) saved.insert(0, SavedItem(kind, item));
    _changed();
    return on;
  }

  // ---------- downloads (state only; the work happens in Downloads)

  DownloadState? download(String id) => downloads[id];
  bool isDownloaded(String id) => downloads[id]?.status == DlStatus.done;
  String? localFile(String id) {
    final d = downloads[id];
    return d?.status == DlStatus.done ? d!.path : null;
  }

  List<Track> get downloadedTracks {
    final ids = downloads.entries.toList()..sort((a, b) => b.value.added.compareTo(a.value.added));
    return tracksFor(ids.map((e) => e.key));
  }

  void setDownload(String id, DownloadState? s, {bool notify = true}) {
    if (s == null) {
      downloads.remove(id);
    } else {
      downloads[id] = s;
    }
    _changed(notify: notify);
  }

  void downloadProgress() => notifyListeners();

  // ---------- history

  void played(Track t) {
    remember([t]);
    history.removeWhere((h) => h.$1 == t.id);
    history.insert(0, (t.id, DateTime.now().millisecondsSinceEpoch));
    if (history.length > 300) history.removeRange(300, history.length);
    _changed();
  }

  List<Track> recentTracks([int n = 30]) => tracksFor(history.take(n).map((h) => h.$1));

  void addSearch(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    recentSearches.remove(q);
    recentSearches.insert(0, q);
    if (recentSearches.length > 20) recentSearches.removeLast();
    _changed();
  }

  void removeSearch(String q) {
    recentSearches.remove(q);
    _changed();
  }

  void clearSearches() {
    recentSearches.clear();
    _changed();
  }

  // ---------- album art for videos

  void storeArtMatch(String videoId, Track? song) {
    artMatches[videoId] = (song?.art, song?.album, DateTime.now().millisecondsSinceEpoch);
    if (song != null) {
      final t = tracks[videoId];
      if (t != null) tracks[videoId] = t.copyWith(art: song.art, album: t.album ?? song.album);
    }
    _changed(notify: false);
  }

  /// Known album cover for a video: (found?, art, album). Misses are re-checked after a week.
  (bool, String?, AlbumRef?) artMatch(String videoId) {
    final m = artMatches[videoId];
    if (m == null) return (false, null, null);
    if (m.$1 == null && DateTime.now().millisecondsSinceEpoch - m.$3 > 7 * 86400000) return (false, null, null);
    return (true, m.$1, m.$2);
  }

  // ---------- settings / player state

  T setting<T>(String key, T fallback) => (settings[key] as T?) ?? fallback;
  void setSetting(String key, Object? value) {
    settings[key] = value;
    _changed();
  }

  void savePlayerState(Map<String, dynamic> s) {
    playerState = s;
    _changed(notify: false);
  }
}
