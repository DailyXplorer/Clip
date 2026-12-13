#!/bin/sh
# Captures the real menu, Liquid Glass and shadow included, in light and dark
# mode: the list, the search field and the settings. It builds a Debug copy of
# Clip under its own bundle id and name, with sample history, so the installed
# Clip and its history are never touched. The copy has no permissions, so its
# menu also shows the permission banners.
#
# Nothing shows on screen: the copy has no menu bar icon, opens its menu behind
# the desktop picture without taking the keyboard, and the script captures
# the menu's window there. The glass is captured over nothing behind
# it. MENU_BAR=1 also captures the copy's icon in the menu bar (menubar.png),
# where it then shows for a few seconds. The terminal needs the Screen
# Recording permission.
#
# Usage: [MENU_BAR=1] scripts/capture-menu.sh [output folder]   (default: build/capture/png)
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-"$ROOT/build/capture/png"}
NAME=ClipCapture
ID=com.example.ClipCapture
DERIVED="$ROOT/build/capture"
APP="$DERIVED/Build/Products/Debug/$NAME.app"
DATA="$HOME/Library/Application Support/$ID"

cd "$ROOT"
xcodegen generate --quiet
# Stops on a failed build: the app left by an earlier build would give captures
# of code that no longer exists.
mkdir -p "$DERIVED"
LOG="$DERIVED/build.log"
if ! xcodebuild -quiet -project Clip.xcodeproj -scheme Clip -configuration Debug -derivedDataPath "$DERIVED" \
  -destination 'platform=macOS,arch=arm64' \
  CLIP_BUNDLE_ID="$ID" CLIP_PRODUCT_NAME="$NAME" CODE_SIGN_IDENTITY=- build > "$LOG" 2>&1; then
  grep -v CoreSimulator "$LOG"
  echo "Build failed"
  exit 1
fi
test -d "$APP"

pkill -x "$NAME" 2>/dev/null || true
trap 'pkill -x "$NAME" 2>/dev/null || true; rm -rf "$DATA"' EXIT

# Sample history in the format History reads: a version 1 index and, for the
# image, its data folder. Every item comes from an app installed on any Mac.
rm -rf "$DATA"
python3 -I - "$DATA" <<'PY'
import json, struct, sys, uuid, zlib
from pathlib import Path

data = Path(sys.argv[1])
image_id = str(uuid.uuid4()).upper()
folder = data / "data" / image_id
folder.mkdir(parents=True)

def png(width, height):
    # A diagonal gradient, so the thumbnail reads as an image.
    rows = b"".join(
        b"\x00" + b"".join(bytes((40 + x * 180 // width, 90 + y * 120 // height, 220, 255)) for x in range(width))
        for y in range(height)
    )
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")

(folder / "0_0_public.png").write_bytes(png(240, 120))

def item(content, app, age):
    return {"id": str(uuid.uuid4()).upper(), "content": content, "sourceApp": app, "copiedAt": 787_000_000 - age}

items = [
    item({"text": {"_0": "Meeting moved to Thursday, 10:30 in the small room"}}, "com.apple.mail", 10),
    item({"text": {"_0": "#4F46E5"}}, "com.apple.Safari", 20),
    {**item({"data": {"primaryType": "public.png", "digest": "capture"}}, "com.apple.Preview", 30), "id": image_id},
    item({"files": {"_0": ["file:///System/Library/CoreServices/Finder.app/", "file:///Applications/Safari.app/"]}}, "com.apple.finder", 40),
    item({"text": {"_0": "   "}}, "com.apple.TextEdit", 45),
    item({"text": {"_0": "git switch -c rebrand/astryx"}}, "com.apple.Terminal", 50),
    item({"text": {"_0": "https://github.com/phosphor-icons/core"}}, "com.apple.Safari", 60),
    item({"text": {"_0": "Copied from an app that is no longer installed"}}, "com.example.gone", 70),
]
(data / "history.json").write_text(json.dumps({"version": 1, "items": items}))
PY

# Captures the running copy's menu into $1. Capturing the menu's window takes
# its child window, the shadow, with it. The window is found by process id: its
# owner name is the display name "Clip", like the installed app's.
capture_menu() {
  id=$(swift -e '
import CoreGraphics
import Foundation
let pid = Int(CommandLine.arguments[1]) ?? -1
let windows = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
  .filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid && ($0[kCGWindowIsOnscreen as String] as? Bool) == true }
  .compactMap { info -> (id: Int, area: CGFloat)? in
    guard let id = info[kCGWindowNumber as String] as? Int,
          let bounds = info[kCGWindowBounds as String] as? NSDictionary,
          let frame = CGRect(dictionaryRepresentation: bounds), frame.height > 60 else { return nil }
    return (id, frame.width * frame.height)
  }
// The menu and its shadow, the larger: the menu is the other one.
guard windows.count == 2, let menu = windows.min(by: { $0.area < $1.area }) else { exit(1) }
print(menu.id)
' "$(pgrep -n -x "$NAME")") || return 1
  screencapture -x -o -l "$id" "$1"
}

mkdir -p "$OUT"
for mode in light dark; do
  for state in list search settings; do
    case $state in
      list) extra="" ;;
      search) extra="--query git" ;;
      settings) extra="--show-settings" ;;
    esac
    # -g: launched in the background, so the app in front stays in front.
    # shellcheck disable=SC2086
    open -g -n "$APP" --args --appearance "$mode" --open-menu $extra
    sleep 3
    if ! capture_menu "$OUT/menu-$mode-$state.png"; then echo "No menu for $mode/$state"; exit 1; fi
    # The next copy must not start before this one is gone: its windows would be read instead.
    pkill -x "$NAME"
    while pgrep -x "$NAME" > /dev/null; do sleep 0.2; done
  done
done

# The menu bar icon, on request since it shows: the copy writes where it is,
# and the capture takes that rectangle of the screen, menu bar included.
if [ "${MENU_BAR:-0}" = 1 ]; then
  FRAME="$DERIVED/status-item-frame.txt"
  rm -f "$FRAME"
  open -g -n "$APP" --args --status-item-frame "$FRAME"
  sleep 3
  if [ ! -s "$FRAME" ]; then echo "No menu bar icon"; exit 1; fi
  screencapture -x -R "$(cat "$FRAME")" "$OUT/menubar.png"
fi
echo "Captures in $OUT"
