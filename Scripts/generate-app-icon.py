#!/usr/bin/env python3
"""Generate CubeGuide App Icon SVG source and 1024x1024 Light/Dark/Tinted PNGs (Concept A)."""
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
SVG_PATH = ROOT / "Assets/AppIcon/CubeGuideIcon.svg"
ICONSET = ROOT / "cubeguide/Assets.xcassets/AppIcon.appiconset"

COS30 = math.sqrt(3.0) / 2.0
SIN30 = 0.5


def iso_project(x, y, z, cx, cy, unit):
    return (
        cx + (x - z) * COS30 * unit,
        cy + (x + z) * SIN30 * unit - y * unit,
    )


def build_svg():
    cx, cy, unit = 512.0, 524.0, 108.0
    pad = 0.088

    def pts_str(pts):
        return " ".join(f"{px:.2f},{py:.2f}" for px, py in pts)

    body = [
        iso_project(-1.56, 1.56, -1.56, cx, cy, unit),
        iso_project(1.56, 1.56, -1.56, cx, cy, unit),
        iso_project(1.56, -1.56, -1.56, cx, cy, unit),
        iso_project(1.56, -1.56, 1.56, cx, cy, unit),
        iso_project(-1.56, -1.56, 1.56, cx, cy, unit),
        iso_project(-1.56, 1.56, 1.56, cx, cy, unit),
    ]

    tiles = []
    for r in range(3):
        for c in range(3):
            x0, x1 = -1.5 + c + pad, -0.5 + c - pad
            z0, z1 = -1.5 + r + pad, -0.5 + r - pad
            ly0, ly1 = 1.5 - r - pad, 0.5 - r + pad
            rz0, rz1 = 1.5 - c - pad, 0.5 - c + pad

            top_fill = "#FACC15" if (r == 0 and c == 2) else "#F8FAFC"
            left_fill = "#15803D"
            right_fill = "#EA580C" if r == 0 else "#1D4ED8"

            top_pts = [
                iso_project(x0, 1.5, z0, cx, cy, unit),
                iso_project(x1, 1.5, z0, cx, cy, unit),
                iso_project(x1, 1.5, z1, cx, cy, unit),
                iso_project(x0, 1.5, z1, cx, cy, unit),
            ]
            left_pts = [
                iso_project(x0, ly0, 1.5, cx, cy, unit),
                iso_project(x1, ly0, 1.5, cx, cy, unit),
                iso_project(x1, ly1, 1.5, cx, cy, unit),
                iso_project(x0, ly1, 1.5, cx, cy, unit),
            ]
            right_pts = [
                iso_project(1.5, ly0, rz0, cx, cy, unit),
                iso_project(1.5, ly0, rz1, cx, cy, unit),
                iso_project(1.5, ly1, rz1, cx, cy, unit),
                iso_project(1.5, ly1, rz0, cx, cy, unit),
            ]
            tiles.append(f'    <polygon points="{pts_str(top_pts)}" fill="{top_fill}"/>')
            tiles.append(f'    <polygon points="{pts_str(left_pts)}" fill="{left_fill}"/>')
            tiles.append(f'    <polygon points="{pts_str(right_pts)}" fill="{right_fill}"/>')

    arc_cx, arc_cy, arc_r = 512.0, 512.0, 374.0
    a0, a1 = math.radians(178.0), math.radians(266.0)
    sx, sy = arc_cx + arc_r * math.cos(a0), arc_cy + arc_r * math.sin(a0)
    ex, ey = arc_cx + arc_r * math.cos(a1), arc_cy + arc_r * math.sin(a1)
    tx, ty = -math.sin(a1), math.cos(a1)
    nx, ny = math.cos(a1), math.sin(a1)
    tip = (ex + tx * 28.0, ey + ty * 28.0)
    b1 = (ex - tx * 22.0 + nx * 24.0, ey - ty * 22.0 + ny * 24.0)
    b2 = (ex - tx * 22.0 - nx * 24.0, ey - ty * 22.0 - ny * 24.0)
    arrow_pts = pts_str([tip, b1, b2])

    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#1E1B4B"/>
      <stop offset="0.55" stop-color="#0F172A"/>
      <stop offset="1" stop-color="#090D16"/>
    </linearGradient>
    <radialGradient id="glow" cx="50%" cy="34%" r="55%">
      <stop offset="0" stop-color="#6366F1" stop-opacity="0.36"/>
      <stop offset="1" stop-color="#6366F1" stop-opacity="0"/>
    </radialGradient>
    <filter id="drop" x="-20%" y="-20%" width="140%" height="145%">
      <feDropShadow dx="0" dy="26" stdDeviation="26" flood-color="#000000" flood-opacity="0.48"/>
    </filter>
  </defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <rect width="1024" height="1024" fill="url(#glow)"/>
  <g filter="url(#drop)">
    <polygon points="{pts_str(body)}" fill="#0E121B" stroke="#1E293B" stroke-width="14" stroke-linejoin="round"/>
{chr(10).join(tiles)}
  </g>
  <path d="M {sx:.1f} {sy:.1f} A {arc_r:.1f} {arc_r:.1f} 0 0 1 {ex:.1f} {ey:.1f}" fill="none" stroke="#A5B4FC" stroke-width="20" stroke-linecap="round" opacity="0.92"/>
  <polygon points="{arrow_pts}" fill="#A5B4FC"/>
