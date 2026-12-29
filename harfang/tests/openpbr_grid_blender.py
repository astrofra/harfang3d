"""Rebuild the HARFANG tutorial grid in Blender with native OpenPBR nodes.

blender -b --factory-startup --python-exit-code 1 -P harfang/tests/openpbr_grid_blender.py -- OUTPUT [--direct]
See specifications/ROADMAP_OPENPBR_SHADER.md for the two lighting setups.
"""

import argparse
import json
import math
import struct
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

ASSETS = Path(__file__).resolve().parents[2] / "tutorials" / "resources"
GRID = Path("materials/materials_openpbr.scn")
# HARFANG looks along +Z with +Y up. Blender uses +Z up and the camera looks along local -Z.
BASIS = Matrix(((1, 0, 0), (0, 0, 1), (0, 1, 0)))
CAMERA = Matrix.Diagonal((1, 1, -1))


def transform(trs, optical=False):
    if trs["parent"] is not None:
        raise ValueError("This fixture expects unparented objects")
    x, y, z = map(math.radians, trs["rot"])
    rotation = Matrix.Rotation(y, 3, 'Y') @ Matrix.Rotation(x, 3, 'X') @ Matrix.Rotation(z, 3, 'Z')
    local = CAMERA if optical else Matrix.Diagonal(trs["scl"]) @ BASIS
    matrix = (BASIS @ rotation @ local).to_4x4()
    matrix.translation = BASIS @ Vector(trs["pos"])
    return matrix


def read_mesh(path):
    """Read only the two static, triangulated v0 Geometry files used by this test."""
    with path.open('rb') as f:
        def array(fmt):
            count, = struct.unpack('<I', f.read(4))
            item = struct.Struct('<' + fmt)
            return list(item.iter_unpack(f.read(count * item.size)))

        if struct.unpack('<4sBI', f.read(9)) != (b'HGFF', 0x20, 0):
            raise ValueError(f"Expected HARFANG Geometry v0 in {path}")
        vertices, polygons, indices, normals = array('3f'), array('2B'), array('I'), array('3f')
        array('4f')  # vertex colors
        array('6f')  # Blender derives its tangent frame from UV0 and the split normals
        uv = array('2f')

    if not (all(p == (3, 0) for p in polygons) and
            len(indices) == len(normals) == len(uv) == 3 * len(polygons)):
        raise ValueError(f"Expected one triangulated material with normals and UV0 in {path}")
    # Reversing winding compensates for the change in handedness. Keep all corner attributes together.
    corners = [i + j for i in range(0, len(indices), 3) for j in (0, 2, 1)]
    faces = [tuple(indices[j][0] for j in corners[i:i+3]) for i in range(0, len(corners), 3)]
    mesh = bpy.data.meshes.new(path.stem)
    mesh.from_pydata([BASIS @ Vector(v) for v in vertices], [], faces, shade_flat=False)
    layer = mesh.uv_layers.new(name="UV0")
    for loop, corner in zip(layer.uv, corners):
        u, v = uv[corner]
        loop.vector = (u, 1 - v)
    mesh.normals_split_custom_set([BASIS @ Vector(normals[j]) for j in corners])
    mesh.update()
    return mesh


