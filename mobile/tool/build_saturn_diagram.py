"""Builds the Saturn V diagram overlay assets in assets/models/flashcards/.

Run from the mobile/ directory:  python tool/build_saturn_diagram.py

Why a single prebuilt model: on Android the vendored ar_flutter_plugin_2 drops
a node's position and rotation and only uses matrix[0] as "fit the model's
largest dimension to this many metres". Separate card and pointer nodes can
therefore not be positioned around the rocket. Instead every card, pointer and
the Instrument Unit highlight is baked into one glTF whose origin is the rocket
base, in metres for a rocket of ROCKET_HEIGHT. The page adds it to the rocket's
anchor with scale == the asset's largest extent, so it renders 1:1.

Cards cannot be rotated at runtime either, so YAW_VARIANTS copies are written,
each turned about +Y by i * 360 / YAW_VARIANTS degrees. The page picks the copy
that faces the camera. In copy 0 the cards face +Z, the rest turn from +Z
towards +X.

Rocket part heights come from the bounds of
assets/models/saturn_v_-_nasa/scene.gltf (model units are metres, base at
y = 0.07, top at y = 110.76).
"""

import json
import math
import os
import struct

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, '..', 'assets', 'models', 'flashcards')

ROCKET_HEIGHT = 1.8  # metres, must match kSaturnRocketHeightMeters in Dart
MODEL_MIN_Y, MODEL_MAX_Y = 0.07, 110.76  # scene.gltf bounds, model units
K = ROCKET_HEIGHT / (MODEL_MAX_Y - MODEL_MIN_Y)  # metres per model unit
YAW_VARIANTS = 8

CARD_W, CARD_H = 0.36, 0.18  # metres
CARD_INNER_X = 0.15  # distance of the card's inner edge from the rocket axis
LINE_W = 0.007
DOT_R = 0.011

FONT = 'C:/Windows/Fonts/arial.ttf'
FONT_BOLD = 'C:/Windows/Fonts/arialbd.ttf'
TEX_W, TEX_H = 1024, 512

ACCENT = (0x4F, 0xA3, 0xFF)
IBM_BLUE = (0x0F, 0x62, 0xFE)


def m(units):
    """Model units to metres above the anchor."""
    return (units - MODEL_MIN_Y) * K


# side: +1 right of the rocket, -1 left. target: (height in model units,
# rocket radius there in model units). card_y in metres.
LABELS = [
    dict(name='first_stage', title='First Stage', side=1, card_y=0.47,
         target=(25.0, 5.05), ibm=False,
         body='Five F-1 engines made nearly 7.7 million pounds of thrust and '
              'lifted the rocket 38 miles in about 2.5 minutes.'),
    dict(name='second_stage', title='Second Stage', side=1, card_y=0.92,
         target=(56.0, 5.07), ibm=False,
         body='Five J-2 engines burned for about 6 minutes and carried the '
              'rocket to roughly 115 miles altitude.'),
    dict(name='third_stage', title='Third Stage', side=1, card_y=1.22,
         target=(79.0, 3.30), ibm=False,
         body='A single J-2 engine that fired twice: once to reach Earth '
              'orbit, then again to send Apollo toward the Moon.'),
    dict(name='service_module', title='Service Module', side=1, card_y=1.53,
         target=(96.8, 1.97), ibm=False,
         body='Housed the propulsion system used to steer the spacecraft, '
              'enter lunar orbit, and return to Earth.'),
    dict(name='instrument_unit', title='Instrument Unit', side=-1,
         card_y=1.27, target=(86.84, 3.30), ibm=True,
         body='The brain of the Saturn V. Its computers guided the rocket '
              'and timed every stage.'),
    dict(name='lunar_module', title='Lunar Module', side=-1, card_y=1.53,
         target=(90.1, 2.87), ibm=False,
         body='Rode inside this adapter. It carried two astronauts from '
              'lunar orbit to the surface and back.'),
    dict(name='command_module_columbia', title='Command Module Columbia',
         side=-1, card_y=1.78, target=(100.5, 1.40), ibm=False,
         body='The living quarters for the astronauts and the only part of '
              'the spacecraft that returned to Earth.'),
]

# Instrument Unit ring: top of the third stage tank to the bottom of the
# spacecraft adapter panels.
IU_Y0, IU_Y1, IU_R = m(85.70), m(87.98), 3.30 * K + 0.0025


# ---------------------------------------------------------------------------
# Card textures
# ---------------------------------------------------------------------------

def fit_font(path, size, lines_fn, max_w, max_h, spacing):
    while size > 20:
        font = ImageFont.truetype(path, size)
        lines = lines_fn(font)
        line_h = int(size * spacing)
        if (all(font.getlength(l) <= max_w for l in lines)
                and line_h * len(lines) <= max_h):
            return font, lines, line_h
        size -= 2
    raise SystemExit('text does not fit')


def wrap(font, text, max_w):
    words, lines, cur = text.split(), [], ''
    for w in words:
        trial = (cur + ' ' + w).strip()
        if font.getlength(trial) <= max_w:
            cur = trial
        else:
            lines.append(cur)
            cur = w
    lines.append(cur)
    return lines


