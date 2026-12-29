// HARFANG(R) Copyright (C) 2022 NWNC. Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#define TEST_NO_MAIN
#include "acutest.h"

#include <cstring>
#include <limits>
#include <json/json.hpp>
#include "../utils.h"
#include "foundation/file.h"
#include "foundation/file_rw_interface.h"

// somewhere along the line minwindef.h is included...
#undef near
#undef far

#include "engine/scene.h"

#include "engine/assets.h"
#include "engine/assets_rw_interface.h"
#include "engine/forward_pipeline.h"
#include "engine/lua_script_parameters.h"
#include "engine/meta.h"
#include "engine/scene_forward_pipeline.h"
#include "engine/scene_lua_vm.h"
#if HG_ENABLE_BULLET3_SCENE_PHYSICS || HG_ENABLE_TAU_SCENE_PHYSICS
#include "engine/scene_physics.h"
#endif
#include "engine/scene_systems.h"
#if HG_ENABLE_BULLET3_SCENE_PHYSICS
#include "engine/scene_bullet3_physics.h"
#endif

#include "foundation/data.h"
#include "foundation/data_rw_interface.h"
#include "foundation/log.h"
#include "foundation/math.h"

using namespace hg;

#if HG_ENABLE_BULLET3_SCENE_PHYSICS || HG_ENABLE_TAU_SCENE_PHYSICS
static void test_ScenePhysicsBackendName() {
#if HG_ENABLE_BULLET3_SCENE_PHYSICS
	TEST_CHECK(strcmp(GetScenePhysicsBackendName(), "Bullet Physics") == 0);
#elif HG_ENABLE_TAU_SCENE_PHYSICS
	TEST_CHECK(strcmp(GetScenePhysicsBackendName(), "Tau") == 0);
#endif
}
#endif

static void test_ComponentGarbageCollection() {
	Scene scene;
	const auto transform = scene.CreateTransform();
	TEST_CHECK(transform.IsValid() == true);
	TEST_CHECK(scene.GarbageCollect() == 1);
	TEST_CHECK(transform.IsValid() == false);
}

static void test_DuplicateNodes() {
	PipelineResources resources;

	Scene scene;

	const auto lgt = CreatePointLight(scene, Mat4::Identity, 3.5f);
	const auto cam = CreateCamera(scene, Mat4::Identity, 0.25f, 1024.f);
	TEST_CHECK(scene.GetNodeCount() == 2);

	const auto out = DuplicateNodes(scene, {lgt.ref, cam.ref}, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo());
	TEST_CHECK(out.size() == 2);
	TEST_CHECK(scene.GetNodeCount() == 4);

	const auto lgt_copy = scene.GetNode(out[0]);
	TEST_CHECK(lgt_copy.GetLight().GetRadius() == 3.5f);

	const auto cam_copy = scene.GetNode(out[1]);
	TEST_CHECK(cam_copy.GetCamera().GetZFar() == 1024.f);
}

static void test_WalkHierarchy() {
	Scene scene;

	auto root0 = CreatePointLight(scene, Mat4::Identity, 0.f);
	root0.SetName("root0");
	auto a0 = CreatePointLight(scene, Mat4::Identity, 0.f);
	a0.SetName("a");
	a0.GetTransform().SetParent(root0.ref);

	auto root1 = CreatePointLight(scene, Mat4::Identity, 0.f);
	root1.SetName("root1");
	auto a1 = CreatePointLight(scene, Mat4::Identity, 0.f);
	a1.SetName("a");
	a1.GetTransform().SetParent(root1.ref);

	auto a2 = CreatePointLight(scene, Mat4::Identity, 0.f);
	a2.SetName("a");

	auto r = scene.GetNodeEx("a"); // GetNodeEx_ walks the hierarchy and should skip a0 and a1 to return a2
	TEST_CHECK(r == a2);

	r = scene.GetNodeEx("root1/a");
	TEST_CHECK(r == a1);

	r = scene.GetNodeEx("root0/a");
	TEST_CHECK(r == a0);
}

static void test_DisableLightNodes() {
	Scene scene;

	std::vector<Node> lgts;
	for (int i = 0; i < 6; ++i)
		lgts.push_back(CreatePointLight(scene, Mat4::Identity, 1.f));

	std::vector<ForwardPipelineLight> out_lights;

	GetSceneForwardPipelineLights(scene, out_lights);
	TEST_CHECK(out_lights.size() == 6);

	lgts[0].Disable();
	lgts[2].Disable();
	lgts[4].Disable();

	GetSceneForwardPipelineLights(scene, out_lights);
	TEST_CHECK(out_lights.size() == 3);

	for (auto lgt : lgts)
		lgt.Enable();

	GetSceneForwardPipelineLights(scene, out_lights);
	TEST_CHECK(out_lights.size() == 6);

	for (auto lgt : lgts)
		lgt.Disable();

	GetSceneForwardPipelineLights(scene, out_lights);
	TEST_CHECK(out_lights.size() == 0);
}

static void test_DisableObjectNodes() {
	Model mdl;
	mdl.bounds.push_back(MinMaxFromPositionSize({0, 0, 0}, {1, 1, 1}));
	mdl.lists.push_back({BGFX_INVALID_HANDLE, BGFX_INVALID_HANDLE});
	mdl.mats.push_back(0);

	PipelineResources resources;
	const auto mdl_ref = resources.models.Add("mdl", mdl);

	Scene scene;

	std::vector<Node> objs;
	for (int i = 0; i < 6; ++i)
		objs.push_back(CreateObject(scene, Mat4::Identity, mdl_ref, {{}}));

	std::vector<ModelDisplayList> opaque, transparent;
	std::vector<SkinnedModelDisplayList> opaque_skinned, transparent_skinned;

	scene.GetModelDisplayLists(opaque, transparent, opaque_skinned, transparent_skinned, resources);
	TEST_CHECK(opaque.size() == 6);

	objs[0].Disable();
	objs[2].Disable();
	objs[4].Disable();

	scene.GetModelDisplayLists(opaque, transparent, opaque_skinned, transparent_skinned, resources);
	TEST_CHECK(opaque.size() == 3);

	for (auto &obj : objs)
		obj.Enable();

	scene.GetModelDisplayLists(opaque, transparent, opaque_skinned, transparent_skinned, resources);
	TEST_CHECK(opaque.size() == 6);

	for (auto &obj : objs)
		obj.Disable();

	scene.GetModelDisplayLists(opaque, transparent, opaque_skinned, transparent_skinned, resources);
	TEST_CHECK(opaque.size() == 0);
}

static void test_LoadSaveEmptyScene() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		TEST_CHECK(scene.GetAllNodeCount() == 0);
		TEST_CHECK(SaveSceneJsonToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneJsonFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetAllNodeCount() == 0);
	}
}


