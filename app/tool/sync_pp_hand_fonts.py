#!/usr/bin/env python3
"""Syncs PolyPilot's SIL OFL 1.1 whiteboard handwriting fonts into Flutter TTF assets.

Flutter's Skia/Impeller text engine does not support `.woff2` on all platforms
(Android/iOS/macOS/Linux/Windows require `.ttf` or `.otf`), and static weight
instances ensure crisp Medium/Bold selection across Android OEM ROMs and tests.

This script converts the upstream SIL OFL 1.1 `.woff2` subsets into deterministic
static TrueType (`.ttf`) assets under `app/assets/fonts/`:

  - `lxgw-wenkai-medium-subset.woff2` -> `LxgwWenKai-Medium-Subset.ttf` (w500)
  - `caveat-subset.woff2` -> `Caveat-Medium.ttf` (w500), `Caveat-Bold.ttf` (w700)

Usage:
  python3 app/tool/sync_pp_hand_fonts.py --pp-dir ../PolyPilot
  python3 app/tool/sync_pp_hand_fonts.py --fonts-dir /path/to/woff2/dir
  python3 app/tool/sync_pp_hand_fonts.py --verify-only

Requires `fonttools` and `brotli` (for WOFF2 decompression). Both fonts remain
licensed under SIL OFL 1.1 (see `THIRD_PARTY_NOTICES.md` and
`app/lib/ui/settings/font_licenses.dart`).
"""

from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import sys
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from fontTools.ttLib import TTFont

APP_DIR = Path(__file__).resolve().parent.parent
DEFAULT_OUT_DIR = APP_DIR / "assets" / "fonts"
DEFAULT_PP_DIR = APP_DIR.parent.parent / "PolyPilot"
PP_FONTS_REL = Path("ui/desktop/src/components/learning-mode/fonts")

VALID_SFNT_MAGICS = (b"\x00\x01\x00\x00", b"OTTO")
EXPECTED_OUTPUTS = (
    ("LxgwWenKai-Medium-Subset.ttf", "Edu Hand CN", 500),
    ("Caveat-Medium.ttf", "Caveat", 500),
    ("Caveat-Bold.ttf", "Caveat", 700),
)
RESERVED_NAMES = "with Reserved Font Name '霞鹜', '霞鶩', '落霞孤鹜', '落霞孤鶩' and 'LXGW'."


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _face_names(font: TTFont, family: str, weight: int) -> dict[int, str]:
    style = {500: "Medium", 700: "Bold"}[weight]
    postscript = f"{family.replace(' ', '')}-{style}"
    # Legacy family/style pairs only support regular, italic, bold and bold italic.
    # IDs 16/17 expose the actual family and weight to modern font selectors.
    return {
        1: f"{family} Medium" if weight == 500 else family,
        2: "Regular" if weight == 500 else "Bold",
        3: f"{postscript};{font['name'].getDebugName(5)}",
        4: f"{family} {style}",
        6: postscript,
        16: family,
        17: style,
    }


def _name_instance(font: TTFont, family: str, weight: int) -> None:
    # Replace all localized identities, preserving the copyright and reserved
    # font name declaration in ID 0. The asset path is not the font family.
    names = font["name"]
    for name_id in (1, 2, 3, 4, 6, 16, 17, 18, 20, 21, 22, 25):
        names.removeNames(nameID=name_id)
    for name_id, value in _face_names(font, family, weight).items():
        names.setName(value, name_id, 3, 1, 0x409)


