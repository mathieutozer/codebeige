cmake_minimum_required(VERSION 3.20)
project(StarWars LANGUAGES C CXX)
set(CLASSIC_SDK_ROOT "" CACHE PATH "Classic SDK installation or developer checkout")
option(CLASSIC_SDK_NATIVE "Build the macOS live preview" OFF)
option(CLASSIC_SDK_MULTIVERSAL "Use open Toolbox interfaces" ON)
add_subdirectory("${CLASSIC_SDK_ROOT}" "${CMAKE_CURRENT_BINARY_DIR}/classic-sdk")
if(NOT TARGET ClassicSDK::GraphQL)
  message(FATAL_ERROR "This sample needs the networking-enabled SDK shipped with Code Beige. Rerun Workspace Setup to update it.")
endif()
# Code Beige's GraphQL code generator writes the Film fragment and the AllFilms
# operation to Generated/; the app sends AllFilms through the SDK's client.
file(GLOB STARWARS_GRAPHQL_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/Generated/*.generated.cpp")
if(CLASSIC_SDK_NATIVE)
  classic_sdk_add_preview(classicpreview SOURCES main.cpp Generated/ResourceData.cpp ${STARWARS_GRAPHQL_SOURCES})
  target_link_libraries(classicpreview PRIVATE ClassicSDK::AsyncGraphQL)
  target_include_directories(classicpreview PRIVATE Generated)
else()
  classic_sdk_add_application(StarWars CREATOR "SWAR"
    DOCUMENT "${CMAKE_CURRENT_SOURCE_DIR}/Star Wars.beige"
    SOURCES main.cpp ${STARWARS_GRAPHQL_SOURCES})
  target_link_libraries(StarWars PRIVATE ClassicSDK::AsyncGraphQL)
  target_include_directories(StarWars PRIVATE Generated)
endif()