static void test_LoadSaveEmptySceneBinary() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		TEST_CHECK(scene.GetAllNodeCount() == 0);
		TEST_CHECK(SaveSceneBinaryToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneBinaryFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetAllNodeCount() == 0);
	}
}

static void test_LoadSceneBinaryVersion10() {
	// Saved by the version 10 Lua runtime: two rigid bodies followed by a cube
	// collision and named nodes. Neither body contains the version 11 CCD byte.
	const uint8_t legacy_scene[] = {
		0x48, 0x47, 0x46, 0x46, 0x01, 0x0a, 0x00, 0x00, 0x00, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00,
		0x00, 0x00, 0x40, 0x80, 0xbf, 0x9f, 0x20, 0x01, 0x00, 0x00, 0x00, 0x60, 0x00, 0x01, 0x00, 0x00,
		0x00, 0x01, 0x00, 0x00, 0xe0, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00,
		0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x07, 0x00, 0x64, 0x79, 0x6e, 0x61, 0x6d, 0x69,
		0x63, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
		0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0xff, 0xff, 0xff, 0xff, 0x01, 0x00, 0x00, 0x00, 0x09, 0x00, 0x6b, 0x69, 0x6e, 0x65, 0x6d,
		0x61, 0x74, 0x69, 0x63, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
		0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0xff, 0xff, 0xff, 0xff,
	};
	Data data(legacy_scene, sizeof(legacy_scene));
	data.Rewind();
	PipelineResources resources;
	Scene scene;
	LoadSceneContext ctx;
	TEST_ASSERT(LoadSceneBinaryFromData(data, "version10", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx));
	TEST_CHECK(scene.GetAllNodeCount() == 2);
	const auto dynamic = scene.GetNode("dynamic");
	const auto body = dynamic.GetRigidBody();
	TEST_ASSERT(body.IsValid());
	TEST_CHECK(body.GetType() == RBT_Dynamic);
	TEST_CHECK(AlmostEqual(body.GetLinearDamping(), 0.25f, 0.005f));
	TEST_CHECK(AlmostEqual(body.GetAngularDamping(), 0.5f, 0.005f));
	TEST_CHECK(AlmostEqual(body.GetRestitution(), 0.75f, 0.005f));
	TEST_CHECK(AlmostEqual(body.GetFriction(), 0.625f, 0.005f));
	TEST_CHECK(AlmostEqual(body.GetRollingFriction(), 0.125f, 0.005f));
	TEST_CHECK(!body.GetContinuousCollisionDetection());
	TEST_ASSERT(dynamic.GetCollision(0).IsValid());
	TEST_CHECK(dynamic.GetCollision(0).GetType() == CT_Cube);
	TEST_CHECK(dynamic.GetCollision(0).GetMass() == 7.f);
	const auto other = scene.GetNode("kinematic").GetRigidBody();
	TEST_ASSERT(other.IsValid());
	TEST_CHECK(other.GetType() == RBT_Kinematic);
	TEST_CHECK(AlmostEqual(other.GetFriction(), 0.375f, 0.005f));
	TEST_CHECK(!other.GetContinuousCollisionDetection());
	TEST_CHECK(data.GetCursor() == data.GetSize());

	// Accepting the previous version must not accept older or future layouts.
	for (uint32_t version : {9u, GetSceneBinaryFormatVersion() + 1}) {
		Data unsupported(legacy_scene, sizeof(legacy_scene));
		unsupported.SetCursor(sizeof(uint32_t) + sizeof(uint8_t));
		Write(unsupported, version);
		unsupported.Rewind();
		Scene rejected;
		LoadSceneContext rejected_ctx;
		TEST_CHECK(!LoadSceneBinaryFromData(unsupported, "unsupported", rejected, g_assets_reader, g_assets_read_provider, resources,
			GetForwardPipelineInfo(), rejected_ctx, LSSF_All | LSSF_Silent));
		TEST_CHECK(rejected.GetAllNodeCount() == 0);
	}
}

static void test_LoadSaveRigidBodyContinuousCollisionDetection() {
	PipelineResources resources;

	Data json_data;
	{
		Scene scene;
		auto node = scene.CreateNode();
		auto rigid_body = scene.CreateRigidBody();
		rigid_body.SetContinuousCollisionDetection(true);
		node.SetRigidBody(rigid_body);
		TEST_CHECK(SaveSceneJsonToData(json_data, scene, resources));
	}
	json_data.Rewind();
	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneJsonFromData(
			json_data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx));
		const auto nodes = scene.GetAllNodes();
		TEST_CHECK(nodes.size() == 1);
		TEST_CHECK(nodes[0].GetRigidBody().GetContinuousCollisionDetection());
	}

	Data binary_data;
	{
		Scene scene;
		auto node = scene.CreateNode();
		auto rigid_body = scene.CreateRigidBody();
		rigid_body.SetContinuousCollisionDetection(true);
		node.SetRigidBody(rigid_body);
		TEST_CHECK(SaveSceneBinaryToData(binary_data, scene, resources));
	}
	binary_data.Rewind();
	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneBinaryFromData(
			binary_data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx));
		const auto nodes = scene.GetAllNodes();
		TEST_CHECK(nodes.size() == 1);
		TEST_CHECK(nodes[0].GetRigidBody().GetContinuousCollisionDetection());
	}
}

struct SceneAnimLogCapture {
	int invalid_scene_animation_warnings{0};
};

static void CaptureSceneAnimLog(const char *msg, int mask, const char *details, void *user) {
	(void)details;

	auto &capture = *reinterpret_cast<SceneAnimLogCapture *>(user);
	if ((mask & LL_Warning) && msg && std::strcmp(msg, "Invalid scene animation") == 0)
		++capture.invalid_scene_animation_warnings;
}

