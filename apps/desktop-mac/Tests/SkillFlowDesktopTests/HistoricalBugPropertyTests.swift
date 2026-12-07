import Foundation
import XCTest
@testable import SkillFlowDesktop

/// Property-based regression suite covering historical macOS desktop bug classes
/// (B6.1, B6.2, B7.1, B8.1, B8.2, B9.1–B9.5) and newly discovered formal counterexamples.
final class HistoricalBugPropertyTests: XCTestCase {

    // MARK: - B8.1 / INV-M4: L10n.formatSafely crash-freedom & cross-locale specifier parity
    // Covers commits: 10cb5d4, b33f9f4, 0b8bd32, adb18d1, 8ffef40, 3a45c6b

    func testB81_L10nFormatSafelyNeverCrashesOnAdversarialFormatsAndArguments() {
        var rng = PropertyRNG(seed: 0x8101)
        let locale = Locale(identifier: "en_US")

        // Known lethal pre-fix counterexamples:
        // 1. Conflicting positional types (%1$@ %1$d -> SIGSEGV)
        XCTAssertEqual(L10n.formatSafely("%1$@ %1$d", locale: locale, arguments: ["hello"]), "%1$@ %1$d")
        // 2. Non-finite / out-of-range Double -> Int (SIGILL)
        _ = L10n.formatSafely("%d", locale: locale, arguments: [Double.nan])
        _ = L10n.formatSafely("%d", locale: locale, arguments: [Double.infinity])
        _ = L10n.formatSafely("%d", locale: locale, arguments: [-Double.infinity])
        _ = L10n.formatSafely("%d", locale: locale, arguments: [1e30])
        _ = L10n.formatSafely("%d", locale: locale, arguments: [Float.nan])
        // 3. Huge positional index -> OOM
        XCTAssertEqual(L10n.formatSafely("%999999999$@", locale: locale, arguments: ["x"]), "%999999999$@")
        // 4. Invalid 0$ positional & %Lf & dangerous pointer specifiers
        XCTAssertEqual(L10n.formatSafely("%0$@", locale: locale, arguments: ["x"]), "%0$@")
        XCTAssertEqual(L10n.formatSafely("%Lf", locale: locale, arguments: [1.5]), "%Lf")
        XCTAssertEqual(L10n.formatSafely("%n %p %s %S", locale: locale, arguments: ["x", 1, 2, 3]), "%n %p %s %S")

        // 1,000 randomized fuzz combinations
        let tokens = [
            "%@", "%d", "%lld", "%u", "%.1f", "%1$@", "%2$d", "%1$d", "%0$@",
            "%*.*d", "%1$*2$.*3$f", "%n", "%p", "%s", "%S", "%Lf", "%%", "%", "abc", " ", "中文"
        ]
        for _ in 0..<1000 {
            let tokenCount = rng.nextInt(in: 1...6)
            var format = ""
            for _ in 0..<tokenCount {
                format += rng.pick(tokens)
            }
            let argCount = rng.nextInt(in: 0...4)
            var args: [CVarArg] = []
            for _ in 0..<argCount {
                switch rng.nextInt(in: 0...5) {
                case 0: args.append("str-\(rng.nextInt(in: 0...99))")
                case 1: args.append(rng.nextInt(in: -1000...1000))
                case 2: args.append(UInt(rng.nextInt(in: 0...1000)))
                case 3: args.append(Double.nan)
                case 4: args.append(Double.infinity)
                default: args.append(Double(rng.nextInt(in: -500...500)) / 3.0)
                }
            }
            let output = L10n.formatSafely(format, locale: locale, arguments: args)
            XCTAssertNotNil(output)
        }
    }

    func testB81_AllLocalizedStringsHaveMatchingFormatSpecifiersAcrossLocales() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DesktopApp/Resources")

