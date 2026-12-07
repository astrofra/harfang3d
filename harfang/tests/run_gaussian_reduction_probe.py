#!/usr/bin/env python3
"""Reproduce the Saari comparison from original SPZ, two CLI reducers and compiled HARFANG assets.

The fixture fixes source identity, normalization, SH3, AA and float32 storage.
Example options are documented in specifications/GSPLAT_FORK_QUALITY.md.
"""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys

SOURCE_SHA256 = '34b352905666508d92d19f5d97b7168588985177bb7992792c0d89f22bc77739'


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ('source', 'baseline', 'candidate', 'gsplatc', 'lua', 'module', 'assets', 'output'):
        p.add_argument('--' + key, type=Path, required=True)
    p.add_argument('--targets', default='1m:1048576,half:653670,50k:50000', help='Comma-separated label:count pairs')
    args = p.parse_args()
    for key, value in vars(args).items():
        if isinstance(value, Path): setattr(args, key, value.resolve())
    if hashlib.sha256(args.source.read_bytes()).hexdigest() != SOURCE_SHA256:
        p.error('This camera/normalization fixture is specific to the original Saari SPZ')
    args.output.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, OMP_NUM_THREADS='8')

    def run(command, log):
        with (args.output / log).open('w') as stream:
            subprocess.run(list(map(str, command)), env=env, stdout=stream, stderr=subprocess.STDOUT, check=True)

    def convert(source, label):
        run([args.gsplatc, source, args.output / (label + '.hgs'), '--storage', 'float32', '--sh-degree', '3'], label + '-convert.log')

    def reduce(executable, label, options):
        destination = args.output / (label + '.ply')
        command = [executable, args.source, destination, '--prune-threshold', '0', '--sh-degree', '3', *options]
        if sys.platform == 'darwin': command = ['/usr/bin/time', '-l', *command]
        run(command, label + '.log')
        # GaussForge PLY does not carry the source SPZ antialias flag. Restore
        # that known flag for fair rendering; production gsplatc preserves it.
        data = destination.read_bytes()
        assert data.startswith(b'ply\n')
        if b'comment postshot.anti_aliasing=1\n' not in data[:4096]:
            destination.write_bytes(data.replace(b'ply\n', b'ply\ncomment postshot.anti_aliasing=1\n', 1))
        convert(destination, label)

    convert(args.source, 'reference')
    reduce(args.baseline, 'roundtrip', ['--ratio', '1'])
    labels = ['reference', 'roundtrip']
    for target in args.targets.split(','):
        label, count = target.split(':')
        assert label.replace('-', '').isalnum() and 0 < int(count) <= 1307339
        for name, tool, options in [('upstream', args.baseline, []),
                                    ('coverage-appearance', args.candidate, ['--metric', 'appearance', '--opacity-mode', 'coverage'])]:
            variant = name + '-' + label
            reduce(tool, variant, ['--target', count, *options])
            labels.append(variant)
    probe = Path(__file__).with_name('gaussian_reduction_probe.lua')
    run([args.lua, probe, args.module, args.assets, args.output, ','.join(labels)], 'captures.log')
    from gaussian_reduction_metrics import report
    import json
    (args.output / 'quality-metrics.json').write_text(json.dumps(report(args.output, labels[1:]), indent=2) + '\n')


if __name__ == '__main__':
    main()
