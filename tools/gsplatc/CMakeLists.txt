add_executable(gsplatc main.cpp cook.cpp)
target_link_libraries(gsplatc engine tiny-process-library)
set_target_properties(gsplatc PROPERTIES FOLDER "harfang/tools" CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON)
