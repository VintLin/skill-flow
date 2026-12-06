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

    var requiresReview: Bool {
        status == "warnings" || status == "partial" || status == "failed" || coverage == "partial" || warningCount > 0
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