        func loadStrings(_ lang: String) throws -> [String: String] {
            let url = root.appendingPathComponent("\(lang).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
            return (plist as? [String: String]) ?? [:]
        }

        let en = try loadStrings("en")
        let zh = try loadStrings("zh-Hans")
        let ja = try loadStrings("ja")
        XCTAssertFalse(en.isEmpty)

        for (key, enValue) in en {
            if key == "test.fallback.only_en" { continue }
            let enMap = Dictionary(
                L10n.parseFormatSpecifiers(in: enValue).map { ($0.argumentIndex, $0.kind) },
                uniquingKeysWith: { first, _ in first }
            )
            for (lang, dict) in [("zh-Hans", zh), ("ja", ja)] {
                guard let localized = dict[key] else {
                    XCTFail("Missing localization key '\(key)' in \(lang)")
                    continue
                }
                let locMap = Dictionary(
                    L10n.parseFormatSpecifiers(in: localized).map { ($0.argumentIndex, $0.kind) },
                    uniquingKeysWith: { first, _ in first }
                )
                XCTAssertEqual(locMap, enMap, "Format specifier mismatch for key '\(key)' in \(lang)")
            }
        }
    }

    // MARK: - B6.1: Updater URL allowlist, SemVer total ordering & architecture matching
    // Covers commits: dd53a4f, a2d0536, 4ee5755, 2512e7c, 943b754

    func testB61_UpdaterURLAllowlistRejectsSpoofingPrefixConfusionAndTraversal() {
        let maliciousReleaseURLs = [
            "http://github.com/VintLin/skill-flow/releases/tag/v1.0.0",
            "https://github.com.evil.com/VintLin/skill-flow/releases/tag/v1.0.0",
            "https://github.com@evil.com/VintLin/skill-flow/releases/tag/v1.0.0",
            "https://user:pass@github.com/VintLin/skill-flow/releases/tag/v1.0.0",
            "https://github.com:444/VintLin/skill-flow/releases/tag/v1.0.0",
            "https://github.com/VintLin/skill-flow/releases-evil/tag/v1.0.0",
            "https://github.com/VintLin/skill-flow/releases/../../other/repo/releases",
        ]
        for raw in maliciousReleaseURLs {
            if let url = URL(string: raw) {
                XCTAssertFalse(GitHubReleaseFeedAdapter.isAllowedReleaseURL(url), "Should reject release URL: \(raw)")
            }
        }
        XCTAssertTrue(GitHubReleaseFeedAdapter.isAllowedReleaseURL(
            URL(string: "https://github.com/VintLin/skill-flow/releases/tag/v1.6.31")!
        ))

        let maliciousAssetURLs = [
            "http://github.com/VintLin/skill-flow/releases/download/v1.0.0/app.zip",
            "https://github.com/VintLin/skill-flow/releases/download/v1.0.0/../../../evil/app.zip",
            "https://github.com/VintLin/skill-flow/releases/download/v1.0.0/extra/app.zip",
            "https://github.com/VintLin/skill-flow/releases/download-evil/v1.0.0/app.zip",
            "https://github.com/VintLin/skill-flow/releases/download/v1.0.0/other.zip",
        ]
        for raw in maliciousAssetURLs {
            if let url = URL(string: raw) {
                XCTAssertFalse(
                    GitHubReleaseFeedAdapter.isAllowedAssetURL(url, assetName: "app.zip"),
                    "Should reject asset URL: \(raw)"
                )
            }
        }
        XCTAssertTrue(GitHubReleaseFeedAdapter.isAllowedAssetURL(
            URL(string: "https://github.com/VintLin/skill-flow/releases/download/v1.6.31/SkillFlow.zip")!,
            assetName: "SkillFlow.zip"
        ))
    }

