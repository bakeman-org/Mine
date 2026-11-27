// SPDX-License-Identifier: MIT
import Foundation
import UUIDProbe
var checks=0
func check(_ b:@autoclosure()->Bool,_ name:String){checks += 1;if !b(){print("FAIL",checks,name);UUIDFail()}}
func bytes(_ value:UUID)->[UInt8]{withUnsafeBytes(of:value.uuid){Array($0)}}
print("case real UUID value and NSUUID operations")
check(MemoryLayout<UUID>.size==16 && MemoryLayout<UUID>.alignment==1 && MemoryLayout<UUID>.stride==16,"resilient UUID owns 16 octets")
let zero=UUID(uuid:(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0))
check(zero.uuidString=="00000000-0000-0000-0000-000000000000","zero value formatting")
let text="00112233-4455-4677-8899-AABBCCDDEEFF"
let parsed=UUID(uuidString:text)!
check(bytes(parsed)==[0,17,34,51,68,85,70,119,136,153,170,187,204,221,238,255],"string parser actual octets")
check(parsed.uuidString==text && parsed.description==text && parsed.debugDescription==text,"canonical uppercase format")
check(UUID(uuidString:text.lowercased())==parsed,"lowercase parser")
for invalid in ["", "00112233-4455-4677-8899-AABBCCDDEEF", "00112233-4455-4677-8899-AABBCCDDEEFF0", "00112233_4455-4677-8899-AABBCCDDEEFF", "G0112233-4455-4677-8899-AABBCCDDEEFF", "🙂112233-4455-4677-8899-AABBCCDDEEFF"]{
 check(UUID(uuidString:invalid)==nil,"malformed UUID rejected")
}
var value=parsed
let copy=value
value=zero
check(copy==parsed && value != copy,"UUID value isolation")
check(Set([parsed,copy,zero]).count==2,"real Hashable witness equality")
check(parsed.hashValue==copy.hashValue,"equal hash value")
let random=UUID(),random2=UUID()
check((bytes(random)[6]&0xf0)==0x40 && (bytes(random)[8]&0xc0)==0x80,"RFC4122 random v4/variant bits")
check(random != random2 && bytes(random).contains{$0 != 0},"real random constructor")
let objc=parsed._bridgeToObjectiveC()
check(objc.uuidString==text,"NSUUID bridge bytes")
check(UUID._unconditionallyBridgeFromObjectiveC(objc)==parsed,"NSUUID roundtrip")
var forced:UUID?
UUID._forceBridgeFromObjectiveC(objc,result:&forced)
check(forced==parsed,"forced bridge")
var conditional:UUID?
check(UUID._conditionallyBridgeFromObjectiveC(objc,result:&conditional) && conditional==parsed,"conditional bridge")
check(AnyHashable(objc)==AnyHashable(parsed),"NSUUID custom AnyHashable value")
weak var weakSource:NSUUID?
@inline(never) func lifetime()->UUID{
 let pool=UUIDPoolPush();defer{UUIDPoolPop(pool)}
 let source=UUIDTracked();weakSource=source
 let converted=UUID._unconditionallyBridgeFromObjectiveC(source)
 check(converted==parsed && UUIDDeallocations()==0,"copy actual subclass bytes")
 return converted
}
let held=lifetime()
check(held==parsed && UUIDDeallocations()==1 && weakSource==nil,"UUID value outlives exactly-once released ObjC source")
check(Array(Mirror(reflecting:parsed).children).isEmpty,"upstream UUID mirror")
print("real UUID checks",checks)