static void test_PlayNodeSceneAnimWithoutSceneAnimTrack() {
	Scene scene;

	auto node = scene.CreateNode("node");
	node.SetTransform(scene.CreateTransform());

	Anim node_anim;
	node_anim.t_start = time_from_ms(0);
	node_anim.t_end = time_from_ms(1000);
	node_anim.vec3_tracks.push_back({"Position", {}});
	SetKey(node_anim.vec3_tracks.back(), node_anim.t_start, Vec3::Zero);
	SetKey(node_anim.vec3_tracks.back(), node_anim.t_end, Vec3::One);

	SceneAnim scene_anim;
	scene_anim.name = "node_anim";
	scene_anim.t_start = node_anim.t_start;
	scene_anim.t_end = node_anim.t_end;
	scene_anim.node_anims.push_back({node.ref, scene.AddAnim(node_anim)});

	const auto scene_anim_ref = scene.AddSceneAnim(scene_anim);

	SceneAnimLogCapture capture;
	set_log_hook(CaptureSceneAnimLog, &capture);
	const auto play_ref = scene.PlayAnim(scene_anim_ref);
	set_log_hook(nullptr, nullptr);

	TEST_CHECK(play_ref != InvalidScenePlayAnimRef);
	TEST_CHECK(capture.invalid_scene_animation_warnings == 0);

	SceneAnim broken_scene_anim;
	broken_scene_anim.name = "broken";
	broken_scene_anim.scene_anim = scene.AddAnim({});
	scene.DestroyAnim(broken_scene_anim.scene_anim);

	const auto broken_scene_anim_ref = scene.AddSceneAnim(broken_scene_anim);

	capture = {};
	set_log_hook(CaptureSceneAnimLog, &capture);
	scene.PlayAnim(broken_scene_anim_ref);
	set_log_hook(nullptr, nullptr);

	TEST_CHECK(capture.invalid_scene_animation_warnings == 1);
}

static void test_LoadSaveObject() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		for (int i = 0; i < 1000; ++i) {
			Node node = scene.CreateNode("object");
			node.SetObject(scene.CreateObject());
			node.SetTransform(scene.CreateTransform());
		}
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Object).size() == 1000);
		TEST_CHECK(SaveSceneJsonToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneJsonFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Object).size() == 1000);
	}
}

static void test_LoadSaveObjectBinary() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		for (int i = 0; i < 1000; ++i) {
			auto node = scene.CreateNode("object");
			node.SetObject(scene.CreateObject());
			node.SetTransform(scene.CreateTransform());
		}
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Object).size() == 1000);
		TEST_CHECK(SaveSceneBinaryToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneBinaryFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Object).size() == 1000);
	}
}

static void test_LoadSaveCamera() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		for (int i = 0; i < 1000; ++i) {
			auto node = scene.CreateNode("camera");
			node.SetCamera(scene.CreateCamera());
			node.SetTransform(scene.CreateTransform());
		}
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Camera).size() == 1000);
		TEST_CHECK(SaveSceneJsonToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneJsonFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Camera).size() == 1000);
	}
}

static void test_LoadSaveCameraBinary() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		for (int i = 0; i < 1000; ++i) {
			auto node = scene.CreateNode("camera");
			node.SetCamera(scene.CreateCamera());
			node.SetTransform(scene.CreateTransform());
		}
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Camera).size() == 1000);
		TEST_CHECK(SaveSceneBinaryToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneBinaryFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) ==  true);
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Camera).size() == 1000);
	}
}

static void test_LoadSaveLight() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		for (int i = 0; i < 1000; ++i) {
			auto node = scene.CreateNode("light");
			node.SetLight(scene.CreateLight());
			node.SetTransform(scene.CreateTransform());
		}
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Light).size() == 1000);
		TEST_CHECK(SaveSceneJsonToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneJsonFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Light).size() == 1000);
	}
}

static void test_LoadSaveLightBinary() {
	PipelineResources resources;

	Data data;
	{
		Scene scene;
		for (int i = 0; i < 1000; ++i) {
			auto node = scene.CreateNode("light");
			node.SetLight(scene.CreateLight());
			node.SetTransform(scene.CreateTransform());
		}
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Light).size() == 1000);
		TEST_CHECK(SaveSceneBinaryToData(data, scene, resources) == true);
	}

	data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneBinaryFromData(data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		TEST_CHECK(scene.GetNodesWithComponent(NCI_Light).size() == 1000);
	}
}

static void test_SpotLightShadowRange() {
	Scene scene;

	auto light = scene.CreateSpotLight(3.f, Deg(10.f), Deg(15.f));
	TEST_CHECK(AlmostEqual(scene.GetLightShadowNear(light.ref), 0.1f));
	TEST_CHECK(AlmostEqual(scene.GetLightShadowFar(light.ref), 100.f));

	scene.SetLightShadowNear(light.ref, 0.25f);
	scene.SetLightShadowFar(light.ref, 25.f);
	TEST_CHECK(AlmostEqual(light.GetShadowNear(), 0.25f));
	TEST_CHECK(AlmostEqual(light.GetShadowFar(), 25.f));

	light.SetShadowNear(0.f);
	TEST_CHECK(AlmostEqual(light.GetShadowNear(), 0.0001f, 1e-6f));

	light.SetShadowFar(light.GetShadowNear());
	TEST_CHECK(AlmostEqual(light.GetShadowFar(), light.GetShadowNear() + 0.0001f, 1e-6f));

	light.SetShadowFar(5.f);
	light.SetShadowNear(5.f);
	TEST_CHECK(AlmostEqual(light.GetShadowNear(), 4.9999f, 1e-5f));

	const auto configured = scene.CreateSpotLight(4.f, Deg(12.f), Deg(20.f), Color::White, Color::White, 0.f, LST_None, default_shadow_bias, 0.5f, 50.f);
	TEST_CHECK(AlmostEqual(configured.GetShadowNear(), 0.5f));
	TEST_CHECK(AlmostEqual(configured.GetShadowFar(), 50.f));
}

static void test_ForwardPipelineSpotLightShadowRangePropagation() {
	Scene scene;

	CreateSpotLight(scene, Mat4::Identity, 6.f, Deg(10.f), Deg(20.f), Color::White, Color::White, 0.f, LST_Map, default_shadow_bias, 0.35f, 35.f);

	std::vector<ForwardPipelineLight> out_lights;
	GetSceneForwardPipelineLights(scene, out_lights);

	TEST_CHECK(out_lights.size() == 1);
	TEST_CHECK(out_lights[0].type == FPLT_Spot);
	TEST_CHECK(AlmostEqual(out_lights[0].shadow_near, 0.35f));
	TEST_CHECK(AlmostEqual(out_lights[0].shadow_far, 35.f));
}

