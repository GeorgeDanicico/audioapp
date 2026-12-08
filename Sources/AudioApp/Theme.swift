import SwiftUI

/// Warm beige palette and shared styling for the whole app.
enum Theme {
    static let background = Color(red: 0.961, green: 0.937, blue: 0.890)   // #F5EFE3
    static let sidebar = Color(red: 0.925, green: 0.890, blue: 0.827)      // #ECE3D3
    static let surface = Color(red: 0.992, green: 0.980, blue: 0.957)      // #FDFAF4
    static let inset = Color(red: 0.945, green: 0.918, blue: 0.867)        // #F1EADD
    static let border = Color(red: 0.855, green: 0.808, blue: 0.733)       // #DACEBB
    static let accent = Color(red: 0.663, green: 0.455, blue: 0.290)       // #A9744A
    static let accentSoft = accent.opacity(0.15)
    static let ink = Color(red: 0.231, green: 0.184, blue: 0.145)          // #3B2F25
    static let inkSecondary = Color(red: 0.478, green: 0.416, blue: 0.357) // #7A6A5B
    static let corner: CGFloat = 18
    /// The rounded shape of cards and panels.
    static let cardShape = RoundedRectangle(cornerRadius: corner, style: .continuous)

    static func title(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .semibold, design: .serif) }
}

// MARK: - Buttons

/// Rounded capsule button that lifts on hover and squeezes when pressed.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, subtle }
    var kind: Kind = .secondary
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, kind: kind, fullWidth: fullWidth)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PillButtonStyle.Kind
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .labelStyle(PillLabelStyle())
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
            .shadow(color: shadow, radius: isHovering ? 8 : 3, y: isHovering ? 3 : 1)
            .scaleEffect(configuration.isPressed ? 0.95 : (isHovering ? 1.03 : 1))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
            .onHover { isHovering = isEnabled && $0 }
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
            .animation(.spring(response: 0.18, dampingFraction: 0.6), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary, .subtle: Theme.ink
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: isHovering ? Theme.accent.mix(with: .black, by: 0.08) : Theme.accent
        case .secondary: isHovering ? Theme.surface : Theme.surface.opacity(0.85)
        case .subtle: isHovering ? Theme.accentSoft : .clear
        }
    }

    private var stroke: Color {
        switch kind {
        case .primary, .subtle: .clear
        case .secondary: Theme.border
        }
    }

    private var shadow: Color {
        switch kind {
        case .primary: Theme.accent.opacity(isHovering ? 0.35 : 0.2)
        case .secondary: .black.opacity(isHovering ? 0.08 : 0.03)
        case .subtle: .clear
        }
    }
}

private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 12, weight: .semibold))
            configuration.title
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillPrimary: PillButtonStyle { PillButtonStyle(kind: .primary) }
    static var pillSubtle: PillButtonStyle { PillButtonStyle(kind: .subtle) }
}

// MARK: - Cards

extension View {
    /// A rounded, softly shadowed surface.
    func card(padding: CGFloat = 20) -> some View {
        self
            .padding(padding)
            .background(Theme.cardShape.fill(Theme.surface))
            .overlay(Theme.cardShape
                .strokeBorder(Theme.border.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }
}

/// A rounded search field in the beige style.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkSecondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkSecondary)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().strokeBorder(isFocused ? Theme.accent : Theme.border, lineWidth: isFocused ? 1.5 : 1))
        .animation(.easeOut(duration: 0.15), value: isFocused)
        .animation(.easeOut(duration: 0.15), value: text.isEmpty)
    }
}