def render_card(label):
    img = Image.new('RGBA', (TEX_W, TEX_H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    border = IBM_BLUE if label['ibm'] else (0xC6, 0xD8, 0xF2)
    d.rounded_rectangle((4, 4, TEX_W - 5, TEX_H - 5), radius=34,
                        fill=(0x1B, 0x1E, 0x23, 255), outline=border,
                        width=10 if label['ibm'] else 6)
    bar = IBM_BLUE if label['ibm'] else ACCENT
    d.rectangle((36, 30, TEX_W - 36, 46), fill=bar)

    left, max_w = 44, TEX_W - 88
    title_font, title_lines, _ = fit_font(
        FONT_BOLD, 84, lambda f: [label['title']], max_w, 100, 1.0)
    title_color = (0x78, 0xA9, 0xFF) if label['ibm'] else (0x9C, 0xD3, 0xFF)
    d.text((left, 64), title_lines[0], font=title_font, fill=title_color)

    body_top = 168
    body_bottom = 392 if label['ibm'] else 480
    body_font, body_lines, line_h = fit_font(
        FONT, 50, lambda f: wrap(f, label['body'], max_w), max_w,
        body_bottom - body_top, 1.22)
    for i, line in enumerate(body_lines):
        d.text((left, body_top + i * line_h), line, font=body_font,
               fill=(0xF2, 0xF4, 0xF8))

    if label['ibm']:
        badge = 'BUILT BY IBM IN HUNTSVILLE, ALABAMA'
        bf = ImageFont.truetype(FONT_BOLD, 38)
        bw = bf.getlength(badge)
        d.rounded_rectangle((left, 404, left + bw + 36, 470), radius=8,
                            fill=IBM_BLUE)
        d.text((left + 18, 415), badge, font=bf, fill=(255, 255, 255))

    img.save(os.path.join(OUT_DIR, label['name'] + '.png'), optimize=True)


# ---------------------------------------------------------------------------
# Geometry
# ---------------------------------------------------------------------------

def sub(a, b): return [a[i] - b[i] for i in range(3)]
def add(a, b): return [a[i] + b[i] for i in range(3)]
def mul(a, s): return [x * s for x in a]
def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0]]
def norm(a):
    length = math.sqrt(sum(x * x for x in a))
    return [x / length for x in a]


class Prim:
    def __init__(self, material, textured):
        self.material, self.textured = material, textured
        self.pos, self.nrm, self.uv, self.idx = [], [], [], []

    def quad(self, corners, normal, uvs=None):
        base = len(self.pos)
        self.pos += corners
        self.nrm += [normal] * 4
        if self.textured:
            self.uv += uvs
        self.idx += [base, base + 1, base + 2, base, base + 2, base + 3]

    def fan(self, center, ring, normal):
        base = len(self.pos)
        self.pos += [center] + ring
        self.nrm += [normal] * (len(ring) + 1)
        n = len(ring)
        for i in range(n):
            self.idx += [base, base + 1 + i, base + 1 + (i + 1) % n]


def build_prims():
    prims = []
    accent, ibm = Prim(len(LABELS), False), Prim(len(LABELS) + 1, False)
    z = [0.0, 0.0, 1.0]
    for i, label in enumerate(LABELS):
        side = label['side']
        cx = side * (CARD_INNER_X + CARD_W / 2)
        cy = label['card_y']
        hw, hh = CARD_W / 2, CARD_H / 2
        card = Prim(i, True)
        card.quad([[cx - hw, cy + hh, 0.0], [cx + hw, cy + hh, 0.0],
                   [cx + hw, cy - hh, 0.0], [cx - hw, cy - hh, 0.0]], z,
                  [[0, 0], [1, 0], [1, 1], [0, 1]])
        prims.append(card)

        pointer = ibm if label['ibm'] else accent
        ty, tr = label['target']
        # Point at the rocket surface 30 degrees round from the front,
        # on the card's side, so the tip sits on what the viewer sees.
        surf_n = [side * 0.5, 0.0, math.sqrt(3) / 2]
        tip = mul(surf_n, tr * K + 0.004)
        tip[1] = m(ty)
        start = [side * CARD_INNER_X, cy, 0.0]
        dirn = norm(sub(tip, start))
        w = mul(norm(cross(dirn, z)), LINE_W / 2)
        pointer.quad([add(start, w), add(tip, w), sub(tip, w),
                      sub(start, w)], norm(cross(w, dirn)))
        ring = [add(tip, [DOT_R * math.cos(a), DOT_R * math.sin(a), 0.002])
                for a in (2 * math.pi * k / 16 for k in range(16))]
        pointer.fan(add(tip, [0, 0, 0.002]), ring, z)

    # Instrument Unit highlight band, open cylinder.
    segs = 40
    for k in range(segs):
        a0, a1 = 2 * math.pi * k / segs, 2 * math.pi * (k + 1) / segs
        p0 = [IU_R * math.sin(a0), 0, IU_R * math.cos(a0)]
        p1 = [IU_R * math.sin(a1), 0, IU_R * math.cos(a1)]
        mid = (a0 + a1) / 2
        ibm.quad([[p0[0], IU_Y1, p0[2]], [p1[0], IU_Y1, p1[2]],
                  [p1[0], IU_Y0, p1[2]], [p0[0], IU_Y0, p0[2]]],
                 [math.sin(mid), 0.0, math.cos(mid)])
    return prims + [accent, ibm]


