// SPDX-License-Identifier: MIT
import Foundation
import CoreData
@objc(MineSwiftDynamicRecord)
final class SwiftRecord:NSManagedObject {
    @NSManaged var score:Int64
    @NSManaged var weight:Double
    @NSManaged var enabled:Bool
}
@_silgen_name("mine_swift_managed_new")
func makeRecord()->AnyObject
let record=makeRecord() as! SwiftRecord
record.score = -0x4000000000000001
record.weight = 3.125
record.enabled = true
precondition(record.score == -0x4000000000000001)
precondition(record.weight == 3.125 && record.enabled)
record.enabled=false
precondition(!record.enabled)
print("Swift @NSManaged typed Int64/Double/Bool accessors read actual CoreData state")
