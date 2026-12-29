#!/usr/bin/env python3
"""Independent numerical checks of baked Gaussian geometry, covariance and SH."""
import argparse
import math
from pathlib import Path
import random
import struct
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'harfang/tests'))
import test_gaussian_splat_native as native


def basis(d):
    x, y, z = d
    return [0.28209479177387814, -0.4886025119029199*y, 0.4886025119029199*z, -0.4886025119029199*x,
        1.0925484305920792*x*y, -1.0925484305920792*y*z, 0.31539156525252005*(2*z*z-x*x-y*y),
        -1.0925484305920792*x*z, 0.5462742152960396*(x*x-y*y), -0.5900435899266435*y*(3*x*x-y*y),
        2.890611442640554*x*y*z, -0.4570457994644658*y*(4*z*z-x*x-y*y),
        0.3731763325901154*z*(2*z*z-3*x*x-3*y*y), -0.4570457994644658*x*(4*z*z-x*x-y*y),
        1.445305721320277*z*(x*x-y*y), -0.5900435899266435*x*(x*x-3*y*y)]


def transpose(m):
    return list(zip(*m))


def mv(m, v):
    return [sum(a*b for a, b in zip(row, v)) for row in m]


def mm(a, b):
    return [mv(transpose(b), row) for row in a]


