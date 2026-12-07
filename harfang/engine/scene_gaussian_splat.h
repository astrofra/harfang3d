// HARFANG(R) Copyright (C) 2026. Released under GPL/LGPL/Commercial Licence.
#pragma once
#include "engine/gaussian_splat.h"
#include "engine/scene.h"

namespace hg {
class Scene;
enum GaussianSplatDisplayMode { GSDM_Native, GSDM_Points };
struct SceneGaussianSplatRenderContext {
	std::string shader_root;
	bool shader_assets{true}, native_attempted{false};
	GaussianSplatRenderer renderer;
	GaussianSplatRenderData render_data;
	bgfx::ProgramHandle points_program = BGFX_INVALID_HANDLE;
	GaussianSplatRenderSettings settings;
	GaussianSplatDisplayMode mode{GSDM_Native};
	bool frustum_culling{true};
	bool scene_fog{true}, scene_point_light{true};
	float point_light_strength{1.f}; // prototype additive gain; zero disables lighting
	std::string main_point_light_name; // last selected eligible light, empty when none
	uint32_t preview_max_points{30000};
	float point_size{2.f}; // radius in drawable pixels
	uint32_t candidate_nodes{0}, retained_nodes{0}, culled_nodes{0};
	uint64_t retained_splats{0};
	std::vector<std::string> diagnostics;
	GaussianSplatSubmitResult result;
};
SceneGaussianSplatRenderContext CreateSceneGaussianSplatRenderContextFromAssets(const char *shader_root);
SceneGaussianSplatRenderContext CreateSceneGaussianSplatRenderContextFromFile(const char *shader_root);
void DestroySceneGaussianSplatRenderContext(SceneGaussianSplatRenderContext &context);
// CPU-only conservative test. A non-finite input is retained, never falsely culled.
bool IsGaussianSplatBoundsVisible(const MinMax &local_centers, const Mat4 &world, const ViewState &view, const iRect &rect, float margin_pixels,
								  bool homogeneous_depth);
// Reuses the native transform/projection contract instead of duplicating its tolerances.
bool ValidateGaussianSplatTransform(const Mat4 &world, std::string &error);
bool ValidateGaussianSplatView(const ViewState &view, bool homogeneous_depth, std::string &error);
void SubmitSceneGaussianSplats(bgfx::ViewId &next_view, const Scene &scene, const iRect &rect, const ViewState &view, const PipelineResources &resources,
							   SceneGaussianSplatRenderContext &context, bgfx::FrameBufferHandle target = BGFX_INVALID_HANDLE);
} // namespace hg
