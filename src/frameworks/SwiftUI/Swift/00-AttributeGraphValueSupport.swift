package import OpenAttributeGraphShims
extension Attribute {
    package func unsafeBitCast<T>(to _: T.Type) -> Attribute<T> {
        unsafeOffset(at: 0, as: T.self)
    }
}
