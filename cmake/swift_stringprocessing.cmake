# SPDX-License-Identifier: MIT
if(TARGET mine_swift_runtime)
  set(MINE_SWIFT_STRINGPROCESSING_BUILD "${CMAKE_BINARY_DIR}/swift-stringprocessing")
  set(MINE_SWIFT_REGEX_PARSER "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_RegexParser.dylib")
  set(MINE_SWIFT_STRINGPROCESSING "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_StringProcessing.dylib")
  set(MINE_SWIFT_REGEX_BUILDER "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftRegexBuilder.dylib")
  set(MINE_SWIFT_REGEX_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/_RegexParser.swiftmodule")
  set(MINE_SWIFT_STRINGPROCESSING_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/_StringProcessing.swiftmodule")
  set(MINE_SWIFT_REGEX_BUILDER_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/RegexBuilder.swiftmodule")
  set(MINE_SWIFT_STRINGPROCESSING_OUTPUTS
    "${MINE_SWIFT_STRINGPROCESSING_BUILD}/build-record.json"
    "${MINE_SWIFT_REGEX_PARSER}" "${MINE_SWIFT_STRINGPROCESSING}" "${MINE_SWIFT_REGEX_BUILDER}"
    "${MINE_SWIFT_REGEX_MODULE}" "${MINE_SWIFT_STRINGPROCESSING_MODULE}" "${MINE_SWIFT_REGEX_BUILDER_MODULE}")
  add_custom_command(OUTPUT ${MINE_SWIFT_STRINGPROCESSING_OUTPUTS}
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_stringprocessing.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_STRINGPROCESSING_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      "${MINE_SWIFT_BUILD}/resource/macosx/Swift.swiftmodule"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/libSystem.B.dylib"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/libobjc.A.dylib"
      tools/build_swift_stringprocessing.py tools/build_swift_runtime.py tools/fetch_sources.py tools/guest_versions.py
      third_party/swift-stringprocessing.lock.json third_party/licenses/swift-LICENSE.txt
    VERBATIM)
  add_custom_target(mine_swift_stringprocessing ALL
    DEPENDS ${MINE_SWIFT_STRINGPROCESSING_OUTPUTS})
  add_dependencies(mine_swift_stringprocessing mine_swift_runtime)
  install(FILES third_party/swift-stringprocessing.lock.json
    "${MINE_SWIFT_STRINGPROCESSING_BUILD}/build-record.json"
    "${MINE_SWIFT_STRINGPROCESSING_BUILD}/commands.json"
    DESTINATION share/mine/upstream/swift-stringprocessing COMPONENT SwiftRuntime)
  install(DIRECTORY "${MINE_SWIFT_STRINGPROCESSING_BUILD}/inputs/"
    DESTINATION share/mine/upstream/swift-stringprocessing/source COMPONENT SwiftRuntime)
endif()
