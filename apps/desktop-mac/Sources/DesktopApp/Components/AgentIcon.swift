import AppKit
import Foundation

enum AgentIconRenderStyle: Equatable, Sendable {
    case fullColor
    case monochrome
    case tintedFallback
}

struct AgentIconRenderAsset {
    let image: NSImage
    let usesTemplateRendering: Bool
    let style: AgentIconRenderStyle

    var isFullColor: Bool {
        style == .fullColor
    }
}

@MainActor
enum IconBitmapRenderer {
    static func loadImage(from url: URL, targetPixelSize: CGFloat = 128) -> NSImage? {
        if url.pathExtension.lowercased() == "svg" {
            return loadNormalizedSVG(from: url, targetPixelSize: targetPixelSize)
        }
        return NSImage(contentsOf: url)
    }

    static func rasterizeCGImage(from image: NSImage) -> CGImage? {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           cgImage.width > 0,
           cgImage.height > 0 {
            return cgImage
        }

        let width = max(1, Int(ceil(image.size.width)))
        let height = max(1, Int(ceil(image.size.height)))
        guard let context = bitmapContext(width: width, height: height) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    static func renderFullColor(
        _ baseImage: NSImage,
        cropToVisibleBounds: Bool
    ) -> NSImage? {
        guard let cgImage = rasterizeCGImage(from: baseImage) else {
            return nil
        }
        let finalImage = cropToVisibleBounds
            ? (opticallyNormalizedSquare(cgImage) ?? cgImage)
            : cgImage
        return NSImage(
            cgImage: finalImage,
            size: NSSize(width: finalImage.width, height: finalImage.height)
        )
    }

    static func renderDesaturated(
        _ baseImage: NSImage,
        theme: DesktopThemeMode,
        cropToVisibleBounds: Bool
    ) -> NSImage? {
        guard let rawCGImage = rasterizeCGImage(from: baseImage) else {
            return nil
        }
        let cgImage = cropToVisibleBounds
            ? (opticallyNormalizedSquare(rawCGImage) ?? rawCGImage)
            : rawCGImage
        guard let context = bitmapContext(width: cgImage.width, height: cgImage.height) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        context.draw(cgImage, in: rect)

        guard let data = context.data else {
            return nil
        }

        let pixelByteCount = cgImage.width * cgImage.height * 4
        let bytes = data.bindMemory(to: UInt8.self, capacity: pixelByteCount)

        // Exact CSS grayscale(1) luminance conversion (matching Magpie's greyIcon):
        // preserves original contrast and pure-white backgrounds (Codex, Kimi) without
        // turning them muddy gray, and keeps alpha at 1.0 so the view applies disabled opacity once.
        for index in stride(from: 0, to: pixelByteCount, by: 4) {
            let sourceAlpha = CGFloat(bytes[index + 3]) / 255.0
            guard sourceAlpha > 0.001 else {
                bytes[index] = 0
                bytes[index + 1] = 0
                bytes[index + 2] = 0
                bytes[index + 3] = 0
                continue
            }

            let sourceRed = min(1, CGFloat(bytes[index]) / 255.0 / sourceAlpha)
            let sourceGreen = min(1, CGFloat(bytes[index + 1]) / 255.0 / sourceAlpha)
            let sourceBlue = min(1, CGFloat(bytes[index + 2]) / 255.0 / sourceAlpha)

            let luminance = (0.2126 * sourceRed) + (0.7152 * sourceGreen) + (0.0722 * sourceBlue)
            let premultipliedGray = UInt8(clamping: Int(round(luminance * sourceAlpha * 255.0)))

            bytes[index] = premultipliedGray
            bytes[index + 1] = premultipliedGray
            bytes[index + 2] = premultipliedGray
            bytes[index + 3] = UInt8(clamping: Int(round(sourceAlpha * 255.0)))
        }

        guard let outputCGImage = context.makeImage() else {
            return nil
        }

        return NSImage(
            cgImage: outputCGImage,
            size: NSSize(width: outputCGImage.width, height: outputCGImage.height)
        )
    }

    static func renderTintedMask(
        _ baseImage: NSImage,
        tint: NSColor,
        cropToVisibleBounds: Bool
    ) -> NSImage? {
        guard
            let cgImage = rasterizeCGImage(from: baseImage),
            let context = bitmapContext(width: cgImage.width, height: cgImage.height)
        else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        context.draw(cgImage, in: rect)

        guard let data = context.data else {
            return nil
        }

        let srgbTint = tint.usingColorSpace(.sRGB) ?? tint
        let tintRed = srgbTint.redComponent
        let tintGreen = srgbTint.greenComponent
        let tintBlue = srgbTint.blueComponent
        let tintAlpha = srgbTint.alphaComponent

        let pixelByteCount = cgImage.width * cgImage.height * 4
        let bytes = data.bindMemory(to: UInt8.self, capacity: pixelByteCount)

        for index in stride(from: 0, to: pixelByteCount, by: 4) {
            let sourceAlpha = CGFloat(bytes[index + 3]) / 255.0
            let outputAlpha = max(0, min(1, sourceAlpha * tintAlpha))
            guard outputAlpha > 0.001 else {
                bytes[index] = 0
                bytes[index + 1] = 0
                bytes[index + 2] = 0
                bytes[index + 3] = 0
                continue
            }

            bytes[index] = UInt8(clamping: Int(round(tintRed * outputAlpha * 255.0)))
            bytes[index + 1] = UInt8(clamping: Int(round(tintGreen * outputAlpha * 255.0)))
            bytes[index + 2] = UInt8(clamping: Int(round(tintBlue * outputAlpha * 255.0)))
            bytes[index + 3] = UInt8(clamping: Int(round(outputAlpha * 255.0)))
        }

        guard let outputCGImage = context.makeImage() else {
            return nil
        }

        let finalImage = cropToVisibleBounds
            ? (opticallyNormalizedSquare(outputCGImage) ?? outputCGImage)
            : outputCGImage

        return NSImage(
            cgImage: finalImage,
            size: NSSize(width: finalImage.width, height: finalImage.height)
        )
    }

    /// Optically balances icons onto a uniform square canvas so wide marks, open glyphs,
    /// dark/colored solid tiles, and white-backed app tiles share consistent perceived weight:
    /// - White-backed app tiles (e.g. Codex, Kimi Code) already inset their emblem inside a white
    ///   squircle that blends into light surfaces, so they keep 98% scale.
    /// - Wide horizontal marks (aspect >= 1.28, e.g. Claude Code, Windsurf, DeepSeek, Trae, Mistral)
    ///   keep 98% width so their vertical height stays balanced.
    /// - Square/near-square tiles & tall glyphs (e.g. Antigravity, Cursor, Gemini CLI, ZCode, Kiro,
    ///   CodeBuddy, WorkBuddy, Pi, OpenCode) align at 86% so no single mark towers over neighbors.
    static func opticallyNormalizedSquare(_ image: CGImage, canvasSize: Int = 128) -> CGImage? {
        guard let context = bitmapContext(width: image.width, height: image.height) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)

        guard let data = context.data else {
            return nil
        }

        let bytes = data.bindMemory(to: UInt8.self, capacity: image.width * image.height * 4)
        var minX = image.width
        var minY = image.height
        var maxX = -1
        var maxY = -1
        var inkPixels = 0

        for y in 0..<image.height {
            for x in 0..<image.width {
                let alpha = bytes[((y * image.width) + x) * 4 + 3]
                if alpha > 24 {
                    inkPixels += 1
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }

        guard maxX >= minX, maxY >= minY else {
            return nil
        }

        let bw = (maxX - minX) + 1
        let bh = (maxY - minY) + 1
        let cropRect = CGRect(x: minX, y: minY, width: bw, height: bh)
        guard let cropped = image.cropping(to: cropRect) else {
            return nil
        }

        // Detect pure-white-backed squircle tiles (e.g. Codex, Kimi Code) whose outer rim blends
        // into light surfaces so their inset inner emblem isn't shrunk twice.
        let marginX = max(2, bw / 8)
        let marginY = max(2, bh / 8)
        var borderOpaquePixels = 0
        var whiteBorderPixels = 0
        for y in minY...maxY {
            for x in minX...maxX {
                let nearEdge = (x - minX < marginX) || (maxX - x < marginX)
                    || (y - minY < marginY) || (maxY - y < marginY)
                guard nearEdge else { continue }
                let idx = ((y * image.width) + x) * 4
                let a = Double(bytes[idx + 3]) / 255.0
                guard a > 0.5 else { continue }
                borderOpaquePixels += 1
                let r = min(1.0, Double(bytes[idx]) / 255.0 / a)
                let g = min(1.0, Double(bytes[idx + 1]) / 255.0 / a)
                let b = min(1.0, Double(bytes[idx + 2]) / 255.0 / a)
                let luminance = (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
                if luminance > 0.93 {
                    whiteBorderPixels += 1
                }
            }
        }

        let fillRatio = Double(inkPixels) / Double(max(1, bw * bh))
        let aspect = Double(max(bw, bh)) / Double(max(1, min(bw, bh)))
        let hasWhiteTileBorder = borderOpaquePixels > 0
            && (Double(whiteBorderPixels) / Double(borderOpaquePixels)) > 0.65

        let targetFraction: CGFloat
        if hasWhiteTileBorder && fillRatio >= 0.75 {
            targetFraction = 0.98
        } else if aspect >= 1.28 {
            targetFraction = 0.98
        } else {
            targetFraction = 0.86
        }

        let targetSide = CGFloat(canvasSize) * targetFraction
        let scale = targetSide / CGFloat(max(bw, bh))
        let drawW = CGFloat(bw) * scale
        let drawH = CGFloat(bh) * scale
        let drawRect = CGRect(
            x: (CGFloat(canvasSize) - drawW) / 2.0,
            y: (CGFloat(canvasSize) - drawH) / 2.0,
            width: drawW,
            height: drawH
        )

        guard let outContext = bitmapContext(width: canvasSize, height: canvasSize) else {
            return cropped
        }
        outContext.interpolationQuality = .high
        outContext.draw(cropped, in: drawRect)
        return outContext.makeImage()
    }

    static func croppedToVisibleBounds(_ image: CGImage) -> CGImage? {
        guard let context = bitmapContext(width: image.width, height: image.height) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)

        guard let data = context.data else {
            return nil
        }

        let bytes = data.bindMemory(to: UInt8.self, capacity: image.width * image.height * 4)
        var minX = image.width
        var minY = image.height
        var maxX = -1
        var maxY = -1

        for y in 0..<image.height {
            for x in 0..<image.width {
                let index = ((y * image.width) + x) * 4
                let alpha = bytes[index + 3]
                if alpha > 12 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }

        guard maxX >= minX, maxY >= minY else {
            return nil
        }

        let cropRect = CGRect(
            x: minX,
            y: minY,
            width: (maxX - minX) + 1,
            height: (maxY - minY) + 1
        )

        return image.cropping(to: cropRect)
    }

    static func quantizedRGBA(_ color: NSColor) -> UInt32 {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let r = UInt32(UInt8(clamping: Int(round(rgb.redComponent * 255))))
        let g = UInt32(UInt8(clamping: Int(round(rgb.greenComponent * 255))))
        let b = UInt32(UInt8(clamping: Int(round(rgb.blueComponent * 255))))
        let a = UInt32(UInt8(clamping: Int(round(rgb.alphaComponent * 255))))
        return (r << 24) | (g << 16) | (b << 8) | a
    }

    static func inferredTheme(from foreground: NSColor) -> DesktopThemeMode {
        let rgb = foreground.usingColorSpace(.sRGB) ?? foreground
        let luminance = (0.2126 * rgb.redComponent) + (0.7152 * rgb.greenComponent) + (0.0722 * rgb.blueComponent)
        return luminance > 0.5 ? .dark : .light
    }

    static func bitmapContext(width: Int, height: Int) -> CGContext? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }

        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    // MARK: - SVG Normalization

    private static func loadNormalizedSVG(from url: URL, targetPixelSize: CGFloat) -> NSImage? {
        guard
            let data = try? Data(contentsOf: url),
            let rawSVG = String(data: data, encoding: .utf8)
        else {
            return NSImage(contentsOf: url)
        }

        let (normalizedSVG, pixelSize) = normalizeSVGMarkup(rawSVG, targetPixelSize: targetPixelSize)
        guard
            let normalizedData = normalizedSVG.data(using: .utf8),
            let vectorImage = NSImage(data: normalizedData)
        else {
            return NSImage(contentsOf: url)
        }

        let width = max(1, Int(ceil(pixelSize.width)))
        let height = max(1, Int(ceil(pixelSize.height)))
        guard let context = bitmapContext(width: width, height: height) else {
            return vectorImage
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        vectorImage.draw(
            in: NSRect(x: 0, y: 0, width: width, height: height),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = context.makeImage() else {
            return vectorImage
        }

        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    private static func normalizeSVGMarkup(
        _ svg: String,
        targetPixelSize: CGFloat
    ) -> (String, CGSize) {
        var result = svg
            .replacingOccurrences(of: "\"currentColor\"", with: "\"#000\"")
            .replacingOccurrences(of: "'currentColor'", with: "'#000'")
            .replacingOccurrences(of: ":currentColor", with: ":#000")
            .replacingOccurrences(of: ": currentColor", with: ": #000")

        result = expandCompactSVGArcs(in: result)

        guard let openRange = result.range(of: "<svg\\b[^>]*>", options: .regularExpression) else {
            return (result, CGSize(width: targetPixelSize, height: targetPixelSize))
        }

        var openTag = String(result[openRange])
        let aspectSize = computedPixelSize(fromOpeningTag: openTag, targetPixelSize: targetPixelSize)
        let widthString = "\(Int(round(aspectSize.width)))"
        let heightString = "\(Int(round(aspectSize.height)))"

        openTag = normalizeDimensionAttribute(named: "width", value: widthString, in: openTag)
        openTag = normalizeDimensionAttribute(named: "height", value: heightString, in: openTag)

        result.replaceSubrange(openRange, with: openTag)
        return (result, aspectSize)
    }

    /// Expands SVGO-minified SVG path arc commands (`A`/`a`) so that `large-arc-flag` and
    /// `sweep-flag` are separated by spaces. macOS CoreSVG does not split concatenated
    /// 1-bit arc flags (e.g. `a2 2 0 01-1 1`), which otherwise drops or distorts arc geometry.
    static func expandCompactSVGArcs(in svg: String) -> String {
        guard
            let regex = try? NSRegularExpression(pattern: "\\bd\\s*=\\s*\"([^\"]+)\"")
        else {
            return svg
        }

        let nsSVG = svg as NSString
        let matches = regex.matches(in: svg, range: NSRange(location: 0, length: nsSVG.length))
        guard !matches.isEmpty else {
            return svg
        }

        var output = svg
        for match in matches.reversed() {
            guard let pathRange = Range(match.range(at: 1), in: output) else {
                continue
            }
            let rawPath = String(output[pathRange])
            guard rawPath.contains("a") || rawPath.contains("A") else {
                continue
            }
            let expanded = expandArcFlagsInPathData(rawPath)
            if expanded != rawPath {
                output.replaceSubrange(pathRange, with: expanded)
            }
        }
        return output
    }

    private static func expandArcFlagsInPathData(_ path: String) -> String {
        let bytes = Array(path.utf8)
        let count = bytes.count
        var index = 0
        var out = String()
        out.reserveCapacity(count + 32)

        func isCommandByte(_ b: UInt8) -> Bool {
            switch b {
            case UInt8(ascii: "M"), UInt8(ascii: "m"),
                 UInt8(ascii: "L"), UInt8(ascii: "l"),
                 UInt8(ascii: "H"), UInt8(ascii: "h"),
                 UInt8(ascii: "V"), UInt8(ascii: "v"),
                 UInt8(ascii: "C"), UInt8(ascii: "c"),
                 UInt8(ascii: "S"), UInt8(ascii: "s"),
                 UInt8(ascii: "Q"), UInt8(ascii: "q"),
                 UInt8(ascii: "T"), UInt8(ascii: "t"),
                 UInt8(ascii: "A"), UInt8(ascii: "a"),
                 UInt8(ascii: "Z"), UInt8(ascii: "z"):
                return true
            default:
                return false
            }
        }

        func skipSeparators() {
            while index < count {
                let b = bytes[index]
                if b == UInt8(ascii: " ") || b == UInt8(ascii: "\t")
                    || b == UInt8(ascii: "\n") || b == UInt8(ascii: "\r")
                    || b == UInt8(ascii: ",") {
                    index += 1
                } else {
                    break
                }
            }
        }

        func readNumber() -> String? {
            skipSeparators()
            let start = index
            guard index < count else { return nil }

            if bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                index += 1
            }

            var hasDigits = false
            while index < count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                hasDigits = true
                index += 1
            }

            if index < count, bytes[index] == UInt8(ascii: ".") {
                index += 1
                while index < count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                    hasDigits = true
                    index += 1
                }
            }

            guard hasDigits else {
                index = start
                return nil
            }

            if index < count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                let expStart = index
                index += 1
                if index < count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                    index += 1
                }
                var hasExpDigits = false
                while index < count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") {
                    hasExpDigits = true
                    index += 1
                }
                if !hasExpDigits {
                    index = expStart
                }
            }

            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        func readFlag() -> String? {
            skipSeparators()
            guard index < count else { return nil }
            let b = bytes[index]
            guard b == UInt8(ascii: "0") || b == UInt8(ascii: "1") else { return nil }
            index += 1
            return b == UInt8(ascii: "0") ? "0" : "1"
        }

        while index < count {
            let b = bytes[index]
            if b == UInt8(ascii: "A") || b == UInt8(ascii: "a") {
                let cmd = Character(UnicodeScalar(b))
                index += 1
                var emittedTuple = false
                while true {
                    let checkpoint = index
                    skipSeparators()
                    if index >= count || isCommandByte(bytes[index]) {
                        break
                    }
                    guard
                        let rx = readNumber(),
                        let ry = readNumber(),
                        let rot = readNumber(),
                        let largeArc = readFlag(),
                        let sweep = readFlag(),
                        let x = readNumber(),
                        let y = readNumber()
                    else {
                        index = checkpoint
                        if !emittedTuple {
                            out.append(cmd)
                        }
                        if index < count {
                            out.append(Character(UnicodeScalar(bytes[index])))
                            index += 1
                        }
                        break
                    }
                    if emittedTuple {
                        out.append(" ")
                    } else {
                        out.append(cmd)
                        emittedTuple = true
                    }
                    out.append("\(rx) \(ry) \(rot) \(largeArc) \(sweep) \(x) \(y)")
                }
            } else {
                out.append(Character(UnicodeScalar(b)))
                index += 1
            }
        }

        return out
    }

