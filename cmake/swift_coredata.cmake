# SPDX-License-Identifier: MIT
if(TARGET mine_swift_foundation)
  set(SWIFT_COREDATA_BUILD "${CMAKE_BINARY_DIR}/swift-coredata")
  set(SWIFT_COREDATA_RECORD "${SWIFT_COREDATA_BUILD}/CoreData-record.json")
  set(SWIFT_COREDATA_IMAGE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData")
  set(SWIFT_COREDATA_LEGACY "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCoreData.dylib")
  set(SWIFT_COREDATA_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CoreData.swiftmodule")
  set(SWIFT_COREDATA_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-coredata.lock.json")
  add_custom_command(OUTPUT "${SWIFT_COREDATA_RECORD}" "${SWIFT_COREDATA_IMAGE}"
      "${SWIFT_COREDATA_LEGACY}" "${SWIFT_COREDATA_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" CoreData
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_COREDATA_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_FOUNDATION_RUNTIME}" "${MINE_SWIFT_FOUNDATION_MODULE}"
      "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Combine.framework/Versions/A/Combine"
      "${MINE_SWIFT_BUILD}/resource/macosx/Combine.swiftmodule" "${SWIFT_COREDATA_LOCK}"
      tools/build_swift_sdk_overlays.py sdk/include/module.modulemap sdk/include/CoreData/CoreData.h
      sdk/include/CoreData/MineObservation.h src/frameworks/CoreData/ManagedObjectPublishing.m
      src/frameworks/CoreData/Swift/ManagedObjectPublishing.swift
      src/frameworks/CoreData/Swift/CoreDataConveniences.swift VERBATIM)
  add_custom_target(mine_swift_coredata ALL DEPENDS "${SWIFT_COREDATA_RECORD}"
    "${SWIFT_COREDATA_IMAGE}" "${SWIFT_COREDATA_LEGACY}" "${SWIFT_COREDATA_MODULE}")
  add_dependencies(mine_swift_coredata mine_swift_foundation)
  if(TARGET mine_swift_concurrency)
    add_dependencies(mine_swift_coredata mine_swift_concurrency)
  endif()
  if(TARGET mine_swift_combine)
    add_dependencies(mine_swift_coredata mine_swift_combine)
  elseif(TARGET mine_swift_combine_subset)
    add_dependencies(mine_swift_coredata mine_swift_combine_subset)
  endif()
  install(FILES "${SWIFT_COREDATA_LOCK}" "${SWIFT_COREDATA_RECORD}" "${SWIFT_COREDATA_BUILD}/CoreData-commands.json"
    DESTINATION share/mine/upstream/swift-coredata COMPONENT SwiftRuntime)
endif()
