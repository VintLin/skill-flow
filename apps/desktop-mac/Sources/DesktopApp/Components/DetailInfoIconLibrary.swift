import AppKit
import Foundation

enum DetailInfoIconLibrary {
    enum Icon: String {
        case version = "detail-info-version.svg"
        case wordCount = "detail-info-word-count.svg"
    }

    nonisolated(unsafe) private static let cache = NSCache<NSString, NSImage>()
    private static let directories = makeResourceDirectories()

    static func image(for icon: Icon) -> NSImage? {
        let fileName = icon.rawValue
        let cacheKey = fileName as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        for directory in directories {
            let url = directory.appendingPathComponent(fileName)
            if let image = NSImage(contentsOf: url) {
                cache.setObject(image, forKey: cacheKey)
                return image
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
            subdirectory: "DetailIcons",
            bundle: DesktopResourceLocator.runtimeResourceBundle(),
            sourceRoot: sourceDirectory
        )
    }
}
