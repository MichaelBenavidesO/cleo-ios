"""Dibuja el ícono de la app: el mismo pato con casco y gafas de `BrandIcon` (Sources/UI/CleoLook.swift). Necesita Pillow."""
from PIL import Image, ImageDraw

BODY = [(8, 48), [(12, 58), (24, 59), (36, 55)], [(42, 53), (46, 51), (47, 47)], [(56, 52), (66, 51), (70, 45)],
        [(73, 53), (89, 58), (87, 72)], [(84, 85), (68, 90), (48, 90)], [(24, 90), (7, 76), (8, 48)]]
WING = [(28, 67), [(36, 60), (52, 62), (61, 67)], [(56, 81), (36, 82), (28, 67)]]
BEAK = [(78, 29), [(85, 26), (95, 30), (96, 35)], [(95, 41), (86, 43), (78, 41)], [(80, 37), (80, 33), (78, 29)]]
HELMET = [(35, 40), [(31, 20), (43, 6), (60, 6)], [(74, 6), (84, 14), (86, 25)], [(76, 23), (66, 24), (59, 27)],
          [(58, 35), (56, 43), (50, 48)], [(43, 49), (37, 46), (35, 40)]]
STRIPE = [(41, 16), [(50, 10), (66, 10), (80, 13)], [(82, 15), (83, 17), (84, 19)], [(68, 15), (50, 16), (37, 23)], [(38, 20), (39, 18), (41, 16)]]
STRAP = [(35, 31), [(44, 29), (54, 28), (64, 28)], [(65, 31), (65, 33), (64, 36)], [(54, 35), (44, 36), (35, 39)], [(34, 36), (34, 34), (35, 31)]]
N = 4096
Q = N / 100 * 0.76


def at(p):
    return (p[0] - 52) * Q + N / 2, (p[1] - 48) * Q + N / 2


def outline(shape):
    out = [shape[0]]
    for a, b, c in shape[1:]:
        s = out[-1]
        for i in range(1, 61):
            t = i / 60
            u = 1 - t
            out.append(tuple(u**3 * s[k] + 3 * u * u * t * a[k] + 3 * u * t * t * b[k] + t**3 * c[k] for k in (0, 1)))
    return [at(p) for p in out]


image = Image.new("RGB", (N, N), "#2B6B55")
draw = ImageDraw.Draw(image)


def disk(x, y, r, color, tall=None):
    cx, cy = at((x, y))
    tall = tall or r
    draw.ellipse([cx - r * Q, cy - tall * Q, cx + r * Q, cy + tall * Q], fill=color)


draw.polygon(outline(BEAK), fill="#F2812E")
draw.polygon(outline(BODY), fill="#FFD23F")
disk(61, 34, 21, "#FFD23F")
draw.polygon(outline(WING), fill="#F0B429")
draw.polygon(outline(HELMET), fill="#D8432A")
draw.polygon(outline(STRIPE), fill="#F2F0E6")
draw.polygon(outline(STRAP), fill="#5A3823")
disk(71, 32, 13, "#5A3823", 11)
disk(71, 32, 10, "#A5DDEA", 8)
disk(73, 32.5, 3.6, "#10211B")
disk(66, 28.5, 2.2, "#FFFFFF", 1.7)
image.resize((1024, 1024), Image.LANCZOS).save("Sources/Resources/Assets.xcassets/AppIcon.appiconset/icon.png")
