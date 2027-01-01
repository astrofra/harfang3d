#include "bake.h"
#include "json.hpp"

#include <cmath>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>

namespace fs = std::filesystem;
using Json = nlohmann::ordered_json;

namespace {
constexpr auto usage = R"(geo_ao INPUT.geo --output OUTPUT.geo [options]
  --texture FILE.png    Linear AO and AssetC metadata (default OUTPUT.ao.png)
  --size N              Power of two from 64 to 4096 (default 512)
  --padding N           Chart separation in texels (default 4)
  --samples N           Maximum rays per texel (default 64)
  --distance D          Positive ray length in model units (default 10)
  --replace-uv1         Allow replacing existing UV1 coordinates
  --asset-root DIR      Base for relative model and texture asset names
  --scene FILE.scn      Update matching OpenPBR objects in this JSON scene
                        (repeatable, requires --asset-root)
Use the input path as --output for an in-place bake.
)";

struct Options {
	BakeSettings settings;
	fs::path input, output, texture, root;
	std::vector<fs::path> scenes;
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

Options Parse(int argc, char **argv) {
	Options opt;
	opt.input = argv[1];
	for (int i = 2; i < argc; ++i) {
		const std::string flag = argv[i];
		if (flag == "--replace-uv1") {
			opt.settings.replace_uv1 = true;
			continue;
		}
		Require(++i < argc, "Missing value for " + flag);
		const std::string value = argv[i];
		if (flag == "--output")
			opt.output = value;
		else if (flag == "--texture")
			opt.texture = value;
		else if (flag == "--asset-root")
			opt.root = value;
		else if (flag == "--scene")
			opt.scenes.emplace_back(value);
		else if (flag == "--size")
			opt.settings.size = Number(value);
		else if (flag == "--samples")
			opt.settings.samples = Number(value);
		else if (flag == "--padding")
			opt.settings.padding = Number(value);
		else if (flag == "--distance") {
			size_t end;
			opt.settings.distance = std::stof(value, &end);
			Require(end == value.size(), "Invalid distance");
		} else
			throw std::runtime_error("Unknown flag " + flag);
	}
	const auto &s = opt.settings;
	Require(s.size >= 64 && s.size <= 4096 && (s.size & (s.size - 1)) == 0, "Invalid atlas size");
	Require(s.samples > 0 && s.samples <= 65536 && s.padding >= 1 && s.padding < s.size / 4, "Invalid samples or padding");
	Require(s.distance > 0 && std::isfinite(s.distance), "Invalid distance");
	Require(fs::is_regular_file(opt.input) && opt.input.extension() == ".geo", "Missing input geometry");
	Require(opt.output.extension() == ".geo", "Specify --output OUTPUT.geo");
	if (opt.texture.empty())
		opt.texture = fs::path(opt.output).replace_extension(".ao.png");
	Require(opt.texture.extension() == ".png", "Expected .png texture");
	Require(opt.scenes.empty() || fs::is_directory(opt.root), "Specify --asset-root for scene updates");
	return opt;
}

std::string AssetName(const fs::path &path, const fs::path &root) {
	const auto rel = fs::relative(path, root);
	Require(!rel.empty() && *rel.begin() != "..", path.string() + " must be under --asset-root");
	return rel.generic_string();
}

Json UpdateScene(const fs::path &path, const Options &opt) {
	const auto source = AssetName(opt.input, opt.root), model = AssetName(opt.output, opt.root), texture = AssetName(opt.texture, opt.root);
	Require(path.extension() == ".scn" && fs::is_regular_file(path), "Missing .scn file");
	auto scene = Json::parse(std::ifstream(path));
	int bindings = 0;
	for (auto &obj : scene.at("objects")) {
		if (obj.value("name", "") != source && obj.value("name", "") != model)
			continue;

		bool changed = false;
		for (auto &mat : obj.at("materials")) {
			if (mat.value("program", "") != "core/shader/openpbr.hps")
				continue;
			auto &maps = mat["textures"];
			if (maps.is_null())
				maps = Json::array();
			Require(maps.is_array(), "Unexpected texture format");
			Json *ambient = nullptr;
			for (auto &map : maps) {
				if (map.value("name", "") == "uAmbientMap") {
					Require(!ambient && (map.value("path", "") == texture || opt.settings.replace_uv1), "Existing ambient map");
					ambient = &map;
				} else
					Require(map.value("stage", -1) != 6, "OpenPBR texture slot 6 is occupied");
			}
			if (!ambient) {
				maps.push_back({{"name", "uAmbientMap"}});
				ambient = &maps.back();
			}
			(*ambient)["path"] = texture;
			(*ambient)["stage"] = 6;
			changed = true;
			++bindings;
		}
		if (changed)
			obj["name"] = model;
	}
	Require(bindings > 0, "No matching OpenPBR material in " + path.string());
	return scene;
}

// Stage all writes next to their destinations. In particular a failed bake
// or a mismatched scene must leave the input geometry and materials intact.
struct Outputs {
	std::vector<std::pair<fs::path, fs::path>> files;

	fs::path Stage(const fs::path &path) {
		if (path.has_parent_path())
			fs::create_directories(path.parent_path());
		const auto tmp = fs::path(path.string() + ".geo_ao_tmp");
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
		const auto opt = Parse(argc, argv);
		Outputs outputs;
		const auto png = outputs.Stage(opt.texture);
		const auto geo = outputs.Stage(opt.output);
		outputs.Write(opt.texture.string() + ".meta", {{"profiles", {{"default", {{"compression", "BC4"}, {"srgb", 0}, {"generate-mips", true}}}}}});
		for (const auto &path : opt.scenes)
			outputs.Write(path, UpdateScene(path, opt));
		Bake(opt.input, geo, png, opt.settings);
		for (const auto &file : outputs.files)
			fs::rename(file.first, file.second);
		return 0;
	} catch (const std::exception &e) {
		std::cerr << "geo_ao: " << e.what() << '\n';
		return 1;
	}
}
