if(APPLE)
	# The upstream executable links Homebrew's absolute install name. Make both
	# the build-tree tool and its installed copy independently relocatable.
	get_filename_component(_dir "${BINARY}" DIRECTORY)
	execute_process(COMMAND otool -D "${OPENMP}" OUTPUT_VARIABLE _ids COMMAND_ERROR_IS_FATAL ANY)
	string(STRIP "${_ids}" _ids)
	string(REPLACE "\n" ";" _ids "${_ids}")
	list(GET _ids 1 _id)
	file(COPY "${OPENMP}" DESTINATION "${_dir}" FOLLOW_SYMLINK_CHAIN)
	execute_process(COMMAND install_name_tool -change "${_id}" "@loader_path/libomp.dylib" "${BINARY}" COMMAND_ERROR_IS_FATAL ANY)
	execute_process(COMMAND codesign --force --sign - "${BINARY}" COMMAND_ERROR_IS_FATAL ANY)
endif()
