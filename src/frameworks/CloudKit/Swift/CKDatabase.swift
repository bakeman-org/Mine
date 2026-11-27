// SPDX-License-Identifier: MIT
// Mine CloudKit overlay: CKDatabase/CKContainer.configuredWith applies local
// configuration then runs the caller body. Remote CloudKit remains unavailable.

@_exported import CloudKit
import Foundation

extension CKRecordZoneID {
    public convenience init(zoneName: String, ownerName: String) {
        self.init(__zoneName: zoneName, ownerName: ownerName)
    }
}

extension CKRecord {
    public convenience init(recordType: String) {
        self.init(__recordType: recordType)
    }

    public convenience init(recordType: String, recordID: CKRecordID) {
        self.init(__recordType: recordType, recordID: recordID)
    }

    public subscript(key: String) -> (any CKRecordValue)? {
        get { object(forKey: key) as? any CKRecordValue }
        set { setObject(newValue, forKey: key) }
    }
}

extension CKQuery {
    public convenience init(recordType: String, predicate: NSPredicate) {
        self.init(__recordType: recordType, predicate: predicate)
    }
}

extension CKRecordID {
    public convenience init(recordName: String) {
        self.init(__recordName: recordName)
    }

    public convenience init(recordName: String, zoneID: CKRecordZoneID) {
        self.init(__recordName: recordName, zoneID: zoneID)
    }
}

extension CKOperation {
    public var operationID: String { __operationID }
}

extension CKQueryOperation {
    public var desiredKeys: [String]? {
        get { __desiredKeys as? [String] }
        set { __desiredKeys = newValue as NSArray? }
    }

    public var queryResultBlock: ((Result<CKQueryCursor?, Error>) -> Void)? {
        get { nil }
        set {
            if let newValue {
                queryCompletionBlock = { cursor, error in
                    if let error {
                        newValue(.failure(error))
                    } else {
                        newValue(.success(cursor as? CKQueryCursor))
                    }
                }
            } else {
                queryCompletionBlock = nil
            }
        }
    }

    public var recordMatchedBlock: ((CKRecordID, Result<CKRecord, Error>) -> Void)? {
        get { nil }
        set {
            if let newValue {
                recordFetchedBlock = { record in
                    guard let record else { return }
                    newValue(record.recordID, .success(record))
                }
            } else {
                recordFetchedBlock = nil
            }
        }
    }
}

extension CKFetchRecordsOperation {
    public var desiredKeys: [String]? {
        get { __desiredKeys as? [String] }
        set { __desiredKeys = newValue as NSArray? }
    }

    public var fetchRecordsResultBlock: ((Result<Void, Error>) -> Void)? {
        get { nil }
        set {
            if let newValue {
                fetchRecordsCompletionBlock = { _, error in
                    if let error {
                        newValue(.failure(error))
                    } else {
                        newValue(.success(()))
                    }
                }
            } else {
                fetchRecordsCompletionBlock = nil
            }
        }
    }

    public var perRecordResultBlock: ((CKRecordID, Result<CKRecord, Error>) -> Void)? {
        get { nil }
        set {
            if let newValue {
                perRecordCompletionBlock = { record, recordID, error in
                    guard let recordID else { return }
                    if let error {
                        newValue(recordID, .failure(error))
                    } else if let record {
                        newValue(recordID, .success(record))
                    }
                }
            } else {
                perRecordCompletionBlock = nil
            }
        }
    }
}

extension CKDatabase {
    @available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
    public func configuredWith<ReturnType>(
        configuration: CKOperationConfiguration? = nil,
        group: CKOperationGroup? = nil,
        body: (CKDatabase) throws -> ReturnType
    ) rethrows -> ReturnType {
        try body(mineDatabase(with: configuration, group: group))
    }
}

extension CKContainer {
    @available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
    public func configuredWith<ReturnType>(
        configuration: CKOperationConfiguration? = nil,
        group: CKOperationGroup? = nil,
        body: (CKContainer) throws -> ReturnType
    ) rethrows -> ReturnType {
        try body(mineContainer(with: configuration, group: group))
    }
}
