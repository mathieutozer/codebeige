cmake_minimum_required(VERSION 3.20)
project(Gallery LANGUAGES C CXX)
set(CODE_BEIGE_DOCUMENT [=[Gallery.beige]=])

set(CLASSIC_SDK_ROOT "" CACHE PATH "Managed SDK or local SDK checkout")
option(CLASSIC_SDK_NATIVE "Build the macOS live preview" OFF)
option(CLASSIC_SDK_MULTIVERSAL "Use open Toolbox interfaces" ON)
if(NOT EXISTS "${CLASSIC_SDK_ROOT}/cmake/ClassicApplications.cmake")
  message(FATAL_ERROR "Set CLASSIC_SDK_ROOT to your Classic SDK checkout or installation")
endif()
add_subdirectory("${CLASSIC_SDK_ROOT}" "${CMAKE_CURRENT_BINARY_DIR}/classic-sdk")

if(CLASSIC_SDK_NATIVE)
  classic_sdk_add_preview(classicpreview
    SOURCES main.cpp Generated/ResourceData.cpp)
  classic_sdk_add_snapshot_tests(classicpreview SCENES Tests/gallery.scene)
else()
  classic_sdk_add_application(Gallery
    CREATOR [=[CSMK]=]
    DOCUMENT "${CMAKE_CURRENT_SOURCE_DIR}/${CODE_BEIGE_DOCUMENT}"
    SOURCES main.cpp)
endif()