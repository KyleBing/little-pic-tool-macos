import SwiftUI
import AppKit

/// Light fill + optional pointing-hand cursor while the pointer is over a clickable control.
/// Apply after padding so the fill covers the padded hit area, not just the text glyphs.
struct HoverFeedback: ViewModifier {
    var cornerRadius: CGFloat = 6
    var fillOpacity: Double = 0.08
    var showPointer: Bool = true

    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? fillOpacity : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { hovering in
                guard isHovered != hovering else { return }
                isHovered = hovering
                guard showPointer else { return }
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

extension View {
    func hoverFeedback(
        cornerRadius: CGFloat = 6,
        fillOpacity: Double = 0.08,
        showPointer: Bool = true
    ) -> some View {
        modifier(HoverFeedback(
            cornerRadius: cornerRadius,
            fillOpacity: fillOpacity,
            showPointer: showPointer
        ))
    }

    /// Track hover and set the pointing-hand cursor without drawing a fill.
    func pointingHandCursor(_ isHovered: Binding<Bool>) -> some View {
        onHover { hovering in
            guard isHovered.wrappedValue != hovering else { return }
            isHovered.wrappedValue = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}
