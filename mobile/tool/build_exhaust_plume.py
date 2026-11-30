"""Builds the Saturn V exhaust plume model, assets/models/exhaust_plume.gltf.

Run from the mobile/ directory:  python tool/build_exhaust_plume.py

One glTF holds all five F-1 plumes (an outer orange cone and an inner pale
cone per engine), laid out in metres for a rocket of ROCKET_HEIGHT with the
engines at the Saturn V scene.gltf nozzle positions. The model origin is the
plane of the outer cone apexes, on the rocket axis, and every cone hangs down
from there (negative y). The AR page adds it to the rocket's anchor as one
node, so the plumes can never drift apart from each other or from the engine
cluster, and it scales the node's y to flicker and to keep the plume above
the pad.

Engine positions come from the bounds of
assets/models/saturn_v_-_nasa/scene.gltf: the centre F-1 bell is at the
rocket axis and the outer four at (+/-3.50, +/-3.50) model units; the model
is 110.765 units tall.
"""

import json
import math
import os
import struct

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, '..', 'assets', 'models')
NAME = 'exhaust_plume'

ROCKET_HEIGHT = 1.8  # metres, must match kRocketHeightMeters in Dart
MODEL_HEIGHT = 110.765  # scene.gltf, must match kSaturnModelHeight in Dart
ENGINE_OFFSET_MODEL = 3.50  # outer F-1 bells, model units from the axis
K = ROCKET_HEIGHT / MODEL_HEIGHT  # metres per model unit

# Plume shapes in metres. The outer apex is the model origin; the inner cone
# starts a little lower so its tip stays inside the orange one.
OUTER_LENGTH, OUTER_RADIUS = 0.9, 0.07
INNER_LENGTH, INNER_RADIUS, INNER_DROP = 0.6, 0.0385, 0.05
SEGMENTS = 16

OUTER_MATERIAL = {
    'name': 'FlameMaterial',
    'pbrMetallicRoughness': {
        'baseColorFactor': [1.0, 0.45, 0.05, 0.9],
        'metallicFactor': 0.0,
        'roughnessFactor': 0.7,
    },
    'emissiveFactor': [1.0, 0.35, 0.05],
    'alphaMode': 'BLEND',
    'doubleSided': True,
}
INNER_MATERIAL = {
    'name': 'FlameInnerMaterial',
    'pbrMetallicRoughness': {
        'baseColorFactor': [1.0, 0.96, 0.72, 0.95],
        'metallicFactor': 0.0,
        'roughnessFactor': 0.7,
    },
    'emissiveFactor': [1.0, 0.88, 0.45],
    'alphaMode': 'BLEND',
    'doubleSided': True,
}


def cone(length, radius, top_y):
    """Cone with its apex at (0, top_y, 0) and an open base below it."""
    positions = [(0.0, top_y, 0.0)]
    normals = [(0.0, 1.0, 0.0)]
    slant = math.hypot(length, radius)
    for i in range(SEGMENTS):
        a = 2 * math.pi * i / SEGMENTS
        x, z = math.cos(a), math.sin(a)
        positions.append((radius * x, top_y - length, radius * z))
        normals.append((x * length / slant, radius / slant, z * length / slant))
    indices = []
    for i in range(SEGMENTS):
        j = 1 + (i + 1) % SEGMENTS
        indices += [0, 1 + i, j]
    return positions, normals, indices


def main():
    d = ENGINE_OFFSET_MODEL * K
    engines = [(0.0, 0.0), (d, d), (-d, d), (d, -d), (-d, -d)]

    blob = bytearray()
    buffer_views = []
    accessors = []

    def add_view(data, target):
        offset = len(blob)
        blob.extend(data)
        while len(blob) % 4:
            blob.append(0)
        buffer_views.append({
            'buffer': 0, 'byteOffset': offset, 'byteLength': len(data),
            'target': target,
        })
        return len(buffer_views) - 1

    def add_vec3(values):
        view = add_view(struct.pack('<%df' % (3 * len(values)),
                                    *[c for v in values for c in v]), 34962)
        lo = [min(v[i] for v in values) for i in range(3)]
        hi = [max(v[i] for v in values) for i in range(3)]
        accessors.append({
            'bufferView': view, 'componentType': 5126, 'count': len(values),
            'type': 'VEC3', 'min': lo, 'max': hi,
        })
        return len(accessors) - 1

    def add_indices(values):
        view = add_view(struct.pack('<%dH' % len(values), *values), 34963)
        accessors.append({
            'bufferView': view, 'componentType': 5123, 'count': len(values),
            'type': 'SCALAR', 'min': [min(values)], 'max': [max(values)],
        })
        return len(accessors) - 1

    meshes = []
    for material, (length, radius, top_y) in enumerate([
        (OUTER_LENGTH, OUTER_RADIUS, 0.0),
        (INNER_LENGTH, INNER_RADIUS, -INNER_DROP),
    ]):
        positions, normals, indices = cone(length, radius, top_y)
        meshes.append({
            'name': ['OuterPlume', 'InnerPlume'][material],
            'primitives': [{
                'attributes': {
                    'POSITION': add_vec3(positions),
                    'NORMAL': add_vec3(normals),
                },
                'indices': add_indices(indices),
                'material': material,
                'mode': 4,
            }],
        })

    nodes = []
    for mesh in range(2):
        for ex, ez in engines:
            nodes.append({'mesh': mesh, 'translation': [ex, 0.0, ez]})

    extent_x = 2 * d + 2 * OUTER_RADIUS
    gltf = {
        'asset': {
            'version': '2.0',
            'generator': 'Voxel tool/build_exhaust_plume.py',
            'extras': {
                'largestExtentMeters': max(OUTER_LENGTH, extent_x),
                'lengthMeters': OUTER_LENGTH,
            },
        },
        'scene': 0,
        'scenes': [{'nodes': list(range(len(nodes)))}],
        'nodes': nodes,
        'meshes': meshes,
        'materials': [OUTER_MATERIAL, INNER_MATERIAL],
        'buffers': [{'byteLength': len(blob), 'uri': NAME + '.bin'}],
        'bufferViews': buffer_views,
        'accessors': accessors,
    }

    os.makedirs(OUT_DIR, exist_ok=True)
    with open(os.path.join(OUT_DIR, NAME + '.bin'), 'wb') as f:
        f.write(blob)
    with open(os.path.join(OUT_DIR, NAME + '.gltf'), 'w', newline='\n') as f:
        json.dump(gltf, f, indent=2)
        f.write('\n')
    print('wrote %s.gltf: %d nodes, largest extent %.3f m (length %.2f m, '
          'width %.3f m)' % (NAME, len(nodes), max(OUTER_LENGTH, extent_x),
                             OUTER_LENGTH, extent_x))


if __name__ == '__main__':
    main()
