# SPDX-License-Identifier: MIT
option(MINE_BUILD_SWIFT_UNIFORMTYPEIDENTIFIERS "Build the source Swift UTType overlay" OFF)
if(MINE_BUILD_SWIFT_UNIFORMTYPEIDENTIFIERS AND NOT MINE_BUILD_SWIFT_FOUNDATION)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_UNIFORMTYPEIDENTIFIERS requires MINE_BUILD_SWIFT_FOUNDATION=ON")
endif()
if(MINE_BUILD_SWIFT_UNIFORMTYPEIDENTIFIERS)
  set(MINE_SWIFT_UTI_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftUniformTypeIdentifiers.dylib")
  set(MINE_SWIFT_UTI_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/UniformTypeIdentifiers.swiftmodule")
  set(MINE_SWIFT_UTI_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-uniformtypeidentifiers.lock.json")
  add_custom_command(OUTPUT "${MINE_SWIFT_OVERLAYS_BUILD}/UniformTypeIdentifiers-record.json"
      "${MINE_SWIFT_UTI_RUNTIME}" "${MINE_SWIFT_UTI_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" UniformTypeIdentifiers
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_OVERLAYS_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftFoundation.dylib"
      "${MINE_SWIFT_OBJECTIVEC_RUNTIME}" "${MINE_SWIFT_OBJECTIVEC_MODULE}"
      "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_sdk_overlays.py "${MINE_SWIFT_UTI_LOCK}"
      src/frameworks/UniformTypeIdentifiers/Swift/UTType.swift sdk/include/module.modulemap
      sdk/include/UniformTypeIdentifiers/UniformTypeIdentifiers.h VERBATIM)
  add_custom_target(mine_swift_uniformtypeidentifiers ALL DEPENDS
    "${MINE_SWIFT_OVERLAYS_BUILD}/UniformTypeIdentifiers-record.json"
    "${MINE_SWIFT_UTI_RUNTIME}" "${MINE_SWIFT_UTI_MODULE}")
  add_dependencies(mine_swift_uniformtypeidentifiers mine_swift_foundation mine_swift_objectivec)
  install(FILES "${MINE_SWIFT_OVERLAYS_BUILD}/UniformTypeIdentifiers-record.json"
    "${MINE_SWIFT_OVERLAYS_BUILD}/UniformTypeIdentifiers-commands.json" "${MINE_SWIFT_UTI_LOCK}"
    DESTINATION share/mine/upstream/swift-uniformtypeidentifiers COMPONENT SwiftRuntime)
endif()
