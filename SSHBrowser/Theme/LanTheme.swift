import SwiftUI

enum LanTheme {
    /// Soft system blue for links/progress — not neon green.
    static let accent = Color.accentColor
    static let danger = Color.red
}

struct ToolbarGlass: ViewModifier {
    var radius: CGFloat = 16

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                content.background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                }
            }
        }
    }
}

struct CapsuleFieldGlass: ViewModifier {
    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: Capsule())
            } else {
                content.background {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
        }
    }
}

extension View {
    func toolbarGlass(radius: CGFloat = 16) -> some View {
        modifier(ToolbarGlass(radius: radius))
    }

    func capsuleFieldGlass() -> some View {
        modifier(CapsuleFieldGlass())
    }
}
