include_guard(GLOBAL)

function(manyfold_add_atlas)
  cmake_parse_arguments(MF "" "TARGET;SOURCE_DIR;NAMESPACE;NO_DILATE_PREFIX" "" ${ARGN})
  if(MF_UNPARSED_ARGUMENTS OR MF_KEYWORDS_MISSING_VALUES OR NOT MF_TARGET OR NOT MF_SOURCE_DIR OR NOT MF_NAMESPACE)
    message(FATAL_ERROR "manyfold_add_atlas requires TARGET, SOURCE_DIR and NAMESPACE")
  endif()
  get_filename_component(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}" DIRECTORY)
  if(EXISTS "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/ruby/bin/manyfold-atlas")
    set(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}")
  endif()
  find_program(MANYFOLD_HOST_RUBY NAMES ruby REQUIRED NO_CMAKE_FIND_ROOT_PATH)
  get_filename_component(source "${MF_SOURCE_DIR}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
  file(GLOB_RECURSE textures CONFIGURE_DEPENDS "${source}/*.png")
  set(dir "${CMAKE_CURRENT_BINARY_DIR}/manyfold/${MF_TARGET}")
  string(JOIN "\n" inventory ${textures})
  file(CONFIGURE OUTPUT "${dir}/inputs.txt" CONTENT "${inventory}\n" @ONLY)
  set(png "${dir}/atlas.png")
  set(header "${dir}/atlas.hpp")
  add_custom_command(OUTPUT "${png}" "${header}"
    COMMAND "${MANYFOLD_HOST_RUBY}" "${root}/ruby/bin/manyfold-atlas"
      "${source}" "${png}" "${header}" "${MF_NAMESPACE}" ${MF_NO_DILATE_PREFIX}
    DEPENDS "${dir}/inputs.txt" ${textures} "${root}/ruby/bin/manyfold-atlas" "${root}/ruby/lib/manyfold/atlas.rb"
    VERBATIM)
  add_custom_target("${MF_TARGET}" DEPENDS "${png}" "${header}")
  set_property(TARGET "${MF_TARGET}" PROPERTY MANYFOLD_ATLAS_PNG "${png}")
  set_property(TARGET "${MF_TARGET}" PROPERTY MANYFOLD_ATLAS_HEADER "${header}")
endfunction()

function(manyfold_add_animation_archive)
  cmake_parse_arguments(MF "" "TARGET;DEFINITIONS" "" ${ARGN})
  if(MF_UNPARSED_ARGUMENTS OR MF_KEYWORDS_MISSING_VALUES OR NOT MF_TARGET OR NOT MF_DEFINITIONS)
    message(FATAL_ERROR "manyfold_add_animation_archive requires TARGET and DEFINITIONS")
  endif()
  manyfold_require_animation_host(compiler)
  get_filename_component(definitions "${MF_DEFINITIONS}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_BINARY_DIR}")
  set(dir "${CMAKE_CURRENT_BINARY_DIR}/manyfold/${MF_TARGET}")
  set(output "${dir}/rigs.ozz")
  add_custom_command(OUTPUT "${output}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${dir}"
    COMMAND "${compiler}" "${definitions}" "${output}"
    DEPENDS manyfold_animation_host "${compiler}" "${definitions}" VERBATIM)
  add_custom_target("${MF_TARGET}" DEPENDS "${output}")
  set_property(TARGET "${MF_TARGET}" PROPERTY MANYFOLD_ANIMATION_ARCHIVE "${output}")
endfunction()

# Attach an independently cooked binary to an existing C++ target.
# Embedding is a packaging choice, not a cooker requirement.
function(manyfold_embed)
  cmake_parse_arguments(MF "" "TARGET;INPUT;NAME;PRODUCER" "" ${ARGN})
  if(MF_UNPARSED_ARGUMENTS OR MF_KEYWORDS_MISSING_VALUES OR NOT MF_TARGET OR NOT MF_INPUT OR NOT MF_NAME)
    message(FATAL_ERROR "manyfold_embed requires TARGET, INPUT and NAME")
  endif()
  if(NOT TARGET "${MF_TARGET}" OR NOT MF_NAME MATCHES "^[a-zA-Z_][a-zA-Z0-9_]*$")
    message(FATAL_ERROR "invalid embedding target or symbol")
  endif()
  set(dir "${CMAKE_CURRENT_BINARY_DIR}/manyfold/embed/${MF_TARGET}")
  set(output "${dir}/${MF_NAME}.hpp")
  set(script "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/ManyfoldEmbed.cmake")
  add_custom_command(OUTPUT "${output}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${dir}"
    COMMAND "${CMAKE_COMMAND}" "-DINPUT=${MF_INPUT}" "-DOUTPUT=${output}" "-DNAME=${MF_NAME}" -P "${script}"
    DEPENDS "${MF_INPUT}" "${script}" ${MF_PRODUCER} VERBATIM)
  target_sources("${MF_TARGET}" PRIVATE "${output}")
  target_include_directories("${MF_TARGET}" PRIVATE "${dir}")
endfunction()

function(manyfold_require_animation_host output_variable)
  get_filename_component(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}" DIRECTORY)
  if(EXISTS "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/tools/animation_compiler/CMakeLists.txt")
    set(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}")
  endif()
  if(NOT CMAKE_CROSSCOMPILING)
    if(NOT TARGET manyfold_animation_host)
      manyfold_require_animation_runtime()
      add_executable(manyfold_animation_host EXCLUDE_FROM_ALL "${root}/tools/animation_compiler/main.cpp")
      target_link_libraries(manyfold_animation_host PRIVATE manyfold::animation ozz_animation_offline)
    endif()
    set(${output_variable} "$<TARGET_FILE:manyfold_animation_host>" PARENT_SCOPE)
    return()
  endif()
  if(NOT TARGET manyfold_animation_host)
    include(ExternalProject)
    set(host_dir "${CMAKE_BINARY_DIR}/manyfold-host")
    ExternalProject_Add(manyfold_animation_host
      SOURCE_DIR "${root}/tools/animation_compiler"
      BINARY_DIR "${host_dir}"
      CMAKE_GENERATOR Ninja
      CONFIGURE_COMMAND "${CMAKE_COMMAND}" -E env --unset=CC --unset=CXX --unset=CMAKE_TOOLCHAIN_FILE
        "${CMAKE_COMMAND}" -G Ninja -S <SOURCE_DIR> -B <BINARY_DIR> -DCMAKE_BUILD_TYPE=Release
      BUILD_COMMAND "${CMAKE_COMMAND}" --build <BINARY_DIR>
      BUILD_ALWAYS TRUE
      BUILD_BYPRODUCTS "${host_dir}/manyfold_animation_compiler"
      INSTALL_COMMAND "")
  endif()
  set(compiler "${CMAKE_BINARY_DIR}/manyfold-host/manyfold_animation_compiler")
  set(${output_variable} "${compiler}" PARENT_SCOPE)
endfunction()

# The target-side runtime is independent from the native compiler.
function(manyfold_require_animation_runtime)
  if(TARGET manyfold::animation)
    return()
  endif()
  if(NOT TARGET ozz_animation)
    include(FetchContent)
    foreach(opt tools data samples howtos tests postfix)
      set(ozz_build_${opt} OFF)
    endforeach()
    FetchContent_Declare(manyfold_ozz GIT_REPOSITORY https://github.com/guillaumeblanc/ozz-animation.git GIT_TAG 0.16.0 GIT_SHALLOW TRUE)
    FetchContent_MakeAvailable(manyfold_ozz)
  endif()
  get_target_property(ozz_includes ozz_base INTERFACE_INCLUDE_DIRECTORIES)
  add_library(manyfold_animation_runtime INTERFACE)
  if(ozz_includes)
    target_include_directories(manyfold_animation_runtime SYSTEM INTERFACE ${ozz_includes})
  endif()
  target_link_libraries(manyfold_animation_runtime INTERFACE ozz_animation)
  if(EXISTS "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/runtime/include")
    target_include_directories(manyfold_animation_runtime INTERFACE "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/runtime/include")
  else()
    target_include_directories(manyfold_animation_runtime INTERFACE "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/../runtime/include")
  endif()
  target_compile_features(manyfold_animation_runtime INTERFACE cxx_std_20)
  add_library(manyfold::animation ALIAS manyfold_animation_runtime)
endfunction()
