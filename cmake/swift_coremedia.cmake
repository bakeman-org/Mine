# SPDX-License-Identifier: MIT
option(MINE_BUILD_SWIFT_COREMEDIA "Build genuine source CMTime/CMTimeRange Swift overlay" OFF)
if(MINE_BUILD_SWIFT_COREMEDIA AND NOT MINE_BUILD_SWIFT_RUNTIME)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_COREMEDIA requires MINE_BUILD_SWIFT_RUNTIME=ON")
endif()
if(MINE_BUILD_SWIFT_COREMEDIA)
  set(MINE_SWIFT_COREMEDIA_BUILD "${CMAKE_BINARY_DIR}/swift-coremedia")
  set(MINE_SWIFT_COREMEDIA_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCoreMedia.dylib")
  set(MINE_SWIFT_COREMEDIA_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CoreMedia.swiftmodule")
  add_custom_command(OUTPUT "${MINE_SWIFT_COREMEDIA_BUILD}/CoreMedia-record.json"
      "${MINE_SWIFT_COREMEDIA_RUNTIME}" "${MINE_SWIFT_COREMEDIA_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_coremedia.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_COREMEDIA_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_RUNTIME}" tools/build_swift_coremedia.py third_party/swift-coremedia.lock.json
      src/frameworks/CoreMedia/Swift/CMTime.swift src/frameworks/CoreMedia/Swift/CMTimeRange.swift
      sdk/include/CoreMedia/CMBaseObject.h src/frameworks/CoreMedia/BaseObject.m src/frameworks/CoreMedia/SampleDescriptions.m sdk/include/CoreMedia/CMFormatDescriptionBridge.h
      src/frameworks/CoreMedia/MediaPlugins.h src/frameworks/CoreMedia/MediaPlugins.m
      sdk/include/CoreMedia/CMBlockBuffer.h src/frameworks/CoreMedia/BlockBuffer.m
      sdk/include/CoreMedia/CMTag.h src/frameworks/CoreMedia/Tags.m src/frameworks/CoreMedia/VideoTags.m
      sdk/include/CoreMedia/CMTaggedBufferGroup.h src/frameworks/CoreMedia/TaggedBuffers.m
      sdk/include/CoreMedia/CMSimpleQueue.h src/frameworks/CoreMedia/SimpleQueue.m
      src/frameworks/CoreMedia/MemoryPool.m src/frameworks/CoreMedia/VideoParameterSets.m
      src/frameworks/CoreMedia/Clock.m src/frameworks/CoreMedia/Media.m src/frameworks/CoreMedia/Time.m
      sdk/include/CoreMedia/CoreMedia.h sdk/include/module.modulemap VERBATIM)
  add_custom_target(mine_swift_coremedia ALL DEPENDS
    "${MINE_SWIFT_COREMEDIA_BUILD}/CoreMedia-record.json"
    "${MINE_SWIFT_COREMEDIA_RUNTIME}" "${MINE_SWIFT_COREMEDIA_MODULE}")
  add_dependencies(mine_swift_coremedia mine_swift_runtime mine_guest)
  install(FILES "${MINE_SWIFT_COREMEDIA_BUILD}/CoreMedia-record.json"
    "${MINE_SWIFT_COREMEDIA_BUILD}/CoreMedia-commands.json" third_party/swift-coremedia.lock.json
    DESTINATION share/mine/upstream/swift-coremedia COMPONENT SwiftRuntime)
endif()
