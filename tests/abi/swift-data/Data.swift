// SPDX-License-Identifier: MIT -- public bytes/value/ownership/IO and original-layout oracles.
import Foundation
import DataProbe
var checks=0
func check(_ value:@autoclosure()->Bool,_ name:String) {
    checks += 1
    if !value() { print("FAIL",checks,name);DataProbeFail() }
}
func words<T>(_ value:T)->[UInt64] {
    withUnsafeBytes(of:value) { bytes in
        (0..<(bytes.count/8)).map { bytes.loadUnaligned(fromByteOffset:$0*8,as:UInt64.self) }
    }
}
func tag(_ value:Data)->UInt64 { words(value)[1]>>62 }
func list(_ value:Data)->[UInt8] { Array(value) }
print("case real bytes/value/COW")
check(MemoryLayout<Data>.size==16 && MemoryLayout<Data>.alignment==8 && MemoryLayout<Data>.stride==16,"fixed Data two-word layout")
check(Data().isEmpty && Data().count==0,"empty data")
let small=Data([0,255,1,2])
check(list(small)==[0,255,1,2] && small.startIndex==0 && small.endIndex==4,"byte sequence")
check(tag(small)==0 && tag(Data())==3,"inline and empty case tags")
let none:Data?=nil
check(words(none)[1]>>56 > 0xfe,"original consumer Optional none discriminator")
check(MemoryLayout<NSData.WritingOptions>.size==8 && NSData.WritingOptions(rawValue:3).rawValue==3,"real C options nominal and raw word")
var changed=small
changed[1]=7
check(small[1]==255 && changed[1]==7,"inline value mutation isolation")
var medium=Data((0..<256).map{UInt8($0)})
check(tag(medium)==1 && medium.count==256,"slice representation")
let held=medium
medium[0]=99
check(held[0]==0 && medium[0]==99,"shared heap storage COW")
let slice=held[10..<20]
check(slice.startIndex==10 && slice.endIndex==20 && list(slice)==Array(10..<20).map{UInt8($0)},"nonzero-index slicing")
var sliced = slice
sliced[10]=200
check(held[10]==10 && slice[10]==10 && sliced[10]==200,"slice mutation isolates owner")
var appended=Data([1,2]);appended.append(contentsOf:[3,4]);appended.append(5)
check(list(appended)==[1,2,3,4,5],"append")
appended.replaceSubrange(1..<4,with:[8,9])
check(list(appended)==[1,8,9,5],"replace range changes length")
appended.resetBytes(in:1..<3)
check(list(appended)==[1,0,0,5],"reset bytes")
appended.count=7
check(list(appended)==[1,0,0,5,0,0,0],"growth is zero filled")
appended.count=2
check(list(appended)==[1,0],"shrink")
var reserved=Data(capacity:64);reserved.append(contentsOf:small)
check(reserved==small,"capacity initialization and append")
reserved.count=7
check(list(reserved)==[0,255,1,2,0,0,0],"heap-to-inline growth zero fills only new bytes")
var insertion=Data([1,4]);insertion.replaceSubrange(1..<1,with:[2,3])
check(list(insertion)==[1,2,3,4],"inline insertion preserves newly copied tail")
var rawCount=0
small.withUnsafeBytes { (buffer:UnsafeRawBufferPointer) in rawCount=buffer.count;check(buffer[1]==255,"scoped raw byte pointer") }
check(rawCount==4,"raw byte count")
var mutable=small
mutable.withUnsafeMutableBytes { (buffer:UnsafeMutableRawBufferPointer) in buffer[2]=33 }
check(mutable[2]==33 && small[2]==1,"scoped mutable pointer COW")
check(small.subdata(in:1..<3)==Data([255,1]),"subdata copy")
check(Set([small,small,Data([1])]).count==2,"hash and equality witnesses")
check(Data(base64Encoded:"AP8BAg==")==small,"base64 decode")
check(small.base64EncodedString(options:[])=="AP8BAg==","original base64 function signature")
check(String(decoding:small.base64EncodedData(),as:UTF8.self)=="AP8BAg==","base64 byte result")
check(Data(base64Encoded:"!bad%")==nil,"base64 malformed failure")
check(Data(base64Encoded:"AP8B\nAg==",options:.init(rawValue:1))==small,"ignore unknown base64 characters")
let haystack=Data([1,2,3,2,3])
check(haystack.range(of:Data([2,3]))==1..<3,"forward byte search")
check(haystack.range(of:Data([2,3]),options:.backwards)==3..<5,"backwards byte search")
check(haystack.range(of:Data([2,3]),options:.anchored)==nil,"anchored byte search")
check(haystack.range(of:Data([2,3]),in:3..<5)==3..<5,"restricted byte search")
check(Array(Data([7,8,9]).regions).count==1,"real contiguous region")
check([UInt8(1),2,3].firstRange(of:Data([2,3]))==1..<3,"generic DataProtocol last-position match")
check([UInt8(1),2,3].firstRange(of:Data([1,9]))==nil,"generic DataProtocol checks entire needle")
check([UInt8(1),2,3,2,3].lastRange(of:Data([2,3]))==3..<5,"generic DataProtocol reverse match")
check([UInt8(1),2,3].lastRange(of:Data([1,9]))==nil,"reverse protocol rejects partial match")

