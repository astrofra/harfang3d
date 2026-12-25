#include "cook.h"
#include "foundation/math.h"
#include "foundation/matrix3.h"
#include "foundation/quaternion.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <process.hpp>
#include <random>
#ifndef _WIN32
#include <unistd.h>
#endif

namespace {
namespace fs = std::filesystem;
struct TemporaryDirectory {
	fs::path path;
	TemporaryDirectory() {
		std::random_device random;
		for (int i = 0; i < 32; ++i) {
			auto candidate = fs::temp_directory_path() / ("hg-gsplatc-" + std::to_string(random()) + "-" + std::to_string(random()));
			if (fs::create_directory(candidate)) {
				fs::permissions(candidate, fs::perms::owner_all);
				path = std::move(candidate);
				return;
			}
		}
		throw std::runtime_error("Cannot create a private Gaussian cooking directory");
	}
	~TemporaryDirectory() {
		std::error_code ignored;
		fs::remove_all(path, ignored);
	}
};

bool WriteInterchange(const hg::GaussianSplatData &data, const fs::path &path) {
	std::ofstream out(path, std::ios::binary);
	const unsigned non_dc = (data.sh_degree + 1) * (data.sh_degree + 1) - 1;
	out << "ply\nformat binary_little_endian 1.0\ncomment postshot.anti_aliasing=" << int(data.antialiased) << "\nelement vertex " << data.count << '\n';
	for (auto name : {"x", "y", "z", "nx", "ny", "nz", "f_dc_0", "f_dc_1", "f_dc_2"})
		out << "property float " << name << '\n';
	for (unsigned k = 0; k < non_dc * 3; ++k)
		out << "property float f_rest_" << k << '\n';
	for (auto name : {"opacity", "scale_0", "scale_1", "scale_2", "rot_0", "rot_1", "rot_2", "rot_3"})
		out << "property float " << name << '\n';
	out << "end_header\n";
	for (unsigned i = 0; i < data.count; ++i) {
		const float *b = data.base.data() + size_t(i) * 16;
		std::array<float, 62> record{};
		for (unsigned a = 0; a < 3; ++a) {
			record[a] = b[a];
			record[6 + a] = b[12 + a];
		}
		unsigned at = 9;
		for (unsigned channel = 0; channel < 3; ++channel)
			for (unsigned k = 0; k < non_dc; ++k)
				record[at++] = data.higher_sh[(size_t(i) * non_dc + k) * 4 + channel];
		record[at++] = b[3] <= 0 ? -80.f : b[3] >= 1 ? 80.f : float(std::log(double(b[3]) / (1.0 - b[3])));
		for (unsigned a = 0; a < 3; ++a)
			record[at++] = std::log(b[4 + a]);
		for (unsigned a = 0; a < 4; ++a)
			record[at++] = b[8 + a];
		if (!hg::ConvertGaussianSplatToPLYFrame(record.data(), at))
			return false;
		// The supported host toolchains are little-endian, as is Graphdeco PLY.
		out.write(reinterpret_cast<const char *>(record.data()), at * sizeof(float));
	}
	out.close();
	return bool(out);
}

#ifdef _WIN32
std::string QuoteArgument(const std::string &value) {
	std::string result = "\"";
	unsigned slashes = 0;
	for (char c : value) {
		if (c == '\\') {
			++slashes;
			continue;
		}
		result.append(c == '"' ? slashes * 2 + 1 : slashes, '\\');
		result += c;
		slashes = 0;
	}
	result.append(slashes * 2, '\\');
	return result + '"';
}
#endif
int RunReducer(std::vector<std::string> arguments) {
	auto output = [](const char *bytes, size_t count) { std::cout.write(bytes, count); };
	auto errors = [](const char *bytes, size_t count) { std::cerr.write(bytes, count); };
#ifdef _WIN32
	std::string command;
	for (const auto &arg : arguments)
		command += QuoteArgument(arg) + ' ';
	TinyProcessLib::Process process(command, "", output, errors);
#else
	std::vector<char *> argv;
	for (auto &arg : arguments)
		argv.push_back(&arg[0]);
	argv.push_back(nullptr);
	// No shell: paths containing quotes, dollars or backticks remain literal.
	TinyProcessLib::Process process(
		[&]() {
			execv(argv[0], argv.data());
			_exit(127);
		},
		output, errors);
#endif
	return process.get_id() ? process.get_exit_status() : -1;
}

void SHBasis(double x, double y, double z, double *b) {
	b[0] = 0.28209479177387814;
	b[1] = -0.4886025119029199 * y;
	b[2] = 0.4886025119029199 * z;
	b[3] = -0.4886025119029199 * x;
	b[4] = 1.0925484305920792 * x * y;
	b[5] = -1.0925484305920792 * y * z;
	b[6] = 0.31539156525252005 * (2 * z * z - x * x - y * y);
	b[7] = -1.0925484305920792 * x * z;
	b[8] = 0.5462742152960396 * (x * x - y * y);
	b[9] = -0.5900435899266435 * y * (3 * x * x - y * y);
	b[10] = 2.890611442640554 * x * y * z;
	b[11] = -0.4570457994644658 * y * (4 * z * z - x * x - y * y);
	b[12] = 0.3731763325901154 * z * (2 * z * z - 3 * x * x - 3 * y * y);
	b[13] = -0.4570457994644658 * x * (4 * z * z - x * x - y * y);
	b[14] = 1.445305721320277 * z * (x * x - y * y);
	b[15] = -0.5900435899266435 * x * (x * x - 3 * y * y);
}

using SHRotation = std::array<std::array<double, 16>, 16>;
SHRotation MakeSHRotation(const hg::Mat3 &rotation) {
	SHRotation result{};
	const double z[] = {-0.8611363115940526, -0.3399810435848563, 0.3399810435848563, 0.8611363115940526};
	const double weights[] = {0.3478548451374538, 0.6521451548625461, 0.6521451548625461, 0.3478548451374538};
	const auto inverse = hg::Transpose(rotation);
	// Product of two degree-3 SHs has degree <= 6. Four Gauss-Legendre
	// latitudes and eight azimuths integrate this rotation exactly, up to float
	// matrix/attribute precision. Use the same real SH convention as project.sc.
	for (int latitude = 0; latitude < 4; ++latitude)
		for (int azimuth = 0; azimuth < 8; ++azimuth) {
			const double phi = azimuth * 6.2831853071795864769 / 8, radius = std::sqrt(1 - z[latitude] * z[latitude]);
			const double x = radius * std::cos(phi), y = radius * std::sin(phi);
			const hg::Vec3 d = inverse * hg::Vec3(float(x), float(y), float(z[latitude]));
			double target[16], source[16];
			SHBasis(x, y, z[latitude], target);
			SHBasis(d.x, d.y, d.z, source);
			for (int band = 1; band <= 3; ++band)
				for (int i = band * band; i < (band + 1) * (band + 1); ++i)
					for (int j = band * band; j < (band + 1) * (band + 1); ++j)
						result[i][j] += weights[latitude] * 6.2831853071795864769 / 8 * target[i] * source[j];
		}
	return result;
}
} // namespace

