#!/usr/bin/env python3
"""Generate the custom SF Symbols used by the status bar media menus.

The floppy disk and cassette glyphs have no SF Symbol of their own, so this
script draws them as custom symbol templates (`.symbolset`) whose stroke
weight and size match the system symbols next to them, such as `opticaldisc`.

Each symbol is defined once as a set of shapes. The script emits the
Ultralight-M, Regular-M and Black-M variants from that one definition with
different stroke widths, so every variant has the same path structure and
Xcode can interpolate the other weights and scales.

The layout follows the template the SF Symbols app ships (`badge.svg`):
a 3300 x 2200 artboard, the medium-scale baseline at y = 1126, and glyph
coordinates in units of a 100 pt symbol, measured from the baseline with y
pointing down.

Usage:
    python3 scripts/make_status_symbols.py [--preview DIR]

`--preview DIR` also writes plain SVGs of the Regular variant, for viewing.
"""

import argparse
import math
import os

ASSETS = os.path.join(os.path.dirname(__file__), "..", "Bubilator88", "Resources",
                      "Assets.xcassets")

# Stroke width of each template variant, in 100 pt units. Regular matches the
# measured stroke of `opticaldisc`, `square` and `rectangle` (about 8).
WEIGHTS = {"Ultralight": 2.6, "Regular": 8.3, "Black": 14.8}
# Left margin of each variant on the template artboard (badge.svg columns).
ORIGIN_X = {"Ultralight": 511.392, "Regular": 1399.21, "Black": 2877.74}
BASELINE_M = 1126.0
# Side bearing between each margin and the glyph, as the system symbols have
# (measured: `square` and `rectangle` 12, `opticaldisc` about 10).
SIDE_BEARING = 12.0

# Body extent shared with the system `square` and `rectangle` symbols:
# 79 above the baseline, 10 below.
TOP = -79.0
BOTTOM = 10.0


def fmt(v):
  return f"{v:.3f}".rstrip("0").rstrip(".")


def line_intersection(p1, d1, p2, d2):
  """Intersection of the lines p1 + t*d1 and p2 + s*d2."""
  cross = d1[0] * d2[1] - d1[1] * d2[0]
  t = ((p2[0] - p1[0]) * d2[1] - (p2[1] - p1[1]) * d2[0]) / cross
  return (p1[0] + t * d1[0], p1[1] + t * d1[1])


def inset_polygon(points, d):
  """Moves every edge of a clockwise (y-down) convex polygon inward by d."""
  n = len(points)
  lines = []
  for i in range(n):
    a, b = points[i], points[(i + 1) % n]
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = math.hypot(dx, dy)
    # Clockwise in y-down coordinates: the inside is to the right of travel.
    nx, ny = -dy / length, dx / length
    lines.append(((a[0] + nx * d, a[1] + ny * d), (dx, dy)))
  out = []
  for i in range(n):
    p_prev, d_prev = lines[i - 1]
    p_cur, d_cur = lines[i]
    out.append(line_intersection(p_prev, d_prev, p_cur, d_cur))
  return out


def rounded_polygon(points, radii):
  """A closed path through `points` with each corner rounded by its radius."""
  n = len(points)
  cmds = []
  for i in range(n):
    prev, cur, nxt = points[i - 1], points[i], points[(i + 1) % n]
    r = max(radii[i], 0.5)
    v1 = (prev[0] - cur[0], prev[1] - cur[1])
    v2 = (nxt[0] - cur[0], nxt[1] - cur[1])
    l1, l2 = math.hypot(*v1), math.hypot(*v2)
    u1 = (v1[0] / l1, v1[1] / l1)
    u2 = (v2[0] / l2, v2[1] / l2)
    angle = math.acos(max(-1.0, min(1.0, u1[0] * u2[0] + u1[1] * u2[1])))
    tangent = r / math.tan(angle / 2)
    start = (cur[0] + u1[0] * tangent, cur[1] + u1[1] * tangent)
    end = (cur[0] + u2[0] * tangent, cur[1] + u2[1] * tangent)
    cmds.append(("M" if i == 0 else "L") + f"{fmt(start[0])} {fmt(start[1])}")
    # Always emit the arc (a sharp corner gets a tiny one) so every variant
    # has the same commands.
    sweep = 1 if (v1[0] * v2[1] - v1[1] * v2[0]) < 0 else 0
    cmds.append(f"A{fmt(r)} {fmt(r)} 0 0 {sweep} {fmt(end[0])} {fmt(end[1])}")
  return "".join(cmds) + "Z"


def rect_points(x0, y0, x1, y1):
  """Clockwise (y-down) corners of a rectangle."""
  return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def ring(points, radii, stroke):
  """An outline of the polygon `stroke` thick: outer contour and a reversed hole."""
  outer = rounded_polygon(points, radii)
  inner_pts = inset_polygon(points, stroke)
  inner_radii = [max(r - stroke, 0.5) for r in radii]
  hole = rounded_polygon(list(reversed(inner_pts)), list(reversed(inner_radii)))
  return outer + hole


def circle(cx, cy, r):
  return (f"M{fmt(cx - r)} {fmt(cy)}A{fmt(r)} {fmt(r)} 0 1 1 {fmt(cx + r)} {fmt(cy)}"
          f"A{fmt(r)} {fmt(r)} 0 1 1 {fmt(cx - r)} {fmt(cy)}Z")