def material(name, source):
    if source["program"] != "core/shader/openpbr.hps":
        raise ValueError(f"{name} must use openpbr.hps")
    values = {v["name"]: v["value"] for v in source["values"]}
    maps = {m["name"]: m["path"] for m in source.get("textures", []) if m.get("path")}
    mat = bpy.data.materials.new(name)
    tree = mat.node_tree
    tree.nodes.clear()
    link = tree.links.new

    def add(kind, x, y):
        node = tree.nodes.new("ShaderNode" + kind)
        node.location = (x, y)
        return node

    def image(key, y, space):
        tex = add("TexImage", -920, y)
        tex.image = bpy.data.images.load(str(ASSETS / maps[key]), check_existing=True)
        tex.image.colorspace_settings.name = space
        return tex.outputs["Color"]

    bsdf = add("BsdfOpenPBR", 0, 400)
    link(bsdf.outputs["BSDF"], add("OutputMaterial", 360, 400).inputs["Surface"])
    inputs = bsdf.inputs
    base = values["uOpenPBRBaseColor"]
    weight, diffuse, metal, _ = values["uOpenPBRBase"]
    spec, rough, ior, _ = values["uOpenPBRSpecular"]
    inputs["Base Weight"].default_value = weight
    inputs["Base Color"].default_value = (*base[:3], 1)
    inputs["Base Diffuse Roughness"].default_value = diffuse
    inputs["Base Metalness"].default_value = metal
    inputs["Geometry Opacity"].default_value = base[3]
    if base[3] < 1 and source["face_culling"] == "cw":
        # A camera ray crosses this closed sphere twice. HARFANG only draws the front surface.
        opacity = add("Math", -330, -660)
        opacity.operation = 'MULTIPLY_ADD'
        opacity.label = "One visible layer"
        opacity.inputs[1].default_value = -base[3]
        opacity.inputs[2].default_value = base[3]
        link(add("NewGeometry", -610, -660).outputs["Backfacing"], opacity.inputs[0])
        link(opacity.outputs[0], inputs["Geometry Opacity"])
    inputs["Specular Weight"].default_value = spec
    inputs["Specular IOR"].default_value = ior
    inputs["Specular Roughness"].default_value = rough
    inputs["Specular Color"].default_value = values["uOpenPBRSpecularColor"]
    if values["uOpenPBREmission"][3] != 0:
        raise ValueError("This fixture assumes non-emissive materials")
    if "uBaseOpacityMap" in maps:
        # All ten maps are opaque. The shader replaces the RGB constant with the decoded texture.
        link(image("uBaseOpacityMap", 450, "sRGB"), inputs["Base Color"])
    if "uOcclusionRoughnessMetalnessMap" in maps:
        split = add("SeparateColor", -430, 80)
        link(image("uOcclusionRoughnessMetalnessMap", 90, "Non-Color"), split.inputs[0])
        link(split.outputs["Green"], inputs["Specular Roughness"])
        link(split.outputs["Blue"], inputs["Base Metalness"])
        # Red is HARFANG's occlusion multiplier on indirect light only. Do not bake it into base color.
    if "uNormalMap" in maps:
        flip = add("VectorMath", -600, -310)
        flip.operation = 'MULTIPLY_ADD'
        flip.label = "Flip Y with UV0 V"
        flip.inputs[1].default_value = (1, -1, 1)
        flip.inputs[2].default_value = (0, 1, 0)
        link(image("uNormalMap", -270, "Non-Color"), flip.inputs[0])
        normal = add("NormalMap", -330, -310)
        normal.uv_map = "UV0"
        link(flip.outputs[0], normal.inputs["Color"])
        link(normal.outputs["Normal"], inputs["Geometry Normal"])
    return mat


def probe_settings(env):
    # Older tutorial scenes stored both map names directly under environment.
    return env.get("probe", env)


def world(scene, env, direct):
    tree = scene.world.node_tree
    background = tree.nodes.get("Background")
    if direct:
        background.inputs["Strength"].default_value = 0
        return
    probe = probe_settings(env)["radiance_map"].removesuffix(".radiance")
    tex = tree.nodes.new("ShaderNodeTexEnvironment")
    tex.location = (-540, 300)
    tex.image = bpy.data.images.load(str(ASSETS / probe))
    # cmft longitude is atan2(hg.x, hg.z), with north at +hg.y.
    rotate = tree.nodes.new("ShaderNodeVectorRotate")
    rotate.rotation_type = 'Z_AXIS'
    rotate.inputs["Angle"].default_value = -math.pi / 2
    rotate.location = (-790, 300)
    coord = tree.nodes.new("ShaderNodeTexCoord")
    coord.location = (-1030, 300)
    tree.links.new(coord.outputs["Generated"], rotate.inputs["Vector"])
    tree.links.new(rotate.outputs[0], tex.inputs["Vector"])
    tree.links.new(tex.outputs["Color"], background.inputs["Color"])
    background.inputs["Strength"].default_value = 1


def lighting(lamp, trs, light, direct):
    if direct:
        lamp.angle, lamp.energy, lamp.use_shadow = 0, 1, False
        # Generate the corresponding HARFANG overlay from the exact same fixture.
        trs["rot"] = [0, 0, 0]
        light.update(type="linear", shadow_type="none", diffuse=[255] * 4, specular=[255] * 4)
    else:
        color = [c / 255 for c in light["diffuse"][:3]]
        lamp.color = [c / max(color) for c in color]
        lamp.spot_size = 2 * light["outer_angle"]
        lamp.spot_blend = ((math.cos(light["inner_angle"]) - math.cos(light["outer_angle"])) /
                           (1 - math.cos(light["outer_angle"])))
        lamp.shadow_soft_size = 0
        # The tutorial uses an achromatic specular color, black in earlier captures.
        lamp.specular_factor = max(light["specular"][:3]) / 255 * light.get("specular_intensity", 1)
        # Match the HG incident intensity at the grid origin only. Cycles uses inverse square falloff.
        lamp.energy = 4 * math.pi * Vector(trs["pos"]).length_squared * max(color)


