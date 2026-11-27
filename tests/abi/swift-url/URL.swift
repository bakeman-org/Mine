// SPDX-License-Identifier: MIT -- independent URL value, encoding and ownership checks.
import Foundation
import URLProbe
var checks=0
func check(_ value:@autoclosure()->Bool,_ name:String) {
    checks += 1
    if !value() { print("FAIL",checks,name);URLProbeFail() }
}
print("case string/base/encoding")
check(URL(string:"")==nil,"empty URL fails")
check(URL(string:"https://example.test/%XZ")==nil,"malformed percent escape fails")
check(URL(string:"https://[bad")==nil,"unclosed IPv6 fails")
check(URL(string:"https://example.test/a\nb")==nil,"control character fails")
let web=URL(string:"https://u:p@example.test:8443/a%20b/%E4%B8%AD;e?q=a%2Bb#f%20g")!
check(web.absoluteString=="https://u:p@example.test:8443/a%20b/%E4%B8%AD;e?q=a%2Bb#f%20g","encoded absolute string")
check(web.path=="/a b/中;e","path Unicode and semicolon")
check(web.host=="example.test" && web.port==8443,"host and port")
check(web.user=="u" && web.password=="p","credentials")
check(web.query=="q=a%2Bb" && web.fragment=="f%20g","query and fragment preserve encoding")
check(!web.isFileURL && web.baseURL==nil,"absolute web URL base and file kind")
let base=URL(string:"https://example.test/a/b/c?old")!
let relative=URL(string:"../d%20e?new#f",relativeTo:base)!
check(relative.absoluteString=="https://example.test/a/d%20e?new#f","relative resolve")
check(relative.relativeString=="../d%20e?new#f" && relative.relativePath=="../d e","relative spelling")
check(relative.baseURL?.absoluteString==base.absoluteString,"retained base")
check(relative.absoluteURL.baseURL==nil && relative.absoluteURL.path=="/a/d e","absolute projection")
let nested=URL(string:"z",relativeTo:relative)!
check(nested.absoluteString=="https://example.test/a/z","base relative to relative")
check(URL(string:"?",relativeTo:base)!.absoluteString=="https://example.test/a/b/c?","empty query overrides base")
check(URL(string:"#f",relativeTo:base)!.absoluteString=="https://example.test/a/b/c?old#f","fragment preserves base query")
check(URL(string:"//other.test/x",relativeTo:base)!.absoluteString=="https://other.test/x","network-path inherits scheme")
check(URL(string:"http://other/x",relativeTo:base)!.baseURL==nil,"absolute input ignores base")
check(URL(string:"file:///.file/id=1.2")!.scheme=="com-apple-unresolvable-file-reference-url","unresolved file ID is not an accessible path")

