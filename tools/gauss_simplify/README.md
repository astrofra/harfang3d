# External GaussSimplify tool

This directory builds the standalone [GaussSimplify](https://github.com/3dgscloud/GaussSimplify) executable at revision `ef09e73907df959767902fd2d2b7a2e5a49c59a8` in an isolated CMake project. Its GPL-3.0-or-later code is not linked into HARFANG, `gsplatc`, AssetC or Studio. GaussForge v0.5.5 is pinned to `2ad4a38557dd47d130fd8717971e230a18ff9a72`. Its format dependencies are fetched on first build. Upstream sources remain in the ExternalProject/FetchContent checkouts; license notices are installed beside the host tools.

`prepare_source.cmake` makes build-only edits: it pins GaussForge, removes `-march=native` from both projects for portable target binaries, and omits the unused benchmark target/dependency. Algorithms are unchanged. Keep this script and the pinned source revisions with any source distribution of the external tool.

The build requires CMake 3.26+, C++17 and OpenMP. On macOS install `libomp` (the standard Homebrew prefixes are searched, or set `HG_GAUSS_OPENMP_LIBRARY`). The runtime is copied beside the executable and its loader path is repaired before packaging. Native MSVC builds install the compiler's OpenMP redistributable. Linux requires the compiler's OpenMP runtime on the host. This integration is tested on macOS ARM64; Windows/Linux execution still needs CI validation. `HG_BUILD_GAUSS_SIMPLIFY=OFF` omits this tool; normal conversion remains available and an explicitly requested reduction reports a missing-tool error. The complete Studio macOS package expects the reducer to be enabled.

AssetC installs the executable in its host toolchain directory. `gsplatc` invokes it as a separate process, using full-precision temporary PLY files, no opacity pruning and the requested SH degree. The temporary directory is private to each cooking job and is removed on success or failure. Source provenance, antialiasing and the original normalization bounds are preserved by `gsplatc` around the external operation.

The upstream method uses distance-based pair selection; reduced output is not guaranteed visually equivalent. See the [feasibility study](../../specifications/SPECS_GAUSSIAN_SPLATTING_OFFLINE_OPTIMIZATION.md).
