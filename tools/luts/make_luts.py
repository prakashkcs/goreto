"""Generate Goreto's camera color looks (dev tool, run once after editing a look).

Each look is a pure function rgb -> rgb on 0..1 values (sRGB-encoded, as the
camera delivers them). From that one function this writes:

  assets/luts/<id>.png          512x512 tiled LUT (8x8 tiles of 64x64; tile = blue,
                                x = red, y = green) sampled by shaders/camera_fx.frag
  backend/assets/luts/<id>.cube 33^3 .cube for ffmpeg lut3d on the server
  assets/luts/thumbs/<id>.jpg   filter-strip thumbnail (synthetic scene, no photos)
  lib/camera_fx/lut_presets.g.dart  ids, names and a least-squares 4x5 color matrix
                                    (preview fallback where shader filters can't run)

Run:  python tools/luts/make_luts.py
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))


# ── building blocks ─────────────────────────────────────────────────────────
def pchip(xs, ys):
    """Monotone cubic curve through control points (Fritsch-Carlson)."""
    xs, ys = np.asarray(xs, float), np.asarray(ys, float)
    h = np.diff(xs)
    d = np.diff(ys) / h
    m = np.zeros_like(ys)
    m[1:-1] = np.where(d[:-1] * d[1:] > 0, 2 / (1 / np.where(d[:-1] == 0, 1e-9, d[:-1]) + 1 / np.where(d[1:] == 0, 1e-9, d[1:])), 0)
    m[0], m[-1] = d[0], d[-1]

    def f(x):
        x = np.clip(x, xs[0], xs[-1])
        i = np.clip(np.searchsorted(xs, x) - 1, 0, len(h) - 1)
        t = (x - xs[i]) / h[i]
        t2, t3 = t * t, t * t * t
        return ((2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h[i] * m[i]
                + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h[i] * m[i + 1])
    return f


def luma(c):
    return c[..., 0] * 0.299 + c[..., 1] * 0.587 + c[..., 2] * 0.114


def curve(c, pts, ch=None):
    f = pchip(*zip(*pts))
    out = c.copy()
    for k in ([0, 1, 2] if ch is None else [ch]):
        out[..., k] = f(c[..., k])
    return out


def saturate(c, s):
    y = luma(c)[..., None]
    return y + (c - y) * s


def vibrance(c, v):
    mx, mn = c.max(-1, keepdims=True), c.min(-1, keepdims=True)
    sat = mx - mn
    y = luma(c)[..., None]
    return y + (c - y) * (1 + v * (1 - sat))


def balance(c, r=1.0, g=1.0, b=1.0):
    return c * np.array([r, g, b])


def split_tone(c, shadow, highlight, amount=0.15):
    y = luma(c)[..., None]
    sh = np.clip(1 - y * 2, 0, 1) ** 1.5
    hi = np.clip(y * 2 - 1, 0, 1) ** 1.5
    return c + (np.array(shadow) - 0.5) * sh * amount * 2 + (np.array(highlight) - 0.5) * hi * amount * 2


def fade(c, lift=0.05, roll=0.97):
    return lift + c * (roll - lift)


def mono(c, wr=0.35, wg=0.5, wb=0.15):
    y = c[..., 0] * wr + c[..., 1] * wg + c[..., 2] * wb
    return np.repeat(y[..., None], 3, -1)


S_SOFT = [(0, 0), (0.25, 0.23), (0.5, 0.5), (0.75, 0.77), (1, 1)]
S_MED = [(0, 0), (0.25, 0.21), (0.5, 0.5), (0.75, 0.79), (1, 1)]
S_STRONG = [(0, 0), (0.25, 0.18), (0.5, 0.5), (0.75, 0.83), (1, 1)]


# ── the looks ───────────────────────────────────────────────────────────────
def natural(c):
    c = curve(c, S_SOFT)
    c = vibrance(c, 0.18)
    return balance(c, 1.015, 1.0, 0.985)


def glow(c):
    c = curve(c, [(0, 0.05), (0.3, 0.34), (0.6, 0.66), (0.85, 0.89), (1, 0.97)])
    c = split_tone(c, (0.5, 0.48, 0.55), (0.62, 0.5, 0.46), 0.12)
    c = vibrance(c, 0.1)
    return balance(c, 1.03, 1.0, 0.97)


def peach(c):
    c = curve(c, [(0, 0.03), (0.5, 0.53), (1, 0.98)])
    c = balance(c, 1.05, 0.985, 0.95)
    c = split_tone(c, (0.48, 0.5, 0.55), (0.66, 0.52, 0.42), 0.14)
    return saturate(c, 0.95)


def golden(c):
    c = curve(c, S_MED)
    c = balance(c, 1.07, 1.01, 0.86)
    c = split_tone(c, (0.5, 0.47, 0.42), (0.68, 0.56, 0.3), 0.14)
    return vibrance(c, 0.12)


def teal_orange(c):
    c = curve(c, S_MED)
    c = split_tone(c, (0.3, 0.55, 0.62), (0.7, 0.52, 0.34), 0.2)
    c = vibrance(c, 0.15)
    return saturate(c, 1.05)


def moody(c):
    c = curve(c, [(0, 0.04), (0.25, 0.17), (0.5, 0.43), (0.8, 0.78), (1, 0.92)])
    c = saturate(c, 0.72)
    c = split_tone(c, (0.4, 0.5, 0.6), (0.55, 0.52, 0.47), 0.14)
    return balance(c, 0.98, 1.0, 1.02)


def film(c):
    c = curve(c, [(0, 0.06), (0.25, 0.27), (0.5, 0.52), (0.75, 0.76), (1, 0.95)])
    c[..., 1] = c[..., 1] * 0.97 + c[..., 2] * 0.03        # greens lean cyan
    c = split_tone(c, (0.45, 0.52, 0.56), (0.6, 0.53, 0.44), 0.13)
    c = saturate(c, 0.9)
    return balance(c, 1.025, 1.0, 0.97)


def vintage(c):
    c = fade(c, 0.09, 0.94)
    c = curve(c, [(0, 0), (0.5, 0.52), (1, 1)])
    c = split_tone(c, (0.56, 0.45, 0.55), (0.62, 0.58, 0.4), 0.16)
    return saturate(c, 0.78)


def cool(c):
    c = curve(c, S_SOFT)
    c = balance(c, 0.95, 1.0, 1.07)
    c = split_tone(c, (0.42, 0.52, 0.6), (0.5, 0.52, 0.56), 0.1)
    return saturate(c, 0.95)


def rose(c):
    c = curve(c, [(0, 0.04), (0.5, 0.53), (1, 0.98)])
    c = balance(c, 1.04, 0.97, 1.0)
    c = split_tone(c, (0.55, 0.45, 0.55), (0.62, 0.48, 0.52), 0.14)
    return saturate(c, 0.93)


def noir(c):
    c = mono(c)
    c = curve(c, [(0, 0.02), (0.25, 0.15), (0.5, 0.48), (0.75, 0.84), (1, 0.98)])
    return c


def vivid(c):
    c = curve(c, S_STRONG)
    c = vibrance(c, 0.25)
    return saturate(c, 1.18)


# ── bold looks ──────────────────────────────────────────────────────────────
def duotone_map(c, dark, light, mid=None):
    y = np.clip(luma(c), 0, 1)[..., None]
    dark, light = np.array(dark), np.array(light)
    if mid is None:
        return dark + (light - dark) * y
    mid = np.array(mid)
    lo = dark + (mid - dark) * np.clip(y * 2, 0, 1)
    hi = mid + (light - mid) * np.clip(y * 2 - 1, 0, 1)
    return np.where(y < 0.5, lo, hi)


def cyberpunk(c):
    c = curve(c, S_STRONG)
    c = split_tone(c, (0.2, 0.55, 0.85), (0.85, 0.35, 0.7), 0.32)
    return saturate(c, 1.25)


def neon_pink(c):
    c = curve(c, S_MED)
    c = split_tone(c, (0.55, 0.3, 0.8), (0.95, 0.45, 0.75), 0.3)
    c = balance(c, 1.06, 0.94, 1.04)
    return saturate(c, 1.2)


def duotone(c):
    d = duotone_map(curve(c, S_MED), (0.16, 0.03, 0.36), (1.0, 0.82, 0.68), (0.93, 0.25, 0.55))
    return c * 0.12 + d * 0.88


def sunset_pop(c):
    c = curve(c, S_STRONG)
    c = balance(c, 1.12, 0.98, 0.82)
    c = split_tone(c, (0.62, 0.35, 0.55), (0.75, 0.55, 0.3), 0.26)
    return saturate(c, 1.3)


def matrix(c):
    c = curve(c, S_STRONG)
    y = luma(c)[..., None]
    g = np.concatenate([y * 0.45, np.clip(y * 1.15 + 0.03, 0, 1), y * 0.5], -1)
    return c * 0.25 + g * 0.75


def infrared(c):
    r, g, b = c[..., 0], c[..., 1], c[..., 2]
    out = np.stack([np.clip(g * 0.9 + r * 0.35, 0, 1),        # foliage turns pink-white
                    np.clip(r * 0.55 + g * 0.25, 0, 1),
                    np.clip(b * 0.9 + g * 0.2, 0, 1)], -1)
    out = curve(out, S_MED)
    return saturate(out, 1.15)


def drama(c):
    c = saturate(c, 0.45)
    c = curve(c, [(0, 0.0), (0.2, 0.1), (0.5, 0.5), (0.8, 0.9), (1, 1)])
    return split_tone(c, (0.42, 0.5, 0.58), (0.55, 0.52, 0.48), 0.1)


def sepia(c):
    y = luma(fade(c, 0.06, 0.96))[..., None]
    s = np.concatenate([y * 1.07 + 0.04, y * 0.87 + 0.03, y * 0.66 + 0.02], -1)
    return curve(np.clip(s, 0, 1), S_SOFT)


LOOKS = [
    ('natural', 'Natural', natural), ('glow', 'Glow', glow), ('peach', 'Peach', peach),
    ('golden', 'Golden', golden), ('teal_orange', 'Cinema', teal_orange), ('moody', 'Moody', moody),
    ('film', 'Film', film), ('vintage', 'Vintage', vintage), ('cool', 'Cool', cool),
    ('rose', 'Rose', rose), ('noir', 'Noir', noir), ('vivid', 'Vivid', vivid),
    # bold
    ('cyberpunk', 'Cyberpunk', cyberpunk), ('neon_pink', 'Neon Pink', neon_pink),
    ('duotone', 'Duotone', duotone), ('sunset_pop', 'Sunset Pop', sunset_pop),
    ('matrix', 'Matrix', matrix), ('infrared', 'Infrared', infrared),
    ('drama', 'Drama', drama), ('sepia', 'Sepia', sepia),
]


def apply(fn, c):
    return np.clip(fn(c.astype(np.float64)), 0, 1)


# ── writers ─────────────────────────────────────────────────────────────────
def tiled_png(fn, path):
    n = 64
    v = np.arange(n) / (n - 1)
    img = np.zeros((512, 512, 3))
    for b in range(n):
        r, g = np.meshgrid(v, v)                      # x = red, y = green
        c = np.stack([r, g, np.full_like(r, v[b])], -1)
        tx, ty = (b % 8) * 64, (b // 8) * 64
        img[ty:ty + 64, tx:tx + 64] = apply(fn, c)
    Image.fromarray((img * 255 + 0.5).astype(np.uint8)).save(path, optimize=True)


def cube(fn, path, n=33):
    v = np.arange(n) / (n - 1)
    b, g, r = np.meshgrid(v, v, v, indexing='ij')     # red varies fastest
    out = apply(fn, np.stack([r, g, b], -1)).reshape(-1, 3)
    with open(path, 'w', newline='\n') as f:
        f.write(f'TITLE "goreto {os.path.basename(path)[:-5]}"\nLUT_3D_SIZE {n}\n')
        f.writelines(f'{x:.6f} {y:.6f} {z:.6f}\n' for x, y, z in out)


def matrix(fn):
    v = np.linspace(0, 1, 21)                         # even grid over the color cube
    c = np.stack(np.meshgrid(v, v, v, indexing='ij'), -1).reshape(-1, 3)
    out = apply(fn, c)
    a = np.hstack([c, np.ones((len(c), 1))])
    m, *_ = np.linalg.lstsq(a, out, rcond=None)       # 4x3
    rows = []
    for k in range(3):
        rows += [m[0, k], m[1, k], m[2, k], 0.0, m[3, k] * 255]
    rows += [0, 0, 0, 1, 0]
    return rows


def sample_scene(w=180, h=240):
    """Synthetic sunset scene for thumbnails: sky, sun, hills, sand, water."""
    y, x = np.mgrid[0:h, 0:w] / np.array([h, w])[:, None, None]
    t = y[..., None]
    img = (np.array([0.32, 0.45, 0.85]) * (1 - t / 0.55) + np.array([0.98, 0.72, 0.55]) * (t / 0.55))
    sun = np.exp(-(((x - 0.68) ** 2 + (y - 0.36) ** 2) / 0.004))[..., None]
    img = img * (1 - sun) + np.array([1, 0.95, 0.8]) * sun
    hill_far = y > 0.47 + 0.05 * np.sin(x * 7 + 1)
    img = np.where(hill_far[..., None], np.array([0.42, 0.38, 0.52]), img)
    hill = y > 0.55 + 0.06 * np.sin(x * 4.5)
    img = np.where(hill[..., None], np.array([0.2, 0.42, 0.24]) * (1.25 - 0.5 * t), img)
    sand = y > 0.72 + 0.03 * np.sin(x * 9)
    img = np.where(sand[..., None], np.array([0.88, 0.7, 0.55]) * (1.15 - 0.3 * t), img)
    water = y > 0.86
    img = np.where(water[..., None], np.array([0.12, 0.45, 0.6]) + 0.06 * np.sin(x[..., None] * 40), img)
    return np.clip(img, 0, 1)


def main():
    d_app = os.path.join(ROOT, 'assets', 'luts')
    d_th = os.path.join(d_app, 'thumbs')
    d_srv = os.path.join(ROOT, 'backend', 'assets', 'luts')
    for d in (d_app, d_th, d_srv):
        os.makedirs(d, exist_ok=True)
    scene = sample_scene()
    Image.fromarray((scene * 255 + 0.5).astype(np.uint8)).save(os.path.join(d_th, 'original.jpg'), quality=88)
    dart = []
    for lid, name, fn in LOOKS:
        tiled_png(fn, os.path.join(d_app, f'{lid}.png'))
        cube(fn, os.path.join(d_srv, f'{lid}.cube'))
        Image.fromarray((apply(fn, scene) * 255 + 0.5).astype(np.uint8)).save(os.path.join(d_th, f'{lid}.jpg'), quality=88)
        m = ', '.join(f'{v:.5f}' for v in matrix(fn))
        dart.append(f"  LutPreset('{lid}', '{name}', [{m}]),")
        print('wrote', lid)
    with open(os.path.join(ROOT, 'lib', 'camera_fx', 'lut_presets.g.dart'), 'w', newline='\n', encoding='utf-8') as f:
        f.write('// GENERATED by tools/luts/make_luts.py — do not edit by hand.\n')
        f.write("part of 'lut_filters.dart';\n\n")
        f.write('const List<LutPreset> kLutPresets = [\n' + '\n'.join(dart) + '\n];\n')


if __name__ == '__main__':
    main()
