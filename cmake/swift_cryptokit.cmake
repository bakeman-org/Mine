# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_RUNTIME AND MINE_BUILD_SWIFT_FOUNDATION)
  set(MINE_SWIFT_CRYPTOKIT_BUILD "${CMAKE_BINARY_DIR}/swift-cryptokit")
  set(MINE_SWIFT_CRYPTOKIT_RUNTIME "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit")
  set(MINE_SWIFT_CRYPTOKIT_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CryptoKit.swiftmodule")
  file(GLOB MINE_SWIFT_CRYPTOKIT_SOURCES CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/frameworks/CryptoKit/Swift/*.swift")
  add_custom_command(OUTPUT "${MINE_SWIFT_CRYPTOKIT_BUILD}/build-record.json"
      "${MINE_SWIFT_CRYPTOKIT_RUNTIME}" "${MINE_SWIFT_CRYPTOKIT_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_cryptokit.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_CRYPTOKIT_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --linker "${MINE_GUEST_LD}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_BUILD}/resource/macosx/Foundation.swiftmodule"
      "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/libSystem.B.dylib"
      ${MINE_SWIFT_CRYPTOKIT_SOURCES} tools/build_swift_cryptokit.py third_party/swift-cryptokit.lock.json
      third_party/licenses/Swift-Crypto.txt third_party/licenses/OpenSSL.txt
      src/bridge/commoncrypto.cpp src/system/crypto_digest.c sdk/include/mine/crypto_digest.h
      sdk/include/module.modulemap VERBATIM)
  add_custom_target(mine_swift_cryptokit ALL DEPENDS "${MINE_SWIFT_CRYPTOKIT_BUILD}/build-record.json"
    "${MINE_SWIFT_CRYPTOKIT_RUNTIME}" "${MINE_SWIFT_CRYPTOKIT_MODULE}")
  add_dependencies(mine_swift_cryptokit mine_swift_foundation)
  install(FILES third_party/swift-cryptokit.lock.json "${MINE_SWIFT_CRYPTOKIT_BUILD}/build-record.json"
    "${MINE_SWIFT_CRYPTOKIT_BUILD}/commands.json" DESTINATION share/mine/upstream/swift-cryptokit COMPONENT SwiftRuntime)
  install(DIRECTORY src/frameworks/CryptoKit/Swift/ DESTINATION share/mine/upstream/swift-cryptokit/source COMPONENT SwiftRuntime)
  install(FILES src/system/crypto_digest.c sdk/include/mine/crypto_digest.h
    DESTINATION share/mine/upstream/mine/crypto-digest COMPONENT SwiftRuntime)
endif()