static void test_LoadSaveSpotLightShadowRange() {
	PipelineResources resources;

	Data json_data;
	{
		Scene scene;
		CreateSpotLight(scene, Mat4::Identity, 8.f, Deg(15.f), Deg(25.f), Color::White, Color::White, 0.f, LST_Map, default_shadow_bias, 0.4f, 40.f);
		TEST_CHECK(SaveSceneJsonToData(json_data, scene, resources) == true);
	}

	json_data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneJsonFromData(json_data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		const auto lights = scene.GetLights();
		TEST_CHECK(lights.size() == 1);
		TEST_CHECK(AlmostEqual(lights[0].GetLight().GetShadowNear(), 0.4f));
		TEST_CHECK(AlmostEqual(lights[0].GetLight().GetShadowFar(), 40.f));
	}

	Data binary_data;
	{
		Scene scene;
		CreateSpotLight(scene, Mat4::Identity, 8.f, Deg(15.f), Deg(25.f), Color::White, Color::White, 0.f, LST_Map, default_shadow_bias, 0.6f, 60.f);
		TEST_CHECK(SaveSceneBinaryToData(binary_data, scene, resources) == true);
	}

	binary_data.Rewind();

	{
		Scene scene;
		LoadSceneContext ctx;
		TEST_CHECK(LoadSceneBinaryFromData(binary_data, "data", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx) == true);
		const auto lights = scene.GetLights();
		TEST_CHECK(lights.size() == 1);
		TEST_CHECK(AlmostEqual(lights[0].GetLight().GetShadowNear(), 0.6f));
		TEST_CHECK(AlmostEqual(lights[0].GetLight().GetShadowFar(), 60.f));
	}
}

static void test_SceneLuaVM() {
	Scene scene;
	const auto node = CreateScript(scene);

	SceneLuaVM vm;
	vm.OverrideScriptSource(node.GetScript(0).ref, "print('Hello SceneLuaVM!')");
	SceneSyncToSystemsFromAssets(scene, vm);

	TEST_CHECK(vm.GetScriptCount() == 1);
	TEST_CHECK(vm.GarbageCollect(scene).empty() == true);

	scene.DestroyNode(node);
	TEST_CHECK(scene.GarbageCollect() > 0);

	const auto script_garbage = vm.GarbageCollect(scene);
	TEST_CHECK(script_garbage.empty() == false);

	vm.DestroyScripts(script_garbage);
	TEST_CHECK(vm.GetScriptCount() == 0);
}

static void test_LuaScriptParameters() {
	const std::string source = "\xef\xbb\xbf#!/usr/bin/env lua\r\n"
		"--[=[ licence\r\n-- @harfang version 2\r\n]=]\r\n"
		"-- @harfang version 1\r\n"
		"-- @harfang param {\"name\":\"rate\",\"type\":\"float\",\"default\":0.1,\"min\":0.1,\"max\":4.0,\"step\":0.1}\r\n"
		"-- @harfang param {\"name\":\"label\",\"type\":\"string\",\"default\":\"default\"}\r\n"
		"function OnSetScriptValue(name)\n\tG.initial = label .. ':' .. tostring(rate)\nend\n"
		"function OnAttachToNode(node)\n\tG.attached = label\nend\n"
		"-- @harfang version 2\n";

	const auto schema = ParseLuaScriptParameters(source);
	TEST_ASSERT(schema.declared && schema.error.empty() && schema.parameters.size() == 2);
	const auto metadata = WriteLuaScriptParameters(schema, "compiled revision");
	const auto read = ReadLuaScriptParameters(metadata, "compiled revision");
	TEST_ASSERT(read.error.empty() && read.parameters.size() == 2);
	TEST_CHECK(read.parameters.front().step == schema.parameters.front().step);
	TEST_CHECK(!ReadLuaScriptParameters(metadata, "other bytecode").error.empty());
	const auto duplicate = ParseLuaScriptParameters("-- @harfang version 1\n-- @harfang param {\"name\":\"x\",\"type\":\"bool\",\"default\":true,\"default\":false}");
	TEST_CHECK(!duplicate.error.empty() && duplicate.error_line == 2);

	Scene scene;
	auto node = CreateScript(scene, "demo.lua");
	auto script = node.GetScript(0);
	ScriptParam override{SPT_Float};
	override.fv = 2.0f;
	script.SetParam("rate", override);
	ScriptParam wrong_type{SPT_Int};
	wrong_type.iv = 3;
	script.SetParam("label", wrong_type);

	SceneLuaVM vm;
	vm.OverrideScriptSource(script.ref, source.substr(source.find("--[=[")));
	SceneSyncToSystemsFromAssets(scene, vm);
	TEST_CHECK(LuaObjValue(vm.GetGlobal("initial"), std::string{}) == "default:2.0");
	TEST_CHECK(LuaObjValue(vm.GetGlobal("attached"), std::string{}) == "default");
	TEST_CHECK(script.HasParam("label"));

	SceneClearSystems(scene, vm);
	node = CreateScript(scene, "demo.lua");
	script = node.GetScript(0);
	script.SetParam("rate", override);
	TEST_CHECK(scene.RemoveScriptParam(script.ref, "rate"));
	TEST_CHECK(!script.HasParam("rate"));
	vm.OverrideScriptSource(script.ref, source.substr(source.find("--[=[")));
	SceneSyncToSystemsFromAssets(scene, vm);
	TEST_CHECK(AlmostEqual(LuaObjValue(vm.GetScriptValue(script.ref, "rate"), -1.0f), 0.1f));
}

static void test_NodeScriptSlotsRoundTrip() {
	Scene source;
	auto node = source.CreateNode("node");
	node.SetScript(2, source.CreateScript("later.lua"));
	node.SetScript(0, source.CreateScript("old.lua"));
	node.SetScript(0, source.CreateScript("replacement.lua"));
	TEST_CHECK(node.GetScriptCount() == 3);

	PipelineResources resources;
	for (const bool binary : {false, true}) {
		Data data;
		TEST_ASSERT(binary ? SaveSceneBinaryToData(data, source, resources) : SaveSceneJsonToData(data, source, resources));
		data.Rewind();
		Scene scene;
		LoadSceneContext context;
		const auto &pipeline = GetForwardPipelineInfo();
		TEST_ASSERT(binary ? LoadSceneBinaryFromData(data, "slots", scene, g_assets_reader, g_assets_read_provider, resources, pipeline, context)
						   : LoadSceneJsonFromData(data, "slots", scene, g_assets_reader, g_assets_read_provider, resources, pipeline, context));
		const auto result = scene.GetNode("node");
		TEST_CHECK(result.GetScriptCount() == 3);
		TEST_CHECK(result.GetScript(0).GetPath() == "replacement.lua");
		TEST_CHECK(!result.GetScript(1).IsValid());
		TEST_CHECK(result.GetScript(2).GetPath() == "later.lua");
	}
}

static void test_LuaScriptSceneOnUpdateEventCallback() {
	SceneLuaVM vm;
	TEST_CHECK(Execute(vm.GetL(), "G.on_update = 0;", "bootstrap") == true);

	Scene scene;
	auto script = scene.CreateScript();
	vm.OverrideScriptSource(script.ref, "\
function OnUpdate(scene)\n\
G.on_update = G.on_update + 1\n\
end\n\
");
	scene.SetScript(0, script);

	SceneSyncToSystemsFromAssets(scene, vm);

	SceneClocks clocks;
	for (int i = 0; i < 32; ++i)
		SceneUpdateSystems(scene, clocks, 0, vm);

	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_update"), -1) == 32);
}


