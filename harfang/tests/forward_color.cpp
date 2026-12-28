// HARFANG(R). Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#include "engine/assets.h"
#include "engine/create_geometry.h"
#include "engine/scene.h"
#include "engine/scene_forward_pipeline.h"
#include "platform/window_system.h"

#include <bx/uint32_t.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <stdexcept>

namespace {

constexpr int cell = 96, columns = 7, width = columns * cell, height = cell;

void Require(bool ok, const char *reason) {
	if (!ok)
		throw std::runtime_error(reason);
}

// The opaque backdrop in column 3 checks blending in a non-black destination.
void Populate(hg::Scene &scene, hg::PipelineResources &res) {
	using namespace hg;
	scene.SetCurrentCamera(CreateCamera(scene, TranslationMat4({0, 0, -2.01f}), 0.01f, 100.f, 2.f * std::atan(0.25f)));
	scene.SetProbe(LoadTextureFromAssets("core/pbr/probe.hdr.irradiance", 0, res), LoadTextureFromAssets("core/pbr/probe.hdr.radiance", 0, res),
		LoadTextureFromAssets("core/pbr/brdf.dds", 0, res));
	const auto box = res.models.Add("patch", CreateCubeModel(VertexLayoutPosFloatNormUInt8(), 0.8f, 0.8f, 0.02f));
	const auto pbr = LoadPipelineProgramRefFromAssets("core/shader/pbr.hps", res, GetForwardPipelineInfo());
	const auto basic = LoadPipelineProgramRefFromAssets("core/shader/default.hps", res, GetForwardPipelineInfo());
	auto patch = [&](int column, PipelineProgramRef program, BlendMode blend, float emission, float alpha, float z = 0.f) {
		auto mat = CreateMaterial(program);
		if (program == pbr) {
			SetMaterialValue(mat, "uBaseOpacityColor", Vec4(0, 0, 0, alpha));
			SetMaterialValue(mat, "uOcclusionRoughnessMetalnessColor", Vec4(0, 0.5f, 0, 1));
		} else {
			SetMaterialValue(mat, "uDiffuseColor", Vec4(0, 0, 0, 1));
			SetMaterialValue(mat, "uSpecularColor", Vec4(0, 0, 0, 1));
		}
		SetMaterialValue(mat, "uSelfColor", Vec4(emission, emission, emission, 1));
		SetMaterialBlendMode(mat, blend);
		UpdateMaterialPipelineProgramVariant(mat, res);
		CreateObject(scene, TranslationMat4({column - 3.f, 0, z}), box, {mat});
	};
	patch(0, pbr, BM_Opaque, 0.25f, 1.f);
	patch(1, pbr, BM_Alpha, 0.25f, 1.f);
	patch(2, pbr, BM_Alpha, 0.25f, 0.5f);
	patch(3, pbr, BM_Opaque, 0.1f, 1.f, 0.1f);
	patch(3, pbr, BM_Alpha, 0.25f, 0.5f);
	patch(4, basic, BM_Alpha, 0.25f, 1.f);
	patch(5, basic, BM_Additive, 0.25f, 1.f);
	patch(6, pbr, BM_Alpha, 4.f, 0.5f);
}

void Run(hg::Window *window) {
	using namespace hg;
	bgfx::reset(width, height, 0);
	bgfx::frame();
	PipelineResources res;
	Scene scene;
	Populate(scene, res);
	auto sun = CreateLinearLight(scene, Mat4::Identity, Color::Black, Color::Black, 1.f, LST_Map);
	auto spot = CreateSpotLight(scene, TranslationMat4({0, 0, -2.f}), 10, Deg(20.f), Deg(30.f), Color::Black, Color::Black, 1.f, LST_Map);
	auto pipeline = CreateForwardPipeline(256);
	ForwardPipelineAAAConfig config;
	config.temporal_aa_weight = 1.f;
	config.sharpen = config.bloom_intensity = config.motion_blur = 0.f;
	auto aaa = CreateForwardPipelineAAAFromAssets("core", config, bgfx::BackbufferRatio::Half, bgfx::BackbufferRatio::Half);
	Require(IsValid(aaa), "Missing AAA assets");
	auto fb = CreateFrameBuffer(width, height, bgfx::TextureFormat::RGBA8, bgfx::TextureFormat::D24, 0, "test");
	const uint64_t flags = BGFX_TEXTURE_READ_BACK | BGFX_TEXTURE_BLIT_DST;
	auto hdr = CreateTexture(width, height, "hdr", flags, bgfx::TextureFormat::RGBA16F);
	auto ldr = CreateTexture(width, height, "ldr", flags, bgfx::TextureFormat::RGBA8);
	Require(bgfx::isValid(fb.handle) && bgfx::isValid(hdr.handle) && bgfx::isValid(ldr.handle), "Readback targets unavailable");
	std::vector<uint16_t> halfs(width * height * 4);
	std::vector<uint8_t> bytes(width * height * 4);
	const iRect viewport(0, 0, width, height);
	const float expected[] = {0.25f, 0.25f, 0.125f, 0.175f, 0.25f, 0.25f, 2.f};
	const int classic[] = {136, 136, 68, 113, 136, 136}; // Skip the over-range source on the normalized target.
	bool passed = true;
	for (int frame = 0; frame < 12; ++frame) {
		if (frame & 1)
			sun.Enable();
		else
			sun.Disable();
		if (frame & 2)
			spot.Enable();
		else
			spot.Disable();
		config.use_tonemapping = frame < 8;
		config.tone_mapping_operator = frame < 4 ? FPAAATM_Reinhard : FPAAATM_Linear;
		scene.Update(0);
		bgfx::ViewId view = 0;
		SceneForwardPipelinePassViewId passes{};
		SubmitSceneToPipeline(view, scene, viewport, true, pipeline, res, passes, fb.handle);
		SubmitSceneToPipeline(view, scene, viewport, true, pipeline, res, passes, aaa, config, frame, fb.handle);
		// Blits run at the start of a view. Snapshot the HDR target before TAA and bloom reuse it.
		Require(passes[SFPP_Transparent] + 1 < view, "Missing transparent pass");
		bgfx::blit(passes[SFPP_Transparent] + 1, hdr.handle, 0, 0, aaa.frame_hdr.handle);
		SubmitSceneToPipeline(view, scene, viewport, true, pipeline, res, passes, fb.handle);
		bgfx::blit(view, ldr.handle, 0, 0, GetColorTexture(fb).handle);
		const auto ready = std::max(bgfx::readTexture(hdr.handle, halfs.data()), bgfx::readTexture(ldr.handle, bytes.data()));
		auto now = bgfx::frame();
		for (int i = 0; now < ready && i < 32; ++i) {
			UpdateWindow(window);
			now = bgfx::frame();
		}
		Require(now >= ready, "Readback timed out");
		for (int col = 0; col < columns; ++col) {
			const int idx = 4 * (width * (height / 2) + cell * col + cell / 2);
			for (int c = 0; c < 3; ++c) {
				const float actual = bx::halfToFloat(halfs[idx + c]);
				if (!std::isfinite(actual) || std::abs(actual - expected[col]) > 0.001f ||
					(col < 6 && std::abs(int(bytes[idx + c]) - classic[col]) > 1)) {
					std::fprintf(stderr, "Frame %d patch %d channel %d: HDR %g, classic %d\n", frame, col, c, actual, bytes[idx + c]);
					passed = false;
				}
			}
		}
	}
	Destroy(hdr);
	Destroy(ldr);
	DestroyFrameBuffer(fb);
	DestroyForwardPipelineAAA(aaa);
	DestroyForwardPipeline(pipeline);
	Require(passed, "Forward color regression");
}

} // namespace

int main(int argc, char **argv) {
	if (argc != 2 || !hg::AddAssetsFolder(argv[1])) {
		std::fprintf(stderr, "Usage: test_forward_color COMPILED_ASSET_ROOT\n");
		return 2;
	}
	hg::WindowSystemInit();
	auto window = hg::RenderInit("Forward color probe", width, height);
	int result = 1;
	if (window) {
		try {
			Run(window);
			std::printf("PASS forward color on %s\n", bgfx::getRendererName(bgfx::getRendererType()));
			result = 0;
		} catch (const std::exception &error) {
			std::fprintf(stderr, "%s\n", error.what());
		}
		hg::RenderShutdown();
		hg::DestroyWindow(window);
	}
	hg::WindowSystemShutdown();
	return result;
}
