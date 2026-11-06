# ClassicUI - SwiftUI-inspired declarative UI framework for Classic Mac OS
#
# This builds:
#   1. classicui - Static library that can be linked by other apps
#   2. ClassicUIDemo - Sample application demonstrating the framework
#
# To use ClassicUI in your own project:
#   add_subdirectory(path/to/ClassicUI)
#   target_link_libraries(YourApp classicui)
#
# To build standalone:
#   mkdir build && cd build
#   cmake .. -DCMAKE_TOOLCHAIN_FILE=path/to/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake
#   make

cmake_minimum_required(VERSION 3.13)
project(ClassicUI C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_VERBOSE_MAKEFILE ON)

# Path to yoga library (sibling directory)
set(YOGA_ROOT ${CMAKE_CURRENT_SOURCE_DIR}/../yoga)

# ============================================================================
# yogacore - Yoga flexbox layout library
# ============================================================================

file(GLOB_RECURSE YOGA_SOURCES
    ${YOGA_ROOT}/yoga/*.cpp
)

add_library(yogacore STATIC ${YOGA_SOURCES})

target_include_directories(yogacore
    PUBLIC ${YOGA_ROOT}
)

target_compile_options(yogacore PRIVATE
    -fexceptions
    -frtti
    -ffunction-sections
    -fdata-sections
    -Wno-error
)

target_compile_definitions(yogacore PRIVATE
    YG_ENABLE_EVENTS=0
)

# ============================================================================
# atomic_compat - Atomic stubs for Classic Mac OS (must be linked last)
# ============================================================================

add_library(atomic_compat STATIC
    atomic_compat.c
)

# ============================================================================
# classicui - The declarative UI framework library
# ============================================================================

add_library(classicui STATIC
    ClassicUI.cpp
    GAColorRamp.cpp
    GADrawUtils.cpp
    DisclosureTriangle.cpp
)

target_include_directories(classicui
    PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}
    PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/../ComposableArchitecture
    PUBLIC ${YOGA_ROOT}
)

target_link_libraries(classicui
    PUBLIC yogacore
    PUBLIC atomic_compat
)

target_compile_options(classicui PRIVATE
    -fexceptions
    -frtti
    -ffunction-sections
    -fdata-sections
)

# ============================================================================
# ClassicUIDemo - Sample application
# ============================================================================

add_application(ClassicUIDemo
    main.cpp
)

# Link order matters: classicui first, then yogacore, then atomic_compat last
target_link_libraries(ClassicUIDemo classicui yogacore atomic_compat)

# Enable garbage collection of unused sections to reduce binary size
set_target_properties(ClassicUIDemo PROPERTIES
    COMPILE_OPTIONS "-ffunction-sections;-fdata-sections"
    LINK_FLAGS "-Wl,-gc-sections"
)