static void test_LuaScriptSceneOnCreateOnDestroyEventCallback() {
	SceneLuaVM vm;
	TEST_CHECK(Execute(vm.GetL(), "G.on_attach = 0; G.on_destroy = 0;", "bootstrap") == true);

	Scene scene;
	auto script = scene.CreateScript();
	scene.SetScript(0, script);
	vm.OverrideScriptSource(script.ref, "\
function OnAttachToScene(scene)\n\
	G.on_attach = G.on_attach + 1\n\
end\n\
\n\
function OnDestroy()\n\
	G.on_destroy = G.on_destroy + 1\n\
end\n\
");

	SceneSyncToSystemsFromAssets(scene, vm);
	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_attach"), -1) == 1);
	scene.SetScript(0, {});
	SceneGarbageCollectSystems(scene, vm);
	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_destroy"), -1) == 1);
}

static void test_LuaScriptNodeOnAttachOnDetachEventCallback() {
	SceneLuaVM vm;
	TEST_CHECK(Execute(vm.GetL(), "G.on_attach = 0; G.on_destroy = 0;", "bootstrap") == true);

	Scene scene;
	auto node = scene.CreateNode();
	auto script = scene.CreateScript();
	node.SetScript(0, script);

	vm.OverrideScriptSource(script.ref, "\
function OnAttachToNode(node)\n\
	G.on_attach = G.on_attach + 1\n\
end\n\
\n\
function OnDestroy(node)\n\
	G.on_destroy = G.on_destroy + 1\n\
end\n\
");

	SceneSyncToSystemsFromAssets(scene, vm);
	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_attach"), -1) == 1);
	scene.DestroyNode(node);
	SceneGarbageCollectSystems(scene, vm);
	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_destroy"), -1) == 1);
}

static void test_LuaScriptNodeOnUpdateEventCallback() {
	Scene scene;
	auto script = scene.CreateScript();
	scene.CreateNode().SetScript(0, script);

	SceneLuaVM vm;
	TEST_CHECK(Execute(vm.GetL(), "G.on_update = 0;", "bootstrap") == true);
	vm.OverrideScriptSource(script.ref, "\
function OnUpdate(node)\n\
	G.on_update = G.on_update + 1\n\
end\n\
");

	SceneSyncToSystemsFromAssets(scene, vm);

	SceneClocks clocks;
	for (int i = 0; i < 32; ++i)
		SceneUpdateSystems(scene, clocks, 0, vm);

	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_update"), -1) == 32);
}

static void test_LuaScriptOnDestroyCalledBySceneClear() {
	SceneLuaVM vm;
	TEST_CHECK(Execute(vm.GetL(), "G.on_destroy = 0;", "bootstrap") == true);

	Scene scene;
	auto script = scene.CreateScript();
	vm.OverrideScriptSource(script.ref, "\
function OnDestroy()\n\
	G.on_destroy = G.on_destroy + 1;\n\
end\n\
");

	SceneSyncToSystemsFromAssets(scene, vm);
	SceneClearSystems(scene, vm);

	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "on_destroy"), -1) == 1);
}

static void test_LuaScriptWriteToG() {
	Scene scene;
	const auto script = scene.CreateScript();

	SceneLuaVM vm;
	vm.OverrideScriptSource(script.ref, "G.value = 127");
	SceneSyncToSystemsFromAssets(scene, vm);

	TEST_CHECK(LuaObjValue(Get(vm.GetG(), "value"), -1) == 127);
}

#if HG_ENABLE_BULLET3_SCENE_PHYSICS
static void test_PhysicDynamicRigidBodyFreefall() {
	Scene scene;
	auto sphere = CreatePhysicSphere(scene, 0.5, Mat4::Identity, {}, {}, 1.f);

	SceneBullet3Physics physics;
	SceneSyncToSystemsFromAssets(scene, physics);

	SceneClocks clocks;
	time_ns physics_step = time_from_ms(10);
	int max_physics_step = 64;
	for (int i = 0; i < 16; ++i) {
		SceneUpdateSystems(scene, clocks, time_from_ms(16), physics, physics_step, max_physics_step);
	}
	TEST_CHECK(GetT(sphere.GetTransform().GetWorld()).y < -0.3f);
}

static void test_PhysicKinematicRigidBodyNoFreefall() {
	Scene scene;
	auto sphere = CreatePhysicSphere(scene, 0.5, Mat4::Identity, {}, {}, 1.f);
	sphere.GetRigidBody().SetType(RBT_Kinematic);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	time_ns dt = time_from_ms(10);
	for (int i = 0; i < 16; ++i) {
		scene.ReadyWorldMatrices();
		physics.StepSimulation(dt);
		physics.SyncTransformsToScene(scene);
	}

	TEST_CHECK(GetT(sphere.GetTransform().GetWorld()).y == 0.f);
}

static void test_PhysicDynamicVsStaticRigidBodyCollisionCallback() {
	Scene scene;
	auto sphere = CreatePhysicSphere(scene, 0.5, TranslationMat4({0, 5, 0}), {}, {}, 1.f);
	auto ground = CreatePhysicCube(scene, {10, 1, 10}, TranslationMat4({0, -0.5f, 0}), {}, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);
	physics.NodeStartTrackingCollisionEvents(sphere.ref);

	time_ns dt = time_from_ms(10);
	size_t collision_count = 0;
	for (int i = 0; i < 256; ++i) {
		physics.StepSimulation(dt);
		NodePairContacts contacts;
		physics.CollectCollisionEvents(scene, contacts);
		collision_count += contacts.size();
	}

	TEST_CHECK(collision_count > 0);
}