bool ReduceGaussianSplats(hg::GaussianSplatData &data, const std::string &executable, uint32_t target, std::string &error) {
	try {
		if (!fs::is_regular_file(executable)) {
			error = "GaussSimplify executable is missing: " + executable;
			return false;
		}
		if (target >= data.count)
			return true;
		TemporaryDirectory temporary;
		const auto input = temporary.path / "input.ply", output = temporary.path / "output.ply";
		if (!WriteInterchange(data, input)) {
			error = "Cannot write Gaussian reduction input";
			return false;
		}
		const int status = RunReducer({fs::absolute(executable).string(), input.string(), output.string(), "--target", std::to_string(target),
			"--prune-threshold", "0", "--sh-degree", std::to_string(data.sh_degree), "--metric", "appearance", "--opacity-mode", "coverage"});
		if (status != 0) {
			error = "GaussSimplify failed with exit status " + std::to_string(status);
			return false;
		}
		hg::GaussianSplatImportOptions options;
		options.sh_degree = data.sh_degree;
		auto reduced = hg::ImportGaussianSplatPLYFromFile(output.string().c_str(), options);
		if (!reduced.ok) {
			error = "Invalid GaussSimplify output: " + reduced.message;
			return false;
		}
		if (reduced.data.count > target || reduced.data.sh_degree != data.sh_degree) {
			error = "GaussSimplify output does not match the requested count/SH contract";
			return false;
		}
		// The external PLY writer omits AA metadata and source provenance.
		reduced.data.antialiased = data.antialiased;
		reduced.data.source_count = data.source_count;
		reduced.data.normalized = data.normalized;
		data = std::move(reduced.data);
		return true;
	} catch (const std::exception &e) {
		error = std::string("Gaussian reduction: ") + e.what();
		return false;
	}
}

