#include "bake.h"
#include "surface.h"
#include "engine/geometry.h"
#include "engine/picture.h"
#include "sdf/bake_ao.h"
#include "sdf/uv_unwrap.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
#include <map>
#include <numeric>
#include <stdexcept>

namespace {
sdf::Vec3 ToSdf(const hg::Vec3 &v) { return {v.x, v.y, v.z}; }

hg::Geometry Load(const std::filesystem::path &input) {
	if (input.extension() != ".geo" || !std::filesystem::is_regular_file(input))
		throw std::runtime_error("Missing input geometry");
	auto geo = hg::LoadGeometryFromFile(input.string().c_str());
	if (geo.pol.empty() || !hg::Validate(geo))
		throw std::runtime_error("Expected a valid source .geo file");
	if (!geo.skin.empty() && geo.skin.size() != geo.vtx.size())
		throw std::runtime_error("Invalid skin weight count");
	for (const auto &pol : geo.pol)
		if (pol.vtx_count < 3)
			throw std::runtime_error("Expected polygons with at least three vertices");
	return geo;
}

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
		for (size_t j = 1; j + 1 < pol.vtx_count; ++j) {
			dst.pol.push_back({3, pol.material});
			for (size_t i : {base, base + j, base + j + 1}) {
				Append(dst.binding, src.binding, i);
				Append(dst.normal, src.normal, i);
				Append(dst.color, src.color, i);
				Append(dst.tangent, src.tangent, i);
				for (size_t channel = 0; channel < src.uv.size(); ++channel)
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
	auto &coords = geo.uv.at(settings.uv_channel);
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
			auto &corner = mesh.vertices.at(coords.size());
			// Welding averages positions in single precision, including
			// repeated corners far from the model origin.
			const float tolerance = 2 * uv.epsilon + 2.e-6f * sdf::length(corner.position);
			if (sdf::length_squared(corner.position - v.position) > tolerance * tolerance)
				throw std::runtime_error("Unexpected corner order after unwrapping");
			if (!(v.uv0.x >= 0 && v.uv0.x <= 1 && v.uv0.y >= 0 && v.uv0.y <= 1))
				throw std::runtime_error("UV outside the atlas");
			corner.uv0 = v.uv0;
			coords.emplace_back(v.uv0.x, v.uv0.y);
		}
	}
	std::cout << "Generated UV" << settings.uv_channel << " on " << geo.pol.size() << " triangles, " << result.chart_count << " charts\n";
}

// The denoiser filters within a chart. Reconstruct connected islands without
// repacking them, joining only edges that match in both object and UV space.
void IdentifyCharts(sdf::Mesh &mesh) {
	using Corner = std::array<float, 5>;
	const auto key = [&](uint32_t i) -> Corner {
		const auto &v = mesh.vertices[i];
		return {v.position.x, v.position.y, v.position.z, v.uv0.x, v.uv0.y};
	};
	std::map<std::pair<Corner, Corner>, size_t> edges;
	std::vector<size_t> parent(mesh.triangles.size());
	std::iota(parent.begin(), parent.end(), 0);
	const auto root = [&](size_t i) {
		while (parent[i] != i) {
			parent[i] = parent[parent[i]];
			i = parent[i];
		}
		return i;
	};

	for (size_t i = 0; i < mesh.triangles.size(); ++i) {
		const auto &t = mesh.triangles[i];
		auto prev = key(t.i2);
		for (auto j : {t.i0, t.i1, t.i2}) {
			const auto next = key(j);
			const auto [it, inserted] = edges.emplace(std::minmax(prev, next), i);
			if (!inserted)
				parent[root(i)] = root(it->second);
			prev = next;
		}
	}
	for (size_t i = 0; i < mesh.triangles.size(); ++i)
		mesh.triangles[i].uv_chart_id = static_cast<int>(root(i));
}

void UseExistingUV(const hg::Geometry &geo, sdf::Mesh &mesh, const BakeSettings &settings) {
	const auto &coords = geo.uv.at(settings.uv_channel);
	const auto name = "UV" + std::to_string(settings.uv_channel);
	size_t skipped = 0;
	for (const auto &t : mesh.triangles) {
		bool outside = false;
		for (auto i : {t.i0, t.i1, t.i2}) {
			const auto &uv = coords[i];
			// Exporters can put a border a few float ULPs outside the unit tile.
			constexpr float epsilon = 1.e-6f;
			if (uv.x < -epsilon || uv.x > 1 + epsilon || uv.y < -epsilon || uv.y > 1 + epsilon)
				outside = true;
			mesh.vertices[i].uv0 = {std::clamp(uv.x, 0.f, 1.f), std::clamp(uv.y, 0.f, 1.f)};
		}
		const auto &a = mesh.vertices[t.i0].uv0, &b = mesh.vertices[t.i1].uv0, &c = mesh.vertices[t.i2].uv0;
		// Match the rasterizer's barycentric area threshold.
		const float area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
		if (!outside && std::abs(area) > 1.e-8f)
			continue;

		if (!settings.skip_invalid_uv)
			throw std::runtime_error(name + " triangle " + std::to_string(t.i0 / 3) + (outside ? " is outside [0,1]" : " is degenerate") +
				". Fix the atlas or use --skip-invalid-uv to omit it from the texture");
		// Each triangle has private corners. Collapse only its raster coordinates,
		// preserving the 3D triangle and its index for AO and thickness rays.
		for (auto i : {t.i0, t.i1, t.i2})
			mesh.vertices[i].uv0 = {};
		++skipped;
	}
	if (skipped == mesh.triangles.size())
		throw std::runtime_error(name + " has no usable UV triangles");
	if (skipped)
		std::cerr << "Warning: skipped " << skipped << " invalid " << name << " triangles. They still cast shadows.\n";
	IdentifyCharts(mesh);
	std::cout << "Using existing " << name << " on " << mesh.triangles.size() - skipped << " triangles\n";
}

