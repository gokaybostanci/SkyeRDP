import Foundation
import GlassActCore
import GlassActSession
import UIKit

enum RDPClipboardText {
    static let maximumBytes = 2 * 1024 * 1024
    static func encode(_ text: String) -> Data? {
        guard !text.contains("\0") else { return nil }
        let windows = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        guard var data = windows.data(using: .utf16LittleEndian), data.count + 2 <= maximumBytes else { return nil }
        data.append(contentsOf: [0, 0])
        return data
    }
    static func decode(_ data: Data) -> String? {
        guard data.count >= 2, data.count <= maximumBytes, data.count % 2 == 0 else { return nil }
        let bytes = [UInt8](data)
        guard let end = stride(from: 0, to: bytes.count, by: 2).first(where: { bytes[$0] == 0 && bytes[$0 + 1] == 0 }),
              let text = String(data: Data(bytes[..<end]), encoding: .utf16LittleEndian) else { return nil }
        return text.replacingOccurrences(of: "\r\n", with: "\n")
    }
}

/// A picture as Windows keeps one on its clipboard (CF_DIB): a 40-byte BITMAPINFOHEADER, then 32-bit BGRA rows,
/// bottom row first.
enum RDPClipboardImage {
    static let maximumBytes = 40 * 1024 * 1024
    /// Longest side sent: a larger picture is scaled down to it. A phone photo is 4032 × 3024, which as a DIB
    /// (4 bytes a pixel) is 48 MB: over the limit, and slow to hand to Windows. 2560 keeps it under 20 MB.
    static let maximumSide: CGFloat = 2560

    static func encode(_ image: UIImage) -> Data? {
        guard var cg = image.cgImage ?? render(image) else { return nil }
        let longest = CGFloat(max(cg.width, cg.height))
        if longest > maximumSide, let smaller = scaled(cg, by: maximumSide / longest) { cg = smaller }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, 40 + w * h * 4 <= maximumBytes else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        // Alpha first, little-endian: the bytes in memory are B G R A, as a 32-bit DIB's.
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Transparent parts become white, as most Windows apps show a pasted picture on white.
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var data = Data(capacity: 40 + pixels.count)
        func le32(_ v: Int32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func le16(_ v: Int16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        le32(40); le32(Int32(w)); le32(Int32(h)); le16(1); le16(32)
        le32(0)                         // BI_RGB
        le32(Int32(pixels.count)); le32(2835); le32(2835); le32(0); le32(0)
        // CGContext rows run top to bottom in memory; a DIB with a positive height runs bottom to top.
        let row = w * 4
        for y in stride(from: h - 1, through: 0, by: -1) {
            pixels.withUnsafeBufferPointer { data.append(contentsOf: $0[(y * row)..<((y + 1) * row)]) }
        }
        return data
    }

    /// A CF_DIB from Windows: 24 or 32 bits a pixel, uncompressed or with the usual masks; else nil.
    static func decode(_ data: Data) -> UIImage? {
        let b = [UInt8](data)
        guard b.count >= 40, b.count <= maximumBytes else { return nil }
        func u32(_ o: Int) -> UInt32 { UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        let header = Int(u32(0))
        let width = Int(Int32(bitPattern: u32(4)))
        let rawHeight = Int(Int32(bitPattern: u32(8)))
        let bits = u16(14), compression = u32(16)
        let colors = Int(u32(32))
        guard header >= 40, width > 0, rawHeight != 0, bits == 24 || bits == 32,
              compression == 0 || compression == 3 else { return nil }
        let height = abs(rawHeight)
        let masks = compression == 3 && header == 40 ? 12 : 0
        let offset = header + masks + colors * 4
        let stride = ((width * bits + 31) / 32) * 4
        guard width <= 16384, height <= 16384, offset + stride * height <= b.count else { return nil }
        let bpp = bits / 8
        // A 32-bit picture whose alpha is all zero (most of them) is opaque.
        var alphaUsed = false
        if bits == 32 {
            outer: for y in 0..<height {
                let r = offset + y * stride
                for x in 0..<width where b[r + x * 4 + 3] != 0 { alphaUsed = true; break outer }
            }
        }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let src = offset + (rawHeight > 0 ? height - 1 - y : y) * stride
            let dst = y * width * 4
            for x in 0..<width {
                let p = src + x * bpp
                rgba[dst + x * 4] = b[p + 2]
                rgba[dst + x * 4 + 1] = b[p + 1]
                rgba[dst + x * 4 + 2] = b[p]
                rgba[dst + x * 4 + 3] = bits == 32 && alphaUsed ? b[p + 3] : 255
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func render(_ image: UIImage) -> CGImage? {
        let f = UIGraphicsImageRendererFormat(); f.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: f).image { _ in image.draw(at: .zero) }.cgImage
    }

    private static func scaled(_ cg: CGImage, by k: CGFloat) -> CGImage? {
        let w = max(1, Int(CGFloat(cg.width) * k)), h = max(1, Int(CGFloat(cg.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

/// What goes on a clipboard: text or a picture.
enum RDPClipItem {
    case text(String)
    case image(UIImage)
}

/// UIKit stays on the main actor. Remote writes are tagged by change count to prevent echo loops.
@MainActor
final class RDPPhoneClipboard {
    private let board: UIPasteboard
    private var observedCount: Int
    private var receiving = false
    init(board: UIPasteboard = .general) {
        self.board = board
        observedCount = board.changeCount
    }
    func receive(_ text: String) {
        receiving = true
        defer { receiving = false }
        board.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        observedCount = board.changeCount
    }

    /// A picture copied on the PC, put on this phone's clipboard to paste anywhere.
    func receive(image: UIImage) {
        receiving = true
        defer { receiving = false }
        guard let png = image.pngData() else { return }
        board.setItems([["public.png": png]], options: [.localOnly: true])
        observedCount = board.changeCount
    }

    /// What the phone's clipboard holds now, read when the person asks to send it: a picture first, else text.
    func current() -> RDPClipItem? {
        observedCount = board.changeCount
        if board.hasImages, let image = board.image { return .image(image) }
        if board.hasStrings, let text = board.string { return .text(text) }
        return nil
    }
    func changedText(automatic: Bool) -> String? {
        guard !receiving, board.changeCount != observedCount else { return nil }
        observedCount = board.changeCount
        guard automatic, board.hasStrings, ClipboardSync.mayShare(types: board.types) else { return nil }
        return board.string
    }
}
