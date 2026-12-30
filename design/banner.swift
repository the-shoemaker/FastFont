// Makes the banner of the README and the picture GitHub shows when somebody shares the link.
//   xcrun swift design/banner.swift
import AppKit
import SwiftUI

func picture(_ path: String) -> Image { Image(nsImage: NSImage(contentsOfFile: path)!) }

struct Banner: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.05, green: 0.13, blue: 0.12), Color(red: 0.08, green: 0.2, blue: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.95, green: 0.45, blue: 0.24).opacity(0.38), .clear], center: UnitPoint(x: 0.78, y: 0.35), startRadius: 0, endRadius: 520)
            picture("docs/screenshots/main.png").resizable().interpolation(.high).scaledToFit().frame(width: 900)
                .shadow(color: .black.opacity(0.45), radius: 40, y: 20).offset(x: 540, y: 92)
            VStack(alignment: .leading, spacing: 0) {
                picture("assets/icon.png").resizable().interpolation(.high).frame(width: 104, height: 104).shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                Text("FastFont").font(.system(size: 76, weight: .bold)).padding(.top, 26)
                Text("All your fonts in one place.\nOn when you need them.").font(.system(size: 30, weight: .medium)).lineSpacing(5).opacity(0.85).padding(.top, 10)
                Text("Free font manager for the Mac").font(.system(size: 21)).opacity(0.6).padding(.top, 26)
            }
            .foregroundStyle(Color(red: 0.97, green: 0.94, blue: 0.89)).padding(.leading, 72).frame(height: 640)
        }
        .frame(width: 1280, height: 640).clipped().environment(\.colorScheme, .dark)
    }
}

MainActor.assumeIsolated {
    for (scale, name, kind) in [(2.0, "docs/banner.jpg", NSBitmapImageRep.FileType.jpeg), (1.0, "design/social.jpg", .jpeg)] {
        let r = ImageRenderer(content: Banner()); r.scale = scale; r.isOpaque = true
        try! NSBitmapImageRep(cgImage: r.cgImage!).representation(using: kind, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: name))
    }
}
