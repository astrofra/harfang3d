# Keep the offline baker and its dependencies out of the engine and bindings.
add_library(geo_ao_sdf STATIC
	vendor/sdf_core/src/uv_unwrap.cpp
	vendor/sdf_core/src/raytrace.cpp
	vendor/sdf_core/src/bake_ao.cpp
	vendor/xatlas/xatlas.cpp)
target_include_directories(geo_ao_sdf PUBLIC vendor/sdf_core/include PRIVATE vendor/xatlas)
target_compile_features(geo_ao_sdf PRIVATE cxx_std_20)
# Stable chart placement across runs. Ray tracing can still run in parallel.
set_source_files_properties(vendor/xatlas/xatlas.cpp PROPERTIES COMPILE_DEFINITIONS "XA_MULTITHREADED=0;XA_DEBUG=0")
find_package(OpenMP QUIET)
if(OpenMP_CXX_FOUND)
	target_link_libraries(geo_ao_sdf PRIVATE OpenMP::OpenMP_CXX)
endif()

add_executable(geo_ao main.cpp bake.cpp bake.h surface.cpp surface.h)
if(OpenMP_CXX_FOUND)
	target_link_libraries(geo_ao PRIVATE OpenMP::OpenMP_CXX)
endif()
target_compile_features(geo_ao PRIVATE cxx_std_17)
target_link_libraries(geo_ao PRIVATE engine geo_ao_sdf)
target_include_directories(geo_ao PRIVATE ../../extern/json)
set_target_properties(geo_ao geo_ao_sdf PROPERTIES FOLDER "harfang/tools")
install(TARGETS geo_ao RUNTIME DESTINATION geo_ao COMPONENT geo_ao)
install_cppsdk_dependencies(geo_ao)
install(FILES vendor/sdf_core/LICENSE DESTINATION geo_ao RENAME LICENSE-sdf_core COMPONENT geo_ao)
install(FILES vendor/xatlas/LICENSE DESTINATION geo_ao RENAME LICENSE-xatlas COMPONENT geo_ao)