static void test_PhysicDeactivationCanBeDisabledAndReenabled() {
	Scene scene;
	auto cube = CreatePhysicCube(scene, {1, 1, 1}, TranslationMat4({0, 0.5f, 0}), {}, {}, 1.f);
	CreatePhysicCube(scene, {10, 1, 10}, TranslationMat4({0, -0.5f, 0}), {}, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	TEST_CHECK(physics.NodeGetDeactivation(cube));
	TEST_CHECK(!physics.NodeIsSleeping(cube));
	physics.NodeSetDeactivation(cube, false);
	TEST_CHECK(!physics.NodeGetDeactivation(cube));

	// Bullet's ordinary setActivationState cannot leave
	// DISABLE_DEACTIVATION. Verify that the public API can and remains
	// idempotent once deactivation has been restored.
	physics.NodeSetDeactivation(cube, true);
	TEST_CHECK(physics.NodeGetDeactivation(cube));
	physics.NodeSetDeactivation(cube, true);
	TEST_CHECK(physics.NodeGetDeactivation(cube));

	// Natural WANTS_DEACTIVATION/ISLAND_SLEEPING transitions must not make
	// the getter report that deactivation itself was disabled.
	for (int i = 0; i < 600; ++i)
		physics.StepSimulation(time_from_ms(16), time_from_ms(16), 1);
	TEST_CHECK(physics.NodeGetDeactivation(cube));
	TEST_CHECK(physics.NodeIsSleeping(cube));
}

static void test_PhysicKinematicRigidBodyCollideWorld() {
	Scene scene;
	auto sphere = CreatePhysicSphere(scene, 0.5, TranslationMat4({0, 0, 0}), {}, {}, 1.f);
	sphere.GetRigidBody().SetType(RBT_Kinematic);
	auto ground = CreatePhysicCube(scene, {10, 1, 10}, TranslationMat4({0, -0.5f, 0}), {}, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	const auto collisions = physics.NodeCollideWorld(sphere, sphere.GetTransform().GetWorld());
	TEST_CHECK(collisions.size() > 0);
}

static void test_PhysicRaycastFirstHit() {
	Scene scene;
	CreatePhysicCube(scene, {1, 1, 1}, Mat4::Identity, InvalidModelRef, {}, 0.f);
	const auto closest_node = CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, -1.f}), InvalidModelRef, {}, 0.f);
	CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, 1.f}), InvalidModelRef, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	const auto out = physics.RaycastFirstHit(scene, {0, 0, -10.f}, {0, 0, 10.f});
	TEST_CHECK(out.node.IsValid() == true);
	TEST_CHECK(out.node == closest_node);
}

static void test_PhysicRaycastFirstHitOutOfReach() {
	Scene scene;
	CreatePhysicCube(scene, {1, 1, 1}, Mat4::Identity, InvalidModelRef, {}, 0.f);
	const auto closest_node = CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, -1.f}), InvalidModelRef, {}, 0.f);
	CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, 1.f}), InvalidModelRef, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	const auto out = physics.RaycastFirstHit(scene, {0, 0, -10.f}, {0, 0, -2.f});
	TEST_CHECK(out.node.IsValid() == false);
}

static void test_PhysicRaycastAllHits() {
	Scene scene;
	const auto middle_node = CreatePhysicCube(scene, {1, 1, 1}, Mat4::Identity, InvalidModelRef, {}, 0.f);
	const auto closest_node = CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, -1.f}), InvalidModelRef, {}, 0.f);
	const auto farthest_node = CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, 1.f}), InvalidModelRef, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	const auto out = physics.RaycastAllHits(scene, {0, 0, -10.f}, {0, 0, 10.f});
	TEST_CHECK(out.size() == 3);

	// Nodes are not returned in distance order.
	// Here we just check if there's no duplicates/weird result (it should not).
	int found = 0;
	const hg::Node nodes[] = {middle_node, closest_node, farthest_node};
	for (int j = 0; j < 3; j++) {
		for (int i = 0; i < out.size(); i++) {
			if (out[i].node == nodes[j]) {
				found++;
			}
		}
		TEST_CHECK(found == (j + 1));
	}
}

static void test_PhysicRaycastAllHitsOutOfReach() {
	Scene scene;
	CreatePhysicCube(scene, {1, 1, 1}, Mat4::Identity, InvalidModelRef, {}, 0.f);
	CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, -1.f}), InvalidModelRef, {}, 0.f);
	CreatePhysicCube(scene, {.1f, .1f, .1f}, TranslationMat4({0, 0, 1.f}), InvalidModelRef, {}, 0.f);

	SceneBullet3Physics physics;
	physics.SceneCreatePhysicsFromAssets(scene);

	const auto out = physics.RaycastAllHits(scene, {0, 0, -10.f}, {0, 0, -2.f});
	TEST_CHECK(out.empty() == true);
}
#endif // HG_ENABLE_BULLET3_SCENE_PHYSICS

static void test_GaussianSceneComponent() {
	PipelineResources resources;
	const auto ref = SkipLoadOrQueueGaussianSplatLoad(g_assets_reader, g_assets_read_provider, "missing.hgs", resources, false, true);
	TEST_CHECK(ref != InvalidGaussianSplatModelRef);
	TEST_CHECK(resources.gaussian_splats.GetName(ref) == "missing.hgs");
	Scene source;
	auto parent = source.CreateNode("parent");
	parent.SetTransform(source.CreateTransform({10, 0, 0}));
	auto first = source.CreateNode("first");
	first.SetTransform(source.CreateTransform());
	first.GetTransform().SetParent(parent.ref);
	auto component = source.CreateGaussianSplat(ref, .25f);
	first.SetGaussianSplat(component);
	auto second = source.CreateNode("second");
	second.SetGaussianSplat(component);
	TEST_CHECK(source.GetNodesWithComponent(NCI_GaussianSplat).size() == 2);
	component.SetEnabled(false);
	component.SetOpacity(std::numeric_limits<float>::quiet_NaN());
	TEST_CHECK(component.GetOpacity() == .25f);
	TEST_CHECK(!second.GetGaussianSplat().GetEnabled());
	TEST_CHECK(source.GarbageCollect() == 0);
	for (bool binary : {false, true}) {
		Data bytes;
		TEST_ASSERT(binary ? SaveSceneBinaryToData(bytes, source, resources) : SaveSceneJsonToData(bytes, source, resources));
		bytes.Rewind();
		Scene loaded;
		PipelineResources loaded_resources;
		LoadSceneContext ctx;
		const uint32_t flags = LSSF_All | LSSF_DoNotLoadResources;
		TEST_ASSERT(binary ? LoadSceneBinaryFromData(bytes, "gaussian", loaded, g_assets_reader, g_assets_read_provider, loaded_resources,
													 GetForwardPipelineInfo(), ctx, flags)
						   : LoadSceneJsonFromData(bytes, "gaussian", loaded, g_assets_reader, g_assets_read_provider, loaded_resources,
												   GetForwardPipelineInfo(), ctx, flags));
		const auto a = loaded.GetNode("first").GetGaussianSplat(), b = loaded.GetNode("second").GetGaussianSplat();
		TEST_ASSERT(a.IsValid());
		TEST_CHECK(a == b);
		TEST_CHECK(a.GetOpacity() == .25f);
		TEST_CHECK(!a.GetEnabled());
		TEST_CHECK(loaded_resources.gaussian_splats.GetName(a.GetModelRef()) == "missing.hgs");
		TEST_CHECK(loaded.GetNode("first").GetTransform().GetParent() == loaded.GetNode("parent").ref);
		TEST_CHECK(loaded_resources.gaussian_splat_loads.empty());
		loaded.Clear();
		TEST_CHECK(!a.IsValid());
	}
	const auto copies = DuplicateNodes(source, {first.ref}, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo());
	TEST_ASSERT(copies.size() == 1);
	TEST_CHECK(source.GetNode(copies[0]).HasGaussianSplat());
	TEST_CHECK(source.GetNode(copies[0]).GetGaussianSplat().GetModelRef() == ref);
	first.RemoveGaussianSplat();
	source.GarbageCollect();
	TEST_CHECK(component.IsValid());
	second.RemoveGaussianSplat();
	source.GarbageCollect();
	TEST_CHECK(!component.IsValid());
	source.DestroyNode(copies[0]);
	source.GarbageCollect();
	TEST_CHECK(source.GetAllNodesWithComponent(NCI_GaussianSplat).empty());
	// A previously unloaded reference can be queued without duplicating requests.
	SkipLoadOrQueueGaussianSplatLoad(g_assets_reader, g_assets_read_provider, "queued-missing.hgs", resources, true, false);
	SkipLoadOrQueueGaussianSplatLoad(g_assets_reader, g_assets_read_provider, "queued-missing.hgs", resources, true, false);
	TEST_CHECK(resources.gaussian_splat_loads.size() == 1);
	TEST_CHECK(ProcessGaussianSplatLoadQueue(resources, time_from_ms(1), true) == 1);
	TEST_CHECK(!IsValid(resources.gaussian_splats.Get(resources.gaussian_splats.Has("queued-missing.hgs"))));
	TEST_CHECK(!GetGaussianSplatAssetError(resources.gaussian_splats.Get(resources.gaussian_splats.Has("queued-missing.hgs"))).empty());
	resources.DestroyAll();
	TEST_CHECK(resources.gaussian_splat_loads.empty());
}