def build(scene, data, direct):
    world(scene, data["environment"], direct)
    meshes = {}
    for node in data["nodes"]:
        # Studio can append a Gaussian splat slot after the rigid body.
        ti, ci, oi, li = node["components"][:4]
        trs = data["transforms"][ti]
        if ci < len(data["cameras"]):
            camera = data["cameras"][ci]
            item = bpy.data.cameras.new("Tutorial camera")
            item.sensor_fit = 'VERTICAL'
            item.lens = item.sensor_height / (2 * math.tan(camera["fov"] / 2))
            item.clip_start, item.clip_end = camera["zrange"]["znear"], camera["zrange"]["zfar"]
        elif li < len(data["lights"]):
            item = bpy.data.lights.new("Unit sun" if direct else "Tutorial spot", 'SUN' if direct else 'SPOT')
            lighting(item, trs, data["lights"][li], direct)
        else:
            source = data["objects"][oi]
            if source["name"] not in meshes:
                mesh = read_mesh(ASSETS / source["name"])
                mesh.materials.append(None)
                meshes[source["name"]] = mesh
            item = meshes[source["name"]]
        obj = bpy.data.objects.new(node["name"], item)
        scene.collection.objects.link(obj)
        obj.matrix_world = transform(trs, obj.type in {'LIGHT', 'CAMERA'})
        if obj.type == 'CAMERA':
            scene.camera = obj
        elif obj.type == 'LIGHT':
            obj.visible_glossy = direct or item.specular_factor > 0
        else:
            src = source["materials"][0]
            obj.material_slots[0].link = 'OBJECT'
            obj.material_slots[0].material = material(obj.name, src)
            if direct:
                # AO is a multiplier on all indirect terms in openpbr_fs.sc, including SSR.
                next(v for v in src["values"] if v["name"] == "uOpenPBRBase")["value"][3] = 0
    bpy.context.view_layer.update()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--direct", action="store_true", help="Use one unshadowed, unit white directional light")
    parser.add_argument("--engine", choices=("cycles", "eevee"), default="cycles")
    parser.add_argument("--samples", type=int, help="Defaults to 128 for Cycles and 64 for EEVEE")
    parser.add_argument("--seed", type=int, default=0)
    if not bpy.app.background or "--" not in sys.argv:
        parser.error("Run from the command line in background mode with -- OUTPUT")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    if args.samples is None:
        args.samples = 128 if args.engine == "cycles" else 64
    if args.samples < 1:
        parser.error("--samples must be positive")
    if not hasattr(bpy.types, "ShaderNodeBsdfOpenPBR"):
        raise RuntimeError("A Blender build with the OpenPBR BSDF node is required (tested with 5.4 alpha)")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    tag = "grid-" + args.engine + ("-direct" if args.direct else "-tutorial")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.world = bpy.data.worlds.new("Grid world")
    scene.render.engine = 'CYCLES' if args.engine == "cycles" else 'BLENDER_EEVEE'
    scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = 1200, 900, 100
    scene.render.dither_intensity = 0
    scene.render.film_transparent = False
    scene.view_settings.view_transform = 'Raw'
    scene.view_settings.gamma = 2.2
    scene.view_settings.exposure = 0
    scene.cycles.device = 'CPU'
    scene.cycles.samples, scene.cycles.seed = args.samples, args.seed
    scene.eevee.taa_render_samples = args.samples
    scene.cycles.use_adaptive_sampling = False
    # Keep the measurement path free of denoising. The multi-bounce shot is for visual review.
    scene.cycles.use_denoising = not args.direct
    scene.cycles.max_bounces = 0 if args.direct else 4
    data = json.loads((ASSETS / GRID).read_text())
    build(scene, data, args.direct)
    if args.direct:
        overlay = out / "control_src" / GRID
        overlay.parent.mkdir(parents=True, exist_ok=True)
        overlay.write_text(json.dumps(data, indent=2))
    for area in bpy.context.screen.areas:
        if area.type == 'VIEW_3D':
            area.spaces.active.region_3d.view_perspective = 'CAMERA'
            area.spaces.active.overlay.show_overlays = False
    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=str(out / (tag + ".blend")))
    bpy.ops.render.render()
    result = bpy.data.images["Render Result"]
    settings = scene.render.image_settings
    settings.file_format, settings.color_mode, settings.color_depth = 'OPEN_EXR', 'RGB', '32'
    result.save_render(str(out / (tag + ".exr")), scene=scene)
    settings.file_format, settings.color_mode, settings.color_depth = 'PNG', 'RGB', '8'
    result.save_render(str(out / (tag + ".png")), scene=scene)
    print("Saved", out / tag, bpy.app.version_string, bpy.app.build_hash.decode())


if __name__ == "__main__":
    main()
