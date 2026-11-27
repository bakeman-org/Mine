// SPDX-License-Identifier: MIT
import Foundation
import BridgeProbe
var checks=0
func check(_ b:@autoclosure()->Bool,_ name:String){checks += 1;if !b(){print("FAIL",checks,name);BridgeFail()}}
print("case real NSError/Error descriptions and ownership")
let cocoa=BridgeNSError()
let converted:Error=_convertNSErrorToError(cocoa)
check(converted.localizedDescription=="real 中🙂 failure","original Error.localizedDescription bridge")
check(_convertErrorToNSError(converted)===cocoa,"NSError identity retained")
let roundtrip=_convertErrorToNSError(converted)
check(roundtrip.domain=="MineErrorDomain" && roundtrip.code==41,"NSError domain/code")
enum PlainFailure:Error{case broken}
let native:Error=PlainFailure.broken
let ns=_convertErrorToNSError(native)
check(ns.domain == String(reflecting: PlainFailure.self),"native Swift enum real NSError domain")
check(native.localizedDescription == ns.domain + " error " + String(ns.code),"native error description uses actual properties")
check((_convertNSErrorToError(ns) as? PlainFailure) == .broken,"native Swift error roundtrip")
let absent=_convertNSErrorToError(nil)
check(!absent.localizedDescription.isEmpty,"nil ObjC error actual generic error description")
var released=0
final class Payload{deinit{released += 1}}
struct PayloadFailure:Error{let payload:Payload}
weak var weakPayload:Payload?
@inline(never) func lifetime(){
 let pool=BridgePoolPush();defer{BridgePoolPop(pool)}
 do {
  let payload=Payload();weakPayload=payload
  var error:Error?=PayloadFailure(payload:payload)
  var object:NSError?=_convertErrorToNSError(error!)
  error=nil
  check(object!.domain == String(reflecting: PayloadFailure.self) && weakPayload != nil,"native NSError box holds Swift value")
  object=nil
 }
}
lifetime()
check(released==1 && weakPayload==nil,"native error destroys contained value once")
print("case real CFError nominal, toll-free identity, copies and lifetime")
check(BridgeErrorLayoutValid()==1,"shared NSError/SwiftError LP64 layout")
let cf:CFError=cocoa as CFError
check(BridgeCFErrorFamily(cf)==1 && (cf as NSError)===cocoa,"one actual NSError family and toll-free identity")
let cfError:Error=cf
check(cfError.localizedDescription==converted.localizedDescription && cfError._domain=="MineErrorDomain" && cfError._code==41,"CFError protocol witnesses expose actual properties")
check(cfError._getEmbeddedNSError()===cocoa,"embedded CFError preserves object")
let domain="错误域 中🙂"._bridgeToObjectiveC()
let cfDomain=unsafeBitCast(domain,to:CFString.self)
let created=CFErrorCreate(nil,cfDomain,-123,nil)!
check(CFErrorGetCode(created) == -123 && (created as NSError).domain=="错误域 中🙂","real CFErrorCreate value")
check(BridgeCFErrorFamily(created)==1 && CFErrorCopyFailureReason(created)==nil && CFErrorCopyRecoverySuggestion(created)==nil,"new CF errors use actual family and absent optional metadata")
check(CFErrorCreate(kCFAllocatorNull,cfDomain,1,nil)==nil,"unsupported null allocator does not report creation success")
let madeError:Error=created
check(madeError.localizedDescription=="错误域 中🙂 error -123","CF created error actual fallback")
let description=unsafeBitCast(CFErrorCopyDescription(created),to:NSString.self)
check(String._unconditionallyBridgeFromObjectiveC(description)==madeError.localizedDescription,"CF CopyDescription calls real description")
let override=BridgeOverrideNSError(),overCF=override as CFError
check((override as Error).localizedDescription=="overridden description","NSError subclass getter semantics")
check(CFErrorGetCode(overCF) == -71 && String._unconditionallyBridgeFromObjectiveC(unsafeBitCast(CFErrorGetDomain(overCF),to:NSString.self))=="OverrideDomain","CF getters honor actual subclass overrides")
check(String._unconditionallyBridgeFromObjectiveC(unsafeBitCast(CFErrorCopyFailureReason(overCF)!,to:NSString.self))=="overridden reason","CF optional copy failure reason")
check(String._unconditionallyBridgeFromObjectiveC(unsafeBitCast(CFErrorCopyRecoverySuggestion(overCF)!,to:NSString.self))=="try again","CF optional copy recovery suggestion")
let mutableCF=BridgeMutableCFError()
check((mutableCF as NSError).domain=="original domain" && (mutableCF as Error).localizedDescription=="original description","CFErrorCreate snapshots mutable domain and info dictionary")
@inline(never) func throwError(_ e:Error)throws{throw e}
do {try throwError(cfError);BridgeFail()}catch{check((error as NSError)===cocoa && error.localizedDescription=="real 中🙂 failure","thrown CF/NSError retains identity and properties")}
weak var weakInfo:NSObject?
@inline(never) func cfLifetime(){
    let pool=BridgePoolPush();defer{BridgePoolPop(pool)}
    var owner:CFError?=BridgeTrackedCFError()
    var copy:CFDictionary?=CFErrorCopyUserInfo(owner!)
    weakInfo=BridgeInfoPayload(BridgePayloadInfo(copy!))
    owner=nil
    check(BridgeErrorObjectsFreed()==0 && BridgeInfoPayload(BridgePayloadInfo(copy!))===weakInfo,"CopyUserInfo owns real payload after error release")
    copy=nil
}
cfLifetime()
check(BridgeErrorObjectsFreed()==1 && weakInfo==nil,"CF Copy object and contained payload released once")
print("real combined Error checks",checks)
