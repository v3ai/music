import 'package:flutter_test/flutter_test.dart';
import 'package:music/core/library.dart';
import 'package:music/core/store.dart';
import 'package:music/models.dart';

/// The music server's copy of a library (as the web app sees it): saving from an
/// older copy is refused.
class _Server {
  String? text;
  int version = 0;
}

class _Device extends LibraryStore {
  _Device(this.server);
  final _Server server;
  int? seen;

  @override
  Future<String?> read() async {
    seen = server.version;
    return server.text;
  }

  @override
  Future<bool> write(String text) async {
    if (seen != server.version) return false;
    server
      ..text = text
      ..version += 1;
    seen = server.version;
    return true;
  }

  @override
  Future<String?> changed() async => seen == server.version ? null : read();
}

Track t(String id) => Track(id: id, title: 'Song $id', artists: const [ArtistRef('Someone', 'UCx')], duration: 200);

void main() {
  test('two devices saving at once keep both changes', () async {
    final server = _Server();
    final phone = Library(_Device(server)), laptop = Library(_Device(server));
    await phone.load();
    await laptop.load();

    phone.toggleLike(t('aaaaaaaaaaa'), true);
    await phone.save();
    // the laptop hasn't seen that yet
    laptop.toggleLike(t('bbbbbbbbbbb'), true);
    laptop.createPlaylist('Road trip', [t('ccccccccccc')]);
    await laptop.save();

    expect(laptop.liked.toSet(), {'aaaaaaaaaaa', 'bbbbbbbbbbb'});
    await phone.sync();
    expect(phone.liked.toSet(), {'aaaaaaaaaaa', 'bbbbbbbbbbb'});
    expect(phone.playlists.single.name, 'Road trip');
    expect(phone.track('ccccccccccc')?.title, 'Song ccccccccccc');
  });

  test('sync shows another device’s changes, but not over unsaved ones', () async {
    final server = _Server();
    final a = Library(_Device(server)), b = Library(_Device(server));
    a.toggleLike(t('aaaaaaaaaaa'), true);
    await a.save();
    await b.load();
    a.toggleLike(t('aaaaaaaaaaa'), false); // unliked on a
    await a.save();
    await b.sync();
    expect(b.liked, isEmpty);

    b.toggleLike(t('bbbbbbbbbbb'), true); // b has a change waiting to be saved
    a.toggleLike(t('ccccccccccc'), true);
    await a.save();
    await b.sync(); // skipped: b saves first, which merges
    expect(b.liked, ['bbbbbbbbbbb']);
    await b.save();
    expect(b.liked.toSet(), {'bbbbbbbbbbb', 'ccccccccccc'});
  });
}
