import AppKit
import Foundation

enum GroupMetadataIconLibrary {
    enum Icon: String {
        case skills = "group-metadata-skills.svg"
        case download = "group-metadata-download.svg"
        case star = "group-metadata-star.svg"
        case github = "group-metadata-github.svg"
        case localFile = "group-metadata-local-file.svg"
    }

    nonisolated(unsafe) private static let cache = NSCache<NSString, NSImage>()
    private static let directories = makeResourceDirectories()

    private static func rasterizedTemplateImage(from source: NSImage, pointSize: CGFloat) -> NSImage {
        let scale: CGFloat = 2.0
        let pixelSize = max(1, Int(ceil(pointSize * scale)))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: pixelSize,
                  height: pixelSize,
                  bitsPerComponent: 8,
                  bytesPerRow: pixelSize * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            source.isTemplate = true
            return source
        }
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        source.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = context.makeImage() else {
            source.isTemplate = true
            return source
        }
        let bitmap = NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
        bitmap.isTemplate = true
        return bitmap
    }

    static func image(for icon: Icon) -> NSImage? {
        let fileName = icon.rawValue
        let cacheKey = fileName as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        for directory in directories {
            let url = directory.appendingPathComponent(fileName)
            if let source = NSImage(contentsOf: url) {
                let rasterized = rasterizedTemplateImage(from: source, pointSize: 12)
                cache.setObject(rasterized, forKey: cacheKey)
                return rasterized
            }
        }

        return nil
    }

    private static func makeResourceDirectories() -> [URL] {
        let sourceDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources")
        return DesktopResourceLocator.resourceDirectories(
            subdirectory: "GroupCardIcons",
            bundle: DesktopResourceLocator.runtimeResourceBundle(),
            sourceRoot: sourceDirectory
        )
    }
}
