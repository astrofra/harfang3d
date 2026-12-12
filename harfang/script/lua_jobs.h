// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#pragma once

#include "script/lua_vm.h"

#include <cstdint>
#include <memory>

namespace hg {

struct LuaJobProgram {
	struct Chunk {
		std::string name, bytes;
	};
	std::shared_ptr<const Chunk> chunk;
	bool IsValid() const { return bool(chunk); }
};

constexpr int LuaJobMaxWorkers = 8;
constexpr size_t LuaJobMaxProgramBytes = 256 * 1024;

/// Submit and collect from the owning Lua thread. The executor receives only owned bytes.
class LuaJobs {
public:
	explicit LuaJobs(int workers = 4);
	~LuaJobs();

	LuaJobs(const LuaJobs &) = delete;
	LuaJobs &operator=(const LuaJobs &) = delete;

	int GetWorkerCount() const;
	int GetPeakRunning() const;
	uint64_t Submit(const LuaJobProgram &program, const LuaObject &input, int timeout_ms, std::string &error,
		const std::weak_ptr<void> &owner = {});
	const char *Poll(lua_State *L, uint64_t id, LuaObject &value, std::string &error);
	bool WaitForResult(int timeout_ms = 1000);
	bool Cancel(uint64_t id);
	void Close();

private:
	struct Impl;
	std::unique_ptr<Impl> impl;
};

} // namespace hg
