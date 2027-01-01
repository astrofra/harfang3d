#include "bake.h"
#include "json.hpp"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>

namespace fs = std::filesystem;
using Json = nlohmann::ordered_json;

namespace {
constexpr auto usage = R"(surface_baker INPUT.geo --output OUTPUT.geo [options]
surface_baker INPUT.geo --bake-only [options]
surface_baker INPUT.geo --list-uv

By default, generate an atlas and bake ambient occlusion on UV1.

UVs
  --list-uv             Show populated channels and coordinate ranges, then exit
  --uv-channel N        Channel to write or bake, 0 to 7 (default 1, alias --uv)
  --bake-only           Bake existing UVs without writing any geometry
  --uv-only             Write geometry without baking (alias --unwrap-only)
  --copy-uv-from N      Copy UVs from N instead of generating an atlas
  --replace-uv          Allow overwriting the selected channel
  --skip-invalid-uv     Skip collapsed or out-of-tile UV triangles when reusing
                        UVs. They still cast shadows.
  --size N              Power of two from 64 to 4096 (default 512)
  --padding N           Generated chart separation in texels (default 4)

Texture
  --texture FILE.png    Linear PNG and AssetC metadata (default OUTPUT.ao.png,
                        or INPUT.ao.png for --bake-only)
  --dilation N          Extend edges by 0 to 64 texels (default padding + 2)
  --samples N           Maximum AO rays per texel (default 64)
  --distance D          AO ray length in model units (default 10)
  --surface             Pack AO, signed curvature and thickness into RGB
  --curvature-radius D  Local radius for bending (default 0.2 * distance)
  --thickness-distance D  Thickness encoded as white (default distance)

Scene updates
  --asset-root DIR      Base for relative model and texture asset names
  --scene FILE.scn      Update matching objects in this JSON scene
                        (repeatable, requires --asset-root)
  --shader PATH.hps     Set a shader asset path (default keep each original)
  --sampler NAME        Baked texture sampler (default uAmbientMap)
  --stage N             Material slot 0 to 7 (default existing slot or 6)
  --replace-texture     Allow changing a binding (alias --replace-ambient)
  --replace-uv1         Legacy shorthand for --replace-uv and --replace-ambient

OpenPBR reads UV1 on uAmbientMap at stage 6. Custom shaders must read the
selected UV channel and sampler. --uv-only updates no texture bindings.
Use the input path as --output to update geometry in place.
)";

struct Options {
	BakeSettings settings;
	fs::path input, output, texture, root;
	std::vector<fs::path> scenes;
	std::string shader;
	std::optional<std::string> sampler;
	std::optional<int> stage;
	bool replace_texture = false;
};

void Require(bool condition, const std::string &message) {
	if (!condition)
		throw std::runtime_error(message);
}

int Number(const std::string &s) {
	size_t end;
	const int n = std::stoi(s, &end);
	Require(end == s.size(), "Expected an integer");
	return n;
}

int Channel(const std::string &value) {
	const int n = Number(value);
	Require(n >= 0 && n < 8, "Expected a UV channel from 0 to 7");
	return n;
}

std::string ShaderPath(std::string value) {
	std::replace(value.begin(), value.end(), '\\', '/');
	const auto path = fs::path(value).lexically_normal();
	Require(!path.has_root_path() && path.extension() == ".hps" && *path.begin() != ".." && value.find(':') == std::string::npos,
		"Expected a relative shader asset path such as core/shader/openpbr.hps");
	return path.generic_string();
}

float Distance(const std::string &value) {
	size_t end;
	const float d = std::stof(value, &end);
	Require(end == value.size() && d > 0 && std::isfinite(d), "Expected a positive finite distance");
	return d;
}

