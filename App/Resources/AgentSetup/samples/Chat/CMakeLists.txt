cmake_minimum_required(VERSION 3.20)
project(Chat LANGUAGES C CXX)
set(CODE_BEIGE_DOCUMENT [=[Chat.beige]=])

set(CLASSIC_SDK_ROOT "" CACHE PATH "Managed SDK or local SDK checkout")
option(CLASSIC_SDK_NATIVE "Build the macOS live preview" OFF)
option(CLASSIC_SDK_MULTIVERSAL "Use open Toolbox interfaces" ON)
if(NOT EXISTS "${CLASSIC_SDK_ROOT}/cmake/ClassicApplications.cmake")
  message(FATAL_ERROR "Set CLASSIC_SDK_ROOT to your Classic SDK checkout or installation")
endif()
add_subdirectory("${CLASSIC_SDK_ROOT}" "${CMAKE_CURRENT_BINARY_DIR}/classic-sdk")

# GraphQL codegen writes Generated/*.generated.cpp. Only an app that uses
# them links the GraphQL client and networking: Open Transport can hang
# apps that link it without using it.
file(GLOB CODE_BEIGE_GRAPHQL_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/Generated/*.generated.cpp")
if(CODE_BEIGE_GRAPHQL_SOURCES AND NOT TARGET ClassicSDK::GraphQL)
  message(FATAL_ERROR "This app uses GraphQL, which needs the networking-enabled SDK. Rerun Workspace Setup to update it.")
endif()

if(CLASSIC_SDK_NATIVE)
  classic_sdk_add_preview(classicpreview
    SOURCES preview_main.cpp Generated/ResourceData.cpp ${CODE_BEIGE_GRAPHQL_SOURCES})
  if(CODE_BEIGE_GRAPHQL_SOURCES)
    target_link_libraries(classicpreview PRIVATE ClassicSDK::GraphQL)
    target_include_directories(classicpreview PRIVATE Generated)
  endif()
else()
  classic_sdk_add_application(Chat
    CREATOR [=[CHAT]=]
    DOCUMENT "${CMAKE_CURRENT_SOURCE_DIR}/${CODE_BEIGE_DOCUMENT}"
    SOURCES main.cpp ChatClient.cpp DirectChatClient.cpp ${CODE_BEIGE_GRAPHQL_SOURCES})
  if(CODE_BEIGE_GRAPHQL_SOURCES)
    target_link_libraries(Chat PRIVATE ClassicSDK::GraphQL ClassicSDK::Networking)
    target_include_directories(Chat PRIVATE Generated)
  endif()
endif()