    private static func computedPixelSize(
        fromOpeningTag openTag: String,
        targetPixelSize: CGFloat
    ) -> CGSize {
        if let viewBoxSize = parseViewBoxSize(in: openTag),
           viewBoxSize.width > 0,
           viewBoxSize.height > 0 {
            let maxDimension = max(viewBoxSize.width, viewBoxSize.height)
            let scale = targetPixelSize / maxDimension
            return CGSize(
                width: max(1, round(viewBoxSize.width * scale)),
                height: max(1, round(viewBoxSize.height * scale))
            )
        }

        if let explicitWidth = parseNumericAttribute(named: "width", in: openTag),
           let explicitHeight = parseNumericAttribute(named: "height", in: openTag),
           explicitWidth >= 48,
           explicitHeight >= 48 {
            return CGSize(width: ceil(explicitWidth), height: ceil(explicitHeight))
        }

        return CGSize(width: targetPixelSize, height: targetPixelSize)
    }

    private static func parseViewBoxSize(in openTag: String) -> CGSize? {
        guard
            let regex = try? NSRegularExpression(pattern: "viewBox\\s*=\\s*[\"']([^\"']+)[\"']"),
            let match = regex.firstMatch(
                in: openTag,
                range: NSRange(openTag.startIndex..<openTag.endIndex, in: openTag)
            ),
            let valueRange = Range(match.range(at: 1), in: openTag)
        else {
            return nil
        }

        let tokens = openTag[valueRange]
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .compactMap { Double($0) }

        guard tokens.count == 4, tokens[2] > 0, tokens[3] > 0 else {
            return nil
        }
        return CGSize(width: tokens[2], height: tokens[3])
    }

