#!/usr/bin/env python3
"""Build small HGS fixtures and verify the actual forward scene path on a GPU."""
import argparse
from pathlib import Path
import subprocess
import sys

from test_gaussian_splat_native import color_record, write_ply


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--gsplatc', type=Path, required=True)
    parser.add_argument('--lua', type=Path, required=True)
    parser.add_argument('--module', type=Path, required=True)
    parser.add_argument('--assets', type=Path, required=True, help='Compiled canonical core package')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--renderer', choices=('metal', 'dx11'), default='metal')
    parser.add_argument('--aaa', action='store_true', help='Also exercise AAA (requires the complete compiled core package)')
    parser.add_argument('--no-point-light', action='store_true', help='Expect shaders compiled with HG_GSPLAT_POINT_LIGHT=0')
    args = parser.parse_args()
    if args.aaa and args.no_point_light:
        parser.error('--aaa expects the default lighting shader; test --no-point-light separately')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    for name, position, color in [('red', (0, 0, 3), (1, 0, 0)), ('green', (0, 0, 2), (0, 1, 0)), ('gray', (0,0,2), (.2,.3,.4))]:
        source = output / (name + '.ply')
        write_ply(source, [color_record(position, color)], degree=0)
        subprocess.run([str(args.gsplatc.resolve()), str(source), str(source.with_suffix('.hgs')),
                        '--sh-degree', '0', '--storage', 'float32'], check=True)
    for name in (('scene', 'environment', 'aaa') if args.aaa else ('scene', 'environment')):
        command = [str(args.lua.resolve()), str(Path(__file__).with_name(f'gaussian_{name}_probe.lua').resolve()),
                   str(args.module.resolve()), str(args.assets.resolve()), str(output), str(output), args.renderer]
        if args.no_point_light:
            command.append('no-point-light')
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120)
        (output / f'{name}-probe.log').write_text(result.stdout, encoding='utf-8')
        marker = f'PASS Gaussian {"AAA" if name == "aaa" else name} probe:'
        if result.returncode or marker not in result.stdout:
            print(result.stdout, file=sys.stderr)
            return result.returncode or 1
        print(result.stdout.split(marker, 1)[1].strip())
    return 0


if __name__ == '__main__':
    sys.exit(main())
