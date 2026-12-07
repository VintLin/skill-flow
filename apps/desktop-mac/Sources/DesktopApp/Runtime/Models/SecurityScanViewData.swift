import Foundation

struct SecurityFindingViewData: Identifiable, Equatable, Sendable {
    let id: String
    let kind: String
    let level: String
    let file: String
    let line: Int
    let snippet: String
    let ruleID: String
}

struct SecurityScanSummaryViewData: Equatable, Sendable {
    let status: String
    let coverage: String
    let warningCount: Int
    let noteCount: Int
    let rootContentHash: String
    let scannerRevision: String
    let findings: [SecurityFindingViewData]

    init(
        status: String,
        coverage: String,
        warningCount: Int,
        noteCount: Int,
        rootContentHash: String,
        scannerRevision: String,
        findings: [SecurityFindingViewData] = []
    ) {
        self.status = status
        self.coverage = coverage
        self.warningCount = warningCount
        self.noteCount = noteCount
        self.rootContentHash = rootContentHash
        self.scannerRevision = scannerRevision
        self.findings = findings
    }

    var requiresReview: Bool {
        status == "warnings" || status == "partial" || status == "failed" || coverage == "partial" || warningCount > 0
    }
}

enum SecurityFindingKindLocalizer {
    static func localizedLabel(for kind: String, locale: Locale) -> String {
        let key = "security.scan.kind.\(kind)"
        let resolved = L10n.string(key, locale: locale)
        return resolved == key ? kind : resolved
    }
}

struct SecurityScanReportViewData: Equatable, Sendable {
    let schemaVersion: Int
    let scannerRevision: String
    let status: String
    let coverage: String
    let rootContentHash: String
    let filesScanned: Int
    let bytesScanned: Int
    let warningCount: Int
    let noteCount: Int
    let findings: [SecurityFindingViewData]
    let more: Int
    let scannedAt: String

    var isReviewRequired: Bool {
        status == "warnings" || status == "partial" || status == "failed" || warningCount > 0
    }
}

enum SecurityScanViewState: Equatable, Sendable {
    case unavailable
    case loading
    case loaded(SecurityScanReportViewData)
    case failed(String)
}
