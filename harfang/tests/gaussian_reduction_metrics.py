#!/usr/bin/env python3
"""Compare Saari probe PNGs; requires NumPy, SciPy and Pillow. No perceptual pass claim."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter


def measure(reference, candidate):
    mse = float(np.mean((reference - candidate) ** 2))
    psnr = 10 * np.log10(255 ** 2 / max(mse, 1e-20))
    mu_x = gaussian_filter(reference, (1.5, 1.5, 0), truncate=3.5)
    mu_y = gaussian_filter(candidate, (1.5, 1.5, 0), truncate=3.5)
    var_x = gaussian_filter(reference ** 2, (1.5, 1.5, 0), truncate=3.5) - mu_x ** 2
    var_y = gaussian_filter(candidate ** 2, (1.5, 1.5, 0), truncate=3.5) - mu_y ** 2
    cov = gaussian_filter(reference * candidate, (1.5, 1.5, 0), truncate=3.5) - mu_x * mu_y
    c1, c2 = (0.01 * 255) ** 2, (0.03 * 255) ** 2
    ssim = ((2 * mu_x * mu_y + c1) * (2 * cov + c2) /
            ((mu_x ** 2 + mu_y ** 2 + c1) * (var_x + var_y + c2)))
    return dict(psnr_db=float(psnr), ssim=float(np.mean(ssim[5:-5, 5:-5])),
                mae_8bit=float(np.mean(np.abs(reference - candidate))))


def report(directory, variants):
    result = {}
    references = sorted(directory.glob('reference-*.png'), key=lambda p: int(p.stem.rsplit('-', 1)[1]))
    assert references, 'No reference captures'
    for variant in variants:
        rows = []
        for path in references:
            index = int(path.stem.rsplit('-', 1)[1])
            with Image.open(path) as im: reference = np.asarray(im.convert('RGB'), dtype=np.float64)
            with Image.open(directory / f'{variant}-{index}.png') as im: candidate = np.asarray(im.convert('RGB'), dtype=np.float64)
            assert reference.shape == candidate.shape
            h, w, _ = reference.shape
            row = dict(view=index, full=measure(reference, candidate))
            # Fixed central detail window, not a semantic foreground mask.
            crop = (slice(int(h * .15), int(h * .75)), slice(w // 4, w * 3 // 4))
            row['center'] = measure(reference[crop], candidate[crop])
            rows.append(row)
        result[variant] = dict(views=rows, mean_psnr_db=float(np.mean([r['full']['psnr_db'] for r in rows])),
                               worst_psnr_db=min(r['full']['psnr_db'] for r in rows),
                               mean_ssim=float(np.mean([r['full']['ssim'] for r in rows])),
                               worst_center_psnr_db=min(r['center']['psnr_db'] for r in rows))
        print(variant, {k: round(v, 4) for k, v in result[variant].items() if k != 'views'}, flush=True)
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--variants', help='Comma-separated names; default: all variants with view 1')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    variants = args.variants.split(',') if args.variants else sorted(
        p.stem[:-2] for p in args.directory.glob('*-1.png') if p.stem != 'reference-1')
    data = report(args.directory, variants)
    (args.output or args.directory / 'quality-metrics.json').write_text(json.dumps(data, indent=2) + '\n')
