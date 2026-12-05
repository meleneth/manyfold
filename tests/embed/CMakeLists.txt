cmake_minimum_required(VERSION 3.24)
project(ManyfoldEmbedTest LANGUAGES CXX)
add_subdirectory("${SDK}" sdk)

add_library(assets-a STATIC assets_a.cpp)
manyfold_embed(TARGET assets-a INPUT "with space/payload.bin" NAME payload)
manyfold_embed(TARGET assets-a INPUT empty.bin NAME empty_payload)
manyfold_embed(TARGET assets-a INPUT unused.bin NAME unused_archive)

add_custom_command(OUTPUT cooked.bin
  COMMAND "${CMAKE_COMMAND}" -E copy "${CMAKE_CURRENT_SOURCE_DIR}/large.bin" cooked.bin
  DEPENDS large.bin VERBATIM)
add_custom_target(cook DEPENDS cooked.bin)
add_library(assets_a STATIC assets_b.cpp)
manyfold_embed(TARGET assets_a INPUT "${CMAKE_CURRENT_BINARY_DIR}/cooked.bin" NAME payload PRODUCER cook)

add_executable(check main.cpp)
manyfold_embed(TARGET check INPUT unused.bin NAME unused_direct)
target_link_libraries(check PRIVATE assets-a assets_a)
target_link_options(check PRIVATE -Wl,--gc-sections)

add_library(shared_asset SHARED shared_asset.cpp)
manyfold_embed(TARGET shared_asset INPUT "with space/payload.bin" NAME shared_bytes)
target_link_options(shared_asset PRIVATE -Wl,--gc-sections)

manyfold_add_library(TARGET fixture_assets SOURCE_DIR "${SDK}/examples/bundle/assets")
get_target_property(bundle fixture_assets MANYFOLD_BUNDLE)
target_link_libraries(check PRIVATE fixture_assets)
manyfold_embed(TARGET check INPUT "${bundle}" NAME embedded_bundle PRODUCER fixture_assets_cook)

if(DUPLICATE_NAME)
  manyfold_embed(TARGET assets-a INPUT large.bin NAME payload)
endif()