    private static func parseNumericAttribute(named name: String, in openTag: String) -> CGFloat? {
        guard
            let regex = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']+)[\"']"),
            let match = regex.firstMatch(
                in: openTag,
                range: NSRange(openTag.startIndex..<openTag.endIndex, in: openTag)
            ),
            let valueRange = Range(match.range(at: 1), in: openTag)
        else {
            return nil
        }

        let raw = String(openTag[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasSuffix("em") || raw.hasSuffix("%") {
            return nil
        }
        let cleaned = raw.replacingOccurrences(of: "px", with: "")
        guard let numeric = Double(cleaned), numeric > 0 else {
            return nil
        }
        return CGFloat(numeric)
    }

    private static func normalizeDimensionAttribute(
        named name: String,
        value: String,
        in openTag: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']+)[\"']") else {
            return openTag
        }

        let fullRange = NSRange(openTag.startIndex..<openTag.endIndex, in: openTag)
        if let match = regex.firstMatch(in: openTag, range: fullRange),
           let fullAttrRange = Range(match.range(at: 0), in: openTag),
           let valueRange = Range(match.range(at: 1), in: openTag) {
            let existing = String(openTag[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let existingNumeric = parseNumericAttribute(named: name, in: openTag)
            if existing.contains("em") || existing.contains("%") || (existingNumeric ?? 0) < 48 {
                var updated = openTag
                updated.replaceSubrange(fullAttrRange, with: "\(name)=\"\(value)\"")
                return updated
            }
            return openTag
        }

        guard let closingIndex = openTag.lastIndex(of: ">") else {
            return openTag
        }
        var updated = openTag
        updated.insert(contentsOf: " \(name)=\"\(value)\"", at: closingIndex)
        return updated
    }
}

@MainActor
enum AgentIconLibrary {
    private static let iconFileNames: [String: String] = [
        // 16 Full-Color from Magpie
        "claude-code": "claude-code.svg",
        "codex": "codex.svg",
        "github-copilot": "copilot.svg",
        "gemini-cli": "gemini.svg",
        "minimax-code": "minimax.svg",
        "workbuddy": "workbuddy.svg",
        "codebuddy": "codebuddy.svg",
        "amp": "amp.svg",
        "kiro": "kiro-cli.svg",
        "deepseek-harness": "deepseek.svg",
        "antigravity": "antigravity.svg",
        "mistral-vibe": "mistral.svg",
        "qwen-code": "qwen.svg",
        "zcode": "zcode.png",
        "kimi-code": "kimi-code-desktop.png",
        "pi": "pi-desktop.png",
        // 13 Monochrome brand SVGs from Magpie
        "cursor": "cursor.svg",
        "opencode": "opencode.svg",
        "openclaw": "openclaw.svg",
        "hermes-agent": "hermesagent.svg",
        "windsurf": "windsurf.svg",
        "trae": "trae.svg",
        "trae-cn": "trae.svg",
        "roo-code": "roo.svg",
        "cline": "cline.svg",
        "grok-build": "grok-build.svg",
        "qoder": "qoder.svg",
        "kilo-code": "kilocode.svg",
        "goose": "goose.svg",
        // 3 Tinted fallback (retained SkillFlow assets)
        "junie": "junie.svg",
        "openhands": "openhands.svg",
        "zencoder": "zencoder.svg",
    ]

