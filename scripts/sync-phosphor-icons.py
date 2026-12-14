#!/usr/bin/env python3
"""Vendors the Phosphor icons Clip uses and generates their Swift mapping.

One manifest drives both outputs, so an icon the code names always has its
asset: Clip/Assets.xcassets (compiled into the app bundle) and
Clip/Theme/PhosphorIcons.swift.

Astryx draws a theme icon from the main bundle's asset catalog, so every
Astryx built-in name is remapped here too. No SF Symbol is left for a
component to fall back on.

Phosphor Icons are MIT licensed (github.com/phosphor-icons/core).

Usage: python3 scripts/sync-phosphor-icons.py   (needs network access)
"""
import json
import shutil
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Clip" / "Assets.xcassets"
SWIFT_OUT = ROOT / "Clip" / "Theme" / "PhosphorIcons.swift"

# Pinned so a rerun gives the same drawings.
PHOSPHOR_REF = "v2.0.8"
RAW_URL = "https://raw.githubusercontent.com/phosphor-icons/core/{ref}/assets/{weight}/{file}.svg"

# Astryx's shared icon names (AST-082 FR17) -> (Phosphor icon, weight).
# Status icons are filled, as Astryx's own defaults are.
ASTRYX_BUILT_INS = {
    "close": ("x", "regular"),
    "chevronDown": ("caret-down", "regular"),
    "chevronLeft": ("caret-left", "regular"),
    "chevronRight": ("caret-right", "regular"),
    "chevronsLeft": ("caret-double-left", "regular"),
    "chevronsRight": ("caret-double-right", "regular"),
    "check": ("check", "regular"),
    "success": ("check-circle", "fill"),
    "error": ("warning-circle", "fill"),
    "warning": ("warning", "fill"),
    "info": ("info", "fill"),
    "calendar": ("calendar-blank", "regular"),
    "clock": ("clock", "regular"),
    "externalLink": ("arrow-square-out", "regular"),
    "menu": ("list", "regular"),
    "moreHorizontal": ("dots-three", "regular"),
    "search": ("magnifying-glass", "regular"),
    "upload": ("upload-simple", "regular"),
    "arrowUp": ("arrow-up", "regular"),
    "arrowDown": ("arrow-down", "regular"),
    "arrowsUpDown": ("arrows-down-up", "regular"),
    "funnel": ("funnel", "regular"),
    "eyeSlash": ("eye-slash", "regular"),
    "viewColumns": ("columns", "regular"),
    "copy": ("copy", "regular"),
    "checkDouble": ("checks", "regular"),
    "wrench": ("wrench", "regular"),
    "stop": ("stop", "fill"),
    "microphone": ("microphone", "regular"),
    "drag": ("dots-six-vertical", "regular"),
}

# Clip's own icons: Swift constant -> (Phosphor icon, weight). Each is
# registered in the theme as "ph:<constant>".
APP_ICONS = {
    # The menu bar item. It stands in until the new logo exists.
    "clipboard": ("clipboard", "regular"),
    "gear": ("gear-six", "regular"),
    "trash": ("trash", "regular"),
    "power": ("power", "regular"),
    # One icon per kind of copy, so every row has its icon in the same column.
    "text": ("text-align-left", "regular"),
    "link": ("link-simple", "regular"),
    "file": ("file", "regular"),
    "files": ("files", "regular"),
    "image": ("image", "regular"),
    # Copied data that is neither text, files nor an image.
    "data": ("cube", "regular"),
    # The source app of a copy is unknown or no longer installed.
    "appWindow": ("app-window", "regular"),
    "minus": ("minus", "regular"),
    "plus": ("plus", "regular"),
    "history": ("clock-counter-clockwise", "regular"),
    "launch": ("rocket-launch", "regular"),
}


def asset_name(icon: str, weight: str) -> str:
    return f"ph-{icon}" if weight == "regular" else f"ph-{icon}-{weight}"


def fetch_svg(icon: str, weight: str) -> str:
    file = icon if weight == "regular" else f"{icon}-{weight}"
    url = RAW_URL.format(ref=PHOSPHOR_REF, weight=weight, file=file)
    request = urllib.request.Request(url, headers={"User-Agent": "icon-sync"})
    with urllib.request.urlopen(request, timeout=30) as response:
        svg = response.read().decode("utf-8")
    # The asset compiler has no CSS context for currentColor. The images are
    # templates, so only their shape matters and the theme colors them.
    return svg.replace("currentColor", "#000000")


def write_catalog(assets: dict) -> None:
    # Only the Phosphor image sets are replaced: the app icon will live in the
    # same catalog once the logo exists.
    CATALOG.mkdir(parents=True, exist_ok=True)
    for stale in CATALOG.glob("ph-*.imageset"):
        shutil.rmtree(stale)
    # The previous layout kept the icons in a Phosphor folder, by bare name.
    shutil.rmtree(CATALOG / "Phosphor", ignore_errors=True)
    (CATALOG / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
    )
    for name, (icon, weight) in sorted(assets.items()):
        imageset = CATALOG / f"{name}.imageset"
        imageset.mkdir()
        (imageset / f"{name}.svg").write_text(fetch_svg(icon, weight))
        contents = {
            "images": [{"filename": f"{name}.svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {
                # Vector at every size, colored by the foreground style.
                "preserves-vector-representation": True,
                "template-rendering-intent": "template",
            },
        }
        (imageset / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def write_swift() -> None:
    lines = [
        "// Generated by scripts/sync-phosphor-icons.py. Do not edit: change the",
        "// manifest in that script and run it again.",
        "",
        "import Astryx",
        "",
        "/// Phosphor Icons for every icon Clip draws, as assets of the app bundle's",
        "/// catalog. The theme carries this map, so Astryx components that draw an icon",
        "/// of their own (a banner status, a field's clear button) use Phosphor too.",
        "enum PhosphorIcons {",
        "    static let themeIcons: [String: IconImage] = [",
    ]
    for name, (icon, weight) in ASTRYX_BUILT_INS.items():
        lines.append(f'        "{name}": .assetName("{asset_name(icon, weight)}"),')
    for constant, (icon, weight) in APP_ICONS.items():
        lines.append(f'        "ph:{constant}": .assetName("{asset_name(icon, weight)}"),')
    lines += ["    ]", "", "    /// Catalog asset names, for AppKit callers such as the menu bar item.", "    enum Asset {"]
    for constant, (icon, weight) in APP_ICONS.items():
        lines.append(f'        static let {constant} = "{asset_name(icon, weight)}"')
    lines += ["    }", "}", "", "extension IconName {"]
    for constant in APP_ICONS:
        lines.append(f'    static let {constant}: IconName = "ph:{constant}"')
    lines += ["}", ""]
    SWIFT_OUT.parent.mkdir(parents=True, exist_ok=True)
    SWIFT_OUT.write_text("\n".join(lines))


def main() -> None:
    assets = {}
    for icon, weight in list(ASTRYX_BUILT_INS.values()) + list(APP_ICONS.values()):
        assets[asset_name(icon, weight)] = (icon, weight)
    write_catalog(assets)
    write_swift()
    print(f"{len(assets)} Phosphor icons ({PHOSPHOR_REF}) -> {CATALOG.relative_to(ROOT)}")
    print(f"mapping -> {SWIFT_OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
