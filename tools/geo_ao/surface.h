#pragma once

#include "bake.h"
#include "sdf/bake_ao.h"

void BakeSurface(const sdf::Mesh &mesh, const sdf::RayScene &scene, const sdf::AoRaster &raster, const BakeSettings &settings, sdf::Rgb8Image &image);
