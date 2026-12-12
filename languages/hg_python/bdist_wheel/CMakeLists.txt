# Clean the wheel staging area without deleting CMake's generated install script.
set(_wheel_stage_dir "${CMAKE_CURRENT_BINARY_DIR}/stage")
install(CODE "file(REMOVE_RECURSE \"${_wheel_stage_dir}\")" COMPONENT python)
install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/" DESTINATION "${_wheel_stage_dir}" COMPONENT python)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../../harfang/version.txt" DESTINATION "${_wheel_stage_dir}" COMPONENT python)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../DESCRIPTION.rst" DESTINATION "${_wheel_stage_dir}" COMPONENT python)
install(FILES __init__.py DESTINATION "${_wheel_stage_dir}/harfang" COMPONENT python)
install(DIRECTORY bin DESTINATION "${_wheel_stage_dir}/harfang" COMPONENT python)

if(HG_BUILD_ASSETC)
	install(CODE "execute_process(
		COMMAND \"${CMAKE_COMMAND}\" \"-DCMAKE_INSTALL_PREFIX=${_wheel_stage_dir}/harfang/bin\"
			\"-DBUILD_TYPE=$<CONFIG>\" -P \"$<TARGET_PROPERTY:assetc,BINARY_DIR>/cmake_install.cmake\"
		RESULT_VARIABLE HG_PYTHON_ASSETC_INSTALL_RESULT)
	if(NOT HG_PYTHON_ASSETC_INSTALL_RESULT STREQUAL \"0\")
		message(FATAL_ERROR \"Harfang AssetC staging failed: \${HG_PYTHON_ASSETC_INSTALL_RESULT}\")
	endif()"
		COMPONENT python)
endif()

install(TARGETS hg_python
	RUNTIME DESTINATION "${_wheel_stage_dir}/harfang" COMPONENT python
	LIBRARY DESTINATION "${_wheel_stage_dir}/harfang" COMPONENT python)

if(TARGET audio_xmp)
	install(TARGETS audio_xmp
		RUNTIME DESTINATION "${_wheel_stage_dir}/harfang" COMPONENT python
		LIBRARY DESTINATION "${_wheel_stage_dir}/harfang" COMPONENT python)
endif()

install_cppsdk_dependencies("${_wheel_stage_dir}/harfang" python)

if(WIN32)
	set(BDIST_WHEEL_LIMITED_API_FLAGS "") # broken feature on Windows
else()
	set(BDIST_WHEEL_LIMITED_API_FLAGS "--py-limited-api=cp32")
endif()

file(TO_CMAKE_PATH "${Python3_EXECUTABLE}" HG_PYTHON_EXECUTABLE_CMAKE_PATH)

install(CODE "execute_process(
		COMMAND \"${HG_PYTHON_EXECUTABLE_CMAKE_PATH}\" setup.py bdist_wheel ${BDIST_WHEEL_LIMITED_API_FLAGS}
		WORKING_DIRECTORY \"${_wheel_stage_dir}\"
		RESULT_VARIABLE HG_PYTHON_BDIST_WHEEL_RESULT)
	if(NOT HG_PYTHON_BDIST_WHEEL_RESULT EQUAL 0)
		message(FATAL_ERROR \"Harfang wheel generation failed: \${HG_PYTHON_BDIST_WHEEL_RESULT}\")
	endif()"
	COMPONENT python)

if(WIN32)
	install(CODE "execute_process(
			COMMAND \"${HG_PYTHON_EXECUTABLE_CMAKE_PATH}\" rename.py -src dist
			WORKING_DIRECTORY \"${_wheel_stage_dir}\"
			RESULT_VARIABLE HG_PYTHON_WHEEL_RENAME_RESULT)
		if(NOT HG_PYTHON_WHEEL_RENAME_RESULT EQUAL 0)
			message(FATAL_ERROR \"Harfang wheel rename failed: \${HG_PYTHON_WHEEL_RENAME_RESULT}\")
		endif()"
		 COMPONENT python)
endif()

install(DIRECTORY "${_wheel_stage_dir}/dist/" DESTINATION hg_python COMPONENT python)

option(HG_PYTHON_AUTO_INSTALL_WHEEL "Install the generated Harfang wheel into the active Python environment" ON)
if(HG_PYTHON_AUTO_INSTALL_WHEEL)
	install(
		CODE "file(GLOB HG_PYTHON_WHEEL \"${CMAKE_INSTALL_PREFIX}/hg_python/*.whl\")"
		CODE "execute_process(
			COMMAND ${HG_PYTHON_EXECUTABLE_CMAKE_PATH} -m pip install \${HG_PYTHON_WHEEL} --upgrade --force-reinstall
			RESULT_VARIABLE HG_PYTHON_WHEEL_INSTALL_RESULT)
		if(NOT HG_PYTHON_WHEEL_INSTALL_RESULT EQUAL 0)
			message(FATAL_ERROR \"Harfang wheel installation failed: \${HG_PYTHON_WHEEL_INSTALL_RESULT}\")
		endif()"
		COMPONENT python)
endif()
