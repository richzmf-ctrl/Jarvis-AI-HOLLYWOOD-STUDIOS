"""Draws the ZMF Hollywood Studios app icon (original artwork): gold film-reel ring, cyan J.A.R.V.I.S. AI core glow,
'ZMF' monogram. Output: 1024x1024 opaque PNG for the iOS asset catalog."""
import math, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageChops

S = 4096
out = sys.argv[1] if len(sys.argv) > 1 else "AppIcon-1024.png"
cx = cy = S / 2

# Background: deep navy radial gradient.
bg = Image.new("RGB", (S, S))
px = bg.load()
small = Image.new("RGB", (256, 256))
sp = small.load()
for y in range(256):
    for x in range(256):
        d = math.hypot(x - 128, y - 118) / 181
        t = min(1, d)
        sp[x, y] = (int(18 + (4 - 18) * t), int(32 + (8 - 32) * t), int(70 + (20 - 70) * t))
bg = small.resize((S, S), Image.BICUBIC)

def glow(layer, radius):
    return layer.filter(ImageFilter.GaussianBlur(radius))

# Cyan AI-core glow + circuit hexagon.
core = Image.new("RGB", (S, S), (0, 0, 0))
d = ImageDraw.Draw(core)
d.ellipse([cx - 1250, cy - 1250, cx + 1250, cy + 1250], fill=(0, 120, 170))
bg = ImageChops.add(bg, glow(core, 520))
hexl = Image.new("RGB", (S, S), (0, 0, 0))
d = ImageDraw.Draw(hexl)
for r, w in [(1180, 26), (1020, 12)]:
    pts = [(cx + r * math.cos(math.radians(60 * k + 30)), cy + r * math.sin(math.radians(60 * k + 30))) for k in range(6)]
    d.line(pts + [pts[0]], fill=(90, 230, 255), width=w, joint="curve")
for k in range(6):   # circuit traces from the hexagon corners inward
    a = math.radians(60 * k + 30)
    p0 = (cx + 1020 * math.cos(a), cy + 1020 * math.sin(a)); p1 = (cx + 860 * math.cos(a), cy + 860 * math.sin(a))
    d.line([p0, p1], fill=(90, 230, 255), width=12)
    d.ellipse([p1[0] - 34, p1[1] - 34, p1[0] + 34, p1[1] + 34], fill=(150, 245, 255))
bg = ImageChops.add(bg, glow(hexl, 40)); bg = ImageChops.add(bg, hexl)

# Gold film-reel ring with sprocket windows.
ring = Image.new("L", (S, S), 0)
d = ImageDraw.Draw(ring)
R1, R2 = 1840, 1480
d.ellipse([cx - R1, cy - R1, cx + R1, cy + R1], fill=255)
d.ellipse([cx - R2, cy - R2, cx + R2, cy + R2], fill=0)
for k in range(12):
    a = math.radians(30 * k)
    mx, my = cx + (R1 + R2) / 2 * math.cos(a), cy + (R1 + R2) / 2 * math.sin(a)
    w, h = 120, 190
    box = Image.new("L", (S, S), 0); bd = ImageDraw.Draw(box)
    bd.rounded_rectangle([mx - w / 2, my - h / 2, mx + w / 2, my + h / 2], radius=34, fill=255)
    box = box.rotate(-math.degrees(a) + 90, center=(mx, my))
    ring = ImageChops.subtract(ring, box)
gold = Image.new("RGB", (S, S))
gsmall = Image.new("RGB", (256, 256)); gp = gsmall.load()
for y in range(256):
    for x in range(256):
        t = (x + y) / 510
        s = 0.5 + 0.5 * math.sin(t * math.pi * 3)
        gp[x, y] = (int(176 + 70 * s), int(128 + 70 * s), int(40 + 50 * s))
gold = gsmall.resize((S, S), Image.BICUBIC)
shadow = Image.new("RGB", (S, S), (0, 0, 0))
bg = Image.composite(shadow, bg, glow(ring, 60).point(lambda v: int(v * 0.6)))
bg = Image.composite(gold, bg, ring)

# Monogram.
font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf", 1080)
txt = Image.new("L", (S, S), 0); td = ImageDraw.Draw(txt)
bb = td.textbbox((0, 0), "ZMF", font=font)
tw, th = bb[2] - bb[0], bb[3] - bb[1]
td.text((cx - tw / 2 - bb[0], cy - th / 2 - bb[1] - 80), "ZMF", font=font, fill=255)
bg = Image.composite(shadow, bg, glow(txt, 50))
bg = Image.composite(gold, bg, txt)
small_font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 230)
sub = Image.new("L", (S, S), 0); sd = ImageDraw.Draw(sub)
label = "S T U D I O S"
bb = sd.textbbox((0, 0), label, font=small_font)
sd.text((cx - (bb[2] - bb[0]) / 2 - bb[0], cy + 560), label, font=small_font, fill=255)
bg = Image.composite(Image.new("RGB", (S, S), (150, 240, 255)), bg, sub)

bg.resize((1024, 1024), Image.LANCZOS).convert("RGB").save(out, optimize=True)
print("wrote", out)
