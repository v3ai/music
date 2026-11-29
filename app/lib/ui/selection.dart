import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/library.dart';
import '../models.dart';
import 'nav.dart';
import 'theme.dart';
import 'widgets.dart';

/// Songs picked in a list (long-press, or Ctrl/Shift-click on a computer), for doing
/// something to all of them at once. One list at a time.
class TrackSelection extends ChangeNotifier {
  final _picked = <String>{};
  List<Track> _scope = const [];
  Object? _key; // which list: its route, so a rebuilt copy of it counts as the same list
  String? playlistId; // set when the list is one of your playlists
  String? _last; // for Shift-click ranges

  bool get active => _picked.isNotEmpty;
  int get count => _picked.length;
  bool has(String id) => _picked.contains(id);
  bool get all => _scope.isNotEmpty && _scope.every((t) => _picked.contains(t.id));

  /// The picked songs, in list order.
  List<Track> get tracks => [for (final t in _scope) if (_picked.contains(t.id)) t];

  void _enter(List<Track> scope, String? playlist, Object? key) {
    final k = key ?? scope;
    if (k != _key) {
      _picked.clear();
      _last = null;
      _key = k;
      playlistId = playlist;
    }
    _scope = scope;
  }

  void toggle(Track t, List<Track> scope, {String? playlistId, Object? key}) {
    _enter(scope, playlistId, key);
    if (!_picked.remove(t.id)) _picked.add(t.id);
    _last = t.id;
    if (_picked.isEmpty) return clear();
    notifyListeners();
  }

  /// Shift-click: everything from the last song picked to this one.
  void range(Track t, List<Track> scope, {String? playlistId, Object? key}) {
    _enter(scope, playlistId, key);
    final a = _scope.indexWhere((x) => x.id == _last);
    final b = _scope.indexWhere((x) => x.id == t.id);
    if (a < 0 || b < 0) return toggle(t, scope, playlistId: playlistId, key: key);
    for (var i = a < b ? a : b; i <= (a < b ? b : a); i++) {
      _picked.add(_scope[i].id);
    }
    _last = t.id;
    notifyListeners();
  }

  /// The list was rebuilt (the library changed): use the new copy, and let go of
  /// songs that are no longer in it.
  void refresh(Object key, List<Track> scope) {
    if (!active || key != _key || identical(scope, _scope)) return;
    _scope = scope;
    final ids = {for (final t in scope) t.id};
    _picked.retainWhere(ids.contains);
    if (_picked.isEmpty) return clear();
    notifyListeners();
  }

  bool isScope(List<Track> scope) => identical(scope, _scope);

  void selectAll() {
    _picked.addAll(_scope.map((t) => t.id));
    notifyListeners();
  }

  void clear() {
    _last = null;
    _key = null;
    if (_picked.isEmpty && _scope.isEmpty) return;
    _picked.clear();
    _scope = const [];
    playlistId = null;
    notifyListeners();
  }
}

final selection = TrackSelection();

/// Clears the selection when you go to another page.
class SelectionObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => selection.clear();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => selection.clear();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => selection.clear();
}

/// What you can do with the picked songs; shown above the player while picking.
class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: selection,
        builder: (context, _) {
          if (!selection.active) return const SizedBox.shrink();
          final ts = selection.tracks;
          final lib = App.lib;
          final allLiked = ts.every((t) => lib.isLiked(t.id));
          final allDownloaded = ts.every((t) => lib.download(t.id) != null && lib.download(t.id)!.status != DlStatus.error);
          final pid = selection.playlistId;
          void done(String msg) {
            selection.clear();
            Nav.toast(msg);
          }

          final actions = <Widget>[
            IconBtn(Icons.queue_play_next_rounded, tooltip: 'Play next', onTap: () {
              App.player.playNext(ts);
              done('Playing ${songs(ts.length)} next');
            }),
            IconBtn(Icons.queue_music_rounded, tooltip: 'Add to queue', onTap: () {
              App.player.addToQueue(ts);
              done('Added ${songs(ts.length)} to the queue');
            }),
            IconBtn(Icons.playlist_add_rounded, tooltip: 'Add to playlist', onTap: () async {
              await showAddToPlaylist(context, ts);
              selection.clear();
            }),
            IconBtn(allLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                tooltip: allLiked ? 'Remove from Liked Songs' : 'Add to Liked Songs', onTap: () {
              for (final t in ts.reversed) {
                lib.toggleLike(App.art.upgrade(t), !allLiked);
              }
              done(allLiked ? 'Removed from Liked Songs' : 'Added ${songs(ts.length)} to Liked Songs');
            }),
            if (App.local)
            IconBtn(allDownloaded ? Icons.download_done_rounded : Icons.download_rounded,
                tooltip: allDownloaded ? 'Remove downloads' : 'Download', onTap: () {
              if (allDownloaded) {
                for (final t in ts) {
                  App.downloads.remove(t.id);
                }
                done('Downloads removed');
              } else {
                App.downloads.add(ts.where((t) => lib.download(t.id) == null || lib.download(t.id)!.status == DlStatus.error).toList());
                done('Downloading ${songs(ts.length)}');
              }
            }),
            if (pid != null && lib.playlist(pid) != null)
              IconBtn(Icons.remove_circle_outline_rounded, tooltip: 'Remove from this playlist', onTap: () {
                for (final t in ts) {
                  lib.removeFromPlaylist(pid, t.id);
                }
                done('Removed ${songs(ts.length)}');
              }),
          ];
          return Container(
            margin: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
            decoration: BoxDecoration(color: const Color(0xFF2B2B2B), borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              IconBtn(Icons.close_rounded, tooltip: 'Cancel', onTap: selection.clear),
              Text('${selection.count} selected', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (!selection.all)
                TextButton(
                  onPressed: selection.selectAll,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('All', style: TextStyle(color: C.text, fontWeight: FontWeight.w600)),
                ),
              // on a phone the actions scroll if they don't fit
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(scrollDirection: Axis.horizontal, reverse: true, child: Row(mainAxisSize: MainAxisSize.min, children: actions)),
                ),
              ),
            ]),
          );
        },
      );
}
