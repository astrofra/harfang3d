// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#include "engine/lua_job_assets.h"
#include "engine/assets_rw_interface.h"

namespace hg {

LuaJobProgram LoadLuaJobProgramFromAssets(const std::string &asset) {
	ScopedReadHandle handle(g_assets_read_provider, asset.c_str(), true);
	if (!g_assets_reader.is_valid(handle))
		return {};
	const auto size = g_assets_reader.size(handle);
	if (size == 0 || size > LuaJobMaxProgramBytes)
		return {};
	auto chunk = std::make_shared<LuaJobProgram::Chunk>();
	chunk->name = "@" + asset;
	chunk->bytes.resize(size);
	if (g_assets_reader.read(handle, &chunk->bytes[0], size) != size)
		return {};
	return {std::move(chunk)};
}

} // namespace hg
