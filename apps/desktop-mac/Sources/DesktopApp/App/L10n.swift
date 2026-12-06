import Foundation

enum L10n {
    private static let table = "Localizable"

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var bundlesByIdentifier: [String: Bundle?] = [:]
        private var resolvedStrings: [String: String] = [:]

        func bundle(for identifier: String, loader: () -> Bundle?) -> Bundle? {
            lock.lock()
            if let cached = bundlesByIdentifier[identifier] {
                lock.unlock()
                return cached
            }
            lock.unlock()

            let loaded = loader()
            lock.lock()
            bundlesByIdentifier[identifier] = loaded
            lock.unlock()
            return loaded
        }

        func localizedString(cacheKey: String, loader: () -> String) -> String {
            lock.lock()
            if let cached = resolvedStrings[cacheKey] {
                lock.unlock()
                return cached
            }
            lock.unlock()

            let resolved = loader()
            lock.lock()
            resolvedStrings[cacheKey] = resolved
            lock.unlock()
            return resolved
        }
    }

    private static let cache = Cache()
    private static let cachedResourceBundle: Bundle = DesktopResourceLocator.runtimeResourceBundle() ?? Bundle.main
    private static let cachedFallbackBundle: Bundle = resolveBundle(forLocalizationIdentifier: DesktopLanguage.fallback.localeIdentifier) ?? cachedResourceBundle
    private static let formatSpecifierRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"%(?:(\d+)\$)?[-+#0 ]*(?:(\*(?:(\d+)\$)?)|\d+)?(?:\.(?:(\*(?:(\d+)\$)?)|\d+))?(?:(hh|h|ll|l|L|q|t|z|j))?([@dDiIuUxXoOfFeEgGaAcCsSpn%])"#
    )

    static func string(_ key: String, locale: Locale? = nil, arguments: [CVarArg] = []) -> String {
        let supportedIdentifier = locale.flatMap { DesktopLanguage.supportedIdentifier(for: $0.identifier) }
        let cacheKey = "\(supportedIdentifier ?? "_")\u{001F}\(key)"
        let format = cache.localizedString(cacheKey: cacheKey) {
            let localizedFormat = localizedBundle(forSupportedIdentifier: supportedIdentifier)
                .localizedString(forKey: key, value: key, table: table)
            return localizedFormat == key
                ? fallbackBundle.localizedString(forKey: key, value: key, table: table)
                : localizedFormat
        }
        guard !arguments.isEmpty else {
            return format
        }
        return formatSafely(
            format,
            locale: locale ?? Locale(identifier: DesktopLanguage.fallback.localeIdentifier),
            arguments: arguments
        )
    }

    static func formatSafely(_ format: String, locale: Locale, arguments: [CVarArg]) -> String {
        let specs = parseFormatSpecifiers(in: format)
        guard !specs.isEmpty else {
            return format
        }
        guard !specs.contains(where: { $0.kind == .unsupportedPointer || $0.argumentIndex <= 0 }) else {
            return format
        }
        let maxIndex = specs.map(\.argumentIndex).max() ?? 0
        let maxAllowedIndex = max(arguments.count, 64)
        guard maxIndex > 0, maxIndex <= maxAllowedIndex else {
            return format
        }

        var kindsByIndex: [Int: FormatArgumentKind] = [:]
        for spec in specs {
            if let existing = kindsByIndex[spec.argumentIndex], existing != spec.kind {
                return format
            }
            kindsByIndex[spec.argumentIndex] = spec.kind
        }

        var normalized: [CVarArg] = []
        normalized.reserveCapacity(maxIndex)
        for index in 1...maxIndex {
            let expectedKind = kindsByIndex[index] ?? .object
            if index <= arguments.count {
                normalized.append(coerceArgument(arguments[index - 1], for: expectedKind))
            } else {
                normalized.append(defaultArgument(for: expectedKind))
            }
        }
        return String(format: format, locale: locale, arguments: normalized)
    }

    enum FormatArgumentKind: Equatable {
        case object
        case signedInteger
        case unsignedInteger
        case floatingPoint
        case unsupportedPointer
    }

    struct FormatSpecifier: Equatable {
        let argumentIndex: Int
        let rawToken: String
        let kind: FormatArgumentKind
    }

    static func parseFormatSpecifiers(in format: String) -> [FormatSpecifier] {
        guard let regex = formatSpecifierRegex else { return [] }
        let nsFormat = format as NSString
        let matches = regex.matches(in: format, range: NSRange(location: 0, length: nsFormat.length))
        var result: [FormatSpecifier] = []
        var sequentialIndex = 1
        for match in matches {
            let lengthModifier = match.range(at: 6).location != NSNotFound
                ? nsFormat.substring(with: match.range(at: 6))
                : ""
            let conversion = nsFormat.substring(with: match.range(at: 7))
            if conversion == "%" { continue }
            let rawToken = nsFormat.substring(with: match.range)

            if match.range(at: 2).location != NSNotFound {
                let widthIndex: Int
                if match.range(at: 3).location != NSNotFound {
                    let parsed = Int(nsFormat.substring(with: match.range(at: 3))) ?? 0
                    widthIndex = parsed > 0 ? parsed : 0
                } else {
                    widthIndex = sequentialIndex
                    sequentialIndex += 1
                }
                result.append(FormatSpecifier(argumentIndex: widthIndex, rawToken: "*", kind: widthIndex > 0 ? .signedInteger : .unsupportedPointer))
            }

            if match.range(at: 4).location != NSNotFound {
                let precisionIndex: Int
                if match.range(at: 5).location != NSNotFound {
                    let parsed = Int(nsFormat.substring(with: match.range(at: 5))) ?? 0
                    precisionIndex = parsed > 0 ? parsed : 0
                } else {
                    precisionIndex = sequentialIndex
                    sequentialIndex += 1
                }
                result.append(FormatSpecifier(argumentIndex: precisionIndex, rawToken: ".*", kind: precisionIndex > 0 ? .signedInteger : .unsupportedPointer))
            }

            let index: Int
            if match.range(at: 1).location != NSNotFound {
                let parsed = Int(nsFormat.substring(with: match.range(at: 1))) ?? 0
                index = parsed > 0 ? parsed : 0
            } else {
                index = sequentialIndex
                sequentialIndex += 1
            }
            let kind: FormatArgumentKind
            if lengthModifier == "L" || index <= 0 {
                kind = .unsupportedPointer
            } else {
                switch conversion {
                case "@":
                    kind = .object
                case "d", "D", "i", "I", "c", "C":
                    kind = .signedInteger
                case "u", "U", "x", "X", "o", "O":
                    kind = .unsignedInteger
                case "f", "F", "e", "E", "g", "G", "a", "A":
                    kind = .floatingPoint
                case "s", "S", "p", "n":
                    kind = .unsupportedPointer
                default:
                    kind = .object
                }
            }
            result.append(FormatSpecifier(
                argumentIndex: index,
                rawToken: rawToken,
                kind: kind
            ))
        }
        return result
    }

    private static func coerceArgument(_ value: CVarArg, for kind: FormatArgumentKind) -> CVarArg {
        switch kind {
        case .object:
            if let string = value as? String { return string }
            if let string = value as? NSString { return string }
            if let object = value as? NSObject { return object }
            return String(describing: value)
        case .signedInteger:
            if let v = value as? Int { return v }
            if let v = value as? Int64 { return v }
            if let v = value as? Int32 { return v }
            if let v = value as? Int16 { return Int(v) }
            if let v = value as? Int8 { return Int(v) }
            if let v = value as? UInt { return Int(bitPattern: v) }
            if let v = value as? Double {
                guard v.isFinite, v >= Double(Int.min), v < Double(Int.max) else { return 0 }
                return Int(v)
            }
            if let v = value as? Float {
                guard v.isFinite, v >= Float(Int.min), v < Float(Int.max) else { return 0 }
                return Int(v)
            }
            if let v = value as? String { return Int(v) ?? 0 }
            if let v = value as? NSNumber { return v.intValue }
            return 0
        case .unsignedInteger:
            if let v = value as? UInt { return v }
            if let v = value as? UInt64 { return v }
            if let v = value as? UInt32 { return v }
            if let v = value as? Int { return UInt(max(0, v)) }
            if let v = value as? Int64 { return UInt64(max(0, v)) }
            if let v = value as? String { return UInt(v) ?? 0 }
            if let v = value as? NSNumber { return v.uintValue }
            return UInt(0)
        case .floatingPoint:
            if let v = value as? Double { return v }
            if let v = value as? Float { return Double(v) }
            if let v = value as? Int { return Double(v) }
            if let v = value as? Int64 { return Double(v) }
            if let v = value as? String { return Double(v) ?? 0.0 }
            if let v = value as? NSNumber { return v.doubleValue }
            return 0.0
        case .unsupportedPointer:
            return ""
        }
    }

    private static func defaultArgument(for kind: FormatArgumentKind) -> CVarArg {
        switch kind {
        case .object: return ""
        case .signedInteger: return 0
        case .unsignedInteger: return UInt(0)
        case .floatingPoint: return 0.0
        case .unsupportedPointer: return ""
        }
    }

    private static func localizedBundle(forSupportedIdentifier identifier: String?) -> Bundle {
        guard let identifier, let bundle = bundle(forLocalizationIdentifier: identifier) else {
            return resourceBundle
        }
        return bundle
    }

    private static var fallbackBundle: Bundle {
        cachedFallbackBundle
    }

    private static func bundle(forLocalizationIdentifier identifier: String) -> Bundle? {
        cache.bundle(for: identifier) {
            resolveBundle(forLocalizationIdentifier: identifier)
        }
    }

    private static func resolveBundle(forLocalizationIdentifier identifier: String) -> Bundle? {
        let candidates = [identifier, identifier.lowercased()]
        for candidate in candidates {
            guard let path = resourceBundle.path(forResource: candidate, ofType: "lproj") else {
                continue
            }
            if let bundle = Bundle(path: path) {
                return bundle
            }
        }
        return nil
    }

    private static var resourceBundle: Bundle {
        cachedResourceBundle
    }
}
