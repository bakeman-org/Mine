//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2014 - 2017 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

// Modified for Mine: select actual Data top-level public method, forwarding the
// existing typed NSError decoder through the small explicit public-operation shim.
import _MineFoundationValueShims
extension NSKeyedUnarchiver {
  @nonobjc
  @available(swift, introduced: 4)
  @available(macOS 10.11, iOS 9.0, *)
  public class func unarchiveTopLevelObjectWithData(_ data: Data) throws -> Any? {
    var error: NSError?
    let result = MineUnarchiveTopLevel(self, data._bridgeToObjectiveC(), &error)
    if let error = error, error.code != 4865 { throw error }
    return result
  }

  @nonobjc
  @available(macOS 10.13, iOS 11.0, watchOS 4.0, tvOS 11.0, *)
  public class func unarchivedObject<DecodedObjectType>(
    ofClass cls: DecodedObjectType.Type,
    from data: Data
  ) throws -> DecodedObjectType? where DecodedObjectType : NSObject, DecodedObjectType : NSCoding {
    var error: NSError?
    let result = MineUnarchivedObjectOfClass(self, cls, data._bridgeToObjectiveC(), &error)
    if let error = error { throw error }
    return result as? DecodedObjectType
  }

  @nonobjc
  @available(macOS 10.13, iOS 11.0, watchOS 4.0, tvOS 11.0, *)
  public class func unarchivedObject(ofClasses classes: [AnyClass], from data: Data) throws -> Any? {
    var error: NSError?
    let boxed = NSMutableArray()!
    for cls in classes { boxed.add(cls) }
    let result = MineUnarchivedObjectOfClasses(
      self, NSSet(array: boxed), data._bridgeToObjectiveC(), &error)
    if let error = error { throw error }
    return result
  }

  @nonobjc
  @available(macOS 11.0, iOS 14.0, watchOS 7.0, tvOS 14.0, *)
  public class func unarchivedDictionary(
    keysOfClasses keyClasses: [AnyClass],
    objectsOfClasses objectClasses: [AnyClass],
    from data: Data
  ) throws -> [AnyHashable : Any]? {
    var error: NSError?
    let boxed = NSMutableArray()!
    boxed.add(NSDictionary.self)
    for cls in keyClasses { boxed.add(cls) }
    for cls in objectClasses { boxed.add(cls) }
    let result = MineUnarchivedObjectOfClasses(
      self, NSSet(array: boxed), data._bridgeToObjectiveC(), &error)
    if let error = error { throw error }
    return result as? [AnyHashable : Any]
  }

}

extension NSCoder {
  @nonobjc
  public func decodeObject<DecodedObjectType>(
    of cls: DecodedObjectType.Type,
    forKey key: String
  ) -> DecodedObjectType? where DecodedObjectType : NSObject, DecodedObjectType : NSCoding {
    MineDecodeObjectOfClass(self, cls, key) as? DecodedObjectType
  }

  @nonobjc
  public func decodeObject(of classes: [AnyClass]?, forKey key: String) -> Any? {
    var allowed: NSSet?
    if let classes = classes {
      let boxed = NSMutableArray()!
      for cls in classes { boxed.add(cls) }
      allowed = NSSet(array: boxed)
    }
    return MineDecodeObjectOfClasses(self, allowed, key)
  }
}
