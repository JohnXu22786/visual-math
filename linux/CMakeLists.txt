cmake_minimum_required(VERSION 3.13)
project(visual_math LANGUAGES CXX)

add_library(visual_math_plugin SHARED visual_math_plugin.cc)
apply_standard_settings(visual_math_plugin)
target_include_directories(visual_math_plugin INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(visual_math_plugin PRIVATE flutter PkgConfig::GTK ${CMAKE_DL_LIBS})