    private static let fullColorTargetIds: Set<String> = [
        "claude-code", "codex", "github-copilot", "gemini-cli",
        "minimax-code", "workbuddy", "codebuddy", "amp",
        "kiro", "deepseek-harness", "antigravity", "mistral-vibe",
        "qwen-code", "zcode", "kimi-code", "pi",
    ]

    private static let monochromeTargetIds: Set<String> = [
        "cursor", "opencode", "openclaw", "hermes-agent",
        "windsurf", "trae", "trae-cn", "roo-code",
        "cline", "grok-build", "qoder", "kilo-code", "goose",
    ]

    private static let tintedFallbackTargetIds: Set<String> = [
        "junie", "openhands", "zencoder",
    ]

    private struct RenderAssetCacheKey: Hashable {
        let targetId: String
        let rgba: UInt32
        let isEnabled: Bool
        let theme: DesktopThemeMode
        let cropToVisibleBounds: Bool
    }

    private static let cache = NSCache<NSString, NSImage>()
    private static let symbolCache = NSCache<NSString, NSImage>()
    private static let cachedResourceDirectories = resourceDirectories()
    private static var renderAssetCache: [RenderAssetCacheKey: AgentIconRenderAsset] = [:]
    private static var missingBaseImageFileNames = Set<String>()