</svg>
"""


def lerp(a, b, t):
    return int(round(a + (b - a) * t))


def render_png(variant):
    # Supersample 2x (2048 -> 1024 LANCZOS) for crisp antialiased vector edges
    size = 2048
    img = Image.new("RGBA", (size, size), (0, 0, 0, 255))
    px = img.load()

    if variant == "light":
        c0, c1, glow = (30, 27, 75), (9, 13, 22), (99, 102, 241, 0.34)
    elif variant == "dark":
        c0, c1, glow = (18, 20, 34), (5, 7, 12), (99, 102, 241, 0.24)
    else:  # tinted monochrome
        c0, c1, glow = (34, 34, 38), (12, 12, 15), (180, 180, 190, 0.20)

    # Diagonal background gradient + upper studio radial glow
    for y in range(0, size, 2):
        for x in range(0, size, 2):
            t = (x + y) / (2.0 * size)
            r = lerp(c0[0], c1[0], t)
            g = lerp(c0[1], c1[1], t)
            b = lerp(c0[2], c1[2], t)
            dx = (x - size * 0.5) / (size * 0.55)
            dy = (y - size * 0.34) / (size * 0.55)
            d = math.sqrt(dx * dx + dy * dy)
            if d < 1.0:
                a = glow[3] * (1.0 - d) * (1.0 - d)
                r = min(255, int(r + glow[0] * a))
                g = min(255, int(g + glow[1] * a))
                b = min(255, int(b + glow[2] * a))
            col = (r, g, b, 255)
            px[x, y] = col
            px[x + 1, y] = col
            px[x, y + 1] = col
            px[x + 1, y + 1] = col

    cx, cy, unit = 1024.0, 1048.0, 216.0
    pad = 0.088

    body = [
        iso_project(-1.56, 1.56, -1.56, cx, cy, unit),
        iso_project(1.56, 1.56, -1.56, cx, cy, unit),
        iso_project(1.56, -1.56, -1.56, cx, cy, unit),
        iso_project(1.56, -1.56, 1.56, cx, cy, unit),
        iso_project(-1.56, -1.56, 1.56, cx, cy, unit),
        iso_project(-1.56, 1.56, 1.56, cx, cy, unit),
    ]

    # Soft studio shadow behind cube
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow)
    sdraw.polygon([(p[0], p[1] + 56) for p in body], fill=(0, 0, 0, 140))
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=48))
    img = Image.alpha_composite(img, shadow)

    draw = ImageDraw.Draw(img)
    body_fill = (14, 18, 27, 255) if variant != "tinted" else (24, 24, 28, 255)
    body_outline = (42, 52, 74, 255) if variant != "tinted" else (90, 90, 96, 255)
    draw.polygon(body, fill=body_fill, outline=body_outline, width=10)

    for r in range(3):
        for c in range(3):
            x0, x1 = -1.5 + c + pad, -0.5 + c - pad
            z0, z1 = -1.5 + r + pad, -0.5 + r - pad
            ly0, ly1 = 1.5 - r - pad, 0.5 - r + pad
            rz0, rz1 = 1.5 - c - pad, 0.5 - c + pad

            if variant == "tinted":
                top_col = (242, 242, 246, 255)
                left_col = (168, 168, 176, 255)
                right_col = (118, 118, 126, 255)
            else:
                top_col = (250, 204, 21, 255) if (r == 0 and c == 2) else (248, 250, 252, 255)
                left_col = (21, 128, 61, 255)
                right_col = (234, 88, 12, 255) if r == 0 else (29, 78, 216, 255)

            draw.polygon([
                iso_project(x0, 1.5, z0, cx, cy, unit),
                iso_project(x1, 1.5, z0, cx, cy, unit),
                iso_project(x1, 1.5, z1, cx, cy, unit),
                iso_project(x0, 1.5, z1, cx, cy, unit),
            ], fill=top_col)
            draw.polygon([
                iso_project(x0, ly0, 1.5, cx, cy, unit),
                iso_project(x1, ly0, 1.5, cx, cy, unit),
                iso_project(x1, ly1, 1.5, cx, cy, unit),
                iso_project(x0, ly1, 1.5, cx, cy, unit),
            ], fill=left_col)
            draw.polygon([
                iso_project(1.5, ly0, rz0, cx, cy, unit),
                iso_project(1.5, ly0, rz1, cx, cy, unit),
                iso_project(1.5, ly1, rz1, cx, cy, unit),
                iso_project(1.5, ly1, rz0, cx, cy, unit),
            ], fill=right_col)

    # Precision orbital guide arc (upper-left quadrant)
    arc_color = (165, 180, 252, 238) if variant != "tinted" else (225, 225, 232, 235)
    arc_cx, arc_cy, arc_r = 1024.0, 1024.0, 748.0
    pts = []
    for step in range(49):
        deg = 178.0 + (266.0 - 178.0) * (step / 48.0)
        rad = math.radians(deg)
        pts.append((arc_cx + arc_r * math.cos(rad), arc_cy + arc_r * math.sin(rad)))
    draw.line(pts, fill=arc_color, width=38, joint="curve")
    # Rounded start cap + crisp arrowhead
    sx, sy = pts[0]
    draw.ellipse((sx - 19, sy - 19, sx + 19, sy + 19), fill=arc_color)
    hx, hy = pts[-1]
    tx, ty = pts[-4]
    ang = math.atan2(hy - ty, hx - tx)
    tip = (hx + 46 * math.cos(ang), hy + 46 * math.sin(ang))
    left_wing = (hx - 36 * math.cos(ang - 0.72), hy - 36 * math.sin(ang - 0.72))
    right_wing = (hx - 36 * math.cos(ang + 0.72), hy - 36 * math.sin(ang + 0.72))
    draw.polygon([tip, left_wing, right_wing], fill=arc_color)

    return img.convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS)


def main():
    SVG_PATH.write_text(build_svg())
    render_png("light").save(ICONSET / "AppIcon.png", format="PNG", optimize=True)
    render_png("dark").save(ICONSET / "AppIcon-Dark.png", format="PNG", optimize=True)
    render_png("tinted").save(ICONSET / "AppIcon-Tinted.png", format="PNG", optimize=True)
    print("Generated CubeGuideIcon.svg and 1024x1024 Light/Dark/Tinted PNGs.")


if __name__ == "__main__":
    main()
