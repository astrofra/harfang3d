"""Measure the OpenPBR grid against Cycles. Optionally recapture direct-light controls on Metal."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
GRID = Path("materials/materials_openpbr.scn")
REGIONS = [
    ("Scratched metal", 210, 190), ("Rock", 470, 190), ("Painted wood", 730, 190), ("Orange", 990, 190),
    ("Brick", 210, 450), ("Metal plates", 470, 450), ("Mirror", 730, 450), ("Rusted metal", 990, 450),
    ("Blue plastic", 210, 710), ("Concrete", 470, 710), ("Wood", 730, 710), ("Red", 990, 710),
]
MIRROR = next(i for i, (name, _, _) in enumerate(REGIONS) if name == "Mirror")
OPAQUE = [i for i in range(len(REGIONS)) if i != MIRROR]


def capture(args, variant):
    data = json.loads((args.directory / "control_src" / GRID).read_text())
    materials = [o["materials"][0] for o in data["objects"]]
    if variant == "no-mirror":
        mirror, = (i for i, m in enumerate(materials) if m["blend_mode"] == "alpha")
        node, = (n for n in data["nodes"] if n["components"][2] == mirror)
        node["disabled"] = True
    elif variant == "no-orm":
        maps = [t for m in materials for t in m.get("textures", [])
                if t["name"] == "uOcclusionRoughnessMetalnessMap" and "path" in t]
        if len(maps) != 9:
            raise ValueError("Expected nine ORM maps")
        for tex in maps:
            del tex["path"]
    with tempfile.TemporaryDirectory() as work:
        source, compiled, renders = (Path(work) / name for name in ("source", "compiled", "renders"))
        (source / GRID).parent.mkdir(parents=True)
        (source / GRID).write_text(json.dumps(data, indent=2))
        subprocess.run([args.assetc, source, compiled, "-api", "MTL", "-platform", "osx"], check=True)
        # Last folder added has priority. Override only the scene, reuse the compiled tutorial assets.
        mount = 'assert(require("harfang").AddAssetsFolder("tutorials/resources_compiled"))'
        subprocess.run([args.lua, "-e", mount, "tutorials/scene_openpbr.lua", compiled, renders],
                       cwd=ROOT, check=True)
        for mode in ("forward", "aaa"):
            shutil.copyfile(renders / f"grid-openpbr-{mode}.png", args.directory / f"grid-openpbr-{variant}-{mode}.png")


def read(path):
    with Image.open(path) as image:
        if image.size != (1200, 900) or image.mode != "RGB":
            raise ValueError(f"Expected a 1200 x 900 RGB capture in {path}")
        return np.asarray(image, dtype=np.float64)


def crops(image):
    return np.stack([image[y-32:y+32, x-32:x+32] for _, x, y in REGIONS])


def median(image):
    return np.median(image, axis=(0, 1)).tolist()


def compare_tutorial(grid):
    """Keep the original spot + HDR review separate from matched lighting tests."""
    reference = grid("cycles-tutorial")
    y, x = np.ogrid[-96:96, -96:96]
    disk = x*x + y*y < 96**2
    print("Spot + HDR, mean absolute RGB error against Cycles in 8-bit codes")
    print("Region\tForward original\tForward single\tForward compensated\tAAA original\tAAA single\tAAA compensated")
    errors = []
    for mode in ("forward", "aaa"):
        for prefix in ("before-", "single-", ""):
            diff = np.abs(grid(f"openpbr-{prefix}{mode}") - reference)
            errors.append([diff[y-96:y+96, x-96:x+96][disk].mean() for _, x, y in REGIONS])
    by_region = np.asarray(errors).T
    for (name, _, _), row in zip(REGIONS, by_region):
        print(name, *(f"{value:.3f}" for value in row), sep="\t")
    print("Opaque only", *(f"{value:.3f}" for value in by_region[OPAQUE].mean(axis=0)), sep="\t")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", nargs="?", type=Path, default=ROOT / "specifications/img")
    parser.add_argument("--capture", action="store_true", help="Run the tutorial and both negative controls")
    parser.add_argument("--tutorial", action="store_true", help="Compare the stored spot + HDR grids before and after calibration")
    parser.add_argument("--lua", default="lua")
    parser.add_argument("--assetc", default="assetc")
    parser.add_argument("--repeat", type=Path, help="Second Cycles direct-light PNG")
    args = parser.parse_args()
    args.directory = args.directory.resolve()
    if args.capture:
        for variant in ("direct", "no-mirror", "no-orm"):
            capture(args, variant)

    def grid(name):
        return read(args.directory / f"grid-{name}.png")

    if args.tutorial:
        compare_tutorial(grid)

    reference = crops(grid("cycles-direct"))
    candidates = {mode: crops(grid(f"openpbr-direct-{mode}")) for mode in ("forward", "aaa")}
    candidates["eevee"] = crops(grid("eevee-direct"))
    if args.repeat:
        candidates["repeat"] = crops(read(args.repeat))
    errors = {key: np.abs(reference - value).mean(axis=(1, 2, 3)) for key, value in candidates.items()}
    print("Mean absolute RGB error against Cycles in 8-bit codes")
    print("Region", *errors, sep="\t")
    for i, (name, _, _) in enumerate(REGIONS):
        print(name, *(f"{value[i]:.3f}" for value in errors.values()), sep="\t")
    print("Opaque only", *(f"{value[OPAQUE].mean():.3f}" for value in errors.values()), sep="\t")
    for name, patches in {"cycles": reference, **candidates}.items():
        print(name, "mirror center median", median(patches[MIRROR]))
    if args.capture:
        for mode in ("forward", "aaa"):
            patch = np.s_[477:501, 719:743]  # 24 x 24 below the specular peak
            print(mode, "background", median(grid(f"openpbr-no-mirror-{mode}")[patch]),
                  "covered", median(grid(f"openpbr-direct-{mode}")[patch]))
            missing = np.abs(reference - crops(grid(f"openpbr-no-orm-{mode}")))[OPAQUE].mean()
            print(mode, "missing ORM maps", f"{missing:.3f}")
            if missing <= errors[mode][OPAQUE].mean():
                raise RuntimeError(f"{mode} comparison did not detect the missing maps")


if __name__ == "__main__":
    main()
