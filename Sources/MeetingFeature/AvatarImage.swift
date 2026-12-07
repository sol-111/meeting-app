import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 自分のアイコンの画像の処理。選んだ画像を読み（写真の向きを直し、大きすぎる画像は縮めて読む）、
/// 正方形に切り抜いて 256×256 の JPEG にする。書き出す JPEG には撮影場所（GPS）・撮影日時・機種などの付帯情報を入れない
public enum AvatarImage {
    /// 書き出す一辺（ピクセル）
    public static let side = 256
    public static let quality = 0.82
    /// これより大きいファイルは読まない
    public static let maxFileBytes = 50 * 1024 * 1024
    /// 切り抜きの画面に読むときの長辺の上限（重い写真でも軽く扱う）
    public static let workingMaxPixels = 2048
    public static let maxZoom: CGFloat = 4

    public enum Failure: Error, Equatable, Sendable {
        case tooLarge
        case unreadable
        case encode
    }

    /// 画像を読む。向き（EXIF の Orientation）を直し、長辺を `workingMaxPixels` までに縮める
    public static func load(_ url: URL) throws(Failure) -> CGImage {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxFileBytes else { throw .tooLarge }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw .unreadable }
        return try image(from: source)
    }

    public static func load(_ data: Data) throws(Failure) -> CGImage {
        guard data.count <= maxFileBytes else { throw .tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw .unreadable }
        return try image(from: source)
    }

    private static func image(from source: CGImageSource) throws(Failure) -> CGImage {
        guard CGImageSourceGetCount(source) > 0 else { throw .unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: workingMaxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), image.width > 0, image.height > 0 else {
            throw .unreadable
        }
        return image
    }

    /// 切り抜きの画面のようす。`zoom` は 1（短い辺がちょうど枠に収まる）〜 `maxZoom`。
    /// `offset` は枠の中心から見た画像の中心のずれ（画面の点。右・下が正）
    public struct Crop: Equatable, Sendable {
        public var zoom: CGFloat
        public var offset: CGSize

        public init(zoom: CGFloat = 1, offset: CGSize = .zero) {
            self.zoom = zoom
            self.offset = offset
        }

        /// 枠の一辺 `viewport` で、`image` の大きさの画像を表示するときの倍率（短い辺が枠を埋める × zoom）
        public static func scale(image: CGSize, viewport: CGFloat, zoom: CGFloat) -> CGFloat {
            let short = min(image.width, image.height)
            guard short > 0, viewport > 0 else { return 1 }
            return viewport / short * min(max(zoom, 1), maxZoom)
        }

        /// 画像が枠を必ず覆うように、倍率とずれを収める
        public func clamped(image: CGSize, viewport: CGFloat) -> Crop {
            let zoom = min(max(zoom, 1), AvatarImage.maxZoom)
            let scale = Self.scale(image: image, viewport: viewport, zoom: zoom)
            let limitX = max(0, (image.width * scale - viewport) / 2)
            let limitY = max(0, (image.height * scale - viewport) / 2)
            return Crop(
                zoom: zoom,
                offset: CGSize(width: min(max(offset.width, -limitX), limitX), height: min(max(offset.height, -limitY), limitY))
            )
        }

        /// 切り抜く正方形（画像のピクセル。左上が原点）
        public func rect(image: CGSize, viewport: CGFloat) -> CGRect {
            let crop = clamped(image: image, viewport: viewport)
            let scale = Self.scale(image: image, viewport: viewport, zoom: crop.zoom)
            let side = min(viewport / scale, min(image.width, image.height))
            let centerX = image.width / 2 - crop.offset.width / scale
            let centerY = image.height / 2 - crop.offset.height / scale
            let x = min(max(centerX - side / 2, 0), image.width - side)
            let y = min(max(centerY - side / 2, 0), image.height - side)
            return CGRect(x: x, y: y, width: side, height: side)
        }
    }

    /// 切り抜いて `side`×`side` の JPEG にする（付帯情報なし）
    public static func render(_ image: CGImage, crop: Crop, viewport: CGFloat) throws(Failure) -> Data {
        let size = CGSize(width: image.width, height: image.height)
        let rect = crop.rect(image: size, viewport: viewport).integral
        guard let cropped = image.cropping(to: rect) else { throw .encode }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw .encode }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let output = context.makeImage() else { throw .encode }
        return try jpeg(output)
    }

    /// 新しく描いた画像だけを書くので、元の写真の EXIF・GPS・TIFF の情報は入らない
    static func jpeg(_ image: CGImage) throws(Failure) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw .encode }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .encode }
        return data as Data
    }
}
