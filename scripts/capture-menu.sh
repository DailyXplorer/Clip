#!/bin/sh
# Captures the real menu, Liquid Glass included, in light and dark mode: the
# list, the search field and the settings. Also captures the icon in the menu
# bar, which follows the menu bar's own appearance, not the app's. It builds a Debug copy of Clip under
# its own bundle id and name, with sample history, so the installed Clip and
# its history are never touched. The copy has no permissions, so its menu
# also shows both permission banners.
#
# The glass takes its tone from what is behind it: check the captures on a
# light and a dark desktop. The terminal needs the Screen Recording permission.
#
# Usage: scripts/capture-menu.sh [output folder]   (default: build/capture/png)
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
xcodebuild -quiet -project Clip.xcodeproj -scheme Clip -configuration Debug -derivedDataPath "$DERIVED" \
  -destination 'platform=macOS,arch=arm64' \
  CLIP_BUNDLE_ID="$ID" CLIP_PRODUCT_NAME="$NAME" CODE_SIGN_IDENTITY=- build 2>&1 | grep -v CoreSimulator || true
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
    item({"text": {"_0": "git switch -c rebrand/astryx"}}, "com.apple.Terminal", 50),
    item({"text": {"_0": "https://github.com/phosphor-icons/core"}}, "com.apple.Safari", 60),
    item({"text": {"_0": "Copied from an app that is no longer installed"}}, "com.example.gone", 70),
]
(data / "history.json").write_text(json.dumps({"version": 1, "items": items}))
PY

# The menu window of the running copy, by process id: its windows carry the
# display name "Clip", like the installed app's.
window_id() {
  swift -e '
import CoreGraphics
let pid = Int(CommandLine.arguments[1]) ?? -1
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
// Only the menu is taller than the menu bar.
let menu = windows.first {
  ($0[kCGWindowOwnerPID as String] as? Int) == pid
    && (($0[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0) > 60
}
print(menu?[kCGWindowNumber as String] as? Int ?? 0)
' "$(pgrep -x "$NAME" | head -1)"
}

mkdir -p "$OUT"
for mode in light dark; do
  for state in list search settings; do
    case $state in
      list) extra="" ;;
      search) extra="--query git" ;;
      settings) extra="--show-settings" ;;
    esac
    # -g: launched in the background, so the app in front keeps the focus.
    # shellcheck disable=SC2086
    open -g -n "$APP" --args --appearance "$mode" --open-menu $extra
    sleep 3
    id=$(window_id)
    if [ "$id" = 0 ]; then echo "No menu window for $mode/$state"; exit 1; fi
    screencapture -x -l "$id" "$OUT/menu-$mode-$state.png"
    pkill -x "$NAME"
    sleep 0.5
  done
done

# The menu bar icon: the copy writes where it is, and the capture takes that
# rectangle of the screen, menu bar included.
FRAME="$DERIVED/status-item-frame.txt"
rm -f "$FRAME"
open -g -n "$APP" --args --status-item-frame "$FRAME"
sleep 3
if [ ! -s "$FRAME" ]; then echo "No menu bar icon"; exit 1; fi
screencapture -x -R "$(cat "$FRAME")" "$OUT/menubar.png"
echo "Captures in $OUT"
