import AppKit
import SwiftUI

/// What appears beside a thing while the pointer rests on it: a short word for a button, or a card that tells more.
/// One panel serves the whole app. Once one is there, the next comes at once, so moving along the sidebar shows one after the other.
@MainActor
final class Tips {
    static let shared = Tips()
    /// Tests have their windows behind the desktop picture, and this has to go there as well.
    static var present: ((NSWindow) -> Void)?

    private var panel: NSPanel?, host: NSHostingView<AnyView>?
    private var owner: UUID?, anchor = NSRect.zero, edge = Edge.bottom, corner: CGFloat = 0
    private var coming: Task<Void, Never>?, going: Task<Void, Never>?, gone = Date.distantPast, monitor: Any?
    var isShown: Bool { panel?.isVisible == true && owner != nil }
    var window: NSWindow? { panel }

    func enter(_ id: UUID, _ view: NSView?, _ edge: Edge, wait: Double, isCard: Bool, _ content: AnyView) {
        coming?.cancel()
        guard let view, let window = view.window, NSEvent.pressedMouseButtons == 0 else { return }
        let isQuick = isShown || Date().timeIntervalSince(gone) < 0.35
        coming = Task { [weak view] in
            if !isQuick || !isCard { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let view, view.window === window, window.isVisible else { return }
            show(id, window.convertToScreen(view.convert(view.bounds, to: nil)), edge, isCard, content)
        }
    }
    func leave(_ id: UUID) {
        coming?.cancel()
        guard owner == id else { return }
        going?.cancel()
        // The next one may follow right away.
        going = Task { try? await Task.sleep(for: .milliseconds(90)); if !Task.isCancelled, owner == id { hide() } }
    }
    func hide() {
        coming?.cancel(); going?.cancel()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard owner != nil, let panel else { return }
        owner = nil; gone = Date()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.1; panel.animator().alphaValue = 0 } completionHandler: { MainActor.assumeIsolated { if Tips.shared.owner == nil { panel.orderOut(nil) } } }
    }

    func show(_ id: UUID, _ anchor: NSRect, _ edge: Edge, _ isCard: Bool, _ content: AnyView) {
        going?.cancel()
        let p = panel ?? make(), wasThere = owner != nil
        panel = p; owner = id; self.anchor = anchor; self.edge = edge; corner = isCard ? 16 : 8
        (p.contentView as? Ground)?.round(corner)
        host?.rootView = AnyView(content.fixedSize().id(id).onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.fit($0) })
        host?.layoutSubtreeIfNeeded()
        if let size = host?.fittingSize { fit(size) }
        if !wasThere { p.alphaValue = 0 }
        if let present = Self.present { present(p) } else { p.orderFront(nil) }
        NSAnimationContext.runAnimationGroup { $0.duration = wasThere ? 0 : 0.14; p.animator().alphaValue = 1 }
        // A click, a key or scrolling means: enough read.
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { e in
                MainActor.assumeIsolated { Tips.shared.hide() }
                return e
            }
        }
    }
    private func fit(_ size: CGSize) {
        guard owner != nil, let panel, size.width > 1, size.height > 1 else { return }
        let screen = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var at: NSPoint
        switch edge {
        case .trailing, .leading:
            at = NSPoint(x: anchor.maxX + 10, y: anchor.maxY + 6 - size.height)
            if at.x + size.width > screen.maxX - 8 { at.x = anchor.minX - 10 - size.width }
        default:
            at = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - 7 - size.height)
            if at.y < screen.minY + 8 { at.y = anchor.maxY + 7 }
        }
        if Self.present == nil {
            at.x = min(max(at.x, screen.minX + 8), screen.maxX - size.width - 8); at.y = min(max(at.y, screen.minY + 8), screen.maxY - size.height - 8)
        }
        panel.setFrame(NSRect(x: at.x.rounded(), y: at.y.rounded(), width: ceil(size.width), height: ceil(size.height)), display: true)
        panel.invalidateShadow()
    }
    private func make() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.ignoresMouseEvents = true; p.level = .popUpMenu; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = true; p.animationBehavior = .none
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]; p.setAccessibilityElement(false)
        let ground = Ground(), host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = [.intrinsicContentSize]; host.autoresizingMask = [.width, .height]; host.frame = ground.bounds
        ground.addSubview(host); p.contentView = ground; self.host = host
        return p
    }

    /// The material behind it, rounded, with a fine line around.
    private final class Ground: NSVisualEffectView {
        private let line = CALayer()
        init() {
            super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
            material = .popover; blendingMode = .behindWindow; state = .active; wantsLayer = true
            line.borderWidth = 1; line.cornerCurve = .continuous; line.zPosition = 10
            layer?.addSublayer(line)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        func round(_ r: CGFloat) {
            line.cornerRadius = r
            let side = r * 2 + 1, image = NSImage(size: NSSize(width: side, height: side), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill(); return true }
            image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r); image.resizingMode = .stretch
            maskImage = image
            paint()
        }
        private func paint() { effectiveAppearance.performAsCurrentDrawingAppearance { line.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor } }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); line.frame = bounds; CATransaction.commit() }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
    }
}

/// Where on the screen something is.
private struct TipAnchor: NSViewRepresentable {
    final class Holder { weak var view: NSView? }
    final class Quiet: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
    let holder: Holder
    func makeNSView(context: Context) -> NSView { let v = Quiet(); holder.view = v; return v }
    func updateNSView(_ view: NSView, context: Context) { holder.view = view }
}

private struct TipModifier<Card: View>: ViewModifier {
    let edge: Edge, wait: Double, isCard: Bool
    var isOff = false
    @ViewBuilder let card: () -> Card
    @State private var id = UUID()
    @State private var holder = TipAnchor.Holder()
    func body(content: Content) -> some View {
        content.background { TipAnchor(holder: holder) }
            .onHover { if $0, !isOff { Tips.shared.enter(id, holder.view, edge, wait: wait, isCard: isCard, AnyView(card())) } else { Tips.shared.leave(id) } }
            .onDisappear { Tips.shared.leave(id) }
    }
}

struct TipWord: View {
    let text: Text, keys: String?
    var body: some View {
        HStack(spacing: 8) { text; if let keys { Text(verbatim: keys).foregroundStyle(.secondary) } }
            .font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 6)
    }
}

extension View {
    /// What a button does, with its keys. Replaces `help`, so that all of them look the same and come sooner.
    func tip(_ text: Text, _ keys: String? = nil) -> some View { modifier(TipModifier(edge: .bottom, wait: 0.5, isCard: false) { TipWord(text: text, keys: keys) }).accessibilityHint(text) }
    func tip(_ text: LocalizedStringKey, _ keys: String? = nil) -> some View { tip(Text(text), keys) }
    /// A card with more to read, beside the thing.
    func hoverCard(isOff: Bool = false, @ViewBuilder _ card: @escaping () -> some View) -> some View { modifier(TipModifier(edge: .trailing, wait: 0.28, isCard: true, isOff: isOff, card: card)) }
}
