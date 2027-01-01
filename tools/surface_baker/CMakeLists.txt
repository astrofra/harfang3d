# Keep the offline baker and its dependencies out of the engine and bindings.
add_library(surface_baker_sdf STATIC
	vendor/sdf_core/src/uv_unwrap.cpp
	vendor/sdf_core/src/raytrace.cpp
	vendor/sdf_core/src/bake_ao.cpp
	vendor/xatlas/xatlas.cpp)
target_include_directories(surface_baker_sdf PUBLIC vendor/sdf_core/include PRIVATE vendor/xatlas)
target_compile_features(surface_baker_sdf PRIVATE cxx_std_20)
# Stable chart placement across runs. Ray tracing can still run in parallel.
set_source_files_properties(vendor/xatlas/xatlas.cpp PROPERTIES COMPILE_DEFINITIONS "XA_MULTITHREADED=0;XA_DEBUG=0")
find_package(OpenMP QUIET)
if(OpenMP_CXX_FOUND)
	target_link_libraries(surface_baker_sdf PRIVATE OpenMP::OpenMP_CXX)
endif()

add_executable(surface_baker main.cpp bake.cpp bake.h surface.cpp surface.h)
if(OpenMP_CXX_FOUND)
	target_link_libraries(surface_baker PRIVATE OpenMP::OpenMP_CXX)
endif()
target_compile_features(surface_baker PRIVATE cxx_std_17)
target_link_libraries(surface_baker PRIVATE engine surface_baker_sdf)
target_include_directories(surface_baker PRIVATE ../../extern/json)
set_target_properties(surface_baker surface_baker_sdf PROPERTIES FOLDER "harfang/tools")
install(TARGETS surface_baker RUNTIME DESTINATION surface_baker COMPONENT surface_baker)
install_cppsdk_dependencies(surface_baker)
install(FILES vendor/sdf_core/LICENSE DESTINATION surface_baker RENAME LICENSE-sdf_core COMPONENT surface_baker)
install(FILES vendor/xatlas/LICENSE DESTINATION surface_baker RENAME LICENSE-xatlas COMPONENT surface_baker)
