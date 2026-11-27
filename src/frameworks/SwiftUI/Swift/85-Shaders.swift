// SPDX-License-Identifier: MIT
public import Foundation
public import CoreGraphics
import MineSwiftUIHosting

@dynamicMemberLookup public struct ShaderLibrary: Equatable, Sendable {
    private enum Source: Equatable {
        case bundle(NSBundle?), url(URL), data(Data)
        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case let (.bundle(a), .bundle(b)): return a === b || a?.bundlePath == b?.bundlePath
            case let (.url(a), .url(b)): return a == b
            case let (.data(a), .data(b)): return a == b
            default: return false
            }
        }
    }
    private final class Storage: @unchecked Sendable {
        let source: Source
        let lock = NSLock()
        var library: AnyObject?
        var functions: [String: AnyObject] = [:]

        init(_ source: Source) { self.source = source }

        func function(named name: String) -> AnyObject? {
            lock.lock()
            defer { lock.unlock() }
            if let cached = functions[name] { return cached }
            if library == nil {
                let raw: UnsafeMutableRawPointer?
                switch source {
                case .bundle(let bundle):
                    raw = bundle.flatMap { mine_hosting_shader_library(Unmanaged.passUnretained($0).toOpaque(), nil) }
                case .url(let url):
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    raw = open(data)
                case .data(let data): raw = open(data)
                }
                guard let raw else { return nil }
                library = Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue()
            }
            guard let library else { return nil }
            let raw = name.withCString { mine_hosting_shader_function(Unmanaged.passUnretained(library).toOpaque(), $0) }
            guard let raw else { return nil }
            let function = Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue()
            functions[name] = function
            return function
        }

        private func open(_ data: Data) -> UnsafeMutableRawPointer? {
            let bytes = data._bridgeToObjectiveC()
            return withExtendedLifetime(bytes) { mine_hosting_shader_library(nil, Unmanaged.passUnretained(bytes).toOpaque()) }
        }
    }
    private let storage: Storage
    public static let `default` = Self(storage: Storage(.bundle(NSBundle.main())))
    private init(storage: Storage) { self.storage = storage }
    public init(url: URL) { storage = Storage(.url(url)) }
    public init(data: Data) { storage = Storage(.data(data)) }
    public static func bundle(_ bundle: NSBundle) -> Self { Self(storage: Storage(.bundle(bundle))) }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.storage === rhs.storage || lhs.storage.source == rhs.storage.source
    }
    public static subscript(dynamicMember name: String) -> ShaderFunction { Self.default[dynamicMember: name] }
    public subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: self, name: name) }
    fileprivate func function(named name: String) -> AnyObject? { storage.function(named: name) }
}

@dynamicCallable public struct ShaderFunction: Equatable, Sendable {
    public var library: ShaderLibrary
    public var name: String
    public init(library: ShaderLibrary, name: String) { self.library = library; self.name = name }
    public func dynamicallyCall(withArguments args: [Shader.Argument]) -> Shader { Shader(function: self, arguments: args) }
    @_spi(MinePlatform) public func metalFunction() -> AnyObject? { library.function(named: name) }
}

public struct Shader: Equatable, Sendable {
    public var function: ShaderFunction
    public var arguments: [Argument]
    public var dithersColor = false
    public init(function: ShaderFunction, arguments: [Argument]) {
        self.function = function
        self.arguments = arguments
    }

    public struct Argument: Equatable, Sendable {
        private enum Uniform: Equatable, @unchecked Sendable {
            case float(Float), float2(SIMD2<Float>), float3(SIMD3<Float>), float4(SIMD4<Float>)
            case floatArray([Float]), color(Color), colorArray([Color]), data(Data), image(Image), bounds
        }
        func uniform(in bounds: CGRect) -> (SIMD4<Float>, UInt8)? {
            switch value {
            case .float(let x): return (SIMD4(x,0,0,0),1)
            case .float2(let v): return (SIMD4(v.x,v.y,0,0),2)
            case .float3(let v): return (SIMD4(v.x,v.y,v.z,0),3)
            case .float4(let v): return (v,4)
            case .color(let c): return (SIMD4(Float(c.red*c.opacity),Float(c.green*c.opacity),Float(c.blue*c.opacity),Float(c.opacity)),4)
            case .bounds: return (SIMD4(0,0,Float(bounds.width),Float(bounds.height)),4)
            case .floatArray,.colorArray,.data,.image: return nil
            }
        }
        private let value: Uniform
        private init(_ value: Uniform) { self.value = value }
        public static func float<T: BinaryFloatingPoint>(_ x: T) -> Self { Self(.float(Float(x))) }
        public static func float2<T: BinaryFloatingPoint>(_ x: T, _ y: T) -> Self { Self(.float2(.init(Float(x), Float(y)))) }
        public static func float2(_ point: CGPoint) -> Self { float2(point.x, point.y) }
        public static func float2(_ size: CGSize) -> Self { float2(size.width, size.height) }
        public static func float3<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T) -> Self {
            Self(.float3(.init(Float(x), Float(y), Float(z))))
        }
        public static func float4<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T, _ w: T) -> Self {
            Self(.float4(.init(Float(x), Float(y), Float(z), Float(w))))
        }
        public static func floatArray(_ values: [Float]) -> Self { Self(.floatArray(values)) }
        public static func color(_ color: Color) -> Self { Self(.color(color)) }
        public static func colorArray(_ colors: [Color]) -> Self { Self(.colorArray(colors)) }
        public static func data(_ data: Data) -> Self { Self(.data(data)) }
        public static func image(_ image: Image) -> Self { Self(.image(image)) }
        public static var boundingRect: Self { Self(.bounds) }
    }
}

private struct ColorEffectModifier: LayoutNodeModifier {
    var shader: Shader?
    static func nodeKind(_ modifier: _GraphValue<Self>, inputs: _ViewInputs) -> LayoutNode.Kind {
        .colorShader(modifier.value.value.shader)
    }
}
extension Shader {
    func draw(in bounds: CGRect, content: () -> Void) {
        guard let metal = function.metalFunction() else { return }
        var uniforms = [SIMD4<Float>](), lanes = [UInt8]()
        for argument in arguments {
            guard let (value, count) = argument.uniform(in: bounds) else { return }
            uniforms.append(value)
            lanes.append(count)
        }
        withoutActuallyEscaping(content) { callback in
            var callback = callback
            withUnsafeMutablePointer(to: &callback) { context in
                uniforms.withUnsafeBytes { bytes in
                    lanes.withUnsafeBufferPointer { widths in
                        mine_hosting_draw_color_function(Unmanaged.passUnretained(metal).toOpaque(),
                            bytes.bindMemory(to: Float.self).baseAddress, widths.baseAddress, widths.count, bounds, context) {
                                $0!.assumingMemoryBound(to: (() -> Void).self).pointee()
                            }
                    }
                }
            }
        }
    }
}
extension View {
    nonisolated public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some View {
        modifier(ColorEffectModifier(shader: isEnabled ? shader : nil))
    }
}
