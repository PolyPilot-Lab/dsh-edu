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

APP_DIR = Path(__file__).resolve().parent.parent
DEFAULT_OUT_DIR = APP_DIR / "assets" / "fonts"
DEFAULT_PP_DIR = APP_DIR.parent.parent / "PolyPilot"
PP_FONTS_REL = Path("ui/desktop/src/components/learning-mode/fonts")

VALID_SFNT_MAGICS = (b"\x00\x01\x00\x00", b"OTTO")
EXPECTED_OUTPUTS = (
    ("LxgwWenKai-Medium-Subset.ttf", 500),
    ("Caveat-Medium.ttf", 500),
    ("Caveat-Bold.ttf", 700),
)


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _verify_ttf(path: Path, expected_weight: int) -> dict[str, object]:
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


def _convert_static_woff2(src: Path, dst: Path) -> None:
    from fontTools.ttLib import TTFont

    with TTFont(src, recalcTimestamp=False) as font:
        font.flavor = None
        if "fvar" in font:
            from fontTools.varLib import instancer

            font = instancer.instantiateVariableFont(font, {"wght": 500}, static=True)
        font.save(dst)


def _convert_caveat_instance(src: Path, dst: Path, weight: int) -> None:
    from fontTools.ttLib import TTFont
    from fontTools.varLib import instancer

    with TTFont(src, recalcTimestamp=False) as font:
        font.flavor = None
        if "fvar" in font:
            font = instancer.instantiateVariableFont(font, {"wght": weight}, static=True)
        if "OS/2" in font:
            font["OS/2"].usWeightClass = weight
            if weight >= 700:
                # Clear REGULAR (bit 6) and set BOLD (bit 5) for static Bold weight selection.
                font["OS/2"].fsSelection = (font["OS/2"].fsSelection & ~0x40) | 0x20
        if "head" in font and weight >= 700:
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
        _convert_static_woff2(wenkai_src, out_dir / "LxgwWenKai-Medium-Subset.ttf")
        _convert_caveat_instance(caveat_src, out_dir / "Caveat-Medium.ttf", weight=500)
        _convert_caveat_instance(caveat_src, out_dir / "Caveat-Bold.ttf", weight=700)

    for filename, expected_weight in EXPECTED_OUTPUTS:
        info = _verify_ttf(out_dir / filename, expected_weight)
        _print_report(info)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
