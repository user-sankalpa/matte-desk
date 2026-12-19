import AppKit
import SwiftUI

enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            RGB(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light).ns
        })
    }
    static let accent = dynamic(0xa8672f, 0xd79a5c)
    static let onAccent = dynamic(0xfffaf2, 0x2a1d10)
    static let paper = dynamic(0xf6efe3, 0x1e1a16)
    static let card = dynamic(0xfffbf4, 0x2a251f)
    static let well = dynamic(0xe9dfce, 0x39322a)
    static let tab = dynamic(0xfffbf4, 0x5a4d3f)
    static let line = dynamic(0xe2d6c2, 0x3d362e)
    static let ink = dynamic(0x33281e, 0xf0e6d8)
    static let soft = dynamic(0x766553, 0xb3a592)
}

struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.soft) }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

struct PaperSlider: View {
    let label: String
    var note: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    let reset: Double
    var unit = "%"
    @State private var dragging = false
    @State private var hovering = false

    private var fraction: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
    private var text: String { "\(Int(value.rounded()))\(unit)" }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.accent) }
                Spacer()
                Text(text).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.soft)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { value = reset } }
            .help("Double-click to reset to \(Int(reset))\(unit)")

            GeometryReader { geo in
                let knob = 18.0, span = geo.size.width - knob
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.well).frame(height: 5)
                    Capsule().fill(Theme.accent).frame(width: knob / 2 + span * fraction, height: 5)
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().strokeBorder(Theme.accent, lineWidth: dragging ? 5 : 4))
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .scaleEffect(dragging ? 1.12 : hovering ? 1.06 : 1)
                        .offset(x: span * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let f = max(0, min(1, (g.location.x - knob / 2) / span))
                        value = (range.lowerBound + f * (range.upperBound - range.lowerBound)).rounded()
                    }
                    .onEnded { _ in dragging = false })
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: dragging)
                .animation(.easeOut(duration: 0.12), value: hovering)
            }
            .frame(height: 20)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }
}

struct PaperSwitch: ToggleStyle {
    var width: CGFloat = 38
    func makeBody(configuration: Configuration) -> some View {
        let height = width * 0.58, inset = 2.5
        // The label is drawn by the row, so here it is only spoken by VoiceOver.
        return Button { withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { configuration.isOn.toggle() } } label: {
                Capsule()
                    .fill(configuration.isOn ? Theme.accent : Theme.well)
                    .frame(width: width, height: height)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1.5, y: 1).padding(inset)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct PillButton: ButtonStyle {
    var prominent = false
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? Theme.onAccent : Theme.ink)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(Capsule().fill(prominent ? Theme.accent : Theme.well))
            .brightness(hovering ? 0.03 : 0)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

/// Lifts slightly under the pointer and draws the accent ring when selected.
struct Pickable: ViewModifier {
    let selected: Bool
    let radius: CGFloat
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1))
            .shadow(color: .black.opacity(hovering ? 0.14 : 0), radius: 6, y: 3)
            .scaleEffect(hovering ? 1.02 : 1)
            .animation(.easeOut(duration: 0.16), value: hovering)
            .animation(.easeOut(duration: 0.16), value: selected)
            .onHover { hovering = $0 }
    }
}