print("case real ObjC/CF ownership and frozen ARC tags")
@inline(never) func tracked()->Data { Data(referencing:DataProbeNew(64)) }
@inline(never) func lifetime() {
    let pool=DataProbePoolPush()
    var first:Data?=tracked(),second=first
    check(DataProbeDeallocations()==0,"referencing retains immutable NSData")
    first=nil
    check(second!.count==64 && second![0]==3 && DataProbeDeallocations()==0,"Data copy holds external owner")
    second![0]=55
    check(second![0]==55,"mutation copies borrowed NSData bytes")
    second=nil
    DataProbePoolPop(pool)
}
DataProbeReset();lifetime()
check(DataProbeDeallocations()==1,"borrowed owner released exactly once")
do {
    let reference=DataProbeMutable(64),value=Data(referencing:reference)
    reference.resetBytes(in:NSRange(location:0,length:1))
    check(value[0]==3 && reference.bytes!.load(as:UInt8.self)==0,"mutable NSData copied at value boundary")
}
@inline(never) func noCopy() {
    let bytes=DataProbeAlloc(64)!
    var value:Data?=Data(bytesNoCopy:bytes,count:64,deallocator:.custom{DataProbeFree($0,$1)})
    var other=value
    check(tag(value!)==1 && value![0]==3,"no-copy actual storage")
    value=nil
    check(DataProbeFrees()==0 && other!.count==64,"no-copy shared owner")
    other=nil
}
DataProbeReset();noCopy()
check(DataProbeFrees()==1,"custom deallocator exactly once")
do {
    let bytes=DataProbeAlloc(0)!
    _=Data(bytesNoCopy:bytes,count:0,deallocator:.custom{DataProbeFree($0,$1)})
    check(DataProbeFrees()==2,"empty no-copy deallocator executes immediately")
}
@inline(never) func large() {
    let count=Int(Int32.max)+1
    guard let bytes=DataProbeMap(count) else { print("FAIL real sparse virtual buffer map");DataProbeFail();return }
    var value:Data?=Data(bytesNoCopy:bytes,count:count,deallocator:.custom{DataProbeUnmap($0,$1)})
    var second=value
    check(tag(value!)==2 && value!.count==count,"large case owns real sparse mapping without touching pages")
    check(words(value!)[0] != 0 && words(value!)[1]&0x3fffffffffffffff != 0,"original tag2 owns two real references")
    value=nil
    check(DataProbeUnmaps()==0 && second!.count==count,"large ARC copy retains mapping")
    second=nil
}
DataProbeReset();large()
check(DataProbeUnmaps()==1,"large mapping released once")
let cf=DataProbeCF(64),fromCF=Data._unconditionallyBridgeFromObjectiveC(cf)
check(fromCF.count==64 && fromCF[0]==3,"existing CFData to real value")
check(cf[1]==20 && Data(cf)==fromCF,"NSData DataProtocol indexes real region bytes")
check(DataProbeCFRead(fromCF._bridgeToObjectiveC(),64) != 0,"real Swift data object read through CF API")
let objc=small._bridgeToObjectiveC()
check(objc.length==4 && Data(referencing:objc)==small,"real ObjC roundtrip")
check(Data._unconditionallyBridgeFromObjectiveC(nil).isEmpty,"nil NSData bridges to empty per official source")
check(AnyHashable(objc)==AnyHashable(small),"NSData AnyHashable bridge")

print("case real file IO and thrown errors")
let root=URL(fileURLWithPath:String(cString:DataProbeRoot()),isDirectory:true)
let path=root.appendingPathComponent("数据 #%.bin",isDirectory:false)
do {
    try small.write(to:path,options:[])
    let read=try Data(contentsOf:path)
    check(read==small,"real file write/read")
    try medium.write(to:path,options:.atomic)
    let replaced=try Data(contentsOf:path)
    check(replaced==medium,"real atomic file replace")
    var failed=false
    do { try small.write(to:path,options:.withoutOverwriting) }
    catch { let ns=error as NSError;failed=ns.domain==NSCocoaErrorDomain && ns.code==516 }
    check(failed,"exclusive write throws real Cocoa error")
    var missing=false
    do { _=try Data(contentsOf:root.appendingPathComponent("missing/item")) }
    catch { let ns=error as NSError;missing=ns.domain==NSCocoaErrorDomain && ns.code==260 }
    check(missing,"read missing file throws real Cocoa error")
    var scheme=false
    do { try small.write(to:URL(string:"https://example.test/a")!) }
    catch { let ns=error as NSError;scheme=ns.domain==NSURLErrorDomain && ns.code == -1002 }
    check(scheme,"unsupported write scheme throws")
} catch { print("unexpected IO error",error);DataProbeFail() }
print("real Foundation.Data checks",checks)
