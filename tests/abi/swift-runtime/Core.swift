// SPDX-License-Identifier: MIT -- real Swift standard library and runtime probe.
@_silgen_name("mine_probe_objc_roundtrip")
func objcRoundtrip(_ pointer: UnsafeMutableRawPointer) -> Int32
var destructionCount = 0
protocol Measured { func value() -> Int }
final class Box: Measured {
  let n: Int
  init(_ n: Int) { self.n = n }
  func value() -> Int { n }
  deinit { destructionCount += 1 }
}
func genericSum<T: BinaryInteger>(_ xs: [T]) -> T { xs.reduce(0, +) }
func existential(_ x: any Measured) -> Int { x.value() }
var words = ["Mine", "Swift", "兼容"]
let copy = words
words.append("runtime")
precondition(copy.count == 3 && words.count == 4)
precondition(genericSum([1, 2, 3, 4]) == 10)
let input = Int(CommandLine.arguments[1])!
precondition(input == 42)
let box = Box(input)
weak var weakBox: Box? = box
precondition(weakBox?.n == 42)
precondition(existential(box) == 42)
precondition(objcRoundtrip(Unmanaged.passUnretained(box).toOpaque()) == 1)
let closure = { [box] in box.n + 1 }
precondition(closure() == 43)
let vector = SIMD4<Int32>(1, 2, 3, 4)
precondition(vector &+ vector == SIMD4<Int32>(2, 4, 6, 8))
weak var temporary: Box?
do { let owned = Box(input - 1); temporary = owned; precondition(owned.n == 41) }
precondition(temporary == nil && destructionCount == 1)
precondition(box[keyPath: \Box.n] == input)
precondition(Mirror(reflecting: box).children.count == 1)
enum ProbeError: Error { case failed(Int) }
func checkThrow(_ n: Int) throws { if n == 42 { throw ProbeError.failed(n) } }
do { try checkThrow(input); preconditionFailure("throw did not happen") }
catch ProbeError.failed(let n) { precondition(n == input) }
catch { preconditionFailure("wrong error") }
let mapping: [String: Int] = ["alpha": 1, "beta": 2]
precondition(mapping["beta"] == 2)
precondition(String("e\u{301}").count == 1)
let wide = Float80(input) / 4
precondition(wide.rounded(.up) == 11 && wide.rounded(.towardZero) == 10)
precondition(wide.addingProduct(2, 3) == 16.5)
precondition(wide.remainder(dividingBy: 4) == -1.5)
precondition(wide.truncatingRemainder(dividingBy: 4) == 2.5)
print("Mine source Swift runtime:", words.joined(separator: " "), genericSum([1, 2, 3, 4]), existential(box), closure())