Options Parse(int argc, char **argv) {
	Options opt;
	opt.input = argv[1];
	auto &s = opt.settings;
	bool legacy_replace = false, channel_set = false, bake_options = false;
	for (int i = 2; i < argc; ++i) {
		const std::string flag = argv[i];
		const auto value = [&]() {
			Require(++i < argc, "Missing value for " + flag);
			return std::string(argv[i]);
		};
		if (flag == "--bake-only" || flag == "--uv-only" || flag == "--unwrap-only") {
			Require(s.operation == Operation::UVAndBake, "Choose either --bake-only or --uv-only");
			s.operation = flag == "--bake-only" ? Operation::BakeOnly : Operation::UVOnly;
		} else if (flag == "--uv-channel" || flag == "--uv") {
			Require(!channel_set, "Specify the UV channel only once");
			s.uv_channel = Channel(value());
			channel_set = true;
		} else if (flag == "--copy-uv-from") {
			Require(!s.copy_uv_from, "Specify the UV source only once");
			s.copy_uv_from = Channel(value());
		} else if (flag == "--replace-uv" || flag == "--replace-uv1") {
			s.replace_uv = true;
			legacy_replace |= flag == "--replace-uv1";
		} else if (flag == "--output")
			opt.output = value();
		else if (flag == "--size")
			s.size = Number(value());
		else if (flag == "--padding")
			s.padding = Number(value());
		else if (flag == "--asset-root")
			opt.root = value();
		else if (flag == "--scene")
			opt.scenes.emplace_back(value());
		else if (flag == "--shader")
			opt.shader = ShaderPath(value());
		else if (flag == "--list-uv")
			throw std::runtime_error("Use --list-uv on its own after INPUT.geo");
		else {
			bake_options = true;
			if (flag == "--texture")
				opt.texture = value();
			else if (flag == "--skip-invalid-uv")
				s.skip_invalid_uv = true;
			else if (flag == "--surface")
				s.surface = true;
			else if (flag == "--samples")
				s.samples = Number(value());
			else if (flag == "--distance")
				s.distance = Distance(value());
			else if (flag == "--dilation") {
				s.dilation = Number(value());
				Require(s.dilation >= 0 && s.dilation <= 64, "Expected --dilation from 0 to 64");
			} else if (flag == "--curvature-radius")
				s.curvature_radius = Distance(value());
			else if (flag == "--thickness-distance")
				s.thickness_distance = Distance(value());
			else if (flag == "--sampler") {
				opt.sampler = value();
				Require(!opt.sampler->empty() && opt.sampler->front() != '-' && opt.sampler->find_first_of(" \t\r\n") == std::string::npos,
					"Expected a sampler name");
			} else if (flag == "--stage") {
				opt.stage = Number(value());
				Require(*opt.stage >= 0 && *opt.stage < 8, "Expected a material texture stage from 0 to 7");
			} else if (flag == "--replace-texture" || flag == "--replace-ambient")
				opt.replace_texture = true;
			else
				throw std::runtime_error("Unknown flag " + flag);
		}
	}
	Require(!legacy_replace || s.uv_channel == 1, "--replace-uv1 only applies to UV1. Use --replace-uv for other channels");
	Require(!opt.scenes.empty() || (opt.shader.empty() && !opt.sampler && !opt.stage && !opt.replace_texture),
		"Shader and texture binding options require --scene");
	Require(opt.scenes.empty() || fs::is_directory(opt.root), "Specify --asset-root for scene updates");
	opt.replace_texture |= legacy_replace;
	Require(s.copy_uv_from != s.uv_channel, "Source and destination UV channels must differ");
	if (s.operation == Operation::BakeOnly) {
		Require(opt.output.empty(), "--bake-only never writes geometry. Use --texture FILE.png instead of --output");
		Require(!s.replace_uv && !s.copy_uv_from, "--bake-only reads the selected UV channel without replacing or copying it");
	} else
		Require(opt.output.extension() == ".geo", "Specify --output OUTPUT.geo");

	Require(s.size >= 64 && s.size <= 4096 && (s.size & (s.size - 1)) == 0, "Invalid atlas size");
	Require(s.padding >= 1 && s.padding < s.size / 4, "Invalid padding");
	if (s.operation == Operation::UVOnly) {
		Require(!bake_options, "--uv-only cannot be combined with texture or sampling options");
		return opt;
	}

	Require(s.samples > 0 && s.samples <= 65536, "Invalid sample count");
	Require(!s.skip_invalid_uv || s.operation == Operation::BakeOnly || s.copy_uv_from,
		"--skip-invalid-uv requires --bake-only or --copy-uv-from");
	Require(s.surface || (!s.curvature_radius && !s.thickness_distance), "Surface settings require --surface");
	if (!s.curvature_radius)
		s.curvature_radius = s.distance * 0.2f;
	if (!s.thickness_distance)
		s.thickness_distance = s.distance;
	if (opt.texture.empty())
		opt.texture = fs::path(opt.output.empty() ? opt.input : opt.output).replace_extension(".ao.png");
	Require(opt.texture.extension() == ".png", "Expected .png texture");
	return opt;
}