static void test_GaussianMalformedScene() {
	PipelineResources resources;
	for (float opacity : {-.5f, 2.f, std::numeric_limits<float>::quiet_NaN()}) {
		Data data;
		Write(data, uint32_t(0x46464748));
		Write(data, uint8_t(1));
		Write(data, uint32_t(12));
		Write(data, uint32_t(0));
		for (int i = 0; i < 3; ++i)
			Write(data, uint32_t(0));
		Write(data, uint32_t(1));
		Write(data, std::string("invalid.hgs"));
		Write(data, opacity);
		Write(data, uint8_t(1));
		data.Rewind();
		Scene rejected;
		LoadSceneContext ctx;
		TEST_CHECK(!LoadSceneBinaryFromData(data, "bad Gaussian", rejected, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx));
		TEST_CHECK(resources.gaussian_splats.GetCount() == 0);
	}
	for (json value : {json(2.f), json("invalid")}) {
		json data = {{"gaussian_splats", {{{"name", "invalid.hgs"}, {"opacity", value}}}}};
		Scene rejected;
		LoadSceneContext ctx;
		TEST_CHECK(!rejected.Load_json(data, "bad Gaussian", g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx));
	}
}

static void test_GaussianBoundsCulling() {
	ViewState view{};
	view.view = Mat4::Identity;
	view.proj = Mat44::Identity;
	const iRect rect{0, 0, 100, 100};
	const MinMax box{{-.1f, -.1f, .4f}, {.1f, .1f, .6f}};
	for (bool homogeneous : {false, true}) {
		TEST_CHECK(IsGaussianSplatBoundsVisible(box, Mat4::Identity, view, rect, 0, homogeneous));
		TEST_CHECK(!IsGaussianSplatBoundsVisible(box, TranslationMat4({5, 0, 0}), view, rect, 0, homogeneous));
		TEST_CHECK(!IsGaussianSplatBoundsVisible(box, TranslationMat4({0, 5, 0}), view, rect, 0, homogeneous));
		TEST_CHECK(!IsGaussianSplatBoundsVisible(box, TranslationMat4({0, 0, 5}), view, rect, 0, homogeneous));
		TEST_CHECK(!IsGaussianSplatBoundsVisible(box, TranslationMat4({0, 0, -5}), view, rect, 0, homogeneous));
		TEST_CHECK(IsGaussianSplatBoundsVisible(box, TranslationMat4({1.2f, 0, 0}), view, rect, 20, homogeneous));
		TEST_CHECK(!IsGaussianSplatBoundsVisible(box, TranslationMat4({1.2f, 0, 0}), view, rect, 0, homogeneous));
		TEST_CHECK(IsGaussianSplatBoundsVisible(box, TranslationMat4({5, 0, 0}), view, rect, std::numeric_limits<float>::quiet_NaN(), homogeneous));
	}
	const MinMax negative_z{{0, 0, -.8f}, {.1f, .1f, -.5f}};
	TEST_CHECK(IsGaussianSplatBoundsVisible(negative_z, Mat4::Identity, view, rect, 0, true));
	TEST_CHECK(!IsGaussianSplatBoundsVisible(negative_z, Mat4::Identity, view, rect, 0, false));
	std::string error;
	TEST_CHECK(ValidateGaussianSplatTransform(TransformationMat4({0, 0, 0}, {.2f, .3f, 0}, {2, 2, 2}), error));
	TEST_CHECK(!ValidateGaussianSplatTransform(ScaleMat4({1, 2, 1}), error));
	TEST_CHECK(!ValidateGaussianSplatTransform(ScaleMat4({-1, -1, -1}), error));
}

static void test_LoadSceneBinaryVersion11() {
	// Independent legacy layout: one empty named node, no optional blocks.
	Data data;
	Write(data, uint32_t(0x46464748));
	Write(data, uint8_t(1));
	Write(data, uint32_t(11));
	Write(data, uint32_t(LSSF_Nodes));
	for (int i = 0; i < 5; ++i)
		Write(data, uint32_t(0)); // transform, camera, object, light, instance tables
	Write(data, uint32_t(1));
	Write(data, uint32_t(42));
	Write(data, std::string("legacy11"));
	Write(data, uint32_t(0));
	for (int i = 0; i < 5; ++i)
		Write(data, uint32_t(0xffffffff)); // four component refs and instance ref; no physics block
	data.Rewind();
	Scene scene;
	PipelineResources resources;
	LoadSceneContext ctx;
	TEST_ASSERT(LoadSceneBinaryFromData(data, "v11", scene, g_assets_reader, g_assets_read_provider, resources, GetForwardPipelineInfo(), ctx));
	TEST_CHECK(scene.GetNode("legacy11").IsValid());
	TEST_CHECK(!scene.GetNode("legacy11").HasGaussianSplat());
	TEST_CHECK(data.GetCursor() == data.GetSize());
}

