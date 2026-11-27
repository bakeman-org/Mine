// SPDX-License-Identifier: MIT
import Foundation
import NaturalLanguage
import ObjectiveC

var checks = 0
func check(_ condition: Bool) { checks += 1; precondition(condition) }
let text = "hello 🌏 café e\u{301} 中文 123.5"
weak var weakTokenizer: NLTokenizer?
autoreleasepool {
    let tokenizer = NLTokenizer(unit: 0)!
    weakTokenizer = tokenizer
    tokenizer.string = text
    check(tokenizer.string == text)
    let ranges = tokenizer.tokens(for: text.startIndex..<text.endIndex)
    let words = ranges.map { String(text[$0]) }
    check(words.first == "hello")
    check(words.contains("🌏"))
    check(words.contains("café"))
    check(words.contains("e\u{301}"))
    check(words.contains("123.5"))
    for range in ranges {
        let native = NSRange(range, in: text)
        check(Range(native, in: text) == range)
        check(!text[range].isEmpty)
    }
    let middle = text.index(text.startIndex, offsetBy: 2)
    check(String(text[tokenizer.tokenRange(at: middle)]) == "hello")
    var callbacks = 0
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, attributes in
        callbacks += 1
        check(String(text[range]) == "hello")
        return false
    }
    check(callbacks == 1)
    let empty = ""
    tokenizer.string = empty
    check(tokenizer.tokens(for: empty.startIndex..<empty.endIndex).isEmpty)
    tokenizer.string = nil
    check(tokenizer.tokens(for: empty.startIndex..<empty.endIndex).isEmpty)
    print("Real Swift NaturalLanguage tokens", words)
}
check(weakTokenizer == nil)
print("Swift NaturalLanguage UTF16/callback/ownership checks", checks)
