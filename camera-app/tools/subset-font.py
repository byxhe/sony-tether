#!/usr/bin/env python3
"""Cut Noto Sans KR down to the characters the camera screen uses (Ko.java + a few symbols), Regular weight,
static TrueType, no layout tables, line metrics of the camera's Droid Sans (ascent 1900 / descent 500 per 2048).

    python3 tools/subset-font.py path/to/NotoSansKR-VF.ttf

Source: https://github.com/notofonts/noto-cjk  Sans/Variable/TTF/Subset/NotoSansKR-VF.ttf (OFL 1.1)."""
import pathlib, re, sys
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer
from fontTools import subset

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "fonts" / "TetherKR-Regular.ttf"
SYMBOLS = "●○·±…▼"

text = (ROOT / "src/com/sonytether/cam/Ko.java").read_text(encoding="utf-8")
chars = set("".join(re.findall(r'"((?:[^"\\]|\\.)*)"', text))) | set(SYMBOLS) | {chr(c) for c in range(0x20, 0x7f)}
chars |= {chr(c) for c in range(0xAC00, 0xD7A4)}   # every Hangul syllable: Wi-Fi names (SSIDs) can be Korean

font = TTFont(sys.argv[1])
font = instancer.instantiateVariableFont(font, {"wght": 400})
opts = subset.Options()
opts.layout_features = []
opts.name_IDs = ["*"]
opts.notdef_outline = True
opts.drop_tables += ["GSUB", "GPOS", "GDEF", "BASE", "STAT", "DSIG"]
s = subset.Subsetter(opts)
s.populate(unicodes=[ord(c) for c in chars])
s.subset(font)

upm = font["head"].unitsPerEm
ascent, descent = round(1900 * upm / 2048), -round(500 * upm / 2048)
font["hhea"].ascent, font["hhea"].descent, font["hhea"].lineGap = ascent, descent, 0
os2 = font["OS/2"]
os2.sTypoAscender, os2.sTypoDescender, os2.sTypoLineGap = ascent, descent, 0
os2.usWinAscent, os2.usWinDescent = ascent, -descent
for rec in font["name"].names:                      # a modified OFL font must not keep the reserved name
    if rec.nameID in (1, 4, 6, 16):
        rec.string = {6: "TetherKR-Regular"}.get(rec.nameID, "Tether KR")
OUT.parent.mkdir(parents=True, exist_ok=True)
font.save(OUT)
cmap = font.getBestCmap()
missing = [c for c in chars if ord(c) not in cmap and c.strip()]
print("%s: %d bytes, %d chars, missing %r" % (OUT.name, OUT.stat().st_size, len(chars), missing))
