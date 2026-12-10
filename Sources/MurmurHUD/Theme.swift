import SwiftUI
import AppKit

/// Design tokens, shared by the app and the listening HUD.
///
/// Murmur follows the system: system fonts, semantic colours that adapt to
/// light and dark appearances, and native controls where they exist. Brand
/// character lives in two marks (`Marks.swift`): the Lean logo (menu bar,
/// popover header, About, app icon) and the round-stipple dot wave
/// (listening HUD, popover live wave).

public enum Theme {
    // MARK: - Status colours (system colours adapt to appearance and contrast)

    public static let success = Color(nsColor: .systemGreen)
    public static let caution = Color(nsColor: .systemOrange)
    public static let alert   = Color(nsColor: .systemRed)

    /// 1 pt card stroke — works in both light and dark mode.
    public static let hairline = Color.primary.opacity(0.08)

    // MARK: - Spacing scale

    public static let s4:  CGFloat = 4
    public static let s8:  CGFloat = 8
    public static let s12: CGFloat = 12
    public static let s16: CGFloat = 16
    public static let s24: CGFloat = 24
    public static let s32: CGFloat = 32

    // MARK: - Corner radius scale

    /// Inline pills: status badges, small chips, buttons.
    public static let rInline:   CGFloat = 6
    /// Cards: banners, transcript card, settings rows.
    public static let rCard:     CGFloat = 10
    /// Floating chrome: the overlay card.
    public static let rFloating: CGFloat = 18
}

// MARK: - Visual effect

/// `NSVisualEffectView` bridge. `appearance` pins the material to light or
/// dark regardless of the system setting (used by the overlay HUD).
public struct VisualEffect: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blending: NSVisualEffectView.BlendingMode
    public var appearance: NSAppearance.Name? = nil

    public init(material: NSVisualEffectView.Material, blending: NSVisualEffectView.BlendingMode,
                appearance: NSAppearance.Name? = nil) {
        self.material = material
        self.blending = blending
        self.appearance = appearance
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.state = .active
        updateNSView(v, context: context)
        return v
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blending
        nsView.appearance = appearance.flatMap(NSAppearance.init(named:))
    }
}
