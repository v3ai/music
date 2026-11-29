import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;

import '../models.dart';
import 'app.dart';
import 'env.dart';

/// A playlist passed between people: as a .json file, or packed into a link
/// (https://v3ai.github.io/music/playlist#…) that anyone can open.
class SharedPlaylist {
  SharedPlaylist(this.name, this.tracks, {this.description = ''});
  final String name;
  final String description;
  final List<Track> tracks;

  static const format = 'music-playlist';
  static const site = 'https://v3ai.github.io/music/playlist';

  // ---------------------------------------------------------------- file

  /// The .json file: readable, and complete enough to rebuild the playlist anywhere.
  String toFile() => const JsonEncoder.withIndent('  ').convert({
        'format': format,
        'version': 1,
        'name': name,
        if (description.isNotEmpty) 'description': description,
        'tracks': [
          for (final t in tracks)
            {
              'id': t.id,
              'title': t.title,
              'artists': [for (final a in t.artists) a.id == null ? a.name : {'name': a.name, 'id': a.id}],
              if (t.album != null) 'album': t.album!.id == null ? t.album!.name : {'name': t.album!.name, 'id': t.album!.id},
              if (t.duration != null) 'duration': t.duration,
              if (t.art != null) 'art': t.art,
              if (t.isVideo) 'video': true,
              if (t.explicit) 'explicit': true,
            },
        ],
      });

