#pragma once
#include "engine/gaussian_splat_data.h"

struct GaussianCookTransform {
	hg::Vec3 translate{0, 0, 0}, rotate_degrees{0, 0, 0};
	float scale{1};
};
bool ReduceGaussianSplats(hg::GaussianSplatData &data, const std::string &executable, uint32_t target, std::string &error);
bool BakeGaussianTransform(hg::GaussianSplatData &data, const GaussianCookTransform &transform, bool normalize, const hg::Vec3 &source_min,
	const hg::Vec3 &source_max, std::string &error);
