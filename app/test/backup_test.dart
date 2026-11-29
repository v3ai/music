import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/library.dart';
import 'package:music/core/share.dart';
import 'package:music/core/store.dart';
import 'package:music/models.dart';

Track t(String id, String title) => Track(id: id, title: title, artists: const [ArtistRef('Someone', 'UCx')], duration: 200);

void main() {
  test('backup → restore into an empty library, and merging twice adds nothing', () async {
    final a = Library(FileStore(Directory.systemTemp.createTempSync()));
    final s1 = t('aaaaaaaaaaa', 'One'), s2 = t('bbbbbbbbbbb', 'Two'), s3 = t('ccccccccccc', 'Three');
    a.toggleLike(s1);
    a.toggleLike(s2);
    final p = a.createPlaylist('Road trip', [s2, s3]);
    a.renamePlaylist(p.id, 'Road trip', 'for the car');
    a.setDownload(s3.id, DownloadState(status: DlStatus.done, path: '/x/y.m4a', size: 10));
    a.setSetting('sheetBpm', {'u': 90.0});
    final file = a.backup();
    expect(jsonDecode(file)['format'], 'music-backup');

    final b = Library(FileStore(Directory.systemTemp.createTempSync()));
    final r = b.restore(file);
    expect(r.playlists, 1);
    expect(r.liked, 2);
    expect(r.downloaded.map((x) => x.id), [s3.id]);
    expect(b.likedTracks.map((x) => x.title), ['Two', 'One']);
    expect(b.playlists.single.name, 'Road trip');
    expect(b.playlists.single.description, 'for the car');
    expect(b.tracksFor(b.playlists.single.trackIds).map((x) => x.title), ['Two', 'Three']);
    expect(b.setting<Map>('sheetBpm', const {})['u'], 90.0);
    expect(b.downloads, isEmpty);

    final again = b.restore(file);
    expect(again.playlists + again.liked + again.saved, 0);
    expect(() => b.restore('{"tracks": []}'), throwsFormatException);
  });

  test('restore never deletes: playlist songs and settings lists are merged', () async {
    final a = Library(FileStore(Directory.systemTemp.createTempSync()));
    final s1 = t('aaaaaaaaaaa', 'One'), s2 = t('bbbbbbbbbbb', 'Two'), s3 = t('ccccccccccc', 'Three');
    final p = a.createPlaylist('Mix', [s1, s2]);
    final b = Library(FileStore(Directory.systemTemp.createTempSync()));
    b.restore(a.backup());
    b.addToPlaylist(p.id, [s3]); // only on b
    a.renamePlaylist(p.id, 'Mix 2', '');
    a.playlist(p.id)!.updated = b.playlist(p.id)!.updated + 1000; // a's copy is newer
    a.setSetting('blockedArtists', [{'name': 'X', 'id': null}]);
    a.setSetting('sheetTranspose', {'k1': 2});
    b.setSetting('blockedArtists', [{'name': 'Y', 'id': null}]);
    b.setSetting('sheetTranspose', {'k2': -1});
    b.restore(a.backup());
    final mine = b.playlist(p.id)!;
    expect(mine.name, 'Mix 2');
    expect(mine.trackIds, [s1.id, s2.id, s3.id]);
    expect([for (final x in b.setting<List>('blockedArtists', const [])) (x as Map)['name']], ['Y', 'X']);
    expect(b.setting<Map>('sheetTranspose', const {}), {'k1': 2, 'k2': -1});
  });

  test('share links: commas in names, slashes, app links in messages, junk', () async {
    final tyler = Track(id: 'aaaaaaaaaaa', title: 'One', artists: const [ArtistRef('Tyler, The Creator')]);
    final duo = Track(id: 'bbbbbbbbbbb', title: 'Two', artists: const [ArtistRef('A'), ArtistRef('B')]);
    final link = SharedPlaylist('x', [tyler, duo]).toLink();
    final back = await SharedPlaylist.read(link);
    expect(back.tracks.first.artists.map((a) => a.name), ['Tyler, The Creator']);
    expect(back.tracks.last.artists.map((a) => a.name), ['A', 'B']);
    // the address GitHub Pages redirects to has a slash
    final slash = link.replaceFirst('/playlist#', '/playlist/#');
    expect(SharedPlaylist.looksImportable(slash), true);
    expect((await SharedPlaylist.read(slash)).tracks.length, 2);
    // the website's hand-off link inside a message
    final app = 'open this v3ai-music://playlist?d=${link.split('#').last} ok';
    expect(SharedPlaylist.looksImportable(app), true);
    expect((await SharedPlaylist.read(app)).tracks.length, 2);
    // a bare list of songs
    expect(SharedPlaylist.looksImportable('[{"id":"aaaaaaaaaaa","title":"x"}]'), true);
    // bad input gives a message, not a crash
    await expectLater(SharedPlaylist.read('{"tracks":[{"id":"aaaaaaaaaaa","title":"x","duration":1e400,"artists":[null,5]}]}').then((p) => p.tracks.single.artists), completion(isEmpty));
  });

  test('shared playlist: file and link both come back', () async {
    final tracks = [t('aaaaaaaaaaa', 'One'), t('bbbbbbbbbbb', 'Twö “quoted”')];
    final p = SharedPlaylist('Mix ✨', tracks, description: 'd');
    final fromFile = await SharedPlaylist.read(p.toFile());
    expect(fromFile.name, 'Mix ✨');
    expect(fromFile.tracks.map((x) => x.title), ['One', 'Twö “quoted”']);
    expect(fromFile.tracks.first.artists.first.id, 'UCx');
    expect(fromFile.tracks.first.duration, 200);

    final link = p.toLink();
    expect(link, startsWith('https://v3ai.github.io/music/playlist#'));
    final fromLink = await SharedPlaylist.read(link);
    expect(fromLink.name, 'Mix ✨');
    expect(fromLink.description, 'd');
    expect(fromLink.tracks.map((x) => x.id), ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
    expect(fromLink.tracks.last.artistNames, 'Someone');
    // the app link the website hands over
    final viaApp = await SharedPlaylist.read(link.replaceFirst('https://v3ai.github.io/music/playlist', 'v3ai-music://playlist'));
    expect(viaApp.tracks.length, 2);
    // a pasted message with the link in it
    expect(SharedPlaylist.looksImportable('Mix\n$link'), true);
    expect((await SharedPlaylist.read('Listen to this: $link\nthanks!')).tracks.length, 2);
    expect(SharedPlaylist.youtubeListId('https://music.youtube.com/playlist?list=PLabcdefghijk123&si=x'), 'PLabcdefghijk123');
    expect(SharedPlaylist.youtubeListId('https://www.youtube.com/watch?v=abc&list=OLAK5uy_abcdefghij'), 'OLAK5uy_abcdefghij');
    await expectLater(SharedPlaylist.read('hello'), throwsA(isA<String>()));
    await expectLater(SharedPlaylist.read('{"a":1}'), throwsA(isA<String>()));
  });
}