    static let allTargetIds: [String] = iconFileNames.keys.sorted()

    static func fileName(for targetId: String) -> String? {
        iconFileNames[targetId]
    }

    static func renderStyle(for targetId: String) -> AgentIconRenderStyle? {
        if fullColorTargetIds.contains(targetId) {
            return .fullColor
        }
        if monochromeTargetIds.contains(targetId) {
            return .monochrome
        }
        if tintedFallbackTargetIds.contains(targetId) {
            return .tintedFallback
        }
        return nil
    }

    static func image(for targetId: String) -> NSImage? {
        guard let fileName = fileName(for: targetId) else {
            return nil
        }
        if let cached = cache.object(forKey: fileName as NSString) {
            return cached
        }
        if missingBaseImageFileNames.contains(fileName) {
            return nil
        }

        for directory in cachedResourceDirectories {
            let url = directory.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path),
               let image = IconBitmapRenderer.loadImage(from: url) {
                cache.setObject(image, forKey: fileName as NSString)
                return image
            }
        }

        missingBaseImageFileNames.insert(fileName)
        return nil
    }

    static func renderAsset(
        for targetId: String,
        foreground: NSColor,
        cropToVisibleBounds: Bool = false
    ) -> AgentIconRenderAsset? {
        renderAsset(
            for: targetId,
            foreground: foreground,
            isEnabled: true,
            theme: IconBitmapRenderer.inferredTheme(from: foreground),
            cropToVisibleBounds: cropToVisibleBounds
        )
    }

