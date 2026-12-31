import AppKit
import FastFontCore
import SwiftUI

@MainActor
enum Previews {
    static let renderer = FontRenderer(google: GoogleFonts.shared.previews)
}

/// A line of text in some font. Shows at once what was drawn before, and lets go of what is scrolled away.
final class PreviewView: NSView {
    private let ink = CALayer(), shape = CALayer(), edge = CAGradientLayer()
    private var request: FontRenderer.Request?, work: Task<Void, Never>?
    /// The same words in the system's font, if this one can't be shown.
    private let other = NSTextField(labelWithString: "")
    var middle = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(ink)
        ink.mask = shape
        for l in [ink, shape] { l.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "backgroundColor": NSNull(), "mask": NSNull(), "hidden": NSNull()]; l.contentsGravity = .resize }
        edge.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]; edge.startPoint = .zero; edge.endPoint = CGPoint(x: 1, y: 0)
        edge.actions = ["position": NSNull(), "bounds": NSNull(), "locations": NSNull()]
        other.textColor = .tertiaryLabelColor; other.lineBreakMode = .byTruncatingTail; other.isHidden = true
        addSubview(other)
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var sample: FontSample?, text = "", size = 32.0, lines = 1
    func show(_ sample: FontSample, _ text: String, size: Double, lines: Int = 1) {
        self.sample = sample; self.text = text; self.size = size; self.lines = lines
        ask()
    }
    func clear() { work?.cancel(); work = nil; request = nil; sample = nil; made = nil; ink.isHidden = true; other.isHidden = true }

    private func ask() {
        guard let sample, bounds.width > 1 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let new = FontRenderer.Request(sample, text: text, size: size, width: bounds.width, lines: lines, scale: Double(window?.backingScaleFactor ?? 2), isDark: dark)
        guard new != request else { place(); return }
        request = new; work?.cancel()
        if let ready = Previews.renderer.ready(new) { put(ready, fades: false); return }
        // Only a new size or text: the old picture stays until the new one is there, so typing doesn't flicker.
        if shown?.sample != sample { ink.isHidden = true }
        other.isHidden = true
        work = Task { [weak self] in
            do {
                let made = try await Previews.renderer.draw(new)
                guard !Task.isCancelled, let self, self.request == new else { return }
                self.put(made, fades: true)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self, self.request == new else { return }
                self.other.stringValue = String(localized: "No preview"); self.other.font = .systemFont(ofSize: 12); self.other.isHidden = false; self.ink.isHidden = true
                self.request = nil
                self.needsLayout = true
            }
        }
    }
    private var made: PreviewImage?, shown: FontRenderer.Request?
    private func put(_ image: PreviewImage, fades: Bool) {
        let isNew = ink.isHidden
        made = image; shown = request; other.isHidden = true
        if image.isColour { ink.mask = nil; ink.contents = image.image } else { ink.contents = nil; ink.mask = shape; shape.contents = image.image }
        paint(); place(); ink.isHidden = false
        if fades, isNew, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.12
            ink.add(a, forKey: "in")
        }
    }
    /// The colour of the letters. Fonts with colours of their own keep them.
    var tint = NSColor.labelColor { didSet { if tint != oldValue { paint() } } }
    private func paint() { effectiveAppearance.performAsCurrentDrawingAppearance { ink.backgroundColor = made?.isColour == true ? nil : tint.cgColor } }
    private func place() {
        guard let made else { return }
        let y = lines == 1 ? ((bounds.height - made.size.height) / 2).rounded() : 0
        ink.frame = CGRect(x: middle ? max(0, ((bounds.width - made.size.width) / 2).rounded()) : 0, y: y, width: made.size.width, height: made.size.height); shape.frame = ink.bounds
        // A text that is too long runs out softly.
        if made.size.width > bounds.width + 1 {
            edge.frame = bounds; edge.locations = [0, NSNumber(value: max(0, 1 - 36 / bounds.width)), 1]
            if layer?.mask == nil { layer?.mask = edge }
        } else if layer?.mask != nil { layer?.mask = nil }
    }
    override func layout() { super.layout(); other.frame = NSRect(x: 0, y: (bounds.height - 18) / 2, width: bounds.width, height: 18); ask(); place() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint(); ask() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); ask() }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}

/// The same for SwiftUI, with a height of its own.
struct FontLine: NSViewRepresentable {
    let sample: FontSample, text: String, size: Double
    @Environment(\.ink) private var ink
    func makeNSView(context: Context) -> PreviewView { PreviewView() }
    func updateNSView(_ view: PreviewView, context: Context) { view.tint = ink; view.show(sample, text, size: size) }
    static func dismantleNSView(_ view: PreviewView, coordinator: ()) { view.clear() }
}

/// Several lines, as high as the text needs.
struct FontText: View {
    let sample: FontSample, text: String, size: Double
    var lines = 12
    /// Grows to its height softly when it is drawn for the first time.
    var unfolds = false
    @State private var made: PreviewImage?
    @State private var width: CGFloat = 0
    @State private var failed = false
    @Environment(\.colorScheme) private var look
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let made {
                Image(decorative: made.image, scale: scale).renderingMode(made.isColour ? .original : .template).foregroundStyle(.primary)
            } else if failed { Text("No preview").font(.callout).foregroundStyle(.tertiary) } else { Color.clear.frame(height: size * 1.3) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Key(sample: sample, text: text, size: size, width: (width / 32).rounded(.down), dark: look == .dark)) {
            guard width > 10 else { return }
            var request = FontRenderer.Request(sample, text: text, size: size, width: width, lines: lines, scale: scale, isDark: look == .dark)
            request.width = (width / 32).rounded(.down) * 32
            do { let new = try await Previews.renderer.draw(request); if unfolds, made == nil { withAnimation(.smooth(duration: 0.25)) { made = new } } else { made = new }; failed = false } catch { if !(error is CancellationError) { made = nil; failed = true } }
        }
        .accessibilityLabel(text)
    }
    private struct Key: Hashable { let sample: FontSample, text: String, size: Double, width: CGFloat, dark: Bool }
}

/// Fonts for text that can be edited, loaded away from the main thread.
enum Loaded {
    struct Font: @unchecked Sendable { let font: NSFont }
    /// Where a font is on its axes. What is at the default isn't in it.
    static func position(_ font: NSFont) -> [Int: Double] {
        guard let all = CTFontCopyVariation(font) as? [NSNumber: NSNumber] else { return [:] }
        return Dictionary(uniqueKeysWithValues: all.map { ($0.key.intValue, $0.value.doubleValue) })
    }
    static func font(_ face: FontFace, size: Double, axes: [Int: Double] = [:]) async -> NSFont? {
        await Task.detached(priority: .userInitiated) { () -> Font? in
            guard var d = FontRenderer.descriptor(face) else { return nil }
            if !axes.isEmpty { d = CTFontDescriptorCreateCopyWithAttributes(d, [kCTFontVariationAttribute: Dictionary(uniqueKeysWithValues: axes.map { (NSNumber(value: $0.key), NSNumber(value: $0.value)) })] as CFDictionary) }
            return Font(font: CTFontCreateWithFontDescriptor(d, size, nil) as NSFont)
        }.value?.font
    }
}