print("case files/components/value copies")
let root=String(cString:URLProbeRoot()!)
let directory=URL(fileURLWithPath:root,isDirectory:true)
check(directory.isFileURL && directory.hasDirectoryPath,"directory file initializer")
check(directory.absoluteString.hasSuffix("/"),"directory slash")
let file=URL(fileURLWithPath:"中 文#%?.mp4",isDirectory:false,relativeTo:directory)
check(file.path==root+"/中 文#%?.mp4","file Unicode roundtrip")
check(file.absoluteString.hasSuffix("/%E4%B8%AD%20%E6%96%87%23%25%3F.mp4"),"file percent encoding")
check(file.relativePath=="中 文#%?.mp4" && file.baseURL?.path==root,"relative file base")
check(file.lastPathComponent=="中 文#%?.mp4" && file.pathExtension=="mp4","last component and extension")
check(file.pathComponents.last=="中 文#%?.mp4" && file.pathComponents.first=="/","real NSArray path components")
let raw="\(root)/中 文#%?.mp4".withCString { URL(fileURLWithFileSystemRepresentation:$0,isDirectory:false,relativeTo:nil) }
check(raw.absoluteString==file.absoluteString,"C filesystem representation initializer")
check(file.withUnsafeFileSystemRepresentation{ $0.map{String(cString:$0)} }==file.path,"scoped filesystem bytes")
check(web.withUnsafeFileSystemRepresentation{$0==nil},"web URL has no filesystem representation")
let appended=directory.appendingPathComponent("子 #%.txt",isDirectory:false)
check(appended.path==root+"/子 #%.txt" && appended.absoluteString.hasSuffix("/%E5%AD%90%20%23%25.txt"),"append escapes actual component")
check(directory.appendingPathComponent("dir").hasDirectoryPath,"implicit directory detection")
check(directory.appendingPathComponent("file.txt").hasDirectoryPath==false,"implicit regular file detection")
let relativeAppend=URL(string:"child",relativeTo:directory)!.appendingPathComponent("grand")
check(relativeAppend.baseURL?.path==root && relativeAppend.relativePath=="child/grand","path append preserves relative base")
let relativeName=URL(string:"child.txt",relativeTo:directory)!
let relativeExtension=relativeName.appendingPathExtension("backup")
check(relativeExtension.baseURL?.path==root && relativeExtension.relativePath=="child.txt.backup","extension preserves relative base")
check(relativeExtension.deletingPathExtension().baseURL?.path==root && relativeExtension.deletingPathExtension().relativePath=="child.txt","remove extension preserves relative base")
check(relativeName.deletingLastPathComponent().relativeString=="./" && relativeName.deletingLastPathComponent().baseURL?.path==root,"remove last relative component preserves base")
check(URL(string:"../",relativeTo:directory)!.deletingLastPathComponent().relativeString=="../../","relative parent deletion appends parent")
check(relativeName.appendingPathExtension("").relativeString==relativeName.relativeString,"empty extension is unchanged")
check(relative.appendingPathComponent("last").absoluteString=="https://example.test/a/d%20e/last?new#f","append preserves query and fragment")
var changed=file
changed.appendPathExtension("backup")
check(file.pathExtension=="mp4" && changed.pathExtension=="backup","value copy isolated mutation")
changed.deletePathExtension()
check(changed.path==file.path,"delete extension roundtrip")
changed.deleteLastPathComponent()
check(changed.path==root,"delete last component")
let dots=URL(fileURLWithPath:root+"/dir/../file.txt",isDirectory:false)
check(dots.standardizedFileURL.path==root+"/file.txt","standardized file path")
check(directory.appendingPathComponent("link").resolvingSymlinksInPath().path==root+"/file.txt","real symlink resolution")
check(URL(fileURLWithPath:root+"/dir").hasDirectoryPath,"file initializer infers directory")
let emptyFile=URL(fileURLWithPath:"")
check(emptyFile.isFileURL && !emptyFile.path.isEmpty,"empty file path represents current directory")
check(Set([file,file]).count==1 && file==file,"hash and equality witnesses")
let described:CustomStringConvertible=file
check(described.description==file.absoluteString,"CustomStringConvertible witness")
check(MemoryLayout<URL>.size==MemoryLayout<NSURL>.size && MemoryLayout<URL>.alignment==MemoryLayout<NSURL>.alignment,"candidate nominal URL contains one strong reference")

print("case ObjC/CF bridge and lifetime")
@inline(never) func trackedValue()->URL {
    let reference="https://ownership.test/a".withCString { URLProbeNew($0)! }
    return URL._unconditionallyBridgeFromObjectiveC(reference)
}
@inline(never) func ownershipCase() {
    let pool=URLProbePoolPush()
    var first:URL?=trackedValue()
    var second=first
    check(URLProbeDeallocations()==0,"URL retains underlying object")
    first=nil
    check(second!.path=="/a" && URLProbeDeallocations()==0,"value copy retains after original release")
    let object=second!._bridgeToObjectiveC()
    check(object.absoluteString=="https://ownership.test/a","real ObjC bridge")
    withExtendedLifetime(object) { second=nil;check(URLProbeDeallocations()==0,"bridged object outlives URL") }
    URLProbePoolPop(pool)
}
URLProbeReset();ownershipCase()
check(URLProbeDeallocations()==1,"URL and bridge release underlying object exactly once")
let cf="https://cf.test/a%20b".withCString { URLProbeFromCF($0)! }
let fromCF=URL._unconditionallyBridgeFromObjectiveC(cf)
check(URLProbeIsCFURL(cf) != 0 && fromCF._bridgeToObjectiveC() === cf,"same real CFURL/NSURL object")
check(fromCF.path=="/a b","CF URL encoded data is bridged")
var forced:URL?
URL._forceBridgeFromObjectiveC(cf,result:&forced)
check(forced?.absoluteString==fromCF.absoluteString,"force bridge stores a URL value")
var conditional:URL?
check(URL._conditionallyBridgeFromObjectiveC(cf,result:&conditional) && conditional?.absoluteString==fromCF.absoluteString,"conditional bridge performs actual copy")
check((fromCF as NSURL).absoluteString==fromCF.absoluteString && (cf as URL).path==fromCF.path,"ordinary compiler ObjC bridge")
check(AnyHashable(fromCF)==AnyHashable(cf),"NSURL AnyHashable uses nominal URL")
print("real Foundation.URL checks",checks)
