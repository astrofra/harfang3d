"""Exercise surface_baker with an open inside corner and two closed slabs. Requires Pillow."""
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from PIL import Image


def array(fmt, values):
    return struct.pack('<I', len(values)) + b''.join(struct.pack('<' + fmt, *v) for v in values)


def fixture(channels=None):
    # One vertical wall and a floor. Omit normals to exercise the face fallback.
    positions = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 0, 1), (1, 0, 1)]
    uv = [(0, 0), (1, 0), (1, 1), (0, 1)] * 2
    if channels is None:
        channels = {0: uv, 2: uv}
    return (struct.pack('<5sI', b'HGFF ', 2) + array('3f', positions) + array('BB', [(4, 0), (4, 1)])
            + array('I', [(i,) for i in [0, 1, 2, 3, 0, 4, 5, 1]]) + bytes(12)
            + b''.join(array('2f', channels.get(i, [])) for i in range(8)) + bytes(8))


def slab(depth):
    positions = [(x, y, z) for z in (depth, 0) for x, y in ((0, 0), (2, 0), (2, 2), (0, 2))]
    faces = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return (struct.pack('<5sI', b'HGFF ', 2) + array('3f', positions) + array('BB', [(4, 0)] * 6)
            + array('I', [(i,) for face in faces for i in face]) + bytes(12 + 8 * 4 + 8))


def triangle_uvs(data, corner=True):
    offset = 9

    def read(fmt):
        nonlocal offset
        count, = struct.unpack_from('<I', data, offset)
        offset += 4
        size = count * struct.calcsize('<' + fmt)
        offset += size
        return list(struct.iter_unpack('<' + fmt, data[offset-size:offset]))

    read('3f')
    faces, indices = read('BB'), read('I')
    if corner:
        assert faces == [(3, 0)] * 2 + [(3, 1)] * 2
        assert indices == [(i,) for i in [0, 1, 2, 0, 2, 3, 0, 4, 5, 0, 5, 1]]
    assert not read('3f') and not read('4f') and not read('6f')
    return [read('2f') for _ in range(8)]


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
        uv1 = triangle_uvs(dst.read_bytes(), corner=False)[1]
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
    uv0, uv1, uv2 = triangle_uvs(dst.read_bytes())[:3]
    assert uv0 == uv2 == [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)] * 2
    assert len(uv1) == 12 and all(0 <= v <= 1 for pair in uv1 for v in pair)
    with Image.open(png) as img:
        assert img.size == (128, 128)
        ao = img.getchannel('R').tobytes()
        near = sample(img, uv1, 0, (.5, .45, .05))[0]
        far = sample(img, uv1, 1, (.05, .5, .45))[0]
        assert near + 40 < far, (near, far)
    assert src.read_bytes() == fixture()
    assert json.loads(png.with_suffix('.png.meta').read_bytes())['profiles']['default']['srgb'] == 0
    a, b, c = json.loads(scene.read_bytes())['objects']
    assert a == b and a['name'] == 'out.geo' and c == {'name': 'out.geo', 'materials': [other]}
    assert a['materials'][0]['program'] == 'core/shader/openpbr.hps'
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


def run(tool, *args):
    result = subprocess.run([tool, *args], capture_output=True, text=True)
    assert result.returncode == 0, (args, result.stderr)
    return result


def reject(tool, root, *args):
    snapshot = {p: p.read_bytes() for p in root.iterdir()}
    result = subprocess.run([tool, *args], capture_output=True, text=True)
    assert result.returncode == 1 and 'surface_baker:' in result.stderr, (args, result)
    assert snapshot == {p: p.read_bytes() for p in root.iterdir()}, args


