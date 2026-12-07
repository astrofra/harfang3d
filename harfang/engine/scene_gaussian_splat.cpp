// HARFANG(R) Copyright (C) 2026. Released under GPL/LGPL/Commercial Licence.
#include "engine/scene_gaussian_splat.h"
#include "engine/scene.h"
#include "engine/assets_rw_interface.h"
#include "foundation/data.h"
#include "foundation/file_rw_interface.h"
#include "foundation/log.h"
#include "foundation/path_tools.h"
#include "foundation/vector4.h"
#include "meshoptimizer.h"
#include <algorithm>
#include <cmath>
#include <limits>

namespace hg {

GaussianSplat Scene::CreateGaussianSplat(GaussianSplatModelRef model, float opacity) {
	const auto ref = gaussian_splats.add_ref({model, 1.f, true});
	SetGaussianSplatOpacity(ref, opacity);
	return {scene_ref, ref};
}
void Scene::DestroyGaussianSplat(ComponentRef ref) {
	gaussian_splats.remove_ref(ref);
}
GaussianSplatModelRef Scene::GetGaussianSplatModel(ComponentRef ref) const {
	const auto c = GetComponent_(gaussian_splats, ref);
	return c ? c->model : GaussianSplatModelRef{};
}
void Scene::SetGaussianSplatModel(ComponentRef ref, GaussianSplatModelRef model) {
	if (auto c = GetComponent_(gaussian_splats, ref))
		c->model = model;
}
float Scene::GetGaussianSplatOpacity(ComponentRef ref) const {
	const auto c = GetComponent_(gaussian_splats, ref);
	return c ? c->opacity : 0.f;
}
void Scene::SetGaussianSplatOpacity(ComponentRef ref, float opacity) {
	if (!std::isfinite(opacity) || opacity < 0.f || opacity > 1.f) {
		warn("Gaussian opacity must be finite and in [0,1]");
		return;
	}
	if (auto c = GetComponent_(gaussian_splats, ref))
		c->opacity = opacity;
}
bool Scene::GetGaussianSplatEnabled(ComponentRef ref) const {
	const auto c = GetComponent_(gaussian_splats, ref);
	return c && c->enabled;
}
void Scene::SetGaussianSplatEnabled(ComponentRef ref, bool enabled) {
	if (auto c = GetComponent_(gaussian_splats, ref))
		c->enabled = enabled;
}
bool GaussianSplat::IsValid() const {
	return scene_ref && scene_ref->scene && scene_ref->scene->IsValidGaussianSplatRef(ref);
}
GaussianSplatModelRef GaussianSplat::GetModelRef() const {
	return IsValid() ? scene_ref->scene->GetGaussianSplatModel(ref) : GaussianSplatModelRef{};
}
void GaussianSplat::SetModelRef(GaussianSplatModelRef model) {
	if (IsValid())
		scene_ref->scene->SetGaussianSplatModel(ref, model);
}
float GaussianSplat::GetOpacity() const {
	return IsValid() ? scene_ref->scene->GetGaussianSplatOpacity(ref) : 0.f;
}
void GaussianSplat::SetOpacity(float opacity) {
	if (IsValid())
		scene_ref->scene->SetGaussianSplatOpacity(ref, opacity);
}
bool GaussianSplat::GetEnabled() const {
	return IsValid() && scene_ref->scene->GetGaussianSplatEnabled(ref);
}
void GaussianSplat::SetEnabled(bool enabled) {
	if (IsValid())
		scene_ref->scene->SetGaussianSplatEnabled(ref, enabled);
}
bool GaussianSplat::GetMinMax(const PipelineResources &resources, MinMax &bounds) const {
	return IsValid() && GetGaussianSplatAssetBounds(resources.gaussian_splats.Get(GetModelRef()), bounds);
}
bool Node::HasGaussianSplat() const {
	return GetGaussianSplat().IsValid();
}
GaussianSplat Node::GetGaussianSplat() const {
	return scene_ref && scene_ref->scene ? scene_ref->scene->GetNodeGaussianSplat(ref) : GaussianSplat{};
}
void Node::SetGaussianSplat(const GaussianSplat &c) {
	if (scene_ref && scene_ref->scene)
		scene_ref->scene->SetNodeGaussianSplat(ref, c);
}
void Node::RemoveGaussianSplat() {
	if (scene_ref && scene_ref->scene)
		scene_ref->scene->SetNodeGaussianSplat(ref, InvalidComponentRef);
}

struct GaussianSplatAssetStorage {
	Reader ir{};
	ReadProvider ip{};
	std::string name, error;
	uint32_t count{0}, source_count{0}, sh_degree{0};
	MinMax centers, support;
	GaussianSplatModel native;
	bool native_attempted{false};
	Model preview;
	uint32_t preview_budget{0}, preview_count{0}, preview_attempted_budget{0};
	~GaussianSplatAssetStorage() {
		if (IsRenderUp())
			Destroy(preview);
	}
};
void ReleaseGaussianSplatAsset(GaussianSplatAsset &asset) {
	asset.storage.reset();
}
bool IsValid(const GaussianSplatAsset &a) {
	return a.storage && a.storage->count != 0;
}
uint32_t GetGaussianSplatCount(const GaussianSplatAsset &a) {
	return IsValid(a) ? a.storage->count : 0;
}
uint32_t GetGaussianSplatSourceCount(const GaussianSplatAsset &a) {
	return IsValid(a) ? a.storage->source_count : 0;
}
uint32_t GetGaussianSplatSHDegree(const GaussianSplatAsset &a) {
	return IsValid(a) ? a.storage->sh_degree : 0;
}
std::string GetGaussianSplatAssetError(const GaussianSplatAsset &a) {
	return a.storage ? a.storage->error : "Gaussian asset is not loaded";
}
bool GetGaussianSplatAssetBounds(const GaussianSplatAsset &a, MinMax &bounds, bool support) {
	if (!IsValid(a))
		return false;
	bounds = support ? a.storage->support : a.storage->centers;
	return true;
}
static Data ReadAsset(GaussianSplatAssetStorage &s) {
	ScopedReadHandle h(s.ip, s.name.c_str(), true);
	if (!s.ir.is_valid(h)) {
		s.error = "Cannot open Gaussian asset: " + s.name;
		return {};
	}
	const auto size = s.ir.size(h);
	if (!size || size > GaussianSplatMaxNativeBytes) {
		s.error = "Gaussian asset exceeds byte budget or is empty";
		return {};
	}
	Data data = LoadData(s.ir, h);
	if (data.GetSize() != size) {
		s.error = "Truncated Gaussian asset: " + s.name;
		return {};
	}
	return data;
}
static GaussianSplatAsset LoadAsset(const Reader &ir, const ReadProvider &ip, const char *name) {
	GaussianSplatAsset a{std::make_shared<GaussianSplatAssetStorage>()};
	auto &s = *a.storage;
	s.ir = ir;
	s.ip = ip;
	s.name = name;
	const auto bytes = ReadAsset(s);
	if (!bytes.GetSize())
		return a;
	auto parsed = ReadGaussianSplatData(bytes);
	if (!parsed.ok) {
		s.error = parsed.message;
		return a;
	}
	const auto &d = parsed.data;
	s.count = d.count;
	s.source_count = d.source_count;
	s.sh_degree = d.sh_degree;
	// Derive from the decoded centers, including quantization rounding, rather than a header estimate.
	for (uint32_t i = 0; i < d.count; ++i) {
		const float *p = d.base.data() + size_t(i) * 16;
		const Vec3 center{p[0], p[1], p[2]};
		s.centers = Union(s.centers, center);
		// Bounding sphere of the 3-sigma ellipsoid is deliberately conservative under rotation.
		const float radius = 3.f * std::max(p[4], std::max(p[5], p[6]));
		s.support = Union(s.support, MinMax(center - Vec3(radius), center + Vec3(radius)));
	}
	return a;
}
GaussianSplatModelRef SkipLoadOrQueueGaussianSplatLoad(const Reader &ir, const ReadProvider &ip, const char *name, PipelineResources &resources,
													   bool queue_load, bool do_not_load, bool silent) {
	if (!name || !*name)
		return {};
	auto ref = resources.gaussian_splats.Has(name);
	if (ref == InvalidGaussianSplatModelRef)
		ref = resources.gaussian_splats.Add(name, {});
	if (do_not_load || resources.gaussian_splats.Get(ref).storage)
		return ref;
	if (queue_load) {
		const auto pending = std::find_if(resources.gaussian_splat_loads.begin(), resources.gaussian_splat_loads.end(),
										  [ref](const GaussianSplatAssetLoad &load) { return load.ref == ref; });
		if (pending == resources.gaussian_splat_loads.end())
			resources.gaussian_splat_loads.push_back({ir, ip, ref});
	} else {
		auto asset = LoadAsset(ir, ip, name);
		if (!IsValid(asset) && !silent)
			warn(GetGaussianSplatAssetError(asset).c_str());
		resources.gaussian_splats.Update(ref, std::move(asset));
	}
	return ref;
}
GaussianSplatModelRef LoadGaussianSplatAssetFromFile(const char *path, PipelineResources &r) {
	return SkipLoadOrQueueGaussianSplatLoad(g_file_reader, g_file_read_provider, path, r, false, false);
}
GaussianSplatModelRef LoadGaussianSplatAssetFromAssets(const char *path, PipelineResources &r) {
	return SkipLoadOrQueueGaussianSplatLoad(g_assets_reader, g_assets_read_provider, path, r, false, false);
}
size_t ProcessGaussianSplatLoadQueue(PipelineResources &r, time_ns budget, bool silent) {
	size_t count = 0;
	const auto start = time_now();
	while (!r.gaussian_splat_loads.empty()) {
		const auto load = r.gaussian_splat_loads.front();
		r.gaussian_splat_loads.pop_front();
		if (r.gaussian_splats.IsValidRef(load.ref)) {
			auto asset = LoadAsset(load.ir, load.ip, r.gaussian_splats.GetName(load.ref).c_str());
			if (!IsValid(asset) && !silent)
				warn(GetGaussianSplatAssetError(asset).c_str());
			r.gaussian_splats.Update(load.ref, std::move(asset));
		}
		++count;
		if (time_now() - start >= budget)
			break;
	}
	return count;
}
static bool EnsureNative(GaussianSplatAssetStorage &s) {
	if (IsValid(s.native))
		return true;
	if (s.native_attempted)
		return false;
	s.native_attempted = true;
	const auto bytes = ReadAsset(s);
	if (!bytes.GetSize())
		return false;
	auto result = LoadGaussianSplatModelFromData(bytes);
	if (!result.ok) {
		s.error = result.message;
		return false;
	}
	s.native = std::move(result.model);
	s.error.clear();
	return true;
}
bool ReloadGaussianSplatAsset(const Reader &ir, const ReadProvider &ip, const char *name, PipelineResources &resources) {
	const auto ref = resources.gaussian_splats.Has(name);
	if (ref == InvalidGaussianSplatModelRef)
		return false;
	auto replacement = LoadAsset(ir, ip, name);
	if (!IsValid(replacement)) {
		warn(GetGaussianSplatAssetError(replacement).c_str());
		return false;
	}
	const auto &previous = resources.gaussian_splats.Get(ref);
	if (previous.storage && IsValid(previous.storage->native) && !EnsureNative(*replacement.storage)) {
		warn(GetGaussianSplatAssetError(replacement).c_str());
		return false;
	}
	resources.gaussian_splats.Update(ref, std::move(replacement));
	return true;
}

static bool EnsurePreview(GaussianSplatAssetStorage &s, uint32_t budget) {
	if (s.preview_budget == budget)
		return !s.preview.lists.empty();
	if (s.preview_attempted_budget == budget)
		return false;
	s.preview_attempted_budget = budget;
	auto bytes = ReadAsset(s);
	if (!bytes.GetSize())
		return false;
	auto parsed = ReadGaussianSplatData(bytes);
	if (!parsed.ok) {
		s.error = parsed.message;
		return false;
	}
	const auto &d = parsed.data;
	const uint32_t target = std::min(budget, d.count);
	std::vector<unsigned int> selected(target);
	// Simplify centers before expanding billboards; use the pinned v0.17 point API.
	selected.resize(meshopt_simplifyPoints(selected.data(), d.base.data(), d.count, 16 * sizeof(float), target));
	struct PointVertex {
		float x, y, z, u, v, r, g, b, a;
	};
	bgfx::VertexLayout layout;
	layout.begin()
		.add(bgfx::Attrib::Position, 3, bgfx::AttribType::Float)
		.add(bgfx::Attrib::TexCoord0, 2, bgfx::AttribType::Float)
		.add(bgfx::Attrib::Color0, 4, bgfx::AttribType::Float)
		.end();
	Model model;
	const float corners[4][2] = {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}};
	const uint16_t quad[6] = {0, 1, 2, 0, 2, 3};
	for (size_t base = 0; base < selected.size(); base += 16384) {
		const size_t n = std::min(size_t(16384), selected.size() - base);
		std::vector<PointVertex> vertices(n * 4);
		std::vector<uint16_t> indices(n * 6);
		for (size_t i = 0; i < n; ++i) {
			const float *p = d.base.data() + size_t(selected[base + i]) * 16;
			for (size_t j = 0; j < 4; ++j)
				vertices[i * 4 + j] = {p[0],
									   p[1],
									   p[2],
									   corners[j][0],
									   corners[j][1],
									   std::max(0.f, 0.5f + 0.2820947918f * p[12]),
									   std::max(0.f, 0.5f + 0.2820947918f * p[13]),
									   std::max(0.f, 0.5f + 0.2820947918f * p[14]),
									   p[3]};
			for (size_t j = 0; j < 6; ++j)
				indices[i * 6 + j] = uint16_t(i * 4 + quad[j]);
		}
		DisplayList list;
		list.vertex_buffer = bgfx::createVertexBuffer(bgfx::copy(vertices.data(), uint32_t(vertices.size() * sizeof(PointVertex))), layout);
		list.index_buffer = bgfx::createIndexBuffer(bgfx::copy(indices.data(), uint32_t(indices.size() * sizeof(uint16_t))));
		model.lists.push_back(list);
		if (!bgfx::isValid(list.vertex_buffer) || !bgfx::isValid(list.index_buffer)) {
			Destroy(model);
			s.error = "Cannot allocate Gaussian preview geometry";
			return false;
		}
	}
	Destroy(s.preview);
	s.preview = std::move(model);
	s.preview_count = uint32_t(selected.size());
	s.preview_budget = budget;
	s.error.clear();
	return !s.preview.lists.empty();
}

