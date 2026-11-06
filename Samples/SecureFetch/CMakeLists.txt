cmake_minimum_required(VERSION 3.20)
project(SecureFetch LANGUAGES C CXX)
set(CODE_BEIGE_DOCUMENT [=[SecureFetch.beige]=])

set(CLASSIC_SDK_ROOT "" CACHE PATH "Managed SDK or local SDK checkout")
option(CLASSIC_SDK_NATIVE "Build the macOS live preview" OFF)
option(CLASSIC_SDK_MULTIVERSAL "Use open Toolbox interfaces" ON)
if(NOT EXISTS "${CLASSIC_SDK_ROOT}/cmake/ClassicApplications.cmake")
  message(FATAL_ERROR "Set CLASSIC_SDK_ROOT to your Classic SDK checkout or installation")
endif()
add_subdirectory("${CLASSIC_SDK_ROOT}" "${CMAKE_CURRENT_BINARY_DIR}/classic-sdk")

if(CLASSIC_SDK_NATIVE)
  message(FATAL_ERROR "Secure Fetch has no live preview: its HTTPS engine runs on the Mac.")
endif()

# The HTTPS engine comes from the MacHTTPS package listed in the document.
classic_sdk_add_application(SecureFetch
  CREATOR [=[SFch]=]
  DOCUMENT "${CMAKE_CURRENT_SOURCE_DIR}/${CODE_BEIGE_DOCUMENT}"
  SOURCES main.cpp)
