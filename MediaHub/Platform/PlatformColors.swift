import SwiftUI

extension Color {
    /// The grey fill behind artwork that is still loading.
    static var pearPlaceholderFill: Color {
        #if canImport(UIKit)
        Color(.secondarySystemFill)
        #else
        Color.white.opacity(0.12)
        #endif
    }

    /// A grey that is `dark` (0 black ... 1 white) in dark appearance and `light` otherwise.
    static func pearDynamicGrey(dark: CGFloat, light: CGFloat) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: dark, alpha: 1) : UIColor(white: light, alpha: 1) })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: dark, alpha: 1) : NSColor(white: light, alpha: 1)
        })
        #endif
    }

    /// Red, green, blue and alpha in sRGB.
    var pearRGBA: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        NSColor(self).usingColorSpace(.sRGB)?.getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return (r, g, b, a)
    }

    /// Hue, saturation, brightness and alpha.
    var pearHSBA: (h: CGFloat, s: CGFloat, b: CGFloat, a: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        UIColor(self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        #else
        NSColor(self).usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        #endif
        return (h, s, b, a)
    }
}
