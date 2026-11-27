// SPDX-License-Identifier: MIT
public import AppKit
public import Foundation
@_spi(MineAssetResolution) public import DeveloperToolsSupport

extension Color {
    public struct Resolved: Hashable, Sendable, ShapeStyle {
        public var linearRed, linearGreen, linearBlue, opacity: Float
        public init(linearRed: Float, linearGreen: Float, linearBlue: Float, opacity: Float = 1) {
            self.linearRed = linearRed; self.linearGreen = linearGreen; self.linearBlue = linearBlue
            self.opacity = opacity
        }
        private static func display(_ v: Float) -> Double {
            let x = Double(v.magnitude)
            return Double(v.sign == .minus ? -1 : 1) * (x <= 0.0031308 ? x*12.92 : 1.055*pow(x,1/2.4)-0.055)
        }
        public var red: Float { Float(Self.display(linearRed)) }
        public var green: Float { Float(Self.display(linearGreen)) }
        public var blue: Float { Float(Self.display(linearBlue)) }
        var displayColor: Color {
            Color(red: Self.display(linearRed),green: Self.display(linearGreen),blue: Self.display(linearBlue),opacity: Double(opacity))
        }
    }
    public func resolve(in environment: EnvironmentValues) -> Resolved {
        func linear(_ encoded: Double) -> Float {
            let x = encoded.magnitude
            return Float((encoded.sign == .minus ? -1 : 1) * (x <= 0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4)))
        }
        return Resolved(linearRed: linear(red),linearGreen: linear(green),linearBlue: linear(blue),opacity: Float(opacity))
    }
    public init<S: ShapeStyle & Hashable>(_ style: S) where S.Resolved == Color.Resolved {
        self = style.resolve(in: EnvironmentValues()).displayColor
    }
    public init(_ resource: DeveloperToolsSupport.ColorResource) { self.init(resource.name, bundle: resource.bundle) }
    public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) {
        let h = hue.isFinite ? (hue-floor(hue))*6 : 0
        let s = max(0,min(saturation,1)), v = max(0,min(brightness,1))
        let sector = Int(h), chroma = s*v, x = chroma*(1-abs(h.truncatingRemainder(dividingBy: 2)-1)), m = v-chroma
        let rgb: (Double,Double,Double)
        switch sector {
        case 0: rgb = (chroma,x,0)
        case 1: rgb = (x,chroma,0)
        case 2: rgb = (0,chroma,x)
        case 3: rgb = (0,x,chroma)
        case 4: rgb = (x,0,chroma)
        default: rgb = (chroma,0,x)
        }
        self.init(red: rgb.0+m, green: rgb.1+m, blue: rgb.2+m, opacity: opacity)
    }
}
extension NSColor {
    public convenience init(_ color: Color) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.opacity)
    }
}
