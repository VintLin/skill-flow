import Foundation
import XCTest

@testable import SkillFlowDesktop

final class DesktopLocalizationTests: XCTestCase {
    private enum DesktopLocalizedStringsLoadError: Error {
        case fileNotFound(URL)
        case invalidPropertyList(URL, underlying: Error)
        case invalidRootObject(URL, actualType: String)
        case nonStringValue(URL, key: String, actualType: String)
    }

    private let supportedLocales = [
        Locale(identifier: "zh-Hans"),
        Locale(identifier: "en"),
        Locale(identifier: "ja"),
    ]

    private func loadRecommendations() -> [ImportRecommendationEntry] {
        let recommendations = ImportRecommendationLoader.load()
        XCTAssertFalse(recommendations.isEmpty)
        return recommendations
    }

    private func loadDesktopLocalizedStrings(localeIdentifier: String) throws -> [String: String] {
        let fileURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DesktopApp/Resources/\(localeIdentifier).lproj/Localizable.strings")
        return try loadDesktopLocalizedStrings(from: fileURL)
    }

    private func loadDesktopLocalizedStrings(from fileURL: URL) throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw DesktopLocalizedStringsLoadError.fileNotFound(fileURL)
        }

        let data = try Data(contentsOf: fileURL)

        let propertyList: Any
        do {
            propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw DesktopLocalizedStringsLoadError.invalidPropertyList(fileURL, underlying: error)
        }

        guard let dictionary = propertyList as? [String: Any] else {
            throw DesktopLocalizedStringsLoadError.invalidRootObject(
                fileURL,
                actualType: String(describing: type(of: propertyList))
            )
        }

        var localizedStrings: [String: String] = [:]
        localizedStrings.reserveCapacity(dictionary.count)

        for key in dictionary.keys.sorted() {
            guard let value = dictionary[key] else {
                continue
            }
            guard let stringValue = value as? String else {
                throw DesktopLocalizedStringsLoadError.nonStringValue(
                    fileURL,
                    key: key,
                    actualType: String(describing: type(of: value))
                )
            }
            localizedStrings[key] = stringValue
        }

        return localizedStrings
    }

    private func makeTemporaryFileURL(filename: String = UUID().uuidString) throws -> URL {
        let directoryURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "DesktopLocalizationTests-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directoryURL)
        }
        return directoryURL.appendingPathComponent(filename)
    }

    private func userFacingDesktopLocalizedStrings(localeIdentifier: String) throws -> [(key: String, value: String)] {
        let localizedStrings = try loadDesktopLocalizedStrings(localeIdentifier: localeIdentifier)
        return localizedStrings
            .filter { key, _ in
                key.hasPrefix("toast.") || key.hasPrefix("bridge.error.") || key.hasPrefix("issue.detail.")
            }
            .sorted { lhs, rhs in lhs.key < rhs.key }
    }

    func testDesktopLanguageNormalizesSupportedIdentifiers() {
        XCTAssertEqual(DesktopLanguage.supportedIdentifier(for: "en-US"), "en")
        XCTAssertEqual(DesktopLanguage.supportedIdentifier(for: "ja_JP"), "ja")
        XCTAssertEqual(DesktopLanguage.supportedIdentifier(for: "zh-Hans-CN"), "zh-Hans")
        XCTAssertEqual(DesktopLanguage.supportedIdentifier(for: "zh_CN"), "zh-Hans")
        XCTAssertNil(DesktopLanguage.supportedIdentifier(for: "zh-Hant-HK"))
    }

    func testDesktopLanguageFallsThroughPreferredLanguagesThenFallsBackToEnglish() {
        XCTAssertEqual(
            DesktopLanguage.resolveSupportedIdentifier(preferredLanguages: ["fr-FR", "ja-JP", "en-US"]),
            "ja"
        )
        XCTAssertEqual(
            DesktopLanguage.resolveSupportedIdentifier(preferredLanguages: ["fr-FR", "de-DE"]),
            "en"
        )
    }

    func testL10nLoadsLocalizedStringsFromModuleBundle() {
        XCTAssertEqual(L10n.string("page.settings.title", locale: Locale(identifier: "en")), "Settings")
        XCTAssertEqual(L10n.string("page.settings.title", locale: Locale(identifier: "zh-Hans")), "设置")
        XCTAssertEqual(L10n.string("page.settings.title", locale: Locale(identifier: "ja")), "設定")
        XCTAssertEqual(L10n.string("project_scope.global", locale: Locale(identifier: "en")), "Global")
        XCTAssertEqual(L10n.string("project_scope.global", locale: Locale(identifier: "zh-Hans")), "全局")
        XCTAssertEqual(L10n.string("project_scope.global", locale: Locale(identifier: "ja")), "グローバル")
        XCTAssertEqual(L10n.string("project_scope.unavailable_section", locale: Locale(identifier: "en")), "Unavailable Projects")
        XCTAssertEqual(L10n.string("project_scope.unavailable_section", locale: Locale(identifier: "zh-Hans")), "不可用项目")
        XCTAssertEqual(L10n.string("project_scope.unavailable_section", locale: Locale(identifier: "ja")), "利用できないプロジェクト")
    }

    func testL10nFallsBackToEnglishBundleWhenKeyMissingInSelectedLocale() {
        XCTAssertEqual(L10n.string("test.fallback.only_en", locale: Locale(identifier: "ja")), "Only English")
    }

    func testLoadDesktopLocalizedStringsThrowsWhenLocaleFileIsMissing() {
        let missingFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("Localizable.strings")

        XCTAssertThrowsError(try loadDesktopLocalizedStrings(from: missingFileURL))
    }

    func testLoadDesktopLocalizedStringsThrowsWhenStringsFileCannotBeParsed() throws {
        let fileURL = try makeTemporaryFileURL(filename: "Broken.strings")
        try Data("not a plist".utf8).write(to: fileURL)

        XCTAssertThrowsError(try loadDesktopLocalizedStrings(from: fileURL))
    }

    func testLoadDesktopLocalizedStringsThrowsWhenStringsFileContainsNonStringValues() throws {
        let fileURL = try makeTemporaryFileURL(filename: "Typed.strings")
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["toast.issue.generic": 599],
            format: .xml,
            options: 0
        )
        try data.write(to: fileURL)

        XCTAssertThrowsError(try loadDesktopLocalizedStrings(from: fileURL))
    }

    func testUserFacingLocalizedCopyDoesNotLeakInternalReasonCodes() throws {
        for locale in supportedLocales {
            let entries = try userFacingDesktopLocalizedStrings(localeIdentifier: locale.identifier)
            XCTAssertFalse(entries.isEmpty, "Expected user-facing localized strings for \(locale.identifier)")
            _ = try XCTUnwrap(entries.first, "Expected at least one user-facing localized string in \(locale.identifier)")

            for entry in entries {
                XCTAssertFalse(entry.value.contains("IMPORT_"), "\(locale.identifier):\(entry.key)")
                XCTAssertFalse(entry.value.contains("BRIDGE_"), "\(locale.identifier):\(entry.key)")
                XCTAssertFalse(entry.value.contains("STATE_MIGRATION_"), "\(locale.identifier):\(entry.key)")
            }
        }
    }

    func testL10nLoadsDetailDerivedLocalizationKeys() {
        XCTAssertEqual(L10n.string("detail.document.file_tree", locale: Locale(identifier: "en")), "File Tree")
        XCTAssertEqual(L10n.string("detail.document.file_tree", locale: Locale(identifier: "zh-Hans")), "文件树")
        XCTAssertEqual(L10n.string("source.metadata.status_value.unsupported", locale: Locale(identifier: "ja")), "非対応")
        XCTAssertEqual(L10n.string("detail.updated.unavailable", locale: Locale(identifier: "ja")), "更新時刻を取得できません")
    }

    func testUsagePageLocalizationKeysExistInAllSupportedLocales() {
        let requiredKeys = [
            "page.usage.title",
            "common.action.back",
            "common.action.refresh",
            "home.sidebar.show",
            "home.sidebar.hide",
            "usage.range.today",
            "usage.range.24_hours",
            "usage.range.7_days",
            "usage.range.30_days",
            "usage.range.90_days",
            "usage.range.custom",
            "usage.range.custom_title",
            "usage.range.start",
            "usage.range.end",
            "usage.range.apply",
            "usage.range.validation.order",
            "usage.state.loading.title",
            "usage.state.loading.body",
            "usage.state.failed.title",
            "usage.state.failed.recovery",
            "usage.state.empty.title",
            "usage.state.empty.body",
            "usage.chart.daily_trend",
            "usage.chart.hourly_activity",
            "usage.activity.current",
            "usage.calendar.tooltip",
            "usage.weekday.0",
            "usage.weekday.1",
            "usage.weekday.2",
            "usage.weekday.3",
            "usage.weekday.4",
            "usage.weekday.5",
            "usage.weekday.6",
            "usage.heatmap.tooltip",
            "usage.heatmap.less",
            "usage.heatmap.more",
            "usage.insights.title",
            "usage.kpi.total_skills",
            "usage.kpi.used_skills",
            "usage.kpi.skill_runs",
            "usage.skills.title",
            "usage.skills.subtitle",
            "usage.skills.empty",
            "usage.agents.title",
            "usage.agents.subtitle",
            "usage.agents.empty",
            "usage.run_count",
            "usage.total_calls",
            "usage.error.load",
            "usage.error.refresh",
            "usage.fallback.unmatched_skill",
            "usage.fallback.unknown_agent",
            "usage.fallback.unknown_project",
            "usage.fallback.unknown_range",
            "detail.document.default_title",
            "detail.document.unavailable",
            "detail.document.load_failed",
            "import.local.choice.origin",
            "import.local.choice.local",
            "settings.custom_agents.validation.name_required",
            "settings.custom_agents.validation.global_path_required",
            "settings.custom_agents.validation.global_path_absolute",
            "settings.custom_agents.validation.project_path_relative",
            "settings.custom_agents.validation.name_duplicate",
        ]

        for locale in supportedLocales {
            for key in requiredKeys {
                XCTAssertNotEqual(
                    L10n.string(key, locale: locale),
                    key,
                    "Missing localization for \(key) in \(locale.identifier)"
                )
            }
        }

        XCTAssertEqual(
            L10n.string("usage.run_count", locale: Locale(identifier: "zh-Hans"), arguments: [3]),
            "3 次运行"
        )
        XCTAssertEqual(
            L10n.string("usage.total_calls", locale: Locale(identifier: "ja"), arguments: [12]),
            "合計呼び出し：12"
        )
    }

    func testUsageCopyMatchesCalendarSemanticsInAllSupportedLocales() {
        XCTAssertEqual(L10n.string("page.usage.title", locale: Locale(identifier: "zh-Hans")), "使用统计")
        XCTAssertEqual(L10n.string("usage.chart.hourly_activity", locale: Locale(identifier: "en")), "Activity calendar")
        XCTAssertEqual(L10n.string("usage.chart.hourly_activity", locale: Locale(identifier: "zh-Hans")), "活跃日历")
        XCTAssertEqual(L10n.string("usage.chart.hourly_activity", locale: Locale(identifier: "ja")), "アクティビティカレンダー")
        XCTAssertEqual(L10n.string("usage.activity.current", locale: Locale(identifier: "en")), "Past year")
        XCTAssertEqual(L10n.string("usage.activity.current", locale: Locale(identifier: "zh-Hans")), "近一年")
        XCTAssertEqual(L10n.string("usage.activity.current", locale: Locale(identifier: "ja")), "過去1年")
    }

    func testSourceTypeCollectionLabelUsesCombinedCopy() {
        XCTAssertEqual(L10n.string("home.sidebar.collection", locale: Locale(identifier: "zh-Hans")), "组合")
        XCTAssertEqual(L10n.string("home.sidebar.collection", locale: Locale(identifier: "en")), "Combined")
        XCTAssertEqual(L10n.string("home.sidebar.collection", locale: Locale(identifier: "ja")), "組み合わせ")
    }

    func testGroupEditorUsesCombinedGroupCopy() {
        XCTAssertEqual(
            L10n.string("group_editor.summary.create", locale: Locale(identifier: "zh-Hans")),
            "自由组合不同分组的技能，创建新的组合分组。"
        )
        XCTAssertEqual(
            L10n.string("group_editor.summary.merge", locale: Locale(identifier: "en")),
            "Combine selected groups into one combined group and hide the source groups."
        )
        XCTAssertEqual(
            L10n.string("group_editor.impact.create_collection", locale: Locale(identifier: "ja")),
            "組み合わせグループを作成します。"
        )
    }

    func testSkillManagementFilterAndRenameKeysExistInAllSupportedLocales() {
        let requiredKeys = [
            "home.sidebar.status",
            "home.sidebar.source_type",
            "home.sidebar.tags",
            "home.sidebar.agents",
            "home.sidebar.projects",
            "home.sidebar.all_agents",
            "home.sidebar.all",
            "home.sidebar.pinned",
            "home.sidebar.local",
            "home.sidebar.remote",
            "home.sidebar.collection",
            "home.sidebar.expand",
            "home.sidebar.collapse",
            "group_card.action.rename",
            "rename.dialog.title",
            "rename.dialog.save",
            "rename.dialog.cancel",
            "toast.rename.empty",
            "toast.rename.success",
            "toast.rename.reset_success",
            "toast.rename.failed",
        ]
        let locales = supportedLocales

        for locale in locales {
            for key in requiredKeys {
                let value = L10n.string(key, locale: locale)
                XCTAssertNotEqual(value, key, "Missing localization for \(key) in \(locale.identifier)")
            }
        }

        let staleKeys = [
            "toast.rename_source.success",
            "toast.rename_source.failed",
        ]
        for locale in locales {
            for key in staleKeys {
                XCTAssertEqual(L10n.string(key, locale: locale), key, "Unexpected stale localization for \(key)")
            }
        }
    }

    func testGroupEditorLocalizationKeysExist() {
        let requiredKeys = [
            "group_editor.title",
            "group_editor.tab.create",
            "group_editor.tab.merge",
            "group_editor.tab.restore",
            "group_editor.name",
            "group_editor.summary.create",
            "group_editor.summary.merge",
            "group_editor.section.skill_groups",
            "group_editor.loading",
            "source.author.local",
            "source.author.collection",
            "group_editor.search.placeholder",
            "group_editor.search.empty",
            "group_editor.action.save",
            "group_editor.action.restore",
            "group_editor.validation.name_required",
            "group_editor.validation.skills_required",
            "group_editor.validation.groups_required",
            "group_editor.impact.create_collection",
            "group_editor.impact.hide_groups",
            "group_editor.impact.clear_bindings",
            "group_editor.impact.save_restore_snapshot",
        ]
        let locales = supportedLocales

        for locale in locales {
            for key in requiredKeys {
                let value = L10n.string(key, locale: locale)
                XCTAssertNotEqual(value, key, "Missing localization for \(key) in \(locale.identifier)")
                XCTAssertFalse(value.isEmpty, "Empty localization for \(key) in \(locale.identifier)")
            }
        }
    }

    func testGroupTagInputPlaceholderStaysShortEnoughForCompactTagField() {
        XCTAssertEqual(L10n.string("group_tag.input.placeholder", locale: Locale(identifier: "en")), "Tag")
        XCTAssertEqual(L10n.string("group_tag.input.placeholder", locale: Locale(identifier: "zh-Hans")), "标签")
        XCTAssertEqual(L10n.string("group_tag.input.placeholder", locale: Locale(identifier: "ja")), "タグ")
    }

    func testImportFailureReasonKeysExistInAllSupportedLocales() {
        let requiredKeys = [
            "toast.issue.generic",
            "toast.operation.source_not_found",
            "toast.operation.collection_not_found",
            "toast.operation.uninstall_incomplete",
            "toast.state.migration_blocked",
            "toast.import.failed.provider_not_supported",
            "toast.import.failed.provider_data_unavailable",
            "toast.import.failed.provider_rate_limited",
            "toast.import.failed.provider_response_invalid",
            "toast.import.failed.provider_request_failed",
            "toast.import.failed.no_valid_leafs",
            "toast.import.failed.source_path_not_found",
            "toast.import.failed.add_agent_not_available",
            "toast.import.failed.add_skill_not_found",
            "toast.import.failed.selection_not_found",
            "toast.import.failed.selection_ambiguous",
            "toast.import.failed.selection_invalid",
            "toast.import.failed.import_prepare_failed",
            "toast.import.failed.preparation_stale",
            "toast.import.failed.invalid_response",
            "toast.import.failed.reason_code",
            "toast.import.warning.selection_drift",
            "toast.import.warning.selection_not_found",
            "toast.import.warning.selection_ambiguous",
            "import.reason.no_valid_leafs",
            "import.reason.source_path_not_found",
            "import.reason.add_agent_not_available",
        ]
        let locales = supportedLocales

        for locale in locales {
            for key in requiredKeys {
                let value = L10n.string(key, locale: locale)
                XCTAssertNotEqual(value, key, "Missing localization for \(key) in \(locale.identifier)")
                XCTAssertFalse(value.contains("provider_request_failed"), "User-facing import message leaked a reason code")
            }

            let genericValue = L10n.string("toast.issue.generic", locale: locale, arguments: ["599"])
            XCTAssertTrue(genericValue.contains("599"), "Missing generic issue code in \(locale.identifier)")

            let warningValue = L10n.string("toast.import.warning.selection_drift", locale: locale, arguments: ["103"])
            XCTAssertTrue(warningValue.contains("103"), "Missing warning issue code in \(locale.identifier)")
            XCTAssertFalse(warningValue.contains("Import failed"), "Warning copy regressed in \(locale.identifier)")

            let warningNotFoundValue = L10n.string("toast.import.warning.selection_not_found", locale: locale, arguments: ["101"])
            XCTAssertTrue(warningNotFoundValue.contains("101"), "Missing selector-not-found warning issue code in \(locale.identifier)")
            XCTAssertFalse(warningNotFoundValue.contains("Import failed"), "Selector-not-found warning regressed in \(locale.identifier)")

            let notFoundValue = L10n.string("toast.import.failed.selection_not_found", locale: locale, arguments: ["101"])
            XCTAssertTrue(notFoundValue.contains("101"), "Missing selection-not-found issue code in \(locale.identifier)")

            let invalidResponseValue = L10n.string("toast.issue.generic", locale: locale, arguments: ["502"])
            XCTAssertTrue(invalidResponseValue.contains("502"), "Missing bridge issue code in \(locale.identifier)")
            XCTAssertFalse(invalidResponseValue.contains("BRIDGE_REQUEST_INVALID"), "Bridge internal code leaked in \(locale.identifier)")
        }
    }

    func testCatalogToastKeysIncludeIssueCodeInAllSupportedLocales() {
        let internalCodes = catalogInternalCodes()

        for locale in supportedLocales {
            for code in internalCodes {
                let presentation = DesktopIssuePresentationCatalog.presentation(forInternalCode: code)
                let value = L10n.string(presentation.toastKey, locale: locale, arguments: [presentation.issueCode])

                XCTAssertNotEqual(value, presentation.toastKey, "Missing \(presentation.toastKey) in \(locale.identifier)")
                XCTAssertTrue(value.contains(presentation.issueCode), "\(locale.identifier):\(presentation.toastKey):\(code)")
                XCTAssertFalse(value.contains(code), "\(locale.identifier):\(presentation.toastKey):\(code)")
            }
        }
    }

    func testCatalogDetailKeysExistInAllSupportedLocales() {
        let detailKeys = Set(catalogInternalCodes().map {
            DesktopIssuePresentationCatalog.presentation(forInternalCode: $0).detailKey
        })

        for locale in supportedLocales {
            for key in detailKeys.sorted() {
                let value = L10n.string(key, locale: locale, arguments: ["599"])
                XCTAssertNotEqual(value, key, "Missing \(key) in \(locale.identifier)")
                XCTAssertFalse(value.isEmpty, "Empty \(key) in \(locale.identifier)")
            }
        }
    }

    func testImportLocalKeysExistInAllSupportedLocales() {
        let requiredKeys = [
            "import.mode.recommended",
            "import.mode.local_scan",
            "import.mode.local_import",
            "import.local.button",
            "import.local.button.help",
            "import.local.panel.prompt",
            "import.local.sources.title",
            "import.local.source.manual",
            "import.local.detected.title",
            "import.local.detected.description",
            "import.local.status.local_only",
            "import.local.action.choose_version",
            "toast.import.local_source_target_locked",
            "import.card.subtitle.local_scan",
            "import.card.meta.local_scan_sources",
            "import.error.scan_local",
        ]
        let locales = supportedLocales

        for locale in locales {
            for key in requiredKeys {
                let value = L10n.string(key, locale: locale)
                XCTAssertNotEqual(value, key, "Missing localization for \(key) in \(locale.identifier)")
            }

            let toastKey = "toast.import.local_scan_failed"
            let toastValue = L10n.string(toastKey, locale: locale, arguments: ["boom"])
            XCTAssertNotEqual(toastValue, toastKey, "Missing localization for \(toastKey) in \(locale.identifier)")
            XCTAssertTrue(toastValue.contains("boom"), "Missing scan error argument in \(locale.identifier)")

            let morePathsKey = "import.local.sources.more"
            let morePathsValue = L10n.string(morePathsKey, locale: locale, arguments: [2])
            XCTAssertNotEqual(morePathsValue, morePathsKey, "Missing localization for \(morePathsKey) in \(locale.identifier)")
            XCTAssertTrue(morePathsValue.contains("2"), "Missing source path count in \(locale.identifier)")

            let lockedTargetToastValue = L10n.string(
                "toast.import.local_source_target_locked",
                locale: locale,
                arguments: ["Claude Code"]
            )
            XCTAssertTrue(lockedTargetToastValue.contains("Claude Code"), "Missing locked target argument in \(locale.identifier)")

            let subtitleValue = L10n.string("import.card.meta.local_scan_sources", locale: locale, arguments: [2])
            XCTAssertTrue(subtitleValue.contains("2"), "Missing local scan subtitle count in \(locale.identifier)")
        }
    }

    func testUpdateActionAndProgressKeysExistInAllSupportedLocales() {
        let requiredKeys = [
            "settings.action.download_update",
            "settings.action.download_in_background",
            "settings.action.restart_update",
            "settings.action.retry_check",
            "settings.action.retry_download",
            "settings.action.retry_install",
            "settings.action.view_update_details",
            "settings.row.check_updates.description.download_failed",
            "settings.row.check_updates.description.install_failed",
            "settings.update.progress",
        ]
        for locale in supportedLocales {
            for key in requiredKeys {
                let value = L10n.string(key, locale: locale, arguments: ["50%", "1 MB", "2 MB", "3 MB"])
                XCTAssertNotEqual(value, key, "Missing localization for \(key) in \(locale.identifier)")
                XCTAssertFalse(value.isEmpty, "Empty localization for \(key) in \(locale.identifier)")
            }
        }
    }

    func testUpdaterPhaseKeysExistInAllSupportedLocales() {
        let requiredKeys = [
            "settings.row.app_version.title",
            "settings.row.auto_check_updates.title",
            "settings.row.auto_check_updates.description",
            "settings.row.update_mode.title",
            "settings.row.update_mode.description.manual",
            "settings.row.update_mode.description.check_and_notify",
            "settings.row.update_mode.description.check_and_download",
            "settings.option.update_mode.manual",
            "settings.option.update_mode.check_and_notify",
            "settings.option.update_mode.check_and_download",
            "settings.update.checked_just_now",
            "settings.update.badge_hidden",
            "settings.action.show_again",
            "settings.action.hide_for_72_hours",
            "settings.action.cancel_waiting",
            "settings.action.restart_when_finished",
            "settings.action.restart_now",
            "settings.row.check_updates.description.source_build",
            "settings.update.installability.requires_admin",
            "settings.update.installability.manual_only.translocated",
            "settings.update.installability.manual_only.readOnlyVolume",
            "settings.update.installability.manual_only.missingArchive",
            "settings.update.waiting_for_idle",
            "settings.update.progress.short",
            "settings.update.progress.reconnecting",
            "settings.update.stage.checksum",
            "settings.update.stage.unpacking",
            "settings.update.stage.signature",
            "settings.update.release_notes.loading",
            "settings.update.release_notes.unavailable",
            "settings.update.release_notes.title",
        ]

        for locale in supportedLocales {
            for key in requiredKeys {
                let value = L10n.string(key, locale: locale)
                XCTAssertNotEqual(value, key, "Missing updater localization for (key) in (locale.identifier)")
                XCTAssertFalse(value.isEmpty, "Empty updater localization for (key) in (locale.identifier)")
            }
        }
    }

    func testL10nFormatSafelyCoercesMismatchedArgumentsWithoutCrashing() {
        let locale = Locale(identifier: "en")
        XCTAssertEqual(
            L10n.formatSafely("%@ · %@ of %@", locale: locale, arguments: [1, "1 MB", "50 MB"]),
            "1 · 1 MB of 50 MB"
        )
        XCTAssertEqual(
            L10n.formatSafely("Attempt %lld of %lld", locale: locale, arguments: ["2", 5]),
            "Attempt 2 of 5"
        )
        XCTAssertEqual(
            L10n.formatSafely("%@ / %@", locale: locale, arguments: ["only-one"]),
            "only-one / "
        )
        XCTAssertEqual(
            L10n.formatSafely("%*d", locale: locale, arguments: [4, 7]),
            "   7"
        )
        XCTAssertEqual(
            L10n.formatSafely("%.*f", locale: locale, arguments: [2, 3.14159]),
            "3.14"
        )
        // Unsafe raw C pointer specifiers must bail out safely without calling String(format:).
        XCTAssertEqual(
            L10n.formatSafely("raw %s ptr %p", locale: locale, arguments: ["safe", 42]),
            "raw %s ptr %p"
        )
    }

    func testAllLocalizableTablesShareKeysAndFormatSpecifiers() throws {
        let tables: [String: [String: String]] = try Dictionary(uniqueKeysWithValues: ["en", "zh-Hans", "ja"].map { code in
            let url = try XCTUnwrap(
                DesktopResourceLocator.runtimeResourceBundle()?.url(forResource: "Localizable", withExtension: "strings", subdirectory: "\(code).lproj")
            )
            let raw = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
            let filtered = raw.filter { !$0.key.hasPrefix("test.") }
            return (code, filtered)
        })

        let enTable = try XCTUnwrap(tables["en"])
        for localeCode in ["zh-Hans", "ja"] {
            let table = try XCTUnwrap(tables[localeCode])
            let missing = Set(enTable.keys).subtracting(table.keys).sorted()
            let extra = Set(table.keys).subtracting(enTable.keys).sorted()
            XCTAssertEqual(missing, [], "Missing keys in \(localeCode): \(missing)")
            XCTAssertEqual(extra, [], "Unexpected extra keys in \(localeCode): \(extra)")

            for (key, enValue) in enTable {
                guard let localizedValue = table[key] else { continue }
                let enKinds = L10n.parseFormatSpecifiers(in: enValue)
                    .sorted { $0.argumentIndex < $1.argumentIndex }
                    .map(\.kind)
                let locKinds = L10n.parseFormatSpecifiers(in: localizedValue)
                    .sorted { $0.argumentIndex < $1.argumentIndex }
                    .map(\.kind)
                XCTAssertEqual(enKinds, locKinds, "Format specifier mismatch for \(key) in \(localeCode): en=\(enValue) vs \(localeCode)=\(localizedValue)")
            }
        }
    }

    private func catalogInternalCodes() -> [String] {
        [
            "IMPORT_SELECTOR_NOT_FOUND",
            "IMPORT_SELECTOR_AMBIGUOUS",
            "IMPORT_SELECTORS_UNRESOLVED_USED_ALL",
            "ADD_SKILL_NOT_FOUND",
            "ADD_SKILL_SELECTOR_AMBIGUOUS",
            "IMPORT_SELECTOR_INVALID",
            "provider_not_supported",
            "provider_data_unavailable",
            "provider_rate_limited",
            "provider_response_invalid",
            "provider_request_failed",
            "IMPORT_PREPARE_FAILED",
            "IMPORT_PREVIEW_INVALID",
            "IMPORT_APPLY_FAILED",
            "IMPORT_PREPARATION_STALE",
            "IMPORT_PREPARATION_MISSING",
            "NO_VALID_LEAFS",
            "SOURCE_PATH_NOT_FOUND",
            "ADD_AGENT_NOT_AVAILABLE",
            "LOCAL_IMPORT_SCAN_FAILED",
            "BRIDGE_EMPTY_REQUEST",
            "BRIDGE_REQUEST_INVALID",
            "BRIDGE_IMPORT_DRAFT_REJECTED",
            "UNSUPPORTED_COMMAND",
            "SOURCE_NOT_FOUND",
            "COLLECTION_NOT_FOUND",
            "COLLECTION_ORIGIN_MISSING",
            "GROUP_DELETE_INCOMPLETE",
            "LIVE_SOURCE_READONLY",
            "STATE_MIGRATION_BLOCKED",
        ]
    }

    func testChineseImportStringsUseZuInsteadOfEnglishGroup() {
        XCTAssertEqual(
            L10n.string("toast.import.exists", locale: Locale(identifier: "zh-Hans")),
            "该组已存在于本地。"
        )
        XCTAssertEqual(
            L10n.string("toast.import.preparing", locale: Locale(identifier: "zh-Hans")),
            "正在准备该组的导入。"
        )
        XCTAssertEqual(
            L10n.string("toast.import.in_progress", locale: Locale(identifier: "zh-Hans")),
            "该组正在导入。"
        )
    }

    func testChinesePinnedStatusUsesPinnedWording() {
        XCTAssertEqual(L10n.string("home.sidebar.pinned", locale: Locale(identifier: "zh-Hans")), "置顶")
    }

    @MainActor
    func testDetailScreenLocalizesGroupFileTreeDocumentTitlePerLocale() {
        let fileTreeDocument = DocumentDescriptor(
            id: "group:filetree",
            title: "File Tree",
            path: ".",
            metadata: [],
            renderCacheKey: "group:filetree:.",
            externalURL: nil
        )
        let markdownDocument = DocumentDescriptor(
            id: "group:README.md",
            title: "README.md",
            path: "README.md",
            metadata: [],
            renderCacheKey: "group:README.md",
            externalURL: nil
        )

        XCTAssertEqual(
            DetailScreen.localizedDocumentTitle(fileTreeDocument, locale: Locale(identifier: "en")),
            "File Tree"
        )
        XCTAssertEqual(
            DetailScreen.localizedDocumentTitle(fileTreeDocument, locale: Locale(identifier: "zh-Hans")),
            "文件树"
        )
        XCTAssertEqual(
            DetailScreen.localizedDocumentTitle(fileTreeDocument, locale: Locale(identifier: "ja")),
            "ファイルツリー"
        )
        XCTAssertEqual(
            DetailScreen.localizedDocumentTitle(markdownDocument, locale: Locale(identifier: "zh-Hans")),
            "README.md"
        )
    }

    func testBridgeClientErrorsUseSelectedDesktopLanguage() {
        UserDefaults.standard.set(DesktopLanguage.ja.rawValue, forKey: DesktopLanguage.storageKey)
        XCTAssertEqual(
            BridgeClientError.helperMissing.errorDescription,
            "同梱 helper が見つかりません。Skill Flow Desktop を再インストールしてください。"
        )
        XCTAssertEqual(BridgeClientError.timeout(250).errorDescription, "250ms 後に操作がタイムアウトしました。")
        XCTAssertEqual(
            BridgeClientError.missingDependency(.node).errorDescription,
            "Skill Flow Desktop の実行には Node.js 20 以降が必要です。インストール後に再試行してください。README: https://github.com/VintLin/skill-flow#desktop-prerequisites"
        )

        UserDefaults.standard.set(DesktopLanguage.en.rawValue, forKey: DesktopLanguage.storageKey)
        XCTAssertEqual(
            BridgeClientError.missingDependency(.npx).errorDescription,
            "`npx` is required for ClawHub imports. Install Node.js/npm, then retry. README: https://github.com/VintLin/skill-flow#desktop-prerequisites"
        )
    }

    func testImportRecommendationDescriptionKeysExistInAllSupportedLocales() {
        let recommendations = loadRecommendations()
        XCTAssertFalse(recommendations.isEmpty)

        let locales = supportedLocales

        for recommendation in recommendations {
            for locale in locales {
                let value = L10n.string(recommendation.descriptionKey, locale: locale)
                XCTAssertNotEqual(
                    value,
                    recommendation.descriptionKey,
                    "Missing localization for \(recommendation.descriptionKey) in \(locale.identifier)"
                )
            }
        }
    }

    func testImportRecommendationLoaderLoadsBundledConfiguration() {
        let recommendations = ImportRecommendationLoader.load()

        XCTAssertFalse(recommendations.isEmpty)
        XCTAssertTrue(
            recommendations.contains(where: { $0.canonicalRepo == "anthropics/skills" }),
            "Expected bundled recommendations to include anthropics/skills"
        )
    }

    func testImportRecommendationUsesPrimaryTagAsOnlyGroupingCategory() {
        let recommendations = loadRecommendations()
        XCTAssertFalse(recommendations.isEmpty)

        for recommendation in recommendations {
            XCTAssertEqual(
                recommendation.categoryId,
                recommendation.primaryTagId,
                "Primary tag must be the grouping category for \(recommendation.canonicalRepo)"
            )
            XCTAssertLessThanOrEqual(
                recommendation.secondaryTagIds.count,
                2,
                "Secondary tags should remain badges only for \(recommendation.canonicalRepo)"
            )
            XCTAssertFalse(
                recommendation.secondaryTagIds.contains(recommendation.primaryTagId),
                "Secondary tags must not duplicate primary tag for \(recommendation.canonicalRepo)"
            )
        }
    }

    func testImportRecommendationCategoryAndTagKeysExistInAllSupportedLocales() {
        let recommendations = loadRecommendations()
        let locales = supportedLocales

        for recommendation in recommendations {
            let tagIds = [recommendation.primaryTagId] + recommendation.secondaryTagIds
            for locale in locales {
                let categoryValue = L10n.string("import.recommendation.category.\(recommendation.categoryId)", locale: locale)
                XCTAssertNotEqual(
                    categoryValue,
                    "import.recommendation.category.\(recommendation.categoryId)",
                    "Missing category localization for \(recommendation.categoryId) in \(locale.identifier)"
                )

                for tagId in tagIds {
                    let tagKey = "import.recommendation.tag.\(tagId)"
                    let tagValue = L10n.string(tagKey, locale: locale)
                    XCTAssertNotEqual(
                        tagValue,
                        tagKey,
                        "Missing tag localization for \(tagId) in \(locale.identifier)"
                    )
                }
            }
        }
    }

    func testRenameOriginalNameStringsResolvePerLocale() {
        XCTAssertEqual(
            L10n.string("toast.rename.reset_success", locale: Locale(identifier: "zh-Hans"), arguments: ["anthropic-skills"]),
            "已恢复原名 anthropic-skills"
        )
    }

    func testWave3BKeysExistInAllSupportedLocales() {
        let zeroArgKeys = [
            "toast.relocate.success",
            "toast.collection.unpack_success",
            "group_card.status.folder_missing",
            "group_card.action.locate_folder",
            "group_card.action.locate_folder.panel_prompt",
            "group_card.action.unpack_collection",
            "group_card.action.unpack_collection.missing_title",
            "group_card.action.unpack_collection.force_confirm",
            "import.local.submode.folder",
            "import.local.submode.agent_scan",
            "import.local.folder.empty.title",
            "import.local.folder.empty.subtitle",
            "import.local.mode.live",
            "import.local.mode.copy",
            "import.local.action.connect",
            "import.local.takeover.absorb",
            "import.local.takeover.observe",
            "import.local.provenance.l1_takeover",
            "import.local.provenance.l2_installer",
            "import.local.provenance.l3_git",
            "import.local.provenance.l5_unsorted",
            "detail.filter.search_placeholder",
            "detail.filter.select_filtered",
            "detail.filter.clear_filtered",
            "detail.filter.quick_actions",
            "detail.filter.empty",
            "detail.live.readonly_notice",
            "detail.live.reveal_in_finder",
            "settings.section.icloud_sync",
            "settings.row.icloud_sync.title",
            "settings.action.sync_now",
            "settings.icloud_sync.status.off",
            "settings.icloud_sync.status.ready",
            "settings.icloud_sync.status.syncing",
            "settings.icloud_sync.status.unavailable.disabled",
            "settings.icloud_sync.status.unavailable.unreachable",
            "settings.icloud_sync.status.unavailable.permission",
            "settings.icloud_sync.status.failed",
        ]

        for locale in supportedLocales {
            for key in zeroArgKeys {
                let value = L10n.string(key, locale: locale)
                XCTAssertNotEqual(value, key, "Missing localization for \(key) in \(locale.identifier)")
                XCTAssertFalse(value.isEmpty, "Empty localization for \(key) in \(locale.identifier)")
            }

            XCTAssertTrue(L10n.string("detail.filter.all", locale: locale, arguments: [12]).contains("12"))
            XCTAssertTrue(L10n.string("detail.filter.enabled", locale: locale, arguments: [5]).contains("5"))
            XCTAssertTrue(L10n.string("detail.filter.disabled", locale: locale, arguments: [7]).contains("7"))
            XCTAssertTrue(L10n.string("import.local.folder.duplicate_leafs", locale: locale, arguments: [3]).contains("3"))
            XCTAssertTrue(L10n.string("settings.icloud_sync.status.synced", locale: locale, arguments: ["just now"]).contains("just now"))
        }
    }

}