    static func renderAsset(
        for targetId: String,
        foreground: NSColor,
        isEnabled: Bool,
        theme: DesktopThemeMode,
        cropToVisibleBounds: Bool = false
    ) -> AgentIconRenderAsset? {
        guard let style = renderStyle(for: targetId) else {
            return nil
        }

        let effectiveRGBA: UInt32 = switch style {
        case .fullColor:
            0
        case .monochrome:
            IconBitmapRenderer.quantizedRGBA(foreground)
        case .tintedFallback:
            isEnabled ? 0 : IconBitmapRenderer.quantizedRGBA(foreground)
        }

        let cacheKey = RenderAssetCacheKey(
            targetId: targetId,
            rgba: effectiveRGBA,
            isEnabled: isEnabled,
            theme: theme,
            cropToVisibleBounds: cropToVisibleBounds
        )
        if let cached = renderAssetCache[cacheKey] {
            return cached
        }

        guard let baseImage = image(for: targetId) else {
            return nil
        }

        let renderedImage: NSImage?
        switch style {
        case .fullColor:
            if isEnabled {
                renderedImage = IconBitmapRenderer.renderFullColor(
                    baseImage,
                    cropToVisibleBounds: cropToVisibleBounds
                )
            } else {
                renderedImage = IconBitmapRenderer.renderDesaturated(
                    baseImage,
                    theme: theme,
                    cropToVisibleBounds: cropToVisibleBounds
                )
            }
        case .monochrome:
            renderedImage = IconBitmapRenderer.renderTintedMask(
                baseImage,
                tint: foreground,
                cropToVisibleBounds: cropToVisibleBounds
            )
        case .tintedFallback:
            let tintColor: NSColor
            if isEnabled, let brandColor = identityNSColor(for: targetId, theme: theme) {
                tintColor = brandColor
            } else {
                tintColor = foreground
            }
            renderedImage = IconBitmapRenderer.renderTintedMask(
                baseImage,
                tint: tintColor,
                cropToVisibleBounds: cropToVisibleBounds
            )
        }

        guard let finalImage = renderedImage else {
            return nil
        }

        let asset = AgentIconRenderAsset(
            image: finalImage,
            usesTemplateRendering: false,
            style: style
        )
        renderAssetCache[cacheKey] = asset
        return asset
    }

