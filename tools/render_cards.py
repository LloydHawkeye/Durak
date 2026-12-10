"""Convertit les cartes SVG en PNG de largeur fixe, avec resvg (pip install resvg-py).

    python tools/render_cards.py <dossier svg> <dossier png> [largeur]

Les faces viennent de « Vector Playing Cards » (domaine public, Byron Knoll,
https://github.com/notpeter/Vector-Playing-Cards) ; le dos (tools/cards/back.svg)
est propre au projet. Les rangs des coins sont du texte en Arial : resvg utilise
les polices du système (le moteur SVG de Godot, lui, n'affiche pas le texte).
"""
import re
import sys
from pathlib import Path

import resvg_py


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 1
    src, dst = Path(sys.argv[1]), Path(sys.argv[2])
    width = int(sys.argv[3]) if len(sys.argv) > 3 else 240
    dst.mkdir(parents=True, exist_ok=True)
    count = 0
    for f in sorted(src.glob("*.svg")):
        text = f.read_text(encoding="utf-8")
        # Les tailles en « pt » sont refusées par resvg : on retire l'unité (le viewBox ne change pas).
        text = re.sub(r'(width|height)="([0-9.]+)pt"', r'\1="\2"', text)
        png = resvg_py.svg_to_bytes(svg_string=text, width=width)
        (dst / (f.stem + ".png")).write_bytes(bytes(png))
        count += 1
    print(f"{count} cartes converties en {width} px de large dans {dst}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
