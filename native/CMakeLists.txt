cmake_minimum_required(VERSION 3.20)
project(endless_render LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(EW_SANITIZER "" CACHE STRING "address, undefined, or thread; empty for production")
if(EW_SANITIZER)
 if(NOT EW_SANITIZER MATCHES "^(address|undefined|thread)$")
  message(FATAL_ERROR "Unsupported EW_SANITIZER")
 endif()
 add_compile_options(-fsanitize=${EW_SANITIZER} -fno-omit-frame-pointer -g)
 add_link_options(-fsanitize=${EW_SANITIZER})
endif()
find_package(Threads REQUIRED)
find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_custom_target(shared_contracts
 COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../tools/generate_protocol.py" --check
 COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../tools/generate_content.py" --check
 VERBATIM)
option(EW_BUILD_EXTENSION "Build the Godot extension" ON)
if(EW_BUILD_EXTENSION)
 # Upstream rewrites the trimmed API at every configure, invalidating all
 # bindings. Copy only changed content and track both inputs for Ninja.
 set(EW_API_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/../builds/native/extension_api.json" CACHE FILEPATH "Godot API for this build")
 set(EW_BIN_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../bin" CACHE PATH "Native extension output directory")
 set(API_SOURCE "${EW_API_SOURCE}")
 set(API_TRIMMED "${CMAKE_CURRENT_BINARY_DIR}/extension_api.json")
 set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${API_SOURCE}" "${CMAKE_CURRENT_SOURCE_DIR}/build_profile.json")
 execute_process(COMMAND "${Python3_EXECUTABLE}"
  "${CMAKE_CURRENT_SOURCE_DIR}/../builds/native/deps/godot-cpp/build_profile.py"
  "${CMAKE_CURRENT_SOURCE_DIR}/build_profile.json" "${API_SOURCE}" "${API_TRIMMED}.tmp"
  COMMAND_ERROR_IS_FATAL ANY)
 configure_file("${API_TRIMMED}.tmp" "${API_TRIMMED}" COPYONLY)
 file(REMOVE "${API_TRIMMED}.tmp")
 set(GODOTCPP_BUILD_PROFILE "" CACHE PATH "" FORCE)
 set(GODOTCPP_CUSTOM_API_FILE "${API_TRIMMED}" CACHE FILEPATH "" FORCE)
 # The extension is non-reloadable (render.gdextension). On macOS the hot-reload
 # ABI uses process-global construction state in place of thread-local state;
 # concurrent terrain/coverage resource creation requires the normal TLS ABI.
 set(GODOTCPP_USE_HOT_RELOAD OFF CACHE BOOL "Non-reloadable worker-safe extension" FORCE)
 add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../builds/native/deps/godot-cpp" godot-cpp)
 add_library(endless_render SHARED src/extension.cpp src/map_fields.cpp
                                   src/water_fields.cpp src/mesh_buffer.cpp src/overview_raster.cpp
                                   src/habitat.cpp src/woodland_shade.cpp)
 set_source_files_properties(src/overview_raster.cpp src/habitat.cpp src/woodland_shade.cpp
                             PROPERTIES COMPILE_OPTIONS "-ffp-contract=off")
 add_dependencies(endless_render shared_contracts )
 target_link_libraries(endless_render PRIVATE godot-cpp Threads::Threads ${CMAKE_DL_LIBS})
 target_compile_options(endless_render PRIVATE -fexceptions)
 set_target_properties(endless_render PROPERTIES LIBRARY_OUTPUT_DIRECTORY "${EW_BIN_DIR}" OUTPUT_NAME "endless_render")
 if(APPLE)
 set(BUNDLE_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/../tools/bundle_macos.py")
 set_property(TARGET endless_render APPEND PROPERTY LINK_DEPENDS "${BUNDLE_SCRIPT}")
 add_custom_command(TARGET endless_render POST_BUILD
  COMMAND "${Python3_EXECUTABLE}" "${BUNDLE_SCRIPT}" "$<TARGET_FILE:endless_render>" "${EW_BIN_DIR}/endless_render.framework"
  VERBATIM)
 endif()
endif()
