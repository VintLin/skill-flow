import Foundation
import XCTest

@testable import SkillFlowDesktop

final class LocalGitAssociationTests: XCTestCase {
    func testParsesAssociationGroupsAndConversionResultFromBridgeResponses() {
        let detectResponse = BridgeResponse(
            protocolVersion: "1.0",
            requestId: "req-detect",
            command: .detectLocalGitAssociations,
            ok: true,
            data: AnyCodable([
                "groups": [
                    [
                        "id": "git-assoc:actionbook/actionbook",
                        "canonicalRepo": "actionbook/actionbook",
                        "gitLocator": "https://github.com/actionbook/actionbook.git",
                        "owner": "actionbook",
                        "repo": "actionbook",
                        "signalKind": "agents-skill-lock",
                        "confidence": "high",
                        "signalDetail": "~/.agents/.skill-lock.json (actionbook/actionbook)",
                        "members": [
                            [
                                "sourceId": "actionbook",
                                "displayName": "actionbook",
                                "localPath": "/tmp/actionbook",
                                "skillNames": ["actionbook"],
                                "signalKind": "agents-skill-lock",
                                "signalDetail": "~/.agents/.skill-lock.json (actionbook/actionbook)",
                                "localDiffersFromInstalled": false,
                            ],
                            [
                                "sourceId": "extract",
                                "displayName": "extract",
                                "localPath": "/tmp/extract",
                                "skillNames": ["extract"],
                                "signalKind": "agents-skill-lock",
                                "signalDetail": "~/.agents/.skill-lock.json (actionbook/actionbook)",
                                "localDiffersFromInstalled": true,
                            ],
                        ],
                    ],
                ],
            ]),
            warnings: [],
            errors: []
        )

        let groups = LocalGitAssociationParser.parseGroups(from: detectResponse)
        XCTAssertEqual(groups.count, 1)
        let first = try! XCTUnwrap(groups.first)
        XCTAssertEqual(first.canonicalRepo, "actionbook/actionbook")
        XCTAssertFalse(first.isExistingGitSource)
        XCTAssertTrue(first.isHighConfidence)
        XCTAssertTrue(first.hasLocalDifference)
        XCTAssertEqual(first.memberSourceIds, ["actionbook", "extract"])

        let convertResponse = BridgeResponse(
            protocolVersion: "1.0",
            requestId: "req-convert",
            command: .convertLocalSourcesToGit,
            ok: true,
            data: AnyCodable([
                "targetSourceId": "actionbook-actionbook",
                "targetDisplayName": "actionbook",
                "canonicalRepo": "actionbook/actionbook",
                "gitLocator": "https://github.com/actionbook/actionbook.git",
                "createdNewGitSource": true,
                "mergedLocalSourceIds": ["actionbook", "extract"],
                "matchedSkillNames": ["actionbook", "extract"],
                "migratedTagCount": 2,
                "migratedNoteCount": 1,
            ]),
            warnings: [],
            errors: []
        )
        let result = try! XCTUnwrap(LocalGitAssociationParser.parseConversionResult(from: convertResponse))
        XCTAssertEqual(result.targetSourceId, "actionbook-actionbook")
        XCTAssertTrue(result.createdNewGitSource)
        XCTAssertEqual(result.mergedLocalSourceIds, ["actionbook", "extract"])
        XCTAssertEqual(result.migratedTagCount, 2)
        XCTAssertEqual(result.migratedNoteCount, 1)
    }

    func testLocalScanTakeoverModeResolvesGitLocatorOnlyForValidGitProvenance() {
        let lockProvenance = LocalScanProvenancePayload(
            tier: "L2-installer",
            matchedSourceId: nil,
            matchKind: nil,
            label: "actionbook/actionbook",
            upstreamLocator: "https://github.com/actionbook/actionbook.git",
            installerKind: "agents-skill-lock",
            staleMetadata: nil,
            repoRoot: nil,
            remoteUrl: nil
        )
        XCTAssertEqual(
            LocalScanTakeoverMode.resolvableGitLocator(from: lockProvenance),
            "https://github.com/actionbook/actionbook.git"
        )

        let gitRootProvenance = LocalScanProvenancePayload(
            tier: "L3-git-root",
            matchedSourceId: nil,
            matchKind: nil,
            label: "my-repo",
            upstreamLocator: nil,
            installerKind: nil,
            staleMetadata: nil,
            repoRoot: "/Users/dev/my-repo",
            remoteUrl: "git@github.com:acme/my-repo.git"
        )
        XCTAssertEqual(
            LocalScanTakeoverMode.resolvableGitLocator(from: gitRootProvenance),
            "git@github.com:acme/my-repo.git"
        )

        let clawhubProvenance = LocalScanProvenancePayload(
            tier: "L2-installer",
            matchedSourceId: nil,
            matchKind: nil,
            label: "find-skills",
            upstreamLocator: "clawhub:find-skills",
            installerKind: "clawhub",
            staleMetadata: nil,
            repoRoot: nil,
            remoteUrl: nil
        )
        XCTAssertNil(LocalScanTakeoverMode.resolvableGitLocator(from: clawhubProvenance))
    }
}