void BakeTexture(const sdf::Mesh &mesh, const std::filesystem::path &png, const BakeSettings &settings) {
	sdf::AoBakeSettings ao;
	sdf::AoRaster raster;
	if (settings.surface)
		ao.raster = &raster;
	ao.width = ao.height = settings.size;
	ao.min_ao_samples = std::min(settings.samples, 12);
	ao.max_ao_samples = settings.samples;
	ao.ao_max_distance = settings.distance;
	ao.flip_v = false; // HARFANG samples PNG row zero at v = 0.
	ao.dilation_passes = settings.dilation < 0 ? settings.padding + 2 : settings.dilation;
	sdf::Rgb8Image image;
	sdf::AoBakeResult result;
	std::string error;
	const auto scene = sdf::build_ray_scene(mesh);
	if (!sdf::bake_ambient_occlusion_texture(mesh, scene, ao, &image, &result, &error))
		throw std::runtime_error(error);
	if (!result.baked_texels)
		throw std::runtime_error("No covered texels");
	if (result.overlap_count)
		std::cerr << "Warning: UV" << settings.uv_channel << " has " << result.overlap_count
				  << " overlapping texel samples. Only one surface can be stored per texel.\n";
	if (settings.surface)
		BakeSurface(mesh, scene, raster, settings, image);
	const hg::Picture picture(image.pixels.data(), image.width, image.height, hg::PF_RGB24);
	if (!hg::SavePNG(picture, png.string().c_str()))
		throw std::runtime_error("Failed to write PNG");
	std::cout << result.baked_texels << " texels, " << result.ao_ray_count << " AO rays\n";
}

void WriteGeometry(const hg::Geometry &geo, const std::filesystem::path &output, int channel) {
	if (channel == 0 && !geo.tangent.empty())
		std::cerr << "Warning: UV0 changed. Check normal maps and tangent frames against the new UVs.\n";
	if (!hg::Validate(geo) || !hg::SaveGeometryToFile(output.string().c_str(), geo))
		throw std::runtime_error("Failed to write valid geometry");
}
} // namespace

void ListUV(const std::filesystem::path &input) {
	const auto geo = Load(input);
	for (size_t i = 0; i < geo.uv.size(); ++i) {
		const auto &coords = geo.uv[i];
		std::cout << "UV" << i << ": ";
		if (coords.empty()) {
			std::cout << "empty\n";
			continue;
		}
		auto lo = coords.front(), hi = lo;
		bool finite = true;
		for (const auto &uv : coords) {
			finite = finite && std::isfinite(uv.x) && std::isfinite(uv.y);
			lo.x = std::min(lo.x, uv.x);
			lo.y = std::min(lo.y, uv.y);
			hi.x = std::max(hi.x, uv.x);
			hi.y = std::max(hi.y, uv.y);
		}
		std::cout << coords.size() << " corners, ";
		if (finite)
			std::cout << "U [" << lo.x << ", " << hi.x << "], V [" << lo.y << ", " << hi.y << "]\n";
		else
			std::cout << "non-finite coordinates\n";
	}
}

void Bake(const std::filesystem::path &input, const std::filesystem::path &output, const std::filesystem::path &png, const BakeSettings &settings) {
	auto geo = Load(input);
	const int channel = settings.uv_channel;
	const bool write_uv = settings.operation != Operation::BakeOnly;
	const bool generate = write_uv && !settings.copy_uv_from;
	if (write_uv && !geo.uv.at(channel).empty() && !settings.replace_uv)
		throw std::runtime_error("UV" + std::to_string(channel) + " already exists. Use --bake-only to reuse it or --replace-uv to overwrite it");

	if (generate) {
		geo.uv[channel].clear();
	} else {
		const int source = settings.copy_uv_from.value_or(channel);
		if (geo.uv.at(source).empty())
			throw std::runtime_error("UV" + std::to_string(source) + " is empty. Use --list-uv to inspect available channels");
		for (const auto &uv : geo.uv[source])
			if (!std::isfinite(uv.x) || !std::isfinite(uv.y))
				throw std::runtime_error("UV" + std::to_string(source) + " contains non-finite coordinates");
		if (settings.copy_uv_from) {
			geo.uv[channel] = geo.uv[source];
			// A direct copy keeps even n-gons intact. Only the ray tracer needs triangles.
			WriteGeometry(geo, output, channel);
			std::cout << "Copied UV" << source << " to UV" << channel << '\n';
			if (settings.operation == Operation::UVOnly)
				return;
		}
	}

	if (geo.binding.size() != 3 * geo.pol.size())
		geo = Triangulate(geo);
	auto mesh = MakeMesh(geo);
	if (generate) {
		Unwrap(geo, mesh, settings);
		WriteGeometry(geo, output, channel);
	} else
		UseExistingUV(geo, mesh, settings);

	if (settings.operation != Operation::UVOnly)
		BakeTexture(mesh, png, settings);
}
