# SPDX-License-Identifier: MIT
set(MINE_SWIFT_FORCE_LOAD_BUILD "${CMAKE_BINARY_DIR}/swift-force-load")
set(MINE_SWIFT_FORCE_LOAD_STAMP "${MINE_SWIFT_FORCE_LOAD_BUILD}/stamp")
set(MINE_SWIFT_FORCE_LOAD_ARGS)
if(MINE_BUILD_SWIFT_FOUNDATION)
  list(APPEND MINE_SWIFT_FORCE_LOAD_ARGS --source-oslog)
endif()
add_custom_command(OUTPUT "${MINE_SWIFT_FORCE_LOAD_STAMP}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_force_load.py"
    --build "${MINE_SWIFT_FORCE_LOAD_BUILD}"
    --runtime "${CMAKE_BINARY_DIR}/runtime"
    --clang "${MINE_GUEST_CLANG}"
    --linker "${MINE_GUEST_LD}"
    ${MINE_SWIFT_FORCE_LOAD_ARGS}
  COMMAND "${CMAKE_COMMAND}" -E touch "${MINE_SWIFT_FORCE_LOAD_STAMP}"
  DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_force_load.py
    "${CMAKE_BINARY_DIR}/runtime/usr/lib/libSystem.B.dylib"
  VERBATIM)
add_custom_target(mine_swift_force_load ALL DEPENDS "${MINE_SWIFT_FORCE_LOAD_STAMP}")
add_dependencies(mine_swift_force_load mine_guest)
