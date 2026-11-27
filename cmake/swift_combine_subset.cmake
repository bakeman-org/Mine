# SPDX-License-Identifier: MIT
# Small guest Combine used when the optional OpenCombine archive build is off.
if(MINE_BUILD_SWIFT_RUNTIME AND NOT MINE_BUILD_SWIFT_COMBINE)
  set(MINE_SWIFT_COMBINE_SUBSET_BUILD "${CMAKE_BINARY_DIR}/swift-combine-subset")
  set(MINE_SWIFT_COMBINE_SUBSET_IMAGE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Combine.framework/Versions/A/Combine")
  set(MINE_SWIFT_COMBINE_SUBSET_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Combine.swiftmodule")
  set(MINE_SWIFT_COMBINE_SUBSET_RECORD "${MINE_SWIFT_COMBINE_SUBSET_BUILD}/Combine-subset-record.json")
  add_custom_command(OUTPUT "${MINE_SWIFT_COMBINE_SUBSET_RECORD}" "${MINE_SWIFT_COMBINE_SUBSET_IMAGE}" "${MINE_SWIFT_COMBINE_SUBSET_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_combine_subset.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_COMBINE_SUBSET_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}"
      --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      tools/build_swift_combine_subset.py tools/build_swift_runtime.py
      src/frameworks/Combine/Combine.swift src/frameworks/Combine/CombineQueue.c
      sdk/include/Combine/CombineQueue.h "${MINE_GUEST_CLANG}" "${MINE_GUEST_LD}" VERBATIM)
  add_custom_target(mine_swift_combine_subset ALL DEPENDS
    "${MINE_SWIFT_COMBINE_SUBSET_RECORD}" "${MINE_SWIFT_COMBINE_SUBSET_IMAGE}" "${MINE_SWIFT_COMBINE_SUBSET_MODULE}")
  add_dependencies(mine_swift_combine_subset mine_swift_runtime)
  install(FILES "${MINE_SWIFT_COMBINE_SUBSET_RECORD}" "${MINE_SWIFT_COMBINE_SUBSET_BUILD}/commands.json"
    DESTINATION share/mine/upstream/combine-subset COMPONENT SwiftRuntime)
endif()
