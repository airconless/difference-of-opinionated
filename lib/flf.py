#!/usr/bin/env python3
"""Minimal pure-Python FIGlet (.flf) font parser & renderer (stdlib only)."""

from functools import lru_cache
from pathlib import Path


@lru_cache(maxsize=64)
def load_flf(path_str: str) -> tuple[int, str, dict[str, list[str]]]:
    lines = Path(path_str).read_text(encoding="latin-1", errors="replace").splitlines()
    if not lines or not lines[0].startswith("flf2a"):
        raise ValueError(f"Not a valid flf2a font: {path_str}")

    header = lines[0]
    hardblank = header[5]
    parts = header[6:].strip().split()
    height = int(parts[0])
    comment_lines = int(parts[4])

    idx = 1 + comment_lines
    glyphs: dict[str, list[str]] = {}

    # Standard printable ASCII 32..126
    for code in range(32, 127):
        if idx + height > len(lines):
            break
        raw_rows = lines[idx:idx + height]
        idx += height
        cleaned = []
        for r_i, row in enumerate(raw_rows):
            if row:
                endchar = row[-1]
                row = row[:-1]
                if r_i == height - 1 and row.endswith(endchar):
                    row = row[:-1]
            cleaned.append(row)
        glyphs[chr(code)] = cleaned

    return height, hardblank, glyphs


def _kern_amount(left_rows: list[str], right_rows: list[str]) -> int:
    """Compute maximum horizontal overlap (kerning) without colliding non-space chars."""
    if not left_rows or not right_rows:
        return 0
    min_gap = 999
    for lrow, rrow in zip(left_rows, right_rows):
        l_trail = len(lrow) - len(lrow.rstrip(" "))
        r_lead = len(rrow) - len(rrow.lstrip(" "))
        min_gap = min(min_gap, l_trail + r_lead)
    return max(0, min_gap) if min_gap < 999 else 0


def render_flf(text: str, font_path: Path) -> str:
    height, hardblank, glyphs = load_flf(str(font_path))
    fallback = glyphs.get(" ", [""] * height)
    rows = [""] * height

    for ch in text:
        g = glyphs.get(ch, glyphs.get(ch.upper(), fallback))
        if not rows[0] and all(r == "" for r in rows):
            rows = list(g)
            continue
        kern = _kern_amount(rows, g)
        if kern > 0:
            new_rows = []
            for lrow, rrow in zip(rows, g):
                if kern <= len(lrow) and lrow[-kern:].strip() == "":
                    new_rows.append(lrow[:-kern] + rrow)
                else:
                    l_trim = len(lrow) - len(lrow.rstrip(" "))
                    r_trim = kern - l_trim
                    base = lrow[:-l_trim] if l_trim > 0 else lrow
                    rest = rrow[r_trim:] if r_trim > 0 else rrow
                    new_rows.append(base + rest)
            rows = new_rows
        else:
            rows = [l + r for l, r in zip(rows, g)]

    out = [r.replace(hardblank, " ").rstrip() for r in rows]
    while out and not out[0].strip():
        out.pop(0)
    while out and not out[-1].strip():
        out.pop()
    return "\n".join(out) if out else text
