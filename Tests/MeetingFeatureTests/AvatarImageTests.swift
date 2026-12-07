import CoreGraphics
import Foundation
import ImageIO
@testable import MeetingFeature
import Testing
import UniformTypeIdentifiers

@Suite struct AvatarImageTests {
    let landscape = CGSize(width: 800, height: 400)

    @Test func 始めは短い辺がちょうど枠を埋め真ん中を切り抜く() {
        let rect = AvatarImage.Crop().rect(image: landscape, viewport: 240)
        #expect(rect == CGRect(x: 200, y: 0, width: 400, height: 400))
    }

    @Test func 大きくすると切り抜く範囲が狭くなり動かした方の反対を切り抜く() {
        let zoomed = AvatarImage.Crop(zoom: 2).rect(image: landscape, viewport: 240)
        #expect(zoomed == CGRect(x: 300, y: 100, width: 200, height: 200))
        // 画像を右に 60 点動かすと、左寄りを切り抜く（倍率 240/400×2 = 1.2 なので 50 ピクセル）
        let moved = AvatarImage.Crop(zoom: 2, offset: CGSize(width: 60, height: 0)).rect(image: landscape, viewport: 240)
        #expect(moved == CGRect(x: 250, y: 100, width: 200, height: 200))
    }

    @Test func 枠からはみ出すほど動かしても画像の外は切り抜かない() {
        let crop = AvatarImage.Crop(zoom: 9, offset: CGSize(width: 10_000, height: -10_000)).clamped(image: landscape, viewport: 240)
        #expect(crop.zoom == AvatarImage.maxZoom)
        let rect = crop.rect(image: landscape, viewport: 240)
        #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= landscape.width && rect.maxY <= landscape.height)
        #expect(abs(rect.width - rect.height) < 0.001)
        let small = AvatarImage.Crop(zoom: 0.2).clamped(image: landscape, viewport: 240)
        #expect(small.zoom == 1)
        #expect(small.offset.width <= 120)
    }

    @Test func 書き出しは256四方のJPEGで撮影場所などの付帯情報を残さない() throws {
        let source = try Self.photoWithGPS(width: 640, height: 480)
        // 元の写真には撮影場所と機種が入っている
        let original = try #require(CGImageSourceCreateWithData(source as CFData, nil))
        let originalProps = try #require(CGImageSourceCopyPropertiesAtIndex(original, 0, nil) as? [CFString: Any])
        #expect(originalProps[kCGImagePropertyGPSDictionary] != nil)

        let image = try AvatarImage.load(source)
        let jpeg = try AvatarImage.render(image, crop: AvatarImage.Crop(zoom: 1.5), viewport: 240)
        let output = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        #expect(CGImageSourceGetType(output) as String? == UTType.jpeg.identifier)
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(output, 0, nil) as? [CFString: Any])
        #expect(props[kCGImagePropertyPixelWidth] as? Int == AvatarImage.side)
        #expect(props[kCGImagePropertyPixelHeight] as? Int == AvatarImage.side)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFModel] == nil)
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(jpeg.count < 100_000)
    }

    @Test func 読めない中身と大きすぎるものは断る() {
        #expect(throws: AvatarImage.Failure.unreadable) { try AvatarImage.load(Data("not an image".utf8)) }
        #expect(throws: AvatarImage.Failure.tooLarge) { try AvatarImage.load(Data(count: AvatarImage.maxFileBytes + 1)) }
    }

    @Test func 写真の向きを直して読む() throws {
        // 横長に保存し、向き 6（右に 90 度）を付けた写真は縦長として読む
        let rotated = try Self.photoWithGPS(width: 300, height: 200, orientation: 6)
        let image = try AvatarImage.load(rotated)
        #expect(image.width == 200)
        #expect(image.height == 300)
    }

    static func photoWithGPS(width: Int, height: Int, orientation: Int = 1) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.68, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 139.76, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test Phone"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:07 10:00:00"],
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
