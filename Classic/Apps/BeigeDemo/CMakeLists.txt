# BeigeDemo - Loads menus and UI from Code Beige-generated resources
#
# Demonstrates the .beige -> .r -> resource fork pipeline.
# At build time, classicui2rez.swift converts the JSON document
# to Rez source containing MBAR, MENU, CUIw, and CUIv resources.
# The CUIv resources contain the view tree which is loaded at runtime
# by the ClassicUI ResourceView module.

cmake_minimum_required(VERSION 3.13)
project(BeigeDemo C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_VERBOSE_MAKEFILE ON)

set(TOOLS_ROOT ${CMAKE_CURRENT_SOURCE_DIR}/../../Tools)
set(SAMPLES_ROOT ${CMAKE_CURRENT_SOURCE_DIR}/..)
set(CLASSICUI_ROOT ${SAMPLES_ROOT}/ClassicUI)
set(TCA_ROOT ${SAMPLES_ROOT}/ComposableArchitecture)
set(YOGA_ROOT ${SAMPLES_ROOT}/yoga)

# =============================================================================
# Yoga Sources
# =============================================================================

file(GLOB_RECURSE YOGA_SOURCES
    ${YOGA_ROOT}/yoga/*.cpp
)

# =============================================================================
# Convert .beige -> .r at build time
# =============================================================================

set(CLASSICUI_DOC ${CMAKE_CURRENT_SOURCE_DIR}/BeigeDemo.beige)
set(GENERATED_REZ ${CMAKE_CURRENT_BINARY_DIR}/BeigeDemo.r)

add_custom_command(
    OUTPUT ${GENERATED_REZ}
    COMMAND swift ${TOOLS_ROOT}/classicui2rez.swift
            ${CLASSICUI_DOC}
            ${GENERATED_REZ}
    DEPENDS ${CLASSICUI_DOC}
            ${TOOLS_ROOT}/classicui2rez.swift
    COMMENT "Converting BeigeDemo.beige to Rez source"
)

# =============================================================================
# BeigeDemo Application
# =============================================================================

add_application(BeigeDemo
    CREATOR "CDMO"
    main.cpp
    AsyncImage_stub.cpp
    # ClassicUI framework
    ${CLASSICUI_ROOT}/ClassicUI.cpp
    ${CLASSICUI_ROOT}/ClassicApp.cpp
    ${CLASSICUI_ROOT}/RunLoop.cpp
    ${CLASSICUI_ROOT}/View.cpp
    ${CLASSICUI_ROOT}/Text.cpp
    ${CLASSICUI_ROOT}/TextField.cpp
    ${CLASSICUI_ROOT}/TextEditor.cpp
    ${CLASSICUI_ROOT}/Button.cpp
    ${CLASSICUI_ROOT}/Checkbox.cpp
    ${CLASSICUI_ROOT}/Divider.cpp
    ${CLASSICUI_ROOT}/Rectangle.cpp
    ${CLASSICUI_ROOT}/Image.cpp
    ${CLASSICUI_ROOT}/ListView.cpp
    ${CLASSICUI_ROOT}/MenuBar.cpp
    ${CLASSICUI_ROOT}/PopupMenu.cpp
    ${CLASSICUI_ROOT}/ClassicWindow.cpp
    ${CLASSICUI_ROOT}/NavigationSplitView.cpp
    ${CLASSICUI_ROOT}/OutlineView.cpp
    ${CLASSICUI_ROOT}/ScrollView.cpp
    ${CLASSICUI_ROOT}/ResourceView.cpp
    ${CLASSICUI_ROOT}/GAColorRamp.cpp
    ${CLASSICUI_ROOT}/GADrawUtils.cpp
    ${CLASSICUI_ROOT}/DisclosureTriangle.cpp
    ${CLASSICUI_ROOT}/GroupBox.cpp
    ${CLASSICUI_ROOT}/ProgressBar.cpp
    ${CLASSICUI_ROOT}/RadioButton.cpp
    ${CLASSICUI_ROOT}/atomic_compat.c
    # Yoga layout engine
    ${YOGA_SOURCES}
    # Generated Rez resources
    ${GENERATED_REZ}
)

target_include_directories(BeigeDemo PRIVATE
    ${CLASSICUI_ROOT}
    ${TCA_ROOT}
    ${YOGA_ROOT}
)

target_compile_definitions(BeigeDemo PRIVATE
    YG_ENABLE_EVENTS=0
)

target_compile_options(BeigeDemo PRIVATE
    -fexceptions
    -frtti
    -ffunction-sections
    -fdata-sections
    -Wno-error
)

target_link_options(BeigeDemo PRIVATE
    -Wl,-gc-sections
)

# Copy to shared folder after build
add_custom_command(TARGET BeigeDemo_APPL POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy
        ${CMAKE_CURRENT_BINARY_DIR}/BeigeDemo.APPL
        $ENV{HOME}/68kShared/BeigeDemo
    COMMENT "Copying BeigeDemo to shared folder"
)
