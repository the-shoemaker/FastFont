import AppKit
import SwiftUI

// Under the controls a list has no line it could end at, so it runs out softly there. At rest nothing is pale: the fade comes with the first bit of scrolling.
// It lies over the list in the colour of the page, eased like `PartFade`. A mask would have to be drawn anew for the whole list with every step.

extension View {
    /// For a scroll view on the page's own ground.
    func softTop(_ length: CGFloat = 44) -> some View { modifier(SoftTop(length: length)) }
}
private struct SoftTop: ViewModifier {
    let length: CGFloat
    @State private var strength = 0.0
    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Double.self) { min(max(($0.contentOffset.y + $0.contentInsets.top) / 22, 0), 1) } action: { strength = $1 }
            .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: .windowBackgroundColor)).mask { PartFade.edge(.bottom) }.frame(height: length).opacity(strength).allowsHitTesting(false) }
    }
}

/// The same for the lists that AppKit scrolls.
final class SoftScroll: NSScrollView {
    private final class EdgeView: NSView {
        private let fade = CAGradientLayer()
        init() {
            super.init(frame: .zero)
            wantsLayer = true; layer?.addSublayer(fade); alphaValue = 0
            // The view isn't flipped, so its top is 1.
            fade.startPoint = CGPoint(x: 0.5, y: 1); fade.endPoint = CGPoint(x: 0.5, y: 0)
            fade.actions = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull()]
            paint()
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); fade.frame = bounds }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
        private func paint() { effectiveAppearance.performAsCurrentDrawingAppearance { fade.colors = (0...16).map { NSColor.windowBackgroundColor.withAlphaComponent(1 - PartFade.ease(Double($0) / 16)).cgColor } } }
    }
    private let edge = EdgeView()
    override func tile() {
        super.tile()
        if edge.superview == nil { addSubview(edge, positioned: .above, relativeTo: contentView) }
        edge.frame = NSRect(x: 0, y: isFlipped ? 0 : bounds.height - 44, width: contentView.frame.width, height: 44)
        follow()
    }
    override func reflectScrolledClipView(_ view: NSClipView) { super.reflectScrolledClipView(view); follow() }
    private func follow() { let s = min(max((contentView.bounds.minY + contentView.contentInsets.top) / 22, 0), 1); if edge.alphaValue != s { edge.alphaValue = s } }
}
