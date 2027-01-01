# Offline geometry dependencies

These source snapshots are private to the `geo_ao` tool. Both come from [SDF Ride Editor at 190ddb4](https://github.com/astrofra/tool-sdf-ride-editor/tree/190ddb447d72194d4ab9052c41b3ec61dd34f531).

* `sdf_core` contains the UV unwrapper, BVH ray tracer, AO baker and their headers from `src/sdf_core`. Its [GPL v3 license](sdf_core/LICENSE) comes from the repository root. Only the RGB image type is needed from `image_write.h`. HARFANG writes the PNG.
* `xatlas` contains the four files from `vendor/xatlas`. See its [upstream revision](xatlas/UPSTREAM.md) and [MIT license](xatlas/LICENSE).

To update, copy the same relative source files and licenses from one revision, update the link above and run the tool tests. Keep integration changes in the parent directory. Chart generation runs single-threaded for repeatable packing. OpenMP is optional for the AO pass.
