// HARFANG(R) Copyright (C) 2021 Emmanuel Julien, NWNC HARFANG. Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#include "foundation/string.h"

#include <cstdio>
#include <map>
#include <mutex>
#if _WIN32
#include <share.h>
#endif

namespace hg {

static std::map<std::string, std::string> id_to_path;
static std::mutex mutex;

// Logging must not use file helpers that emit warnings: a log hook can route
// those warnings back here while the log mutex is held. Allow live log readers
// on Windows instead of the exclusive sharing used by _wfopen_s for writes.
static bool WriteLogFile(const std::string &path, const std::string &text, bool append) {
#if _WIN32
	FILE *file = _wfsopen(utf8_to_wchar(path).c_str(), append ? L"a" : L"w", _SH_DENYNO);
#else
	FILE *file = fopen(path.c_str(), append ? "a" : "w");
#endif
	if (!file)
		return false;
	const bool written = fwrite(text.data(), 1, text.size(), file) == text.size();
	const bool closed = fclose(file) == 0;
	return written && closed;
}

bool DeclareLogFile(const std::string &id, const std::string &path) {
	std::lock_guard<std::mutex> lock(mutex);
	id_to_path[id] = path;

	return WriteLogFile(path, {}, false);
}

bool LogToFile(const std::string &id, const std::string &msg) {
	std::lock_guard<std::mutex> lock(mutex);

	const auto i = id_to_path.find(id);
	if (i == std::end(id_to_path))
		return false;

	return WriteLogFile(i->second, msg + "\n", true);
}

} // namespace hg
