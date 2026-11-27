# SPDX-License-Identifier: MIT
# The existing source nominal CGFloat is part of the original provider ABI.
if(NOT MINE_BUILD_SWIFT_FOUNDATION)
  return()
endif()
set(MINE_SWIFT_COREFOUNDATION_BUILD "${CMAKE_BINARY_DIR}/swift-corefoundation")
set(MINE_SWIFT_COREFOUNDATION_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCoreFoundation.dylib")
set(MINE_SWIFT_COREFOUNDATION_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CoreFoundation.swiftmodule")
set(MINE_SWIFT_COREFOUNDATION_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-corefoundation.lock.json")
add_custom_command(OUTPUT "${MINE_SWIFT_COREFOUNDATION_BUILD}/CoreFoundation-record.json"
    "${MINE_SWIFT_COREFOUNDATION_RUNTIME}" "${MINE_SWIFT_COREFOUNDATION_MODULE}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" CoreFoundation
    --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_COREFOUNDATION_BUILD}"
    --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
    --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
  DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
    "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_sdk_overlays.py "${MINE_SWIFT_COREFOUNDATION_LOCK}"
    src/runtime/swift/CoreFoundation.swift sdk/include/module.modulemap
    sdk/include/CoreFoundation/CoreFoundation.h sdk/include/CoreFoundation/CFBase.h
    "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics" VERBATIM)
add_custom_target(mine_swift_corefoundation ALL DEPENDS "${MINE_SWIFT_COREFOUNDATION_BUILD}/CoreFoundation-record.json"
  "${MINE_SWIFT_COREFOUNDATION_RUNTIME}" "${MINE_SWIFT_COREFOUNDATION_MODULE}")
add_dependencies(mine_swift_corefoundation mine_swift_runtime mine_swift_coregraphics)
install(FILES "${MINE_SWIFT_COREFOUNDATION_LOCK}" "${MINE_SWIFT_COREFOUNDATION_BUILD}/CoreFoundation-record.json"
  "${MINE_SWIFT_COREFOUNDATION_BUILD}/CoreFoundation-commands.json"
  DESTINATION share/mine/upstream/swift-corefoundation COMPONENT SwiftRuntime)
