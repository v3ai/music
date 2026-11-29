#!/bin/sh
# Installs or updates music-server, which runs the music web app (for iPhone, or any
# browser) from your own Linux computer:
#
#   curl -fsSL https://v3ai.github.io/music/install-server.sh | sh
#
# It goes in ~/.local/lib/music-server (no sudo), runs in the background as a systemd
# user service, and updates itself once a day.
#
# On a cloud server (YouTube won't play songs to those), add --warp to send its
# traffic through Cloudflare WARP, free:
#
#   curl -fsSL https://v3ai.github.io/music/install-server.sh | sh -s -- --warp
#
# (--new-warp swaps in a fresh WARP address, if YouTube ever starts refusing that one.)
set -eu

warp=no
for a in "$@"; do
  case "$a" in
    --warp) warp=yes ;;
    --new-warp) warp=new ;;
    *) echo "Unknown option: $a (there's --warp and --new-warp)" >&2; exit 1 ;;
  esac
done

case "$(uname -s)" in
  Linux) ;;
  *) echo "music-server runs on Linux." >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=x64 goarch=amd64 ;;
  aarch64 | arm64) arch=arm64 goarch=arm64 ;;
  *) echo "No music-server for $(uname -m) computers yet." >&2; exit 1 ;;
esac

prog="$HOME/.local/lib/music-server"
url="https://github.com/v3ai/music/releases/latest/download/music-server-linux-$arch.tar.gz"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading music-server…"
curl -fL --progress-bar "$url" -o "$tmp/server.tar.gz"
tar -xzf "$tmp/server.tar.gz" -C "$tmp"
[ -x "$tmp/music-server/music-server" ] || { echo "That download didn't look right." >&2; exit 1; }

mkdir -p "$HOME/.local/lib" "$HOME/.local/bin"
rm -rf "$prog.new" "$prog.old"
mv "$tmp/music-server" "$prog.new"
[ -d "$prog" ] && mv "$prog" "$prog.old"
mv "$prog.new" "$prog"
rm -rf "$prog.old"
ln -sf "$prog/music-server" "$HOME/.local/bin/music-server"
echo "Installed music-server $("$prog/music-server" version) in $prog"

# Cloudflare WARP as a proxy only music-server uses: wgcf makes a free WARP account,
# wireproxy connects to it without root and listens on 127.0.0.1:8118.
warpdir="$HOME/.local/lib/music-warp"
units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
[ $warp = no ] && [ -f "$units/music-warp.service" ] && warp=yes # keep it on when updating
if [ $warp != no ]; then
  echo "Setting up Cloudflare WARP…"
  mkdir -p "$warpdir"
  curl -fsSL "https://github.com/ViRb3/wgcf/releases/download/v2.3.1/wgcf_2.3.1_linux_$goarch" -o "$warpdir/wgcf"
  curl -fsSL "https://github.com/whyvl/wireproxy/releases/download/v1.1.3/wireproxy_linux_$goarch.tar.gz" | tar -xz -C "$tmp" wireproxy
  chmod 755 "$warpdir/wgcf" "$tmp/wireproxy"
  mv -f "$tmp/wireproxy" "$warpdir/wireproxy" # (it may be running)
  (
    cd "$warpdir"
    umask 077
    if [ $warp = new ]; then rm -f wgcf-account.toml wgcf-profile.conf; fi
    [ -f wgcf-account.toml ] || ./wgcf register --accept-tos > /dev/null
    [ -f wgcf-profile.conf ] || ./wgcf generate > /dev/null
    printf 'WGConfig = %s/wgcf-profile.conf\n\n[http]\nBindAddress = 127.0.0.1:8118\n' "$warpdir" > wireproxy.conf
  )
  "$warpdir/wireproxy" -c "$warpdir/wireproxy.conf" -n > /dev/null || { echo "The WARP setup didn't work." >&2; exit 1; }
fi

if command -v systemctl > /dev/null && systemctl --user show-environment > /dev/null 2>&1; then
  mkdir -p "$units"
  if [ $warp != no ]; then
    cat > "$units/music-warp.service" << 'UNIT'
[Unit]
Description=Cloudflare WARP for music-server
After=network-online.target

[Service]
ExecStart=%h/.local/lib/music-warp/wireproxy -c %h/.local/lib/music-warp/wireproxy.conf
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
    proxy='Environment=MUSIC_PROXY=127.0.0.1:8118'
    after='Wants=music-warp.service
After=network-online.target music-warp.service'
  else
    proxy=''
    after='After=network-online.target'
  fi
  cat > "$units/music-server.service" << UNIT
[Unit]
Description=music web app server
$after

[Service]
ExecStart=%h/.local/lib/music-server/music-server serve
$proxy
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
  cat > "$units/music-server-update.service" << 'UNIT'
[Unit]
Description=Update music-server

[Service]
Type=oneshot
ExecStart=%h/.local/lib/music-server/music-server update
UNIT
  cat > "$units/music-server-update.timer" << 'UNIT'
[Unit]
Description=Update music-server once a day

[Timer]
OnCalendar=daily
RandomizedDelaySec=2h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
  systemctl --user daemon-reload
  if [ $warp != no ]; then
    systemctl --user enable music-warp.service > /dev/null 2>&1
    systemctl --user restart music-warp.service
    ok=no
    for i in 1 2 3 4 5 6 7 8 9 10; do
      if curl -s -m 5 -x http://127.0.0.1:8118 https://www.cloudflare.com/cdn-cgi/trace 2> /dev/null | grep -q '^warp=on'; then ok=yes; break; fi
      sleep 1
    done
    [ $ok = yes ] && echo "WARP is on: YouTube sees a Cloudflare address, not this server's." \
      || echo "WARP didn't connect yet; see: journalctl --user -u music-warp" >&2
  fi
  systemctl --user enable --now music-server.service music-server-update.timer > /dev/null 2>&1
  systemctl --user restart music-server.service
  echo "It's running in the background, and starts when you log in."
  if [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != yes ]; then
    echo "To keep it running when you're logged out:  sudo loginctl enable-linger $(id -un)"
  fi
else
  if [ $warp != no ]; then
    echo "Start WARP with:  $warpdir/wireproxy -c $warpdir/wireproxy.conf &"
    echo "Then:             music-server --proxy 127.0.0.1:8118"
  else
    echo "Start it with:  music-server"
  fi
fi

case ":$PATH:" in
  *":$HOME/.local/bin:"*) cmd=music-server ;;
  *) cmd="$HOME/.local/bin/music-server" ;;
esac
cat << EOF2

Next:
  1. Add yourself (and anyone else):   $cmd adduser yourname
  2. Open http://localhost:8484 and sign in.
  3. To use it on your phone from anywhere, see
     https://github.com/v3ai/music#web-app
EOF2
