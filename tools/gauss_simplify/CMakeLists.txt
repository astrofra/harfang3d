# Standalone GPL tool. Its libraries are never linked into HARFANG or Studio.
option(HG_BUILD_GAUSS_SIMPLIFY "Build the external Gaussian reduction tool" ON)
if(NOT HG_BUILD_GAUSS_SIMPLIFY)
	return()
endif()
if(CMAKE_VERSION VERSION_LESS 3.26)
	message(FATAL_ERROR "GaussSimplify requires CMake 3.26+. Set HG_BUILD_GAUSS_SIMPLIFY=OFF to omit this optional tool.")
endif()
include(ExternalProject)
set(HG_GAUSS_SIMPLIFY_SOURCE_DIR "" CACHE PATH "Optional local checkout of the Astrofra GaussSimplify fork")
if(HG_GAUSS_SIMPLIFY_SOURCE_DIR)
	if(NOT EXISTS "${HG_GAUSS_SIMPLIFY_SOURCE_DIR}/CMakeLists.txt")
		message(FATAL_ERROR "HG_GAUSS_SIMPLIFY_SOURCE_DIR must point to a GaussSimplify checkout")
	endif()
	set(_gs_source SOURCE_DIR "${HG_GAUSS_SIMPLIFY_SOURCE_DIR}" DOWNLOAD_COMMAND "" UPDATE_COMMAND "" BUILD_ALWAYS TRUE)
else()
	set(_gs_source GIT_REPOSITORY https://github.com/astrofra/GaussSimplify.git
		GIT_TAG ba1d478439ba9d50cb910310373a0c34f3224889 UPDATE_DISCONNECTED TRUE)
endif()
set(_gs_build "${CMAKE_CURRENT_BINARY_DIR}/build")
set(_gs_patch)
if(MSVC)
	set(_gs_patch PATCH_COMMAND "${CMAKE_COMMAND}" -DSOURCE=<SOURCE_DIR>
		-P "${CMAKE_CURRENT_SOURCE_DIR}/patch_msvc.cmake")
endif()
set(_gs_bin "${_gs_build}/bin/gauss_simplify${CMAKE_EXECUTABLE_SUFFIX}")
set(_gs_args -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
	-DCMAKE_RUNTIME_OUTPUT_DIRECTORY=${_gs_build}/bin
	-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE=${_gs_build}/bin)
if(CMAKE_CXX_COMPILER)
	list(APPEND _gs_args -DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER})
endif()
if(APPLE)
	# Apple Clang needs a separately installed OpenMP runtime.
	find_library(HG_GAUSS_OPENMP_LIBRARY omp HINTS /opt/homebrew/opt/libomp/lib /usr/local/opt/libomp/lib REQUIRED)
	get_filename_component(_gs_omp_libdir "${HG_GAUSS_OPENMP_LIBRARY}" DIRECTORY)
	get_filename_component(_gs_omp_root "${_gs_omp_libdir}" DIRECTORY)
	list(APPEND _gs_args -DOpenMP_ROOT=${_gs_omp_root} -DCMAKE_OSX_ARCHITECTURES=${CMAKE_OSX_ARCHITECTURES})
endif()
ExternalProject_Add(gauss_simplify_external
	${_gs_source}
	${_gs_patch}
	BINARY_DIR "${_gs_build}"
	CMAKE_ARGS ${_gs_args}
	BUILD_COMMAND "${CMAKE_COMMAND}" --build <BINARY_DIR> --config Release --target gauss_simplify --parallel 8
	INSTALL_COMMAND "${CMAKE_COMMAND}" -DBINARY=${_gs_bin} -DOPENMP=${HG_GAUSS_OPENMP_LIBRARY}
		-P "${CMAKE_CURRENT_SOURCE_DIR}/stage_runtime.cmake"
	BUILD_BYPRODUCTS "${_gs_bin}")
set(HG_GAUSS_SIMPLIFY_BINARY "${_gs_bin}" CACHE INTERNAL "External Gaussian reducer executable")
set(HG_GAUSS_SIMPLIFY_BUILD "${_gs_build}" CACHE INTERNAL "External Gaussian reducer build directory")
set_property(TARGET gauss_simplify_external PROPERTY FOLDER "harfang/tools")
