#pragma once

#include <filesystem>
#include <optional>

enum class Operation { UVAndBake, UVOnly, BakeOnly };

struct BakeSettings {
	Operation operation = Operation::UVAndBake;
	int uv_channel = 1;
	std::optional<int> copy_uv_from;
	bool replace_uv = false;
	bool skip_invalid_uv = false;
	int size = 512;
	int padding = 4;
	int dilation = -1;
	int samples = 64;
	float distance = 10.f;
	bool surface = false;
	float curvature_radius = 0.f;
	float thickness_distance = 0.f;
};

void ListUV(const std::filesystem::path &input);
void Bake(const std::filesystem::path &input, const std::filesystem::path &output, const std::filesystem::path &png, const BakeSettings &settings);
