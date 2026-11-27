# SPDX-License-Identifier: MIT
if(TARGET mine_swift_foundation)
  set(SWIFT_CLOUDKIT_BUILD "${CMAKE_BINARY_DIR}/swift-cloudkit")
  set(SWIFT_CLOUDKIT_RECORD "${SWIFT_CLOUDKIT_BUILD}/CloudKit-record.json")
  set(SWIFT_CLOUDKIT_IMAGE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CloudKit.framework/Versions/A/CloudKit")
  set(SWIFT_CLOUDKIT_LEGACY "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCloudKit.dylib")
  set(SWIFT_CLOUDKIT_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CloudKit.swiftmodule")
  set(SWIFT_CLOUDKIT_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-cloudkit.lock.json")
  add_custom_command(OUTPUT "${SWIFT_CLOUDKIT_RECORD}" "${SWIFT_CLOUDKIT_IMAGE}"
      "${SWIFT_CLOUDKIT_LEGACY}" "${SWIFT_CLOUDKIT_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" CloudKit
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_CLOUDKIT_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_FOUNDATION_RUNTIME}" "${MINE_SWIFT_FOUNDATION_MODULE}"
      "${SWIFT_CLOUDKIT_LOCK}" tools/build_swift_sdk_overlays.py sdk/include/module.modulemap
      src/frameworks/CloudKit/Swift/CKDatabase.swift VERBATIM)
  add_custom_target(mine_swift_cloudkit ALL DEPENDS "${SWIFT_CLOUDKIT_RECORD}"
    "${SWIFT_CLOUDKIT_IMAGE}" "${SWIFT_CLOUDKIT_LEGACY}" "${SWIFT_CLOUDKIT_MODULE}")
  add_dependencies(mine_swift_cloudkit mine_swift_foundation)
  install(FILES "${SWIFT_CLOUDKIT_LOCK}" "${SWIFT_CLOUDKIT_RECORD}" "${SWIFT_CLOUDKIT_BUILD}/CloudKit-commands.json"
    DESTINATION share/mine/upstream/swift-cloudkit COMPONENT SwiftRuntime)
endif()
