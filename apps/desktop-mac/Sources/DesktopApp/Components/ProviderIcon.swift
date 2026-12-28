import AppKit
import Foundation
import SwiftUI

enum ProviderIconRenderStyle: Equatable, Sendable {
    case fullColor
    case monochrome
}

struct ProviderIconRenderAsset {
    let image: NSImage
    let usesTemplateRendering: Bool
    let style: ProviderIconRenderStyle

    var isFullColor: Bool {
        style == .fullColor
    }
}

@MainActor
enum ProviderIconLibrary {
    private static let iconKeyOrder: [String] = [
        "openai",
        "gemini-color",
        "deepseek-color",
        "xai",
        "kimi",
        "zhipu-color",
        "zai",
        "minimax-color",
        "stepfun-color",
        "mimocode",
        "longcat",
        "baiducloud-color",
        "tencentcloud-color",
        "huaweicloud-color",
        "volcengine-color",
        "qwen-color",
        "bailian-color",
        "mistral-color",
        "groq",
        "openrouter",
        "siliconcloud-color",
        "modelscope-color",
        "together-color",
        "fireworks-color",
        "nvidia-color",
        "aihubmix-color",
        "ai302-color",
        "cherryin-color",
        "ollama",
        "lmstudio",
        "omlx",
        "magpie",
    ]

    private static let iconFileNames: [String: String] = Dictionary(
        uniqueKeysWithValues: iconKeyOrder.map { ($0, "provider-\($0).svg") }
    )

    // Note: stepfun-color.svg in Magpie is pure fill="#000", so treat it as monochrome
    // to ensure crisp adaptive foreground contrast in both light and dark modes.
    private static let fullColorIconKeys: Set<String> = [
        "gemini-color",
        "deepseek-color",
        "zhipu-color",
        "minimax-color",
        "baiducloud-color",
        "tencentcloud-color",
        "huaweicloud-color",
        "volcengine-color",
        "qwen-color",
        "bailian-color",
        "mistral-color",
        "siliconcloud-color",
        "modelscope-color",
        "together-color",
        "fireworks-color",
        "nvidia-color",
        "aihubmix-color",
        "ai302-color",
        "cherryin-color",
    ]

    private static let presetToIconKey: [String: String] = [
        "openai": "openai",
        "google": "gemini-color",
        "gemini": "gemini-color",
        "deepseek": "deepseek-color",
        "xai": "xai",
        "moonshot": "kimi",
        "moonshot-cn": "kimi",
        "kimi": "kimi",
        "kimi-code": "kimi",
        "kimi-code-cn": "kimi",
        "zhipu": "zhipu-color",
        "zai": "zai",
        "minimax": "minimax-color",
        "minimax-cn": "minimax-color",
        "stepfun": "stepfun-color",
        "stepfun-cn": "stepfun-color",
        "xiaomi": "mimocode",
        "mimocode": "mimocode",
        "longcat": "longcat",
        "baidu-qianfan": "baiducloud-color",
        "baiducloud": "baiducloud-color",
        "tencent-cloud": "tencentcloud-color",
        "tencentcloud": "tencentcloud-color",
        "huaweicloud": "huaweicloud-color",
        "volcengine": "volcengine-color",
        "qwen": "qwen-color",
        "qwen-cn": "qwen-color",
        "bailian-token-plan": "bailian-color",
        "qwen-token-plan": "bailian-color",
        "alibaba-token-plan": "bailian-color",
        "bailian": "bailian-color",
        "mistral": "mistral-color",
        "groq": "groq",
        "ollama-cloud": "ollama",
        "ollama": "ollama",
        "openrouter": "openrouter",
        "siliconflow": "siliconcloud-color",
        "siliconcloud": "siliconcloud-color",
        "modelscope": "modelscope-color",
        "together": "together-color",
        "fireworks": "fireworks-color",
        "nvidia": "nvidia-color",
        "aihubmix": "aihubmix-color",
        "302ai": "ai302-color",
        "ai302": "ai302-color",
        "cherryin": "cherryin-color",
        "lmstudio": "lmstudio",
        "omlx": "omlx",
        "magpie": "magpie",
    ]

    private struct RenderAssetCacheKey: Hashable {
        let iconKey: String
        let rgba: UInt32
        let cropToVisibleBounds: Bool
    }

    private static let baseCache = NSCache<NSString, NSImage>()
    private static let cachedResourceDirectories = resourceDirectories()
    private static var renderAssetCache: [RenderAssetCacheKey: ProviderIconRenderAsset] = [:]
    private static var missingFileNames = Set<String>()

