include_guard(GLOBAL)

function(manyfold_add_atlas)
  cmake_parse_arguments(MF "" "TARGET;SOURCE_DIR;INVENTORY;NAMESPACE;NO_DILATE_PREFIX;PRODUCER" "DEPENDS" ${ARGN})
  if(MF_UNPARSED_ARGUMENTS OR MF_KEYWORDS_MISSING_VALUES OR NOT MF_TARGET OR NOT MF_NAMESPACE OR
     (MF_SOURCE_DIR AND MF_INVENTORY) OR (NOT MF_SOURCE_DIR AND NOT MF_INVENTORY))
    message(FATAL_ERROR "manyfold_add_atlas requires TARGET, NAMESPACE and exactly one of SOURCE_DIR or INVENTORY")
  endif()
  get_filename_component(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}" DIRECTORY)
  if(EXISTS "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/ruby/bin/manyfold-atlas")
    set(root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}")
  endif()
  find_program(MANYFOLD_HOST_RUBY NAMES ruby REQUIRED NO_CMAKE_FIND_ROOT_PATH)
  set(dir "${CMAKE_CURRENT_BINARY_DIR}/manyfold/${MF_TARGET}")
  if(MF_INVENTORY)
    set(atlas_args --inventory "${MF_INVENTORY}")
    set(atlas_inputs "${MF_INVENTORY}" ${MF_PRODUCER} ${MF_DEPENDS})
  else()
    get_filename_component(source "${MF_SOURCE_DIR}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
    file(GLOB_RECURSE textures CONFIGURE_DEPENDS "${source}/*.png")
    string(JOIN "\n" inventory ${textures})
    file(CONFIGURE OUTPUT "${dir}/inputs.txt" CONTENT "${inventory}\n" @ONLY)
    set(atlas_args "${source}")
    set(atlas_inputs "${dir}/inputs.txt" ${textures})
  endif()
  set(png "${dir}/atlas.png")
  set(header "${dir}/atlas.hpp")
  add_custom_command(OUTPUT "${png}" "${header}"
    COMMAND "${MANYFOLD_HOST_RUBY}" "${root}/ruby/bin/manyfold-atlas"
      ${atlas_args} "${png}" "${header}" "${MF_NAMESPACE}" ${MF_NO_DILATE_PREFIX}
    DEPENDS ${atlas_inputs} "${root}/ruby/bin/manyfold-atlas" "${root}/ruby/lib/manyfold/atlas.rb"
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
  get_target_property(type "${MF_TARGET}" TYPE)
  if(NOT type MATCHES "^(EXECUTABLE|STATIC_LIBRARY|SHARED_LIBRARY|MODULE_LIBRARY)$" OR
     NOT CMAKE_CXX_COMPILER_LOADED OR NOT CMAKE_SYSTEM_NAME MATCHES "^(Linux|Android)$")
    message(FATAL_ERROR "manyfold_embed requires a Linux or Android C++ executable or library")
  endif()
  get_property(names TARGET "${MF_TARGET}" PROPERTY MANYFOLD_EMBED_NAMES)
  if(MF_NAME IN_LIST names)
    message(FATAL_ERROR "Manyfold asset ${MF_NAME} is already embedded in ${MF_TARGET}")
  endif()
  set_property(TARGET "${MF_TARGET}" APPEND PROPERTY MANYFOLD_EMBED_NAMES "${MF_NAME}")

  if(CMAKE_OBJCOPY MATCHES "/llvm-objcopy(-[0-9]+)?$" AND NOT DEFINED MANYFOLD_LLVM_OBJCOPY)
    set(MANYFOLD_LLVM_OBJCOPY "${CMAKE_OBJCOPY}")
  endif()
  get_filename_component(compiler_dir "${CMAKE_CXX_COMPILER}" DIRECTORY)
  find_program(MANYFOLD_LLVM_OBJCOPY NAMES llvm-objcopy HINTS "${compiler_dir}"
    REQUIRED NO_CMAKE_FIND_ROOT_PATH)
  if(NOT TARGET manyfold_elf_template)
    # Preserve the target compiler's ELF class, machine, endianness and ABI flags.
    add_library(manyfold_elf_template OBJECT EXCLUDE_FROM_ALL
      "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/ManyfoldElf.cpp")
    set_target_properties(manyfold_elf_template PROPERTIES INTERPROCEDURAL_OPTIMIZATION FALSE)
    target_compile_options(manyfold_elf_template PRIVATE -fno-lto)
  endif()

  get_filename_component(input "${MF_INPUT}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
  set(dir "${CMAKE_CURRENT_BINARY_DIR}/manyfold/embed/${MF_TARGET}")
  set(object "${dir}/$<CONFIG>/${MF_NAME}.o")
  string(SHA256 namespace "${MF_TARGET}")
  set(symbol "manyfold_${namespace}_${MF_NAME}")
  set(script "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/ManyfoldEmbed.cmake")
  # The binding is identical across configurations, but give each configuration
  # its own outputs so concurrent builds never write the same files.
  set(header "${dir}/$<CONFIG>/${MF_NAME}.hpp")
  add_custom_command(OUTPUT "${object}" "${header}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${dir}/$<CONFIG>"
    COMMAND "${CMAKE_COMMAND}" "-DINPUT=${input}" "-DOBJECT=${object}" "-DHEADER=${header}"
      "-DNAME=${MF_NAME}" "-DSYMBOL=${symbol}" "-DOBJCOPY=${MANYFOLD_LLVM_OBJCOPY}"
      "-DTEMPLATE=$<TARGET_OBJECTS:manyfold_elf_template>" -P "${script}"
    DEPENDS "${input}" "${script}" "${MANYFOLD_LLVM_OBJCOPY}"
      manyfold_elf_template $<TARGET_OBJECTS:manyfold_elf_template> ${MF_PRODUCER} VERBATIM)
  set_source_files_properties("${object}" PROPERTIES EXTERNAL_OBJECT TRUE)
  target_sources("${MF_TARGET}" PRIVATE "${object}" "${header}")
  target_include_directories("${MF_TARGET}" PRIVATE "${dir}/$<CONFIG>")
  target_compile_features("${MF_TARGET}" PRIVATE cxx_std_20)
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