std::string AssetName(const fs::path &path, const fs::path &root) {
	const auto rel = fs::relative(path, root);
	Require(!rel.empty() && *rel.begin() != "..", path.string() + " must be under --asset-root");
	return rel.generic_string();
}

void BindTexture(Json &mat, const Options &opt, const std::string &texture, bool openpbr) {
	const auto sampler = opt.sampler.value_or("uAmbientMap");
	if (openpbr) {
		Require(opt.settings.uv_channel == 1, "OpenPBR uses UV1. Copy your atlas to UV1 with --copy-uv-from N or choose a compatible shader");
		Require(sampler == "uAmbientMap" && opt.stage.value_or(6) == 6, "OpenPBR requires uAmbientMap at stage 6");
	}

	auto &maps = mat["textures"];
	if (maps.is_null())
		maps = Json::array();
	Require(maps.is_array(), "Unexpected texture format");
	Json *binding = nullptr;
	for (auto &map : maps)
		if (map.value("name", "") == sampler) {
			Require(!binding, "Duplicate texture binding for " + sampler);
			binding = &map;
		}

	const int stage = opt.stage.value_or(openpbr || !binding ? 6 : binding->value("stage", 6));
	Require(stage >= 0 && stage < 8, "Invalid texture stage for " + sampler);
	for (const auto &map : maps)
		Require(&map == binding || map.value("stage", -1) != stage, "Texture stage " + std::to_string(stage) + " is occupied");
	if (binding) {
		auto previous = binding->value("path", "");
		if (!binding->contains("path") && binding->contains("texture"))
			previous = binding->at("texture").value("name", "");
		Require(opt.replace_texture || ((previous.empty() || previous == texture) && binding->value("stage", stage) == stage),
			"Existing binding for " + sampler + ". Pass --replace-texture to change it");
		binding->erase("texture");
	} else {
		maps.push_back({{"name", sampler}});
		binding = &maps.back();
	}
	(*binding)["path"] = texture;
	(*binding)["stage"] = stage;
}

void UpdateOpenPBR(Json &mat, bool surface) {
	// Preserve artist settings on a rebake. A BC4 map has no G/B data.
	if (!surface && !mat.contains("values"))
		return;
	auto &values = mat["values"];
	if (values.is_null())
		values = Json::array();
	Require(values.is_array(), "Unexpected material values");
	auto it = std::find_if(values.begin(), values.end(), [](const Json &v) { return v.value("name", "") == "uOpenPBRSurface"; });
	if (surface && it == values.end())
		values.push_back({{"name", "uOpenPBRSurface"}, {"type", "vec4"}, {"value", {0.35, 0.22, 0.0, 0.0}}});
	else if (!surface && it != values.end())
		values.erase(it);
}