    private static let lightForegroundNSColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0)
    private static let darkForegroundNSColor = NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1.0)

    static let allIconKeys: [String] = iconKeyOrder

    static func resolveIconKey(iconKey: String? = nil, presetId: String? = nil) -> String? {
        if let iconKey {
            let normalized = iconKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if iconFileNames[normalized] != nil {
                return normalized
            }
        }
        if let presetId {
            let normalized = presetId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let mapped = presetToIconKey[normalized], iconFileNames[mapped] != nil {
                return mapped
            }
            if iconFileNames[normalized] != nil {
                return normalized
            }
        }
        return nil
    }

    static func fileName(for iconKey: String) -> String? {
        iconFileNames[iconKey.lowercased()]
    }

    static func renderStyle(for iconKey: String) -> ProviderIconRenderStyle? {
        let normalized = iconKey.lowercased()
        guard iconFileNames[normalized] != nil else {
            return nil
        }
        return fullColorIconKeys.contains(normalized) ? .fullColor : .monochrome
    }

    static func image(for iconKey: String) -> NSImage? {
        let normalized = iconKey.lowercased()
        guard let fileName = iconFileNames[normalized] else {
            return nil
        }
        if let cached = baseCache.object(forKey: fileName as NSString) {
            return cached
        }
        if missingFileNames.contains(fileName) {
            return nil
        }

        for directory in cachedResourceDirectories {
            let url = directory.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path),
               let image = IconBitmapRenderer.loadImage(from: url) {
                baseCache.setObject(image, forKey: fileName as NSString)
                return image
            }
        }

        missingFileNames.insert(fileName)
        return nil
    }

    static func renderAsset(
        iconKey: String? = nil,
        presetId: String? = nil,
        theme: DesktopThemeMode,
        cropToVisibleBounds: Bool = false
    ) -> ProviderIconRenderAsset? {
        let foreground = theme == .dark ? darkForegroundNSColor : lightForegroundNSColor
        return renderAsset(
            iconKey: iconKey,
            presetId: presetId,
            foreground: foreground,
            cropToVisibleBounds: cropToVisibleBounds
        )
    }

    static func renderAsset(
        iconKey: String? = nil,
        presetId: String? = nil,
        foreground: NSColor,
        cropToVisibleBounds: Bool = false
    ) -> ProviderIconRenderAsset? {
        guard
            let resolvedKey = resolveIconKey(iconKey: iconKey, presetId: presetId),
            let style = renderStyle(for: resolvedKey)
        else {
            return nil
        }

        let effectiveRGBA: UInt32 = style == .fullColor
            ? 0
            : IconBitmapRenderer.quantizedRGBA(foreground)

        let cacheKey = RenderAssetCacheKey(
            iconKey: resolvedKey,
            rgba: effectiveRGBA,
            cropToVisibleBounds: cropToVisibleBounds
        )
        if let cached = renderAssetCache[cacheKey] {
            return cached
        }

        guard let baseImage = image(for: resolvedKey) else {
            return nil
        }

        let renderedImage: NSImage?
        switch style {
        case .fullColor:
            renderedImage = IconBitmapRenderer.renderFullColor(
                baseImage,
                cropToVisibleBounds: cropToVisibleBounds
            )
        case .monochrome:
            renderedImage = IconBitmapRenderer.renderTintedMask(
                baseImage,
                tint: foreground,
                cropToVisibleBounds: cropToVisibleBounds
            )
        }

        guard let finalImage = renderedImage else {
            return nil
        }

        let asset = ProviderIconRenderAsset(
            image: finalImage,
            usesTemplateRendering: false,
            style: style
        )
        renderAssetCache[cacheKey] = asset
        return asset
    }

    private static func resourceDirectories() -> [URL] {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources")
        return DesktopResourceLocator.resourceDirectories(
            subdirectory: "ProviderIcons",
            bundle: DesktopResourceLocator.runtimeResourceBundle(),
            sourceRoot: sourceRoot
        )
    }
}

struct ProviderIconView: View {
    let iconKey: String?
    let presetId: String?
    let size: CGFloat
    let theme: DesktopThemeMode
    let fallbackSymbol: String

    init(
        iconKey: String? = nil,
        presetId: String? = nil,
        size: CGFloat = 20,
        theme: DesktopThemeMode = .light,
        fallbackSymbol: String = "cpu"
    ) {
        self.iconKey = iconKey
        self.presetId = presetId
        self.size = size
        self.theme = theme
        self.fallbackSymbol = fallbackSymbol
    }

    var body: some View {
        if let asset = ProviderIconLibrary.renderAsset(
            iconKey: iconKey,
            presetId: presetId,
            theme: theme,
            cropToVisibleBounds: true
        ) {
            Image(nsImage: asset.image)
                .renderingMode(asset.usesTemplateRendering ? .template : .original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: fallbackSymbol)
                .font(.system(size: max(11, size * 0.68), weight: .medium))
                .foregroundStyle(AppTheme.textMuted(for: theme))
                .frame(width: size, height: size)
        }
    }
}
