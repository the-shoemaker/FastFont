import AppKit
import SwiftUI

// Under the controls a list has no line it could end at. So it goes on a little behind them and runs out softly there. At rest nothing is pale: the fade comes with the first bit of scrolling.
// It lies over the list in the colour of the page, eased like `PartFade`. A mask would have to be drawn anew for the whole list with every step.

enum SoftEdge {
    /// How far a list goes on behind the controls, how long the fade is, and up to where nothing can be clicked any more.
    static let reach: CGFloat = 34, length: CGFloat = 50, closed: CGFloat = 24
}
extension View {
    /// For a scroll view on the page's own ground. What is above it needs `.zIndex(1)`.
    func softTop() -> some View { modifier(SoftTop()) }
}
private struct SoftTop: ViewModifier {
    @State private var strength = 0.0
    @Environment(\.ground) private var ground
    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Double.self) { min(max(($0.contentOffset.y + $0.contentInsets.top) / 22, 0), 1) } action: { strength = $1 }
            .contentMargins(.top, SoftEdge.reach, for: .scrollContent).contentMargins(.top, SoftEdge.reach, for: .scrollIndicators)
            .overlay(alignment: .top) { Rectangle().fill(ground).mask { PartFade.edge(.bottom) }.frame(height: SoftEdge.length).opacity(strength).allowsHitTesting(false) }
            // Right below the window's edge a scroll view goes on up to it, and what it holds would come out again above the fade.
            .clipped()
            .padding(.top, -SoftEdge.reach)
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
    /// The grid goes on behind the controls. A table has its titles there.
    var reaches = false { didSet { automaticallyAdjustsContentInsets = !reaches; contentInsets = NSEdgeInsets(top: reaches ? SoftEdge.reach : 0, left: 0, bottom: 0, right: 0) } }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview), fromTop = isFlipped ? p.y : bounds.height - p.y
        return reaches && fromTop < SoftEdge.closed ? nil : super.hitTest(point)
    }
    override func tile() {
        super.tile()
        if edge.superview == nil { addSubview(edge, positioned: .above, relativeTo: contentView) }
        edge.frame = NSRect(x: 0, y: isFlipped ? 0 : bounds.height - SoftEdge.length, width: contentView.frame.width, height: SoftEdge.length)
        follow()
    }
    override func reflectScrolledClipView(_ view: NSClipView) { super.reflectScrolledClipView(view); follow() }
    private func follow() { let s = min(max((contentView.bounds.minY + contentView.contentInsets.top) / 22, 0), 1); if edge.alphaValue != s { edge.alphaValue = s } }
}
