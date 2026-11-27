// SPDX-License-Identifier: MIT
import Foundation
import OwnerProbe
var checks=0
func check(_ b:@autoclosure()->Bool,_ name:String){checks += 1;if !b(){print("FAIL",checks,name);OwnerFail()}}
func bytes(_ d:Data?)->[UInt8]? {d.map{Array($0)}}
print("case String/Data Unicode and real Encoding")
check(MemoryLayout<String.Encoding>.size==8 && MemoryLayout<String.Encoding>.alignment==8,"Encoding one unsigned word")
check(String.Encoding(rawValue:4) == .utf8 && String.Encoding.utf16.rawValue==10,"original Encoding nominal raw value")
check(Set([String.Encoding.utf8,.utf8,.ascii]).count==2,"Encoding Hashable witness")
let text="A\u{0}e\u{301}中🙂"
let encoded=text.data(using:.utf8)!
check(Array(encoded)==[65,0,101,204,129,228,184,173,240,159,153,130],"UTF8 exact byte sequence including NUL")
check(String(data:encoded,encoding:.utf8)==text,"UTF8 scalar/grapheme roundtrip")
check(String(data:Data(),encoding:.utf8)=="","empty UTF8")
for input:[UInt8] in [[0xc0,0xaf],[0xe2,0x82],[0xf4,0x90,0x80,0x80],[0x80]]{
 check(String(data:Data(input),encoding:.utf8)==nil,"malformed UTF8 rejected")
}
let sub="prefix 中🙂 tail".dropFirst(7).dropLast(5)
check(String(data:sub.data(using:.utf8)!,encoding:.utf8)==String(sub),"Substring uses actual content")
check(bytes("ASCII\u{0}".data(using:.ascii))==[65,83,67,73,73,0],"ASCII NUL length preserved")
check("é中🙂".data(using:.ascii)==nil,"strict ASCII encode rejects loss")
check(bytes("é中🙂".data(using:.ascii,allowLossyConversion:true))==[63,63,63],"lossy ASCII one replacement per scalar")
check(String(data:Data([128]),encoding:.ascii)==nil,"strict ASCII decode")
check(bytes("éÿ".data(using:.isoLatin1))==[233,255],"Latin1 byte encoding")
check(String(data:Data([233,255,0]),encoding:.isoLatin1)=="éÿ\u{0}","Latin1 decode")
check("中".data(using:.isoLatin1)==nil,"strict Latin1 failure")
check(bytes("中".data(using:.isoLatin1,allowLossyConversion:true))==[63],"lossy Latin1")
check(bytes("A🙂".data(using:.utf16LittleEndian))==[65,0,61,216,66,222],"UTF16 LE surrogate pair")
check(bytes("A🙂".data(using:.utf16BigEndian))==[0,65,216,61,222,66],"UTF16 BE surrogate pair")
check(String(data:Data([255,254,65,0,61,216,66,222]),encoding:.unicode)=="A🙂","UTF16 BOM decode")
check(String(data:Data([0,65,216,61,222,66]),encoding:.unicode)=="A🙂","UTF16 BOM-less big endian")
check(String(data:Data([65]),encoding:.utf16LittleEndian)==nil,"odd UTF16 byte count rejected")
let unknown=String.Encoding(rawValue:0xdeadbeef)
check("a".data(using:unknown)==nil && String(data:Data([65]),encoding:unknown)==nil,"unknown encoding fails")
@inline(never) func textLifetime()->(String,Data){
 let pool=OwnerPoolPush();defer{OwnerPoolPop(pool)}
 let value=String(data:Data(referencing:OwnerArchive(0)),encoding:.isoLatin1)!
 return (value,value.data(using:.utf8)!)
}
let held=textLifetime()
check(String(data:held.1,encoding:.utf8)==held.0,"String/Data outlive temporary autorelease storage")
print("case actual unarchive, errors and owner release")
do {
 let archive=Data(referencing:OwnerArchive(0))
 let value=try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(archive)
 check((value as? NSString).map{String._unconditionallyBridgeFromObjectiveC($0)}==text,"real keyed archive root")
 let nilRoot=try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(Data(referencing:OwnerArchive(2)))
 check(nilRoot==nil,"legitimate archived nil root")
 for kind in 0..<3{
  var rejected=false
  do {_=try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(Data(referencing:OwnerMalformed(kind)))}
  catch {let ns=error as NSError;rejected=ns.domain==NSCocoaErrorDomain && ns.code != 0}
  check(rejected,"malformed/truncated archive throws actual NSError")
 }
} catch {print("unexpected archive failure",error);OwnerFail()}
weak var weakRoot:AnyObject?
@inline(never) func archiveLifetime(){
 let pool=OwnerPoolPush();defer{OwnerPoolPop(pool)}
 do {
  var value:Any?=try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(Data(referencing:OwnerArchive(1)))
  var copy=value
  weakRoot=value as AnyObject?
  value=nil
  check(OwnerPayload(copy as AnyObject)=="tracked 中🙂","decoded payload and copied ownership")
  check(OwnerDeallocations()==0 && weakRoot != nil,"decoded instance retained while result exists")
  copy=nil
 } catch {print(error);OwnerFail()}
}
OwnerReset();archiveLifetime()
check(OwnerDeallocations()==1 && weakRoot==nil,"decoded instance released once after pool")
print("real Data owner checks",checks)
