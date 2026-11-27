# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_FOUNDATION)
  set(SWIFT_APPLEARCHIVE_BUILD "${CMAKE_BINARY_DIR}/swift-applearchive")
  set(SWIFT_APPLEARCHIVE_RECORD "${SWIFT_APPLEARCHIVE_BUILD}/build-record.json")
  set(SWIFT_APPLEARCHIVE_IMAGES
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftSystem.dylib"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftAppleArchive.dylib")
  set(SWIFT_APPLEARCHIVE_MODULES
      "${MINE_SWIFT_BUILD}/resource/macosx/System.swiftmodule"
      "${MINE_SWIFT_BUILD}/resource/macosx/AppleArchive.swiftmodule")
  file(GLOB_RECURSE SWIFT_APPLEARCHIVE_SOURCES CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/libraries/System/*.swift"
      "${CMAKE_SOURCE_DIR}/src/libraries/AppleArchive/*.swift")
  add_custom_command(OUTPUT "${SWIFT_APPLEARCHIVE_RECORD}" ${SWIFT_APPLEARCHIVE_IMAGES} ${SWIFT_APPLEARCHIVE_MODULES}
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_applearchive.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_APPLEARCHIVE_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_RUNTIME}"
      tools/build_swift_applearchive.py third_party/swift-applearchive.lock.json
      src/libraries/System/LICENSE.txt ${SWIFT_APPLEARCHIVE_SOURCES}
      sdk/include/module.modulemap sdk/include/MineSystemShims.h sdk/include/MineArchiveShims.h
      sdk/include/errno.h sdk/include/fcntl.h sdk/include/unistd.h VERBATIM)
  add_custom_target(mine_swift_applearchive ALL DEPENDS "${SWIFT_APPLEARCHIVE_RECORD}"
      ${SWIFT_APPLEARCHIVE_IMAGES} ${SWIFT_APPLEARCHIVE_MODULES})
  add_dependencies(mine_swift_applearchive mine_swift_foundation mine_swift_darwin)
  install(FILES "${SWIFT_APPLEARCHIVE_RECORD}" "${SWIFT_APPLEARCHIVE_BUILD}/commands.json"
      third_party/swift-applearchive.lock.json DESTINATION share/mine/upstream/swift-applearchive COMPONENT SwiftRuntime)
  install(FILES src/libraries/System/LICENSE.txt DESTINATION share/licenses/mine/swift-system COMPONENT SwiftRuntime)
endif()
