import AppKit
import FastFontCore
import SwiftUI

/// The chosen font large, over the window. The list keeps the keyboard, so the arrow keys go on to the next one.
@MainActor
enum QuickLook {
    @MainActor @Observable final class State { var fixed: FontFace? }
    static let state = State()
    private(set) static var panel: NSPanel?
    static var isOpen: Bool { panel?.isVisible == true }

    static func toggle() { if isOpen { close() } else if !Browser.shared.selection.isEmpty { show(nil) } }
    static func close() { panel?.orderOut(nil); state.fixed = nil }
    /// With a font: this one. Without: always what is chosen in the list.
    static func show(_ face: FontFace?) {
        state.fixed = face
        let p = panel ?? make()
        panel = p
        if !p.isVisible, let main = NSApp.mainWindow ?? MainWindow.shared.window {
            let f = main.frame
            p.setFrame(NSRect(x: f.midX - 380, y: f.midY - 210, width: 760, height: 420), display: true)
        }
        p.orderFront(nil)
    }
    private static func make() -> NSPanel {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 420), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true; p.titleVisibility = .hidden; p.title = String(localized: "Quick Look"); p.isMovableByWindowBackground = true; p.isReleasedWhenClosed = false; p.becomesKeyOnlyIfNeeded = true; p.hidesOnDeactivate = true; p.isFloatingPanel = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true; p.standardWindowButton(.zoomButton)?.isHidden = true
        p.minSize = NSSize(width: 380, height: 240)
        p.contentView = NSHostingView(rootView: QuickLookPage())
        return p
    }
    private final class Panel: NSPanel {
        override func keyDown(with event: NSEvent) { if [49, 53].contains(event.keyCode) { QuickLook.close() } else { super.keyDown(with: event) } }
        override func cancelOperation(_ sender: Any?) { QuickLook.close() }
    }
}

private struct QuickLookPage: View {
    var body: some View {
        let fixed = QuickLook.state.fixed, item = fixed == nil ? Browser.shared.selected.first : nil
        VStack(alignment: .leading, spacing: 18) {
            if let sample = fixed.map(FontSample.face) ?? item?.sample {
                let say = { (t: String) in item?.text(t) ?? t }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: fixed?.family ?? item?.name ?? "").font(.system(size: 15, weight: .bold))
                    Text(verbatim: fixed?.style ?? item.map { FontListCoordinator.note($0).text } ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                FontText(sample: sample, text: say(Prefs.shared.text), size: 54, lines: 3)
                FontText(sample: sample, text: say("ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789 &?!@"), size: 26, lines: 4)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 20)
        .ignoresSafeArea().background { SidebarMaterial().ignoresSafeArea() }
    }
}
