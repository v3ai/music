#!/bin/sh
# Installs or updates music-server, which runs the music web app (for iPhone, or any
# browser) from your own Linux computer:
#
#   curl -fsSL https://v3ai.github.io/music/install-server.sh | sh
#
# It goes in ~/.local/lib/music-server (no sudo), runs in the background as a systemd
# user service, and updates itself once a day.
set -eu

case "$(uname -s)" in
  Linux) ;;
  *) echo "music-server runs on Linux." >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=x64 ;;
  aarch64 | arm64) arch=arm64 ;;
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

if command -v systemctl > /dev/null && systemctl --user show-environment > /dev/null 2>&1; then
  units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  mkdir -p "$units"
  cat > "$units/music-server.service" << 'UNIT'
[Unit]
Description=music web app server
After=network-online.target

[Service]
ExecStart=%h/.local/lib/music-server/music-server serve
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
  systemctl --user enable --now music-server.service music-server-update.timer > /dev/null 2>&1
  systemctl --user restart music-server.service
  echo "It's running in the background, and starts when you log in."
  if [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != yes ]; then
    echo "To keep it running when you're logged out:  sudo loginctl enable-linger $(id -un)"
  fi
else
  echo "Start it with:  music-server"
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
