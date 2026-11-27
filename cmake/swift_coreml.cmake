# SPDX-License-Identifier: MIT
if(TARGET mine_swift_foundation AND TARGET mine_swift_concurrency)
  set(SWIFT_COREML_BUILD "${CMAKE_BINARY_DIR}/swift-coreml")
  set(SWIFT_COREML_RECORD "${SWIFT_COREML_BUILD}/CoreML-record.json")
  set(SWIFT_COREML_IMAGE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CoreML.framework/Versions/A/CoreML")
  set(SWIFT_COREML_LEGACY "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCoreML.dylib")
  set(SWIFT_COREML_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CoreML.swiftmodule")
  set(SWIFT_COREML_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-coreml.lock.json")
  add_custom_command(OUTPUT "${SWIFT_COREML_RECORD}" "${SWIFT_COREML_IMAGE}"
      "${SWIFT_COREML_LEGACY}" "${SWIFT_COREML_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" CoreML
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_COREML_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_FOUNDATION_RUNTIME}" "${MINE_SWIFT_FOUNDATION_MODULE}"
      "${CMAKE_BINARY_DIR}/swift-concurrency/build-record.json" "${SWIFT_COREML_LOCK}"
      tools/build_swift_sdk_overlays.py sdk/include/module.modulemap sdk/include/CoreML/CoreML.h
      src/frameworks/CoreML/Swift/ModelLoading.swift VERBATIM)
  add_custom_target(mine_swift_coreml ALL DEPENDS "${SWIFT_COREML_RECORD}"
    "${SWIFT_COREML_IMAGE}" "${SWIFT_COREML_LEGACY}" "${SWIFT_COREML_MODULE}")
  add_dependencies(mine_swift_coreml mine_swift_foundation mine_swift_concurrency)
  install(FILES "${SWIFT_COREML_LOCK}" "${SWIFT_COREML_RECORD}" "${SWIFT_COREML_BUILD}/CoreML-commands.json"
    DESTINATION share/mine/upstream/swift-coreml COMPONENT SwiftRuntime)
endif()