def _verify_ttf(path: Path, family: str, expected_weight: int) -> dict[str, object]:
    if not path.is_file():
        raise FileNotFoundError(f"Expected output font missing: {path}")
    data = path.read_bytes()
    if not data:
        raise ValueError(f"Generated font is empty: {path}")
    magic = data[:4]
    if magic not in VALID_SFNT_MAGICS:
        raise ValueError(f"Invalid SFNT magic {magic.hex()} in {path}")

    from fontTools.ttLib import TTFont

    with TTFont(path, lazy=True) as font:
        if "fvar" in font:
            raise ValueError(f"Font must be a static instance (found fvar table): {path}")
        weight = int(font["OS/2"].usWeightClass) if "OS/2" in font else None
        if weight != expected_weight:
            raise ValueError(
                f"Unexpected OS/2 usWeightClass in {path}: got {weight}, expected {expected_weight}"
            )
        names = font["name"]
        for name_id, expected in _face_names(font, family, expected_weight).items():
            values = {n.toUnicode() for n in names.names if n.nameID == name_id}
            if values != {expected}:
                raise ValueError(f"Invalid name ID {name_id} in {path}: {values!r}")
        copyright_notice = names.getDebugName(0) or ""
        if not copyright_notice or (family == "Edu Hand CN" and RESERVED_NAMES not in copyright_notice):
            raise ValueError(f"Missing copyright or reserved name declaration in {path}")
        glyphs = len(font.getGlyphOrder())
        codepoints = len(font.getBestCmap() or {})

    return {
        "name": path.name,
        "bytes": len(data),
        "magic": magic.hex(),
        "weight": weight,
        "glyphs": glyphs,
        "codepoints": codepoints,
        "sha256": _sha256(path),
    }


def _convert_static_woff2(src: Path, dst: Path, family: str, weight: int) -> None:
    from fontTools.ttLib import TTFont

    with TTFont(src, recalcTimestamp=False) as font:
        font.flavor = None
        if "fvar" in font:
            from fontTools.varLib import instancer

            font = instancer.instantiateVariableFont(font, {"wght": weight}, static=True)
            font["OS/2"].usWeightClass = weight
        _name_instance(font, family, weight)
        if weight >= 700:
            # Clear REGULAR (bit 6) and set BOLD (bit 5) for static Bold weight selection.
            font["OS/2"].fsSelection = (font["OS/2"].fsSelection & ~0x40) | 0x20
            font["head"].macStyle |= 0x1
        font.save(dst)


def _print_report(info: dict[str, object]) -> None:
    print(
        f"{info['name']}: {info['bytes']} B, magic={info['magic']}, "
        f"weight={info['weight']}, glyphs={info['glyphs']}, "
        f"codepoints={info['codepoints']}, sha256={info['sha256']}"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Convert PolyPilot SIL OFL 1.1 handwriting WOFF2 fonts into Flutter static TTFs."
    )
    parser.add_argument(
        "--pp-dir",
        type=Path,
        default=DEFAULT_PP_DIR,
        help="Path to the sibling PolyPilot repository (default: ../PolyPilot).",
    )
    parser.add_argument(
        "--fonts-dir",
        type=Path,
        default=None,
        help="Optional direct path to the directory containing the source .woff2 files.",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=DEFAULT_OUT_DIR,
        help="Destination directory for generated .ttf assets (default: app/assets/fonts).",
    )
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="Verify existing generated .ttf files without reading source .woff2 files.",
    )
    args = parser.parse_args(argv)

    out_dir = args.out_dir.resolve()
    if not args.verify_only:
        fonts_dir = (
            args.fonts_dir.resolve()
            if args.fonts_dir is not None
            else (args.pp_dir.resolve() / PP_FONTS_REL)
        )
        wenkai_src = fonts_dir / "lxgw-wenkai-medium-subset.woff2"
        caveat_src = fonts_dir / "caveat-subset.woff2"
        for src in (wenkai_src, caveat_src):
            if not src.is_file():
                print(f"Missing source WOFF2 font: {src}", file=sys.stderr)
                return 1

        out_dir.mkdir(parents=True, exist_ok=True)
        for filename, family, weight in EXPECTED_OUTPUTS:
            src = wenkai_src if family == "Edu Hand CN" else caveat_src
            _convert_static_woff2(src, out_dir / filename, family, weight)

    for filename, family, expected_weight in EXPECTED_OUTPUTS:
        info = _verify_ttf(out_dir / filename, family, expected_weight)
        _print_report(info)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
