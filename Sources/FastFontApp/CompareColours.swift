import AppKit
import SwiftUI

/// A ground and the colour of the letters on it.
struct Colours: Hashable {
    let id: String, ground: UInt32, ink: UInt32
    var paper: Color { Self.colour(ground) }
    var letters: Color { Self.colour(ink) }
    var isDark: Bool { Self.light(ground) < 0.3 }
    /// From 1 to 21, as in the rules for readable text.
    var contrast: Double { let a = Self.light(ground), b = Self.light(ink); return (max(a, b) + 0.05) / (min(a, b) + 0.05) }
    var swapped: Colours { Colours(id: Self.ownID, ground: ink, ink: ground) }

    static let ownID = "own"
    static let all: [Colours] = [
        .init(id: "paper", ground: 0xF6F0E4, ink: 0xA8361C), .init(id: "butter", ground: 0xF9E79F, ink: 0x7A2E12), .init(id: "blush", ground: 0xF8D3D8, ink: 0x9B1240), .init(id: "lilac", ground: 0xDFD3F7, ink: 0x4C22A0),
        .init(id: "sky", ground: 0xCDE3F7, ink: 0x123F9E), .init(id: "mint", ground: 0xBFEDD8, ink: 0x07544C), .init(id: "sage", ground: 0xCFDAC3, ink: 0x23502F), .init(id: "clay", ground: 0x9C3820, ink: 0xFFD49A),
        .init(id: "cobalt", ground: 0x2145D0, ink: 0xFFDC73), .init(id: "forest", ground: 0x18382B, ink: 0xC6E57E), .init(id: "plum", ground: 0x3E1433, ink: 0xFF9FC0), .init(id: "night", ground: 0x15171F, ink: 0xFFB37A),
    ]
    static func name(_ id: String) -> String {
        switch id {
        case "paper": String(localized: "Paper"); case "night": String(localized: "Night"); case "butter": String(localized: "Butter"); case "blush": String(localized: "Blush"); case "sage": String(localized: "Sage"); case "sky": String(localized: "Sky")
        case "lilac": String(localized: "Lilac"); case "mint": String(localized: "Mint"); case "clay": String(localized: "Clay"); case "forest": String(localized: "Forest"); case "cobalt": String(localized: "Cobalt"); case "plum": String(localized: "Plum")
        case ownID: String(localized: "Own colors"); default: String(localized: "Normal")
        }
    }
    private static func part(_ c: UInt32, _ i: Int) -> Double { Double(c >> (16 - 8 * UInt32(i)) & 0xff) / 255 }
    static func colour(_ c: UInt32) -> Color { Color(.sRGB, red: part(c, 0), green: part(c, 1), blue: part(c, 2)) }
    private static func light(_ c: UInt32) -> Double {
        let v = (0..<3).map { i in let x = part(c, i); return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
    }
    static func number(_ c: Color) -> UInt32 {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return 0 }
        func byte(_ v: CGFloat) -> UInt32 { UInt32(min(max(v, 0), 1) * 255 + 0.5) }
        return byte(n.redComponent) << 16 | byte(n.greenComponent) << 8 | byte(n.blueComponent)
    }
}

/// The colours fonts are tried out in. A whole window takes them on.
@MainActor @Observable
final class Stage {
    /// The page where fonts are compared, and the window of a single family. There they last until FastFont is closed.
    static let compare = Stage(keeps: true), details = Stage(keeps: false)
    @ObservationIgnored private let d = Place.defaults
    @ObservationIgnored private let keeps: Bool
    private(set) var id: String { didSet { if keeps { d.set(id, forKey: "compareColours") } } }
    private(set) var own: Colours { didSet { d.set([Int(own.ground), Int(own.ink)], forKey: "compareOwnColours") } }
    private init(keeps: Bool) {
        self.keeps = keeps
        id = keeps ? d.string(forKey: "compareColours") ?? "" : ""
        let kept = d.array(forKey: "compareOwnColours") as? [Int]
        own = kept?.count == 2 ? Colours(id: Colours.ownID, ground: UInt32(truncatingIfNeeded: kept![0]) & 0xffffff, ink: UInt32(truncatingIfNeeded: kept![1]) & 0xffffff) : Colours(id: Colours.ownID, ground: 0xFFFFFF, ink: 0x111111)
    }
    var chosen: Colours? { id == Colours.ownID ? own : Colours.all.first { $0.id == id } }
    /// What the main window wears right now. Nothing for its usual look.
    static var worn: Colours? { Browser.shared.place == .playground ? compare.chosen : nil }

    /// There to be chosen, without wearing it.
    func keep(_ c: Colours) { own = c }
    func wear(_ c: Colours?) {
        let change = { if let c, c.id == Colours.ownID { self.own = c }; self.id = c?.id ?? "" }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { change() } else { withAnimation(.easeInOut(duration: 0.25), change) }
    }
}

extension EnvironmentValues {
    /// What a page fades out into.
    @Entry var ground = Color(nsColor: .windowBackgroundColor)
    /// The letters, for what AppKit draws.
    @Entry var ink = NSColor.labelColor
}