bool IsGaussianSplatBoundsVisible(const MinMax &local, const Mat4 &world, const ViewState &view, const iRect &rect, float margin, bool homogeneous_depth) {
	const float w = float(GetWidth(rect)), h = float(GetHeight(rect));
	if (w <= 0 || h <= 0 || !std::isfinite(margin) || margin < 0)
		return true;
	const auto box = world * local;
	Vec3 corners[8];
	GetMinMaxVertices(box, corners);
	unsigned outside[6] = {};
	const float sx = 1.f + 2.f * margin / w, sy = 1.f + 2.f * margin / h;
	for (const auto &p : corners) {
		const auto v = view.view * p;
		const auto c = view.proj * Vec4(v, 1.f);
		if (!std::isfinite(c.x) || !std::isfinite(c.y) || !std::isfinite(c.z) || !std::isfinite(c.w))
			return true;
		// Plane tests remain linear before dividing by W, including behind-camera boxes.
		const float guard = 1e-5f * std::max(1.f, std::abs(c.w));
		outside[0] += c.x < -sx * c.w - guard;
		outside[1] += c.x > sx * c.w + guard;
		outside[2] += c.y < -sy * c.w - guard;
		outside[3] += c.y > sy * c.w + guard;
		outside[4] += c.z < (homogeneous_depth ? -c.w : 0.f) - guard;
		outside[5] += c.z > c.w + guard;
	}
	for (auto n : outside)
		if (n == 8)
			return false;
	return true;
}