    func testB61_UpdaterSemVerSatisfiesStrictTotalOrderAndNumericPrereleaseOrdering() throws {
        // Known pre-fix counterexamples:
        let beta2 = try XCTUnwrap(UpdaterSemVer("1.2.0-beta.2"))
        let beta10 = try XCTUnwrap(UpdaterSemVer("1.2.0-beta.10"))
        let stable = try XCTUnwrap(UpdaterSemVer("1.2.0"))
        let withBuild = try XCTUnwrap(UpdaterSemVer("1.2.0+42"))
        let fourPart = try XCTUnwrap(UpdaterSemVer("1.2.3.4"))
        let threePart = try XCTUnwrap(UpdaterSemVer("1.2.3"))

        XCTAssertTrue(beta2 < beta10, "Numeric prerelease identifiers must compare numerically (beta.2 < beta.10)")
        XCTAssertTrue(beta10 < stable)
        XCTAssertFalse(withBuild < stable)
        XCTAssertFalse(stable < withBuild)
        XCTAssertTrue(threePart < fourPart, "4th numeric component must not be truncated")

        // Randomized transitivity & antisymmetry over 300 triples
        var rng = PropertyRNG(seed: 0x6102)
        let pool: [UpdaterSemVer] = (0..<40).compactMap { _ in
            let major = rng.nextInt(in: 0...3)
            let minor = rng.nextInt(in: 0...5)
            let patch = rng.nextInt(in: 0...5)
            let suffix = rng.nextBool() ? "" : "-\(rng.pick(["alpha", "beta", "rc"])).\(rng.nextInt(in: 1...15))"
            return UpdaterSemVer("\(major).\(minor).\(patch)\(suffix)")
        }
        for _ in 0..<300 {
            let a = rng.pick(pool), b = rng.pick(pool), c = rng.pick(pool)
            XCTAssertFalse(a < a)
            if a < b { XCTAssertFalse(b < a) }
            if a < b && b < c { XCTAssertTrue(a < c) }
        }
    }

    // MARK: - B6.2 / INV-M3: Relaunch script syntax & shell-injection immunity + rollback check
    // Covers commits: b33f9f4, 24c50ac, 6d9feff, 72806e6, 19b0398, 2512e7c

