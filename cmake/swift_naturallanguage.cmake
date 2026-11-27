# SPDX-License-Identifier: MIT
option(MINE_BUILD_SWIFT_NATURAL_LANGUAGE "Build the real ObjectiveC and NLTokenizer Swift overlays" OFF)
if(MINE_BUILD_SWIFT_NATURAL_LANGUAGE AND NOT MINE_BUILD_SWIFT_FOUNDATION)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_NATURAL_LANGUAGE requires MINE_BUILD_SWIFT_FOUNDATION=ON")
endif()
if(MINE_BUILD_SWIFT_NATURAL_LANGUAGE)
  set(MINE_SWIFT_NL_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftNaturalLanguage.dylib")
  set(MINE_SWIFT_NL_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/NaturalLanguage.swiftmodule")
  add_custom_command(OUTPUT "${MINE_SWIFT_OVERLAYS_BUILD}/NaturalLanguage-record.json"
      "${MINE_SWIFT_NL_RUNTIME}" "${MINE_SWIFT_NL_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" NaturalLanguage
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_OVERLAYS_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}"
    DEPENDS "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftFoundation.dylib"
      "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
      "${MINE_SWIFT_OBJECTIVEC_RUNTIME}" "${MINE_SWIFT_OBJECTIVEC_MODULE}"
      "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_sdk_overlays.py
      third_party/swift-sdk-overlays.lock.json src/frameworks/NaturalLanguage/Swift/NLTokenizer.swift
      sdk/include/module.modulemap sdk/include/NaturalLanguage/NaturalLanguage.h VERBATIM)
  add_custom_target(mine_swift_naturallanguage ALL DEPENDS
    "${MINE_SWIFT_OVERLAYS_BUILD}/NaturalLanguage-record.json"
    "${MINE_SWIFT_NL_RUNTIME}" "${MINE_SWIFT_NL_MODULE}")
  add_dependencies(mine_swift_naturallanguage mine_swift_foundation mine_swift_objectivec)
  install(FILES "${MINE_SWIFT_OVERLAYS_BUILD}/NaturalLanguage-record.json"
    "${MINE_SWIFT_OVERLAYS_BUILD}/NaturalLanguage-commands.json"
    DESTINATION share/mine/upstream/swift-sdk-overlays COMPONENT SwiftRuntime)
endif()
