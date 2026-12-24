# SPDX-License-Identifier: MIT
cmake_minimum_required(VERSION 3.22)
project(nm-tailscale-preview LANGUAGES CXX)
find_package(ECM REQUIRED NO_MODULE)
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})
include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
find_package(Qt6 REQUIRED COMPONENTS Widgets DBus)
find_package(KF6 REQUIRED COMPONENTS CoreAddons WidgetsAddons NetworkManagerQt)
find_package(PkgConfig REQUIRED)
pkg_check_modules(LIBNM REQUIRED IMPORTED_TARGET libnm)
find_library(PLASMANM_EDITOR_LIB NAMES plasmanm_editor REQUIRED)
file(WRITE ${CMAKE_CURRENT_BINARY_DIR}/compat/plasmanm_editor_export.h
     "#pragma once\n#define PLASMANM_EDITOR_EXPORT __attribute__((visibility(\"default\")))\n")
add_executable(nm-tailscale-preview main.cpp)
target_include_directories(nm-tailscale-preview PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/compat
    ${PLASMA_NM_SOURCE_DIR}/libs/editor ${PLASMA_NM_SOURCE_DIR}/libs/editor/widgets)
target_link_libraries(nm-tailscale-preview ${PLASMANM_EDITOR_LIB} PkgConfig::LIBNM
    KF6::NetworkManagerQt KF6::CoreAddons KF6::WidgetsAddons Qt6::Widgets Qt6::DBus)