Json UpdateScene(const fs::path &path, const Options &opt) {
	const auto source = AssetName(opt.input, opt.root), model = opt.output.empty() ? source : AssetName(opt.output, opt.root);
	const auto texture = opt.texture.empty() ? std::string{} : AssetName(opt.texture, opt.root);
	Require(path.extension() == ".scn" && fs::is_regular_file(path), "Missing .scn file");
	auto scene = Json::parse(std::ifstream(path));
	int materials = 0, unbound = 0;
	for (auto &obj : scene.at("objects")) {
		if (obj.value("name", "") != source && obj.value("name", "") != model)
			continue;

		obj["name"] = model;
		for (auto &mat : obj.at("materials")) {
			++materials;
			if (!opt.shader.empty())
				mat["program"] = opt.shader;
			if (texture.empty())
				continue;

			auto program = mat.value("program", "");
			std::replace(program.begin(), program.end(), '\\', '/');
			program = fs::path(program).lexically_normal().generic_string();
			const bool openpbr = program == "core/shader/openpbr.hps";
			// Stock PBR and default.hps have no active ambient-map feature.
			// Keep their parameters intact unless a specific binding is requested.
			if (!opt.sampler && !opt.stage && (program.empty() || program == "core/shader/pbr.hps" || program == "core/shader/default.hps")) {
				++unbound;
				continue;
			}
			BindTexture(mat, opt, texture, openpbr);
			if (openpbr)
				UpdateOpenPBR(mat, opt.settings.surface);
		}
	}
	Require(materials > 0, "No matching materials in " + path.string());
	if (unbound)
		std::cerr << "Warning: baked texture left unbound in " << path.string() << ". No active ambient sampler on "
				  << unbound << (unbound == 1 ? " material.\n" : " materials.\n");
	return scene;
}

// Stage all writes next to their destinations. In particular a failed bake
// or a mismatched scene must leave the input geometry and materials intact.
struct Outputs {
	std::vector<std::pair<fs::path, fs::path>> files;

	fs::path Stage(const fs::path &path) {
		if (path.has_parent_path())
			fs::create_directories(path.parent_path());
		const auto tmp = fs::path(path.string() + ".surface_baker_tmp");
		Require(!fs::exists(tmp) && !fs::is_directory(path), "Cannot stage " + path.string());
		files.emplace_back(tmp, path);
		return tmp;
	}

	void Write(const fs::path &path, const Json &data) {
		std::ofstream out(Stage(path), std::ios::binary);
		out.exceptions(std::ios::badbit | std::ios::failbit);
		out << data.dump(1) << '\n';
		out.close();
	}

	~Outputs() {
		std::error_code ec;
		for (const auto &file : files)
			fs::remove(file.first, ec);
	}
};
} // namespace

int main(int argc, char **argv) {
	if (argc < 2 || std::string(argv[1]) == "--help") {
		std::cout << usage;
		return argc < 2 ? 1 : 0;
	}
	try {
		if (argc == 3 && std::string(argv[2]) == "--list-uv") {
			ListUV(argv[1]);
			return 0;
		}
		const auto opt = Parse(argc, argv);
		Outputs outputs;
		fs::path png, geo;
		if (!opt.texture.empty()) {
			png = outputs.Stage(opt.texture);
			const char *compression = opt.settings.surface ? "BC7" : "BC4";
			outputs.Write(opt.texture.string() + ".meta", {{"profiles", {{"default", {{"compression", compression}, {"srgb", 0}, {"generate-mips", true}}}}}});
		}
		if (!opt.output.empty())
			geo = outputs.Stage(opt.output);
		for (const auto &path : opt.scenes)
			outputs.Write(path, UpdateScene(path, opt));
		Bake(opt.input, geo, png, opt.settings);
		for (const auto &file : outputs.files)
			fs::rename(file.first, file.second);
		return 0;
	} catch (const std::exception &e) {
		std::cerr << "surface_baker: " << e.what() << '\n';
		return 1;
	}
}
