#pragma once

#include <filesystem>

struct BakeSettings {
	int size = 512;
	int padding = 4;
	int samples = 64;
	float distance = 10.f;
	bool surface = false;
	float curvature_radius = 0.f;
	float thickness_distance = 0.f;
	bool replace_uv1 = false;
};

void Bake(const std::filesystem::path &input, const std::filesystem::path &output, const std::filesystem::path &png, const BakeSettings &settings);
