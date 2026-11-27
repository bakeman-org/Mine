// SPDX-License-Identifier: MIT
// Adapt Swift Codable to the date, decimal and string implementations in this Foundation overlay.

public typealias DateFormatter = NSDateFormatter

internal enum JSONDateFormatting {
  static func string(_ date: Date, using formatter: NSDateFormatter) -> String {
    return formatter.string(from: date._bridgeToObjectiveC())
  }
  static func date(_ string: String, using formatter: NSDateFormatter) -> Date? {
    guard let date = formatter.date(from: string) else { return nil }
    return Date._unconditionallyBridgeFromObjectiveC(date)
  }
  static let iso: NSDateFormatter = {
    let formatter = NSDateFormatter()!
    formatter.locale = NSLocale(localeIdentifier: "en_US_POSIX")
    formatter.timeZone = NSTimeZone(forSecondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
    return formatter
  }()
}

internal func jsonCaseRange(in string: String, within range: Range<String.Index>, uppercase: Bool)
  -> Range<String.Index>?
{
  for index in string[range].indices {
    let c = string[index]
    if uppercase ? c.isUppercase : c.isLowercase { return index..<string.index(after: index) }
  }
  return nil
}

// A decimal or exponent can spell an exact fixed-width integer. Normalizing its digits avoids
// rounding 64-bit values through Double or NSNumber when the JSON contains a decimal point.
internal func jsonIntegralValue<T: FixedWidthInteger>(_ text: String, as: T.Type) -> T? {
  let bytes = Array(text.utf8)
  var i = bytes.first == 45 ? 1 : 0
  var digits: [UInt8] = []
  var fractional = 0
  var seenPoint = false
  while i < bytes.count && bytes[i] != 101 && bytes[i] != 69 {
    let c = bytes[i]
    i += 1
    if c == 46 {
      seenPoint = true
      continue
    }
    digits.append(c)
    if seenPoint { fractional += 1 }
  }
  guard digits.contains(where: { $0 != 48 }) else { return 0 }
  var exponent = 0
  if i < bytes.count {
    i += 1
    let negative = bytes[i] == 45
    if bytes[i] == 43 || negative { i += 1 }
    while i < bytes.count {
      guard exponent <= bytes.count + 32 else { return nil }
      exponent = exponent * 10 + Int(bytes[i] - 48)
      i += 1
    }
    if negative { exponent = -exponent }
  }
  let shift = exponent - fractional
  if shift < 0 {
    let trim = -shift
    guard trim < digits.count && digits.suffix(trim).allSatisfy({ $0 == 48 }) else { return nil }
    digits.removeLast(trim)
  }
  let first = digits.firstIndex(where: { $0 != 48 }) ?? digits.endIndex
  var result = Array(digits[first...])
  if shift > 0 {
    guard shift <= 20 && result.count <= 20 - shift else { return nil }
    result.append(contentsOf: repeatElement(48, count: shift))
  }
  if bytes.first == 45 { result.insert(45, at: 0) }
  return T(String(decoding: result, as: UTF8.self))
}

private func jsonValidUnits<C: UnicodeCodec, S: Sequence>(_ units: S, as: C.Type) -> Bool
where S.Element == C.CodeUnit {
  var codec = C()
  var input = units.makeIterator()
  while true {
    switch codec.decode(&input) {
    case .scalarValue: continue
    case .emptyInput: return true
    case .error: return false
    }
  }
}
internal func jsonUTF8Bytes(_ data: Data) throws -> [UInt8] {
  let bytes = Array(data)
  var stride = 1
  var at = 0
  var little = false
  if bytes.starts(with: [0, 0, 254, 255]) {
    stride = 4
    at = 4
  } else if bytes.starts(with: [255, 254, 0, 0]) {
    stride = 4
    at = 4
    little = true
  } else if bytes.starts(with: [254, 255]) {
    stride = 2
    at = 2
  } else if bytes.starts(with: [255, 254]) {
    stride = 2
    at = 2
    little = true
  } else if bytes.starts(with: [239, 187, 191]) {
    at = 3
  } else if bytes.count >= 4 && bytes[0] == 0 && bytes[1] == 0 && bytes[2] == 0 {
    stride = 4
  } else if bytes.count >= 4 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 0 {
    stride = 4
    little = true
  } else if bytes.count >= 2 && bytes[0] == 0 {
    stride = 2
  } else if bytes.count >= 2 && bytes[1] == 0 {
    stride = 2
    little = true
  }
  let raw = bytes[at...]
  if stride == 1 {
    guard jsonValidUnits(raw, as: UTF8.self) else { throw JSONError.cannotConvertInputDataToUTF8 }
    return at == 0 ? bytes : Array(raw)
  }
  guard raw.count % stride == 0 else { throw JSONError.cannotConvertInputDataToUTF8 }
  var utf16: [UInt16] = []
  var utf32: [UInt32] = []
  while at < bytes.count {
    var unit: UInt32 = 0
    for j in 0..<stride { unit = unit << 8 | UInt32(bytes[at + (little ? stride - 1 - j : j)]) }
    if stride == 2 { utf16.append(UInt16(unit)) } else { utf32.append(unit) }
    at += stride
  }
  if stride == 2 {
    guard jsonValidUnits(utf16, as: UTF16.self) else {
      throw JSONError.cannotConvertInputDataToUTF8
    }
    return Array(String(decoding: utf16, as: UTF16.self).utf8)
  }
  guard jsonValidUnits(utf32, as: UTF32.self) else { throw JSONError.cannotConvertInputDataToUTF8 }
  return Array(String(decoding: utf32, as: UTF32.self).utf8)
}

@frozen public struct Decimal: Codable, Equatable, CustomStringConvertible {
  @usableFromInline internal var value: NSDecimal
  private enum CodingKeys: String, CodingKey {
    case exponent, length, isNegative, isCompact, mantissa
  }
  public init() { value = NSDecimal() }
  public static func == (lhs: Decimal, rhs: Decimal) -> Bool {
    var left = lhs.value
    var right = rhs.value
    return NSDecimalCompare(&left, &right).rawValue == 0
  }
  public init?(string: String) {
    guard let number = NSDecimalNumber(string: string) else { return nil }
    var decimal = number.decimalValue
    guard !NSDecimalIsNotANumber(&decimal) else { return nil }
    value = decimal
  }
  public var description: String {
    var decimal = value
    return NSDecimalString(&decimal, nil)
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    var d = NSDecimal()
    d._exponent = Int32(try c.decode(Int8.self, forKey: .exponent))
    let length = try c.decode(UInt8.self, forKey: .length)
    guard length <= 8 else {
      throw DecodingError.dataCorruptedError(
        forKey: .length, in: c, debugDescription: "Decimal mantissa exceeds eight words.")
    }
    d._length = UInt32(length)
    d._isNegative = try c.decode(Bool.self, forKey: .isNegative) ? 1 : 0
    d._isCompact = try c.decode(Bool.self, forKey: .isCompact) ? 1 : 0
    var words = try c.nestedUnkeyedContainer(forKey: .mantissa)
    try withUnsafeMutableBytes(of: &d._mantissa) { raw in
      let dest = raw.bindMemory(to: UInt16.self)
      for i in dest.indices { dest[i] = try words.decode(UInt16.self) }
    }
    value = d
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(Int8(value._exponent), forKey: .exponent)
    try c.encode(UInt8(value._length), forKey: .length)
    try c.encode(value._isNegative != 0, forKey: .isNegative)
    try c.encode(value._isCompact != 0, forKey: .isCompact)
    var words = c.nestedUnkeyedContainer(forKey: .mantissa)
    try withUnsafeBytes(of: value._mantissa) { raw in
      for word in raw.bindMemory(to: UInt16.self) { try words.encode(word) }
    }
  }
}
