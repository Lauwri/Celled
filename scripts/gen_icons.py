#!/usr/bin/env python3
"""Procedurally draws the ORIGIN icons (a stylised cell). No third-party artwork is used.

Usage: python3 scripts/gen_icons.py [output-dir]      (default: web/icons)
Needs Pillow (development machines only; the generated PNGs are committed).
"""
import math
import os
import random
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

BG = (3, 9, 16)
BG2 = (8, 26, 40)
MEMBRANE = (64, 224, 208)
MEMBRANE_DEEP = (20, 120, 140)
NUCLEUS = (255, 196, 92)
ORGANELLE = (140, 255, 170)


def blob_points(cx, cy, r, n=96, wobble=0.06, phase=0.0):
	pts = []
	for i in range(n):
		a = 2 * math.pi * i / n
		k = 1 + wobble * math.sin(3 * a + phase) + wobble * 0.6 * math.sin(5 * a + 1.7 + phase)
		pts.append((cx + math.cos(a) * r * k, cy + math.sin(a) * r * k))
	return pts


def glow(layer, radius, strength=1.0):
	blurred = layer.filter(ImageFilter.GaussianBlur(radius))
	if strength != 1.0:
		r, g, b, a = blurred.split()
		a = a.point(lambda v: min(255, int(v * strength)))
		blurred = Image.merge("RGBA", (r, g, b, a))
	return blurred


def draw_cell(size, maskable=False, transparent=False):
	"""Returns an RGBA image of `size` px. maskable: content stays inside the central 62 % safe zone."""
	S = size * 3  # supersample
	img = Image.new("RGBA", (S, S), (0, 0, 0, 0) if transparent else BG + (255,))
	if not transparent:
		# soft radial background
		bg = Image.new("RGBA", (S, S), BG + (255,))
		d = ImageDraw.Draw(bg)
		steps = 40
		for i in range(steps, 0, -1):
			t = i / steps
			col = tuple(int(BG2[c] * (1 - t) + BG[c] * t) for c in range(3)) + (255,)
			rr = S * 0.62 * t
			d.ellipse((S / 2 - rr, S / 2 - rr, S / 2 + rr, S / 2 + rr), fill=col)
		img = bg
	scale = 0.30 if maskable else 0.40
	cx = cy = S / 2
	R = S * scale
	# outer glow
	halo = Image.new("RGBA", (S, S), (0, 0, 0, 0))
	ImageDraw.Draw(halo).polygon(blob_points(cx, cy, R * 1.04), fill=MEMBRANE + (210,))
	img = Image.alpha_composite(img, glow(halo, S * 0.035, 1.6))
	# cell body: deep fill, bright membrane rim
	body = Image.new("RGBA", (S, S), (0, 0, 0, 0))
	bd = ImageDraw.Draw(body)
	bd.polygon(blob_points(cx, cy, R), fill=MEMBRANE + (255,))
	bd.polygon(blob_points(cx, cy, R * 0.93), fill=MEMBRANE_DEEP + (255,))
	inner = Image.new("RGBA", (S, S), (0, 0, 0, 0))
	idr = ImageDraw.Draw(inner)
	idr.polygon(blob_points(cx, cy, R * 0.93), fill=(10, 52, 70, 255))
	inner = glow(inner, S * 0.01)
	body = Image.alpha_composite(body, inner)
	# keep the rim crisp: mask everything to the outer blob
	mask = Image.new("L", (S, S), 0)
	ImageDraw.Draw(mask).polygon(blob_points(cx, cy, R), fill=255)
	body.putalpha(ImageChops.multiply(body.split()[3], mask))
	img = Image.alpha_composite(img, body)
	# organelles (deterministic)
	rnd = random.Random(7)
	org = Image.new("RGBA", (S, S), (0, 0, 0, 0))
	od = ImageDraw.Draw(org)
	for _ in range(9):
		a = rnd.uniform(0, 2 * math.pi)
		d = rnd.uniform(0.38, 0.74) * R
		r = rnd.uniform(0.05, 0.09) * R
		x, y = cx + math.cos(a) * d, cy + math.sin(a) * d
		od.ellipse((x - r, y - r, x + r, y + r), fill=ORGANELLE + (230,))
	img = Image.alpha_composite(img, glow(org, S * 0.012, 1.2))
	img = Image.alpha_composite(img, org)
	# nucleus
	nuc = Image.new("RGBA", (S, S), (0, 0, 0, 0))
	nd = ImageDraw.Draw(nuc)
	nr = R * 0.30
	nx, ny = cx - R * 0.05, cy + R * 0.02
	nd.polygon(blob_points(nx, ny, nr, 64, 0.04, 2.0), fill=NUCLEUS + (255,))
	img = Image.alpha_composite(img, glow(nuc, S * 0.02, 1.4))
	img = Image.alpha_composite(img, nuc)
	hl = Image.new("RGBA", (S, S), (0, 0, 0, 0))
	hd = ImageDraw.Draw(hl)
	hr = nr * 0.28
	hd.ellipse((nx - nr * 0.35 - hr, ny - nr * 0.4 - hr, nx - nr * 0.35 + hr, ny - nr * 0.4 + hr), fill=(255, 245, 220, 200))
	img = Image.alpha_composite(img, glow(hl, S * 0.004))
	return img.resize((size, size), Image.LANCZOS)


def main():
	out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "web", "icons")
	os.makedirs(out, exist_ok=True)
	jobs = {
		"icon-192.png": (192, False),
		"icon-512.png": (512, False),
		"icon-maskable-192.png": (192, True),
		"icon-maskable-512.png": (512, True),
		"apple-touch-icon.png": (180, False),
		"favicon-32.png": (32, False),
		"favicon-16.png": (16, False),
	}
	for name, (size, mask) in jobs.items():
		img = draw_cell(size, maskable=mask)
		if name.startswith("apple") or "maskable" in name:
			img = img.convert("RGB")  # opaque: iOS / maskable icons must not be transparent
		img.save(os.path.join(out, name), optimize=True)
		print("wrote", name, size)
	ico = draw_cell(48)
	ico.save(os.path.join(out, "favicon.ico"), sizes=[(16, 16), (32, 32), (48, 48)])
	print("wrote favicon.ico")


if __name__ == "__main__":
	main()
