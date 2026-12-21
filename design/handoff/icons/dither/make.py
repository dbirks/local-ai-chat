import numpy as np
from PIL import Image, ImageDraw
import sys, os

N = 64          # pixel grid
SCALE = 16      # 64 * 16 = 1024 px output
OUT = sys.argv[1] if len(sys.argv) > 1 else "out"
os.makedirs(OUT, exist_ok=True)

def bayer(n):
    m = np.array([[0, 2], [3, 1]])
    while m.shape[0] < n:
        k = m.shape[0]
        m = np.block([[4 * m + 0, 4 * m + 2], [4 * m + 3, 4 * m + 1]])
    return (m + 0.5) / (n * n)

B = np.tile(bayer(8), (N // 8, N // 8))
yy, xx = np.mgrid[0:N, 0:N].astype(float) + 0.5

WARM = ["#1B120B", "#3A2414", "#7A4A1E", "#D9822B", "#F2C14E", "#FBE7A1"]

def hexrgb(h):
    h = h.lstrip("#"); return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))

def quantize(f, pal):
    f = np.clip(f, 0, 1)
    k = len(pal) - 1
    lv = f * k
    base = np.floor(lv)
    frac = lv - base
    idx = np.clip(base + (frac > B), 0, k).astype(int)
    cols = np.array([hexrgb(c) for c in pal], dtype=np.uint8)
    img = cols[idx]
    return Image.fromarray(img, "RGB").resize((N * SCALE, N * SCALE), Image.NEAREST)

def mask(draw_fn):
    im = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(im)
    draw_fn(d)
    return np.array(im) > 127

def radial(cx, cy, r):
    return np.clip(1 - np.hypot(xx - cx, yy - cy) / r, 0, 1)

def bubble(d, x0, y0, x1, y1, r, tail, fill=255):
    d.rounded_rectangle([x0, y0, x1, y1], radius=r, fill=fill)
    d.polygon(tail, fill=fill)

def vgrad(top, bottom, y0=0, y1=N):
    t = np.clip((yy - y0) / (y1 - y0), 0, 1)
    return top + (bottom - top) * t

icons = {}

# A · Porch lantern
f = 0.04 + 0.78 * radial(32, 30, 36) ** 1.4
f[mask(lambda d: d.rectangle([31, 5, 32, 12], fill=255))] = 0.22
f[mask(lambda d: d.polygon([(21, 19), (32, 11), (43, 19)], fill=255))] = 0.2
f[mask(lambda d: d.rectangle([23, 19, 41, 41], fill=255))] = 0.2
f[mask(lambda d: d.rectangle([25, 21, 39, 39], fill=255))] = 1.0
inner = mask(lambda d: d.rectangle([25, 21, 39, 39], fill=255))
f[inner] = np.minimum(1.0, 0.82 + 0.25 * radial(32, 30, 10)[inner])
f[mask(lambda d: bubble(d, 27, 24, 37, 32, 3, [(29, 31), (29, 35), (33, 31)]))] = 0.2
f[mask(lambda d: d.rectangle([21, 41, 43, 44], fill=255))] = 0.2
icons["a-lantern"] = quantize(f, WARM)

# B · Lit window
f = vgrad(0.14, 0.34, 0, 64)
wall = mask(lambda d: d.rectangle([10, 24, 54, 64], fill=255))
f[wall] = 0.22
roof = mask(lambda d: d.polygon([(5, 26), (32, 6), (59, 26)], fill=255))
f[roof] = 0.0
glow = radial(32, 38, 24)
f[wall] = np.clip(0.22 + 0.42 * glow[wall] ** 1.2, 0, 1)
win = mask(lambda d: bubble(d, 19, 30, 45, 47, 6, [(23, 46), (21, 54), (31, 46)]))
f[win] = 0.86 + 0.14 * radial(32, 38, 14)[win]
f[mask(lambda d: (d.rectangle([31, 30, 32, 47], fill=255), d.rectangle([19, 38, 45, 39], fill=255)))] = 0.3
f[yy > 58] = np.minimum(f[yy > 58], 0.12)
icons["b-window"] = quantize(f, WARM)

# C · Harvest moon
f = vgrad(0.12, 0.72, 0, 54)
moon = radial(41, 22, 15)
f = np.maximum(f, np.where(moon > 0, 0.85 + 0.15 * moon, 0))
f = np.maximum(f, 0.25 * radial(41, 22, 26))
sil = mask(lambda d: (
    d.polygon([(5, 46), (18, 35), (31, 46)], fill=255), d.rectangle([7, 46, 29, 64], fill=255),
    d.rectangle([22, 37, 25, 43], fill=255),
    d.polygon([(32, 53), (43, 45), (54, 53)], fill=255), d.rectangle([34, 53, 52, 64], fill=255),
    d.rectangle([0, 59, 63, 63], fill=255)))
f[sil] = 0.0
f[mask(lambda d: (d.rectangle([12, 50, 15, 53], fill=255), d.rectangle([21, 50, 24, 53], fill=255), d.rectangle([41, 56, 44, 58], fill=255)))] = 0.9
f[mask(lambda d: bubble(d, 6, 22, 19, 30, 3, [(10, 29), (12, 34), (15, 29)]))] = 0.98
f[mask(lambda d: [d.rectangle([x, 25, x + 1, 26], fill=255) for x in (9, 12, 15)])] = 0.25
icons["c-moon"] = quantize(f, WARM)

