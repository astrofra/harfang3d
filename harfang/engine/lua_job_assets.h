// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#pragma once

#include "script/lua_jobs.h"

namespace hg {

/// Read an immutable job program through the active asset provider on the calling thread.
LuaJobProgram LoadLuaJobProgramFromAssets(const std::string &asset);

} // namespace hg
