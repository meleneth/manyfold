cmake_minimum_required(VERSION 3.24)
project(Manyfold VERSION 0.1.0 LANGUAGES NONE)
include(GNUInstallDirs OPTIONAL)
include(CMakePackageConfigHelpers)
include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/ManyfoldAssets.cmake")
option(MANYFOLD_BUILD_TESTS "Enable Manyfold tests" ${PROJECT_IS_TOP_LEVEL})
if(MANYFOLD_BUILD_TESTS)
  enable_testing()
  find_program(MANYFOLD_TEST_RUBY NAMES ruby REQUIRED NO_CMAKE_FIND_ROOT_PATH)
  add_test(NAME manyfold.graph COMMAND "${MANYFOLD_TEST_RUBY}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/graph_test.rb")
endif()
set(manyfold_install_dir "share/Manyfold")
install(DIRECTORY ruby/ DESTINATION "${manyfold_install_dir}/ruby")
install(FILES cmake/ManyfoldAssets.cmake DESTINATION "${manyfold_install_dir}")
configure_package_config_file(cmake/ManyfoldConfig.cmake.in
  "${CMAKE_CURRENT_BINARY_DIR}/ManyfoldConfig.cmake"
  INSTALL_DESTINATION "${manyfold_install_dir}")
write_basic_package_version_file("${CMAKE_CURRENT_BINARY_DIR}/ManyfoldConfigVersion.cmake"
  VERSION "${PROJECT_VERSION}" COMPATIBILITY SameMajorVersion ARCH_INDEPENDENT)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/ManyfoldConfig.cmake"
  "${CMAKE_CURRENT_BINARY_DIR}/ManyfoldConfigVersion.cmake" DESTINATION "${manyfold_install_dir}")
