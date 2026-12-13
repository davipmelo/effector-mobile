import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pixels handed to the engine: 8-bit RGBA, sRGB, orientation applied.
struct DecodedPhoto {
    var rgba: Data
    var width: Int
    var height: Int
    var taken: CaptureDate?
    /// EXIF `DateTimeOriginal` as written in the file (goes into exported JPEGs).
    var takenText: String?
}

enum ImageBridge {
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Decodes a HEIC/JPEG with ImageIO: long side at most `maxSide` (nil = full size), EXIF
    /// orientation applied, converted from Display P3 (or any profile) to sRGB.
    static func decode(_ data: Data, maxSide: Int?) throws -> DecodedPhoto {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { throw BridgeError.unreadable }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let side = maxSide.map { min($0, max(w, h)) } ?? max(w, h)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(side, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { throw BridgeError.unreadable }
        let (rgba, iw, ih) = try rgbaPixels(of: img)
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        return DecodedPhoto(rgba: rgba, width: iw, height: ih, taken: captureDate(props), takenText: exif?[kCGImagePropertyExifDateTimeOriginal] as? String)
    }

    /// Pixel size with the orientation applied, without decoding.
    static func pixelSize(_ data: Data) -> CGSize? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let o = props[kCGImagePropertyOrientation] as? Int ?? 1
        return o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// Draws the image into an 8-bit sRGB context (this is where P3 → sRGB happens).
    static func rgbaPixels(of img: CGImage) throws -> (Data, Int, Int) {
        let (w, h) = (img.width, img.height)
        var data = Data(count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw BridgeError.unreadable }
        return (data, w, h)
    }

    static func captureDate(_ props: [CFString: Any]) -> CaptureDate? {
        guard let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        // "YYYY:MM:DD HH:MM:SS"
        let n = s.split(whereSeparator: { $0 == ":" || $0 == " " }).compactMap { Int($0) }
        guard n.count == 6 else { return nil }
        return CaptureDate(year: Int32(n[0]), month: UInt32(n[1]), day: UInt32(n[2]), hour: UInt32(n[3]), minute: UInt32(n[4]), second: UInt32(n[5]))
    }

    /// A rendered frame as a CGImage (sRGB).
    static func cgImage(_ f: Frame) -> CGImage? {
        guard let provider = CGDataProvider(data: f.rgba as CFData) else { return nil }
        return CGImage(width: Int(f.width), height: Int(f.height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(f.width) * 4,
                       space: srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// JPEG, sRGB, no rotation tag, no location; the capture date when known.
    static func jpeg(_ img: CGImage, quality: Double = 0.92, takenText: String? = nil) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { throw BridgeError.encode }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let takenText {
            props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: takenText, kCGImagePropertyExifDateTimeDigitized: takenText]
        }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw BridgeError.encode }
        return out as Data
    }

    enum BridgeError: LocalizedError {
        case unreadable, encode
        var errorDescription: String? {
            switch self {
            case .unreadable: "This photo could not be opened."
            case .encode: "The image could not be saved."
            }
        }
    }
}
