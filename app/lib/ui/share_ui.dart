import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/env.dart';
import '../core/share.dart';
import '../core/web.dart';
import '../models.dart';
import 'nav.dart';
import 'pages/settings.dart' show restoreBackup;
import 'theme.dart';
import 'widgets.dart';

const _android = MethodChannel('music/update');
/// Android and iPhone: files go through the system's share sheet and pickers.
bool get _phone => Env.android || Env.ios;

const _json = XTypeGroup(label: 'JSON', extensions: ['json'], mimeTypes: ['application/json'], uniformTypeIdentifiers: ['public.json']);

ButtonStyle get _primary => FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, shape: const StadiumBorder());

/// Share a playlist: a link anyone can open, or a .json file.
Future<void> sharePlaylist(BuildContext context, SharedPlaylist p) async {
  if (p.tracks.isEmpty) {
    Nav.toast('Add some songs first');
    return;
  }
  final link = p.toLink();
  final long = link.length > 6000; // some apps cut long messages
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (c) => AlertDialog(
      title: Text('Share “${p.name}”', style: titleL),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            long
                ? 'This playlist is long, so its link is too. If the link gets cut off, send the file instead.'
                : 'Anyone with the link can see the songs and add them to music. The whole playlist is in the link, so nothing is uploaded.',
            style: subtle,
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(8)),
            child: Text(link, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'RobotoMono', fontSize: 12, color: C.sub)),
          ),
          const SizedBox(height: 6),
          Text('${songs(p.tracks.length)} • the file works in music on any device', style: subtle.copyWith(fontSize: 12)),
        ]),
      ),
      actionsOverflowButtonSpacing: 8,
      actions: [
        TextButton(
          onPressed: () async {
            Navigator.pop(c);
            await _saveFile(p);
          },
          child: Text(_phone || (isWeb && Env.phone) ? 'Send file' : 'Save file', style: const TextStyle(color: C.text, fontWeight: FontWeight.w600)),
        ),
        if (_phone || (isWeb && Env.phone))
          FilledButton(
            style: _primary,
            onPressed: () async {
              Navigator.pop(c);
              if (isWeb) {
                // the browser's share sheet, or copy the link if it hasn't one
                if (!await webShare(text: '${p.name}\n$link', title: p.name)) {
                  await Clipboard.setData(ClipboardData(text: link));
                  Nav.toast('Link copied');
                }
                return;
              }
              _android.invokeMethod('share', {'text': '${p.name}\n$link', 'subject': p.name}).catchError((_) => null);
            },
            child: const Text('Share link', style: TextStyle(fontWeight: FontWeight.w700)),
          )
        else
          FilledButton(
            style: _primary,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: link));
              Navigator.pop(c);
              Nav.toast('Link copied');
            },
            child: const Text('Copy link', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
      ],
    ),
  );
}

Future<File> _temp(String name, String text) async {
  final dir = Directory('${App.dataDir.path}/share')..createSync(recursive: true);
  for (final f in dir.listSync()) {
    try {
      f.deleteSync();
    } catch (_) {}
  }
  final f = File('${dir.path}/$name');
  await f.writeAsString(text);
  return f;
}

Future<void> _saveFile(SharedPlaylist p) async {
  try {
    if (isWeb) {
      if (!Env.phone || !await webShare(fileName: p.fileName, fileText: p.toFile(), title: p.name)) webDownload(p.fileName, p.toFile());
      return;
    }
    if (_phone) {
      final f = await _temp(p.fileName, p.toFile());
      await _android.invokeMethod('share', {'path': f.path, 'mime': 'application/json', 'subject': p.name});
      return;
    }
    final saved = await saveTextFile(p.fileName, p.toFile());
    if (saved != null) Nav.toast('Saved $saved');
  } catch (e) {
    Nav.toast('Couldn’t save the file');
  }
}

/// Ask where to save a file, and save it there. Returns the file's name, or null if
/// the user cancelled.
Future<String?> saveTextFile(String name, String text) async {
  if (isWeb) {
    webDownload(name, text); // to the browser's downloads
    return name;
  }
  if (_phone) {
    final f = await _temp(name, text);
    return await _android.invokeMethod<bool>('saveAs', {'path': f.path, 'name': name, 'mime': 'application/json'}) == true ? name : null;
  }
  final loc = await getSaveLocation(suggestedName: name, acceptedTypeGroups: const [_json]);
  if (loc == null) return null;
  var path = loc.path;
  if (!path.toLowerCase().endsWith('.json')) path = '$path.json';
  await File(path).writeAsString(text);
  return File(path).uri.pathSegments.last;
}

/// Ask for a .json file and read it. Null if the user cancelled.
Future<String?> openTextFile() async {
  final f = await openFile(acceptedTypeGroups: Env.android ? const [] : const [_json]);
  return f?.readAsString();
}

