import AppKit
import XCTest
import SwiftUI

@testable import SkillFlowDesktop

@MainActor
final class AgentIconTests: XCTestCase {
    private let fullColorTargetIds = [
        "claude-code", "codex", "github-copilot", "gemini-cli",
        "minimax-code", "workbuddy", "codebuddy", "amp",
        "kiro", "deepseek-harness", "antigravity", "mistral-vibe",
        "qwen-code", "zcode", "kimi-code", "pi",
    ]

    private let chromaticFullColorTargetIds = [
        "claude-code", "codex", "github-copilot", "gemini-cli",
        "minimax-code", "workbuddy", "codebuddy", "amp",
        "kiro", "deepseek-harness", "antigravity", "mistral-vibe",
        "qwen-code", "kimi-code",
    ]

    private let monochromeTargetIds = [
        "cursor", "opencode", "openclaw", "hermes-agent",
        "windsurf", "trae", "trae-cn", "roo-code",
        "cline", "grok-build", "qoder", "kilo-code", "goose",
    ]

    private let tintedFallbackTargetIds = [
        "junie", "openhands", "zencoder",
    ]

    private let allProviderIconKeys = [
        "openai", "gemini-color", "deepseek-color", "xai", "kimi",
        "zhipu-color", "zai", "minimax-color", "stepfun-color", "mimocode",
        "longcat", "baiducloud-color", "tencentcloud-color", "huaweicloud-color", "volcengine-color",
        "qwen-color", "bailian-color", "mistral-color", "groq", "openrouter",
        "siliconcloud-color", "modelscope-color", "together-color", "fireworks-color", "nvidia-color",
        "aihubmix-color", "ai302-color", "cherryin-color", "ollama", "lmstudio",
        "omlx", "magpie",
    ]

    func testAccentPaletteExcludesGray() {
        XCTAssertEqual(
            DesktopAccentColor.allCases.map(\.rawValue),
            ["blue", "green", "yellow", "pink", "orange", "purple"]
        )
    }

    func testDarkModeAccentPaletteUsesBrighterBrandValues() {
        XCTAssertNotEqual(
            AppTheme.brand(for: .blue, in: .light).description,
            AppTheme.brand(for: .blue, in: .dark).description
        )
        XCTAssertNotEqual(
            AppTheme.brand(for: .orange, in: .light).description,
            AppTheme.brand(for: .orange, in: .dark).description
        )
    }

    func testStatusColorsReuseThemeYellowAndGreenTokens() {
        XCTAssertEqual(
            AppTheme.statusSuccess(for: .light).description,
            AppTheme.brand(for: .green, in: .light).description
        )
        XCTAssertEqual(
            AppTheme.statusSuccess(for: .dark).description,
            AppTheme.brand(for: .green, in: .dark).description
        )
        XCTAssertEqual(
            AppTheme.statusWarning(for: .light).description,
            AppTheme.brand(for: .yellow, in: .light).description
        )
        XCTAssertEqual(
            AppTheme.statusWarning(for: .dark).description,
            AppTheme.brand(for: .yellow, in: .dark).description
        )
    }

