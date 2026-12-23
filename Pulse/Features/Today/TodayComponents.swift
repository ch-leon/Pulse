import SwiftUI

/// Uppercase mono eyebrow/label (Geist Mono per design; system monospaced until
/// BAK-7 vendors the font). Tracking + soft ink per the handoff.
struct Eyebrow: View {
    @Environment(Theme.self) private var theme
    let text: String
    /// Label color. Defaults to the soft ink used on `bg`/`surface`; pass
    /// `theme.onAccent` on an accent-filled card.
    var color: Color?
    init(_ text: String, color: Color? = nil) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased())
            .pulseStyle(.eyebrow)
            .foregroundStyle(color ?? theme.inkSoft)
    }
}

/// Giant condensed poster numeral (Oswald per design; fixed point-size, no
/// Dynamic Type scaling per product decision).
struct PosterNumeral: View {
    let value: Int
    var size: CGFloat = 72
    var color: Color
    var body: some View {
        Text("\(value)")
            .font(PulseFont.hero(size: size))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// Press feedback: nudges down 1pt while pressed (design's icon/button behavior).
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 1 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

#Preview {
    @Previewable @State var theme = Theme()
    return VStack(alignment: .leading, spacing: 16) {
        Eyebrow("TODAY · PPL · WEEK 4")
        PosterNumeral(value: 7, color: theme.accent)
        Button("Start") {}.buttonStyle(PressableStyle())
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(theme.bg)
    .environment(theme)
}
