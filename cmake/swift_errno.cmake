# SPDX-License-Identifier: MIT
set(MINE_SWIFT_ERRNO_BUILD "${CMAKE_BINARY_DIR}/swift-errno")
set(MINE_SWIFT_ERRNO_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_errno.dylib")
set(MINE_SWIFT_ERRNO_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/_errno.swiftmodule")
set(MINE_SWIFT_ERRNO_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-errno.lock.json")
add_custom_command(OUTPUT "${MINE_SWIFT_ERRNO_BUILD}/_errno-record.json"
    "${MINE_SWIFT_ERRNO_RUNTIME}" "${MINE_SWIFT_ERRNO_MODULE}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" _errno
    --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_ERRNO_BUILD}"
    --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
    --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
  DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
    "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_sdk_overlays.py "${MINE_SWIFT_ERRNO_LOCK}"
    src/runtime/swift/Errno.swift sdk/include/module.modulemap
    sdk/include/errno.h sdk/include/mine/system.h VERBATIM)
add_custom_target(mine_swift_errno ALL DEPENDS "${MINE_SWIFT_ERRNO_BUILD}/_errno-record.json"
  "${MINE_SWIFT_ERRNO_RUNTIME}" "${MINE_SWIFT_ERRNO_MODULE}")
add_dependencies(mine_swift_errno mine_swift_runtime)
install(FILES "${MINE_SWIFT_ERRNO_LOCK}" "${MINE_SWIFT_ERRNO_BUILD}/_errno-record.json"
  "${MINE_SWIFT_ERRNO_BUILD}/_errno-commands.json"
  DESTINATION share/mine/upstream/swift-errno COMPONENT SwiftRuntime)
