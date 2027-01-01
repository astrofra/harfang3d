"""Exercise the installed geo_ao with two perpendicular quads. Requires Pillow."""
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


def check_mesh(data, png):
    offset = 9

    def read(fmt):
        nonlocal offset
        count, = struct.unpack_from('<I', data, offset)
        offset += 4
        size = count * struct.calcsize('<' + fmt)
        offset += size
        return list(struct.iter_unpack('<' + fmt, data[offset-size:offset]))

    read('3f')
    assert read('BB') == [(3, 0)] * 2 + [(3, 1)] * 2
    assert read('I') == [(i,) for i in [0, 1, 2, 0, 2, 3, 0, 4, 5, 0, 5, 1]]
    assert not read('3f') and not read('4f') and not read('6f')
    uv0, uv1, uv2 = (read('2f') for _ in range(3))
    assert uv0 == uv2 == [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)] * 2
    assert len(uv1) == 12 and all(0 <= v <= 1 for pair in uv1 for v in pair)

    with Image.open(png) as img:
        assert img.size == (128, 128)

        def sample(tri, weights):
            uv = uv1[3 * tri:3 * tri + 3]
            x, y = [int(sum(w * p[i] for p, w in zip(uv, weights)) * 128) for i in (0, 1)]
            return img.getpixel((x, y))[0]

        # Verify the PNG row convention and UV correspondence at the wall.
        near = sample(0, (.5, .45, .05))
        far = sample(1, (.05, .5, .45))
        assert near + 40 < far, (near, far)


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
    check_mesh(dst.read_bytes(), png)
    assert src.read_bytes() == fixture()
    assert json.loads(png.with_suffix('.png.meta').read_bytes())['profiles']['default']['srgb'] == 0
    a, b, c = json.loads(scene.read_bytes())['objects']
    assert a == b and a['name'] == 'out.geo' and c == {'name': 'in.geo', 'materials': [other]}
    assert a['materials'][0]['textures'] == [orm, {'name': 'uAmbientMap', 'path': 'out.ao.png', 'stage': 6}]
    assert a['materials'][1] == other
    snapshot = {p: p.read_bytes() for p in root.iterdir()}
    cmd[1] = dst
    for extra in ([], ['--size', '120'], ['--distance', '-1'], ['--samples', '0']):
        assert subprocess.run(cmd + extra, capture_output=True).returncode != 0
    subprocess.run(cmd + ['--replace-uv1'], check=True)
    assert snapshot == {p: p.read_bytes() for p in root.iterdir()}


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as tmp:
        test(Path(sys.argv[1]).resolve(), Path(tmp))
    print('Passed geometry, AO orientation, scene bindings, validation and reproducibility')
