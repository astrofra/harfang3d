// HARFANG(R) Copyright (C) 2026. Released under GPL/LGPL/Commercial Licence.
#pragma once

#include "engine/resource_cache.h"
#include "foundation/minmax.h"
#include "foundation/rw_interface.h"
#include "foundation/time.h"
#include <memory>
#include <string>

namespace hg {
struct PipelineResources;
struct GaussianSplatAssetStorage;
// Releasing a cache entry does not invalidate borrowed render submissions.
struct GaussianSplatAsset {
	std::shared_ptr<GaussianSplatAssetStorage> storage;
};
using GaussianSplatModelRef = ResourceRef<GaussianSplatAsset>;
static const GaussianSplatModelRef InvalidGaussianSplatModelRef;
void ReleaseGaussianSplatAsset(GaussianSplatAsset &asset);
bool IsValid(const GaussianSplatAsset &asset);
uint32_t GetGaussianSplatCount(const GaussianSplatAsset &asset);
uint32_t GetGaussianSplatSourceCount(const GaussianSplatAsset &asset);
uint32_t GetGaussianSplatSHDegree(const GaussianSplatAsset &asset);
std::string GetGaussianSplatAssetError(const GaussianSplatAsset &asset);
bool GetGaussianSplatAssetBounds(const GaussianSplatAsset &asset, MinMax &bounds, bool support = true);

struct GaussianSplatAssetLoad {
	Reader ir;
	ReadProvider ip;
	GaussianSplatModelRef ref;
};
GaussianSplatModelRef SkipLoadOrQueueGaussianSplatLoad(const Reader &ir, const ReadProvider &ip, const char *path, PipelineResources &resources,
													   bool queue_load, bool do_not_load, bool silent = false);
GaussianSplatModelRef LoadGaussianSplatAssetFromFile(const char *path, PipelineResources &resources);
GaussianSplatModelRef LoadGaussianSplatAssetFromAssets(const char *name, PipelineResources &resources);
bool ReloadGaussianSplatAsset(const Reader &ir, const ReadProvider &ip, const char *name, PipelineResources &resources);
size_t ProcessGaussianSplatLoadQueue(PipelineResources &resources, time_ns budget, bool silent = false);
} // namespace hg
