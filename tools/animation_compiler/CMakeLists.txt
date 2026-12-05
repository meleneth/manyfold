cmake_minimum_required(VERSION 3.24)
project(ManyfoldAnimationCompiler LANGUAGES CXX)
include(FetchContent)
set(BUILD_SHARED_LIBS OFF)
foreach(opt tools data samples howtos tests postfix)
  set(ozz_build_${opt} OFF CACHE BOOL "" FORCE)
endforeach()
FetchContent_Declare(ozz
  GIT_REPOSITORY https://github.com/guillaumeblanc/ozz-animation.git
  GIT_TAG 0.16.0
  GIT_SHALLOW TRUE)
FetchContent_MakeAvailable(ozz)
add_executable(manyfold_animation_compiler main.cpp)
target_compile_features(manyfold_animation_compiler PRIVATE cxx_std_20)
target_include_directories(manyfold_animation_compiler PRIVATE ../../runtime/include)
target_link_libraries(manyfold_animation_compiler PRIVATE ozz_animation_offline)
