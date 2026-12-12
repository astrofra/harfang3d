#include "engine/instancing.h"

#include <algorithm>
#include <cstring>
#include <map>

namespace hg {

struct InstanceBufferStorage {
	bgfx::DynamicVertexBufferHandle handle = BGFX_INVALID_HANDLE;
	uint32_t capacity{};
	// Disjoint [first, end) intervals. A fully uploaded school has a single entry.
	std::map<uint32_t, uint32_t> initialized;

	void Release() {
		if (bgfx::isValid(handle)) {
			bgfx::destroy(handle);
			handle = BGFX_INVALID_HANDLE;
		}
		initialized.clear();
	}
	~InstanceBufferStorage() { Release(); }
};

struct InstancedDrawStorage {
	bgfx::ProgramHandle program = BGFX_INVALID_HANDLE;
	bgfx::VertexBufferHandle vertices = BGFX_INVALID_HANDLE;
	bgfx::IndexBufferHandle indices = BGFX_INVALID_HANDLE;
	bgfx::UniformHandle group_world = BGFX_INVALID_HANDLE;
	std::vector<UniformSetValue> values;
	std::vector<UniformSetTexture> textures;
	RenderState state;

	void Release() {
		program = BGFX_INVALID_HANDLE;
		values.clear();
		textures.clear();
	}
};

// Keep Lua userdata safe across RenderShutdown and subsequent renderer sessions.
static std::vector<std::weak_ptr<InstanceBufferStorage>> buffers;
static std::vector<std::weak_ptr<InstancedDrawStorage>> draws;

template <typename T> static std::shared_ptr<T> Track(std::vector<std::weak_ptr<T>> &live) {
	live.erase(std::remove_if(live.begin(), live.end(), [](const std::weak_ptr<T> &p) { return p.expired(); }), live.end());
	auto storage = std::make_shared<T>();
	live.push_back(storage);
	return storage;
}

bool IsInstancingSupported() { return IsRenderUp() && (bgfx::getCaps()->supported & BGFX_CAPS_INSTANCING) != 0; }

InstanceBuffer CreateInstanceBuffer(uint32_t capacity, InstanceFormat format, std::string &error) {
	error.clear();
	if (!IsInstancingSupported()) {
		error = "GPU instancing is unavailable on the active renderer";
		return {};
	}
	// Leave room for bgfx's internal vertex-buffer alignment in its 32-bit byte size.
	if (!capacity || capacity > (UINT32_MAX / sizeof(bgfxMatrix4)) - 1 || format != IF_Mat4) {
		error = "Invalid instance buffer capacity or format";
		return {};
	}
	bgfx::VertexLayout layout;
	layout.begin().add(bgfx::Attrib::TexCoord7, 4, bgfx::AttribType::Float).add(bgfx::Attrib::TexCoord6, 4, bgfx::AttribType::Float)
		.add(bgfx::Attrib::TexCoord5, 4, bgfx::AttribType::Float).add(bgfx::Attrib::TexCoord4, 4, bgfx::AttribType::Float).end();
	auto handle = bgfx::createDynamicVertexBuffer(capacity, layout);
	if (!bgfx::isValid(handle)) {
		error = "Unable to allocate the instance buffer";
		return {};
	}
	auto storage = Track(buffers);
	storage->capacity = capacity;
	storage->handle = handle;
	return {storage};
}

static void MarkInitialized(std::map<uint32_t, uint32_t> &ranges, uint32_t first, uint32_t end) {
	auto next = ranges.upper_bound(first);
	if (next != ranges.begin()) {
		auto previous = std::prev(next);
		if (previous->second >= end)
			return;
		if (previous->second >= first) {
			first = previous->first;
			ranges.erase(previous);
		}
	}
	while (next != ranges.end() && next->first <= end) {
		end = std::max(end, next->second);
		next = ranges.erase(next);
	}
	ranges.emplace_hint(next, first, end);
}

bool UpdateInstanceBuffer(const InstanceBuffer &buffer, uint32_t first, const std::vector<Mat4> &matrices, std::string &error) {
	error.clear();
	const auto &s = buffer.storage;
	if (!s || !bgfx::isValid(s->handle) || first > s->capacity || matrices.size() > s->capacity - first) {
		error = "Invalid instance buffer or upload range";
		return false;
	}
	if (matrices.empty())
		return true;
	const auto count = uint32_t(matrices.size());
	const auto mem = bgfx::alloc(count * uint32_t(sizeof(bgfxMatrix4)));
	for (uint32_t i = 0; i < count; ++i) {
		const auto columns = to_bgfx(matrices[i]);
		std::memcpy(mem->data + i * sizeof(columns), columns.data(), sizeof(columns));
	}
	bgfx::update(s->handle, first, mem);
	MarkInitialized(s->initialized, first, first + count);
	return true;
}

// bgfx exposes shader uniforms across backends. The group matrix identifies our
// four-column vertex layout and lets a caller move the whole batch with one uniform.
static bgfx::UniformHandle FindGroupMatrix(bgfx::ProgramHandle program) {
	const auto shaders = GetProgramShaders(program);
	if (shaders.size() != 2 || !bgfx::isValid(shaders[0]) || !bgfx::isValid(shaders[1]))
		return BGFX_INVALID_HANDLE;
	std::vector<bgfx::UniformHandle> uniforms(bgfx::getShaderUniforms(shaders[0]));
	bgfx::getShaderUniforms(shaders[0], uniforms.data(), uint16_t(uniforms.size()));
	for (const auto uniform : uniforms) {
		bgfx::UniformInfo info;
		bgfx::getUniformInfo(uniform, info);
		if (info.type == bgfx::UniformType::Mat4 && std::strcmp(info.name, "uInstanceGroup") == 0)
			return uniform;
	}
	return BGFX_INVALID_HANDLE;
}

InstancedDraw PrepareInstancedDraw(const Model &model, uint32_t list, bgfx::ProgramHandle program, const std::vector<UniformSetValue> &values,
	const std::vector<UniformSetTexture> &textures, RenderState state, std::string &error) {
	error.clear();
	if (!IsInstancingSupported() || list >= model.lists.size() || !bgfx::isValid(program)) {
		error = "Preparing an instanced draw requires instancing support, a valid model list and a graphics program";
		return {};
	}
	const auto &geometry = model.lists[list];
	if (!bgfx::isValid(geometry.vertex_buffer) || !bgfx::isValid(geometry.index_buffer)) {
		error = "Invalid buffers for the selected model list";
		return {};
	}
	const auto group = FindGroupMatrix(program);
	if (!bgfx::isValid(group)) {
		error = "The vertex shader must implement the i_data0..3 / uInstanceGroup instancing contract";
		return {};
	}
	for (const auto &v : values)
		if (!bgfx::isValid(v.uniform) || v.uniform.idx == group.idx) {
			error = "Invalid material uniform or reserved uInstanceGroup";
			return {};
		}
	for (const auto &t : textures)
		if (!bgfx::isValid(t.uniform) || !bgfx::isValid(t.texture.handle) || t.stage >= bgfx::getCaps()->limits.maxTextureSamplers) {
			error = "Invalid texture or sampler stage";
			return {};
		}
	auto s = Track(draws);
	s->vertices = geometry.vertex_buffer;
	s->indices = geometry.index_buffer;
	s->program = program;
	s->group_world = group;
	s->state = state;
	s->values = values;
	s->textures = textures;
	return {s};
}

bool SubmitInstancedDraw(bgfx::ViewId view, const InstancedDraw &draw, const InstanceBuffer &buffer, uint32_t first, uint32_t count,
	std::string &error, const Mat4 &group_world) {
	error.clear();
	const auto &d = draw.storage;
	const auto &s = buffer.storage;
	if (!d || !bgfx::isValid(d->program) || !s || !bgfx::isValid(s->handle) || view >= bgfx::getCaps()->limits.maxViews ||
		first > s->capacity || count > s->capacity - first) {
		error = "Invalid prepared draw, view, instance buffer or draw range";
		return false;
	}
	if (count == 0)
		return true;
	const auto next = s->initialized.upper_bound(first);
	if (next == s->initialized.begin() || std::prev(next)->second < first + count) {
		error = "Upload every instance in the draw range before submission";
		return false;
	}
	bgfx::setInstanceDataBuffer(s->handle, first, count);
	bgfx::setUniform(d->group_world, to_bgfx(group_world).data());
	DrawDisplayList(view, d->indices, d->vertices, d->program, d->values, d->textures, d->state);
	return true;
}

void DestroyInstanceBuffer(InstanceBuffer &buffer) {
	if (buffer.storage)
		buffer.storage->Release();
	buffer.storage.reset();
}

void DestroyInstancedDraw(InstancedDraw &draw) {
	if (draw.storage)
		draw.storage->Release();
	draw.storage.reset();
}

void ReleaseInstancingResources() {
	for (auto &ref : draws)
		if (auto draw = ref.lock())
			draw->Release();
	for (auto &ref : buffers)
		if (auto buffer = ref.lock())
			buffer->Release();
	draws.clear();
	buffers.clear();
}

} // namespace hg
