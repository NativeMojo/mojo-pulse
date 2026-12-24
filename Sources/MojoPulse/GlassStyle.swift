import SwiftUI

/// Shared visual vocabulary for the redesigned popover — a restrained take on
/// the macOS 26 ("Tahoe") look: subtle translucent fills (the system
/// `.quaternary` style), continuous "squircle" corners, hairline edges, and
/// hover/press feedback on interactive surfaces. Deliberately native, not a
/// heavy glass effect — no shadows, blur, or glow.

extension View {
    /// Static (non-interactive) card surface: a translucent fill with a
    /// hairline edge and continuous corners. For summary/identity blocks.
    func cardSurface(cornerRadius: CGFloat = 12) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            )
    }
}

/// Interactive list-row surface: a subtle full-width highlight on hover/press,
/// no border — for the rows inside the drill-in screens.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : (hovering ? 0.06 : 0)))
                )
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
