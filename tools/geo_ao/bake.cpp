#include "bake.h"
#include "surface.h"
#include "engine/geometry.h"
#include "engine/picture.h"
#include "sdf/bake_ao.h"
#include "sdf/uv_unwrap.h"

#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>

namespace {
sdf::Vec3 ToSdf(const hg::Vec3 &v) { return {v.x, v.y, v.z}; }

template <class T> void Append(std::vector<T> &dst, const std::vector<T> &src, size_t i) {
	if (!src.empty())
		dst.push_back(src[i]);
}

// A chart seam can cross the interior of a polygon. Use GeometryToModel's fan
// before unwrapping so each triangle corner can store its own atlas coordinates.
hg::Geometry Triangulate(const hg::Geometry &src) {
	hg::Geometry dst;
	dst.vtx = src.vtx;
	dst.skin = src.skin; // indexed by position in PreparePolygonVertex
	dst.bind_pose = src.bind_pose;
	size_t base = 0;
	for (const auto &pol : src.pol) {
		if (pol.vtx_count < 3)
			throw std::runtime_error("Expected polygons with at least three vertices");
		for (size_t j = 1; j + 1 < pol.vtx_count; ++j) {
			dst.pol.push_back({3, pol.material});
			for (size_t i : {base, base + j, base + j + 1}) {
				Append(dst.binding, src.binding, i);
				Append(dst.normal, src.normal, i);
				Append(dst.color, src.color, i);
				Append(dst.tangent, src.tangent, i);
				for (size_t channel = 0; channel < src.uv.size(); ++channel)
					if (channel != 1)
						Append(dst.uv[channel], src.uv[channel], i);
			}
		}
		base += pol.vtx_count;
	}
	return dst;
}

sdf::Mesh MakeMesh(const hg::Geometry &geo) {
	sdf::Mesh mesh;
	mesh.vertices.reserve(geo.binding.size());
	mesh.triangles.reserve(geo.pol.size());
	const auto normals = hg::ComputePolygonNormal(geo);
	for (size_t i = 0; i < geo.pol.size(); ++i) {
		const auto first = uint32_t(i * 3);
		for (auto j = first; j < first + 3; ++j) {
			const auto p = ToSdf(geo.vtx[geo.binding[j]]);
			auto n = ToSdf(geo.normal.empty() ? normals[i] : geo.normal[j]);
			if (sdf::length_squared(n) < 1.e-12f)
				n = ToSdf(normals[i]);
			if (!std::isfinite(sdf::length_squared(p)) || !std::isfinite(sdf::length_squared(n)))
				throw std::runtime_error("Invalid position or normal");
			mesh.vertices.push_back({p, sdf::normalized(n), {}});
		}
		mesh.triangles.push_back({first, first + 1, first + 2, geo.pol[i].material});
	}
	return mesh;
}

void Unwrap(hg::Geometry &geo, sdf::Mesh &mesh, const BakeSettings &settings) {
	sdf::UvUnwrapSettings uv;
	uv.resolution = settings.size;
	uv.padding = settings.padding;
	sdf::Mesh atlas;
	sdf::UvUnwrapResult result;
	std::string error;
	if (!sdf::unwrap_mesh_uvs(mesh, uv, &atlas, &result, &error))
		throw std::runtime_error(error);
	if (result.atlas_count != 1 || atlas.triangles.size() != mesh.triangles.size())
		throw std::runtime_error("Expected one atlas with all faces. Check for degenerate triangles or increase --size");

	// The unwrapper welds positions. Copy only UVs back to the original corners
	// to keep normal discontinuities for the ray origins and shading.
	for (size_t i = 0; i < atlas.triangles.size(); ++i) {
		const auto &t = atlas.triangles[i];
		if (t.uv_chart_id < 0)
			throw std::runtime_error("Triangle without a chart. Check for zero-area faces");
		mesh.triangles[i].uv_chart_id = t.uv_chart_id;
		for (auto idx : {t.i0, t.i1, t.i2}) {
			const auto &v = atlas.vertices.at(idx);
			auto &corner = mesh.vertices.at(geo.uv[1].size());
			// Welding averages positions in single precision, including
			// repeated corners far from the model origin.
			const float tolerance = 2 * uv.epsilon + 2.e-6f * sdf::length(corner.position);
			if (sdf::length_squared(corner.position - v.position) > tolerance * tolerance)
				throw std::runtime_error("Unexpected corner order after unwrapping");
			if (!(v.uv0.x >= 0 && v.uv0.x <= 1 && v.uv0.y >= 0 && v.uv0.y <= 1))
				throw std::runtime_error("UV outside the atlas");
			corner.uv0 = v.uv0;
			geo.uv[1].emplace_back(v.uv0.x, v.uv0.y);
		}
	}
	std::cout << geo.pol.size() << " triangles, " << result.chart_count << " charts, ";
}
} // namespace

void Bake(const std::filesystem::path &input, const std::filesystem::path &output, const std::filesystem::path &png, const BakeSettings &settings) {
	const auto src = hg::LoadGeometryFromFile(input.string().c_str());
	if (src.pol.empty() || !hg::Validate(src))
		throw std::runtime_error("Expected a valid source .geo file");
	if (!src.skin.empty() && src.skin.size() != src.vtx.size())
		throw std::runtime_error("Invalid skin weight count");
	if (!src.uv[1].empty() && !settings.replace_uv1)
		throw std::runtime_error("UV1 already exists. Pass --replace-uv1 to replace it");

	auto geo = Triangulate(src);
	auto mesh = MakeMesh(geo);
	Unwrap(geo, mesh, settings);
	if (!hg::Validate(geo))
		throw std::runtime_error("Invalid output geometry");

	sdf::AoBakeSettings ao;
	sdf::AoRaster raster;
	if (settings.surface)
		ao.raster = &raster;
	ao.width = ao.height = settings.size;
	ao.min_ao_samples = std::min(settings.samples, 12);
	ao.max_ao_samples = settings.samples;
	ao.ao_max_distance = settings.distance;
	ao.flip_v = false; // HARFANG samples PNG row zero at v = 0.
	ao.dilation_passes = settings.padding + 2;
	sdf::Rgb8Image image;
	sdf::AoBakeResult result;
	std::string error;
	const auto scene = sdf::build_ray_scene(mesh);
	if (!sdf::bake_ambient_occlusion_texture(mesh, scene, ao, &image, &result, &error))
		throw std::runtime_error(error);
	if (!result.baked_texels)
		throw std::runtime_error("No covered texels");
	if (settings.surface)
		BakeSurface(mesh, scene, raster, settings, image);
	const hg::Picture picture(image.pixels.data(), image.width, image.height, hg::PF_RGB24);
	if (!hg::SavePNG(picture, png.string().c_str()) || !hg::SaveGeometryToFile(output.string().c_str(), geo))
		throw std::runtime_error("Failed to write PNG or geometry");
	std::cout << result.baked_texels << " texels, " << result.ao_ray_count << " AO rays\n";
}
