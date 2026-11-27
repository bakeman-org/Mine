# SPDX-License-Identifier: MIT
# The genuine ObjectiveC overlay defines the BOOL/NSZone import contract used by
# serialized Foundation inlinable bodies and ordinary installed-resource clients.
if(MINE_BUILD_SWIFT_FOUNDATION)
  set(MINE_SWIFT_OVERLAYS_BUILD "${CMAKE_BINARY_DIR}/swift-sdk-overlays")
  set(MINE_SWIFT_OBJECTIVEC_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftObjectiveC.dylib")
  set(MINE_SWIFT_OBJECTIVEC_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/ObjectiveC.swiftmodule")
  add_custom_command(OUTPUT "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
      "${MINE_SWIFT_OBJECTIVEC_RUNTIME}" "${MINE_SWIFT_OBJECTIVEC_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" ObjectiveC
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_OVERLAYS_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      tools/build_swift_sdk_overlays.py third_party/swift-sdk-overlays.lock.json
      src/runtime/swift/ObjectiveC.swift sdk/include/module.modulemap
      sdk/include/ObjectiveC/MineObjectiveCOverlay.h VERBATIM)
  add_custom_target(mine_swift_objectivec ALL DEPENDS
    "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
    "${MINE_SWIFT_OBJECTIVEC_RUNTIME}" "${MINE_SWIFT_OBJECTIVEC_MODULE}")
  add_dependencies(mine_swift_objectivec mine_swift_runtime)

  install(FILES third_party/swift-sdk-overlays.lock.json
    "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
    "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-commands.json"
    DESTINATION share/mine/upstream/swift-sdk-overlays COMPONENT SwiftRuntime)
endif()