    static func symbolImage(
        for targetId: String,
        foreground: NSColor,
        cropToVisibleBounds: Bool = false
    ) -> NSImage? {
        guard let baseImage = image(for: targetId), let fileName = fileName(for: targetId) else {
            return nil
        }

        let rgbaKey = String(IconBitmapRenderer.quantizedRGBA(foreground), radix: 16)
        let cacheKey = "\(fileName)#\(rgbaKey)#crop:\(cropToVisibleBounds)"
        if let cached = symbolCache.object(forKey: cacheKey as NSString) {
            return cached
        }

        guard let image = IconBitmapRenderer.renderTintedMask(
            baseImage,
            tint: foreground,
            cropToVisibleBounds: cropToVisibleBounds
        ) else {
            return nil
        }
        symbolCache.setObject(image, forKey: cacheKey as NSString)
        return image
    }

    private static func identityNSColor(for targetId: String, theme: DesktopThemeMode) -> NSColor? {
        guard let swatch = AgentIdentityColorCatalog.swatch(for: targetId) else {
            return nil
        }
        let rgb = theme == .dark ? swatch.darkRGB : swatch.lightRGB
        return NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: 1.0
        )
    }

    private static func resourceDirectories() -> [URL] {
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources")
        return DesktopResourceLocator.resourceDirectories(
            subdirectory: "AgentIcons",
            bundle: DesktopResourceLocator.runtimeResourceBundle(),
            sourceRoot: sourceRoot
        )
    }
}
