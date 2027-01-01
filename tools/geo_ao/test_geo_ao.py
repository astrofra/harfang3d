"""Exercise geo_ao with an open inside corner and two closed slabs. Requires Pillow."""
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from PIL import Image


def array(fmt, values):
    return struct.pack('<I', len(values)) + b''.join(struct.pack('<' + fmt, *v) for v in values)


def fixture():
    # One vertical wall and a floor. Omit normals to exercise the face fallback.
    positions = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 0, 1), (1, 0, 1)]
    uv = [(0, 0), (1, 0), (1, 1), (0, 1)] * 2
    return (struct.pack('<5sI', b'HGFF ', 2) + array('3f', positions) + array('BB', [(4, 0), (4, 1)])
            + array('I', [(i,) for i in [0, 1, 2, 3, 0, 4, 5, 1]]) + bytes(12)
            + array('2f', uv) + bytes(4) + array('2f', uv) + bytes(28))


def slab(depth):
    positions = [(x, y, z) for z in (depth, 0) for x, y in ((0, 0), (2, 0), (2, 2), (0, 2))]
    faces = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return (struct.pack('<5sI', b'HGFF ', 2) + array('3f', positions) + array('BB', [(4, 0)] * 6)
            + array('I', [(i,) for face in faces for i in face]) + bytes(12 + 8 * 4 + 8))


def atlas(data, corner=True):
    offset = 9

    def read(fmt):
        nonlocal offset
        count, = struct.unpack_from('<I', data, offset)
        offset += 4
        size = count * struct.calcsize('<' + fmt)
        offset += size
        return list(struct.iter_unpack('<' + fmt, data[offset-size:offset]))

    read('3f')
    if not corner:
        for fmt in ('BB', 'I', '3f', '4f', '6f', '2f'):
            read(fmt)
        return read('2f')
    assert read('BB') == [(3, 0)] * 2 + [(3, 1)] * 2
    assert read('I') == [(i,) for i in [0, 1, 2, 0, 2, 3, 0, 4, 5, 0, 5, 1]]
    assert not read('3f') and not read('4f') and not read('6f')
    uv0, uv1, uv2 = (read('2f') for _ in range(3))
    assert uv0 == uv2 == [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)] * 2
    assert len(uv1) == 12 and all(0 <= v <= 1 for pair in uv1 for v in pair)
    return uv1


def sample(image, uv1, tri, weights):
    uv = uv1[3 * tri:3 * tri + 3]
    x, y = [int(sum(w * p[i] for p, w in zip(uv, weights)) * image.width) for i in (0, 1)]
    return image.getpixel((x, y))


def check_slabs(tool, root):
    src, dst = root / 'slab.geo', root / 'closed.geo'
    for depth in (0.25, 0.75):
        src.write_bytes(slab(depth))
        subprocess.run([tool, src, '--output', dst, '--surface', '--size', '256',
                        '--curvature-radius', '0.5', '--thickness-distance', '1'], check=True)
        uv1 = atlas(dst.read_bytes(), corner=False)
        with Image.open(root / 'closed.ao.png') as image:
            center = sample(image, uv1, 0, (.48, .04, .48))
            edge = sample(image, uv1, 0, (.5, .47, .03))
            assert center == (255, 128, round(255 * depth)), center
            assert edge[1] > 170 and edge[2] < center[2], (center, edge)


def test(tool, root):
    src = root / 'in.geo'
    src.write_bytes(fixture())
    dst = root / 'out.geo'
    png = root / 'out.ao.png'
    scene = root / 'test.scn'
    orm = {'name': 'uOcclusionRoughnessMetalnessMap', 'path': 'orm.png', 'stage': 1}
    other = {'program': 'core/shader/pbr.hps', 'textures': []}
    obj = {'name': 'in.geo', 'materials': [{'program': 'core/shader/openpbr.hps', 'textures': [orm]}, other]}
    scene.write_text(json.dumps({'objects': [obj, obj, {'name': 'in.geo', 'materials': [other]}]}))
    cmd = [tool, src, '--output', dst, '--scene', scene, '--asset-root', root, '--size', '128', '--distance', '2']
    subprocess.run(cmd, check=True)
    uv1 = atlas(dst.read_bytes())
    with Image.open(png) as img:
        assert img.size == (128, 128)
        ao = img.getchannel('R').tobytes()
        near = sample(img, uv1, 0, (.5, .45, .05))[0]
        far = sample(img, uv1, 1, (.05, .5, .45))[0]
        assert near + 40 < far, (near, far)
    assert src.read_bytes() == fixture()
    assert json.loads(png.with_suffix('.png.meta').read_bytes())['profiles']['default']['srgb'] == 0
    a, b, c = json.loads(scene.read_bytes())['objects']
    assert a == b and a['name'] == 'out.geo' and c == {'name': 'in.geo', 'materials': [other]}
    assert a['materials'][0]['textures'] == [orm, {'name': 'uAmbientMap', 'path': 'out.ao.png', 'stage': 6}]
    assert a['materials'][1] == other
    snapshot = {p: p.read_bytes() for p in root.iterdir()}
    cmd[1] = dst
    for extra in ([], ['--size', '120'], ['--distance', '-1'], ['--samples', '0'], ['--curvature-radius', '1'],
                  ['--surface', '--thickness-distance', '0'], ['--surface', '--curvature-radius', 'nan']):
        assert subprocess.run(cmd + extra, capture_output=True).returncode != 0
    subprocess.run(cmd + ['--replace-uv1'], check=True)
    assert snapshot == {p: p.read_bytes() for p in root.iterdir()}
    packed = cmd + ['--replace-uv1', '--surface']
    subprocess.run(packed, check=True)
    assert json.loads(png.with_suffix('.png.meta').read_bytes())['profiles']['default']['compression'] == 'BC7'
    with Image.open(png) as img:
        assert img.getchannel('R').tobytes() == ao
        edge = sample(img, uv1, 0, (.5, .45, .05))
        assert edge[1] < 95 and edge[2] == 255, edge
    data = json.loads(scene.read_bytes())
    surface = data['objects'][0]['materials'][0]['values'][0]
    assert surface['name'] == 'uOpenPBRSurface'
    surface['value'][0] = 0.8
    scene.write_text(json.dumps(data))
    before = png.read_bytes()
    subprocess.run(packed, check=True)
    assert data == json.loads(scene.read_bytes()) and png.read_bytes() == before
    subprocess.run(cmd + ['--replace-uv1'], check=True)
    assert not json.loads(scene.read_bytes())['objects'][0]['materials'][0]['values']
    assert png.read_bytes() == snapshot[png]


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as tmp:
        test(Path(sys.argv[1]).resolve(), Path(tmp))
        check_slabs(Path(sys.argv[1]).resolve(), Path(tmp))
    print('Passed geometry, AO, signed curvature, thickness, scene bindings, validation and reproducibility')
