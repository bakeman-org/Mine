# SPDX-License-Identifier: MIT
set(MINE_SWIFT_ACCELERATE_BUILD "${CMAKE_BINARY_DIR}/swift-accelerate")
set(MINE_SWIFT_ACCELERATE_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftAccelerate.dylib")
set(MINE_SWIFT_ACCELERATE_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Accelerate.swiftmodule")
set(MINE_SWIFT_ACCELERATE_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-accelerate.lock.json")
add_custom_command(OUTPUT "${MINE_SWIFT_ACCELERATE_BUILD}/Accelerate-record.json"
    "${MINE_SWIFT_ACCELERATE_RUNTIME}" "${MINE_SWIFT_ACCELERATE_MODULE}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" Accelerate
    --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_ACCELERATE_BUILD}"
    --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
    --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
  DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
    "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_sdk_overlays.py "${MINE_SWIFT_ACCELERATE_LOCK}"
    src/runtime/swift/Accelerate.swift src/runtime/swift/AccelerateBuffer.swift
    sdk/include/module.modulemap sdk/include/Accelerate/Accelerate.h VERBATIM)
add_custom_target(mine_swift_accelerate ALL DEPENDS "${MINE_SWIFT_ACCELERATE_BUILD}/Accelerate-record.json"
  "${MINE_SWIFT_ACCELERATE_RUNTIME}" "${MINE_SWIFT_ACCELERATE_MODULE}")
add_dependencies(mine_swift_accelerate mine_swift_runtime)
install(FILES "${MINE_SWIFT_ACCELERATE_LOCK}" "${MINE_SWIFT_ACCELERATE_BUILD}/Accelerate-record.json"
  "${MINE_SWIFT_ACCELERATE_BUILD}/Accelerate-commands.json"
  DESTINATION share/mine/upstream/swift-accelerate COMPONENT SwiftRuntime)
