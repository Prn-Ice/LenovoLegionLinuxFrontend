cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES C CXX)

pkg_check_modules(WAYLAND REQUIRED IMPORTED_TARGET wayland-client)
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)
pkg_check_modules(WAYLAND_PROTOCOLS wayland-protocols)
set(idle_xml "")
if(WAYLAND_PROTOCOLS_FOUND)
  pkg_get_variable(protocols_dir wayland-protocols pkgdatadir)
  if(EXISTS "${protocols_dir}/staging/ext-idle-notify/ext-idle-notify-v1.xml")
    set(idle_xml "${protocols_dir}/staging/ext-idle-notify/ext-idle-notify-v1.xml")
  endif()
endif()
if(NOT idle_xml)
  # Ubuntu 22.04 ships wayland-protocols 1.25, before ext-idle-notify-v1 existed.
  set(idle_xml "${CMAKE_CURRENT_SOURCE_DIR}/protocols/ext-idle-notify-v1.xml")
endif()
add_custom_command(OUTPUT idle-protocol.h idle-protocol.c
  COMMAND ${WAYLAND_SCANNER} client-header ${idle_xml} idle-protocol.h
  COMMAND ${WAYLAND_SCANNER} private-code ${idle_xml} idle-protocol.c
  DEPENDS ${idle_xml} VERBATIM)

# Set the executable name through BINARY_NAME in ../CMakeLists.txt so Flutter
# can find it. Add runner source files to this target.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "control_channel.cc"
  "idle_monitor.cc"
  "window_visibility.cc"
  "${CMAKE_CURRENT_BINARY_DIR}/idle-protocol.h"
  "${CMAKE_CURRENT_BINARY_DIR}/idle-protocol.c"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Use the shared compiler settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Link runner dependencies.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK PkgConfig::WAYLAND)
target_link_libraries(${BINARY_NAME} PRIVATE control_peer trusted_executable)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}")

add_executable(control_channel_test EXCLUDE_FROM_ALL control_channel_test.cc)
apply_standard_settings(control_channel_test)
target_link_libraries(control_channel_test PRIVATE flutter PkgConfig::GTK control_peer trusted_executable)
