# Build-only changes to the pinned upstream tree; no algorithm changes.
file(READ "${SOURCE}/CMakeLists.txt" _cmake)
string(REPLACE "add_compile_options(-march=native)" "# Use the compiler's target architecture baseline." _cmake "${_cmake}")
string(REPLACE "add_subdirectory(benchmarks)" "# Benchmarks are not part of the installed tool." _cmake "${_cmake}")
if(NOT FORGE)
	# Pin the format library as well, and apply the same portable CPU baseline.
	string(REPLACE "GIT_TAG        v0.5.5"
		"GIT_TAG        2ad4a38557dd47d130fd8717971e230a18ff9a72\n        PATCH_COMMAND \"${CMAKE_COMMAND}\" -DSOURCE=<SOURCE_DIR> -DFORGE=ON -P \"${CMAKE_CURRENT_LIST_FILE}\""
		_cmake "${_cmake}")
	file(READ "${SOURCE}/external/nanoflann.hpp" _nanoflann)
	string(FIND "${_nanoflann}" "*/" _end)
	math(EXPR _end "${_end}+2")
	string(SUBSTRING "${_nanoflann}" 0 ${_end} _license)
	file(WRITE "${SOURCE}/nanoflann-LICENSE" "${_license}\n")
endif()
file(WRITE "${SOURCE}/CMakeLists.txt" "${_cmake}")
