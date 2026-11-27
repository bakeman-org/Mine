# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_FOUNDATION)
  set(SWIFT_SCENEKIT_IMAGE "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftSceneKit.dylib")
  set(SWIFT_SCENEKIT_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/SceneKit.swiftmodule")
  set(SWIFT_SCENEKIT_BUILD "${CMAKE_BINARY_DIR}/swift-scenekit")
  set(SWIFT_SCENEKIT_RECORD "${SWIFT_SCENEKIT_BUILD}/SceneKit-record.json")
  add_custom_command(OUTPUT "${SWIFT_SCENEKIT_RECORD}" "${SWIFT_SCENEKIT_IMAGE}" "${SWIFT_SCENEKIT_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" SceneKit
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_SCENEKIT_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/SceneKit.framework/Versions/A/SceneKit"
      tools/build_swift_sdk_overlays.py third_party/swift-scenekit.lock.json
      third_party/licenses/Swift-SceneKit.txt src/frameworks/SceneKit/Swift/Vectors.swift
      sdk/include/module.modulemap sdk/include/SceneKit/SceneKit.h VERBATIM)
  add_custom_target(mine_swift_scenekit ALL DEPENDS
      "${SWIFT_SCENEKIT_RECORD}" "${SWIFT_SCENEKIT_IMAGE}" "${SWIFT_SCENEKIT_MODULE}")
  add_dependencies(mine_swift_scenekit mine_swift_foundation)
  install(FILES "${SWIFT_SCENEKIT_RECORD}" "${SWIFT_SCENEKIT_BUILD}/SceneKit-commands.json"
      third_party/swift-scenekit.lock.json DESTINATION share/mine/upstream/swift-scenekit COMPONENT SwiftRuntime)
endif()
