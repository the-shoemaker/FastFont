import AppKit
import FastFontCore
import SwiftUI

/// Where to go on when the real font is neither in the library nor at Google: fonts from other shops that come close, and websites that know even more.
struct Elsewhere: View {
    private var finder: FontFinder { .shared }

    /// They take a picture that is pasted or dropped, without an account.
    private static let sites: [(name: String, url: String)] = [("WhatTheFont", "https://www.myfonts.com/pages/whatthefont"), ("WhatFontIs", "https://www.whatfontis.com"), ("Font Identifier", "https://www.fontsquirrel.com/matcherator")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(finder.isSure ? "Not the Right One?" : "Find the Real One").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            let offers = finder.isSure ? [] : (finder.found?.elsewhere ?? []).filter { $0.closeness == .similar }.prefix(3)
            if !offers.isEmpty {
                VStack(spacing: 0) { ForEach(Array(offers.enumerated()), id: \.element.id) { i, m in if i > 0 { Divider().padding(.leading, 14) }; if case .offer(let o) = m.font { OfferRow(offer: o) } } }.partCard()
                Text("These fonts from other shops come closest. FastFont can’t show them, but the link takes you there.").foregroundStyle(.secondary).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("These websites know many more fonts that are sold. A click opens one and puts the cut-out text on the clipboard: paste it there, or drag it over from above.").foregroundStyle(.secondary).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Flow(gap: 8) { ForEach(Self.sites, id: \.name) { s in Button { open(s.url) } label: { HStack(spacing: 5) { Text(verbatim: s.name); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary) } } } }
            }
        }
    }
    static func copy() {
        guard let cut = FontFinder.shared.cut else { return }
        let p = NSPasteboard.general; p.clearContents()
        p.writeObjects([NSImage(cgImage: cut, size: NSSize(width: cut.width, height: cut.height))])
    }
    private func open(_ url: String) {
        Self.copy()
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
        Library.shared.notice = .init(text: String(localized: "The cut-out text is on the clipboard"))
    }
}

/// A font that isn't here, with the place where it can be had.
struct OfferRow: View {
    let offer: FontSpotter.Offer
    var isBig = false, isSame = false
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: offer.name).font(.system(size: isBig ? 15 : 13, weight: .semibold)).lineLimit(1)
                Text(verbatim: offer.shop).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            if isSame { Label("Same letters", systemImage: "checkmark.circle.fill").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.green).labelStyle(.titleAndIcon).fixedSize() }
            Link(destination: offer.page) { HStack(spacing: 5) { Text("Get It"); Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)) } }.buttonStyle(.bordered).tip("Open \(offer.shop) in the browser")
        }
        .padding(.horizontal, 14).padding(.vertical, isBig ? 14 : 9)
        .contextMenu { Button("Copy Name", systemImage: "doc.on.doc") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(offer.name, forType: .string) } }
        .accessibilityElement(children: .contain).accessibilityLabel(offer.name)
    }
}