static SceneGaussianSplatRenderContext CreateContext(const char *root, bool assets) {
	SceneGaussianSplatRenderContext c;
	if (!root || !*root)
		return c;
	c.shader_root = root;
	c.shader_assets = assets;
	c.render_data = CreateGaussianSplatRenderData();
	const auto points = PathJoin({root, "points"});
	c.points_program = assets ? LoadProgramFromAssets(points.c_str()) : LoadProgramFromFile(points.c_str());
	return c;
}
SceneGaussianSplatRenderContext CreateSceneGaussianSplatRenderContextFromAssets(const char *root) {
	return CreateContext(root, true);
}
SceneGaussianSplatRenderContext CreateSceneGaussianSplatRenderContextFromFile(const char *root) {
	return CreateContext(root, false);
}
void DestroySceneGaussianSplatRenderContext(SceneGaussianSplatRenderContext &c) {
	DestroyGaussianSplatRenderData(c.render_data);
	DestroyGaussianSplatRenderer(c.renderer);
	if (IsRenderUp() && bgfx::isValid(c.points_program))
		bgfx::destroy(c.points_program);
	c.points_program = BGFX_INVALID_HANDLE;
}
void SubmitSceneGaussianSplats(bgfx::ViewId &next_view, const Scene &scene, const iRect &rect, const ViewState &view, const PipelineResources &resources,
							   SceneGaussianSplatRenderContext &c, bgfx::FrameBufferHandle target) {
	c.candidate_nodes = c.retained_nodes = c.culled_nodes = 0;
	c.retained_splats = 0;
	c.diagnostics.clear();
	c.main_point_light_name.clear();
	c.result = {};
	c.result.ok = true;
	const auto nodes = scene.GetAllNodesWithComponent(NCI_GaussianSplat);
	if (nodes.empty())
		return;
	if (!IsRenderUp()) {
		c.result.ok = false;
		c.result.message = "Renderer is not initialized";
		return;
	}
	if (rect.sx < 0 || rect.sy < 0 || GetWidth(rect) <= 0 || GetHeight(rect) <= 0 || rect.ex > 65535 || rect.ey > 65535) {
		c.result.ok = false;
		c.result.message = "Invalid Gaussian viewport rectangle";
		return;
	}
	const bool native = c.mode == GSDM_Native;
	std::string error;
	if (native && !ValidateGaussianSplatView(view, bgfx::getCaps()->homogeneousDepth, error)) {
		c.result.ok = false;
		c.result.message = error + "; choose Points (debug) for orthographic editing";
		return;
	}
	if (native && !c.native_attempted) {
		c.native_attempted = true;
		if (GetComputeCaps().supported && !c.shader_root.empty())
			c.renderer =
				c.shader_assets ? CreateGaussianSplatRendererFromAssets(c.shader_root.c_str()) : CreateGaussianSplatRendererFromFile(c.shader_root.c_str());
	}
	if (native && !IsValid(c.renderer)) {
		c.result.ok = false;
		c.result.message = "Native Gaussian renderer unavailable (capabilities or shader assets)";
		return;
	}
	if (!native &&
		(!bgfx::isValid(c.points_program) || !c.preview_max_points || c.preview_max_points > 100000 || !std::isfinite(c.point_size) || c.point_size <= 0)) {
		c.result.ok = false;
		c.result.message = "Invalid point preview settings or missing shader";
		return;
	}
	struct Visible {
		Node node;
		GaussianSplat component;
		GaussianSplatAsset asset;
		Mat4 world;
	};
	std::vector<Visible> visible;
	const float margin = (native ? 3.f * std::sqrt(2.f) * c.settings.max_pixel_radius : c.point_size) + 1.f;
	for (const auto &node : nodes) {
		const auto component = node.GetGaussianSplat();
		if (!node.IsEnabled() || !component.GetEnabled() || component.GetOpacity() == 0)
			continue;
		++c.candidate_nodes;
		const auto &asset = resources.gaussian_splats.Get(component.GetModelRef());
		if (!IsValid(asset)) {
			c.diagnostics.push_back(node.GetName() + ": " + GetGaussianSplatAssetError(asset));
			continue;
		}
		if (!node.HasTransform()) {
			c.diagnostics.push_back(node.GetName() + ": missing Transform");
			continue;
		}
		const auto world = node.GetTransform().GetWorld();
		if (native && !ValidateGaussianSplatTransform(world, error)) {
			c.diagnostics.push_back(node.GetName() + ": " + error);
			continue;
		}
		if (c.frustum_culling && !IsGaussianSplatBoundsVisible(asset.storage->centers, world, view, rect, margin, bgfx::getCaps()->homogeneousDepth)) {
			++c.culled_nodes;
			continue;
		}
		visible.push_back({node, component, asset, world});
		++c.retained_nodes;
		c.retained_splats += asset.storage->count;
	}
	if (visible.empty())
		return;
	GaussianSplatEnvironment environment;
	environment.linear_output = c.settings.environment.linear_output;
	if (c.scene_fog) {
		environment.fog_near = scene.environment.fog_near;
		environment.fog_far = scene.environment.fog_far;
		environment.fog_color = scene.environment.fog_color;
	}
	if (c.scene_point_light) {
		if (!std::isfinite(c.point_light_strength) || c.point_light_strength < 0.f) {
			c.result.ok = false;
			c.result.message = "Gaussian point-light strength must be finite and nonnegative";
			return;
		}
		Node selected;
		float priority = -std::numeric_limits<float>::infinity();
		for (const auto &node : scene.GetLights()) {
			const auto light = node.GetLight();
			if (!node.IsEnabled() || light.GetType() != LT_Point || !std::isfinite(light.GetPriority()))
				continue;
			if (!selected.IsValid() || light.GetPriority() > priority || (light.GetPriority() == priority && node.ref.idx < selected.ref.idx)) {
				selected = node;
				priority = light.GetPriority();
			}
		}
		if (selected.IsValid()) {
			const auto light = selected.GetLight();
			c.main_point_light_name = selected.GetName();
			environment.point_light_enabled = c.point_light_strength > 0.f;
			environment.point_light_position = GetT(selected.GetTransform().GetWorld());
			environment.point_light_radius = light.GetRadius();
			environment.point_light_diffuse = light.GetDiffuseColor() * (light.GetDiffuseIntensity() * c.point_light_strength);
		}
	}
	std::vector<UniformSetValue> environment_values;
	if (!AppendGaussianSplatEnvironmentUniforms(environment, view.view, environment_values, error)) {
		c.result.ok = false;
		c.result.message = error;
		return;
	}
	if (native) {
		if (c.retained_splats > c.settings.max_splats || c.retained_splats > GaussianSplatMaxCount) {
			c.result.ok = false;
			c.result.message = "Visible Gaussian instances exceed the aggregate splat budget";
			return;
		}
		std::vector<GaussianSplatInstance> instances;
		for (auto &v : visible) {
			if (!EnsureNative(*v.asset.storage)) {
				c.diagnostics.push_back(v.node.GetName() + ": " + v.asset.storage->error);
				continue;
			}
			// One Scene has unique node indices (including instantiated children). No cross-scene aggregation here.
			instances.push_back(MakeGaussianSplatInstance(v.asset.storage->native, v.world, v.node.ref.idx, v.component.GetOpacity()));
		}
		auto settings = c.settings;
		settings.environment = environment;
		c.result = SubmitGaussianSplats(next_view, rect, view, instances, c.renderer, c.render_data, settings, target);
	} else {
		if (uint32_t(next_view) >= std::min(c.settings.view_limit, uint32_t(bgfx::getCaps()->limits.maxViews))) {
			c.result.ok = false;
			c.result.message = "Point preview exceeds view budget";
			return;
		}
		const auto draw = next_view++;
		bgfx::setViewName(draw, "Gaussian point preview");
		bgfx::setViewFrameBuffer(draw, target);
		bgfx::setViewClear(draw, BGFX_CLEAR_NONE);
		bgfx::setViewRect(draw, rect.sx, rect.sy, GetWidth(rect), GetHeight(rect));
		bgfx::setViewTransform(draw, to_bgfx(view.view).data(), to_bgfx(view.proj).data());
		bgfx::setViewMode(draw, bgfx::ViewMode::Sequential);
		RenderState state;
		state.state = BGFX_STATE_WRITE_RGB | BGFX_STATE_WRITE_A | BGFX_STATE_WRITE_Z | BGFX_STATE_DEPTH_TEST_LESS | BGFX_STATE_MSAA;
		for (auto &v : visible) {
			if (!EnsurePreview(*v.asset.storage, c.preview_max_points)) {
				c.diagnostics.push_back(v.node.GetName() + ": " + v.asset.storage->error);
				continue;
			}
			const auto uniform = MakeUniformSetValue(
				"u_pointParams", Vec4(2.f * c.point_size / GetWidth(rect), 2.f * c.point_size / GetHeight(rect), v.component.GetOpacity(), 0.f));
			auto values = environment_values;
			values.push_back(uniform);
			DrawModel(draw, v.asset.storage->preview, c.points_program, values, {}, &v.world, 1, state);
			c.result.count += v.asset.storage->preview_count;
		}
		c.result.draw_view = draw;
	}
}
} // namespace hg
