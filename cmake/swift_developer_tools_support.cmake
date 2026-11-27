# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_FOUNDATION)
  set(MINE_DTS_BUILD "${CMAKE_BINARY_DIR}/swift-developer-tools-support")
  set(MINE_DTS_BUNDLE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/DeveloperToolsSupport.framework")
  set(MINE_DTS_IMAGE "${MINE_DTS_BUNDLE}/Versions/A/DeveloperToolsSupport")
  set(MINE_DTS_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/DeveloperToolsSupport.swiftmodule")
  set(MINE_DTS_RECORD "${MINE_DTS_BUILD}/build-record.json")
  set(MINE_DTS_PREVIEW_ARGS)
  set(MINE_DTS_PREVIEW_DEPS)
  if(MINE_BUILD_SWIFTUI OR MINE_BUILD_SWIFT_CONCURRENCY)
    list(APPEND MINE_DTS_PREVIEW_ARGS --previews)
    list(APPEND MINE_DTS_PREVIEW_DEPS
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_Concurrency.dylib"
      "${MINE_SWIFT_BUILD}/resource/macosx/_Concurrency.swiftmodule")
  endif()
  add_custom_command(OUTPUT "${MINE_DTS_RECORD}" "${MINE_DTS_IMAGE}" "${MINE_DTS_MODULE}"
    BYPRODUCTS "${MINE_DTS_BUNDLE}/DeveloperToolsSupport" "${MINE_DTS_BUNDLE}/Versions/Current"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_developer_tools_support.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_DTS_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" ${MINE_DTS_PREVIEW_ARGS}
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      ${MINE_DTS_PREVIEW_DEPS}
      tools/build_swift_developer_tools_support.py tools/build_swift_sdk_overlays.py
      src/frameworks/DeveloperToolsSupport/Swift/Resources.swift
      sdk/include/module.modulemap sdk/include/Foundation/NSBundle.h VERBATIM)
  add_custom_target(mine_swift_developer_tools_support ALL DEPENDS
    "${MINE_DTS_RECORD}" "${MINE_DTS_IMAGE}" "${MINE_DTS_MODULE}")
  add_dependencies(mine_swift_developer_tools_support mine_swift_foundation)
  install(FILES "${MINE_DTS_RECORD}" DESTINATION share/mine/upstream/swift-developer-tools-support COMPONENT SwiftRuntime)
endif()
