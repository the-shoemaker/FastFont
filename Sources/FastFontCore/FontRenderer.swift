import CoreGraphics
import CoreText
import Foundation

/// Where a preview gets its font from.
public enum FontSample: Hashable, Sendable {
    case face(FontFace)
    case google(GoogleFamily)
    /// One of its styles, such as "700i".
    case googleStyle(GoogleFamily, String)
}

public struct PreviewImage: @unchecked Sendable {
    public let image: CGImage, size: CGSize
    /// Has colours of its own. Otherwise it is only a shape that is drawn in the colour of text.
    public let isColour: Bool
}

/// Draws previews on all cores. They are shapes without a colour, so light, dark and selected use the same one.
public final class FontRenderer: Sendable {
    public struct Request: Hashable, Sendable {
        public var sample: FontSample, text: String, size: Double, width: Double, lines: Int, scale: Double, isDark: Bool
        public init(_ sample: FontSample, text: String, size: Double, width: Double, lines: Int = 1, scale: Double = 2, isDark: Bool = false) {
            // Rounded up, so that changing the width of the window doesn't draw everything again.
            self.sample = sample; self.text = text; self.size = size; self.width = (width / 64).rounded(.up) * 64; self.lines = lines; self.scale = scale
            if case .face(let f) = sample, f.hasColour { self.isDark = isDark } else { self.isDark = false }
        }
    }
    private final class Box: NSObject { let request: Request; init(_ r: Request) { request = r }
        override var hash: Int { request.hashValue }
        override func isEqual(_ other: Any?) -> Bool { (other as? Box)?.request == request }
    }
    private final class Made: Sendable { let preview: PreviewImage; init(_ p: PreviewImage) { preview = p } }

    // NSCache does its own locking.
    nonisolated(unsafe) private let cache = NSCache<Box, Made>()
    private let google: GooglePreviews
    private let gate = Gate(limit: max(2, ProcessInfo.processInfo.activeProcessorCount - 2))

    public init(google: GooglePreviews, limit: Int = 80 << 20) { self.google = google; cache.totalCostLimit = limit }

    public func ready(_ request: Request) -> PreviewImage? { cache.object(forKey: Box(request))?.preview }
    public func forget() { cache.removeAllObjects() }

    public func draw(_ request: Request) async throws -> PreviewImage {
        if let ready = ready(request) { return ready }
        let loaded: LoadedFont?
        switch request.sample {
        case .google(let family): loaded = try await google.font(for: family, text: request.text)
        case .googleStyle(let family, let style): loaded = await google.fonts(for: [(family, style)], letters: request.text)[0]; if loaded == nil { try Task.checkCancellation(); throw GoogleFontsError.unreachable }
        case .face: loaded = nil
        }
        try await gate.enter()
        defer { gate.leave() }
        try Task.checkCancellation()
        let made = try await Task.detached(priority: .userInitiated) {
            let from: CTFontDescriptor
            if let loaded { from = loaded.descriptor } else if case .face(let face) = request.sample, let own = Self.descriptor(face) { from = own } else { throw GoogleFontsError.badFile("") }
            guard let image = Self.image(from, request) else { throw GoogleFontsError.badFile("") }
            return image
        }.value
        cache.setObject(Made(made), forKey: Box(request), cost: made.image.bytesPerRow * made.image.height)
        return made
    }

    public static func descriptor(_ face: FontFace) -> CTFontDescriptor? {
        guard let all = CTFontManagerCreateFontDescriptorsFromURL(face.url as CFURL) as? [CTFontDescriptor], all.indices.contains(face.faceIndex) else { return nil }
        return all[face.faceIndex]
    }

    static func image(_ descriptor: CTFontDescriptor, _ r: Request) -> PreviewImage? {
        let font = CTFontCreateWithFontDescriptor(descriptor, r.size, nil)
        let isColour = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
        var breaking = r.lines == 1 ? CTLineBreakMode.byClipping : .byWordWrapping
        let style = withUnsafePointer(to: &breaking) { p in CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: MemoryLayout<CTLineBreakMode>.size, value: p)], 1) }
        let colour = CGColor(gray: isColour && r.isDark ? 1 : 0, alpha: 1)
        let text = NSAttributedString(string: r.lines == 1 ? r.text.replacingOccurrences(of: "\n", with: " ") : r.text, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): colour, .init(kCTParagraphStyleAttributeName as String): style])
        var lines: [CTLine] = []
        if r.lines == 1 { lines = [CTLineCreateWithAttributedString(text)] } else {
            let setter = CTTypesetterCreateWithAttributedString(text)
            var at = 0
            while at < text.length, lines.count < r.lines {
                let n = CTTypesetterSuggestLineBreak(setter, at, r.width)
                guard n > 0 else { break }
                lines.append(CTTypesetterCreateLine(setter, CFRange(location: at, length: n))); at += n
            }
        }
        // Some fonts claim absurd heights. What is really drawn counts, within reason.
        var up = min(CTFontGetAscent(font), r.size * 1.6), down = min(CTFontGetDescent(font), r.size * 0.9), left = 0.0, right = 1.0
        for line in lines {
            let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard !b.isNull, !b.isInfinite else { continue }
            up = max(up, min(b.maxY, r.size * 2)); down = max(down, min(-b.minY, r.size * 1.2)); left = max(left, min(-b.minX, r.size * 0.5)); right = max(right, min(b.maxX, r.width))
        }
        let step = r.lines == 1 ? up + down : max(up + down, r.size * 1.15)
        let size = CGSize(width: ceil(min(left + right + 1, r.width)), height: ceil(step * Double(max(lines.count, 1))))
        let w = Int(size.width * r.scale), h = Int(size.height * r.scale)
        guard w > 0, h > 0, w * h < 60_000_000 else { return nil }
        let context = isColour
            ? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            : CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        guard let context else { return nil }
        context.scaleBy(x: r.scale, y: r.scale)
        context.setAllowsFontSmoothing(false)
        for (i, line) in lines.enumerated() {
            context.textPosition = CGPoint(x: left, y: size.height - Double(i) * step - up)
            CTLineDraw(line, context)
        }
        return context.makeImage().map { PreviewImage(image: $0, size: size, isColour: isColour) }
    }
}

/// Lets only so many in at a time, the newest first, because that is what is on screen.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock(); private var free: Int; private var waiting: [(UUID, CheckedContinuation<Void, Error>)] = []
    init(limit: Int) { free = limit }
    func enter() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); c.resume(throwing: CancellationError()) }
                else if free > 0 { free -= 1; lock.unlock(); c.resume() } else { waiting.append((id, c)); lock.unlock() }
            }
        } onCancel: {
            lock.lock()
            let i = waiting.firstIndex { $0.0 == id }, c = i.map { waiting.remove(at: $0).1 }
            lock.unlock()
            c?.resume(throwing: CancellationError())
        }
    }
    func leave() {
        lock.lock()
        if let next = waiting.popLast() { lock.unlock(); next.1.resume() } else { free += 1; lock.unlock() }
    }
}
