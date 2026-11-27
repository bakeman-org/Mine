// SPDX-License-Identifier: MIT
import Foundation
NSLog("swift-log zero")
NSLog("swift-log integer %d hex %#llx float %.2f unicode %@", Int32(-7), UInt64(0x123456789), 1.25, "剪映😀")
NSLog("swift-log positional %2$@ %1$d", Int32(42), "value")
print("Swift NSLog forwarded real variadic arguments")

func found<S:StringProtocol,T:StringProtocol>(_ haystack:S,_ needle:T)->Bool{haystack.contains(needle)}
precondition(found("cafe\u{301} 剪映😀", "é"))
precondition(found("prefix剪映suffix".dropFirst(6).dropLast(6), "剪映".prefix(1)))
precondition(!found("Case", "case"))
precondition(!found("", ""))
precondition(!found("abc", ""))
precondition(!found("abc", "abcd"))
precondition(found("abc", "b"))
print("Swift Foundation canonical generic substring search")
