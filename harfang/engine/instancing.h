#pragma once

#include "engine/render_pipeline.h"
#include <memory>

namespace hg {

enum InstanceFormat { IF_Mat4 };

struct InstanceBufferStorage;
struct InstanceBuffer { std::shared_ptr<InstanceBufferStorage> storage; };
struct InstancedDrawStorage;
struct InstancedDraw { std::shared_ptr<InstancedDrawStorage> storage; };

bool IsInstancingSupported();
InstanceBuffer CreateInstanceBuffer(uint32_t capacity, InstanceFormat format, std::string &error);
bool UpdateInstanceBuffer(const InstanceBuffer &buffer, uint32_t first, const std::vector<Mat4> &matrices, std::string &error);
// Model, program and sampled textures must outlive the prepared draw.
InstancedDraw PrepareInstancedDraw(const Model &model, uint32_t list, bgfx::ProgramHandle program, const std::vector<UniformSetValue> &values,
	const std::vector<UniformSetTexture> &textures, RenderState state, std::string &error);
bool SubmitInstancedDraw(bgfx::ViewId view, const InstancedDraw &draw, const InstanceBuffer &buffer, uint32_t first, uint32_t count,
	std::string &error, const Mat4 &group_world = Mat4::Identity);
void DestroyInstancedDraw(InstancedDraw &draw);
void DestroyInstanceBuffer(InstanceBuffer &buffer);
void ReleaseInstancingResources();

} // namespace hg