    func testIconFileNameMappingMatchesBundledAssets() {
        XCTAssertEqual(AgentIconLibrary.fileName(for: "claude-code"), "claude-code.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "github-copilot"), "copilot.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "roo-code"), "roo.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "hermes-agent"), "hermesagent.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "minimax-code"), "minimax.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "kimi-code"), "kimi-code-desktop.png")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "workbuddy"), "workbuddy.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "codebuddy"), "codebuddy.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "kiro"), "kiro-cli.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "trae"), "trae.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "trae-cn"), "trae.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "grok-build"), "grok-build.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "pi"), "pi-desktop.png")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "zcode"), "zcode.png")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "openclaw"), "openclaw.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "deepseek-harness"), "deepseek.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "antigravity"), "antigravity.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "mistral-vibe"), "mistral.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "qwen-code"), "qwen.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "junie"), "junie.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "openhands"), "openhands.svg")
        XCTAssertEqual(AgentIconLibrary.fileName(for: "zencoder"), "zencoder.svg")
    }

    func testRenderStyleClassificationCoversAll32Targets() {
        XCTAssertEqual(AgentIconLibrary.allTargetIds.count, 32)
        XCTAssertEqual(
            Set(fullColorTargetIds).union(monochromeTargetIds).union(tintedFallbackTargetIds),
            Set(AgentIconLibrary.allTargetIds)
        )

        for targetId in fullColorTargetIds {
            XCTAssertEqual(AgentIconLibrary.renderStyle(for: targetId), .fullColor, targetId)
        }
        for targetId in monochromeTargetIds {
            XCTAssertEqual(AgentIconLibrary.renderStyle(for: targetId), .monochrome, targetId)
        }
        for targetId in tintedFallbackTargetIds {
            XCTAssertEqual(AgentIconLibrary.renderStyle(for: targetId), .tintedFallback, targetId)
        }
        XCTAssertNil(AgentIconLibrary.renderStyle(for: "nonexistent-agent"))
    }

    func testAll32AgentIconsLoadAtUsableResolutionWithVisiblePixels() throws {
        for targetId in AgentIconLibrary.allTargetIds {
            let image = try XCTUnwrap(
                AgentIconLibrary.image(for: targetId),
                "Expected \(targetId) icon image to load"
            )
            let cgImage = try XCTUnwrap(
                rasterizedCGImage(from: image),
                "Expected \(targetId) icon to rasterize cleanly"
            )
            XCTAssertGreaterThanOrEqual(cgImage.width, 24, "\(targetId) width too small")
            XCTAssertGreaterThanOrEqual(cgImage.height, 24, "\(targetId) height too small")
            XCTAssertTrue(hasVisiblePixels(cgImage), "\(targetId) icon should not be blank")
        }
    }

    func testAll32AgentIconsRenderInLightAndDarkEnabledAndDisabledStates() throws {
        let lightForeground = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1.0)
        let lightMuted = NSColor(srgbRed: 0.55, green: 0.55, blue: 0.58, alpha: 1.0)
        let darkForeground = NSColor(srgbRed: 0.92, green: 0.92, blue: 0.95, alpha: 1.0)
        let darkMuted = NSColor(srgbRed: 0.52, green: 0.52, blue: 0.56, alpha: 1.0)

        let states: [(DesktopThemeMode, Bool, NSColor)] = [
            (.light, true, lightForeground),
            (.light, false, lightMuted),
            (.dark, true, darkForeground),
            (.dark, false, darkMuted),
        ]

        for targetId in AgentIconLibrary.allTargetIds {
            for (theme, isEnabled, foreground) in states {
                let asset = try XCTUnwrap(
                    AgentIconLibrary.renderAsset(
                        for: targetId,
                        foreground: foreground,
                        isEnabled: isEnabled,
                        theme: theme,
                        cropToVisibleBounds: true
                    ),
                    "Expected render asset for \(targetId) theme=\(theme) enabled=\(isEnabled)"
                )
                let cgImage = try XCTUnwrap(rasterizedCGImage(from: asset.image))
                XCTAssertTrue(
                    hasVisiblePixels(cgImage),
                    "\(targetId) should have visible pixels (theme=\(theme), enabled=\(isEnabled))"
                )
            }
        }
    }

    func testFullColorAgentsPreserveChromaticPixelsWhenEnabledAndDesaturateWhenDisabled() throws {
        let foreground = NSColor(srgbRed: 0.15, green: 0.15, blue: 0.15, alpha: 1.0)
        let muted = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1.0)

        for targetId in fullColorTargetIds {
            for theme in [DesktopThemeMode.light, DesktopThemeMode.dark] {
                let enabledAsset = try XCTUnwrap(
                    AgentIconLibrary.renderAsset(
                        for: targetId,
                        foreground: foreground,
                        isEnabled: true,
                        theme: theme,
                        cropToVisibleBounds: true
                    )
                )
                XCTAssertEqual(enabledAsset.style, .fullColor, targetId)
                XCTAssertTrue(enabledAsset.isFullColor, targetId)
                XCTAssertFalse(enabledAsset.usesTemplateRendering, targetId)

                let enabledCG = try XCTUnwrap(rasterizedCGImage(from: enabledAsset.image))
                XCTAssertTrue(hasVisiblePixels(enabledCG), "\(targetId) enabled should have visible pixels")
                if chromaticFullColorTargetIds.contains(targetId) {
                    XCTAssertTrue(
                        hasChromaticPixels(enabledCG, saturationThreshold: 0.15),
                        "\(targetId) enabled full-color icon should preserve chromatic brand pixels"
                    )
                }

                let disabledAsset = try XCTUnwrap(
                    AgentIconLibrary.renderAsset(
                        for: targetId,
                        foreground: muted,
                        isEnabled: false,
                        theme: theme,
                        cropToVisibleBounds: true
                    )
                )
                XCTAssertEqual(disabledAsset.style, .fullColor, targetId)
                XCTAssertFalse(disabledAsset.usesTemplateRendering, targetId)

                let disabledCG = try XCTUnwrap(rasterizedCGImage(from: disabledAsset.image))
                XCTAssertTrue(hasVisiblePixels(disabledCG), "\(targetId) disabled should remain visible")
                XCTAssertTrue(
                    isDesaturatedGrayscale(disabledCG),
                    "\(targetId) disabled full-color icon should be desaturated grayscale in \(theme) mode"
                )
            }
        }
    }

    func testMonochromeAgentsRenderVisiblePixelsWithRequestedForegroundColor() throws {
        let requestedColor = NSColor(srgbRed: 0.15, green: 0.45, blue: 0.85, alpha: 1.0)

        for targetId in monochromeTargetIds {
            let asset = try XCTUnwrap(
                AgentIconLibrary.renderAsset(
                    for: targetId,
                    foreground: requestedColor,
                    isEnabled: true,
                    theme: .light,
                    cropToVisibleBounds: true
                ),
                "Expected monochrome render asset for \(targetId)"
            )
            XCTAssertEqual(asset.style, .monochrome, targetId)
            XCTAssertFalse(asset.isFullColor, targetId)

            let cgImage = try XCTUnwrap(rasterizedCGImage(from: asset.image))
            XCTAssertTrue(hasVisiblePixels(cgImage), "\(targetId) should render visible pixels")
            XCTAssertTrue(
                visiblePixelsMatchTint(cgImage, expected: requestedColor, tolerance: 0.08),
                "\(targetId) monochrome pixels should match requested foreground color"
            )
        }
    }

    func testTintedFallbackAgentsUseBrandIdentityColorWhenEnabledAndMutedWhenDisabled() throws {
        let muted = NSColor(srgbRed: 0.52, green: 0.52, blue: 0.52, alpha: 1.0)

        for targetId in tintedFallbackTargetIds {
            for theme in [DesktopThemeMode.light, DesktopThemeMode.dark] {
                let enabledAsset = try XCTUnwrap(
                    AgentIconLibrary.renderAsset(
                        for: targetId,
                        foreground: muted,
                        isEnabled: true,
                        theme: theme,
                        cropToVisibleBounds: true
                    )
                )
                XCTAssertEqual(enabledAsset.style, .tintedFallback, targetId)
                let enabledCG = try XCTUnwrap(rasterizedCGImage(from: enabledAsset.image))
                XCTAssertTrue(hasVisiblePixels(enabledCG), "\(targetId) enabled fallback should be visible")
                XCTAssertTrue(
                    hasChromaticPixels(enabledCG, saturationThreshold: 0.15),
                    "\(targetId) enabled fallback should use chromatic AgentIdentityColor"
                )

                let disabledAsset = try XCTUnwrap(
                    AgentIconLibrary.renderAsset(
                        for: targetId,
                        foreground: muted,
                        isEnabled: false,
                        theme: theme,
                        cropToVisibleBounds: true
                    )
                )
                let disabledCG = try XCTUnwrap(rasterizedCGImage(from: disabledAsset.image))
                XCTAssertTrue(hasVisiblePixels(disabledCG), "\(targetId) disabled fallback should be visible")
                XCTAssertTrue(
                    isDesaturatedGrayscale(disabledCG),
                    "\(targetId) disabled fallback should use muted foreground"
                )
            }
        }
    }

    func testBackwardCompatibleRenderAssetAndSymbolImageStillWork() throws {
        let foreground = NSColor(calibratedRed: 38.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0, alpha: 1.0)

        let firstCodex = try XCTUnwrap(
            AgentIconLibrary.renderAsset(for: "codex", foreground: foreground, cropToVisibleBounds: true)
        )
        let secondCodex = try XCTUnwrap(
            AgentIconLibrary.renderAsset(for: "codex", foreground: foreground, cropToVisibleBounds: true)
        )
        XCTAssertTrue(firstCodex.image === secondCodex.image)
        XCTAssertEqual(firstCodex.style, .fullColor)

        for targetId in ["codex", "cursor", "hermes-agent", "minimax-code", "kimi-code", "workbuddy", "codebuddy", "grok-build"] {
            let symbol = try XCTUnwrap(
                AgentIconLibrary.symbolImage(for: targetId, foreground: foreground),
                "Expected symbolImage for \(targetId)"
            )
            let cgImage = try XCTUnwrap(rasterizedCGImage(from: symbol))
            XCTAssertTrue(hasVisiblePixels(cgImage), "\(targetId) symbolImage should have visible pixels")
        }
    }

    func testOpticallyNormalizedSquareScalesSolidTilesSmallerThanGlyphs() throws {
        let foreground = NSColor(calibratedRed: 38.0 / 255.0, green: 38.0 / 255.0, blue: 38.0 / 255.0, alpha: 1.0)

        func visibleSpanFraction(for targetId: String) throws -> CGFloat {
            let asset = try XCTUnwrap(
                AgentIconLibrary.renderAsset(
                    for: targetId,
                    foreground: foreground,
                    isEnabled: true,
                    theme: .light,
                    cropToVisibleBounds: true
                )
            )
            let cg = try XCTUnwrap(rasterizedCGImage(from: asset.image))
            XCTAssertEqual(cg.width, cg.height, "\(targetId) should normalize to a square canvas")
            guard let ctx = IconBitmapRenderer.bitmapContext(width: cg.width, height: cg.height) else {
                XCTFail("Failed to build bitmap context")
                return 0
            }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            let bytes = ctx.data!.bindMemory(to: UInt8.self, capacity: cg.width * cg.height * 4)
            var minX = cg.width, minY = cg.height, maxX = -1, maxY = -1
            for y in 0..<cg.height {
                for x in 0..<cg.width where bytes[(y * cg.width + x) * 4 + 3] > 24 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            return CGFloat(max(maxX - minX + 1, maxY - minY + 1)) / CGFloat(cg.width)
        }

        // White-backed app tiles (Codex, Kimi Code) and wide marks (Claude Code, Windsurf) fill ~98%
        for fullSpanId in ["codex", "kimi-code", "claude-code", "windsurf"] {
            let span = try visibleSpanFraction(for: fullSpanId)
            XCTAssertGreaterThanOrEqual(span, 0.93, "\(fullSpanId) should fill ~98% so its visible emblem/height matches neighbors")
        }

        // Square/tall marks & colored tiles (Antigravity, Gemini CLI, Cursor, ZCode, Kiro, Pi) align evenly at ~86%
        for balancedId in ["antigravity", "gemini-cli", "cursor", "zcode", "kiro", "pi", "workbuddy", "codebuddy"] {
            let span = try visibleSpanFraction(for: balancedId)
            XCTAssertGreaterThanOrEqual(span, 0.80, "\(balancedId) should not look too small (~86%)")
            XCTAssertLessThanOrEqual(span, 0.90, "\(balancedId) should not tower over neighbors (~86%)")
        }
    }

    func testAll32ProviderIconsLoadAndRenderVisiblePixelsInLightAndDarkModes() throws {
        XCTAssertEqual(ProviderIconLibrary.allIconKeys.count, 32)
        XCTAssertEqual(Set(ProviderIconLibrary.allIconKeys), Set(allProviderIconKeys))

        for iconKey in allProviderIconKeys {
            let fileName = try XCTUnwrap(ProviderIconLibrary.fileName(for: iconKey), iconKey)
            XCTAssertTrue(fileName.hasPrefix("provider-"), "\(iconKey) filename must be prefixed with provider-")

            let baseImage = try XCTUnwrap(
                ProviderIconLibrary.image(for: iconKey),
                "Expected base image for provider \(iconKey)"
            )
            let baseCG = try XCTUnwrap(rasterizedCGImage(from: baseImage))
            XCTAssertGreaterThanOrEqual(baseCG.width, 24, "\(iconKey) width")
            XCTAssertGreaterThanOrEqual(baseCG.height, 24, "\(iconKey) height")
            XCTAssertTrue(hasVisiblePixels(baseCG), "\(iconKey) base image should not be blank")

            for theme in [DesktopThemeMode.light, DesktopThemeMode.dark] {
                let asset = try XCTUnwrap(
                    ProviderIconLibrary.renderAsset(iconKey: iconKey, theme: theme),
                    "Expected provider render asset for \(iconKey) in \(theme)"
                )
                let renderedCG = try XCTUnwrap(rasterizedCGImage(from: asset.image))
                XCTAssertTrue(
                    hasVisiblePixels(renderedCG),
                    "Provider \(iconKey) should render visible pixels in \(theme)"
                )
                if asset.isFullColor {
                    XCTAssertTrue(
                        hasChromaticPixels(renderedCG, saturationThreshold: 0.15),
                        "Color provider \(iconKey) should preserve chromatic pixels"
                    )
                }
            }
        }
    }

    func testProviderIconLibraryResolvesPresetIdsAndMonochromeTinting() throws {
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "google"), "gemini-color")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "moonshot"), "kimi")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "moonshot-cn"), "kimi")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "bailian-token-plan"), "bailian-color")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "302ai"), "ai302-color")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "xiaomi"), "mimocode")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(presetId: "magpie"), "magpie")
        XCTAssertEqual(ProviderIconLibrary.resolveIconKey(iconKey: "deepseek-color", presetId: "openai"), "deepseek-color")
        XCTAssertNil(ProviderIconLibrary.resolveIconKey(iconKey: nil, presetId: "unknown-custom"))

        let tint = NSColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0)
        for monoKey in ["openai", "xai", "kimi", "stepfun-color", "ollama", "lmstudio", "omlx", "magpie"] {
            let asset = try XCTUnwrap(
                ProviderIconLibrary.renderAsset(iconKey: monoKey, foreground: tint),
                "Expected monochrome provider \(monoKey)"
            )
            XCTAssertEqual(asset.style, .monochrome, monoKey)
            let cgImage = try XCTUnwrap(rasterizedCGImage(from: asset.image))
            XCTAssertTrue(
                visiblePixelsMatchTint(cgImage, expected: tint, tolerance: 0.08),
                "Monochrome provider \(monoKey) should adapt to requested foreground color"
            )
        }
    }

    func testCompactSVGArcExpansionPreventsCoreSVGArcDrops() throws {
        let compact = #"<svg><path d="M10 10a14.147 14.147 0 01-4.45-3.001A4.496 4.496 0 000 4.496z"/></svg>"#
        let expanded = IconBitmapRenderer.expandCompactSVGArcs(in: compact)
        XCTAssertTrue(expanded.contains("a14.147 14.147 0 0 1 -4.45 -3.001"))
        XCTAssertTrue(expanded.contains("A4.496 4.496 0 0 0 0 4.496"))

        // Gemini provider icon relies heavily on compact arc flags; verify full shape renders (>20% visible coverage)
        let geminiAsset = try XCTUnwrap(ProviderIconLibrary.renderAsset(iconKey: "gemini-color", theme: .light))
        let geminiCG = try XCTUnwrap(rasterizedCGImage(from: geminiAsset.image))
        XCTAssertGreaterThan(visiblePixelRatio(geminiCG), 0.20, "Gemini provider icon arcs should not drop in CoreSVG")

        let codexAsset = try XCTUnwrap(
            AgentIconLibrary.renderAsset(for: "codex", foreground: .labelColor, isEnabled: true, theme: .light)
        )
        let codexCG = try XCTUnwrap(rasterizedCGImage(from: codexAsset.image))
        XCTAssertGreaterThan(visiblePixelRatio(codexCG), 0.40, "Codex agent icon arcs should render completely")
    }

    func testGroupMetadataIconLoaderFindsBundledSvgAssets() {
        XCTAssertNotNil(GroupMetadataIconLibrary.image(for: .skills))
        XCTAssertNotNil(GroupMetadataIconLibrary.image(for: .download))
        XCTAssertNotNil(GroupMetadataIconLibrary.image(for: .star))
        XCTAssertNotNil(GroupMetadataIconLibrary.image(for: .github))
    }

    func testGroupMetadataIconLoaderReusesDecodedImage() throws {
        let first = try XCTUnwrap(GroupMetadataIconLibrary.image(for: .skills))
        let second = try XCTUnwrap(GroupMetadataIconLibrary.image(for: .skills))

        XCTAssertTrue(first === second)
    }

    func testDetailInfoIconLoaderFindsBundledSvgAssets() {
        XCTAssertNotNil(DetailInfoIconLibrary.image(for: .version))
        XCTAssertNotNil(DetailInfoIconLibrary.image(for: .wordCount))
    }

    // MARK: - Pixel Inspection Helpers

    private func rasterizedCGImage(from image: NSImage) -> CGImage? {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cgImage
        }
        let width = max(1, Int(ceil(image.size.width)))
        let height = max(1, Int(ceil(image.size.height)))
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private func bitmapBytes(for image: CGImage) -> [UInt8]? {
        let count = image.width * image.height * 4
        var buffer = [UInt8](repeating: 0, count: count)
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: &buffer,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    private func hasVisiblePixels(_ image: CGImage) -> Bool {
        visiblePixelRatio(image) > 0
    }

    private func visiblePixelRatio(_ image: CGImage) -> Double {
        guard let bytes = bitmapBytes(for: image) else { return 0 }
        let totalPixels = max(1, image.width * image.height)
        var visible = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[index + 3] > 12 {
                visible += 1
            }
        }
        return Double(visible) / Double(totalPixels)
    }

    private func hasChromaticPixels(_ image: CGImage, saturationThreshold: CGFloat) -> Bool {
        guard let bytes = bitmapBytes(for: image) else { return false }
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = CGFloat(bytes[index + 3]) / 255.0
            guard alpha > 0.2 else { continue }
            let r = min(1, CGFloat(bytes[index]) / 255.0 / alpha)
            let g = min(1, CGFloat(bytes[index + 1]) / 255.0 / alpha)
            let b = min(1, CGFloat(bytes[index + 2]) / 255.0 / alpha)
            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let saturation = maxC > 0.001 ? (maxC - minC) / maxC : 0
            if saturation >= saturationThreshold && (maxC - minC) >= 0.08 {
                return true
            }
        }
        return false
    }

    private func isDesaturatedGrayscale(_ image: CGImage) -> Bool {
        guard let bytes = bitmapBytes(for: image) else { return false }
        var visibleCount = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = bytes[index + 3]
            guard alpha > 12 else { continue }
            visibleCount += 1
            let r = Int(bytes[index])
            let g = Int(bytes[index + 1])
            let b = Int(bytes[index + 2])
            if max(abs(r - g), abs(g - b), abs(r - b)) > 3 {
                return false
            }
        }
        return visibleCount > 0
    }

    private func visiblePixelsMatchTint(
        _ image: CGImage,
        expected: NSColor,
        tolerance: CGFloat
    ) -> Bool {
        guard
            let bytes = bitmapBytes(for: image),
            let rgb = expected.usingColorSpace(.sRGB)
        else {
            return false
        }
        var checked = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = CGFloat(bytes[index + 3]) / 255.0
            guard alpha > 0.25 else { continue }
            checked += 1
            let r = min(1, CGFloat(bytes[index]) / 255.0 / alpha)
            let g = min(1, CGFloat(bytes[index + 1]) / 255.0 / alpha)
            let b = min(1, CGFloat(bytes[index + 2]) / 255.0 / alpha)
            if abs(r - rgb.redComponent) > tolerance
                || abs(g - rgb.greenComponent) > tolerance
                || abs(b - rgb.blueComponent) > tolerance
            {
                return false
            }
        }
        return checked > 0
    }
}
