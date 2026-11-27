// SPDX-License-Identifier: MIT
@_exported import CoreML
import Foundation
import _Concurrency

@available(macOS 12.0, *)
extension MLModel {
    public static func load(
        contentsOf url: URL,
        configuration: MLModelConfiguration = MLModelConfiguration()
    ) async throws -> MLModel {
        try await withCheckedThrowingContinuation { continuation in
            loadContents(of: url._bridgeToObjectiveC(), configuration: configuration) { model, error in
                if let error {
                    continuation.resume(throwing: coreMLSwiftError(error))
                } else if let model {
                    continuation.resume(returning: model)
                } else {
                    continuation.resume(throwing: coreMLSwiftError(NSError(
                        domain: "MLModelErrorDomain", code: 0,
                        userInfo: NSDictionary(object: "The model loader returned no model" as NSString,
                                               forKey: NSLocalizedDescriptionKey as NSString))))
                }
            }
        }
    }
}

@_silgen_name("$s10Foundation22_convertNSErrorToErrorys0E0_pSo0C0CSgF")
private func coreMLSwiftError(_ error: NSError?) -> any Error
