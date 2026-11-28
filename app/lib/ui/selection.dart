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
  String? playlistId; // set when the list is one of your playlists
  String? _last; // for Shift-click ranges

  bool get active => _picked.isNotEmpty;
  int get count => _picked.length;
  bool has(String id) => _picked.contains(id);
  bool get all => _scope.isNotEmpty && _scope.every((t) => _picked.contains(t.id));

  /// The picked songs, in list order.
  List<Track> get tracks => [for (final t in _scope) if (_picked.contains(t.id)) t];

  void _enter(List<Track> scope, String? playlist) {
    if (!identical(scope, _scope)) {
      _picked.clear();
      _scope = scope;
      playlistId = playlist;
    }
  }

  void toggle(Track t, List<Track> scope, {String? playlistId}) {
    _enter(scope, playlistId);
    if (!_picked.remove(t.id)) _picked.add(t.id);
    _last = t.id;
    notifyListeners();
  }

  /// Shift-click: everything from the last song picked to this one.
  void range(Track t, List<Track> scope, {String? playlistId}) {
    _enter(scope, playlistId);
    final a = _scope.indexWhere((x) => x.id == _last);
    final b = _scope.indexWhere((x) => x.id == t.id);
    if (a < 0 || b < 0) return toggle(t, scope, playlistId: playlistId);
    for (var i = a < b ? a : b; i <= (a < b ? b : a); i++) {
      _picked.add(_scope[i].id);
    }
    _last = t.id;
    notifyListeners();
  }

  void selectAll() {
    _picked.addAll(_scope.map((t) => t.id));
    notifyListeners();
  }

  void clear() {
    if (_picked.isEmpty) return;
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
