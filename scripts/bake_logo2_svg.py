#!/usr/bin/env python3
"""Bake the composed layered logo2.icon vector paths into a single unified monochrome SVG."""

import json
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "app" / "Assets" / "logo2.icon"
OUT_SVG = ROOT / "app" / "Resources" / "BrandMarks" / "logo2-mark.svg"

SVG_NS = {"svg": "http://www.w3.org/2000/svg"}


def parse_svg_path_and_viewbox(svg_path: Path) -> tuple[float, float, list[str]]:
    tree = ET.parse(svg_path)
    root = tree.getroot()
    vb = root.attrib.get("viewBox", "0 0 100 100").split()
    width = float(vb[2])
    height = float(vb[3])
    paths = []
    for elem in root.findall(".//svg:path", SVG_NS):
        d = elem.attrib.get("d", "").strip()
        if d:
            paths.append(d)
    if not paths:
        for elem in root.iter():
            if elem.tag.endswith("path") and elem.attrib.get("d"):
                paths.append(elem.attrib["d"].strip())
    return width, height, paths


def main() -> None:
    icon_spec = json.loads((ICON_DIR / "icon.json").read_text(encoding="utf-8"))
    fg_group = icon_spec["groups"][0]
    layers = [layer for layer in fg_group["layers"] if not layer.get("hidden", False)]

    seal_layer = next(l for l in layers if l["image-name"] == "SVG image.svg")
    quote_layer = next(l for l in layers if l["image-name"] == "Image 9.svg")

    seal_w, seal_h, seal_paths = parse_svg_path_and_viewbox(ICON_DIR / "Assets" / seal_layer["image-name"])
    quote_w, quote_h, quote_paths = parse_svg_path_and_viewbox(ICON_DIR / "Assets" / quote_layer["image-name"])

    seal_scale = float(seal_layer["position"]["scale"])
    seal_tx, seal_ty = [float(v) for v in seal_layer["position"].get("translation-in-points", [0, 0])]
    quote_scale = float(quote_layer["position"]["scale"])
    quote_tx, quote_ty = [float(v) for v in quote_layer["position"].get("translation-in-points", [0, 0])]

    canvas_w = seal_w * seal_scale
    canvas_h = seal_h * seal_scale

    seal_dx = seal_tx
    seal_dy = seal_ty
    quote_dx = (canvas_w - quote_w * quote_scale) * 0.5 + quote_tx
    quote_dy = (canvas_h - quote_h * quote_scale) * 0.5 + quote_ty

    path_lines = []
    for d in seal_paths:
        path_lines.append(
            f'    <path d="{d}" transform="translate({seal_dx:.4f} {seal_dy:.4f}) scale({seal_scale:.6g})"/>'
        )
    for d in quote_paths:
        path_lines.append(
            f'    <path d="{d}" transform="translate({quote_dx:.4f} {quote_dy:.4f}) scale({quote_scale:.6g})"/>'
        )

    svg_text = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {canvas_w:.3f} {canvas_h:.3f}">\n'
        '  <!-- Baked verbatim from app/Assets/logo2.icon foreground layers (no backdrop) -->\n'
        '  <g fill="currentColor" fill-rule="evenodd">\n'
        + "\n".join(path_lines)
        + "\n  </g>\n</svg>\n"
    )

    OUT_SVG.parent.mkdir(parents=True, exist_ok=True)
    OUT_SVG.write_text(svg_text, encoding="utf-8")
    print(f"Baked {OUT_SVG} ({canvas_w:.3f}x{canvas_h:.3f})")


if __name__ == "__main__":
    main()
