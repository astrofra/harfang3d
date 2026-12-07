add_executable(assetc assetc.cpp)

add_subdirectory(texc)

add_dependencies(assetc texc texturec shaderc luac cmft gsplatc)
if(TARGET gauss_simplify_external)
	add_dependencies(assetc gauss_simplify_external)
endif()
set_target_properties(assetc PROPERTIES FOLDER "harfang/tools")
target_link_libraries(assetc engine tiny-process-library)

if(HG_ENABLE_RECAST_DETOUR_API)
	add_subdirectory(recastc)
endif()

if(HG_ENABLE_BULLET3_SCENE_PHYSICS)
	add_subdirectory(bulletc)
endif()

if(UNIX)
	target_link_libraries(assetc pthread)
endif()

# assetc installation
install(
	TARGETS assetc
	RUNTIME DESTINATION assetc COMPONENT assetc
	LIBRARY DESTINATION assetc COMPONENT assetc
)

install_cppsdk_dependencies(assetc)

if(NOT ASSETC_TARGET_PREFIX)
	set(ASSETC_TARGET_PREFIX ${HG_TARGET_PREFIX})
endif()

# toolchain installation

# [EJ22032021] BEWARE! The host for assetc is NOT the host for CMake!
# cmake_host (HG_HOST_PREFIX) builds the executables for cmake_target (HG_TARGET_PREFIX)
# assetc_host runs the executables (so HG_TARGET_PREFIX) and outputs assets for assetc_target (ASSETC_TARGET_PREFIX)
set(TOOLCHAIN_PATH assetc/toolchains/host-${HG_TARGET_PREFIX}-target-${ASSETC_TARGET_PREFIX})

install(TARGETS texc texturec shaderc luac cmft gsplatc RUNTIME DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
if(TARGET gauss_simplify_external)
	install(PROGRAMS "${HG_GAUSS_SIMPLIFY_BINARY}" DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
	if(APPLE)
		get_filename_component(_gauss_bin_dir "${HG_GAUSS_SIMPLIFY_BINARY}" DIRECTORY)
		install(FILES "${_gauss_bin_dir}/libomp.dylib" DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
	endif()
	ExternalProject_Get_Property(gauss_simplify_external SOURCE_DIR)
	install(FILES "${SOURCE_DIR}/LICENSE" DESTINATION ${TOOLCHAIN_PATH}/licenses RENAME GaussSimplify-LICENSE COMPONENT assetc)
	install(FILES "${SOURCE_DIR}/nanoflann-LICENSE" DESTINATION ${TOOLCHAIN_PATH}/licenses COMPONENT assetc)
	foreach(_dependency gauss_forge spz zlib)
		install(FILES "${HG_GAUSS_SIMPLIFY_BUILD}/_deps/${_dependency}-src/LICENSE"
			DESTINATION ${TOOLCHAIN_PATH}/licenses RENAME ${_dependency}-LICENSE COMPONENT assetc)
	endforeach()
	install(FILES "${HG_GAUSS_SIMPLIFY_BUILD}/_deps/nlohmann_json-src/LICENSE.MIT"
		DESTINATION ${TOOLCHAIN_PATH}/licenses RENAME nlohmann-json-LICENSE COMPONENT assetc)
	foreach(_notice COPYING PATENTS AUTHORS)
		install(FILES "${HG_GAUSS_SIMPLIFY_BUILD}/_deps/libwebp-src/${_notice}"
			DESTINATION ${TOOLCHAIN_PATH}/licenses RENAME libwebp-${_notice} COMPONENT assetc)
	endforeach()
	install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../gauss_simplify/README.md"
		DESTINATION ${TOOLCHAIN_PATH}/licenses RENAME GaussSimplify-README.md COMPONENT assetc)
	if(APPLE)
		get_filename_component(_omp_dir "${HG_GAUSS_OPENMP_LIBRARY}" DIRECTORY)
		find_file(_omp_license NAMES LICENSE.TXT LICENSE.txt HINTS "${_omp_dir}/.." REQUIRED)
		install(FILES "${_omp_license}" DESTINATION ${TOOLCHAIN_PATH}/licenses RENAME OpenMP-LICENSE COMPONENT assetc)
	elseif(MSVC)
		set(CMAKE_INSTALL_OPENMP_LIBRARIES TRUE)
		set(CMAKE_INSTALL_SYSTEM_RUNTIME_DESTINATION ${TOOLCHAIN_PATH})
		set(CMAKE_INSTALL_SYSTEM_RUNTIME_COMPONENT assetc)
		include(InstallRequiredSystemLibraries)
	endif()
endif()

# Host tools such as gsplatc also link engine's shared dependencies. Their
# install rpath is relative to the executable, not the assetc parent directory.
install_cppsdk_dependencies(${TOOLCHAIN_PATH} assetc)

if(WIN32)
	install(PROGRAMS bin/win/texconv.exe DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
endif()

if(HG_ENABLE_RECAST_DETOUR_API)
	install(TARGETS recastc RUNTIME DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
endif()

if(HG_ENABLE_BULLET3_SCENE_PHYSICS)
	install(TARGETS bulletc RUNTIME DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
endif()

if(HG_BUILD_LEGACY_ARCHIVE)
	install(TARGETS legacy_archive RUNTIME DESTINATION ${TOOLCHAIN_PATH} COMPONENT assetc)
endif()
