#!/usr/bin/env python3
"""Builds the static font files Clip ships from the upstream variable fonts.

Why derive instead of shipping the variable fonts as they are:
- Astryx resolves a theme font with Font.custom(family).weight(...), which
  cannot set a variation axis. Hubot Sans defaults to wdth=75 (condensed) and
  wght=200, Libre Franklin to wght=100, so the upstream files would draw the
  wrong face inside every Astryx component. Static instances make the family
  name alone resolve to the right width, and each weight to a real face.
- The word space is widened in the file, so every text gets it, including
  the labels Astryx components draw themselves.

Same recipe as the sibling apps, so the type reads the same across them.

Both fonts are under the SIL OFL 1.1. Hubot Sans reserves the name "Hubot",
so the derived families carry their own names, as the license requires for a
modified version. Copyright and license name records are kept.

Usage: python3 scripts/build-fonts.py   (needs fonttools)
"""
from pathlib import Path

from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "FontSources"
# Inside the Clip target's sources, so XcodeGen copies them into the bundle.
OUTPUT = ROOT / "Clip" / "Fonts"

# The weights Astryx's type tokens ask for: body 400, label 500, headings 600, bold 700.
WEIGHTS = {"Regular": 400, "Medium": 500, "SemiBold": 600, "Bold": 700}

FAMILIES = [
    {
        # Body text: Hubot Sans, slightly wider than its normal width (100).
        "source": "HubotSans-Variable.ttf",
        "family": "Clip Text",
        "axes": {"wdth": 108},
        # Word space in font units (1000 per em).
        "space": 250,
    },
    {
        # Titles: Libre Franklin. Its 220-unit space reads cramped in short
        # semibold titles, so words get more air.
        "source": "LibreFranklin-Variable.ttf",
        "family": "Clip Display",
        "axes": {},
        "space": 300,
    },
]

SPACE_CODEPOINTS = (0x0020, 0x00A0)


def set_names(font: TTFont, family: str, style: str) -> None:
    name = font["name"]
    postscript = f"{family.replace(' ', '')}-{style}"
    # Regular and Bold link in the legacy four-style family; the other weights
    # get a legacy family of their own and the typographic family in 16/17.
    linked = style in ("Regular", "Bold")
    records = {
        1: family if linked else f"{family} {style}",
        2: style if linked else "Regular",
        3: f"{postscript};derived",
        # The Regular face answers to the bare family name, which is how
        # Astryx checks that a theme font is installed (NSFont(name:)).
        4: family if style == "Regular" else f"{family} {style}",
        6: postscript,
        16: family,
        17: style,
    }
    # Drop names tied to the upstream variable font (variation prefix, WWS).
    name.names = [n for n in name.names if n.nameID not in (21, 22, 25) and n.nameID < 256]
    for name_id, value in records.items():
        name.setName(value, name_id, 3, 1, 0x409)
        name.setName(value, name_id, 1, 0, 0)


def build_family(spec: dict) -> None:
    for style, weight in WEIGHTS.items():
        variable = TTFont(SOURCES / spec["source"])
        font = instantiateVariableFont(variable, {"wght": weight, **spec["axes"]})
        if "STAT" in font:
            del font["STAT"]

        cmap = font.getBestCmap()
        hmtx = font["hmtx"]
        for codepoint in SPACE_CODEPOINTS:
            glyph = cmap.get(codepoint)
            if glyph:
                hmtx[glyph] = (spec["space"], hmtx[glyph][1])

        os2 = font["OS/2"]
        os2.usWeightClass = weight
        bold = style == "Bold"
        # fsSelection: bit 5 bold, bit 6 regular; keep USE_TYPO_METRICS (bit 7).
        os2.fsSelection = (os2.fsSelection & 0x80) | (0x20 if bold else 0x40)
        font["head"].macStyle = 0x01 if bold else 0x00

        set_names(font, spec["family"], style)
        target = OUTPUT / f"{spec['family'].replace(' ', '')}-{style}.ttf"
        font.save(target)
        print(f"{target.relative_to(ROOT)}  wght={weight} space={spec['space']}")


def main() -> None:
    OUTPUT.mkdir(parents=True, exist_ok=True)
    # Every .ttf in the output folder is generated.
    for stale in OUTPUT.glob("*.ttf"):
        stale.unlink()
    for spec in FAMILIES:
        build_family(spec)


if __name__ == "__main__":
    main()
