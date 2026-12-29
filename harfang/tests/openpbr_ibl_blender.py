"""Generate HDR references for openpbr_ibl.lua using Blender's native OpenPBR node.

blender -b --factory-startup --python-exit-code 1 -P harfang/tests/openpbr_ibl_blender.py -- OUTPUT
"""
import argparse
import json
from pathlib import Path
import shutil
import sys

import bpy
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from openpbr_grid_blender import ASSETS, GRID, build, probe_settings

# Use interleaved roughness values for a separate validation render.
TRAIN = (0, .05, .1, .15, .2, .25, .3, .4, .5, .6, .8, 1)
VALIDATE = (.025, .075, .125, .175, .225, .275, .35, .45, .55, .65, .75, .9)


def probe_sources(directory):
    """Keep the original pixels and assetc flags. Change only the face size."""
    src = ASSETS / "core/pbr/probe.hdr"
    meta = json.loads(src.with_suffix(".hdr.meta").read_text())
    target = directory / "probes/core/pbr"
    target.mkdir(parents=True, exist_ok=True)
    for size in (64, 128, 512, 1024):
        hdr = target / f"probe{size}.hdr"
        shutil.copyfile(src, hdr)
        meta["profiles"]["default"]["max-probe-size"] = size
        hdr.with_suffix(".hdr.meta").write_text(json.dumps(meta, indent=2))


def fixture(probe, roughness):
    data = json.loads((ASSETS / GRID).read_text())
    probe_settings(data["environment"])["radiance_map"] = f"core/pbr/{probe}.hdr.radiance"
    objects = data["objects"]
    nodes = data["nodes"]
    camera, = (n for n in nodes if n["components"][1] == 0)
    spheres = [n for n in nodes if n["components"][2] < len(objects)
               and objects[n["components"][2]]["name"] == "materials/sphere.geo"]
    assert len(spheres) == len(roughness)
    data["nodes"] = [camera, *spheres]
    data["transforms"][camera["components"][0]]["rot"] = [0, 0, 0]
    for i, (node, r) in enumerate(zip(spheres, roughness)):
        node["name"] = f"Metal {r:.3f}"
        tr = data["transforms"][node["components"][0]]
        tr.update(pos=[i % 4 - 1.5, 1 - i // 4, 0], rot=[0, 0, 0], scl=[.9] * 3)
        mat = objects[node["components"][2]]["materials"][0]
        mat.update(textures=[], blend_mode="opaque")
        values = {v["name"]: v for v in mat["values"]}
        values["uOpenPBRBaseColor"]["value"] = [.6, .6, .6, 1]
        values["uOpenPBRBase"]["value"] = [1, 0, 1, 1]
        values["uOpenPBRSpecular"]["value"] = [1, r, 1.5, 0]
    return data


def render(directory, probe, roughness, samples, seed):
    name = probe + ("-test" if roughness == VALIDATE else "-train")
    out = directory / name
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.world = bpy.data.worlds.new("HDR probe")
    scene.render.engine = 'CYCLES'
    scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = 600, 450, 100
    scene.render.dither_intensity = 0
    scene.render.film_transparent = True
    scene.view_settings.view_transform = 'Raw'
    scene.view_settings.gamma = 2.2
    scene.cycles.device = 'CPU'
    scene.cycles.samples, scene.cycles.seed = samples, seed
    scene.cycles.max_bounces = 1
    scene.cycles.use_denoising = scene.cycles.use_adaptive_sampling = False
    build(scene, fixture(probe, roughness), False)
    for obj in scene.objects:
        if obj.type == 'MESH':
            # Only camera rays should hit the spheres. Reflections see the unoccluded HDR world.
            obj.visible_glossy = obj.visible_diffuse = obj.visible_shadow = False
    bpy.ops.render.render()
    result = bpy.data.images["Render Result"]
    settings = scene.render.image_settings
    settings.file_format, settings.color_mode, settings.color_depth = 'OPEN_EXR', 'RGB', '32'
    result.save_render(str(out) + ".exr", scene=scene)
    settings.file_format, settings.color_mode, settings.color_depth = 'PNG', 'RGB', '8'
    result.save_render(str(out) + ".png", scene=scene)
    # PFM is uncompressed, bottom-up little-endian RGB. Lua can read it without an EXR dependency.
    image = bpy.data.images.load(str(out) + ".exr")
    width, height = image.size
    pixels = np.empty((height, width, 4), dtype=np.float32)
    image.pixels.foreach_get(pixels.ravel())
    rgb = pixels[:, :, :3]
    assert np.isfinite(rgb).all() and np.max(rgb) > 0
    with out.with_suffix(".pfm").open("wb") as file:
        file.write(f"PF\n{width} {height}\n-1.0\n".encode())
        file.write(rgb.astype("<f4").tobytes())
    out.with_suffix(".txt").write_text(" ".join(map(str, roughness)) + "\n")
    print(name, "reference", bpy.app.build_hash.decode(), samples, seed, "peak", rgb.max(), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--samples", type=int, default=256)
    parser.add_argument("--seed", type=int, default=0)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    if not bpy.app.background or not hasattr(bpy.types, "ShaderNodeBsdfOpenPBR"):
        parser.error("Use Blender in background mode with native OpenPBR support")
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    probe_sources(args.output)
    for probe, values in (("probe", TRAIN), ("probe", VALIDATE), ("blue_sky", VALIDATE)):
        render(args.output, probe, values, args.samples, args.seed)
