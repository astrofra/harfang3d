#include "surface.h"

#include <algorithm>
#include <cmath>

namespace {
using sdf::Vec3;

unsigned char Encode(float value) {
	return static_cast<unsigned char>(std::clamp(value, 0.f, 1.f) * 255.f + 0.5f);
}

// A pair of grazing rays measures the local bend on either side of the
// tangent plane. A ridge has an exit below the surface, a recess a hit above.
// Weight the change in normal by proximity and ignore parallel layers.
float Bend(const sdf::RayScene &scene, Vec3 p, Vec3 n, Vec3 tangent, float radius, float offset) {
	const auto probe = [&](float side) {
		const Vec3 dir = normalized(tangent + n * (0.25f * side));
		sdf::RayHit hit;
		if (!intersect_ray(scene, {p + n * (offset * side), dir}, radius, &hit))
			return 0.f;
		const float angle = 1.f - std::abs(dot(n, hit.geometric_normal));
		return (1.f - hit.t / radius) * std::sqrt(std::max(0.f, angle));
	};
	return probe(-1.f) - probe(1.f);
}

// Use the original oriented face normals. The BVH hit normals always face the ray.
// A missing exit (including an open sheet) is opaque at the requested scale.
float Thickness(const sdf::RayScene &scene, const std::vector<Vec3> &normals, Vec3 origin, Vec3 n, Vec3 direction, float distance, float offset) {
	sdf::RayHit hit;
	const float axial = -dot(n, direction);
	if (!intersect_ray(scene, {origin, direction}, distance / axial, &hit) || dot(normals[hit.triangle_index], direction) <= 0.f)
		return 1.f;
	return std::min(1.f, (hit.t * axial + offset) / distance);
}
} // namespace

void BakeSurface(const sdf::Mesh &mesh, const sdf::RayScene &scene, const sdf::AoRaster &raster, const BakeSettings &settings, sdf::Rgb8Image &image) {
	std::vector<Vec3> normals;
	normals.reserve(mesh.triangles.size());
	for (const auto &t : mesh.triangles) {
		const auto &a = mesh.vertices[t.i0], &b = mesh.vertices[t.i1], &c = mesh.vertices[t.i2];
		const Vec3 n = normalized(cross(b.position - a.position, c.position - a.position));
		normals.push_back(dot(n, a.normal + b.normal + c.normal) < 0.f ? -n : n);
	}

	const float radius = settings.curvature_radius, distance = settings.thickness_distance;
	const float offset = std::min(radius, distance) * 0.0002f;
	const int count = image.width * image.height;
#ifdef _OPENMP
#pragma omp parallel for schedule(dynamic, 256)
#endif
	for (int i = 0; i < count; ++i) {
		const int triangle = raster.triangle_indices[i];
		if (triangle < 0)
			continue;

		const Vec3 p = raster.positions[i], n = normals[triangle];
		const Vec3 u = normalized(cross(n, std::abs(n.z) < 0.95f ? Vec3{0, 0, 1} : Vec3{0, 1, 0}));
		const Vec3 v = cross(n, u);
		const Vec3 d = normalized(u + v), e = normalized(u - v);
		float curvature = 0.f;
		for (const auto &tangent : {u, -u, v, -v, d, -d, e, -e})
			curvature += Bend(scene, p, n, tangent, radius, offset);

		// Project five inward rays onto the normal. A flat slab has the same
		// thickness in every direction while the cone softens sharp edges.
		const Vec3 origin = p - n * offset;
		float thickness = Thickness(scene, normals, origin, n, -n, distance, offset);
		for (const auto &tangent : {u, -u, v, -v})
			thickness += Thickness(scene, normals, origin, n, normalized(tangent * 0.65f - n), distance, offset);

		image.pixels[3 * i + 1] = Encode(0.5f + curvature / 6.f);
		image.pixels[3 * i + 2] = Encode(thickness / 5.f);
	}

	// Reuse the AO dilation sources, which always point at original texels.
	for (int i = 0; i < count; ++i) {
		const int src = raster.source_texels[i];
		if (src != i) {
			image.pixels[3 * i + 1] = src < 0 ? 128 : image.pixels[3 * src + 1];
			image.pixels[3 * i + 2] = src < 0 ? 255 : image.pixels[3 * src + 2];
		}
	}
}
