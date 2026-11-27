// SPDX-License-Identifier: MIT
import Foundation
import BridgeProbe
var checks=0
func check(_ b:@autoclosure()->Bool,_ name:String){checks += 1;if !b(){print("FAIL",checks,name);BridgeFail()}}
print("case shared native/deferred/Cocoa Array storage")
let input=["first","中🙂",""]
let cocoa=input._bridgeToObjectiveC()
check(cocoa.count==3 && BridgeKind(cocoa,1)==1,"native value array yields actual NSString elements")
check([String]._unconditionallyBridgeFromObjectiveC(cocoa)==input,"adopt native deferred storage")
var original=input
let snapshot=original._bridgeToObjectiveC()
original[0]="changed"
check([String]._unconditionallyBridgeFromObjectiveC(snapshot)==input,"native array COW after bridge")
let mutable=BridgeStrings()
let foreign=[String]._unconditionallyBridgeFromObjectiveC(mutable)
check(foreign==input,"Cocoa strings bridge per element")
BridgeMutate(mutable)
check(foreign==input && mutable.count==1,"mutable Cocoa array snapshot")
var conditional:[String]?
check([String]._conditionallyBridgeFromObjectiveC(BridgeStrings(),result:&conditional) && conditional==input,"conditional full array bridge")
var rejected:[NSData]?
check(![NSData]._conditionallyBridgeFromObjectiveC(BridgeStrings(),result:&rejected) && rejected==nil,"mismatched element rejects whole bridge")
var forced:[String]?
[String]._forceBridgeFromObjectiveC(BridgeStrings(),result:&forced)
check(forced==input,"forced bridge contents")
check([String]._unconditionallyBridgeFromObjectiveC(nil).isEmpty,"nil Cocoa array historically empty")
let object:NSString="object"._bridgeToObjectiveC()
let objects=[object,object]
let objectCocoa=objects._bridgeToObjectiveC()
let adopted=[NSString]._unconditionallyBridgeFromObjectiveC(objectCocoa)
check(adopted.count==2 && adopted[0]===object && adopted[1]===object,"verbatim object identity and native storage adoption")
let values:[Data]=[Data([1,2,3]),Data()]
let dataCocoa=values._bridgeToObjectiveC()
check(BridgeKind(dataCocoa,0)==2 && [Data]._unconditionallyBridgeFromObjectiveC(dataCocoa)==values,"real Data element bridge")
let urls=[URL(string:"https://example.test/%E4%B8%AD")!]
let urlCocoa=urls._bridgeToObjectiveC()
check(BridgeKind(urlCocoa,0)==3 && [URL]._unconditionallyBridgeFromObjectiveC(urlCocoa)==urls,"real URL element bridge")
let uuids=[UUID()]
let uuidCocoa=uuids._bridgeToObjectiveC()
check(BridgeKind(uuidCocoa,0)==4 && [UUID]._unconditionallyBridgeFromObjectiveC(uuidCocoa)==uuids,"real UUID element bridge")
check(AnyHashable(cocoa)==AnyHashable(input),"NSArray AnyHashable uses Swift element semantics")
weak var weakElement:NSObject?
@inline(never) func lifetime(){
 let pool=BridgePoolPush();defer{BridgePoolPop(pool)}
 let mutable=BridgeTrackedArray()
 var converted:[NSObject]?=[NSObject]._unconditionallyBridgeFromObjectiveC(mutable)
 weakElement=converted![0]
 BridgeMutate(mutable)
 check(converted!.count==2 && weakElement != nil && BridgeDeallocations()==0,"foreign object elements held by copied array")
 converted=nil
}
lifetime()
check(weakElement==nil && BridgeDeallocations()==2,"foreign array elements released exactly once")
print("real Array bridge checks",checks)
