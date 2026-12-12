// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#include "engine/lua_script_parameters.h"
#include "engine/meta.h"
#include "foundation/sha1.h"

#include <json/json.hpp>

#include <cmath>
#include <limits>
#include <set>

namespace hg {
namespace {

bool IsLetter(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'; }
bool IsDigit(char c) { return c >= '0' && c <= '9'; }
bool IsSpace(char c) { return c == ' ' || c == '\t' || c == '\v' || c == '\f'; }
bool IsNewline(char c) { return c == '\r' || c == '\n'; }

bool IsIdentifier(const std::string &name) {
	static const std::set<std::string> reserved = {
		"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in", "local", "nil", "not",
		"or", "repeat", "return", "then", "true", "until", "while", "_ENV", "_G", "G", "hg", "interface", "interpreter_name",
		"interpreter_version", "OnAttachToNode", "OnDetachFromNode", "OnAttachToScene", "OnDetachFromScene", "OnUpdate", "OnCollision",
		"OnSetScriptValue", "OnDestroy", "OnStart", "OnStop", "OnEnabledChanged", "OnFixedUpdate", "OnEditorAction", "OnEditorPreview"};
	if (name.empty() || !IsLetter(name.front()) || reserved.count(name))
		return false;
	for (const auto c : name)
		if (!IsLetter(c) && !IsDigit(c))
			return false;
	return true;
}

std::string Trim(const std::string &text) {
	const auto first = text.find_first_not_of(" \t\v\f");
	return first == std::string::npos ? std::string{} : text.substr(first, text.find_last_not_of(" \t\v\f") - first + 1);
}

std::string TakeWord(std::string &text) {
	const auto end = text.find_first_of(" \t\v\f");
	const auto word = text.substr(0, end);
	text = end == std::string::npos ? std::string{} : Trim(text.substr(end));
	return word;
}

bool ParseJson(const std::string &input, json &result) {
	std::vector<std::set<std::string>> keys;
	bool duplicate = false;
	result = json::parse(input, [&](int, json::parse_event_t event, json &value) {
		if (event == json::parse_event_t::object_start)
			keys.emplace_back();
		else if (event == json::parse_event_t::object_end)
			keys.pop_back();
		else if (event == json::parse_event_t::key && !keys.back().insert(value.get<std::string>()).second)
			duplicate = true;
		return true;
	}, false);
	return !duplicate && !result.is_discarded();
}

bool ReadString(const json &record, const char *key, std::string &value, bool required = false) {
	const auto field = record.find(key);
	if (field == record.end())
		return !required;
	if (!field->is_string())
		return false;
	value = field->get<std::string>();
	return value.find('\0') == std::string::npos;
}

bool ReadNumber(const json &number, bool integer, double &out) {
	if (!number.is_number() || (integer && !number.is_number_integer()))
		return false;
	const double value = number.get<double>();
	if (integer) {
		if (value < std::numeric_limits<int32_t>::min() || value > std::numeric_limits<int32_t>::max())
			return false;
		out = value;
	} else {
		if (!std::isfinite(value) || std::abs(value) > std::numeric_limits<float>::max())
			return false;
		out = static_cast<float>(value);
	}
	return true;
}

bool ReadDefault(const json &record, const std::string &type, ScriptParam &out) {
	const auto field = record.find("default");
	if (field == record.end())
		return false;
	if (type == "bool" && field->is_boolean()) {
		out.type = SPT_Bool;
		out.bv = field->get<bool>();
		return true;
	}
	if (type == "string") {
		out.type = SPT_String;
		return ReadString(record, "default", out.sv, true);
	}
	double number{};
	if ((type == "int" || type == "float") && ReadNumber(*field, type == "int", number)) {
		if (type == "int") {
			out.type = SPT_Int;
			out.iv = static_cast<int>(number);
		} else {
			out.type = SPT_Float;
			out.fv = static_cast<float>(number);
		}
		return true;
	}
	return false;
}

const char *ReadParameter(const json &record, LuaScriptParameter &out) {
	static const std::set<std::string> fields{"name", "type", "default", "label", "description", "min", "max", "step"};
	if (!record.is_object())
		return "Expected one JSON object for the parameter.";
	for (auto i = record.begin(); i != record.end(); ++i)
		if (!fields.count(i.key()))
			return "Unknown parameter field.";

	std::string type;
	if (!ReadString(record, "name", out.name, true) || !IsIdentifier(out.name))
		return "Expected a Lua identifier that is not reserved.";
	if (!ReadString(record, "type", type, true) || !ReadDefault(record, type, out.default_value))
		return "Expected bool, int, float or string with a matching default.";
	if (!ReadString(record, "label", out.label) || !ReadString(record, "description", out.description))
		return "Expected a string for label and description.";

	const auto min = record.find("min"), max = record.find("max"), step = record.find("step");
	out.has_min = min != record.end();
	out.has_max = max != record.end();
	const bool integer = out.default_value.type == SPT_Int;
	const bool numeric = integer || out.default_value.type == SPT_Float;
	if ((out.has_min && (!numeric || !ReadNumber(*min, integer, out.min))) ||
		(out.has_max && (!numeric || !ReadNumber(*max, integer, out.max))) ||
		(step != record.end() && (!numeric || !ReadNumber(*step, integer, out.step) || out.step <= 0.0)))
		return "Expected numeric bounds and a positive step of the declared type.";
	if ((out.has_min && out.has_max && out.min > out.max) || !IsValidLuaScriptParameter(out, out.default_value))
		return "The default is outside the declared range.";
	return nullptr;
}

bool AppendParameter(LuaScriptParameters &schema, std::set<std::string> &names, const json &record, size_t line) {
	LuaScriptParameter parameter;
	if (const auto *error = ReadParameter(record, parameter))
		schema.error = error;
	else if (!names.insert(parameter.name).second)
		schema.error = "Duplicate parameter '" + parameter.name + "'.";
	else {
		schema.parameters.push_back(std::move(parameter));
		return true;
	}
	schema.error_line = line;
	return false;
}

void Advance(const std::string &source, size_t &cursor, size_t end, size_t &line) {
	while (cursor < end) {
		const char c = source[cursor++];
		if (IsNewline(c)) {
			if (cursor < end && IsNewline(source[cursor]) && source[cursor] != c)
				++cursor;
			++line;
		}
	}
}

} // namespace

bool IsValidLuaScriptParameter(const LuaScriptParameter &parameter, const ScriptParam &value) {
	if (value.type != parameter.default_value.type)
		return false;
	switch (value.type) {
		case SPT_Bool: return true;
		case SPT_String: return value.sv.find('\0') == std::string::npos;
		case SPT_Int:
		case SPT_Float: {
			const double number = value.type == SPT_Int ? static_cast<double>(value.iv) : static_cast<double>(value.fv);
			return std::isfinite(number) && (!parameter.has_min || number >= parameter.min) && (!parameter.has_max || number <= parameter.max);
		}
		default: return false;
	}
}

LuaScriptParameters ParseLuaScriptParameters(const std::string &source) {
	LuaScriptParameters schema;
	std::set<std::string> names;
	size_t cursor = source.compare(0, 3, "\xef\xbb\xbf") == 0 ? 3 : 0;
	size_t line = 1;
	if (cursor < source.size() && source[cursor] == '#') {
		const auto end = source.find_first_of("\r\n", cursor);
		cursor = end == std::string::npos ? source.size() : end;
	}

	while (cursor < source.size()) {
		if (IsSpace(source[cursor])) {
			++cursor;
			continue;
		}
		if (IsNewline(source[cursor])) {
			const bool pair = cursor + 1 < source.size() && IsNewline(source[cursor + 1]) && source[cursor + 1] != source[cursor];
			Advance(source, cursor, cursor + (pair ? 2 : 1), line);
			continue;
		}
		if (source.compare(cursor, 2, "--") != 0)
			break;
		cursor += 2;

		if (cursor < source.size() && source[cursor] == '[') {
			const auto opening = source.find_first_not_of('=', cursor + 1);
			if (opening != std::string::npos && source[opening] == '[') {
				const auto closing = source.find("]" + std::string(opening - cursor - 1, '=') + "]", opening + 1);
				if (closing == std::string::npos)
					break; // luac diagnoses an unfinished long comment.
				Advance(source, cursor, closing + opening - cursor + 1, line);
				continue;
			}
		}

		const auto end = source.find_first_of("\r\n", cursor);
		auto directive = Trim(source.substr(cursor, end - cursor));
		cursor = end == std::string::npos ? source.size() : end;
		if (TakeWord(directive) != "@harfang")
			continue;
		const auto command = TakeWord(directive);
		if (command == "version") {
			if (schema.declared)
				schema.error = "Repeated Harfang parameter version.";
			else if (directive != std::to_string(LuaScriptParameterVersion))
				schema.error = "Unsupported Harfang parameter version.";
			else
				schema.declared = true;
		} else if (command == "param") {
			json record;
			if (!schema.declared)
				schema.error = "Declare the Harfang parameter version before parameters.";
			else if (!ParseJson(directive, record))
				schema.error = "Invalid parameter JSON or duplicate JSON key.";
			else if (!AppendParameter(schema, names, record, line))
				return schema;
		} else {
			schema.error = "Expected a Harfang version or parameter directive.";
		}
		if (!schema.error.empty()) {
			schema.error_line = line;
			break;
		}
	}
	return schema;
}

std::string WriteLuaScriptParameters(const LuaScriptParameters &schema, const std::string &bytecode) {
	auto parameters = json::array();
	for (const auto &parameter : schema.parameters) {
		json record{{"name", parameter.name}};
		const auto &value = parameter.default_value;
		switch (value.type) {
			case SPT_Bool: record["type"] = "bool"; record["default"] = value.bv; break;
			case SPT_Int: record["type"] = "int"; record["default"] = value.iv; break;
			case SPT_Float: record["type"] = "float"; record["default"] = value.fv; break;
			case SPT_String: record["type"] = "string"; record["default"] = value.sv; break;
			default: continue;
		}
		if (!parameter.label.empty())
			record["label"] = parameter.label;
		if (!parameter.description.empty())
			record["description"] = parameter.description;
		if (parameter.has_min)
			record["min"] = value.type == SPT_Int ? json(static_cast<int>(parameter.min)) : json(parameter.min);
		if (parameter.has_max)
			record["max"] = value.type == SPT_Int ? json(static_cast<int>(parameter.max)) : json(parameter.max);
		if (parameter.step > 0.0)
			record["step"] = value.type == SPT_Int ? json(static_cast<int>(parameter.step)) : json(parameter.step);
		parameters.push_back(std::move(record));
	}
	return json{{"version", LuaScriptParameterVersion}, {"bytecode_sha1", ComputeSHA1String(bytecode)}, {"parameters", std::move(parameters)}}.dump();
}

LuaScriptParameters ReadLuaScriptParameters(const std::string &metadata, const std::string &bytecode) {
	LuaScriptParameters schema;
	json root;
	if (!ParseJson(metadata, root) || !root.is_object() || root.size() != 3 || root.find("version") == root.end() ||
		!root["version"].is_number_integer() || root["version"] != LuaScriptParameterVersion || root.find("parameters") == root.end() ||
		!root["parameters"].is_array() || root.find("bytecode_sha1") == root.end() || root["bytecode_sha1"] != ComputeSHA1String(bytecode)) {
		schema.error = "Corrupt Lua parameters or bytecode revision mismatch.";
		return schema;
	}
	schema.declared = true;
	std::set<std::string> names;
	for (const auto &record : root["parameters"])
		if (!AppendParameter(schema, names, record, 0))
			break;
	return schema;
}

} // namespace hg
