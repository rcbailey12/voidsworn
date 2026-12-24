"""Issue 4385 (Track M1-5a, board 4366): the six faction micro-material libraries in godot/assets/ships/micro/.

24 materials (four slots for each faction) and one shared fastener metal, each a pair of seamless 1024 x 1024 PNGs:
  <stem>_<slot>_<name>_a.png   linear RGBA: RGB = tint / 2 (byte 128 leaves the hull's paint alone), A = 0.5 + roughness delta x 2
  <stem>_<slot>_<name>_n.png   RG = tangent normal, OpenGL green up (byte 128 is flat), B = cavity (multiplies AO), A = 255 spare
and micro_libs.json: seed, zone to slot map, targets, measured values and hashes. A ship stores only a slot number, so a tile can
change without a rebake. The PNGs are source art: build_assets.gd packs them (M1-4), so they carry no .import files.

Grain is seeded periodic noise, as in contrib/opus/tools/issue1777/make_detail_maps.py, whose rule still holds: one tile
repeats over a whole hull, so it has no line, grid or rhythm (peak at most 30) and no direction (ratio at most 1.15).
SCOPED EXCEPTION to issue 4169's blanket isotropic rule, from issue 4385: brushed brass, brushed alloy, pearl glass and
chitin ridges must have a gentle direction, 1.6 to 2.5, along the image's x axis. No other tile may. A machine-brushed
sheet is 5 or more, which is what reads as wallpaper. The exception is for direction only: the peak limit holds on all 25.

What each number means (measure() reads all of them back from the saved bytes):
  tilt      mean angle of the normal, degrees
  contrast  detail_check.py's 7 x 7 local contrast, on the tint
  rms       surface_gate.py's neighbour roughness RMS, in roughness (half the alpha step, as the shader applies it). Each cap is
            60 percent of surface_gate.NOISE, so a tile over a hull atlas held to 80 percent stays inside the full limit
  seam      how far the sharpest row or column line, the wrap included, stands above the tile's own 99th percentile line
  peak      the strongest single wave over the mean of its whole ring, on every tile (make_detail_maps.py)
  aniso     structure tensor ratio of the relief; aniso_tone is the worse of the tint and the roughness
  lean      most degrees that the strokes of the relief, tint or roughness run off the image's x axis, 0 where none has any

Run: python tools/recipe/make_micro_libs.py [--out DIR] [--check-only] [--preview FILE.jpg]      (numpy and Pillow only)
"""
import argparse
import contextlib
import functools
import hashlib
import importlib.util
import io
import json
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import MagicMock, patch

import numpy as np
import PIL
from PIL import Image, ImageDraw

from detail_check import _box, roughness_rms

