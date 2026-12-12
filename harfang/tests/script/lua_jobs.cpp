// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#define TEST_NO_MAIN
#include "acutest.h"

#include "engine/scene.h"
#include "engine/scene_lua_vm.h"
#include "script/lua_jobs.h"

#include <chrono>
#include <cstring>

namespace {

hg::LuaJobProgram Program(const char *source) {
	return {std::make_shared<hg::LuaJobProgram::Chunk>(hg::LuaJobProgram::Chunk{"@test_job.lua", source})};
}

std::string Collect(hg::LuaJobs &jobs, lua_State *L, uint64_t id, hg::LuaObject &value, std::string &error) {
	const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
	do {
		const auto status = jobs.Poll(L, id, value, error);
		if (std::strcmp(status, "queued") && std::strcmp(status, "running"))
			return status;
		jobs.WaitForResult(20);
	} while (std::chrono::steady_clock::now() < deadline);
	return "test timed out";
}

} // namespace

void test_lua_jobs() {
	using namespace hg;
	LuaVM vm;
	LuaJobs jobs(8);
	LuaObject result;
	std::string error;
	const auto input = MakeLuaObj(vm, 7);
	const auto echo = Program("return function(v) return v end");
	const auto spin = Program("return function() while true do end end");
	SceneLuaVM scene_vm;
	TEST_CHECK(Execute(scene_vm.GetL(), "assert(hg.LuaJobs and hg.LoadLuaJobProgramFromAssets)", "scene VM bindings"));

	TEST_CHECK(Execute(vm, "value = {a = {7, string.char(97, 0, 98)}, b = false}\n"
		"alias = {}; alias = {alias, alias}\nsparse = {[2] = 9}", "input"));
	const auto table = Get(vm, "value");
	const auto copied = jobs.Submit(Program("return function(v) assert(not hg and not io and not require); return v end"), table, 1000, error);
	TEST_CHECK(copied != 0);
	TEST_CHECK(Execute(vm, "value.a[1] = 99", "mutation"));
	TEST_CHECK(Collect(jobs, vm, copied, result, error) == "completed");
	if (TEST_CHECK(bool(result)))
		TEST_CHECK(LuaObjValue(Get(Get(result, "a"), 1), -1) == 7);
	Set("copy", result);
	TEST_CHECK(Execute(vm, "assert(#copy.a[2] == 3 and copy.a[2]:byte(2) == 0 and copy.b == false)", "binary result"));
	TEST_CHECK(jobs.Submit(echo, Get(vm, "alias"), 1000, error) == 0);
	TEST_CHECK(jobs.Submit(echo, Get(vm, "sparse"), 1000, error) == 0);

	const auto timeout = jobs.Submit(spin, input, 10, error);
	TEST_CHECK(Collect(jobs, vm, timeout, result, error) == "timeout");
	TEST_CHECK(error.find("test_job.lua") != std::string::npos);
	const auto memory = jobs.Submit(Program("return function() return string.rep('x', 12 * 1024 * 1024) end"), input, 1000, error);
	TEST_CHECK(Collect(jobs, vm, memory, result, error) == "failed");
	const auto cancelled = jobs.Submit(spin, input, 2000, error);
	TEST_CHECK(jobs.Cancel(cancelled));
	TEST_CHECK(Collect(jobs, vm, cancelled, result, error) == "cancelled");

	Scene scene;
	auto node = scene.CreateNode("job owner");
	node.SetScript(0, scene.CreateScript("controller.lua"));
	const auto scoped = jobs.Submit(echo, input, 1000, error, scene.GetNodeJobOwner(node.ref, 0));
	TEST_CHECK(scoped != 0);
	TEST_CHECK(jobs.Submit(echo, input, 1000, error, scene.GetNodeJobOwner(node.ref, 0)) == 0);
	node.Disable();
	node.Enable();
	TEST_CHECK(Collect(jobs, vm, scoped, result, error) == "cancelled");
	const auto old_slot = jobs.Submit(echo, input, 1000, error, scene.GetNodeJobOwner(node.ref, 0));
	node.SetScript(1, scene.CreateScript("neighbor.lua"));
	TEST_CHECK(Collect(jobs, vm, old_slot, result, error) == "completed");
	const auto removed = jobs.Submit(echo, input, 1000, error, scene.GetNodeJobOwner(node.ref, 0));
	node.SetScript(0, scene.CreateScript("replacement.lua"));
	TEST_CHECK(Collect(jobs, vm, removed, result, error) == "cancelled");
	const auto destroyed = jobs.Submit(echo, input, 1000, error, scene.GetNodeJobOwner(node.ref));
	scene.DestroyNode(node);
	scene.CreateNode("new node");
	TEST_CHECK(Collect(jobs, vm, destroyed, result, error) == "cancelled");

	std::vector<uint64_t> queued;
	for (int i = 0; i < 64; ++i) {
		queued.push_back(jobs.Submit(echo, input, 1000, error));
		TEST_CHECK(queued.back() != 0);
	}
	TEST_CHECK(jobs.Submit(echo, input, 1000, error) == 0);
	for (const auto id : queued) {
		TEST_CHECK(Collect(jobs, vm, id, result, error) == "completed");
		TEST_CHECK(LuaObjValue(result, -1) == 7);
	}
	TEST_CHECK(jobs.GetPeakRunning() > 0 && jobs.GetPeakRunning() <= LuaJobMaxWorkers);
	TEST_CHECK(jobs.Submit(spin, input, 5000, error) != 0);
	jobs.Close();
	TEST_CHECK(jobs.Submit(echo, input, 1000, error) == 0);
}