  String get fileName {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '').trim();
    return '${safe.isEmpty ? 'playlist' : safe}.json';
  }

  static SharedPlaylist? fromJson(Object? j) {
    if (j is! Map) return null;
    final list = j['tracks'];
    if (list is! List) return null;
    final ts = <Track>[];
    for (final e in list) {
      final t = _track(e);
      if (t != null) ts.add(t);
    }
    if (ts.isEmpty && list.isNotEmpty) return null;
    final name = (j['name'] ?? j['title'] ?? 'Shared playlist').toString().trim();
    return SharedPlaylist(name.isEmpty ? 'Shared playlist' : name, ts, description: (j['description'] ?? '').toString());
  }

  static Track? _track(Object? e) {
    if (e is String && _isVideoId(e)) return Track(id: e, title: e);
    if (e is! Map) return null;
    final id = (e['id'] ?? e['videoId'])?.toString() ?? '';
    if (!_isVideoId(id)) return null;
    ArtistRef artist(Object? a) => a is Map ? ArtistRef((a['name'] ?? '').toString(), a['id']?.toString()) : ArtistRef(a is String ? a : '');
    final artists = switch (e['artists'] ?? e['artist']) {
      List l => [for (final a in l) artist(a)],
      null => const <ArtistRef>[],
      Object a => [artist(a)],
    };
    final al = e['album'];
    final dur = e['duration'];
    return Track(
      id: id,
      title: (e['title'] ?? id).toString(),
      artists: artists.where((a) => a.name.isNotEmpty).toList(),
      album: al == null ? null : (al is Map ? AlbumRef((al['name'] ?? '').toString(), al['id']?.toString()) : AlbumRef(al.toString())),
      duration: dur is num && dur.isFinite && dur >= 0 && dur < 1e7 ? dur.round() : int.tryParse('$dur'),
      art: e['art']?.toString() ?? 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      isVideo: e['video'] == true || e['isVideo'] == true,
      explicit: e['explicit'] == true,
    );
  }

  static bool _isVideoId(String s) => RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(s);

  // ---------------------------------------------------------------- link

  /// Everything packed into the link itself, so nothing is uploaded anywhere.
  /// Covers are left out to keep it short; the app finds them again.
  String toLink() {
    final compact = jsonEncode({
      'v': 1,
      'n': name,
      if (description.isNotEmpty) 'd': description,
      't': [
        // one artist as a name, several as a list (names can contain ", ")
        for (final t in tracks) [t.id, t.title, t.artists.length == 1 ? t.artists.single.name : [for (final a in t.artists) a.name], t.duration ?? 0],
      ],
    });
    final packed = _deflate(utf8.encode(compact));
    return '$site#${base64Url.encode(packed).replaceAll('=', '')}';
  }

  static SharedPlaylist? _fromPacked(String data) {
    try {
      data = Uri.decodeComponent(data.trim());
      final bytes = base64Url.decode(base64Url.normalize(data));
      final j = jsonDecode(utf8.decode(_inflate(bytes)));
      if (j is! Map || j['t'] is! List) return null;
      final ts = <Track>[];
      for (final r in j['t'] as List) {
        if (r is! List || r.isEmpty || !_isVideoId('${r[0]}')) continue;
        final id = '${r[0]}';
        final names = r.length < 3 || r[2] == null ? const <Object?>[] : (r[2] is List ? r[2] as List : [r[2]]);
        ts.add(Track(
          id: id,
          title: r.length > 1 ? '${r[1]}' : id,
          artists: [for (final a in names) if (a is String && a.isNotEmpty) ArtistRef(a)],
          duration: r.length > 3 && r[3] is num && r[3] > 0 ? (r[3] as num).round() : null,
          art: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
        ));
      }
      if (ts.isEmpty) return null;
      return SharedPlaylist((j['n'] ?? 'Shared playlist').toString(), ts, description: (j['d'] ?? '').toString());
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- reading anything

  // a share link, with or without the slash GitHub Pages adds after "playlist"
  static final _packed = RegExp(r'(?:/playlist/?|v3ai-music://playlist/?)#([A-Za-z0-9_%-]+)');
  // what the website hands the app: v3ai-music://playlist?d=…
  static final _appLink = RegExp(r'v3ai-music://playlist/?\?(?:[^#\s]*&)?d=([A-Za-z0-9_%-]+)');

  /// The YouTube / YouTube Music playlist id in a link, if it is one.
  static String? youtubeListId(String text) {
    final m = RegExp(r'(?:youtube\.com|youtu\.be)\S*?[?&]list=([A-Za-z0-9_-]{10,})').firstMatch(text);
    return m?.group(1);
  }

  /// Is this something [read] can turn into a playlist?
  static bool looksImportable(String text) {
    final s = text.trim();
    return s.startsWith('{') || s.startsWith('[') || _packed.hasMatch(s) || _appLink.hasMatch(s) || youtubeListId(s) != null;
  }

  /// Reads a share link, the contents of a .json file, a v3ai-music:// link, or a
  /// YouTube / YouTube Music playlist link. Throws a message for the user if it can't.
  static Future<SharedPlaylist> read(String text) async {
    final s = text.trim();
    if (s.isEmpty) throw 'Paste a link first.';
    if (s.startsWith('{') || s.startsWith('[')) {
      Object? j;
      try {
        j = jsonDecode(s);
      } catch (_) {
        throw 'That file isn’t a playlist.';
      }
      if (j is List) j = <String, Object?>{'tracks': j};
      final p = fromJson(j);
      if (p == null) throw 'That file isn’t a playlist.';
      return p;
    }
    // a share link, maybe inside a longer message
    final packed = _packed.firstMatch(s);
    if (packed != null) {
      final p = _fromPacked(packed.group(1)!);
      if (p == null) throw 'That link is incomplete. Ask for it again, or for the .json file.';
      return p;
    }
    final q = _appLink.firstMatch(s);
    if (q != null) {
      final p = _fromPacked(q.group(1)!);
      if (p == null) throw 'That link is incomplete.';
      return p;
    }
    final list = youtubeListId(s);
    if (list != null) {
      try {
        final pl = await App.ytm.playlist(list);
        if (pl.tracks.isEmpty) throw 'That playlist is empty, or private.';
        return SharedPlaylist(pl.title.isEmpty ? 'YouTube playlist' : pl.title, pl.tracks, description: pl.description ?? '');
      } on String {
        rethrow;
      } catch (_) {
        throw 'Couldn’t open that playlist. It may be private, or you may be offline.';
      }
    }
    throw 'That isn’t a playlist link. Paste a music share link, or a YouTube or YouTube Music playlist link.';
  }
}

// Raw deflate, as in the links. The web app has no dart:io, so it uses package:archive
// (same format).
List<int> _deflate(List<int> b) => isWeb ? zip.Deflate(b, level: 9).getBytes() : ZLibEncoder(raw: true, level: 9).convert(b);
List<int> _inflate(List<int> b) => isWeb ? zip.Inflate(b).getBytes() : ZLibDecoder(raw: true).convert(b);
