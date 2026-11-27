//===----------------------------------------------------------------------===//
// This source file is adapted from the SwiftCrypto open source project.
// Copyright (c) 2019 Apple Inc. and the SwiftCrypto project authors.
// Licensed under Apache License v2.0; see Swift-Crypto.txt.
// SPDX-License-Identifier: Apache-2.0
// Mine adaptation: preserve upstream COW/value semantics with typed owned
// Native OpenSSL handles, without exposing Linux/OpenSSL context layouts.
//===----------------------------------------------------------------------===//
import Foundation
@_implementationOnly import _MineCryptoDigest

protocol HashFunctionImplementationDetails: HashFunction where Digest: DigestPrivate {}

struct OpenSSLDigestImpl<H: HashFunctionImplementationDetails> {
    private var context: DigestContext<H>
    init() { self.context = DigestContext() }
    internal mutating func update(data: UnsafeRawBufferPointer) {
        if !isKnownUniquelyReferenced(&self.context) {
            self.context = DigestContext(copying: self.context)
        }
        self.context.update(data: data)
    }
    internal func finalize() -> H.Digest { self.context.finalize() }
}

fileprivate final class DigestContext<H: HashFunctionImplementationDetails> {
    private let handle: UInt64
    init() {
        precondition(H.Digest.byteCount == 32 && H.blockByteCount == 64,
                     "Unsupported digest algorithm")
        var value: UInt64 = 0
        let status = mine_crypto_digest_create(UInt32(MINE_DIGEST_SHA256), &value)
        precondition(status == 0 && value != 0, "Unable to initialize digest state")
        self.handle = value
    }
    init(copying original: DigestContext) {
        var value: UInt64 = 0
        let status = mine_crypto_digest_clone(original.handle, &value)
        precondition(status == 0 && value != 0, "Unable to copy digest state")
        self.handle = value
    }
    func update(data: UnsafeRawBufferPointer) {
        let status = mine_crypto_digest_update(handle, data.baseAddress, data.count)
        precondition(status == 0, "Unable to update digest state")
    }
    func finalize() -> H.Digest {
        return withUnsafeTemporaryAllocation(byteCount: H.Digest.byteCount, alignment: 1) { buffer in
            defer { mine_crypto_digest_zeroize(buffer.baseAddress, buffer.count) }
            var written = 0
            let status = mine_crypto_digest_snapshot(handle, buffer.baseAddress, buffer.count, &written)
            precondition(status == 0 && written == H.Digest.byteCount, "Unable to finalize digest state")
            return H.Digest(bufferPointer: UnsafeRawBufferPointer(buffer))!
        }
    }
    deinit {
        let status = mine_crypto_digest_release(handle)
        assert(status == 0, "Unable to release digest state")
    }
}