bool BakeGaussianTransform(hg::GaussianSplatData &data, const GaussianCookTransform &transform, bool normalize, const hg::Vec3 &source_min,
	const hg::Vec3 &source_max, std::string &error) {
	if (!std::isfinite(transform.scale) || transform.scale <= 0) {
		error = "Pre-scale must be finite and positive";
		return false;
	}
	for (int a = 0; a < 3; ++a)
		if (!std::isfinite(transform.translate[a]) || !std::isfinite(transform.rotate_degrees[a])) {
			error = "Pre-transform values must be finite";
			return false;
		}
	double normalization = 1, center[3]{};
	if (normalize) {
		double extent = 0;
		for (int a = 0; a < 3; ++a) {
			extent = std::max(extent, double(source_max[a]) - source_min[a]);
			center[a] = (double(source_max[a]) + source_min[a]) * 0.5;
		}
		if (!std::isfinite(extent) || extent <= 0) {
			error = "Cannot normalize a zero-extent Gaussian asset";
			return false;
		}
		normalization = 2 / extent;
	}
	const bool rotate = transform.rotate_degrees.x != 0 || transform.rotate_degrees.y != 0 || transform.rotate_degrees.z != 0;
	const auto rotation = hg::RotationMat3(transform.rotate_degrees * (hg::Pi / 180.f));
	const auto quaternion = hg::QuaternionFromMatrix3(rotation);
	const auto sh_rotation = rotate && data.sh_degree ? MakeSHRotation(rotation) : SHRotation{};
	const unsigned non_dc = (data.sh_degree + 1) * (data.sh_degree + 1) - 1;
	for (unsigned i = 0; i < data.count; ++i) {
		float *b = data.base.data() + size_t(i) * 16;
		hg::Vec3 p;
		for (int a = 0; a < 3; ++a) {
			p[a] = float((double(b[a]) - center[a]) * normalization * transform.scale);
			b[4 + a] = float(double(b[4 + a]) * normalization * transform.scale);
		}
		p = (rotate ? rotation * p : p) + transform.translate;
		for (int a = 0; a < 3; ++a)
			b[a] = p[a];
		if (rotate) {
			const auto q = hg::Normalize(quaternion * hg::Quaternion(b[9], b[10], b[11], b[8]));
			b[8] = q.w;
			b[9] = q.x;
			b[10] = q.y;
			b[11] = q.z;
			float *sh = non_dc ? data.higher_sh.data() + size_t(i) * non_dc * 4 : nullptr;
			for (unsigned band = 1; band <= data.sh_degree; ++band) {
				std::array<std::array<float, 3>, 7> values{};
				const unsigned first = band * band, end = (band + 1) * (band + 1);
				for (unsigned k = first; k < end; ++k)
					for (unsigned c = 0; c < 3; ++c) {
						double sum = 0;
						for (unsigned j = first; j < end; ++j)
							sum += sh_rotation[k][j] * sh[(j - 1) * 4 + c];
						values[k - first][c] = float(sum);
					}
				for (unsigned k = first; k < end; ++k)
					for (unsigned c = 0; c < 3; ++c)
						sh[(k - 1) * 4 + c] = values[k - first][c];
			}
		}
		if (i == 0)
			data.bounds_min = data.bounds_max = p;
		else
			for (int a = 0; a < 3; ++a) {
				data.bounds_min[a] = std::min(data.bounds_min[a], p[a]);
				data.bounds_max[a] = std::max(data.bounds_max[a], p[a]);
			}
	}
	data.normalized = data.normalized || normalize;
	return true; // Writer validation checks overflow, bounds, scales and SH before opening the destination.
}
