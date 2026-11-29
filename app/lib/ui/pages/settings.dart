import 'package:material_ui/material_ui.dart';

import '../../core/app.dart';
import '../../core/env.dart';
import '../../core/images.dart';
import '../../core/web.dart';
import '../../models.dart';
import '../nav.dart';
import '../share_ui.dart';
import '../theme.dart';
import '../update_ui.dart';
import '../widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late Future<int> _artSize = NetArt.cacheSize();
  late final Future<String?> _user = isWeb ? signedInAs() : Future.value();

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    return Watch(
      builder: (context) {
        final lib = App.lib;
        final dlSize = lib.downloads.values.fold<int>(0, (s, d) => s + (d.size ?? 0));
        return ListView(padding: EdgeInsets.fromLTRB(wide ? 16 : 4, 0, wide ? 16 : 4, 32), children: [
          const PageTop(),
          Padding(padding: EdgeInsets.fromLTRB(wide ? 8 : 12, 8, 12, 16), child: const Text('Settings', style: titleXL)),
          const _Header('Playback'),
          SwitchListTile(
            value: App.player.autoplay,
            onChanged: (v) => App.player.autoplay = v,
            title: const Text('Autoplay', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('When your music ends, keep playing similar songs.', style: subtle),
          ),
          ListTile(
            title: const Text('Artists you don’t want to hear', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              App.player.blocked.isEmpty ? 'None. Use “Don’t play …” on a song to add one.' : App.player.blocked.map((a) => a.name).join(', '),
              style: subtle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: App.player.blocked.isEmpty ? null : const Icon(Icons.chevron_right_rounded, color: C.sub),
            onTap: App.player.blocked.isEmpty
                ? null
                : () => showActions(context,
                    header: const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 4), child: Text('Tap to play again in autoplay', style: subtle)),
                    actions: [
                      for (final a in App.player.blocked)
                        MenuAction(Icons.undo_rounded, a.name, () {
                          App.player.block(a, false);
                          Nav.toast('${a.name} can play again');
                        }),
                    ]),
          ),
          if (isWeb) ...[
            const _Header('Account'),
            FutureBuilder<String?>(
              future: _user,
              builder: (_, s) => ListTile(
                title: Text(s.data == null ? 'Signed in' : 'Signed in as ${s.data}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Your library is kept on your music server, so it’s the same on all your devices.', style: subtle),
                trailing: TextButton(onPressed: signOut, child: const Text('Sign out', style: TextStyle(color: C.text, fontWeight: FontWeight.w700))),
              ),
            ),
          ],
          const _Header('Storage'),
          if (App.local) ListTile(
            title: const Text('Downloads', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${songs(lib.downloads.length)} • ${fmtBytes(dlSize)}', style: subtle),
            trailing: const Icon(Icons.chevron_right_rounded, color: C.sub),
            onTap: Nav.downloads,
          ),
          if (App.local) FutureBuilder<int>(
            future: _artSize,
            builder: (_, s) => ListTile(
              title: const Text('Artwork cache', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${s.hasData ? fmtBytes(s.data!) : '…'} of up to ${fmtBytes(NetArt.limit)}', style: subtle),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                PopupMenuButton<int>(
                  tooltip: 'Cache size',
                  initialValue: NetArt.limit >> 20,
                  onSelected: (mb) {
                    lib.setSetting('artCacheMB', mb);
                    NetArt.limit = mb << 20;
                    NetArt.trim().then((_) => mounted ? setState(() => _artSize = NetArt.cacheSize()) : null);
                  },
                  itemBuilder: (_) => [for (final mb in const [100, 300, 1000]) PopupMenuItem(value: mb, child: Text(mb >= 1000 ? 'Up to 1 GB' : 'Up to $mb MB'))],
                  child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.tune_rounded, color: C.sub, size: 20)),
                ),
                TextButton(
                  onPressed: () async {
                    await NetArt.clear();
                    setState(() => _artSize = NetArt.cacheSize());
                    Nav.toast('Cache cleared');
                  },
                  child: const Text('Clear', style: TextStyle(color: C.text, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
          ListTile(
            title: const Text('Clear recent searches', style: TextStyle(fontWeight: FontWeight.w600)),
            onTap: () {
              lib.clearSearches();
              Nav.toast('Recent searches cleared');
            },
          ),
          const _Header('Your library'),
          ListTile(
            title: const Text('Back up', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Save your playlists, liked songs, library and settings to a file.', style: subtle),
            trailing: const Icon(Icons.save_alt_rounded, color: C.sub),
            onTap: () async {
              final d = DateTime.now();
              final name = 'music-backup-${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}.json';
              try {
                final saved = await saveTextFile(name, lib.backup());
                if (saved != null) Nav.toast('Backed up to $saved');
              } catch (_) {
                Nav.toast('Couldn’t save the backup');
              }
            },
          ),
          ListTile(
            title: const Text('Restore', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('From a backup file. It’s added to what you have here; nothing is deleted.', style: subtle),
            trailing: const Icon(Icons.restore_rounded, color: C.sub),
            onTap: () => _restore(context),
          ),
          if (App.local) ...[
            const _Header('Updates'),
            const UpdateSettings(),
          ],
          const _Header('About'),
          ListTile(
            title: const Text('music', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
                isWeb
                    ? 'Ad-free. Plays from YouTube Music through your own music server.'
                    : 'Ad-free. Plays from YouTube Music on this device, with no account or server.',
                style: subtle),
          ),
        ]);
      },
    );
  }
}

Future<void> _restore(BuildContext context) async {
  String? text;
  try {
    text = await openTextFile();
  } catch (_) {
    Nav.toast('Couldn’t read that file');
    return;
  }
  if (text == null || !context.mounted) return;
  await restoreBackup(context, text);
}

/// Restore a backup's contents, and say what came back.
Future<void> restoreBackup(BuildContext context, String text) async {
  final ({int playlists, int liked, int saved, List<Track> downloaded}) r;
  try {
    r = App.lib.restore(text);
  } catch (_) {
    Nav.toast('That file isn’t a music backup');
    return;
  }
  NetArt.limit = App.lib.setting<num>('artCacheMB', 300).toInt() << 20; // the backup's cache size
  final parts = [
    if (r.playlists > 0) '${r.playlists} playlist${r.playlists == 1 ? '' : 's'}',
    if (r.liked > 0) '${songs(r.liked)} in Liked Songs',
    if (r.saved > 0) '${r.saved} saved album${r.saved == 1 ? '' : 's'}, artist${r.saved == 1 ? '' : 's'} or playlist${r.saved == 1 ? '' : 's'}',
  ];
  Nav.toast(parts.isEmpty ? 'Everything in that backup is already here' : 'Restored ${parts.join(', ')}');
  if (r.downloaded.isEmpty || !App.local || !context.mounted) return;
  if (await confirm(context,
      title: 'Download ${songs(r.downloaded.length)} again?',
      text: 'These were downloaded where the backup was made. Downloads aren’t in backups, so they need downloading again.',
      ok: 'Download')) {
    App.downloads.add(r.downloaded);
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text, style: titleM),
      );
}
