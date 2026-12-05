#!/usr/bin/env bash
# Run several Claude Desktop accounts side by side on Linux. Unofficial.
#
# Usage:
#   claude-profile.sh install   <Name> [color]   # red orange yellow green teal blue indigo purple pink, or hue 0-360
#   claude-profile.sh launch    <Name> [claude://url]
#   claude-profile.sh list
#   claude-profile.sh uninstall <Name> [--remove-data]

set -euo pipefail

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
ROOT="$DATA_HOME/ClaudeProfiles"
APPS="$DATA_HOME/applications"
SELF="$ROOT/claude-profile.sh"

die()   { echo "Error: $*" >&2; exit 1; }
usage() { sed -n '/^# Usage:/,/uninstall <Name>/s/^# \{0,1\}//p' "$0"; exit 1; }

check_name() { [[ "${1:-}" =~ ^[A-Za-z0-9_-]+$ ]] || die "Profile name must use only letters, numbers, - and _"; }
data_dir()   { echo "$CONFIG_HOME/Claude-$1"; }
claude_bin() { command -v claude-desktop || die "claude-desktop not found in PATH."; }
running()    { pgrep -f -- "--user-data-dir=$(data_dir "$1")( |\$)" >/dev/null 2>&1; }

# The window's identity. At most 20 characters, so it fits in place of the original.
app_id() {
  local id="claude-p-$1"
  (( ${#id} <= 20 )) || id="claude-p-${1:0:4}-$(printf %s "$1" | sha256sum | cut -c1-6)"
  echo "$id"
}

hue_of() {
  case "${1,,}" in
    red) echo 0 ;; orange) echo 25 ;; yellow) echo 50 ;; green) echo 140 ;; teal) echo 180 ;;
    blue) echo 210 ;; indigo) echo 240 ;; purple) echo 270 ;; pink) echo 330 ;;
    *) [[ "$1" =~ ^[0-9]{1,3}$ ]] && (( 10#$1 <= 360 )) && echo "$((10#$1))" || die "Unknown color '$1'." ;;
  esac
}

# Where the app lives: /usr/bin/claude-desktop is a symlink into it, or a wrapper script.
app_dir() {
  local d=/usr/lib/claude-desktop
  [[ -f "$d/resources/app.asar" ]] || d="$(dirname "$(readlink -f "$(claude_bin)")")"
  echo "$d"
}

# A private copy of the app whose desktop name is the profile's, so it gets its own
# taskbar button. Only the main binary and app.asar are copied; the rest is linked.
build_app() {   # name
  local src out tmp f stamp id
  src="$(app_dir)"
  [[ -f "$src/resources/app.asar" ]] || return 1
  id="$(app_id "$1")"
  out="$ROOT/$1/app"
  stamp="$(stat -c '%s %Y' "$src/claude-desktop" "$src/resources/app.asar") $id"
  [[ -x "$out/claude-desktop" && "$(cat "$out/.stamp" 2>/dev/null)" == "$stamp" ]] && return 0
  tmp="$out.new"
  rm -rf "$tmp"
  mkdir -p "$tmp/resources" || return 1
  for f in "$src"/* "$src"/resources/*; do
    case "${f#"$src"/}" in
      claude-desktop)      cp --reflink=auto "$f" "$tmp/claude-desktop" || return 1 ;;
      resources|resources/app.asar) ;;
      *)                   ln -s "$f" "$tmp/${f#"$src"/}" || return 1 ;;
    esac
  done
  python3 -I - "$src/resources/app.asar" "$tmp/resources/app.asar" "$id" <<'PY' || return 1
import sys
src, dst, app_id = sys.argv[1:]
old = b'"desktopName": "com.anthropic.Claude.desktop"'
new = ('"desktopName": "%s.desktop"' % app_id).encode()
data = open(src, "rb").read()
if data.count(old) != 1 or len(new) > len(old):
    sys.exit("app.asar does not look as expected")
open(dst, "wb").write(data.replace(old, new.ljust(len(old))))
PY
  # If the installed command is a wrapper script (display flags), keep a copy that starts this app.
  f="$(claude_bin)"
  if [[ "$(head -c 2 "$f")" == '#!' ]] && grep -q "$src/claude-desktop" "$f"; then
    sed "s|$src/claude-desktop|$out/claude-desktop|g" "$f" > "$tmp/launch" && chmod +x "$tmp/launch" || return 1
  fi
  echo "$stamp" > "$tmp/.stamp"
  rm -rf "$out" && mv "$tmp" "$out"
}

make_icon() {   # hue out.png
  python3 -I - /usr/share/icons/hicolor/256x256/apps/claude-desktop.png "$2" "$1" <<'PY'
import sys
from PIL import Image
src, out, hue = sys.argv[1], sys.argv[2], int(sys.argv[3])
img = Image.open(src).convert("RGBA")
h, s, v = img.convert("RGB").convert("HSV").split()
shift = round((hue - 15) * 256 / 360)   # 15 = hue of Claude's orange
tinted = Image.merge("HSV", (h.point(lambda p: (p + shift) % 256), s, v)).convert("RGBA")
tinted.putalpha(img.getchannel("A"))
tinted.save(out)
PY
}

refresh_menu() {
  update-desktop-database "$APPS" >/dev/null 2>&1 || true
  kbuildsycoca6 >/dev/null 2>&1 || true
}

install_skill() {
  local src dst="$HOME/.claude/skills/takeover"
  src="$(dirname "$(readlink -f "$0")")/skills/takeover"
  [[ -d "$src" ]] || return 0   # running the installed copy
  mkdir -p "$dst"
  cp "$src/SKILL.md" "$src/digest.py" "$dst/"
}

cmd_install() {
  local name="${1:-}" hue icon id
  check_name "$name"
  hue="$(hue_of "${2:-blue}")"
  claude_bin >/dev/null
  id="$(app_id "$name")"
  mkdir -p "$ROOT/$name" "$APPS"
  [[ "$0" -ef "$SELF" ]] || cp "$0" "$SELF"
  chmod +x "$SELF"
  running "$name" || build_app "$name" || echo "Warning: no app copy; the window will group with the main Claude." >&2

  rm -f "$ROOT/$name"/icon-*.png
  icon="$ROOT/$name/icon-$hue.png"   # new file name per color, to get past icon caches
  make_icon "$hue" "$icon" || { echo "Warning: could not recolor the icon (install python-pillow)." >&2; icon=claude-desktop; }

  # No MimeType on purpose: claude:// links stay with the main app.
  cat > "$APPS/$id.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Claude ($name)
Exec="$SELF" launch $name
Icon=$icon
Categories=Utility;
StartupWMClass=$id
DESKTOP
  install_skill
  refresh_menu
  echo "Installed 'Claude ($name)'. Open it from the app launcher."
  echo "Sign in with 'Continue with email' and type the emailed code into the app."
}

cmd_launch() {
  local name="${1:-}" bin
  check_name "$name"
  [[ -d "$ROOT/$name" ]] || die "No profile '$name'."
  bin="$(claude_bin)"
  running "$name" || build_app "$name" || echo "Warning: no app copy; using the installed app." >&2   # never rebuild under a running app
  if [[ -x "$ROOT/$name/app/launch" ]]; then bin="$ROOT/$name/app/launch"
  elif [[ -x "$ROOT/$name/app/claude-desktop" ]]; then bin="$ROOT/$name/app/claude-desktop"
  fi
  exec "$bin" --user-data-dir="$(data_dir "$name")" ${2:+"$2"}
}

cmd_list() {
  local d name
  for d in "$ROOT"/*/; do
    [[ -d "$d" ]] || continue
    name="$(basename "$d")"
    if running "$name"; then echo "$name  (running)"; else echo "$name"; fi
  done
}

cmd_uninstall() {
  local name="${1:-}" flag="${2:-}"
  check_name "$name"
  [[ -z "$flag" || "$flag" == --remove-data ]] || die "Unknown option '$flag'."
  [[ -d "$ROOT/$name" ]] || die "No profile '$name'."
  ! running "$name" || die "Quit Claude ($name) first, including its tray icon."
  rm -f "$APPS/$(app_id "$name").desktop"
  rm -rf "${ROOT:?}/$name"
  refresh_menu
  if [[ "$flag" == --remove-data ]]; then
    rm -rf "$(data_dir "$name")"
    echo "Removed '$name' and its data."
  else
    echo "Removed '$name'. Its login and settings are kept."
  fi
}

case "${1:-}" in
  install)   shift; cmd_install "$@" ;;
  launch)    shift; cmd_launch "$@" ;;
  list)      cmd_list ;;
  uninstall) shift; cmd_uninstall "$@" ;;
  *)         usage ;;
esac