/// The window in the chosen colours, with all its texts and symbols.
struct WearsColours: ViewModifier {
    let colours: Colours?, window: () -> NSWindow?
    func body(content: Content) -> some View {
        let c = colours
        content.foregroundStyle(c.map { AnyShapeStyle($0.letters) } ?? AnyShapeStyle(.primary)).tint(c?.letters)
            .environment(\.ground, c?.paper ?? Color(nsColor: .windowBackgroundColor))
            .environment(\.ink, c.map { NSColor($0.letters) } ?? .labelColor)
            .onChange(of: c, initial: true) {
                guard let w = window() else { return }
                // Light or dark controls, whichever suits the colours.
                w.appearance = c.map { NSAppearance(named: $0.isDark ? .darkAqua : .aqua)! }
                w.backgroundColor = c.map { NSColor($0.paper) } ?? .windowBackgroundColor
            }
    }
}

/// Two half circles in the colours of the page. A click shows all of them.
struct ColoursButton: View {
    let stage: Stage
    @State private var isOpen = false
    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 7) {
                Circle().fill(stage.chosen?.paper ?? Color(nsColor: .textBackgroundColor)).overlay { Circle().trim(from: 0.5, to: 1).fill(stage.chosen?.letters ?? .primary).rotationEffect(.degrees(135)) }
                    .overlay { Circle().strokeBorder(Color.primary.opacity(0.25)) }.frame(width: 15, height: 15)
                Text("Colors")
            }
        }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { ColoursPanel(stage: stage) }
        .tip("Colors of the page and the text").accessibilityValue(Colours.name(stage.id))
    }
}

struct ColoursPanel: View {
    let stage: Stage
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The way back isn't one color among many.
            WideSwatch(id: "", paper: Color(nsColor: .textBackgroundColor), letters: .primary, isOn: stage.chosen == nil) { stage.wear(nil) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(62), spacing: 10), count: 4), spacing: 12) {
                ForEach(Colours.all, id: \.id) { c in Swatch(id: c.id, paper: c.paper, letters: c.letters, isOn: stage.id == c.id) { stage.wear(c) } }
            }
            Divider()
            WideSwatch(id: Colours.ownID, paper: stage.own.paper, letters: stage.own.letters, isOn: stage.id == Colours.ownID) { stage.wear(stage.own) }
            HStack(spacing: 12) {
                picker("Background", { $0.ground }) { Colours(id: Colours.ownID, ground: $0, ink: $1.ink) }
                picker("Text", { $0.ink }) { Colours(id: Colours.ownID, ground: $1.ground, ink: $0) }
                Spacer(minLength: 0)
                Button { stage.wear((stage.chosen ?? stage.own).swapped) } label: { Image(systemName: "arrow.left.arrow.right").frame(width: 28, height: 26).contentShape(.rect) }.buttonStyle(Felt()).tip("Swap background and text").accessibilityLabel("Swap background and text")
            }
            if let c = stage.chosen {
                Text("Contrast \(c.contrast.formatted(.number.precision(.fractionLength(1)))) to 1, \(c.contrast >= 7 ? String(localized: "easy to read") : c.contrast >= 4.5 ? String(localized: "good to read") : c.contrast >= 3 ? String(localized: "only for large text") : String(localized: "hard to read"))")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(16).frame(width: 310)
    }
    private func picker(_ title: LocalizedStringKey, _ get: @escaping (Colours) -> UInt32, _ make: @escaping (UInt32, Colours) -> Colours) -> some View {
        ColorPicker(title, selection: Binding { Colours.colour(get(stage.chosen ?? stage.own)) } set: { stage.wear(make(Colours.number($0), stage.chosen ?? stage.own)) }, supportsOpacity: false).fixedSize()
    }
}

/// A choice of its own over the whole width: how it usually looks, and the colours somebody mixed.
private struct WideSwatch: View {
    let id: String, paper: Color, letters: Color, isOn: Bool, pick: () -> Void
    @State private var isOver = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous), small = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: pick) {
            HStack(spacing: 11) {
                Text(verbatim: "Aa").font(.system(size: 16, weight: .medium, design: .serif)).foregroundStyle(letters).frame(width: 46, height: 32).background(paper, in: small).overlay { small.strokeBorder(Color.primary.opacity(0.14)) }
                Text(Colours.name(id)).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
                if isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true) }
            }
            .padding(.leading, 6).padding(.trailing, 14).frame(height: 44).background(Color.primary.opacity(isOn ? 0.1 : isOver ? 0.08 : 0.045), in: shape).contentShape(shape)
        }
        .buttonStyle(.plain).onHover { o in withAnimation(.easeOut(duration: 0.12)) { isOver = o } }
        .accessibilityLabel(Colours.name(id)).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct Swatch: View {
    let id: String, paper: Color, letters: Color, isOn: Bool, pick: () -> Void
    @State private var isOver = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: pick) {
            VStack(spacing: 5) {
                Text(verbatim: "Aa").font(.system(size: 19, weight: .medium, design: .serif)).foregroundStyle(letters).frame(width: 62, height: 44).background(paper, in: shape)
                    .overlay { shape.strokeBorder(Color.primary.opacity(0.14)) }
                    .overlay { if isOn { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.primary.opacity(0.8), lineWidth: 2).padding(-3.5) } }
                    .scaleEffect(isOver && !isOn ? 1.04 : 1)
                Text(Colours.name(id)).font(.system(size: 10.5, weight: isOn ? .semibold : .regular)).foregroundStyle(isOn ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { o in withAnimation(.easeOut(duration: 0.12)) { isOver = o } }
        .accessibilityLabel(Colours.name(id)).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