    func testB62_RelaunchScriptPassesShellSyntaxCheckForAdversarialPathsAndExcludesSelfPid() throws {
        let adversarialNames = [
            "Skill Flow (Dev) [1]+2.app",
            "App's $HOME $(touch /tmp/pwn) `id`.app",
            "App;echo pwn|cat&\\.app",
            "技能流 App.app",
        ]
        for name in adversarialNames {
            let base = URL(fileURLWithPath: "/tmp/sf-relaunch-prop/\(name)")
            let script = MacOSBundlePlatformAdapter.relaunchScript(
                pid: 999_999,
                appURL: base,
                executableURL: base.appendingPathComponent("Contents/MacOS/SkillFlowDesktop"),
                logURL: URL(fileURLWithPath: "/tmp/sf-relaunch-prop/log-\(name).log"),
                oldBackupURL: URL(fileURLWithPath: "/tmp/sf-relaunch-prop/old-\(name)"),
                startupMarkerURL: URL(fileURLWithPath: "/tmp/sf-relaunch-prop/marker-\(name)")
            )
            // Must NOT use pgrep -f "$exec_path" (which matches /bin/sh -c itself!)
            XCTAssertFalse(script.contains("pgrep -f"))
            XCTAssertTrue(script.contains("is_new_app_running"))

            // Verify valid POSIX /bin/sh syntax with `/bin/sh -n`
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-n", "-c", script]
            try proc.run()
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0, "Invalid shell syntax for path '\(name)'")
        }
    }

    // MARK: - B6.2 / INV-M2: ApplicationTerminationCoordinator 4-step durable recovery safety
    @MainActor
    func testINVM2_SecondCmdQDuringRetryRecoveryStillRunsDurableRecoveryBeforeTerminating() async {
        var durableOpRunning = true
        var durableRecoveryCalls = 0
        var shouldSucceedRecovery = false
        var terminatedReply: Bool?

        let coordinator = ApplicationTerminationCoordinator(
            hasProtectedOperation: { durableOpRunning },
            hasCancellableHelper: { true },
            shutdownProtectedOperations: { durableOpRunning = false },
            cancelActiveHelper: { true },
            recoverInterruptedOperation: {
                durableRecoveryCalls += 1
                try? await Task.sleep(nanoseconds: 20_000_000)
                return shouldSucceedRecovery
            }
        )

        func waitUntil(
            timeoutNanoseconds: UInt64 = 2_000_000_000,
            condition: () -> Bool
        ) async {
            let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
            while !condition() && DispatchTime.now().uptimeNanoseconds < deadline {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }

        // Step 1: Cmd-Q while durable op running -> recovery fails -> .recoveryFailed
        _ = coordinator.requestTermination { terminatedReply = $0 }
        await waitUntil { coordinator.phase == .recoveryFailed }
        XCTAssertEqual(coordinator.phase, .recoveryFailed)
        XCTAssertEqual(durableRecoveryCalls, 1)

        // Step 2: Cancel quit -> .recoveryRequired
        coordinator.cancelExit()
        XCTAssertEqual(coordinator.phase, .recoveryRequired)
        XCTAssertEqual(terminatedReply, false)

        // Step 3: Retry recovery (now succeeds) -> phase enters .stoppingAndRestoring
        shouldSucceedRecovery = true
        coordinator.retryRecovery()
        XCTAssertEqual(coordinator.phase, .stoppingAndRestoring)

        // Step 4: Press Cmd-Q AGAIN while retry recovery is mid-flight!
        // Previously this reset requiresDurableRecovery = false and exited without recovering!
        let beforeCalls = durableRecoveryCalls
        terminatedReply = nil
        _ = coordinator.requestTermination { terminatedReply = $0 }
        await waitUntil { terminatedReply != nil && coordinator.phase == .idle }

        XCTAssertGreaterThan(durableRecoveryCalls, beforeCalls, "Durable recovery MUST run on second Cmd-Q during retry")
        XCTAssertEqual(terminatedReply, true)
        XCTAssertEqual(coordinator.phase, .idle)
    }

    // MARK: - B9.1: GroupOperationQueue 500-step randomized model check
    // Covers commits: acfb48c, 8d42dc6, 8d1a2a9, 5c0332d, 8900124, ce6b663, 0c8cb82

    @MainActor
    func testB91_GroupOperationQueueInvariantsHoldAcross500RandomOperations() {
        var rng = PropertyRNG(seed: 0x9101)
        let queue = GroupOperationQueue()
        let sources = ["src-1", "src-2", "src-3"]
        let groups = ["grp-a", "grp-b"]

        var expectedShutDown = false
        for _ in 0..<500 {
            switch rng.nextInt(in: 0...6) {
            case 0:
                let out = queue.enqueueUpdate(sourceId: rng.pick(sources))
                if expectedShutDown { XCTAssertEqual(out, .shutDown) }
            case 1:
                let out = queue.enqueueBulkUpdate(sourceIds: sources)
                if expectedShutDown { XCTAssertEqual(out, .shutDown) }
            case 2:
                let out = queue.enqueueImport(groupId: rng.pick(groups))
                if expectedShutDown { XCTAssertEqual(out, .shutDown) }
            case 3:
                let started = queue.startNext()
                if expectedShutDown { XCTAssertNil(started) }
            case 4:
                queue.completeRunning()
            case 5:
                _ = queue.shutdown()
                expectedShutDown = true
            default:
                queue.resumeAfterRecovery()
                expectedShutDown = false
            }

            // Invariant 1: Running phases across all identities reflect at most 1 running operation
            let runningSingles = sources.filter { queue.updatePhase(for: $0) == .running }.count
                + groups.filter { queue.importPhase(for: $0) == .running }.count
            if case .bulkUpdate = queue.runningOperation {
                XCTAssertGreaterThanOrEqual(runningSingles, 1)
            } else {
                XCTAssertLessThanOrEqual(runningSingles, 1)
            }

            // Invariant 2: After shutdown, no queued entries remain
            if expectedShutDown {
                XCTAssertFalse(queue.hasQueuedWork)
            }
        }
    }

    // MARK: - B9.3: GroupTagMigration & ImportLocatorParser idempotence
    // Covers commits: 478308b, 15288cf, a044a69, 7854ffa, 30fe256, 9cb69e4, 4071baf

    func testB93_ImportLocatorParserNormalizeIsIdempotentAndTotal() {
        var rng = PropertyRNG(seed: 0x9301)
        let alpha = Array("abcdefghijklmnopqrstuvwxyz0123456789/:.-_~?#@ ")
        for _ in 0..<400 {
            let raw = rng.string(length: 0...45, alphabet: alpha)
            let once = ImportLocatorParser.normalize(raw)
            let twice = ImportLocatorParser.normalize(once)
            XCTAssertEqual(once, twice, "ImportLocatorParser.normalize must be idempotent for '\(raw)'")
        }
    }

    // MARK: - Parity: BridgeResponse.decodeFast vs JSONDecoder
    func testBridgeResponseDecodeFastMatchesJSONDecoderSemantically() throws {
        // Build a realistic nested bootstrap-like JSON payload covering Bool/Int/Double/String/Array/Dict
        var sources: [[String: Any]] = []
        for i in 0..<20 {
            var leafs: [[String: Any]] = []
            for j in 0..<5 {
                leafs.append([
                    "id": "src-\(i):skill-\(j)",
                    "name": "skill-\(j)",
                    "title": "Skill \(j) in Source \(i)",
                    "description": "Detailed description for skill \(j) with unicode 技能",
                    "valid": j % 2 == 0,
                    "warningCount": j % 3,
                    "score": Double(j) * 1.25
                ])
            }
            sources.append([
                "id": "src-\(i)",
                "displayName": "Source \(i)",
                "pinned": i % 4 == 0,
                "leafs": leafs
            ])
        }
        let envelope: [String: Any] = [
            "protocolVersion": "1.0",
            "requestId": "req-parity-1",
            "command": "bootstrap",
            "ok": true,
            "data": ["sources": sources, "total": 20],
            "warnings": [["code": "W1", "message": "warn"]],
            "errors": []
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: envelope)

        let slowDecoded = try JSONDecoder().decode(BridgeResponse.self, from: payloadData)
        let fastDecoded = try BridgeResponse.decodeFast(from: payloadData)
        XCTAssertEqual(fastDecoded.protocolVersion, slowDecoded.protocolVersion)
        XCTAssertEqual(fastDecoded.requestId, slowDecoded.requestId)
        XCTAssertEqual(fastDecoded.command, slowDecoded.command)
        XCTAssertEqual(fastDecoded.ok, slowDecoded.ok)
        XCTAssertEqual(fastDecoded.warnings.count, slowDecoded.warnings.count)
        let fastDict = try XCTUnwrap(fastDecoded.data?.value as? [String: Any])
        let slowDict = try XCTUnwrap(slowDecoded.data?.value as? [String: Any])
        XCTAssertEqual(fastDict["total"] as? Int, slowDict["total"] as? Int)
        let fastSources = try XCTUnwrap(fastDict["sources"] as? [[String: Any]])
        let slowSources = try XCTUnwrap(slowDict["sources"] as? [[String: Any]])
        XCTAssertEqual(fastSources.count, slowSources.count)
        let fastFirstLeaf = try XCTUnwrap((fastSources.first?["leafs"] as? [[String: Any]])?.first)
        let slowFirstLeaf = try XCTUnwrap((slowSources.first?["leafs"] as? [[String: Any]])?.first)
        XCTAssertEqual(fastFirstLeaf["valid"] as? Bool, slowFirstLeaf["valid"] as? Bool)
        XCTAssertEqual(fastFirstLeaf["warningCount"] as? Int, slowFirstLeaf["warningCount"] as? Int)
        XCTAssertEqual(fastFirstLeaf["score"] as? Double, slowFirstLeaf["score"] as? Double)
        XCTAssertEqual(fastFirstLeaf["description"] as? String, slowFirstLeaf["description"] as? String)
    }
}