def covariance(b):
    w, x, y, z = b[8:12]
    r = [[1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
         [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
         [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]]
    return [[sum(r[i][k]*r[j][k]*b[4+k]**2 for k in range(3)) for j in range(3)] for i in range(3)]


class CookingTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix=self._testMethodName + '-', dir=OUTPUT))
        self.input = self.root / 'input.ply'
        self.records = [native.make_record(i) for i in range(7)]
        native.write_ply(self.input, self.records)
        self.index = 0

    def cook(self, *args, success=True):
        self.index += 1
        output = self.root / f'output-{self.index}.hgs'
        output.write_bytes(native.SENTINEL)
        result = subprocess.run([str(GSPLATC), str(self.input), str(output), '--storage', 'float32', *map(str, args)],
                                capture_output=True, text=True, timeout=60)
        (self.root / f'run-{self.index}.log').write_text(result.stdout + result.stderr)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        if not success:
            self.assertEqual(output.read_bytes(), native.SENTINEL)
            return
        return native.read_hgs(output)

    def test_identity_and_scale_translation(self):
        ref = self.cook()
        identity = self.cook('--pre-scale', 1, '--pre-translate', '0,0,0', '--pre-rotate', '0,0,0')
        self.assertEqual(ref, identity)
        transformed = self.cook('--pre-scale', 2, '--pre-translate', '3,-4,5')
        for b, t in zip(ref['base'], transformed['base']):
            native.require_sequence(t[:3], [b[i]*2 + [3,-4,5][i] for i in range(3)], 'position')
            native.require_sequence(t[4:7], [v*2 for v in b[4:7]], 'scale')
            self.assertEqual(t[8:16], b[8:16])
            self.assertEqual(t[3], b[3])
        self.assertEqual(ref['higher'], transformed['higher'])

    def test_rotation_covariance_and_all_sh_bands(self):
        # The first four centres form a basis, so transformed geometry supplies
        # the rotation independently of the coefficient rotation implementation.
        axes = [(0,0,0), (1,0,0), (0,1,0), (0,0,1)]
        for record, (x, y, z) in zip(self.records, axes):
            # Encode the native right/up/back basis in PLY's right/down/forward frame.
            record.update(x=x, y=-y, z=-z)
        native.write_ply(self.input, self.records)
        ref = self.cook()
        for b, point in zip(ref['base'], axes):
            native.require_sequence(b[:3], point, 'PLY basis after import')
        for angles in ('180,0,0', '0,90,0', '0,0,90', '23,-37,71'):
            rotated = self.cook('--pre-rotate', angles)
            r = transpose([b[:3] for b in rotated['base'][1:4]])
            native.require_sequence(rotated['base'][0][:3], [0,0,0], 'origin')
            for i, (b, t) in enumerate(zip(ref['base'], rotated['base'])):
                native.require_sequence(t[:3], mv(r, b[:3]), 'rotated position')
                wanted = mm(mm(r, covariance(b)), transpose(r))
                for got, want in zip(covariance(t), wanted):
                    native.require_sequence(got, want, 'covariance', tolerance=3e-6)
                self.assertEqual(t[12:15], b[12:15])
                rng = random.Random(391)
                for _ in range(32):
                    d = [rng.uniform(-1,1) for _ in range(3)]
                    length = math.sqrt(sum(x*x for x in d))
                    d = [x/length for x in d]
                    source_basis, target_basis = basis(d), basis(mv(r, d))
                    for band in range(1,4):
                        for channel in range(3):
                            a = sum(source_basis[k]*ref['higher'][i][k-1][channel] for k in range(band*band,(band+1)**2))
                            z = sum(target_basis[k]*rotated['higher'][i][k-1][channel] for k in range(band*band,(band+1)**2))
                            self.assertAlmostEqual(a, z, delta=3e-6)
        # A user-specified half turn is applied in native space after import.
        rotated = self.cook('--pre-rotate', '180,0,0')
        for b, t in zip(ref['base'], rotated['base']):
            native.require_sequence(t[:3], [b[0], -b[1], -b[2]], 'half turn')
        self.cook('--sh-degree', 0, '--pre-rotate', '23,-37,71')

    def test_invalid_arguments_preserve_destination(self):
        for args in [('--splat-axes', 'rub'), ('--pre-scale', '0'), ('--pre-scale','-1'), ('--pre-scale','nan'), ('--pre-scale','1e40'),
                     ('--pre-scale','1','--pre-scale','2'), ('--pre-rotate','0,0'), ('--pre-rotate','0,0,0,0'),
                     ('--pre-translate','0,inf,0'), ('--pre-translate','a,b,c'), ('--max-count', '-1'),
                     ('--max-count','3','--gauss-simplify',str(self.root/'missing'))]:
            with self.subTest(args=args): self.cook(*args, success=False)
        self.cook('--pre-scale', '3e38', success=False)  # finite input, overflowing output

    def test_zero_and_omitted_count_keep_all_without_reducer(self):
        for extension, payload in [('ply', self.input.read_bytes()), ('splat', native.splat_bytes()),
                                   ('spz', native.spz_bytes(degree=3))]:
            self.input = self.root / ('source.' + extension)
            self.input.write_bytes(payload)
            transform = ('--normalize', '--pre-scale', 2, '--pre-rotate', '23,-37,71', '--pre-translate', '1,2,3')
            ref = self.cook(*transform)
            self.assertEqual((ref['splat_count'], ref['source_count']), (7, 7))
            for args in [('--max-count', 0), ('--gauss-simplify', self.root / 'missing'),
                         ('--max-count', 0, '--gauss-simplify', self.root / 'missing')]:
                with self.subTest(extension=extension, args=args):
                    self.assertEqual(ref, self.cook(*transform, *args))

    def test_gpu_matches_node_transform(self):
        if not (ARGS.lua and ARGS.module and ARGS.assets):
            # GPU validation remains optional for headless tool builders.
            self.skipTest('pass --lua, --module and --assets for the render comparison')
        for i, record in enumerate(self.records):
            record.update(x=(i % 3-1)*.3, y=(i//3-1)*.3, z=.05*i,
                          scale_0=-2.4, scale_1=-2, scale_2=-2.2)
        native.write_ply(self.input, self.records)
        self.cook()
        self.cook('--pre-translate', '.1,-.2,3', '--pre-rotate', '23,-37,71', '--pre-scale', '1.7')
        result = subprocess.run([str(ARGS.lua.resolve()), str(Path(__file__).with_suffix('.lua')),
            str(ARGS.module.resolve()), str(ARGS.assets.resolve()), str(self.root), ARGS.renderer],
            capture_output=True, text=True, timeout=60)
        (self.root / 'gpu.log').write_text(result.stdout + result.stderr)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('PASS baked/node', result.stdout)

    def test_splat_axes_before_reduction_and_baking(self):
        # Encode the same ellipsoids in the two supported source frames.
        self.input = self.root / 'input.splat'
        rdf = native.splat_bytes()
        self.input.write_bytes(rdf)
        args = ('--max-count', 3, '--gauss-simplify', REDUCER, '--normalize',
                '--pre-rotate', '23,-37,71', '--pre-translate', '1,2,3')
        expected = self.cook(*args)
        self.assertEqual((expected['splat_count'], expected['source_count']), (3, 7))
        rub = bytearray()
        for x, y, z, *attributes, qw, qx, qy, qz in struct.iter_unpack('<6f8B', rdf):
            # Quaternion bytes have a bias of 128. This fixture has no -128 components.
            rub.extend(struct.pack('<6f8B', x, -y, -z, *attributes, qx, 256 - qw, qz, 256 - qy))
        self.input.write_bytes(rub)
        actual = self.cook('--splat-axes', 'rub', *args)
        for a, b in zip(actual['base'], expected['base']):
            native.require_sequence(a, b, 'RDF and RUB after reduction and baking')

    def test_reduction_spz_metadata_and_source_normalization(self):
        self.input = self.root / 'input.spz'
        self.input.write_bytes(native.spz_bytes(degree=3))
        ref = self.cook()
        reduced = self.cook('--max-count', 3, '--gauss-simplify', REDUCER)
        cooked = self.cook('--max-count', 3, '--gauss-simplify', REDUCER,
                           '--normalize', '--pre-scale', 2, '--pre-translate', '3,-4,5')
        self.assertEqual((reduced['splat_count'], reduced['source_count'], reduced['sh_degree'], reduced['flags'] & 1), (3,7,3,1))
        self.assertTrue(cooked['flags'] & 2)
        lo = [min(b[a] for b in ref['base']) for a in range(3)]
        hi = [max(b[a] for b in ref['base']) for a in range(3)]
        extent = max(hi[a]-lo[a] for a in range(3))
        for b, c in zip(reduced['base'], cooked['base']):
            native.require_sequence(c[:3], [(b[a]-(lo[a]+hi[a])/2)*4/extent+[3,-4,5][a] for a in range(3)], 'source normalization')
            native.require_sequence(c[4:7], [s*4/extent for s in b[4:7]], 'normalized scales')
        # A redundant target preserves the exact canonical source attributes.
        unchanged = self.cook('--max-count', 100, '--gauss-simplify', REDUCER)
        self.assertEqual(ref, unchanged)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--gsplatc', type=Path, required=True)
    parser.add_argument('--gauss-simplify', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--lua', type=Path)
    parser.add_argument('--module', type=Path)
    parser.add_argument('--assets', type=Path, help='Compiled core asset root')
    parser.add_argument('--renderer', choices=('metal', 'dx11'), default='metal')
    args = parser.parse_args()
    ARGS = args
    GSPLATC, REDUCER, OUTPUT = args.gsplatc.resolve(), args.gauss_simplify.resolve(), args.output.resolve()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    unittest.main(argv=[sys.argv[0]], verbosity=2)