def rotate_y(v, yaw):
    c, s = math.cos(yaw), math.sin(yaw)
    return [v[0] * c + v[2] * s, v[1], -v[0] * s + v[2] * c]


def write_variant(prims, index):
    yaw = 2 * math.pi * index / YAW_VARIANTS
    name = 'saturn_diagram_%d' % index
    blob = bytearray()
    views, accessors, primitives = [], [], []

    def push(data, fmt, count, comp, typ, target, minmax=None):
        while len(blob) % 4:
            blob.append(0)
        offset = len(blob)
        blob.extend(struct.pack('<%d%s' % (len(data), fmt), *data))
        views.append(dict(buffer=0, byteOffset=offset,
                          byteLength=len(blob) - offset, target=target))
        acc = dict(bufferView=len(views) - 1, componentType=comp,
                   count=count, type=typ)
        if minmax:
            acc['min'], acc['max'] = minmax
        accessors.append(acc)
        return len(accessors) - 1

    lo, hi = [1e9] * 3, [-1e9] * 3
    for p in prims:
        pos = [rotate_y(v, yaw) for v in p.pos]
        nrm = [rotate_y(v, yaw) for v in p.nrm]
        plo = [min(v[i] for v in pos) for i in range(3)]
        phi = [max(v[i] for v in pos) for i in range(3)]
        lo = [min(lo[i], plo[i]) for i in range(3)]
        hi = [max(hi[i], phi[i]) for i in range(3)]
        attrs = dict(
            POSITION=push([c for v in pos for c in v], 'f', len(pos), 5126,
                          'VEC3', 34962, (plo, phi)),
            NORMAL=push([c for v in nrm for c in v], 'f', len(nrm), 5126,
                        'VEC3', 34962))
        if p.textured:
            attrs['TEXCOORD_0'] = push([c for v in p.uv for c in v], 'f',
                                       len(p.uv), 5126, 'VEC2', 34962)
        ind = push(p.idx, 'H', len(p.idx), 5123, 'SCALAR', 34963)
        primitives.append(dict(attributes=attrs, indices=ind,
                               material=p.material))

    def color(rgb):
        return [((c / 255.0 + 0.055) / 1.055) ** 2.4 for c in rgb] + [1.0]

    unlit = {'KHR_materials_unlit': {}}
    materials = [dict(name=l['name'], doubleSided=True, alphaMode='MASK',
                      alphaCutoff=0.5, extensions=unlit,
                      pbrMetallicRoughness=dict(
                          baseColorTexture=dict(index=i),
                          metallicFactor=0.0, roughnessFactor=1.0))
                 for i, l in enumerate(LABELS)]
    for mat_name, rgb in (('pointer', ACCENT), ('ibm_blue', IBM_BLUE)):
        materials.append(dict(name=mat_name, doubleSided=True,
                              extensions=unlit,
                              pbrMetallicRoughness=dict(
                                  baseColorFactor=color(rgb),
                                  metallicFactor=0.0, roughnessFactor=1.0)))

    extent = max(hi[i] - lo[i] for i in range(3))
    gltf = dict(
        asset=dict(version='2.0', generator='tool/build_saturn_diagram.py'),
        extensionsUsed=['KHR_materials_unlit'],
        scene=0,
        scenes=[dict(nodes=[0])],
        nodes=[dict(name='saturn_diagram', mesh=0,
                    extras=dict(rocketHeightMeters=ROCKET_HEIGHT,
                                yawDegrees=360.0 * index / YAW_VARIANTS,
                                maxExtentMeters=extent))],
        meshes=[dict(primitives=primitives)],
        materials=materials,
        samplers=[dict(magFilter=9729, minFilter=9987, wrapS=33071,
                       wrapT=33071)],
        textures=[dict(sampler=0, source=i) for i in range(len(LABELS))],
        images=[dict(uri=l['name'] + '.png') for l in LABELS],
        buffers=[dict(uri=name + '.bin', byteLength=len(blob))],
        bufferViews=views,
        accessors=accessors,
    )
    with open(os.path.join(OUT_DIR, name + '.bin'), 'wb') as f:
        f.write(blob)
    with open(os.path.join(OUT_DIR, name + '.gltf'), 'w') as f:
        json.dump(gltf, f, separators=(',', ':'))
    return lo, hi, extent


def main():
    for label in LABELS:
        render_card(label)
    prims = build_prims()
    for i in range(YAW_VARIANTS):
        lo, hi, extent = write_variant(prims, i)
        print('variant %d  min %s  max %s  extent %.6f' % (
            i, [round(x, 4) for x in lo], [round(x, 4) for x in hi], extent))
    print('IU band y %.4f..%.4f r %.4f' % (IU_Y0, IU_Y1, IU_R))


if __name__ == '__main__':
    main()
