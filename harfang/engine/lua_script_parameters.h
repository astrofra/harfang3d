// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#pragma once

#include "engine/script_param.h"

#include <cstddef>
#include <vector>

namespace hg {

constexpr int LuaScriptParameterVersion = 1;
constexpr const char *LuaScriptParameterSuffix = ".luaparams";

struct LuaScriptParameter {
	std::string name, label, description;
	ScriptParam default_value{SPT_Null};
	double min{}, max{}, step{};
	bool has_min{}, has_max{};
};

struct LuaScriptParameters {
	bool declared{};
	std::vector<LuaScriptParameter> parameters;
	std::string error;
	size_t error_line{};
};

LuaScriptParameters ParseLuaScriptParameters(const std::string &source);
bool IsValidLuaScriptParameter(const LuaScriptParameter &parameter, const ScriptParam &value);
std::string WriteLuaScriptParameters(const LuaScriptParameters &schema, const std::string &bytecode);
LuaScriptParameters ReadLuaScriptParameters(const std::string &metadata, const std::string &bytecode);

} // namespace hg