def floppy(stroke):
  """A 3.5-inch disk: a square body with a clipped top-right corner, a shutter
  and a hub. Returns (path, width)."""
  w = 89.0
  chamfer = 20.0
  body = [(0, TOP), (w - chamfer, TOP), (w, TOP + chamfer), (w, BOTTOM), (0, BOTTOM)]
  path = ring(body, [14, 4, 4, 14, 14], stroke)
  # Shutter: a solid block hanging from the top edge.
  inner_top = TOP + stroke
  shutter_h = 21.0 + stroke * 0.5
  path += rounded_polygon(rect_points(18, inner_top - 1, 62, inner_top + shutter_h),
                          [0, 0, 3, 3])
  # Hub: a solid circle in the lower half.
  # Capped so the heaviest weights keep a gap between the hub and the body.
  path += circle(w / 2, -20, 10.0 + min(stroke, WEIGHTS["Regular"]) * 0.35)
  return path, w


def cassette(stroke):
  """A compact cassette: the shell, a tape window with two reels and the
  trapezoid head opening along the bottom. Returns (path, width)."""
  w = 112.0
  path = ring(rect_points(0, TOP, w, BOTTOM), [14, 14, 14, 14], stroke)
  # Inner details stop thickening past Regular, or the window closes up.
  detail = min(stroke, WEIGHTS["Regular"]) * 0.8
  # Tape window.
  path += ring(rect_points(22, -58, w - 22, -27), [8, 8, 8, 8], detail)
  # Reels.
  path += circle(40, -42.5, 4.0 + detail * 0.3)
  path += circle(w - 40, -42.5, 4.0 + detail * 0.3)
  # Head opening: a trapezoid that sits on the bottom edge.
  trap = [(30, -12), (w - 30, -12), (w - 22, BOTTOM - 1), (22, BOTTOM - 1)]
  path += ring(trap, [3, 3, 0, 0], detail)
  return path, w


SYMBOLS = {"FloppyDiskSymbol": floppy, "CassetteSymbol": cassette}


def template(make):
  guides = []
  groups = []
  for weight in ("Ultralight", "Regular", "Black"):
    path, width = make(WEIGHTS[weight])
    x = ORIGIN_X[weight]
    for side, gx in (("left", x), ("right", x + width + 2 * SIDE_BEARING)):
      guides.append(
        f'  <line id="{side}-margin-{weight}-M" style="fill:none;stroke:#00AEEF;'
        f'stroke-width:0.5;opacity:1.0;" x1="{fmt(gx)}" x2="{fmt(gx)}" '
        f'y1="1030.79" y2="1150.12"/>')
    groups.append(
      f'  <g id="{weight}-M" transform="matrix(1 0 0 1 {fmt(x + SIDE_BEARING)} {fmt(BASELINE_M)})">\n'
      f'   <path class="monochrome-0 multicolor-0:tintColor hierarchical-0:primary" '
      f'd="{path}"/>\n  </g>')
  return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<!-- Generated by scripts/make_status_symbols.py; edit the script, not this file. -->
<svg version="1.1" xmlns="http://www.w3.org/2000/svg" width="3300" height="2200">
 <!--template writer version: "101"-->
 <style>.monochrome-0 {{fill:#000000}}
.multicolor-0:tintColor {{fill:#000000}}
.hierarchical-0:primary {{fill:#000000}}
</style>
 <g id="Notes">
  <rect height="2200" id="artboard" style="fill:white;opacity:1" width="3300" x="0" y="0"/>
 </g>
 <g id="Guides">
  <line id="Baseline-S" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="696" y2="696"/>
  <line id="Capline-S" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="625.541" y2="625.541"/>
  <line id="Baseline-M" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1126" y2="1126"/>
  <line id="Capline-M" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1055.54" y2="1055.54"/>
  <line id="Baseline-L" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1556" y2="1556"/>
  <line id="Capline-L" style="fill:none;stroke:#27AAE1;opacity:1;stroke-width:0.5;" x1="263" x2="3036" y1="1485.54" y2="1485.54"/>
{chr(10).join(guides)}
 </g>
 <g id="Symbols">
{chr(10).join(groups)}
 </g>
</svg>
"""


def preview(make):
  path, width = make(WEIGHTS["Regular"])
  return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{fmt(width + 20)}" height="110" '
          f'viewBox="-10 -90 {fmt(width + 20)} 110"><path fill-rule="nonzero" d="{path}"/></svg>\n')


def main():
  parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
  parser.add_argument("--preview", help="also write Regular-variant SVGs here")
  args = parser.parse_args()
  for name, make in SYMBOLS.items():
    folder = os.path.join(ASSETS, f"{name}.symbolset")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, f"{name}.svg"), "w") as f:
      f.write(template(make))
    with open(os.path.join(folder, "Contents.json"), "w") as f:
      f.write('{\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  },\n'
              '  "symbols" : [\n    {\n'
              f'      "filename" : "{name}.svg",\n'
              '      "idiom" : "universal"\n    }\n  ]\n}\n')
    if args.preview:
      with open(os.path.join(args.preview, f"{name}.svg"), "w") as f:
        f.write(preview(make))
    print(f"wrote {folder}")


if __name__ == "__main__":
  main()