# D · Bubble sun at the horizon
f = vgrad(0.3, 0.78, 0, 44)
sun = mask(lambda d: bubble(d, 15, 14, 49, 40, 12, [(20, 38), (17, 46), (28, 38)]))
f[sun] = 1.0
for y0 in (30, 34, 37):
    band = (yy >= y0) & (yy < y0 + 1.5) & sun
    f[band] = 0.72
ground = yy >= 44
f[ground] = vgrad(0.2, 0.05, 44, 64)[ground]
for y0, w in ((47, 16), (51, 11), (55, 7), (59, 4)):
    f[(yy >= y0) & (yy < y0 + 1) & (abs(xx - 32) < w)] = 0.7
icons["d-sunset"] = quantize(f, WARM)

# E · 1-bit homestead
TWO = ["#1B120B", "#F2C14E"]
f = np.ones((N, N))
shadow = mask(lambda d: (d.rectangle([21, 35, 45, 55], fill=255), d.polygon([(17, 36), (33, 22), (49, 36)], fill=255),
                         bubble(d, 37, 11, 61, 27, 5, [(41, 26), (39, 32), (46, 26)])))
f[shadow] = 0.5
f[mask(lambda d: d.rectangle([8, 53, 56, 54], fill=255))] = 0.0
f[(yy > 55) & (yy < 60) & (xx > 10) & (xx < 54)] = 0.5
f[mask(lambda d: (d.rectangle([18, 32, 42, 52], fill=255), d.polygon([(14, 33), (30, 19), (46, 33)], fill=255)))] = 0.0
f[mask(lambda d: (d.rectangle([27, 42, 32, 52], fill=255), d.rectangle([21, 36, 25, 40], fill=255), d.rectangle([35, 36, 39, 40], fill=255)))] = 1.0
f[mask(lambda d: bubble(d, 34, 8, 58, 24, 5, [(38, 23), (36, 29), (43, 23)]))] = 0.0
f[mask(lambda d: d.rounded_rectangle([36, 10, 56, 22], radius=3, fill=255))] = 1.0
f[mask(lambda d: [d.rectangle([x, 15, x + 2, 17], fill=255) for x in (40, 45, 50)])] = 0.0
icons["e-onebit"] = quantize(f, TWO)

# F · Candle in a bubble of light
f = 0.03 + 0.8 * radial(32, 24, 32) ** 1.6
halo = mask(lambda d: bubble(d, 13, 6, 51, 40, 12, [(19, 38), (15, 48), (27, 38)]))
halo_in = mask(lambda d: bubble(d, 15, 8, 49, 38, 10, [(21, 37), (17, 44), (26, 37)]))
f[halo & ~halo_in] = 0.78
f[mask(lambda d: d.rectangle([26, 31, 38, 55], fill=255))] = 0.9
f[mask(lambda d: d.rectangle([26, 31, 28, 55], fill=255))] = 0.72
f[mask(lambda d: d.rectangle([31, 26, 32, 31], fill=255))] = 0.1
flame = mask(lambda d: d.ellipse([28, 13, 36, 28], fill=255))
f[flame] = 0.82
f[mask(lambda d: d.ellipse([30, 18, 34, 27], fill=255))] = 1.0
f[mask(lambda d: d.ellipse([20, 54, 44, 59], fill=255))] = 0.3
icons["f-candle"] = quantize(f, WARM)

# G · Fields at dusk
f = vgrad(0.42, 0.8, 0, 40)
f[mask(lambda d: bubble(d, 9, 9, 33, 22, 5, [(14, 21), (12, 27), (20, 21)]))] = 1.0
hill = lambda base, amp, ph: base + amp * np.sin(xx / 64 * 2 * np.pi * 1.1 + ph)
f[yy > hill(38, 3, 0.4)] = 0.55
f[yy > hill(45, 4, 2.2)] = 0.38
house_y = hill(45, 4, 2.2)[0, 44]
hy = int(house_y)
f[mask(lambda d: (d.rectangle([40, hy - 6, 48, hy], fill=255), d.polygon([(38, hy - 6), (44, hy - 11), (50, hy - 6)], fill=255)))] = 0.08
f[mask(lambda d: d.rectangle([43, hy - 4, 45, hy - 2], fill=255))] = 0.95
f[yy > hill(53, 3, 4.0)] = 0.22
f[yy > hill(59, 2, 1.0)] = 0.1
icons["g-fields"] = quantize(f, WARM)

for name, im in icons.items():
    im.save(os.path.join(OUT, f"{name}.png"))

# contact sheet for checking
sheet = Image.new("RGB", (7 * 260 + 20, 280), (22, 23, 26))
for i, (name, im) in enumerate(icons.items()):
    sheet.paste(im.resize((240, 240), Image.NEAREST), (20 + i * 260, 20))
sheet.save(os.path.join(OUT, "sheet.png"))
print("ok", list(icons))
