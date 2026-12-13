# music

An ad-free music player for **Android, Windows, macOS and Linux**, powered by YouTube Music, plus a [web app](#web-app) for **iPhone** and any browser.

**Download: https://v3ai.github.io/music/**

![music on the desktop: home feed, sidebar library and player bar](docs/screenshots/desktop-home.webp)

It looks and works like a normal streaming app: home feed, search, albums, artists, playlists, Liked Songs, queue, shuffle and repeat, lyrics, guitar tabs and chords, and downloads. Music keeps playing with the screen off or the app in the background, with lock-screen, notification and headphone controls.

- **No ads, no account, no server.** The app talks to YouTube Music directly from your device.
- **Album art everywhere.** Music videos show the cover of the album their song is on.
- **Downloads** are stored inside the app, so they play with no connection.
- **Your library** (likes, playlists, saved albums and artists) lives on your device.
- **Autoplay** keeps playing similar songs when your queue ends, or after a song you searched for, leaning towards artists you like.
- **Share playlists** as a link (the songs are packed into it, nothing is uploaded) or a `.json` file, and **import** them, or any YouTube / YouTube Music playlist link.
- **Back up and restore** your library to a file (Settings → Your library).
- **Sleep timer**, **reshuffle** what's up next, and **artists you don't want to hear** kept out of autoplay and radio.
- **Pick several songs** (long-press, or Ctrl/Shift-click) to queue, like, download or add them to a playlist at once.
- **Guitar tabs and chords** from [Ultimate Guitar](https://www.ultimate-guitar.com): the best-rated tab or chord sheet for the song, with chord diagrams (the shapes the sheet itself writes out, like "Asus4 x02230", when it has them; tap any chord name for a big one), capo and tuning, scrolling along as it plays, and moved to any key (chord names, diagrams and tab frets). The menu lists every version (tabs, chords, bass, ukulele), plus [Songsterr](https://www.songsterr.com) tabs that follow the song bar by bar (tap a bar to jump there, nudge the timing with − / +).

## Screenshots

| | |
|---|---|
| ![Search results with a top result, songs and artists](docs/screenshots/desktop-search.webp) | ![An album page with its track list](docs/screenshots/desktop-album.webp) |
| Search | Albums, artists and playlists |
| ![Now playing with the album cover and lyrics](docs/screenshots/desktop-np.webp) | ![Now playing with the chord sheet scrolling along](docs/screenshots/desktop-chords.webp) |
| Now playing, with lyrics | Chords, scrolling along with the song |

On a phone:

<p>
  <img src="docs/screenshots/phone-home.webp" width="260" alt="Home on a phone">
  <img src="docs/screenshots/phone-np.webp" width="260" alt="Now playing on a phone">
  <img src="docs/screenshots/phone-chords.webp" width="260" alt="Chords on a phone">
</p>

## Web app

For iPhone (or any browser), run **music-server** on a Linux computer at home, or on a [free cloud server](#no-computer-at-home-a-free-oracle-cloud-server). It serves the same app as a web page that you add to your home screen, for you and anyone you give a name and password to.

1. **Install it** on the computer (no sudo; it runs in the background and updates itself daily):
   ```bash
   curl -fsSL https://v3ai.github.io/music/install-server.sh | sh
   ```
2. **Add people:** `music-server adduser yourname` (also `passwd`, `deluser`, `users`). Then open http://localhost:8484 and sign in.
3. **Reach it from anywhere** with [Tailscale Funnel](https://tailscale.com/kb/1223/funnel) (free, HTTPS, no domain needed). Install Tailscale on the computer, then run:
   ```bash
   sudo tailscale funnel --bg 8484
   ```
   It prints your address, like `https://my-computer.tail1234.ts.net`. The first time, it links to a page to turn Funnel on. (Have a domain on Cloudflare? A [Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/) to `http://localhost:8484` works too.)
4. **On the iPhone:** open that address in Safari, sign in, then **Share → Add to Home Screen**. It opens full screen like an app, and keeps playing with the screen locked.

How it differs from the apps:
- **It needs that computer on.** Songs stream through it, using its internet upload.
- **Cloud servers need `--warp`:** YouTube refuses to play songs to cloud servers ("Sign in to confirm you're not a bot"). A home connection works as is; a cloud server sends YouTube's traffic through Cloudflare WARP (below). (`.github/workflows/yt-check.yml` checks both from GitHub's servers.)
- **Your library is kept on the server** (`~/.local/share/music-server`), one per person, so it's the same on every device you sign in on.
- **No downloads**; everything streams.
- **Safety:** only people you add can sign in. Passwords are stored salted and hashed, repeated wrong passwords are slowed down, and the server only fetches from YouTube and the tab sites for the app. Anyone with the address sees the sign-in page.

`music-server --help` lists its options (port, data folder, a proxy, letting other devices on your network in directly).

### No computer at home: a free Oracle Cloud server

Oracle's [Always Free](https://docs.oracle.com/en-us/iaas/Content/FreeTier/resourceref.htm) tier includes a small ARM server (up to 2 CPUs and 12 GB of memory) and 10 TB a month of outgoing data, far more than music needs (about 60 MB an hour per listener).

1. **Sign up** at [cloud.oracle.com/free](https://cloud.oracle.com/free). It asks for a card to check you're a person; Always Free resources aren't charged. The **home region** you pick is permanent and the free server must be in it, so pick one near you.
2. **Keep it from being reclaimed:** Oracle may take back free servers that sit mostly idle for a week (CPU, network and memory all under 20%), and a music server for a few people looks idle. Upgrading the account to **Pay As You Go** (Billing → Upgrade) avoids that, and Always Free resources still cost nothing. Add a budget alert (Billing → Budgets, e.g. $1) to be told if anything ever would cost money.
3. **Make an SSH key** on your computer, if you don't have one: `ssh-keygen -t ed25519` (then `cat ~/.ssh/id_ed25519.pub`).
4. **Create the server:** Compute → Instances → Create instance.
   - Image: **Canonical Ubuntu 24.04**.
   - Shape: **Ampere VM.Standard.A1.Flex**, 1 OCPU and 6 GB is plenty (both say "Always Free-eligible").
   - Networking: the defaults, with a public IPv4 address.
   - SSH keys: paste your public key.
   - "Out of capacity"? Try another availability domain, or try again later; it comes and goes.
5. **Install** (from your computer):
   ```bash
   ssh ubuntu@SERVER_IP
   sudo loginctl enable-linger ubuntu      # keep it running after you log out
   curl -fsSL https://v3ai.github.io/music/install-server.sh | sh -s -- --warp
   ~/.local/bin/music-server adduser yourname
   curl -fsSL https://tailscale.com/install.sh | sh
   sudo tailscale up                       # opens a sign-in link
   sudo tailscale funnel --bg 8484         # prints the address for your iPhone
   ```
   Tailscale Funnel connects out, so no ports need opening in Oracle's firewall.

`--warp` sets up [Cloudflare WARP](https://one.one.one.one/) (free) as a proxy only music-server uses, so YouTube sees a Cloudflare address instead of Oracle's. If songs ever stop with "Sign in to confirm you're not a bot", get a fresh WARP address: run the install line again with `--new-warp`. Moving a library from another music-server: copy `~/.local/share/music-server` across.

## How it works

```
 app (Flutter, one codebase)
  ├─ lib/yt/        YouTube Music: search, home, albums, artists, playlists, radio, lyrics
  ├─ lib/core/      audio streams, a tiny local server the player streams through,
  │                 playback queue + OS media controls, library, downloads, artwork cache,
  │                 guitar tabs
  └─ lib/ui/        screens: phone layout (tabs + mini player) and desktop layout
                    (sidebar + player bar + queue)
 server/            music-server: serves the web build of the same app, sign-ins,
                    each person's library, and streams and relays for the browser
```

YouTube serves full songs only in ranged pieces, so the player streams from a small server inside the app (on `127.0.0.1`), which fetches each song in chunks.

If YouTube changes something and songs stop playing, the stream settings can be fixed for everyone without a new release. Installed apps read [`app/clients.json`](app/clients.json) from this repo when they start.

## Build it yourself

Install [Flutter](https://docs.flutter.dev/get-started/install) (stable), then:

```bash
cd app
flutter run                 # on a connected phone or this computer
flutter build apk           # Android
flutter build linux         # Linux (needs libgtk-3-dev, libmpv-dev)
sh packaging/linux/build-appimage.sh   # …then pack it as an AppImage
sh packaging/linux/build-deb.sh 1.0.0   # …and as a .deb (after the AppImage)
flutter build windows       # Windows
flutter build macos         # macOS
```

`source tool/env.sh` sets up `PATH` if Flutter and the Android SDK live in `~/development/flutter` and `~/Android/Sdk`.

## Updates

The app checks GitHub for a newer release at launch and every 6 hours (Settings → Updates can turn this off). It applies the update according to how it was installed ([`lib/core/updater.dart`](app/lib/core/updater.dart)):

| Installed with | Update |
|---|---|
| Android APK | downloads the new APK on tap, then Android's install screen |
| Windows installer | downloads in the background; Restart runs the installer silently and reopens the app |
| macOS disk image | downloads in the background; Restart swaps the app in Applications ([`update-macos.sh`](app/assets/update-macos.sh)) |
| AppImage | downloads next to the AppImage; Restart swaps the file |
| apt | runs `apt-get` through the system password prompt (or just `sudo apt upgrade`) |

After each release, CI runs the Windows and macOS update steps against the published files.

## Releasing

Every change to the app pushed to `main` is released automatically ([`auto-release.yml`](.github/workflows/auto-release.yml)): CI runs the analyzer and tests, tags the next version and builds and publishes every platform ([`release.yml`](.github/workflows/release.yml)). The download page always points at the latest one.

Versions count up by one (1.4.0, 1.4.1, …). For a bigger step, set `version:` in [`app/pubspec.yaml`](app/pubspec.yaml) (e.g. `1.5.0`) and that's the next release. Each build takes its version from its tag.

| platform | file | |
|---|---|---|
| Android | `music-android.apk` | open it on the phone to install |
| Windows | `music-windows-setup.exe` | one-click installer, no admin needed |
| macOS | `music-macos.dmg` | drag to Applications |
| Linux | `music-linux-x86_64.AppImage` | one file, adds itself to the app menu on first run |
| macOS (Terminal) | `curl -fsSL https://v3ai.github.io/music/install-mac.sh \| sh` | installs to Applications without the “could not verify” prompt |
| Linux (apt) | `curl -fsSL https://v3ai.github.io/music/install.sh \| sudo sh` | adds the apt repository, so `apt upgrade` updates it |

`app/packaging/` has the installer scripts (`linux/build-appimage.sh`, `windows/music.iss`).

Pushing a tag by hand (`git tag v1.5.0 && git push origin v1.5.0`) still releases that commit.

Android builds are signed with the key in the `MUSIC_KEYSTORE_BASE64` / `MUSIC_KEYSTORE_PASSWORD` repo secrets, so updates install over older versions. Local builds read `~/.config/music-signing/key.properties`. Keep a backup of that keystore. Without it, a future update can't install over the existing app.

Each release is also the apt repository (`deb https://github.com/v3ai/music/releases/latest/download ./`). Its index is signed with the key in the `APT_SIGNING_KEY` secret, whose public half is [`site/apt.gpg`](site/apt.gpg). The private key lives in `~/.config/music-signing/apt-gnupg`. Back it up too: with a new key, existing installs stop updating until they re-run the installer. After a release, the `check-apt` job installs from the repository on clean Ubuntu and Debian machines and checks that the app starts.

## Keyboard shortcuts (desktop)

| key | |
|---|---|
| `Space` | play / pause |
| `Shift` + `←` `→` | previous / next |
| `←` `→` | seek 5s |
| `Shift` + `↑` `↓` | volume |
| `/` or `Ctrl`+`K` | search |
| `L` | like current song |
| `S` / `R` | shuffle / repeat |
| `Q` | queue |
| `T` | tabs & chords |
| `Esc` | stop picking songs / close now playing |
| `Ctrl` / `Cmd` + click, `Shift` + click | pick several songs |
| `Ctrl`+`Q` (Linux), `Cmd`+`Q` (Mac) | quit |

Right-click any song for its menu.

## Notes

- iPhone: use the [web app](#web-app). (An `.ipa` is attached to each release for sideloading, untested on a real phone.)
- For personal use. Respect the terms of the services you use and the rights of artists.
- The earlier browser + server version is kept in git history at the `web-server` tag.