def check_channels(tool, root):
    src, dst = root / 'source.geo', root / 'generated.geo'
    src.write_bytes(fixture())
    listing = run(tool, src, '--list-uv').stdout
    assert 'UV0: 8 corners' in listing and 'UV1: empty' in listing and 'UV7: empty' in listing
    assert list(root.iterdir()) == [src]
    original = [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)] * 2
    for channel in range(8):
        args = [src, '--uv-channel', str(channel), '--output', dst, '--size', '128', '--uv-only']
        if channel in (0, 2):
            reject(tool, root, *args)
            args.append('--replace-uv')
        run(tool, *args)
        uvs = triangle_uvs(dst.read_bytes())
        assert len(uvs[channel]) == 12 and all(0 <= v <= 1 for pair in uvs[channel] for v in pair)
        for i in range(8):
            if i != channel:
                assert uvs[i] == (original if i in (0, 2) else [])
        assert set(root.iterdir()) == {src, dst}

    # Two passes must produce the same atlas and packed texture as a single pass.
    combined = root / 'combined.geo'
    bake = ['--uv', '7', '--size', '128', '--surface', '--distance', '2']
    run(tool, src, '--output', combined, *bake)
    assert combined.read_bytes() == dst.read_bytes()
    stamp = dst.stat().st_mtime_ns
    run(tool, dst, '--bake-only', *bake)
    assert dst.stat().st_mtime_ns == stamp and combined.read_bytes() == dst.read_bytes()
    for ext in ('.ao.png', '.ao.png.meta'):
        assert combined.with_suffix(ext).read_bytes() == dst.with_suffix(ext).read_bytes()
    assert src.read_bytes() == fixture()

    for flags in (['--uv', '-1'], ['--uv', '8'], ['--uv', '0', '--replace-uv1'], ['--copy-uv-from', '7'],
                  ['--uv', '0', '--copy-uv-from', '0'], ['--uv-only', '--samples', '1'],
                  ['--unwrap-only', '--texture', 'ignored.png'], ['--uv-only', '--surface'], ['--bake-only']):
        reject(tool, root, src, '--output', dst, *flags)
    for flags in ([], ['--uv', '7'], ['--uv-only'], ['--replace-uv'], ['--copy-uv-from', '0'], ['--dilation', '-1']):
        reject(tool, root, src, '--bake-only', *flags)


def check_authored_uv(tool, root):
    src, dst = root / 'artist.geo', root / 'copy.geo'
    # Two distinct islands on quads with a large, measurable empty gutter.
    uv = [(u + shift, v) for shift in (0, .5) for u, v in ((.125, .125), (.375, .125), (.375, .875), (.125, .875))]
    rotated = [(v, u) for u, v in uv]
    channels = {0: uv, 7: rotated}
    src.write_bytes(fixture(channels))
    opts = ['--size', '64', '--dilation', '0']
    for channel, point in ((0, (16, 32)), (7, (32, 16))):
        png = root / f'uv{channel}.png'
        result = run(tool, src, '--bake-only', '--uv', str(channel), '--texture', png, *opts)
        assert 'overlap' not in result.stderr
        with Image.open(png) as image:
            assert image.getpixel(point)[0] > 0
            assert image.getpixel(point[::-1])[0] == 0
    assert src.read_bytes() == fixture(channels)

    run(tool, src, '--copy-uv-from', '7', '--uv', '3', '--uv-only', '--output', dst)
    assert dst.read_bytes() == fixture({**channels, 3: rotated})
    assert not dst.with_suffix('.ao.png').exists()
    scene = root / 'copy.scn'
    obj = {'name': src.name, 'materials': [{'program': 'core/shader/openpbr.hps'}]}
    scene.write_text(json.dumps({'objects': [obj]}))
    bind = ['--scene', scene, '--asset-root', root]
    reject(tool, root, src, '--bake-only', '--uv', '0', *opts, *bind)
    run(tool, src, '--copy-uv-from', '0', '--output', dst, *opts, *bind)
    assert dst.read_bytes() == fixture({**channels, 1: uv})
    assert dst.with_suffix('.ao.png').read_bytes() == (root / 'uv0.png').read_bytes()
    assert json.loads(scene.read_bytes())['objects'][0]['name'] == dst.name

    # Changing a texture binding is independent of permission to replace UVs.
    change = ['--texture', root / 'new.png', *opts, *bind]
    reject(tool, root, dst, '--bake-only', *change)
    reject(tool, root, dst, '--replace-uv', '--output', dst, *change)
    run(tool, dst, '--bake-only', '--replace-ambient', *change)
    obj = json.loads(scene.read_bytes())['objects'][0]
    assert obj['name'] == dst.name and obj['materials'][0]['textures'][0]['path'] == 'new.png'
    assert dst.read_bytes() == fixture({**channels, 1: uv})

    # Shared edges are fine. Competing interiors must be reported.
    src.write_bytes(fixture())
    result = run(tool, src, '--bake-only', '--uv', '0', *opts)
    assert 'overlapping texel samples' in result.stderr
    for invalid in ([(0, 0)] * 8, [(2, 0)] + uv[1:], [(float('nan'), 0)] + uv[1:]):
        src.write_bytes(fixture({0: invalid}))
        reject(tool, root, src, '--bake-only', '--uv', '0', *opts)
        reject(tool, root, src, '--output', dst, '--copy-uv-from', '0', *opts)
    partial = [src, '--bake-only', '--uv', '0', '--skip-invalid-uv', *opts]
    reject(tool, root, *partial)  # Non-finite UVs are always an error.
    src.write_bytes(fixture({0: [(0, 0)] * 8}))
    reject(tool, root, *partial)

    # A collapsed island must keep casting exactly the same shadow on the wall.
    for floor in ([(0, 0)] * 4, [(u + 1, v) for u, v in uv[4:]]):
        src.write_bytes(fixture({0: uv[:4] + floor}))
        assert 'skipped 2 invalid UV0 triangles' in run(tool, *partial).stderr
        with Image.open(root / 'uv0.png') as reference, Image.open(src.with_suffix('.ao.png')) as baked:
            assert baked.crop((0, 0, 32, 64)).tobytes() == reference.crop((0, 0, 32, 64)).tobytes()
            assert baked.crop((32, 0, 64, 64)).getbbox() is None

    # Sub-texel rounding at a tile border is accepted without rewriting the source.
    border = fixture({0: [(-1.2e-7, 0)] + uv[1:]})
    src.write_bytes(border)
    run(tool, src, '--bake-only', '--uv', '0', *opts)
    assert src.read_bytes() == border


