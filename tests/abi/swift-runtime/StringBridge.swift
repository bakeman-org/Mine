@_spi(Foundation) import Swift
// SPDX-License-Identifier: MIT -- exercise the official core/Foundation bridge SPI.
@_silgen_name("mine_check_bridged_string")
func checkBridge(_ object: UnsafeMutableRawPointer, _ bytes: UnsafePointer<UInt8>?, _ count: Int, _ utf16Count: Int) -> Int32
@_silgen_name("mine_make_objc_string")
func makeObjCString(_ kind: Int32) -> UnsafeMutableRawPointer
@_silgen_name("mine_mutate_objc_string")
func mutateObjCString(_ object: UnsafeMutableRawPointer)
@_cdecl("mine_do_bridge")
public func doBridge() {
    let samples = [CommandLine.arguments[1], "长字符串和Unicode 🌏 e\u{301} é ending", "before\0after", String(repeating: "x", count: 80), ""]
    for sample in samples {
        let cocoa = sample._bridgeToObjectiveCImpl()
        let roundtrip = String(_cocoaString: cocoa)
        precondition(roundtrip == sample)
        precondition(Array(roundtrip.utf8) == Array(sample.utf8))
        precondition(roundtrip.utf8.count == sample.utf8.count)
        let bytes = Array(sample.utf8)
        let valid = bytes.withUnsafeBufferPointer { buffer in
            checkBridge(Unmanaged.passUnretained(cocoa).toOpaque(), buffer.baseAddress, buffer.count, sample.utf16.count)
        }
        precondition(valid == 1)
    }
    let fromObjC = ["CocoaASCII", "ObjC Unicode 🌏 e\u{301}", "A\0B", "mutable snapshot"]
    for kind in 0..<fromObjC.count {
        let raw = makeObjCString(Int32(kind))
        let object = Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue()
        let value = String(_cocoaString: object)
        if kind == 3 { mutateObjCString(raw) }
        precondition(value == fromObjC[kind])
        precondition(value.utf8.count == fromObjC[kind].utf8.count)
        precondition(Array(value.utf8) == Array(fromObjC[kind].utf8))
    }
    var changing = "Swift before copy"
    let snapshot = changing._bridgeToObjectiveCImpl()
    changing += " after copy"
    precondition(String(_cocoaString: snapshot) == "Swift before copy")
    precondition(changing == "Swift before copy after copy")
    print("Swift/NSString bridge passed:", samples.count + fromObjC.count + 1)
}