/// Ask for a link or a file, then show what's in it.
Future<void> importPlaylist(BuildContext context) async {
  final clip = (await Clipboard.getData(Clipboard.kTextPlain).catchError((_) => null))?.text?.trim() ?? '';
  if (!context.mounted) return;
  final ctl = TextEditingController(text: clip.length < 20000 && SharedPlaylist.looksImportable(clip) ? clip : '');
  final r = await showDialog<Object>(
    context: context,
    useRootNavigator: true,
    builder: (c) => AlertDialog(
      title: const Text('Import a playlist', style: titleL),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Paste a music share link, or a YouTube or YouTube Music playlist link.', style: subtle),
          const SizedBox(height: 12),
          TextField(
            controller: ctl,
            autofocus: true,
            maxLines: 1,
            decoration: const InputDecoration(hintText: 'https://…'),
            onSubmitted: (v) => Navigator.pop(c, v),
          ),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, const _ChooseFile()),
          child: const Text('Choose file…', style: TextStyle(color: C.text, fontWeight: FontWeight.w600)),
        ),
        FilledButton(style: _primary, onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Import', style: TextStyle(fontWeight: FontWeight.w700))),
      ],
    ),
  );
  if (r == null || !context.mounted) return;
  String text;
  if (r is _ChooseFile) {
    try {
      final t = await openTextFile();
      if (t == null) return;
      text = t;
    } catch (_) {
      Nav.toast('Couldn’t read that file');
      return;
    }
  } else {
    text = r as String;
  }
  if (context.mounted) await openShared(context, text);
}

class _ChooseFile {
  const _ChooseFile();
}

/// Read [text] (link or file contents) and offer to add the playlist.
Future<void> openShared(BuildContext context, String text) async {
  if (_isBackup(text)) {
    // a backup file opened with music
    if (await confirm(context, title: 'Restore this backup?', text: 'Its playlists, liked songs and library are added to what you have here. Nothing is deleted.', ok: 'Restore') &&
        context.mounted) {
      await restoreBackup(context, text);
    }
    return;
  }
  SharedPlaylist p;
  final loading = text.trim().startsWith('{') ? null : _Loading();
  try {
    p = await SharedPlaylist.read(text);
  } catch (e) {
    if (loading?.cancelled ?? false) return;
    loading?.close();
    Nav.toast(e is String ? e : 'Couldn’t read that playlist');
    return;
  }
  if (loading?.cancelled ?? false) return; // dismissed with Back while it loaded
  loading?.close();
  if (!context.mounted) return;
  await previewShared(context, p);
}

bool _isBackup(String text) {
  final t = text.trimLeft();
  if (!t.startsWith('{') || !t.contains('music-backup')) return false;
  try {
    final j = jsonDecode(t);
    return j is Map && j['format'] == 'music-backup';
  } catch (_) {
    return false;
  }
}

/// A spinner over everything while a playlist loads. Closes only itself, whatever
/// else was opened on top in the meantime.
class _Loading {
  _Loading() {
    final nav = Nav.rootKey.currentState;
    if (nav == null) return;
    final r = DialogRoute<void>(
      context: nav.context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator(color: C.text)),
    );
    _route = r;
    nav.push(r).then((_) {
      if (!_closing) cancelled = true;
      _route = null;
    });
  }

  DialogRoute<void>? _route;
  bool _closing = false;
  bool cancelled = false;

  void close() {
    final r = _route;
    _route = null;
    if (r == null) return;
    _closing = true;
    if (r.isActive) r.navigator?.removeRoute(r);
  }
}

/// What's in a shared playlist, with Add / Play.
Future<void> previewShared(BuildContext context, SharedPlaylist p) async {
  final choice = await showDialog<String>(
    context: context,
    useRootNavigator: true,
    builder: (c) => AlertDialog(
      title: Text(p.name, style: titleL, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 420,
        height: (p.tracks.length.clamp(1, 7) * 52.0 + 30).toDouble(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(songs(p.tracks.length) + (p.description.isEmpty ? '' : ' • ${p.description}'), style: subtle, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: p.tracks.length,
              itemExtent: 52,
              itemBuilder: (_, i) {
                final t = p.tracks[i];
                return Row(children: [
                  TrackArt(t, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (t.artists.isNotEmpty) Text(t.artistNames, maxLines: 1, overflow: TextOverflow.ellipsis, style: subtle),
                    ]),
                  ),
                ]);
              },
            ),
          ),
        ]),
      ),
      // (closing the dialog cancels; two buttons fit on a phone)
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, 'play'), child: const Text('Play', style: TextStyle(color: C.text, fontWeight: FontWeight.w600))),
        FilledButton(style: _primary, onPressed: () => Navigator.pop(c, 'add'), child: const Text('Add to library', style: TextStyle(fontWeight: FontWeight.w700))),
      ],
    ),
  );
  if (choice == 'play') {
    App.player.playList(p.tracks, start: 0, shuffled: false, context: p.name);
  } else if (choice == 'add') {
    final existing = App.lib.playlists.where((l) => l.name == p.name && l.trackIds.length == p.tracks.length && l.trackIds.every((id) => p.tracks.any((t) => t.id == id))).firstOrNull;
    if (existing != null) {
      Nav.toast('You already have this playlist');
      Nav.local(existing.id);
      return;
    }
    final l = App.lib.createPlaylist(p.name, p.tracks);
    if (p.description.isNotEmpty) App.lib.renamePlaylist(l.id, l.name, p.description);
    Nav.toast('Added “${l.name}”');
    Nav.local(l.id);
  }
}

/// A local playlist (or Liked Songs) as something to share.
SharedPlaylist shareable(String name, List<Track> tracks, [String description = '']) => SharedPlaylist(name, tracks, description: description);