def check_shaders(tool, root):
    src, dst, scene = root / 'source.geo', root / 'atlas.geo', root / 'scene.scn'
    src.write_bytes(fixture())
    base = {'name': 'uBaseOpacityMap', 'path': 'albedo.png', 'stage': 0}
    pbr = {'program': 'core/shader/pbr.hps', 'textures': [base], 'flags': ['EnableSkinning']}
    custom = {'program': 'fx/stone.hps', 'textures': [base, {'name': 'uAmbientMap', 'stage': 3}],
              'values': [{'name': 'uTint', 'type': 'vec4', 'value': [1, 0, 0, 1]}]}
    other = {'name': 'elsewhere.geo', 'materials': [pbr]}
    original = {'objects': [{'name': src.name, 'materials': [pbr, custom]}, other]}
    scene.write_text(json.dumps(original))
    bind = ['--scene', scene, '--asset-root', root]
    bake = [src, '--output', dst, '--uv', '3', '--surface', '--size', '128', *bind]
    result = run(tool, *bake)
    assert 'left unbound' in result.stderr
    obj, untouched = json.loads(scene.read_bytes())['objects']
    first, second = obj['materials']
    assert obj['name'] == dst.name and first == pbr and untouched == other
    assert second == {**custom, 'textures': [base, {'name': 'uAmbientMap', 'stage': 3, 'path': 'atlas.ao.png'}]}

    switch = ['--shader', 'fx/packed.hps', '--sampler', 'uSurface', '--stage', '5']
    scene.write_text(json.dumps(original))
    run(tool, *bake, *switch)
    obj, untouched = json.loads(scene.read_bytes())['objects']
    tex = {'name': 'uSurface', 'stage': 5, 'path': 'atlas.ao.png'}
    assert untouched == other
    for mat, old in zip(obj['materials'], (pbr, custom)):
        assert mat == {**old, 'program': 'fx/packed.hps', 'textures': old['textures'] + [tex]}
    snapshot = scene.read_bytes()
    run(tool, dst, '--bake-only', '--uv', '3', '--size', '128', '--surface', '--sampler', 'uSurface', *bind)
    assert scene.read_bytes() == snapshot

    openpbr = ['--shader', 'core/shader/openpbr.hps']
    reject(tool, root, src, '--output', dst, *openpbr)
    reject(tool, root, *bake, *openpbr)  # UV3 cannot be sampled by stock OpenPBR.
    for flags in (['--shader', '../bad.hps'], ['--shader', 'bad.txt'], ['--stage', '8'],
                  ['--sampler', 'uOther', '--stage', '0'], ['--sampler', 'uSurface', '--stage', '4']):
        reject(tool, root, *bake, *flags)

    scene.write_text(json.dumps(original))
    run(tool, src, '--output', dst, '--size', '128', '--surface', '--replace-texture', *openpbr, *bind)
    obj, untouched = json.loads(scene.read_bytes())['objects']
    assert untouched == other
    for mat in obj['materials']:
        assert mat['program'] == openpbr[1] and mat['textures'][0] == base
        assert mat['textures'][1] == {'name': 'uAmbientMap', 'stage': 6, 'path': 'atlas.ao.png'}
        assert mat['values'][-1]['name'] == 'uOpenPBRSurface'

    # A geometry-only operation may switch programs without touching material parameters.
    scene.write_text(json.dumps(original))
    run(tool, src, '--output', root / 'only.geo', '--uv-only', '--shader', 'fx/unlit.hps', *bind)
    obj, untouched = json.loads(scene.read_bytes())['objects']
    assert untouched == other and obj['name'] == 'only.geo' and not (root / 'only.ao.png').exists()
    assert obj['materials'] == [{**m, 'program': 'fx/unlit.hps'} for m in (pbr, custom)]


if __name__ == '__main__':
    for check in (test, check_slabs, check_channels, check_authored_uv, check_shaders):
        with tempfile.TemporaryDirectory() as tmp:
            check(Path(sys.argv[1]).resolve(), Path(tmp))
    print('Passed UV generation, copying and reuse, geometry, AO, curvature, thickness, scene bindings, validation and reproducibility')