static void test_GaussianSceneResource() {
	const auto path = test::CreateTempFilepath();
	struct Cleanup {
		std::string path;
		~Cleanup() { Unlink(path.c_str()); }
	} cleanup{path};
	GaussianSplatData data;
	data.count = data.source_count = 2;
	data.base = {1, 2, 3, 1, .1f, .2f, .3f, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2, 2, 3, 1, .1f, .2f, .3f, 0, 1, 0, 0, 0, 0, 0, 0, 0};
	data.bounds_min = {1, 2, 3};
	data.bounds_max = {2, 2, 3};
	TEST_ASSERT(WriteGaussianSplatDataToFile(data, path.c_str()));
	PipelineResources resources;
	const auto ref = LoadGaussianSplatAssetFromFile(path.c_str(), resources);
	TEST_ASSERT(IsValid(resources.gaussian_splats.Get(ref)));
	TEST_CHECK(LoadGaussianSplatAssetFromFile(path.c_str(), resources) == ref);
	TEST_CHECK(GetGaussianSplatCount(resources.gaussian_splats.Get(ref)) == 2);
	MinMax bounds;
	TEST_ASSERT(GetGaussianSplatAssetBounds(resources.gaussian_splats.Get(ref), bounds));
	TEST_CHECK(bounds.mn.x < 1.f && bounds.mx.x > 2.f);
	Scene scene;
	auto node = scene.CreateNode();
	node.SetTransform(scene.CreateTransform({10, 0, 0}));
	node.SetGaussianSplat(scene.CreateGaussianSplat(ref));
	scene.Update(0);
	MinMax world;
	TEST_ASSERT(node.GetMinMax(resources, world));
	TEST_CHECK(AlmostEqual(world.mn.x, bounds.mn.x + 10.f, 1e-4f));
	TEST_CHECK(scene.GetMinMax(resources, world));
	const auto borrowed = resources.gaussian_splats.Get(ref);
	// A failed reload keeps the last valid resource and reference.
	TEST_ASSERT(Unlink(path.c_str()));
	TEST_CHECK(!ReloadGaussianSplatAsset(g_file_reader, g_file_read_provider, path.c_str(), resources));
	TEST_CHECK(GetGaussianSplatCount(resources.gaussian_splats.Get(ref)) == 2);
	resources.DestroyAll();
	TEST_CHECK(GetGaussianSplatCount(borrowed) == 2);
}

static void test_AAADisplaySettings() {
	const auto path = test::CreateTempFilepath();
	ForwardPipelineAAAConfig config;
	TEST_CHECK(config.tone_mapping_operator == FPAAATM_Reinhard);
	config.tone_mapping_operator = FPAAATM_Linear;
	config.exposure = 1.25f;
	config.gamma = 2.f;
	TEST_ASSERT(SaveForwardPipelineAAAConfigToFile(path.c_str(), config));

	ForwardPipelineAAAConfig loaded;
	TEST_ASSERT(LoadForwardPipelineAAAConfigFromFile(path.c_str(), loaded));
	TEST_CHECK(loaded.tone_mapping_operator == FPAAATM_Linear);
	TEST_CHECK(loaded.exposure == config.exposure && loaded.gamma == config.gamma);

	auto js = LoadJsonFromFile(path.c_str());
	TEST_CHECK(js["tone_mapping_operator"] == "linear");
	js.erase("tone_mapping_operator");
	TEST_ASSERT(SaveJsonToFile(js, path.c_str()));
	TEST_ASSERT(LoadForwardPipelineAAAConfigFromFile(path.c_str(), loaded));
	TEST_CHECK(loaded.tone_mapping_operator == FPAAATM_Reinhard);

	js["tone_mapping_operator"] = "unknown";
	TEST_ASSERT(SaveJsonToFile(js, path.c_str()));
	TEST_CHECK(!LoadForwardPipelineAAAConfigFromFile(path.c_str(), loaded));
	js["tone_mapping_operator"] = "reinhard";
	js["gamma"] = 0;
	TEST_ASSERT(SaveJsonToFile(js, path.c_str()));
	TEST_CHECK(!LoadForwardPipelineAAAConfigFromFile(path.c_str(), loaded));
	TEST_CHECK(loaded.gamma == config.gamma);
	config.exposure = std::numeric_limits<float>::infinity();
	TEST_CHECK(!SaveForwardPipelineAAAConfigToFile(path.c_str(), config));
	Unlink(path.c_str());
}

void test_scene() {
	test_AAADisplaySettings();
	test_GaussianMalformedScene();
	test_GaussianSceneResource();
	test_GaussianSceneComponent();
	test_GaussianBoundsCulling();
	test_LoadSceneBinaryVersion11();
#if HG_ENABLE_BULLET3_SCENE_PHYSICS || HG_ENABLE_TAU_SCENE_PHYSICS
	test_ScenePhysicsBackendName();
#endif
	test_ComponentGarbageCollection();
	test_DuplicateNodes();
	test_WalkHierarchy();
	test_DisableLightNodes();
	test_DisableObjectNodes();
	test_LoadSaveEmptyScene();
	test_LoadSaveEmptySceneBinary();
	test_LoadSceneBinaryVersion10();
	test_LoadSaveRigidBodyContinuousCollisionDetection();
	test_PlayNodeSceneAnimWithoutSceneAnimTrack();
	test_LoadSaveObject();
	test_LoadSaveObjectBinary();
	test_LoadSaveCamera();
	test_LoadSaveCameraBinary();
	test_LoadSaveLight();
	test_LoadSaveLightBinary();
	test_SpotLightShadowRange();
	test_ForwardPipelineSpotLightShadowRangePropagation();
	test_LoadSaveSpotLightShadowRange();
	test_SceneLuaVM();
	test_LuaScriptParameters();
	test_NodeScriptSlotsRoundTrip();
	test_LuaScriptSceneOnUpdateEventCallback();
	test_LuaScriptSceneOnCreateOnDestroyEventCallback();
	test_LuaScriptNodeOnAttachOnDetachEventCallback();
	test_LuaScriptNodeOnUpdateEventCallback();
	test_LuaScriptOnDestroyCalledBySceneClear();
	test_LuaScriptWriteToG();
#if HG_ENABLE_BULLET3_SCENE_PHYSICS
	test_PhysicDynamicRigidBodyFreefall();
	test_PhysicKinematicRigidBodyNoFreefall();
	test_PhysicDynamicVsStaticRigidBodyCollisionCallback();
	test_PhysicDeactivationCanBeDisabledAndReenabled();
	test_PhysicKinematicRigidBodyCollideWorld();
	test_PhysicRaycastFirstHit();
	test_PhysicRaycastFirstHitOutOfReach();
	test_PhysicRaycastAllHits();
	test_PhysicRaycastAllHitsOutOfReach();
#endif // HG_ENABLE_BULLET3_SCENE_PHYSICS
}
