// SPDX-License-Identifier: MIT -- preserve the imported Cocoa BOOL representation.
// Darwin arm64 imports BOOL as Bool; the historical x86 SDK imports it as Int8.
// Result context selects the right write representation; reads preserve nonzero.
@inline(__always) internal func _cocoaBool(_ value: Bool) -> Bool { value }
@inline(__always) internal func _cocoaBool(_ value: Bool) -> Int8 { value ? 1 : 0 }
@inline(__always) internal func _cocoaBoolValue(_ value: Bool) -> Bool { value }
@inline(__always) internal func _cocoaBoolValue(_ value: Int8) -> Bool { value != 0 }