N = 1024
SEED = 4366
VERSION = 1
WORKERS = max(1, min(8, (os.cpu_count() or 2) // 2))
REPO = Path(__file__).resolve().parents[2]
OUT = REPO / 'godot/assets/ships/micro'
KITS = REPO / 'tools/blender/kits'
SEAM, PEAK, LEAN, TINT, ROUGH, CAVITY = 1 / 255, 30.0, 5.0, .01, .005, .94
BIG = 2 * 1024 * 1024            # tools/ci/big_files.js, held here too although that lint exempts godot/
ISOTROPIC, DIRECTIONAL = (1.0, 1.15), (1.6, 2.5)


def look_tiles():
    """Tiles per game unit for each stem: render/look.gd V2 "faction_tiles", read from there and never copied."""
    row = re.search(r'"faction_tiles": \{([^}]*)\}', (REPO / 'godot/render/look.gd').read_text(encoding='utf-8'))[1]
    return {stem: float(v) for stem, v in re.findall(r'"(\w+)": ([0-9.]+)', row)}


# ---------------------------------------------------------------- periodic building blocks (u = game units one tile covers)
@functools.lru_cache(maxsize=1)
def waves():
    """Wave counts across the tile for rfft2 (x, y), and the texel columns."""
    return np.fft.rfftfreq(N)[None, :] * N, np.fft.fftfreq(N)[:, None] * N, np.arange(N, dtype=float)[None, :]


def norm(x):
    x = x - x.mean()
    return x / (x.std() + 1e-12)


def soft(x, lo, hi):
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def band(rng, u, small, big, stretch=1.0, turn=0.0):
    """Noise whose features (half a wave) run from small to big units, mean 0, deviation 1. stretch draws them out along x, or
    along a line turned that many degrees from it. Only the gain of each whole wave changes, so a turned tile still wraps."""
    fx, fy, _ = waves()
    lo, hi = u / (2 * big), u / (2 * small)
    c, s = np.cos(np.radians(turn)), np.sin(np.radians(turn))
    r = np.maximum(np.hypot((fx * c + fy * s) * stretch, fy * c - fx * s), 1e-6)
    gain = np.exp(-.5 * (np.log(r / np.sqrt(lo * hi)) / (np.log(hi / lo) / 2.5)) ** 2)
    gain[np.hypot(fx, fy) > N / 2] = 0.0
    gain[0, 0] = 0.0
    return norm(np.fft.irfft2(np.fft.rfft2(rng.standard_normal((N, N))) * gain, s=(N, N)))


def settle(h, texels=4.0):
    """Drop relief finer than a few texels: walls and rims that sharp only shimmer."""
    fx, fy, _ = waves()
    return np.fft.irfft2(np.fft.rfft2(h) * np.exp(-.5 * (fx * fx + fy * fy) / (N / (2 * texels)) ** 2), s=(N, N))


def warp(f, dx, dy):
    """The field pulled about by (dx, dy) texels, wrapped, bilinear."""
    ys, xs = np.mgrid[0:N, 0:N]
    x, y = xs + dx, ys + dy
    x0, y0 = np.floor(x).astype(int), np.floor(y).astype(int)
    tx, ty = x - x0, y - y0
    x0, y0, x1, y1 = x0 % N, y0 % N, (x0 + 1) % N, (y0 + 1) % N
    return (f[y0, x0] * (1 - tx) + f[y0, x1] * tx) * (1 - ty) + (f[y1, x0] * (1 - tx) + f[y1, x1] * tx) * ty


def cells(rng, u, size, bend=0.0):
    """Jittered Voronoi cells about `size` units wide: (centre distance, wall distance, random id, facet) in cell units.
    facet is a flat plane through each cell, tilted a random way and eased to nothing at the walls, so no cliff is left there.
    bend wanders the walls by that many cells. A slow drift moves the cells off the grid they are dealt on, which is otherwise a
    peak in the spectrum. The 5 x 5 search keeps the second distance exact: 3 x 3 leaves faint axis-aligned steps."""
    n = max(4, round(u / size))
    wide = n + 4
    around = np.arange(-2, n + 2)
    home = np.ix_(around % n, around % n)       # the dealt cells with two more each side, so the search never wraps
    px = np.float32(rng.random((n, n))[home] + around[None, :]).ravel()
    py = np.float32(rng.random((n, n))[home] + around[:, None]).ravel()
    ids, turn = rng.random((n, n))[home].ravel(), rng.random((n, n))[home].ravel() * 2 * np.pi
    x, y = (band(rng, u, size * 2, size * 6) * .6 + (band(rng, u, size * .5, size * 1.5) * bend if bend else 0) for _ in 'xy')
    x, y = np.float32((x + waves()[2] * (n / N)) % n), np.float32((y + waves()[2].T * (n / N)) % n)
    x, y = np.minimum(x, np.float32(n - 1e-3)), np.minimum(y, np.float32(n - 1e-3))
    base = (y.astype(np.int32) + 2) * wide + x.astype(np.int32) + 2
    d1, d2, best = np.full((N, N), 99, np.float32), np.full((N, N), 99, np.float32), base.copy()
    for step in (oy * wide + ox for oy in range(-2, 3) for ox in range(-2, 3)):
        at = base + step
        d = (x - px.take(at)) ** 2 + (y - py.take(at)) ** 2
        np.copyto(best, at, where=d < d1)
        np.minimum(d2, np.maximum(d1, d), out=d2)
        np.minimum(d1, d, out=d1)
    d1, wall = np.sqrt(d1).astype(float), np.sqrt(d2).astype(float) - np.sqrt(d1)
    face = turn[best]
    facet = (x - px[best]) * np.cos(face) + (y - py[best]) * np.sin(face)
    return d1, wall, ids[best], facet * soft(wall, 0, .35)


def pits(rng, u, per_u2, width):
    """Round pits about `width` units across at random places: 0 outside, 1 at the floor."""
    h = np.zeros((N, N))
    for _ in range(int(per_u2 * u * u)):
        (x0, y0), r = rng.random(2) * N, .5 * width * N / u * (.6 + .8 * rng.random())
        k = int(np.ceil(r)) + 1
        ys, xs = np.mgrid[-k:k + 1, -k:k + 1]
        d = np.clip(1 - ((xs - x0 % 1) ** 2 + (ys - y0 % 1) ** 2) / (r * r), 0, 1) ** 1.5
        at = (int(y0) + ys) % N, (int(x0) + xs) % N
        h[at] = np.maximum(h[at], d)
    return h


def ridge(x, width):
    """Rounded ridges along the zero lines of a noise field: a network that wanders and never repeats."""
    return np.exp(-(x / width) ** 2)


# ---------------------------------------------------------------- the materials
# Each returns relief h, tint grain tone (light is up), roughness grain rough (dull is up), cavity cav (0 open to 1 shut) with
# its depth, and hues: (field, how far the tint swings, rgb direction). Only the shapes matter here: make() scales h, tone and
# rough to the material's targets. Features run .04 to .15 units, 3 to 10 pixels at camera 26, with finer grain for close shots.
def forged_iron(rng, u):
    """Hammered black iron: shallow hammer faces, lifted fire scale, cast grain, a few furnace pits."""
    d, _, _, facet = cells(rng, u, .20, .25)
    scale = soft(band(rng, u, .06, .14), .25, .75)
    cast, pit = band(rng, u, .012, .035), pits(rng, u, 7, .07)
    h = facet * .8 - np.exp(-(d / .55) ** 2) * .5 + scale * .55 + cast * .17 - pit * .9
    return dict(h=h, tone=norm(scale) * -.6 + cast * .35 + band(rng, u, .04, .12) * .5 - pit * 2.2,
                rough=norm(scale) * .8 + cast * .22 + band(rng, u, .05, .14) * .7 + pit * 1.5,
                cav=pit + soft(-cast, 1, 2.6) * .3, depth=.22, hues=[(band(rng, u, .08, .20), .010, (1, -.15, -1.4))])


def warm_enamel(rng, u):
    """Fired enamel: a slow orange peel, pigment pooling in it, rare pinholes."""
    peel, pool = band(rng, u, .05, .13), band(rng, u, .09, .20)
    pin, body = pits(rng, u, 6, .035), band(rng, u, .012, .03)
    return dict(h=peel * .8 + pool * .5 + body * .045 - pin * 1.0, tone=pool * -.7 + body * .32 + peel * .3 - pin * 2,
                rough=peel * .5 + body * .22 + pool * .5 + pin * 2, cav=pin, depth=.16,
                hues=[(pool, .008, (1, -.1, -1.8))])


def brushed(rng, u, long, lean):
    """Satin metal finished by hand: four passes of strokes, each leaning its own way about x and worn into the ones before it,
    thinned in places so none runs far, over an even bead grain. One pass alone keeps its waves in a narrow fan, which is a line
    to the peak test. The cuts leave each pass about a quarter of the sheet."""
    stroke = 0.0
    for turn, cut in ((-lean, -9), (lean, 0), (-lean / 3, .43), (lean / 3, .67)):
        swathe = band(rng, u, .014, .035, long, turn) * .55 + band(rng, u, .035, .08, long, turn) * .85
        stroke = stroke + (swathe - stroke) * soft(band(rng, u, .10, .26, 2.0), cut - .35, cut + .35)
    return stroke * (.6 + .4 * soft(band(rng, u, .08, .20, 2.0), -.8, .9)), band(rng, u, .012, .040)


def brushed_brass(rng, u):
    """Hand-brushed temple brass: short strokes, warm tarnish blooms, a few specks of verdigris."""
    stroke, satin = brushed(rng, u, 7.0, 28)
    bloom, pit = soft(band(rng, u, .05, .13), .6, 1.6), pits(rng, u, 7, .045)
    return dict(h=stroke * 1.0 + satin * .47 - bloom * .2 - pit * 1.2,
                tone=stroke * .70 + satin * .37 - bloom * .55 - pit * 1.8, rough=satin * .21 - stroke * .52 + bloom * 1.1 + pit,
                cav=pit + bloom * .12, depth=.18, hues=[(bloom, .012, (.8, .1, -2.2)), (pit, .010, (-1.6, .5, .3))])


def heat_dark_steel(rng, u):
    """Tempered steel: tight rolled grain, soft straw and blue heat colours, scattered scale loss."""
    roll, grain = band(rng, u, .04, .11), band(rng, u, .012, .030)
    lost = soft(band(rng, u, .04, .10), .9, 1.6)
    heat, pit = band(rng, u, .07, .16), pits(rng, u, 12, .045)
    return dict(h=roll * .75 + grain * .20 - lost * .6 - pit * 1.1, tone=roll * .5 + grain * .45 + lost * .5 - pit * 2 + heat * .3,
                rough=heat * .6 + grain * .22 - lost * .7 + pit * 1.5 + roll * .5, cav=pit + lost * .15, depth=.2,
                hues=[(heat, .016, (1, .05, -2.6))])


def satin_navy(rng, u):
    """Powder coat over blasted plate: an even fine bead with a very soft swell."""
    bead, fine, swell = band(rng, u, .035, .070), band(rng, u, .012, .026), band(rng, u, .08, .17)
    return dict(h=bead * .6 + fine * .14 + swell * .6, tone=bead * .35 + fine * .42 + swell * .5,
                rough=bead * .45 + fine * .22 - swell * .55, cav=soft(-bead, .9, 2.4), depth=.06, hues=[])


def brushed_alloy(rng, u):
    """Machined titanium trim: longer, finer strokes than the brass, clean, with faint handling scuffs."""
    stroke, satin = brushed(rng, u, 9.0, 26)
    scuff = soft(band(rng, u, .03, .08), 1.3, 2.1)
    return dict(h=stroke * 1.0 + satin * .46 - scuff * .4, tone=stroke * .72 + satin * .35 + scuff * .7,
                rough=satin * .20 - stroke * .52 + scuff * 1.2, cav=scuff * .2 + soft(-stroke, 1.2, 2.6) * .3,
                depth=.12, hues=[(band(rng, u, .08, .18), .005, (-1, .0, .8))])


def pale_ceramic(rng, u):
    """Sintered tile: tight pressed grains under a thin glaze, with the odd open pore."""
    _, wall, tone, _ = cells(rng, u, .045, .3)
    glaze, pore = band(rng, u, .07, .16), pits(rng, u, 18, .026)
    fine = band(rng, u, .010, .024)
    return dict(h=soft(wall, 0, .5) * .35 + glaze * .8 - pore * .8 + fine * .05, tone=norm(tone) * .5 + glaze * .5 + fine * .3 - pore * 3,
                rough=glaze * .6 + norm(tone) * .28 + fine * .2 + pore * 1.5, cav=pore + (1 - soft(wall, 0, .25)) * .12, depth=.14, hues=[])


def dark_mechanism(rng, u):
    """Phosphate-blacked steel: a tight crystal skin, darker and slicker where oil has been wiped across it."""
    _, wall, tone, facet = cells(rng, u, .055, .15)
    fine, oil = band(rng, u, .012, .028), soft(band(rng, u, .07, .20), -.1, 1.3)
    return dict(h=facet * .9 + soft(wall, 0, .3) * .25 + fine * .10 + band(rng, u, .07, .15) * .5,
                tone=norm(tone) * .55 + fine * .35 - oil * 1.4, rough=norm(tone) * .30 + fine * .22 - oil * 2.4,
                cav=1 - soft(wall, 0, .28), depth=.13, hues=[(oil, .006, (-.6, 0, 1))])


def rolled_oxide(rng, u):
    """Old oxide paint: chalky blooms in curling layers, blistered open to rust."""
    big = band(rng, u, .07, .20)
    layer = sum(soft(big + band(rng, u, .03, .09) * .5, k, k + .22) for k in (-.8, .0, .8))
    chalk, crust = band(rng, u, .012, .032), band(rng, u, .03, .08)
    open_ = soft(band(rng, u, .05, .13), .9, 1.35)
    return dict(h=layer * .75 + chalk * .16 + crust * (.18 + .5 * open_) - open_ * .8,
                tone=norm(layer) * .7 + chalk * .5 + crust * .35 - open_ * 1.6,
                rough=norm(layer) * .5 + chalk * .28 + open_ * 1.3 + crust * .35, cav=open_ * .7 + soft(-crust, 1, 2.4) * .3, depth=.22,
                hues=[(open_, .030, (1, -.12, -2.0)), (big, .014, (1, -.2, -1.2))])


def bare_plate(rng, u):
    """Bare salvage plate: torn mill scale over bright steel, dings, pitting that gathers where the scale has gone."""
    tear = band(rng, u, .06, .18) + band(rng, u, .02, .05) * .28
    scale = soft(tear, -.15, .12)
    grain, pit = band(rng, u, .012, .030), pits(rng, u, 26, .050) * (1 - .8 * scale)
    d, _, size, _ = cells(rng, u, .16, .3)
    ding = np.exp(-(d / .38) ** 2) * (size > .55)
    return dict(h=scale * .6 + grain * .17 - pit * 1.1 - ding * .9 + band(rng, u, .05, .12) * .4,
                tone=norm(scale) * -.7 + grain * .4 - pit * 1.4 + band(rng, u, .04, .10) * .35,
                rough=norm(scale) * .8 + grain * .24 + pit * 1.2 + band(rng, u, .05, .12) * .4, cav=pit + ding * .15, depth=.22,
                hues=[(pit, .025, (1, -.1, -2))])


def scorched_iron(rng, u):
    """Iron burnt by exhaust: soot in soft drifts over blisters, some of them popped."""
    d, _, size, _ = cells(rng, u, .10, .2)
    dome = np.sqrt(np.clip(1 - (d / (.30 + .25 * size)) ** 2, 0, 1)) * (size > .25)
    popped = (1 - soft(d, .12, .30)) * (size > .80)
    soot, ash = band(rng, u, .07, .20), band(rng, u, .012, .034)
    crust = band(rng, u, .04, .10)
    return dict(h=dome * .75 - popped * 1.5 + ash * .16 + crust * .42, tone=soot * .8 + ash * .55 + crust * .4 - popped * 2 + dome * .35,
                rough=soot * -.7 + ash * .28 + popped * 1.2 + crust * .45, cav=popped + soft(-crust, .9, 2.4) * .35, depth=.26,
                hues=[(soot, .008, (1, .1, -1.5)), (popped, .022, (1, -.2, -1.8))])


def salvage_panel(rng, u):
    """A panel hammered flat and repainted twice: dents, chipped coats, rust starting in every chip."""
    d, _, size, facet = cells(rng, u, .15, .25)
    chip = band(rng, u, .04, .13) + band(rng, u, .015, .04) * .3
    top, under = soft(chip, .55, .75), soft(chip, 1.1, 1.3)
    grain, pit = band(rng, u, .012, .032), pits(rng, u, 14, .06)
    return dict(h=facet * .7 - np.exp(-(d / .5) ** 2) * .5 * size - top * .65 - under * .6 + grain * .17 - pit * .9,
                tone=norm(top) * .45 - under * 1.8 + grain * .45 + band(rng, u, .05, .14) * .5 - pit * 1.6,
                rough=norm(top) * .5 + under * 1.0 + grain * .26 + pit + band(rng, u, .05, .14) * .5, cav=pit * .8 + under * .4, depth=.26,
                hues=[(under, .035, (1, -.15, -1.9)), (top, .010, (-.5, .1, .6))])


def polished_obsidian(rng, u):
    """Polished volcanic glass: one slow swell and the ghost of its flow. Nearly nothing, on purpose."""
    flow = band(rng, u, .09, .20)
    ghost = warp(band(rng, u, .03, .09), flow * 14, np.roll(flow, N // 3, 0) * 14)
    return dict(h=band(rng, u, .10, .20) + flow * .4, tone=ghost * .8 + band(rng, u, .014, .035) * .35,
                rough=flow * .7 + ghost * .5 + band(rng, u, .02, .05) * .2, cav=soft(ghost, 1.6, 3), depth=.03,
                hues=[(flow, .003, (.6, -.4, 1.2))])


def satin_black_alloy(rng, u):
    """Vapour-blacked alloy: an even velvet with the faintest crystal sparkle."""
    velvet, fine = band(rng, u, .022, .055), band(rng, u, .010, .022)
    _, _, tone, facet = cells(rng, u, .07, .2)
    return dict(h=velvet * .5 + fine * .14 + facet * .55 + band(rng, u, .08, .16) * .4,
                tone=velvet * .4 + fine * .35 + norm(tone) * .35 + band(rng, u, .08, .18) * .35,
                rough=velvet * .35 + fine * .18 - norm(tone) * .30 + band(rng, u, .08, .18) * .5, cav=soft(-velvet, 1, 2.6), depth=.06, hues=[])


def violet_inlay(rng, u):
    """Inlaid enamel with mica: smooth on top, thin flakes turning the light below."""
    _, wall, tone, facet = cells(rng, u, .085, .35)
    flake = soft(tone, .55, .75) * soft(wall, .02, .22)
    pool, fine = band(rng, u, .08, .18), band(rng, u, .012, .030)
    return dict(h=facet * flake * .8 + pool * .9 + fine * .06, tone=norm(flake) * .55 + pool * .4 + fine * .35,
                rough=norm(flake) * -.40 + pool * .55 + fine * .20, cav=(1 - soft(wall, 0, .16)) * .5, depth=.06,
                hues=[(norm(flake), .005, (.7, -.8, .9)), (pool, .005, (-.6, -.1, .8))])


def matte_recess(rng, u):
    """Unlit trench coating: a dry felted nap with dust settled in soft drifts."""
    nap, fine, dust = band(rng, u, .022, .060), band(rng, u, .010, .024), soft(band(rng, u, .07, .19), .1, 1.6)
    return dict(h=nap * .65 + fine * .16 + band(rng, u, .06, .13) * .55 - dust * .3, tone=nap * .4 + fine * .42 + dust * 1.3,
                rough=nap * .32 + fine * .18 + dust * 1.3, cav=soft(-nap, .8, 2.4), depth=.12, hues=[(dust, .005, (.8, .1, -.9))])


def pearl_glass(rng, u):
    """Poured nacre: thin growth terraces that wander along the hull, with a breath of pink and green."""
    sway, lift = band(rng, u, .10, .24), band(rng, u, .08, .20)
    lines = warp(band(rng, u, .030, .085, 4.6), sway * 3, lift * 6)
    fine = warp(band(rng, u, .012, .030, 5.0), sway * 3, lift * 6)
    tide = band(rng, u, .08, .20, 1.6)
    return dict(h=lines * .72 + fine * .05 + band(rng, u, .05, .12) * .52, tone=lines * .5 + fine * .30 + tide * .4 + band(rng, u, .02, .06) * .35,
                rough=lines * -.4 + tide * .5 + fine * .12 + band(rng, u, .03, .08) * .4, cav=soft(-lines, 1, 2.6), depth=.04,
                hues=[(norm(lines + tide), .009, (1, -.75, 1.0)), (sway, .006, (-1, .4, .3))])


def etched_silver(rng, u):
    """Acid-etched silver: a tight frosted bite, tarnish creeping in from the deeper marks."""
    bite, fine = band(rng, u, .018, .045), band(rng, u, .010, .022)
    _, wall, tone, _ = cells(rng, u, .09, .4)
    creep = soft(band(rng, u, .05, .15), .4, 1.6)
    return dict(h=bite * .5 + fine * .14 + soft(wall, 0, .4) * .5 + band(rng, u, .06, .13) * .4 - creep * .3,
                tone=bite * .4 + fine * .35 + norm(tone) * .25 - creep * 1.3, rough=bite * -.3 + fine * .18 + creep * 1.3 + norm(tone) * .2,
                cav=(1 - soft(wall, 0, .2)) * .5 + creep * .2, depth=.12, hues=[(creep, .008, (.8, .2, -1.6))])


def stained_glass(rng, u):
    """Hand-blown pane: slow draw ripples, seed bubbles, colour that thickens and thins."""
    draw, ream = band(rng, u, .08, .18), band(rng, u, .03, .08)
    seed = pits(rng, u, 5, .040)
    ream = warp(ream, draw * 9, np.roll(draw, N // 3, 1) * 9)
    return dict(h=draw * .9 + ream * .28 + seed * 1.0, tone=draw * -.5 + ream * .6 + band(rng, u, .012, .03) * .3 + seed * 1.5,
                rough=draw * .5 + ream * .35 + band(rng, u, .014, .04) * .16 + seed, cav=ridge(seed - .35, .2) * (seed > 0), depth=.08,
                hues=[(draw, .008, (1, -.3, -.9)), (ream, .005, (-.6, -.2, 1.4))])


def frosted_crystal(rng, u):
    """Frost grown on crystal: small tilted facets, feathered at the edges, clear in between."""
    _, wall, tone, facet = cells(rng, u, .065, .25)
    _, fine_wall, fine_tone, fine_facet = cells(rng, u, .030, .3)
    clear = soft(band(rng, u, .07, .18), .3, 1.5)
    return dict(h=(facet * .9 + fine_facet * .35) * (1 - .6 * clear) + band(rng, u, .07, .15) * .5,
                tone=norm(tone) * .45 + norm(fine_tone) * .35 - clear * 1.0, rough=norm(tone) * .28 + norm(fine_tone) * .15 - clear * 1.8,
                cav=(1 - soft(wall, 0, .2)) * .6 + (1 - soft(fine_wall, 0, .2)) * .3, depth=.08, hues=[(clear, .006, (-1, .1, .8))])


def chitin_ridges(rng, u):
    """Grown shell: ridges that fork and rejoin along the body, pores in the valleys, a waxy crest."""
    sway = band(rng, u, .12, .28)
    lines = warp(band(rng, u, .05, .12, 4.5), sway * 3, np.roll(sway, N // 3, 1) * 7)
    crest = ridge(lines, .75)
    grain, pore = band(rng, u, .012, .034), pits(rng, u, 26, .042) * (1 - .8 * crest)
    lump = band(rng, u, .04, .11)
    return dict(h=crest * 1.5 + lump * .26 + grain * .15 - pore * .9, tone=norm(crest) * .7 + grain * .45 + lump * .45 - pore * 1.6,
                rough=norm(crest) * -.6 + grain * .26 + lump * .4 + pore, cav=pore * .8 + (1 - crest) * .30, depth=.24,
                hues=[(norm(crest), .012, (1, .1, -1.6)), (sway, .008, (.8, -.3, -.4))])


def matte_bone(rng, u):
    """Dry bone: clustered pores of two sizes in a soft swelling surface."""
    swell, chalk = band(rng, u, .07, .17), band(rng, u, .012, .032)
    host = soft(band(rng, u, .08, .20), -.6, 1.2)
    pore = np.maximum(pits(rng, u, 80, .030) * host, pits(rng, u, 7, .070))
    return dict(h=swell * .95 + chalk * .12 - pore * .9 + band(rng, u, .035, .08) * .25, tone=swell * .5 + chalk * .4 - pore * 2 + band(rng, u, .04, .1) * .4,
                rough=swell * -.4 + chalk * .26 + pore * 1.3 + band(rng, u, .04, .1) * .5, cav=pore, depth=.26,
                hues=[(host, .010, (.8, .15, -1.6))])


def wet_membrane(rng, u):
    """Stretched living skin: a branching vein net under a slick, dimpled surface."""
    net = ridge(band(rng, u, .09, .20), .20)
    twig = ridge(band(rng, u, .045, .11), .15) * (1 - net)
    dimple, slick = band(rng, u, .03, .075), soft(band(rng, u, .06, .17), -.2, 1.2)
    fine = band(rng, u, .012, .03)
    return dict(h=net * .95 + twig * .45 + dimple * .28 + band(rng, u, .06, .14) * .4 + fine * .04,
                tone=net * -1.9 - twig * 1.0 + dimple * .3 + fine * .26, rough=slick * -1.6 + dimple * .3 + fine * .18 + net * .5,
                cav=soft(-dimple, .8, 2.2), depth=.10, hues=[(net, .030, (1, -.40, -.1)), (twig, .015, (.8, -.3, .1))])


def scar_tissue(rng, u):
    """Healed over badly: ropes of raised tissue crossing every way, puckered between."""
    rope = ridge(band(rng, u, .09, .21), .30)
    strand = ridge(band(rng, u, .045, .10), .30)
    pucker, grain = band(rng, u, .03, .07), band(rng, u, .012, .032)
    pit = pits(rng, u, 12, .055) * (1 - rope)
    return dict(h=rope * 1.0 + strand * .5 * (1 - rope) + pucker * .24 + grain * .10 - pit * .9,
                tone=rope * 1.3 + strand * .5 + grain * .42 + pucker * .35 - pit * 1.6, rough=rope * -1.0 + grain * .26 + pucker * .5 + pit,
                cav=pit * .7 + soft(-pucker, .8, 2.2) * .35, depth=.24, hues=[(rope, .018, (1, -.35, -.3))])


def fastener_metal(rng, u):
    """Bolt and weld stock for every faction: a plain tumbled steel, rubbed on the high spots."""
    tumble, grain = band(rng, u, .03, .08), band(rng, u, .011, .028)
    nick, pit = soft(band(rng, u, .03, .07), 1.3, 2.0), pits(rng, u, 9, .040)
    return dict(h=tumble * .65 + grain * .22 - nick * .7 - pit * .9 + band(rng, u, .06, .13) * .4,
                tone=tumble * .5 + grain * .42 + nick * .8 - pit * 1.6 + band(rng, u, .06, .15) * .4,
                rough=tumble * -.5 + grain * .24 + pit * 1.2 + band(rng, u, .06, .15) * .55, cav=pit + nick * .1, depth=.16, hues=[])


# recipe, aims (tilt degrees, contrast, rms at about 60 percent of its cap), then issue 4385's targets: the tilt and contrast
# bands, the rms cap, and whether it is one of the four with a direction.
def row(recipe, aim, tilt, contrast, rms, directional=False):
    return dict(name=recipe.__name__, recipe=recipe, aim=aim, directional=directional,
                targets=dict(tilt=list(tilt), contrast=list(contrast), rms=[0, rms], aniso=list(DIRECTIONAL if directional else ISOTROPIC)))


# Faction index is the first half of a tile's seed: only ever add to the end. Zones start from the blueprint's map. The zones a
# stack derives in a loop follow their parent's metal: Sunward's gun, engine and radiator plates keep the plain zone's slot, and
# Meridian's nozzle_* plates all take dark mechanism, because that stack paints them as one dark machined family.
# No zone asks for warm enamel yet: the slot waits for the Sunward livery.
# "lights" are the stack's glow zones: a lit surface takes no tile (None) unless it is a gem or lens with a visible skin.
LIBRARIES = {
    'sunward': dict(
        stem='voidsworn', kit='voidsworn',
        slots=[row(forged_iron, (3.9, .032, .0120), (3, 5), (.02, .05), .021),
               row(warm_enamel, (.95, .0115, .0075), (.5, 1.5), (.005, .02), .012),
               row(brushed_brass, (2.2, .020, .0110), (1.5, 3), (.01, .03), .018, True),
               row(heat_dark_steel, (2.9, .031, .0120), (2, 4), (.02, .05), .021)],
        zones={0: 'siron siron2 siron_legacy dark siron_gun siron_engine siron_radiator siron2_gun siron2_engine siron2_radiator',
               2: 'sbronze sun_bronze sun_gold', 3: 'sworn sworn_gun sworn_engine sworn_radiator'},
        lights={None: 'glow ember embar frost sun_window sun_tip'}),
    'meridian': dict(
        stem='hegemony', kit='hegemony',
        slots=[row(satin_navy, (.95, .0115, .0075), (.5, 1.5), (.005, .02), .012),
               row(brushed_alloy, (1.7, .020, .0110), (1, 2.5), (.01, .03), .018, True),
               row(pale_ceramic, (.60, .0095, .0075), (.3, 1), (.005, .015), .012),
               row(dark_mechanism, (2.2, .027, .0110), (1.5, 3), (.015, .04), .018)],
        zones={0: 'hgrey hgrey2 hpanel hroof', 1: 'hmetal htrim hbevel', 2: 'hinlay',
               3: 'hgunmetal dark nozzle_hgrey nozzle_hgrey2 nozzle_hpanel nozzle_htrim nozzle_hmetal'},
        lights={None: 'hblue hlens hnozzle hlining hwin'}),
    'hullbreakers': dict(
        stem='corsair', kit='hullbreakers',
        slots=[row(rolled_oxide, (3.0, .036, .0135), (2, 4), (.03, .07), .024),
               row(bare_plate, (3.0, .030, .0120), (2, 4), (.02, .05), .021),
               row(scorched_iron, (4.0, .036, .0135), (3, 5), (.03, .07), .024),
               row(salvage_panel, (4.5, .038, .0135), (3, 6), (.03, .08), .024)],
        zones={0: 'blood rust violet lilac', 1: 'steel iron iron_edge iron_bay iron_weld pale', 2: 'soot soot2 dark bell',
               3: 'brass brass_strap dish warhead slit_frame'},
        lights={None: 'glow ember light lamp slit_a slit_b slit_c'}),
    'eclipse': dict(
        stem='deathless', kit='eclipse',
        slots=[row(polished_obsidian, (.20, .0045, .0036), (.1, .5), (.002, .01), .006),
               row(satin_black_alloy, (.95, .0115, .0075), (.5, 1.5), (.005, .02), .012),
               row(violet_inlay, (.60, .0095, .0075), (.3, 1), (.005, .015), .012),
               row(matte_recess, (1.7, .020, .0075), (1, 2.5), (.01, .03), .012)],
        zones={0: 'shade shade2 sglass esmoke', 1: 'gunv steel iron etrim', 2: 'violet mauve lilac', 3: 'dark bell eobs'},
        lights={None: 'corona ecore lens'}),
    'glasswrights': dict(
        stem='ithar', kit='ithar',
        slots=[row(pearl_glass, (.70, .0070, .0050), (.3, 1.2), (.003, .012), .008, True),
               row(etched_silver, (1.7, .020, .0075), (1, 2.5), (.01, .03), .012),
               row(stained_glass, (.60, .0085, .0050), (.3, 1), (.003, .015), .008),
               row(frosted_crystal, (1.45, .0120, .0075), (1, 2), (.005, .02), .012)],
        zones={0: 'gw_pearl cd5_frame cd5_clear', 1: 'gw_silver cd5_silver', 2: 'gw_mosaic cd5_amber cd5_violet cd5_green',
               3: 'gw_smoke gw_lance'},
        lights={2: 'gw_gem_amber gw_gem_violet gw_gem_green', 3: 'gw_prism_lens',
                None: 'gw_drive gw_drive_cut gw_drive_core gw_reflector gw_crystal gw_white_core gw_tip gw_light gw_beam'}),
    'chorus': dict(
        stem='chorus', kit='chorus',
        slots=[row(chitin_ridges, (4.3, .038, .0110), (3, 6), (.02, .06), .018, True),
               row(matte_bone, (2.2, .020, .0110), (1.5, 3), (.01, .03), .018),
               row(wet_membrane, (1.6, .025, .0075), (.8, 2), (.01, .03), .012),
               row(scar_tissue, (4.3, .038, .0110), (3, 6), (.02, .06), .018)],
        zones={0: 'chitin carapace carapace_joint hide', 1: 'bone cartilage sinew', 2: 'membrane tissue flesh flesh2 maw',
               3: 'scar pit pore vein amber bio_seam'},
        lights={None: 'bile bilewet veilroot maw_amber maw_amber_wet'}),
    # Slot 4 of every faction's array: the bolt, stud and weld cells of the M1-6 fastener strip. It belongs to no paint zone.
    'shared': dict(stem='shared', kit=None, first=4, zones={}, lights={},
                   slots=[row(fastener_metal, (2.0, .020, .0110), (1.5, 2.5), (.01, .03), .018)]),
}


def tiles():
    """(faction, slot, row, file base name) for all 25 materials."""
    for faction, lib in LIBRARIES.items():
        for slot, spec in enumerate(lib['slots'], lib.get('first', 0)):
            yield faction, slot, spec, f"{lib['stem']}_{slot}_{spec['name']}"


def units(faction, table=None):
    """Game units one tile covers. The shared metal rides on every hull, so it is drawn for the mean tile."""
    table = table or look_tiles()
    stem = LIBRARIES[faction]['stem']
    return 1 / table[stem] if stem in table else float(np.mean([1 / v for v in table.values()]))


# ---------------------------------------------------------------- synthesis
def make(faction, slot, spec, u):
    """The pair as uint8 arrays, from SeedSequence([4366, faction index, slot]) alone."""
    rng = np.random.default_rng(np.random.SeedSequence([SEED, list(LIBRARIES).index(faction), slot]))
    m = spec['recipe'](rng, u)
    tilt, contrast, rms = spec['aim']
    h = settle(norm(m['h']))
    gx, gy = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) / 2, (np.roll(h, -1, 0) - np.roll(h, 1, 0)) / 2
    slope = np.hypot(gx, gy)
    k = np.radians(tilt) / slope.mean()
    for _ in range(8):       # near linear at these angles, so this settles in a few steps
        k *= tilt / np.degrees(np.arctan(slope * k)).mean()
    n = np.dstack([-gx * k, gy * k]) / np.sqrt(1 + (slope * k) ** 2)[..., None]

    tone = norm(settle(norm(m['tone']), 3.2))
    grey = 1 + tone * (contrast / local_contrast(1 + tone))
    tint = np.zeros((N, N, 3))
    for field, swing, hue in m['hues']:
        hue = np.array(hue, float)
        hue -= hue @ LUMA            # colour only: the brightness contrast stays what it was set to
        tint += norm(settle(field, 8.0))[..., None] * swing * hue / np.abs(hue).max()
    # Round the grain once and add the hue in whole bytes. Red, green and blue then step together, which PNG packs far better.
    tint = np.floor(grey * 127.5 + .5)[..., None] + np.rint(tint * 127.5)

    rough = norm(settle(norm(m['rough']), 3.2))
    rough *= rms / np.sqrt(((rough - np.roll(rough, 1, 0)) ** 2 + (rough - np.roll(rough, 1, 1)) ** 2).mean() / 2)
    rough = np.clip(rough, -.24, .24)
    rough -= rough.mean()

    cavity = 1 - m['depth'] * np.clip(settle(m['cav'], 2.0), 0, 1)
    # A normal step is .45 degrees, so a polished swell would show as contour lines. Dither spends that error as fine noise.
    dither = rng.random((N, N, 2))
    a = np.dstack([tint, (.5 + rough * 2) * 255 + .5])
    nm = np.dstack([(n * .5 + .5) * 255 + dither, cavity * 255 + .5, np.full((N, N), 255.0)])
    return np.uint8(np.clip(a, 0, 255)), np.uint8(np.clip(nm, 0, 255))


# ---------------------------------------------------------------- measurement, from the saved bytes only
LUMA = np.array([.2126, .7152, .0722])


def local_contrast(lum):
    """detail_check.py's albedo contrast: mean difference from the 7 x 7 local mean, over the mean. Wrapped, as the tile is."""
    return float(np.abs(lum - _box(np.pad(lum, 3, 'wrap'), 3)[3:-3, 3:-3]).mean() / lum.mean())


def direction(gx, gy):
    """(structure tensor ratio, degrees between the strokes and the image's x axis). Strokes run across the steepest slope."""
    e, way = np.linalg.eigh([[(gx * gx).mean(), (gx * gy).mean()], [(gx * gy).mean(), (gy * gy).mean()]])
    return float(e[1] / max(e[0], 1e-12)), float(np.degrees(np.arctan2(abs(way[0, 1]), abs(way[1, 1]))))


def lines(x):
    """How far the sharpest row or column line of a byte channel stands above its 99th percentile line, the wrap line included."""
    x, out = np.int16(x), 0.0
    for axis in (0, 1):
        step = np.abs(x - np.roll(x, 1, axis)).mean(1 - axis)
        out = max(out, float(step.max() - np.percentile(step, 99)) / 255)
    return out


@functools.lru_cache(maxsize=1)
def rings():
    f = np.fft.fftfreq(N) * N
    ring = np.round(np.hypot(*np.meshgrid(f, f))).astype(int)
    return ring, np.maximum(np.bincount(ring.ravel()), 1)


def peak(x):
    """make_detail_maps.py's line and grid test: each wave over the mean of its whole ring, whether or not the tile has a direction."""
    ring, count = rings()
    p = np.abs(np.fft.fft2(np.float32(x - x.mean()))).astype(float) ** 2
    back = (np.bincount(ring.ravel(), p.ravel()) / count)[ring]
    ok = (ring >= 6) & (ring < N // 2) & (p > p.sum() * 1e-5)
    return float((p[ok] / back[ok]).max()) if ok.any() else 0.0


def measure(a, n):
    """Every number issue 4385 sets a target for, decoded the way the hull shader decodes the pair."""
    tint, delta = a[..., :3] / 255.0 * 2, (a[..., 3] / 255.0 - .5) / 2
    xy = n[..., :2] / 255.0 * 2 - 1
    z = np.sqrt(np.maximum(1 - (xy ** 2).sum(2), .04))
    sx, sy, lum = xy[..., 0] / z, xy[..., 1] / z, tint @ LUMA
    ways = [direction(sx, sy)] + [direction(np.roll(x, -1, 1) - np.roll(x, 1, 1), np.roll(x, -1, 0) - np.roll(x, 1, 0)) for x in (lum, delta)]
    step, _ = roughness_rms(a[..., 3], np.ones((N, N), bool))
    return dict(tilt=float(np.degrees(np.arccos(z)).mean()), contrast=local_contrast(lum), rms=step / 2,
                aniso=ways[0][0], aniso_tone=max(ways[1][0], ways[2][0]),
                lean=max([lean for ratio, lean in ways if ratio > ISOTROPIC[1]], default=0.0),
                peak=max(peak(x) for x in (sx, sy, lum, delta, n[..., 2] / 255.0)),
                seam=max(lines(x[..., c]) for x, c in [(a, c) for c in range(4)] + [(n, c) for c in range(3)]),
                tint=[float(v) for v in tint.mean((0, 1))], rough=float(delta.mean()), cavity=float(n[..., 2].mean() / 255),
                spare=int(n[..., 3].min()))


def faults(m, targets):
    """Why a measured tile misses its targets (empty when it holds)."""
    out = [f'{key} {m[key]:.4f} is outside {lo} to {hi}' for key, (lo, hi) in targets.items() if not lo <= m[key] <= hi]
    if m['aniso_tone'] > targets['aniso'][1]:
        out.append(f"tint or roughness has a direction ({m['aniso_tone']:.2f}, limit {targets['aniso'][1]})")
    if m['lean'] > LEAN:
        out.append(f"strokes lean {m['lean']:.1f} degrees off the image's x axis (limit {LEAN:.0f})")
    if m['seam'] >= SEAM:
        out.append(f"seam {m['seam'] * 255:.2f}/255 is not under 1/255")
    if m['peak'] > PEAK:
        out.append(f"peak {m['peak']:.0f} is a line or a grid (limit {PEAK:.0f})")
    if max(abs(v - 1) for v in m['tint']) > TINT:
        out.append(f"mean tint {[round(v, 4) for v in m['tint']]} is not 1.0 within {TINT}")
    if abs(m['rough']) > ROUGH:
        out.append(f"mean roughness delta {m['rough']:.4f} is not 0 within {ROUGH}")
    if m['cavity'] < CAVITY:
        out.append(f"mean cavity {m['cavity']:.3f} darkens the whole hull (floor {CAVITY})")
    if m['spare'] != 255:
        out.append('the spare alpha of the normal tile is not 255')
    return out


# ---------------------------------------------------------------- zones
def stack_zones(path):
    """(paint zones, glow zones) of a kits/<faction>/stack.py. The file is run with a stand-in bpy, because some zones are made
    in loops that no text search sees. R209_ variables are hidden: they swap in one ship's finish."""
    env = {k: v for k, v in os.environ.items() if not k.startswith(('R209_', 'GW_'))}
    stand_ins = {name: MagicMock() for name in ('bpy', 'bmesh', 'mathutils', 'paint3')}
    search = [str(KITS / 'shared'), str(KITS), *sys.path]
    with patch.dict(os.environ, env, clear=True), patch.object(sys, 'path', search), contextlib.redirect_stdout(io.StringIO()):
        with patch.dict(sys.modules, stand_ins):
            spec = importlib.util.spec_from_file_location('micro_stack', path)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
    made = set(getattr(module, 'ZONE_BY_KIND', {}).values()) | {module.FALLBACK}
    return set(module.ZONES) | made, set(module.GLOW)


def zone_map(groups):
    return {zone: slot for slot, names in groups.items() for zone in names.split()}


def zone_faults(faction, entry, kits=KITS):
    """Zones of the faction's stack with no slot, and mapped zones the stack no longer has."""
    lib, out = LIBRARIES[faction], []
    if not lib['kit']:
        return out
    for key, found in zip(('zones', 'lights'), stack_zones(Path(kits) / lib['kit'] / 'stack.py')):
        mapped = entry[key]
        out += [f'{faction}: unmapped zone {z} in {lib["kit"]}/stack.py' for z in sorted(found - set(mapped))]
        out += [f'{faction}: {z} is mapped but {lib["kit"]}/stack.py has no such zone' for z in sorted(set(mapped) - found)]
        out += [f'{faction}: {z} has no slot {s}' for z, s in mapped.items() if s not in ({0, 1, 2, 3} | ({None} if key == 'lights' else set()))]
    return out


# ---------------------------------------------------------------- the library on disk
def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def load(path):
    with Image.open(path) as im:
        if im.mode != 'RGBA' or im.size != (N, N):
            raise ValueError(f'{Path(path).name} is {im.mode} {im.size}, not RGBA {N} x {N}')
        return np.asarray(im)


def rounded(m):
    return {k: [round(x, 5) for x in v] if isinstance(v, list) else round(v, 5) for k, v in m.items()}


def describe(table):
    """micro_libs.json without its materials: all of it follows from this file and look.gd."""
    return dict(
        version=VERSION, seed=SEED, size=N, issues=[4385, 4366], generator='tools/recipe/make_micro_libs.py',
        encoding=dict(a='linear: rgb = tint / 2, a = 0.5 + roughness delta * 2',
                      n='rg = tangent normal, OpenGL green up, b = cavity (multiplies AO), a = 255 spare'),
        invariants=dict(seam_below=round(SEAM, 6), peak_max=PEAK, lean_max=LEAN, tint_mean=[1 - TINT, 1 + TINT], roughness_delta_mean=[-ROUGH, ROUGH],
                        cavity_mean_min=CAVITY, isotropic_ratio=list(ISOTROPIC), directional_ratio=list(DIRECTIONAL)),
        directional_exception='Issue 4385 lets only brushed_brass, brushed_alloy, pearl_glass and chitin_ridges have a direction, '
                              '1.6 to 2.5 along image x. Every other tile keeps issue 4169\'s isotropic rule, and all 25 keep its peak limit.',
        factions={f: dict(index=i, tile_units=round(units(f, table), 5), zones=zone_map(lib['zones']),
                          lights=zone_map(lib['lights']), materials=[]) for i, (f, lib) in enumerate(LIBRARIES.items())})


def check_library(folder=OUT, only=None):
    """Every reason the library on disk is not the one micro_libs.json and issue 4385 describe. Reads only.
    only: check just these tiles and no zones (the self-test's planted libraries)."""
    folder, out = Path(folder), []
    try:
        doc = json.loads((folder / 'micro_libs.json').read_text(encoding='utf-8'))
        entries = {f: {m['slot']: m for m in doc['factions'][f]['materials']} for f in LIBRARIES}
        for made, saved, where in [(describe(look_tiles()), doc, 'micro_libs.json')] + [
                (made, doc['factions'][f], f'micro_libs.json {f}') for f, made in describe(look_tiles())['factions'].items()]:
            out += [f'{where}: {key} is not what make_micro_libs.py and look.gd make' for key in made
                    if key not in ('factions', 'materials') and saved.get(key) != made[key]]
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        return [f'micro_libs.json does not read: {e!r}']

    def tile(job):
        faction, slot, spec, base = job
        entry, out, pair = entries[faction].get(slot), [], []
        if not entry or entry['name'] != spec['name'] or entry['targets'] != spec['targets'] or entry['directional'] != spec['directional']:
            return [f'{base}: micro_libs.json does not hold issue 4385\'s slot, name and targets']
        for kind in 'an':
            path = folder / f'{base}_{kind}.png'
            try:
                pair.append(load(path))
                if entry['files'][kind] != dict(file=path.name, sha256=digest(path)):
                    out.append(f'{path.name}: hash is not the one in micro_libs.json')
            except (OSError, ValueError, KeyError) as e:
                return out + [f'{path.name}: {e}']
        m, saved = measure(*pair), entry['measured']
        off = [k for k in sorted({*m, *saved}) if k not in m or k not in saved or not np.allclose(m[k], saved[k], rtol=1e-3, atol=2e-5)]
        if off:
            out.append(f"{base}: measured values are not the ones in micro_libs.json ({', '.join(off)})")
        return out + [f'{base}: {why}' for why in faults(m, spec['targets'])]

    jobs = [job for job in tiles() if only is None or job[-1] in only]
    with ThreadPoolExecutor(WORKERS) as pool:
        out += [why for whys in pool.map(tile, jobs) for why in whys]
    want = {f'{base}_{kind}.png' for *_, base in jobs for kind in 'an'}
    out += [f'{p.name} is not one of the {len(want)} tiles' for p in sorted(folder.glob('*.png')) if p.name not in want]
    out += [f'{p.name} is {p.stat().st_size} bytes, over the {BIG} limit' for p in sorted(folder.glob('*.png')) if p.stat().st_size > BIG]
    for faction in LIBRARIES if only is None else ():
        out += zone_faults(faction, doc['factions'][faction])
    return out


def build(folder=OUT):
    """Write all 50 PNGs and micro_libs.json, or nothing at all when any tile or zone misses."""
    folder, table = Path(folder), look_tiles()
    jobs = list(tiles())

    def tile(job):
        faction, slot, spec, base = job
        pair = make(faction, slot, spec, units(faction, table))
        m = measure(*pair)
        blobs = []
        for x in pair:
            buf = io.BytesIO()
            Image.fromarray(x).save(buf, 'PNG', optimize=True, compress_level=9)
            blobs.append(buf.getvalue())
        return pair, m, faults(m, spec['targets']) + ['over the big file limit'] * (max(map(len, blobs)) > BIG), blobs

    bad, maps = [], {}
    doc = dict(describe(table), made_with=dict(numpy=np.__version__, pillow=PIL.__version__))
    with ThreadPoolExecutor(WORKERS) as pool:
        done = list(pool.map(tile, jobs))
    for (faction, slot, spec, base), (pair, m, why, blobs) in zip(jobs, done):
        bad += [f'{base}: {w}' for w in why]
        maps[base] = pair
        print(f"{base:28} tilt {m['tilt']:.2f}  contrast {m['contrast']:.4f}  rms {m['rms']:.4f}  aniso {m['aniso']:.2f}/{m['aniso_tone']:.2f}"
              f"  peak {m['peak']:.0f}  seam {m['seam'] * 255:.2f}/255  {sum(map(len, blobs)) / 1024:.0f} KB  {'FAIL ' + '; '.join(why) if why else 'ok'}")
        doc['factions'][faction]['materials'].append(dict(
            slot=slot, name=spec['name'], directional=spec['directional'], targets=spec['targets'], measured=rounded(m),
            files={k: dict(file=f'{base}_{k}.png', sha256=hashlib.sha256(b).hexdigest()) for k, b in zip('an', blobs)}))
    for faction in LIBRARIES:
        bad += zone_faults(faction, doc['factions'][faction])
    if not bad:
        folder.mkdir(parents=True, exist_ok=True)
        for (*_, base), (_, _, _, blobs) in zip(jobs, done):
            for kind, blob in zip('an', blobs):
                (folder / f'{base}_{kind}.png').write_bytes(blob)
        (folder / 'micro_libs.json').write_text(json.dumps(doc, indent=1) + '\n', encoding='utf-8', newline='\n')
    return bad, maps


# ---------------------------------------------------------------- a flat picture for the eye, not a game frame
# linear albedo, metal, roughness: the paint each tile usually lies on
PAINT = dict(forged_iron=(.10, .09, .085, .5, .36), warm_enamel=(.42, .16, .05, 0, .30), brushed_brass=(.45, .29, .12, .9, .34), heat_dark_steel=(.20, .19, .19, .9, .30),
             satin_navy=(.06, .10, .19, .15, .38), brushed_alloy=(.45, .50, .56, .9, .30), pale_ceramic=(.62, .64, .66, 0, .30), dark_mechanism=(.06, .075, .10, .85, .38),
             rolled_oxide=(.20, .055, .03, 0, .8), bare_plate=(.26, .24, .22, .9, .38), scorched_iron=(.045, .038, .034, .1, .75), salvage_panel=(.24, .17, .09, .85, .42),
             polished_obsidian=(.018, .015, .026, 0, .16), satin_black_alloy=(.05, .045, .06, .88, .32), violet_inlay=(.14, .05, .26, .3, .30), matte_recess=(.03, .028, .035, .05, .85),
             pearl_glass=(.66, .64, .58, 0, .22), etched_silver=(.62, .62, .60, .95, .40), stained_glass=(.30, .07, .34, 0, .15), frosted_crystal=(.34, .42, .50, 0, .30),
             chitin_ridges=(.13, .09, .032, 0, .55), matte_bone=(.52, .43, .27, 0, .62), wet_membrane=(.15, .045, .03, 0, .24), scar_tissue=(.16, .08, .045, 0, .40),
             fastener_metal=(.34, .34, .35, .9, .34))


def lit(name, pair):
    """The pair on its paint under one low key light and a dim sky, as sRGB bytes."""
    r, g, b, metal, base = PAINT[name]
    a, n = pair[0] / 255.0, pair[1] / 255.0
    albedo, rough = np.array([r, g, b]) * a[..., :3] * 2, np.clip(base + (a[..., 3] - .5) * .5, .08, .98)
    xy = n[..., :2] * 2 - 1
    normal = np.dstack([xy, np.sqrt(np.maximum(1 - (xy ** 2).sum(2), .04))])
    light = np.array([-.60, .40, .36]) / np.linalg.norm([-.60, .40, .36])
    half = (light + [0, 0, 1]) / np.linalg.norm(light + [0, 0, 1])
    nl, nh, a2 = np.clip(normal @ light, 0, 1), np.clip(normal @ half, 0, 1), rough ** 4
    ggx = a2 / (np.pi * ((nh * nh) * (a2 - 1) + 1) ** 2) / (4 * np.maximum(nl * .5 + .5, .3))
    f0 = .04 * (1 - metal) + albedo * metal
    out = (albedo * (1 - metal) / np.pi + f0 * ggx[..., None]) * nl[..., None] * 5.0 + (albedo * .10 + f0 * .10) * n[..., 2:3]
    out = out / (1 + out * .35)
    return np.uint8(np.clip(np.where(out <= .0031308, out * 12.92, 1.055 * np.maximum(out, .0031308) ** (1 / 2.4) - .055), 0, 1) * 255)


def preview(maps, path):
    """Each tile laid over a 9 x 2 unit plate at camera 26 (wallpaper would show), beside a full-size close crop."""
    specs, rows = {base: (faction, spec) for faction, _, spec, base in tiles()}, []
    for base, pair in maps.items():
        faction, spec = specs[base]
        u, im = units(faction), lit(spec['name'], pair)
        w, h = int(9 / u * N), int(2 / u * N)
        plate = np.tile(im, (h // N + 1, w // N + 1, 1))[:h, :w]
        cell = Image.new('RGB', (602 + 138 + 12, 158), (8, 9, 12))
        cell.paste(Image.fromarray(plate).resize((602, 134), Image.BOX), (4, 20))
        cell.paste(Image.fromarray(im[:134, :138]), (610, 20))
        ImageDraw.Draw(cell).text((6, 5), f"{faction} {base}   9 x 2 units at camera 26, then texels at full size", fill=(220, 220, 220))
        rows.append(cell)
    sheet = Image.new('RGB', (rows[0].width * 2, rows[0].height * ((len(rows) + 1) // 2)), (8, 9, 12))
    for i, cell in enumerate(rows):
        sheet.paste(cell, (cell.width * (i % 2), cell.height * (i // 2)))
    sheet.save(path, quality=90)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--out', type=Path, default=OUT)
    parser.add_argument('--check-only', action='store_true', help='verify the files on disk and write nothing')
    parser.add_argument('--preview', type=Path, help='also save a lit picture of every tile (jpg)')
    args = parser.parse_args(argv)
    if args.check_only:
        bad = check_library(args.out)
        maps = {base: [load(args.out / f'{base}_{k}.png') for k in 'an'] for *_, base in tiles()} if args.preview and not bad else {}
    else:
        bad, maps = build(args.out)
    if args.preview and maps:
        preview(maps, args.preview)
    for why in bad:
        print('FAIL ' + why)
    if not bad:
        print(f"PASS micro libraries: 25 materials, 50 tiles, every zone of six stacks mapped ({'checked' if args.check_only else 'written'})")
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
