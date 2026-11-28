import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/library.dart';
import 'package:music/core/share.dart';
import 'package:music/models.dart';

Track t(String id, String title) => Track(id: id, title: title, artists: const [ArtistRef('Someone', 'UCx')], duration: 200);

void main() {
  test('backup → restore into an empty library, and merging twice adds nothing', () async {
    final a = Library(Directory.systemTemp.createTempSync());
    final s1 = t('aaaaaaaaaaa', 'One'), s2 = t('bbbbbbbbbbb', 'Two'), s3 = t('ccccccccccc', 'Three');
    a.toggleLike(s1);
    a.toggleLike(s2);
    final p = a.createPlaylist('Road trip', [s2, s3]);
    a.renamePlaylist(p.id, 'Road trip', 'for the car');
    a.setDownload(s3.id, DownloadState(status: DlStatus.done, path: '/x/y.m4a', size: 10));
    a.setSetting('sheetBpm', {'u': 90.0});
    final file = a.backup();
    expect(jsonDecode(file)['format'], 'music-backup');

    final b = Library(Directory.systemTemp.createTempSync());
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
