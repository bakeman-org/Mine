# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_FOUNDATION)
  set(MINE_SWIFT_OS_BUILD "${CMAKE_BINARY_DIR}/swift-os")
  set(MINE_SWIFT_OS_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftos.dylib")
  set(MINE_SWIFT_OS_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/os.swiftmodule")
  set(MINE_SWIFT_OS_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-os.lock.json")
  set(MINE_SWIFT_OS_RECORD "${MINE_SWIFT_OS_BUILD}/os-record.json")
  add_custom_command(OUTPUT "${MINE_SWIFT_OS_RECORD}" "${MINE_SWIFT_OS_RUNTIME}" "${MINE_SWIFT_OS_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" os
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_OS_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
      "${MINE_SWIFT_OS_LOCK}" "${MINE_GUEST_CLANG}"
      tools/build_swift_sdk_overlays.py
      src/frameworks/os/Swift/os_log.swift src/frameworks/os/Swift/os_signpost.swift
      src/frameworks/os/Swift/OSAllocatedUnfairLock.swift src/frameworks/os/Swift/OSSignposter.swift
      src/frameworks/os/OSBackend.m
      sdk/include/os/log.h sdk/include/os/signpost.h sdk/include/MineOSOverlay.h sdk/include/module.modulemap
      VERBATIM)
  add_custom_target(mine_swift_os ALL DEPENDS
    "${MINE_SWIFT_OS_RECORD}" "${MINE_SWIFT_OS_RUNTIME}" "${MINE_SWIFT_OS_MODULE}")
  add_dependencies(mine_swift_os mine_swift_foundation)
  install(FILES "${MINE_SWIFT_OS_LOCK}" "${MINE_SWIFT_OS_RECORD}" "${MINE_SWIFT_OS_BUILD}/os-commands.json"
    DESTINATION share/mine/upstream/swift-os COMPONENT SwiftRuntime)

  set(swift_oslog_build "${CMAKE_BINARY_DIR}/swift-oslog")
  set(swift_oslog_lock "${CMAKE_SOURCE_DIR}/third_party/swift-oslog.lock.json")
  set(swift_oslog_products "${swift_oslog_build}/OSLog-record.json"
    "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftOSLog.dylib"
    "${MINE_SWIFT_BUILD}/resource/macosx/OSLog.swiftmodule")
  add_custom_command(OUTPUT ${swift_oslog_products}
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" OSLog
      --root "${CMAKE_SOURCE_DIR}" --build "${swift_oslog_build}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" "${swift_oslog_lock}" "${MINE_GUEST_CLANG}"
      tools/build_swift_sdk_overlays.py tools/build_swift_runtime.py tools/guest_versions.py
      src/frameworks/OSLog/Swift/OSLogStore.swift src/frameworks/OSLog/OSLog.m
      sdk/include/OSLog/OSLog.h sdk/include/module.modulemap VERBATIM)
  add_custom_target(mine_swift_oslog ALL DEPENDS ${swift_oslog_products})
  add_dependencies(mine_swift_oslog mine_swift_foundation)
  install(FILES "${swift_oslog_lock}" "${swift_oslog_build}/OSLog-record.json"
    "${swift_oslog_build}/OSLog-commands.json"
    DESTINATION share/mine/upstream/swift-oslog COMPONENT SwiftRuntime)
endif()
