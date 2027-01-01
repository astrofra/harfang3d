if(HG_BUILD_SURFACE_BAKER)
	add_subdirectory(surface_baker)
endif()

if(HG_BUILD_LEGACY_ARCHIVE)
	add_subdirectory(legacy_archive)
endif()

if(HG_BUILD_ASSETC)
	add_subdirectory(gauss_simplify)
	add_subdirectory(gsplatc)
	add_subdirectory(assetc)
endif()

if(HG_BUILD_ASSIMP_CONVERTER)
	add_subdirectory(assimp_converter)
endif()

if(HG_BUILD_FBX_CONVERTER)
	add_subdirectory(fbx_converter)
endif()

if(HG_BUILD_GLTF_EXPORTER OR HG_BUILD_GLTF_IMPORTER)
	add_subdirectory(gltf_converter)
endif()
