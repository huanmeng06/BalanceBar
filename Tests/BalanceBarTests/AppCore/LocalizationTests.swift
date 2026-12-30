import AppKit
import XCTest
@testable import BalanceBar

final class LocalizationTests: XCTestCase {
    func testSystemSettingsNamesAddTheSystemLanguageOnlyWhenItDiffers() {
        let table: [String: [String: Any]] = [
            "en": ["Alert Style": "Alert Style", "Persistent": "Persistent", "ALLOWED_APPS": "Allowed Apps"],
            "zh_CN": ["Alert Style": "提醒样式", "Persistent": "持续", "ALLOWED_APPS": "允许的App"],
            "nl": ["Alert Style": "Meldingsstijl", "Persistent": "Blijvend", "ALLOWED_APPS": "Toegestane apps"]
        ]
        func name(_ term: SystemSettingsWording.Term, _ system: [String], _ app: AppLanguage,
                  _ table: [String: [String: Any]]?) -> String {
            SystemSettingsWording(systemLanguages: system, loadTable: { _ in table }).name(term, language: app)
        }
        XCTAssertEqual(name(.alertStyle, ["en-US", "zh-Hans-US"], .simplifiedChinese, table), "提醒样式（Alert Style）")
        XCTAssertEqual(name(.persistentStyle, ["en-US"], .simplifiedChinese, table), "持续（Persistent）")
        XCTAssertEqual(name(.allowedApps, ["en-US"], .simplifiedChinese, table), "允许的 App（Allowed Apps）")
        XCTAssertEqual(name(.alertStyle, ["zh-Hans-CN"], .english, table), "Alert Style (提醒样式)")
        XCTAssertEqual(name(.allowedApps, ["zh-Hans-CN"], .simplifiedChinese, table), "允许的 App", "one language, one name")
        XCTAssertEqual(name(.alertStyle, ["en-GB"], .english, table), "Alert Style")
        XCTAssertEqual(name(.alertStyle, ["nl-NL"], .english, table), "Alert Style (Meldingsstijl)", "BalanceBar has no Dutch")
        // A system version that keeps its strings elsewhere.
        XCTAssertEqual(name(.alertStyle, ["de-DE"], .simplifiedChinese, nil), "提醒样式（Hinweisstil）")
        XCTAssertEqual(name(.alertStyle, ["nl-NL"], .simplifiedChinese, nil), "提醒样式")
        // Before macOS 26 the style had another name.
        let old = table.mapValues { $0.filter { $0.key != "Persistent" } }
        XCTAssertEqual(name(.persistentStyle, ["en-US"], .simplifiedChinese, old), "提醒（Alerts）")
    }

    /// Fails when macOS moves or renames its strings, which would silently fall back to our translations.
    func testSystemSettingsNamesComeFromThisSystem() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("names checked on macOS 27 only") }
        let wording = SystemSettingsWording(systemLanguages: ["nl-NL"])
        XCTAssertEqual(wording.name(.alertStyle, language: .english), "Alert Style (Meldingsstijl)")
        XCTAssertEqual(wording.name(.persistentStyle, language: .english), "Persistent (Blijvend)")
        XCTAssertEqual(wording.name(.allowedApps, language: .english), "Allowed Apps (Toegestane apps)")
        XCTAssertEqual(wording.name(.general, language: .english), "General (Algemeen)")
        XCTAssertEqual(wording.name(.loginItems, language: .english), "Login Items & Extensions (Inlogonderdelen en extensies)")
        XCTAssertEqual(wording.name(.backgroundAppActivity, language: .english), "Background App Activity (App-activiteit op achtergrond)")
        XCTAssertEqual(wording.name(.alwaysAllow, language: .english), "Always Allow (Sta altijd toe)")
        XCTAssertEqual(SystemSettingsWording(systemLanguages: ["en-US"]).name(.alwaysAllow, language: .simplifiedChinese), "始终允许（Always Allow）")
    }

    /// Names on macOS 27, whichever system runs the tests. The tables hold keys only,
    /// so each system's names are BalanceBar's own translations.
    private func macOS27Names(_ terms: [SystemSettingsWording.Term], system: AppLanguage, language: AppLanguage) -> [String] {
        let keys = ["Login Items & Extensions": "Login Items & Extensions", "Background App Activity": "Background App Activity"]
        let table: [String: [String: Any]] = ["en": keys, system.resourceLocalization: system == .english ? keys : [:]]
        let wording = SystemSettingsWording(systemLanguages: [system.resourceLocalization], loadTable: { _ in table })
        return terms.map { wording.name($0, language: language) }
    }

    func testLoginItemAndKeychainNamesFollowTheSystem() {
        let table: [String: [String: Any]] = [
            "en": ["General": "General", "Login Items & Extensions": "Login Items & Extensions",
                   "Background App Activity": "Background App Activity"],
            "zh_CN": ["General": "通用", "Login Items & Extensions": "登录项与扩展", "Background App Activity": "后台App活动"],
            "nl": ["General": "Algemeen", "Login Items & Extensions": "Inlogonderdelen en extensies",
                   "Background App Activity": "App-activiteit op achtergrond"]
        ]
        // The keychain dialog has regional English only.
        let keychain: [String: [String: Any]] = [
            "en_GB": ["100267.title": "Always Allow"], "zh_CN": ["100267.title": "始终允许"], "nl": ["100267.title": "Sta altijd toe"]
        ]
        let terms: [SystemSettingsWording.Term] = [.general, .loginItems, .backgroundAppActivity, .alwaysAllow]
        func names(_ system: String, _ app: AppLanguage, readable: Bool = true, table: [String: [String: Any]] = table) -> [String] {
            let wording = SystemSettingsWording(systemLanguages: [system], loadTable: {
                guard readable else { return nil }
                if case .alwaysAllow = $0 { return keychain }
                return table
            })
            return terms.map { wording.name($0, language: app) }
        }
        XCTAssertEqual(names("en-US", .simplifiedChinese), [
            "通用（General）", "登录项与扩展（Login Items & Extensions）", "后台 App 活动（Background App Activity）", "始终允许（Always Allow）"
        ])
        XCTAssertEqual(names("zh-Hans-CN", .english), [
            "General (通用)", "Login Items & Extensions (登录项与扩展)", "Background App Activity (后台App活动)", "Always Allow (始终允许)"
        ])
        XCTAssertEqual(names("zh-Hans-CN", .simplifiedChinese), ["通用", "登录项与扩展", "后台 App 活动", "始终允许"], "one language, one name")
        XCTAssertEqual(names("en-US", .english), ["General", "Login Items & Extensions", "Background App Activity", "Always Allow"])
        XCTAssertEqual(names("nl-NL", .english), [
            "General (Algemeen)", "Login Items & Extensions (Inlogonderdelen en extensies)",
            "Background App Activity (App-activiteit op achtergrond)", "Always Allow (Sta altijd toe)"
        ], "BalanceBar has no Dutch")

        // Before the rename both languages use the earlier names.
        let old = table.mapValues { $0.filter { $0.key == "General" } }
        XCTAssertEqual(names("en-US", .simplifiedChinese, table: old), [
            "通用（General）", "登录项（Login Items）", "App 后台活动（App Background Activity）", "始终允许（Always Allow）"
        ])
        XCTAssertEqual(names("zh-Hans-CN", .simplifiedChinese, table: old), ["通用", "登录项", "App 后台活动", "始终允许"])

        // A system version that keeps its strings elsewhere: the version decides.
        if #available(macOS 27.0, *) {
            XCTAssertEqual(names("de-DE", .simplifiedChinese, readable: false), [
                "通用（Allgemein）", "登录项与扩展（Anmeldeobjekte & Erweiterungen）", "后台 App 活动（App-Hintergrundaktivitäten）", "始终允许（Immer erlauben）"
            ])
        } else {
            XCTAssertEqual(names("de-DE", .simplifiedChinese, readable: false), [
                "通用（Allgemein）", "登录项（Anmeldeobjekte）", "App 后台活动（App-Hintergrundaktivität）", "始终允许（Immer erlauben）"
            ])
        }
        XCTAssertEqual(names("nl-NL", .simplifiedChinese, readable: false).first, "通用")
    }

    func testLoginItemAndKeychainCopyNamesTheEnglishSystemInAllLanguages() {
        let path: [SystemSettingsWording.Term] = [.general, .loginItems]
        let copy: [(LocalizationKey, [SystemSettingsWording.Term], String)] = [
            (.keyDashboardGeneralAndRefreshPagesLaunchAtLoginRequiresApproval, path,
             "请在“系统设置”>“通用（General）”>“登录项与扩展（Login Items & Extensions）”中允许 BalanceBar"),
            (.keyDashboardGeneralAndRefreshPagesLaunchAtLoginOperationFailed, path,
             "无法更新“登录时打开”。请检查“系统设置”>“通用（General）”>“登录项与扩展（Login Items & Extensions）”后重试。"),
            (.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTRequiresApproval, path + [.backgroundAppActivity],
             "请在“系统设置”>“通用（General）”>“登录项与扩展（Login Items & Extensions）”>“后台 App 活动（Background App Activity）”中打开 BalanceBar"),
            (.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTOperationFailed, path,
             "无法更新“随 ChatGPT 启动”。请检查“系统设置”>“通用（General）”>“登录项与扩展（Login Items & Extensions）”后重试。"),
            (.keyClaudeRefreshCredentialsUnreadable, [.alwaysAllow],
             "无法读取钥匙串中的 Claude Code 登录信息。请点击“立即刷新”，并在弹出的钥匙串对话框中选择“始终允许（Always Allow）”。")
        ]
        for language in resourceDirectories.values {
            let fullWidth = [.simplifiedChinese, .traditionalChineseHongKong, .traditionalChineseTaiwan, .japanese].contains(language)
            for (key, terms, chinese) in copy {
                let names = macOS27Names(terms, system: .english, language: language)
                let text = tr(key, arguments: names, language: language)
                if language == .simplifiedChinese { XCTAssertEqual(text, chinese) }
                for (term, name) in zip(terms, names) {
                    XCTAssertTrue(text.contains(name), text)
                    let english = macOS27Names([term], system: .english, language: .english)[0]
                    let own = macOS27Names([term], system: language, language: language)[0]
                    // Spanish calls it “General” too.
                    XCTAssertEqual(name, own == english ? own : fullWidth ? "\(own)（\(english)）" : "\(own) (\(english))")
                }
            }
        }
    }

    /// French keeps a no-break space inside its marks, so they never end up alone on a line.
    private let quotationMarks = [
        "zh-Hans": ("“", "”"), "zh-Hant-TW": ("「", "」"), "zh-Hant-HK": ("「", "」"),
        "ja": ("「", "」"), "ko": ("‘", "’"), "en": ("“", "”"), "pt": ("“", "”"),
        "de": ("„", "“"), "fr": ("«\u{A0}", "\u{A0}»"), "es": ("«", "»"), "it": ("«", "»"), "ru": ("«", "»")
    ]

    func testEveryStringUsesItsLanguagesQuotationMarks() throws {
        for (directory, _) in resourceDirectories {
            let (open, close) = try XCTUnwrap(quotationMarks[directory])
            let folder = try XCTUnwrap(testBundle.url(forResource: directory, withExtension: "lproj"))
            for table in ["Localizable", "Notifications"] {
                let data = try Data(contentsOf: folder.appendingPathComponent("\(table).strings"))
                let strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
                for (key, value) in strings {
                    // What is left after removing whole pairs is a foreign, unpaired or badly spaced mark.
                    let pair = NSRegularExpression.escapedPattern(for: open) + ".+?" + NSRegularExpression.escapedPattern(for: close)
                    let rest = value.replacingOccurrences(of: pair, with: "", options: .regularExpression)
                    // ’ is also the apostrophe.
                    XCTAssertNil(rest.rangeOfCharacter(from: CharacterSet(charactersIn: "“”„«»「」『』‘\"")),
                                 "\(directory) \(key): \(value)")
                }
            }
        }
    }

    func testDiagnosticHintsQuoteTheLocalizedExportTitle() {
        for language in AppLanguage.allCases where language != .system {
            let (open, close) = quotationMarks[language.resourceLocalization]!
            let title = tr(.keyDashboardLogsPageExport, language: language)
            for key in [LocalizationKey.keyDashboardLogsPageRecentLimit, .keyDashboardLogsPageHistoryScanned,
                        .keyDashboardLogsPageHistoryLimited] {
                let message = tr(key, arguments: ["1234", title], language: language)
                XCTAssertTrue(message.contains(open + title + close), message)
                XCTAssertTrue(message.contains("1234"), message)
                XCTAssertFalse(message.contains("。 "), message)
            }
        }
    }

    func testAppleCopyRulesForChineseAndEnglish() {
        for language: AppLanguage in [.simplifiedChinese, .english] {
            let forbidden = [" -> ", "✓", "✅", "🌙"] + (language == .simplifiedChinese
                ? ["复制", "供应商", "账号", "一键", "点此", "中…"] : [])
            for key in LocalizationKey.allCases {
                let value = tr(key, language: language)
                for token in forbidden where value.contains(token) {
                    XCTFail("\(key.rawKey) in \(language) contains \(token): \(value)")
                }
            }
        }
    }

    func testDiagnosticViewerCopyIsPresentInEveryLanguage() throws {
        let keys = LocalizationKey.allCases.filter { $0.rawKey.hasPrefix("dashboard.logs.page.") }
        XCTAssertEqual(resourceDirectories.count, 12)
        for (directory, language) in resourceDirectories {
            let url = try XCTUnwrap(testBundle.url(forResource: directory, withExtension: "lproj"))
                .appendingPathComponent("Localizable.strings")
            let raw = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
            for key in keys {
                XCTAssertFalse(try XCTUnwrap(raw[key.rawKey], "\(directory): \(key.rawKey)").isEmpty)
            }
            for (key, arguments) in [
                (LocalizationKey.keyDashboardLogsPageCount, ["16"]),
                (.keyDashboardLogsPageMatches, ["9"]),
                (.keyDashboardLogsPageCopyLines, ["9"]),
                (.keyDashboardLogsPageNewLogs, ["9"]),
                (.keyDashboardLogsPageNewLogsAnnouncement, ["9"]),
                (.keyDashboardLogsPageMultipleSelection, ["9"])
            ] {
                let rendered = tr(key, arguments: arguments, language: language)
                XCTAssertTrue(arguments.allSatisfy { rendered.contains($0) }, "\(directory): \(rendered)")
            }
        }
    }

    func testEnglishAndRussianRelativeTimeCopy() throws {
        func loadStrings(_ localization: String) throws -> [String: String] {
            let directory = try XCTUnwrap(testBundle.url(forResource: localization, withExtension: "lproj"))
            let data = try Data(contentsOf: directory.appendingPathComponent("Localizable.strings"))
            return try XCTUnwrap(
                PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            )
        }

        let english = try loadStrings("en")
        XCTAssertFalse(english.values.contains("%1$@ d ago"))
        XCTAssertFalse(english.values.contains("%1$@d %2$@h"))

        let russian = try loadStrings("ru")
        for key: LocalizationKey in [.keyQuotaStatusAgoMinutes, .keyQuotaStatusAgoHours, .keyQuotaStatusAgoDay, .keyQuotaStatusAgoDays] {
            XCTAssertTrue(russian[key.rawKey]?.hasSuffix(" назад") == true, key.rawKey)
        }
    }

    func testEnglishBankedResetRemainingUsesSingularDayOnlyBelowTwoDays() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for (hours, expected) in [(24, "1 day"), (27, "1 day, 3 hr"), (48, "2 days"), (51, "2 days, 3 hr")] {
            let remaining = CodexBankedResetFormatting.remaining(
                until: now.addingTimeInterval(TimeInterval(hours * 3_600)),
                now: now
            )
            XCTAssertEqual(remaining?.text, expected)
        }
    }

    func testEnglishStatusSlotRelativeTimeUsesSingularDayOnlyBelowTwoDays() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for (hours, expected) in [(24, "1 day ago"), (47, "1 day ago"), (48, "2 days ago")] {
            let text = StatusSlotAppearance.relativeText(
                from: now.addingTimeInterval(TimeInterval(-hours * 3_600)),
                now: now,
                localize: { StatusSlotText.appLocalize(text: $0, language: .english) }
            )
            XCTAssertEqual(text, expected)
        }
    }

    func testTraditionalChineseCopyUsesConsistentProviderAndProgressTerms() throws {
        for directory in ["zh-Hant-TW", "zh-Hant-HK"] {
            let url = try XCTUnwrap(testBundle.url(forResource: directory, withExtension: "lproj"))
                .appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: url)
            let values = try XCTUnwrap(
                PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            )
            for (key, value) in values {
                XCTAssertFalse(value.contains("供應商"), "\(key) in \(directory): \(value)")
                XCTAssertFalse(value.contains("中…"), "\(key) in \(directory): \(value)")
            }
        }
    }

    func testPortugueseStatusLinkOptionsReferToTheMenu() {
        let expected = "Mostrar links de status dos serviços no menu"
        XCTAssertEqual(tr(.keyDashboardMenuPageShowStatusLinksInTheMenuBar, language: .portuguese), expected)
        XCTAssertEqual(tr(.keyDashboardMenuPageShowStatusLinksInTheMenuBar2, language: .portuguese), expected)
    }

    func testResetForecastSubtitleUsesOneLocalizedPlaceholderAcrossAllLanguages() {
        for language in allLanguages {
            for value in ["0%", "34%", "100%", "--%"] {
                let text = tr(.keyCodexBankedResetProbability48hFormat, arguments: [value], language: language)
                XCTAssertEqual(text, tr(.keyCodexBankedResetProbability48h, language: language) + " " + value)
                XCTAssertFalse(text.contains("%@"))
            }
        }
        XCTAssertEqual(tr(.keyCodexBankedResetProbability48hFormat, arguments: ["34%"], language: .french), "Sous 48 h 34%")
    }

    private let allLanguages: [AppLanguage] = AppLanguage.allCases.filter { $0 != .system }

    private let resourceDirectories: [String: AppLanguage] = [
        "en": .english,
        "zh-Hans": .simplifiedChinese,
        "zh-Hant-TW": .traditionalChineseTaiwan,
        "zh-Hant-HK": .traditionalChineseHongKong,
        "ja": .japanese,
        "ko": .korean,
        "es": .spanish,
        "de": .german,
        "fr": .french,
        "pt": .portuguese,
        "ru": .russian,
        "it": .italian
    ]

    private var testBundle: Bundle {
        Bundle(for: LocalizationTests.self)
    }

    override func setUp() {
        super.setUp()
        LocalizationRuntime.configure(bundle: testBundle)
    }

    func testExplicitLanguageSelectionIsConcrete() {
        for preferred in ["zh-CN", "zh-TW", "ja-JP", "en-US", "fr-FR"] {
            XCTAssertEqual(AppLanguage.resolved(for: .simplifiedChinese, preferredLanguages: [preferred]), .simplifiedChinese)
            XCTAssertEqual(AppLanguage.resolved(for: .traditionalChineseTaiwan, preferredLanguages: [preferred]), .traditionalChineseTaiwan)
            XCTAssertEqual(AppLanguage.resolved(for: .traditionalChineseHongKong, preferredLanguages: [preferred]), .traditionalChineseHongKong)
            XCTAssertEqual(AppLanguage.resolved(for: .japanese, preferredLanguages: [preferred]), .japanese)
            XCTAssertEqual(AppLanguage.resolved(for: .english, preferredLanguages: [preferred]), .english)
            XCTAssertEqual(AppLanguage.resolved(for: .korean, preferredLanguages: [preferred]), .korean)
            XCTAssertEqual(AppLanguage.resolved(for: .spanish, preferredLanguages: [preferred]), .spanish)
            XCTAssertEqual(AppLanguage.resolved(for: .german, preferredLanguages: [preferred]), .german)
            XCTAssertEqual(AppLanguage.resolved(for: .french, preferredLanguages: [preferred]), .french)
        }
    }

    func testSystemSelectionMatchesSimplifiedChineseIdentifiers() {
        for preferred in ["zh-Hans", "zh-CN", "zh-SG", "zh", "zh-Hans-CN", "zh_CN"] {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                .simplifiedChinese,
                "expected \(preferred) to resolve to Simplified Chinese"
            )
        }
    }

    func testSystemSelectionResolvesZhHansCNToSimplifiedChineseNotSpanish() {
        XCTAssertEqual(
            AppLanguage.resolved(for: .system, preferredLanguages: ["zh-Hans-CN"]),
            .simplifiedChinese
        )
        XCTAssertNotEqual(
            AppLanguage.resolved(for: .system, preferredLanguages: ["zh-Hans-CN"]),
            .spanish
        )
    }

    func testSystemSelectionMatchesTaiwanTraditionalChineseIdentifiers() {
        for preferred in ["zh-Hant", "zh-TW", "zh-Hant-TW", "zh_TW"] {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                .traditionalChineseTaiwan,
                "expected \(preferred) to resolve to Taiwan Traditional Chinese"
            )
        }
    }

    func testSystemSelectionMatchesHongKongTraditionalChineseIdentifiers() {
        for preferred in ["zh-HK", "zh-Hant-HK", "zh-MO", "zh-Hant-MO", "zh-HK_Hant"] {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                .traditionalChineseHongKong,
                "expected \(preferred) to resolve to Hong Kong Traditional Chinese"
            )
        }
    }

    func testSystemSelectionMatchesJapaneseIdentifiers() {
        for preferred in ["ja", "ja-JP", "ja_JP"] {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                .japanese,
                "expected \(preferred) to resolve to Japanese"
            )
        }
    }

    func testSystemSelectionMatchesNewLanguageIdentifiers() {
        let cases: [(String, AppLanguage)] = [
            ("ko", .korean),
            ("ko-KR", .korean),
            ("ko_KR", .korean),
            ("es", .spanish),
            ("es-ES", .spanish),
            ("es_MX", .spanish),
            ("de", .german),
            ("de-DE", .german),
            ("de_AT", .german),
            ("fr", .french),
            ("fr-FR", .french),
            ("fr-CA", .french),
            ("fr_CA", .french)
        ]

        for (preferred, expected) in cases {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                expected,
                "expected \(preferred) to resolve to \(expected)"
            )
        }
    }

    func testSystemSelectionMatchesFrenchIdentifiers() {
        for preferred in ["fr", "fr-FR", "fr-CA", "fr_CA"] {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                .french,
                "expected \(preferred) to resolve to French"
            )
        }
    }

    func testSystemSelectionFallsBackToEnglishForUnknownLanguages() {
        XCTAssertEqual(AppLanguage.resolved(for: .system, preferredLanguages: ["xx-XX"]), .english)
        XCTAssertEqual(AppLanguage.resolved(for: .system, preferredLanguages: []), .english)
    }

    func testSystemSelectionMatchesPortugueseRussianAndItalianIdentifiers() {
        let cases: [(String, AppLanguage)] = [
            ("pt", .portuguese), ("pt-BR", .portuguese), ("pt-PT", .portuguese),
            ("ru", .russian), ("ru-RU", .russian),
            ("it", .italian), ("it-IT", .italian)
        ]
        for (preferred, expected) in cases {
            XCTAssertEqual(
                AppLanguage.resolved(for: .system, preferredLanguages: [preferred]),
                expected,
                "expected \(preferred) to resolve to \(expected)"
            )
        }
    }

    func testSystemSelectionUsesFirstSupportedPreferredLanguage() {
        XCTAssertEqual(
            AppLanguage.resolved(for: .system, preferredLanguages: ["en-US", "zh-TW"]),
            .english
        )
        XCTAssertEqual(
            AppLanguage.resolved(for: .system, preferredLanguages: ["zh-Hant", "en-US"]),
            .traditionalChineseTaiwan
        )
        XCTAssertEqual(
            AppLanguage.resolved(for: .system, preferredLanguages: ["fr-FR", "ja-JP", "zh-CN"]),
            .french
        )
    }

    func testPersistenceRoundTripAndOldValueFallback() {
        let previousRawValue = UserDefaults.standard.string(forKey: "appLanguage")
        defer {
            if let previousRawValue {
                UserDefaults.standard.set(previousRawValue, forKey: "appLanguage")
            } else {
                UserDefaults.standard.removeObject(forKey: "appLanguage")
            }
        }

        for language in allLanguages {
            AppLanguage.selected = language
            XCTAssertEqual(AppLanguage.selected, language)
            XCTAssertEqual(
                UserDefaults.standard.string(forKey: "appLanguage"),
                language.rawValue
            )
        }

        // Unknown values fall back to "system" instead of crashing.
        UserDefaults.standard.set("no-such-language", forKey: "appLanguage")
        XCTAssertEqual(AppLanguage.selected, .system)

        // The pre-Issue-184 value is migrated in place to Taiwan, preserving
        // the user's choice while giving future launches a regional value.
        UserDefaults.standard.set("traditionalChinese", forKey: "appLanguage")
        XCTAssertEqual(AppLanguage.selected, .traditionalChineseTaiwan)
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: "appLanguage"),
            AppLanguage.traditionalChineseTaiwan.rawValue
        )
    }

    func testLanguagePickerOrder() {
        XCTAssertEqual(
            AppLanguage.allCases,
            [.system, .simplifiedChinese, .traditionalChineseHongKong, .traditionalChineseTaiwan, .english, .japanese, .korean, .spanish, .portuguese, .french, .german, .russian, .italian]
        )
    }

    func testLanguagePickerRegionalSelectionsKeepTheirOwnRouting() {
        let pickerLanguages = AppLanguage.allCases
        let regionalLanguages: [AppLanguage] = [
            .traditionalChineseHongKong,
            .traditionalChineseTaiwan
        ]

        XCTAssertEqual(
            Array(pickerLanguages.dropFirst(2).prefix(2)),
            regionalLanguages
        )

        for language in regionalLanguages {
            guard let pickerIndex = pickerLanguages.firstIndex(of: language) else {
                XCTFail("missing picker item")
                continue
            }
            let representedValue = pickerLanguages[pickerIndex].rawValue
            guard let selectedLanguage = AppLanguage(rawValue: representedValue) else {
                XCTFail("picker item has an invalid raw value")
                continue
            }

            XCTAssertEqual(selectedLanguage, language)
            XCTAssertEqual(
                AppLanguage.resolved(for: selectedLanguage, preferredLanguages: ["en-US"]),
                language
            )
        }
    }

    func testLocalizedTitlesCoverAllLanguages() {
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .simplifiedChinese), "跟随系统")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .traditionalChineseTaiwan), "跟隨系統")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .traditionalChineseHongKong), "跟隨系統")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .japanese), "システムに従う")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .english), "Follow System")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .korean), "시스템 언어 사용")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .spanish), "Seguir el sistema")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .german), "Systemsprache verwenden")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .french), "Suivre le système")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .portuguese), "Usar o idioma do sistema")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .russian), "Использовать язык системы")
        XCTAssertEqual(AppLanguage.system.localizedTitle(using: .italian), "Usa la lingua di sistema")

        // Language options always keep their own original names; only
        // "Follow System" is localized into the current UI language.
        for language in allLanguages + [.system] {
            XCTAssertEqual(AppLanguage.simplifiedChinese.localizedTitle(using: language), "简体中文")
            XCTAssertEqual(AppLanguage.traditionalChineseTaiwan.localizedTitle(using: language), "繁體中文（台灣）")
            XCTAssertEqual(AppLanguage.traditionalChineseHongKong.localizedTitle(using: language), "繁體中文（香港）")
            XCTAssertEqual(AppLanguage.japanese.localizedTitle(using: language), "日本語")
            XCTAssertEqual(AppLanguage.english.localizedTitle(using: language), "English")
            XCTAssertEqual(AppLanguage.korean.localizedTitle(using: language), "한국어")
            XCTAssertEqual(AppLanguage.spanish.localizedTitle(using: language), "Español")
            XCTAssertEqual(AppLanguage.german.localizedTitle(using: language), "Deutsch")
            XCTAssertEqual(AppLanguage.french.localizedTitle(using: language), "Français")
        }
    }

    func testTranslationReturnsLanguageSpecificStrings() {
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .simplifiedChinese), "跟随系统")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .traditionalChineseTaiwan), "跟隨系統")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .traditionalChineseHongKong), "跟隨系統")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .japanese), "システムに従う")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .english), "Follow System")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .korean), "시스템 언어 사용")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .spanish), "Seguir el sistema")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .german), "Systemsprache verwenden")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .french), "Suivre le système")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .portuguese), "Usar o idioma do sistema")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .russian), "Использовать язык системы")
        XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: .italian), "Usa la lingua di sistema")
    }

    func testBankedResetForecastCopyUsesCodexResetSourceAndLocalizedMetrics() {
        let cases: [(AppLanguage, String)] = [
            (.simplifiedChinese, "："),
            (.traditionalChineseTaiwan, "："),
            (.traditionalChineseHongKong, "："),
            (.japanese, "："),
            (.french, " :"),
            (.english, ":"),
            (.korean, ":"),
            (.spanish, ":"),
            (.german, ":"),
            (.portuguese, ":"),
            (.russian, ":"),
            (.italian, ":")
        ]
        XCTAssertEqual(
            tr(.keyCodexBankedResetProbabilityPrefix, language: .simplifiedChinese),
            "重置概率"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetProbabilityPrefix, language: .english),
            "Reset Probability"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetWindowDeadlineCountdown, language: .simplifiedChinese),
            "重置窗口"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetWindowDeadlineCountdown, language: .english),
            "Reset window"
        )
        XCTAssertEqual(
            tr(.keyCodexResetSignalWindowTooltipBody, language: .simplifiedChinese),
            "倒计时窗口结束前，Codex 官方会发放重置卡，或进行全局额度重置。"
        )
        XCTAssertEqual(
            tr(.keyCodexResetSignalWindowTooltipDisclaimer, language: .simplifiedChinese),
            "实际额度以官方接口为准。"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetProbabilitySource, language: .simplifiedChinese),
            "数据来源"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetProbabilitySource, language: .english),
            "Data source"
        )
        XCTAssertEqual(
            tr(
                .keyCodexBankedResetNearestExpiry,
                arguments: ["10/5 07:30"],
                language: .simplifiedChinese
            ),
            "最近到期：10/5 07:30"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetProbability24h, language: .simplifiedChinese),
            "24 小时内"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetProbability48h, language: .simplifiedChinese),
            "48 小时内"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetHighProbability, language: .simplifiedChinese),
            "高概率"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetHighProbability, language: .english),
            "Likely"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetOfficialHintNoTime, language: .simplifiedChinese),
            "官方重置提示 · 暂无具体时间点"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetOfficialHintTime, language: .simplifiedChinese),
            "官方重置提示 · 具体时间点"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetOfficialHintNoTime, language: .english),
            "Official reset hint · No specific time"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetOfficialHintTime, language: .english),
            "Official reset hint · Specific time"
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetConfidencePrefix, language: .simplifiedChinese),
            "置信度："
        )
        XCTAssertEqual(
            tr(.keyCodexBankedResetConfidenceLow, language: .simplifiedChinese),
            "低"
        )
        for (language, colon) in cases {
            let title = tr(.keyCodexBankedResetProbabilityPrefix, language: language)
            XCTAssertFalse(
                title.hasSuffix(colon),
                "\(language.rawValue) title \(title) should not end with a colon"
            )
            let source = tr(.keyCodexBankedResetProbabilitySource, language: language)
            XCTAssertFalse(source.contains("codex-reset.com"))
            XCTAssertFalse(source.contains(colon))
            XCTAssertFalse(source.contains("willcodexquotareset.com"))
            let nearest = tr(
                .keyCodexBankedResetNearestExpiry,
                arguments: ["10/5 07:30"],
                language: language
            )
            XCTAssertTrue(nearest.contains("10/5 07:30"))
            XCTAssertTrue(
                nearest.contains(colon),
                "\(language.rawValue) nearest expiry \(nearest) should use \(colon)"
            )
            XCTAssertFalse(nearest.hasSuffix("到期"))
            XCTAssertFalse(nearest.hasSuffix("Expires 10/5 07:30"))
            let hint = tr(
                .keyCodexBankedResetProbabilityHint,
                arguments: ["2026-09-13"],
                language: language
            )
            XCTAssertTrue(hint.contains("codex-reset.com"))
            XCTAssertTrue(hint.contains("2026-09-13"))
            XCTAssertFalse(hint.contains("walk-forward"))
            XCTAssertFalse(hint.contains("hint_copy"))
            XCTAssertFalse(tr(.keyCodexBankedResetProbability24h, language: language).isEmpty)
            XCTAssertFalse(tr(.keyCodexBankedResetProbability48h, language: language).isEmpty)
            let highProbability = tr(.keyCodexBankedResetHighProbability, language: language)
            XCTAssertFalse(highProbability.isEmpty)
            XCTAssertFalse(highProbability.contains("%"))
            XCTAssertFalse(highProbability.contains(colon))
            let noTimeHint = tr(.keyCodexBankedResetOfficialHintNoTime, language: language)
            let timeHint = tr(.keyCodexBankedResetOfficialHintTime, language: language)
            XCTAssertFalse(noTimeHint.isEmpty)
            XCTAssertFalse(timeHint.isEmpty)
            XCTAssertFalse(noTimeHint.contains("10/5"))
            XCTAssertFalse(timeHint.contains("10/5"))
            XCTAssertFalse(timeHint.contains("%"))
            XCTAssertNotEqual(noTimeHint, timeHint)
            XCTAssertLessThanOrEqual(
                OpenCodexCardLayout.forecastTextWidth(
                    highProbability,
                    font: OpenCodexCardLayout.bankedResetPrimaryLabelFont(for: highProbability)
                ),
                OpenCodexCardLayout.amountWidth
            )
            let confidencePrefix = tr(.keyCodexBankedResetConfidencePrefix, language: language)
            XCTAssertTrue(
                confidencePrefix.contains(colon),
                "\(language.rawValue) confidence prefix \(confidencePrefix) should use \(colon)"
            )
            XCTAssertFalse(tr(.keyCodexBankedResetConfidenceLow, language: language).isEmpty)
            XCTAssertFalse(tr(.keyCodexBankedResetConfidenceMedium, language: language).isEmpty)
            XCTAssertFalse(tr(.keyCodexBankedResetConfidenceHigh, language: language).isEmpty)
        }
    }

    func testBankedResetForecastMetricCopyFitsMeasuredSubtitleWidthInEveryLanguage() {
        let subtitleFont = OpenCodexCardLayout.bankedResetForecastSubtitleFont
        let contentWidth = OpenCodexCardLayout.contentWidth
        XCTAssertEqual(OpenCodexCardLayout.quotaResetPointSize, 13, accuracy: 0.001)
        XCTAssertEqual(OpenCodexCardLayout.bankedResetForecastLineCount, 1)
        XCTAssertEqual(
            OpenCodexCardLayout.bankedResetForecastLineHeight(),
            ceil(subtitleFont.ascender - subtitleFont.descender + 2),
            accuracy: 0.001
        )
        for language in allLanguages {
            let prefix24 = tr(.keyCodexBankedResetProbability24h, language: language)
            let prefix48 = tr(.keyCodexBankedResetProbability48h, language: language)
            let confidencePrefix = tr(.keyCodexBankedResetConfidencePrefix, language: language)
            let packing = OpenCodexCardLayout.BankedResetForecastMetricsPacking.make(
                prefix24: prefix24,
                percent24: "100%",
                prefix48: prefix48,
                percent48: "100%"
            )
            XCTAssertLessThanOrEqual(
                packing.totalWidth,
                OpenCodexCardLayout.cardWidth - OpenCodexCardLayout.horizontalInset,
                "24h+48h \(language.rawValue) \(prefix24) 100% \(packing.separator) \(prefix48) 100%"
            )
            let demoPacking = OpenCodexCardLayout.BankedResetForecastMetricsPacking.make(
                prefix24: prefix24,
                percent24: "24%",
                prefix48: prefix48,
                percent48: "42%"
            )
            XCTAssertLessThanOrEqual(
                demoPacking.totalWidth,
                OpenCodexCardLayout.contentWidth,
                "24h+48h demo \(language.rawValue)"
            )
            XCTAssertLessThanOrEqual(
                AccountMarqueeView.textWidth(
                    of: tr(.keyCodexBankedResetOfficialHintNoTime, language: language),
                    font: subtitleFont
                ),
                contentWidth,
                "official hint no-time \(language.rawValue)"
            )
            XCTAssertLessThanOrEqual(
                AccountMarqueeView.textWidth(
                    of: tr(.keyCodexBankedResetOfficialHintTime, language: language),
                    font: subtitleFont
                ),
                contentWidth,
                "official hint time \(language.rawValue)"
            )
            let longestConfidence = [
                tr(.keyCodexBankedResetConfidenceLow, language: language),
                tr(.keyCodexBankedResetConfidenceMedium, language: language),
                tr(.keyCodexBankedResetConfidenceHigh, language: language),
                "--"
            ].map { AccountMarqueeView.textWidth(of: $0, font: subtitleFont) }.max() ?? 0
            let confidenceRow = AccountMarqueeView.textWidth(
                of: confidencePrefix,
                font: subtitleFont
            ) + 4 + longestConfidence + 4
            XCTAssertLessThanOrEqual(
                confidenceRow,
                contentWidth,
                "confidence \(language.rawValue) \(confidencePrefix)"
            )
            let hint = tr(
                .keyCodexBankedResetProbabilityHint,
                arguments: ["2026-09-13 22:35"],
                language: language
            )
            let unwrapped = (hint as NSString).size(
                withAttributes: [.font: DashboardTextTooltip.font]
            ).width
            XCTAssertGreaterThan(
                unwrapped,
                DashboardTextTooltipLayout.maximumTextWidth,
                "\(language.rawValue) hint should be long enough to wrap"
            )
        }
    }

    func testNewLanguageNamesRemainNativeAndCoreCopyIsLocalized() {
        let cases: [(AppLanguage, String, String)] = [
            (.portuguese, "Sobre o BalanceBar", "Usar o idioma do sistema"),
            (.russian, "О BalanceBar", "Использовать язык системы"),
            (.italian, "Informazioni su BalanceBar", "Usa la lingua di sistema")
        ]
        for (language, about, followSystem) in cases {
            XCTAssertEqual(tr(.keyAppAboutBalancebar, language: language), about)
            XCTAssertEqual(tr(.keyLocalizationFollowSystem, language: language), followSystem)
            XCTAssertEqual(AppLanguage.portuguese.localizedTitle(using: language), "Português")
            XCTAssertEqual(AppLanguage.russian.localizedTitle(using: language), "Русский")
            XCTAssertEqual(AppLanguage.italian.localizedTitle(using: language), "Italiano")
            XCTAssertEqual(AppLanguage.english.localizedTitle(using: language), "English")
            let rendered = tr(
                .keyDashboardGeneralAndRefreshPagesNewVersionAvailableValueValue,
                arguments: ["1.0", "1.1"],
                language: language
            )
            XCTAssertTrue(rendered.contains("1.0") && rendered.contains("1.1"))
            XCTAssertFalse(rendered.contains("%1$@") || rendered.contains("%2$@"))
        }
    }

    func testClaudeSourcesFootnoteRendersIntervalAndPercentsInEveryLanguage() {
        for language in allLanguages {
            let text = tr(.keyClaudeQuotaSourcesFootnote, arguments: ["15"], language: language)
            XCTAssertFalse(text.hasPrefix("⟦"), "\(language)")
            XCTAssertEqual(text.components(separatedBy: "15").count - 1, 2, "\(language)")
            XCTAssertTrue(text.contains("90%") && text.contains("80%") || text.contains("90 %"), "\(language)")
            XCTAssertFalse(text.contains("%%"), "\(language)")
            XCTAssertEqual(text.components(separatedBy: "\n\n").count, 3, "\(language)")
        }
    }

    func testZeroSecondIconDisplayDelayCopyExistsInEverySupportedLanguage() {
        let key = LocalizationKey.keyDashboardMenuBarPageIconDisplayDelayZeroSeconds
        let expected: [AppLanguage: String] = [
            .simplifiedChinese: "0 秒",
            .traditionalChineseTaiwan: "0 秒",
            .traditionalChineseHongKong: "0 秒",
            .japanese: "0 秒",
            .english: "0 sec",
            .korean: "0초",
            .spanish: "0 segundos",
            .german: "0 Sekunden",
            .french: "0 secondes",
            .portuguese: "0 segundos",
            .russian: "0 секунд",
            .italian: "0 secondi"
        ]

        for language in allLanguages {
            XCTAssertEqual(tr(key, language: language), expected[language])
            XCTAssertFalse(tr(key, language: language).hasPrefix("⟦"))
        }
    }

    func testUpdateVersionSubtitleKeepsExistingTwoPlaceholderContract() {
        let key = LocalizationKey.keyDashboardGeneralAndRefreshPagesNewVersionAvailableValueValue
        for language in allLanguages {
            let rendered = tr(
                key,
                arguments: ["1.0.6", "1.0.7"],
                language: language
            )
            XCTAssertTrue(rendered.contains("1.0.6"), "missing current version in \(language)")
            XCTAssertTrue(rendered.contains("1.0.7"), "missing target version in \(language)")
            XCTAssertFalse(rendered.contains("%1$@"), "unrendered first placeholder in \(language)")
            XCTAssertFalse(rendered.contains("%2$@"), "unrendered second placeholder in \(language)")
            XCTAssertFalse(rendered.hasPrefix("⟦"), "missing existing update subtitle key in \(language)")
        }
    }

    func testLunaReserveCopyExistsWithRenderedValuesInEverySupportedLanguage() {
        let expectedTitles: [AppLanguage: String] = [
            .simplifiedChinese: "Luna 储备额度",
            .traditionalChineseTaiwan: "Luna 儲備額度",
            .traditionalChineseHongKong: "Luna 儲備額度",
            .english: "Luna Reserve",
            .japanese: "Luna リザーブ",
            .korean: "Luna 리저브",
            .spanish: "Reserva Luna",
            .portuguese: "Reserva Luna",
            .french: "Réserve Luna",
            .german: "Luna-Reserve",
            .russian: "Резерв Luna",
            .italian: "Riserva Luna"
        ]

        for language in allLanguages {
            let title = tr(.keyLunaReserveTitle, language: language)
            let loading = tr(.keyLunaReserveStatusLoading, language: language)
            let status = tr(.keyLunaReserveStatusAvailable, language: language)
            let remaining = tr(
                .keyLunaReserveRemainingValue,
                arguments: ["45"],
                language: language
            )
            let reset = tr(
                .keyLunaReserveResetValue,
                arguments: ["1h30m"],
                language: language
            )
            let menuReset = tr(
                .keyLunaReserveMenuResetValue,
                arguments: ["1h30m · 9/4 04:55"],
                language: language
            )
            let menuUnavailable = tr(
                .keyLunaReserveMenuUnavailable,
                arguments: [title],
                language: language
            )
            XCTAssertEqual(title, expectedTitles[language], "unexpected Reserve title in \(language)")
            XCTAssertFalse(loading.hasPrefix("⟦"), "missing Reserve loading status in (language)")
            XCTAssertFalse(status.hasPrefix("⟦"), "missing Reserve status in (language)")
            XCTAssertTrue(remaining.contains("45"), "missing remaining value in (language)")
            XCTAssertTrue(reset.contains("1h30m"), "missing reset value in (language)")
            XCTAssertTrue(menuReset.contains("1h30m · 9/4 04:55"), "missing menu reset value in (language)")
            XCTAssertTrue(menuUnavailable.contains(title), "menu unavailable copy should use the localized title in \(language)")
            XCTAssertFalse(menuUnavailable.hasPrefix("⟦"), "missing menu unavailable copy in (language)")
            XCTAssertFalse(remaining.contains("%1$@"), "unrendered remaining placeholder in (language)")
            XCTAssertFalse(reset.contains("%1$@"), "unrendered reset placeholder in (language)")
            XCTAssertFalse(menuReset.contains("%1$@"), "unrendered menu reset placeholder in (language)")
        }
        XCTAssertEqual(
            tr(
                .keyLunaReserveMenuUnavailable,
                arguments: [tr(.keyLunaReserveTitle, language: .simplifiedChinese)],
                language: .simplifiedChinese
            ),
            "Luna 储备额度 暂不可用"
        )
    }

    func testLunaReserveMenuDisplaySettingsCopyExistsAcrossAllLanguages() {
        let expected: [AppLanguage: [String]] = [
            .simplifiedChinese: [
                "%1$@ 显示方式", "选择 %1$@ 在菜单中的显示时机", "不显示", "额度用完后显示", "始终显示",
                "隐藏已用完额度", "打开后，%1$@ 显示时会隐藏菜单中已归零的额度"
            ],
            .traditionalChineseTaiwan: [
                "%1$@ 顯示方式", "選擇 %1$@ 在選單中的顯示時機", "不顯示", "額度用完後顯示", "始終顯示",
                "隱藏已用完額度", "開啟後，顯示 %1$@ 時會隱藏選單中已歸零的額度"
            ],
            .traditionalChineseHongKong: [
                "%1$@ 顯示方式", "選擇 %1$@ 在選單中的顯示時機", "不顯示", "配額用完後顯示", "始終顯示",
                "隱藏已用完配額", "開啟後，顯示 %1$@ 時會隱藏選單中已歸零的配額"
            ],
            .japanese: [
                "%1$@ の表示方法", "メニューで %1$@ を表示するタイミングを選択", "表示しない", "クォータ消費後に表示", "常に表示",
                "使い切ったクォータを隠す", "オンにすると、%1$@ の表示時に残り 0% のクォータをメニューから隠します"
            ],
            .english: [
                "%1$@ display", "Choose when %1$@ is shown in the menu", "Do Not Show", "Show After Quota Is Used Up", "Always Show",
                "Hide used-up quotas", "When enabled, zeroed quotas are hidden from the menu when %1$@ is shown"
            ],
            .korean: [
                "%1$@ 표시 방식", "메뉴에서 %1$@를 표시할 시점을 선택", "표시 안 함", "할당량 소진 후 표시", "항상 표시",
                "소진된 할당량 숨기기", "켜면 %1$@가 표시될 때 잔여량이 0%인 할당량을 메뉴에서 숨깁니다"
            ],
            .spanish: [
                "Mostrar %1$@", "Elige cuándo mostrar %1$@ en el menú", "No mostrar", "Mostrar al agotar la cuota", "Mostrar siempre",
                "Ocultar cuotas agotadas", "Al activarlo, las cuotas al 0 % se ocultan del menú cuando se muestra %1$@"
            ],
            .german: [
                "%1$@-Anzeige", "Zeitpunkt für die Anzeige von %1$@ im Menü auswählen", "Nicht anzeigen", "Nach Verbrauch des Kontingents anzeigen", "Immer anzeigen",
                "Verbrauchte Kontingente ausblenden", "Wenn aktiviert, werden Kontingente mit 0 % im Menü ausgeblendet, sobald %1$@ angezeigt wird"
            ],
            .french: [
                "Affichage de %1$@", "Choisissez quand afficher %1$@ dans le menu", "Ne pas afficher", "Afficher après épuisement du quota", "Toujours afficher",
                "Masquer les quotas épuisés", "Lorsque cette option est activée, les quotas à 0 % sont masqués du menu quand %1$@ est affiché"
            ],
            .portuguese: [
                "Exibição da %1$@", "Escolha quando a %1$@ será exibida no menu", "Não mostrar", "Mostrar após esgotar a cota", "Sempre mostrar",
                "Ocultar cotas esgotadas", "Quando ativado, as cotas zeradas ficam ocultas no menu quando a %1$@ é exibida"
            ],
            .russian: [
                "Отображение %1$@", "Выберите, когда показывать %1$@ в меню", "Не показывать", "Показывать после исчерпания квоты", "Всегда показывать",
                "Скрывать исчерпанные квоты", "Если включено, исчерпанные квоты скрываются в меню при отображении %1$@"
            ],
            .italian: [
                "Visualizzazione di %1$@", "Scegli quando mostrare %1$@ nel menu", "Non mostrare", "Mostra dopo l'esaurimento della quota", "Mostra sempre",
                "Nascondi le quote esaurite", "Quando è abilitata, le quote esaurite vengono nascoste dal menu quando viene mostrata %1$@"
            ]
        ]
        let keys: [LocalizationKey] = [
            .keyDashboardMenuPageLunaReserveDisplayMode,
            .keyDashboardMenuPageLunaReserveDisplayModeDescription,
            .keyDashboardMenuPageLunaReserveDisplayModeDisabled,
            .keyDashboardMenuPageLunaReserveDisplayModeWhenQuotaExhausted,
            .keyDashboardMenuPageLunaReserveDisplayModeAlways,
            .keyDashboardMenuPageHideExhaustedQuota,
            .keyDashboardMenuPageHideExhaustedQuotaDescription
        ]

        for language in allLanguages {
            let title = tr(.keyLunaReserveTitle, language: language)
            let values = keys.map { key in
                switch key {
                case .keyDashboardMenuPageLunaReserveDisplayMode,
                     .keyDashboardMenuPageLunaReserveDisplayModeDescription,
                     .keyDashboardMenuPageHideExhaustedQuotaDescription:
                    return tr(key, arguments: [title], language: language)
                default:
                    return tr(key, language: language)
                }
            }
            let expectedValues = expected[language]?.map {
                $0.replacingOccurrences(of: "%1$@", with: title)
            }
            XCTAssertEqual(values, expectedValues, "Luna Reserve menu settings copy for \(language)")
            XCTAssertTrue(values.allSatisfy { !$0.hasPrefix("⟦") })
        }
    }

    func testBalanceDisplayDescriptionsOmitTrailingPunctuationAcrossAllLanguages() {
        let keys: [LocalizationKey] = [
            .keyDashboardMenuPageHideExhaustedQuotaDescription,
            .keyDashboardMenuPageProgressColorRangesDescription,
            .keyDashboardMenuPageDisplayedColorsDescription
        ]

        for language in AppLanguage.allCases where language != .system {
            let title = tr(.keyLunaReserveTitle, language: language)
            let values = keys.map { key in
                switch key {
                case .keyDashboardMenuPageHideExhaustedQuotaDescription:
                    return tr(key, arguments: [title], language: language)
                default:
                    return tr(key, language: language)
                }
            }
            XCTAssertTrue(
                values.allSatisfy { !$0.hasSuffix("。") && !$0.hasSuffix(".") },
                "Balance display descriptions should omit trailing punctuation in \(language)"
            )
        }
    }

    func testQuotaAndLunaReserveSettingsCopyMatchesIssueAcrossAllLanguages() {
        let expected: [AppLanguage: [String]] = [
            .simplifiedChinese: [
                "优先显示额度", "选择菜单栏和“快速切换”菜单中优先显示 5 小时额度还是 7 日额度", "5 小时额度", "7 日额度",
                "重置时间样式", "选择显示剩余时长、具体时间，或同时显示两者", "剩余时长", "重置时间", "同时显示",
                "%1$@ 自动切换", "进入 %1$@ 后，自动切换菜单栏显示的额度",
                "%1$@ 时间", "进入 %1$@ 后，选择继续显示原额度或 %1$@ 的重置时间",
                "%1$@", "原额度"
            ],
            .traditionalChineseTaiwan: [
                "優先顯示額度", "選擇選單列和「快速切換」選單中優先顯示 5 小時額度還是 7 日額度", "5 小時額度", "7 日額度",
                "重設時間樣式", "選擇顯示剩餘時間、具體時間，或同時顯示兩者", "剩餘時間", "重設時間", "同時顯示",
                "%1$@ 自動切換", "進入 %1$@ 後，自動切換選單列顯示的額度",
                "%1$@ 時間", "進入 %1$@ 後，選擇繼續顯示原額度或 %1$@ 的重設時間",
                "%1$@", "原額度"
            ],
            .traditionalChineseHongKong: [
                "優先顯示配額", "選擇選單列和「快速切換」選單中優先顯示 5 小時配額還是 7 日配額", "5 小時配額", "7 日配額",
                "重設時間樣式", "選擇顯示剩餘時間、具體時間，或同時顯示兩者", "剩餘時間", "重設時間", "同時顯示",
                "%1$@ 自動切換", "進入 %1$@ 後，自動切換選單列顯示的配額",
                "%1$@ 時間", "進入 %1$@ 後，選擇繼續顯示原配額或 %1$@ 的重設時間",
                "%1$@", "原配額"
            ],
            .japanese: [
                "優先表示するクォータ", "メニューバーと「クイック切り替え」メニューで、5時間クォータと7日間クォータのどちらを優先表示するか選択", "5時間クォータ", "7日間クォータ",
                "リセット時刻の表示形式", "残り時間、具体的なリセット時刻、または両方を表示するか選択", "残り時間", "リセット時刻", "両方を表示",
                "%1$@ への自動切り替え", "%1$@ に入った後、メニューバーに表示するクォータを自動的に切り替えます",
                "%1$@ のリセット時刻", "%1$@ に入った後、元のクォータのリセット時刻と %1$@ のリセット時刻のどちらを表示するか選択",
                "%1$@", "元のクォータ"
            ],
            .english: [
                "Prioritize quota", "Choose whether the 5-hour or 7-day quota is prioritized in the menu bar and the Quick Switch menu", "5-Hour Quota", "7-Day Quota",
                "Reset time display", "Choose whether to show the time remaining, the specific reset time, or both", "Time Remaining", "Reset Time", "Show Both",
                "%1$@ auto-switch", "After entering %1$@, automatically switch the quota shown in the menu bar",
                "%1$@ reset time", "After entering %1$@, choose whether to keep showing the original quota's reset time or %1$@'s",
                "%1$@", "Original Quota"
            ],
            .korean: [
                "우선 표시할 할당량", "메뉴 막대와 ‘빠른 전환’ 메뉴에서 5시간 할당량과 7일 할당량 중 어느 것을 우선 표시할지 선택하세요", "5시간 할당량", "7일 할당량",
                "재설정 시간 표시 방식", "남은 시간, 정확한 재설정 시간 또는 둘 다 표시할지 선택하세요", "남은 시간", "재설정 시간", "둘 다 표시",
                "%1$@ 자동 전환", "%1$@에 진입한 후 메뉴 막대에 표시할 할당량을 자동으로 전환합니다",
                "%1$@ 재설정 시간", "%1$@에 진입한 후 원래 할당량의 재설정 시간과 %1$@의 재설정 시간 중 어느 것을 표시할지 선택합니다",
                "%1$@", "원래 할당량"
            ],
            .spanish: [
                "Priorizar cuota", "Elige si la barra de menús y el menú «Cambio rápido» deben priorizar la cuota de 5 horas o la de 7 días", "Cuota de 5 horas", "Cuota de 7 días",
                "Formato de la hora de reinicio", "Elige si mostrar el tiempo restante, la hora exacta de reinicio o ambos", "Tiempo restante", "Hora de reinicio", "Mostrar ambos",
                "Cambio automático a %1$@", "Después de entrar en %1$@, cambia automáticamente la cuota que se muestra en la barra de menús",
                "Hora de reinicio de %1$@", "Después de entrar en %1$@, elige si mantener la hora de reinicio de la cuota original o mostrar la de %1$@",
                "%1$@", "Cuota original"
            ],
            .german: [
                "Bevorzugtes Kontingent", "Auswählen, ob in der Menüleiste und im Menü „Schnellwechsel“ das 5-Stunden- oder das 7-Tage-Kontingent bevorzugt angezeigt wird", "5-Stunden-Kontingent", "7-Tage-Kontingent",
                "Format der Rücksetzzeit", "Auswählen, ob die verbleibende Zeit, die genaue Rücksetzzeit oder beides angezeigt wird", "Verbleibende Zeit", "Rücksetzzeit", "Beides",
                "Automatisch zu %1$@ wechseln", "Nach dem Wechsel zu %1$@ wird das in der Menüleiste angezeigte Kontingent automatisch umgeschaltet",
                "Rücksetzzeit für %1$@", "Nach dem Wechsel zu %1$@ auswählen, ob die Rücksetzzeit des ursprünglichen Kontingents oder von %1$@ angezeigt wird",
                "%1$@", "Ursprüngliches Kontingent"
            ],
            .french: [
                "Quota à privilégier", "Choisissez si la barre des menus et le menu « Changement rapide » doivent privilégier le quota de 5 heures ou celui de 7 jours", "Quota sur 5 heures", "Quota sur 7 jours",
                "Format de l’heure de réinitialisation", "Choisissez d’afficher le temps restant, l’heure exacte de réinitialisation ou les deux", "Temps restant", "Heure de réinitialisation", "Afficher les deux",
                "Basculement automatique vers %1$@", "Après l’entrée dans %1$@, le quota affiché dans la barre des menus bascule automatiquement",
                "Heure de réinitialisation de %1$@", "Après l’entrée dans %1$@, choisissez d’afficher l’heure de réinitialisation du quota d’origine ou celle de %1$@",
                "%1$@", "Quota d’origine"
            ],
            .portuguese: [
                "Priorizar cota", "Escolha se a barra de menus e o menu “Troca rápida” devem priorizar a cota de 5 horas ou de 7 dias", "Cota de 5 horas", "Cota de 7 dias",
                "Exibição do horário de redefinição", "Escolha se deseja mostrar o tempo restante, um horário específico de redefinição ou ambos", "Tempo restante", "Horário de redefinição", "Mostrar ambos",
                "Troca automática para %1$@", "Após entrar na %1$@, troca automaticamente a cota exibida na barra de menus",
                "Horário de redefinição da %1$@", "Após entrar na %1$@, escolha se deseja continuar mostrando o horário de redefinição da cota original ou o da %1$@",
                "%1$@", "Cota original"
            ],
            .russian: [
                "Приоритет квоты", "Выберите, какой квоте отдавать приоритет в строке меню и в меню «Быстрое переключение»: 5-часовой или 7-дневной", "Квота на 5 часов", "Квота на 7 дней",
                "Отображение времени сброса", "Выберите, показывать ли оставшееся время, конкретное время сброса или оба значения", "Оставшееся время", "Время сброса", "Показывать оба",
                "Автопереключение на %1$@", "После входа в %1$@ автоматически переключает квоту, отображаемую в строке меню",
                "Время сброса %1$@", "После входа в %1$@ выберите, продолжать ли показывать время сброса исходной квоты или квоты %1$@",
                "%1$@", "Исходная квота"
            ],
            .italian: [
                "Dai priorità alla quota", "Scegli se la barra dei menu e il menu «Cambio rapido» devono dare priorità alla quota di 5 ore o di 7 giorni", "Quota di 5 ore", "Quota di 7 giorni",
                "Visualizzazione dell'orario di ripristino", "Scegli se mostrare il tempo rimanente, un orario di ripristino specifico o entrambi", "Tempo rimanente", "Orario di ripristino", "Mostra entrambi",
                "Passaggio automatico a %1$@", "Dopo aver attivato %1$@, cambia automaticamente la quota mostrata nella barra dei menu",
                "Orario di ripristino di %1$@", "Dopo aver attivato %1$@, scegli se continuare a mostrare l'orario di ripristino della quota originale o quello di %1$@",
                "%1$@", "Quota originale"
            ]
        ]
        let keys: [LocalizationKey] = [
            .keyDashboardMenuBarPageQuotaDisplayPriority,
            .keyDashboardMenuBarPageQuotaDisplayPriorityDescription,
            .keyDashboardMenuBarPageFiveHourQuota,
            .keyDashboardMenuBarPageSevenDayQuota,
            .keyDashboardMenuBarPageQuotaResetDisplayMode,
            .keyDashboardMenuBarPageQuotaResetDisplayModeDescription,
            .keyDashboardMenuBarPageQuotaResetDisplayRemaining,
            .keyDashboardMenuBarPageQuotaResetDisplayTarget,
            .keyDashboardMenuBarPageQuotaResetDisplayBoth,
            .keyDashboardMenuBarPageAutoSwitchLunaReserve,
            .keyDashboardMenuBarPageAutoSwitchLunaReserveDescription,
            .keyDashboardMenuBarPageLunaReserveResetTime,
            .keyDashboardMenuBarPageLunaReserveResetTimeDescription,
            .keyDashboardMenuBarPageLunaReserveResetTimeLunaReserve,
            .keyDashboardMenuBarPageLunaReserveResetTimeOriginalQuota
        ]

        for language in allLanguages {
            let title = tr(.keyLunaReserveTitle, language: language)
            let values = keys.map { key in
                switch key {
                case .keyDashboardMenuBarPageAutoSwitchLunaReserve,
                     .keyDashboardMenuBarPageAutoSwitchLunaReserveDescription,
                     .keyDashboardMenuBarPageLunaReserveResetTime,
                     .keyDashboardMenuBarPageLunaReserveResetTimeDescription,
                     .keyDashboardMenuBarPageLunaReserveResetTimeLunaReserve:
                    return tr(key, arguments: [title], language: language)
                default:
                    return tr(key, language: language)
                }
            }
            let expectedValues = expected[language]?.map {
                $0.replacingOccurrences(of: "%1$@", with: title)
            }
            XCTAssertEqual(values, expectedValues, "Quota and Luna Reserve settings copy for \(language)")
            XCTAssertTrue(values.allSatisfy { !$0.hasPrefix("⟦") })
        }
    }

    func testIgnoreUpdateCopyExistsInEverySupportedLanguage() {
        let key = LocalizationKey.keyDashboardGeneralAndRefreshPagesIgnoreThisVersion
        let expected: [AppLanguage: String] = [
            .simplifiedChinese: "忽略此版本",
            .traditionalChineseTaiwan: "忽略此版本",
            .traditionalChineseHongKong: "忽略此版本",
            .japanese: "このバージョンを無視",
            .english: "Ignore This Version",
            .korean: "이 버전 무시",
            .spanish: "Ignorar esta versión",
            .german: "Diese Version ignorieren",
            .french: "Ignorer cette version",
            .portuguese: "Ignorar esta versão",
            .russian: "Игнорировать эту версию",
            .italian: "Ignora questa versione"
        ]

        for language in allLanguages {
            XCTAssertEqual(tr(key, language: language), expected[language])
            XCTAssertFalse(tr(key, language: language).hasPrefix("⟦"))
        }
    }

    func testAnimationRelatedCopyAllowsMidSentenceFullStopsButNotTrailingOnes() {
        let fullStops: Set<Character> = [".", "。", "．"]
        let keys: [LocalizationKey] = [
            .keyDashboardMenuBarPageAnimationModeDescriptionEfficient,
            .keyDashboardMenuBarPageAnimationModeDescriptionSynchronized,
            .keyDashboardMenuBarPageAnimationModeFallback,
            .keyDashboardMenuBarPageAnimationFrameRateDescription,
            .keyDashboardMenuBarPageAnimationFrameRateCPUEstimate,
            .keyDashboardMenuBarPageAnimationFrameRateCPUEstimateRange
        ]
        for language in allLanguages {
            for key in keys {
                let value = tr(key, language: language)
                XCTAssertFalse(
                    value.last.map(fullStops.contains) ?? false,
                    "\(key.rawKey) ends with a full stop in \(language.rawValue): \(value)"
                )
            }
        }
    }

    func testAnimationModeUsesPerformanceNameInEveryBundledLanguage() throws {
        let expectedBaseNames: [AppLanguage: String] = [
            .simplifiedChinese: "性能",
            .traditionalChineseTaiwan: "效能",
            .traditionalChineseHongKong: "效能",
            .japanese: "パフォーマンス",
            .english: "Performance",
            .korean: "성능",
            .spanish: "Rendimiento",
            .german: "Leistung",
            .french: "Performances",
            .portuguese: "Desempenho",
            .russian: "Производительность",
            .italian: "Prestazioni"
        ]
        let expectedDisplayNames: [AppLanguage: String] = [
            .simplifiedChinese: "性能（Beta）",
            .traditionalChineseTaiwan: "效能（Beta）",
            .traditionalChineseHongKong: "效能（Beta）",
            .japanese: "パフォーマンス（Beta）",
            .english: "Performance (Beta)",
            .korean: "성능 (Beta)",
            .spanish: "Rendimiento (Beta)",
            .german: "Leistung (Beta)",
            .french: "Performances (Beta)",
            .portuguese: "Desempenho (Beta)",
            .russian: "Производительность (Beta)",
            .italian: "Prestazioni (Beta)"
        ]

        for language in allLanguages {
            let name = tr(
                .keyDashboardMenuBarPageAnimationModeEfficient,
                language: language
            )
            let baseName = try XCTUnwrap(expectedBaseNames[language])
            XCTAssertEqual(name, expectedDisplayNames[language])
            XCTAssertTrue(name.contains("Beta"))
            XCTAssertTrue(name.contains(baseName))
            XCTAssertTrue(
                tr(
                    .keyDashboardMenuBarPageAnimationModeDescriptionEfficient,
                    language: language
                ).contains(baseName),
                "efficient animation mode description must use the renamed mode in \(language.rawValue)"
            )
            XCTAssertTrue(
                tr(
                    .keyDashboardMenuBarPageAnimationModeDescriptionEfficient,
                    language: language
                ).contains("Beta"),
                "efficient animation mode description must keep Latin Beta in \(language.rawValue)"
            )
            XCTAssertTrue(
                tr(
                    .keyDashboardMenuBarPageAnimationModeDescriptionEfficient,
                    language: language
                ).contains("BalanceBar"),
                "efficient animation mode description must keep the product name in \(language.rawValue)"
            )
            XCTAssertFalse(
                tr(
                    .keyDashboardMenuBarPageAnimationModeDescriptionSynchronized,
                    language: language
                ).contains("Beta"),
                "synchronized animation mode description must not include the Performance Beta note in \(language.rawValue)"
            )
            XCTAssertTrue(
                tr(
                    .keyDashboardMenuBarPageAnimationModeFallback,
                    language: language
                ).contains(baseName),
                "animation mode fallback must use the renamed mode in \(language.rawValue)"
            )
        }
    }

    func testAnimationModeRestartLinkPhraseIsExactSubstringOfEfficientDescription() {
        let expectedPhrases: [AppLanguage: String] = [
            .simplifiedChinese: "重新启动 BalanceBar",
            .traditionalChineseTaiwan: "重新啟動 BalanceBar",
            .traditionalChineseHongKong: "重新啟動 BalanceBar",
            .japanese: "BalanceBar を再起動",
            .english: "restart BalanceBar",
            .korean: "BalanceBar를 다시 시작",
            .spanish: "reinicia BalanceBar",
            .german: "starte BalanceBar neu",
            .french: "redémarre BalanceBar",
            .portuguese: "reinicia o BalanceBar",
            .russian: "перезапустите BalanceBar",
            .italian: "riavvia BalanceBar"
        ]
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeRestartConfirmation, language: .simplifiedChinese), "是否立即重新启动 BalanceBar？")
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeRestartConfirmation, language: .english), "Restart BalanceBar now?")
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeRestartConfirm, language: .simplifiedChinese), "重新启动")
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeRestartConfirm, language: .english), "Restart")
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeRestartCancel, language: .simplifiedChinese), "取消")
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeRestartCancel, language: .english), "Cancel")

        for language in allLanguages {
            let phrase = tr(.keyDashboardMenuBarPageAnimationModeRestartLink, language: language)
            let efficient = tr(
                .keyDashboardMenuBarPageAnimationModeDescriptionEfficient,
                language: language
            )
            let synchronized = tr(
                .keyDashboardMenuBarPageAnimationModeDescriptionSynchronized,
                language: language
            )
            XCTAssertEqual(phrase, expectedPhrases[language])
            XCTAssertFalse(phrase.isEmpty)
            XCTAssertTrue(
                efficient.contains(phrase),
                "restart phrase must be an exact substring of the Performance subtitle in \(language.rawValue)"
            )
            XCTAssertFalse(
                synchronized.contains(phrase),
                "Synchronized subtitle must not contain the restart link phrase in \(language.rawValue)"
            )
            XCTAssertTrue(phrase.contains("BalanceBar"))
            XCTAssertFalse(tr(.keyDashboardMenuBarPageAnimationModeRestartConfirmation, language: language).hasPrefix("⟦"))
            XCTAssertFalse(tr(.keyDashboardMenuBarPageAnimationModeRestartConfirm, language: language).hasPrefix("⟦"))
            XCTAssertFalse(tr(.keyDashboardMenuBarPageAnimationModeRestartCancel, language: language).hasPrefix("⟦"))
        }
    }

    func testAnimationFrameRateCopyUsesShortTitlesUnitsAndAboutEstimates() {
        let expectedTitles: [AppLanguage: String] = [
            .simplifiedChinese: "运行时动画帧率",
            .traditionalChineseTaiwan: "執行時動畫幀率",
            .traditionalChineseHongKong: "執行時動畫幀率",
            .english: "Animation frame rate",
            .japanese: "アニメーションのフレームレート",
            .korean: "애니메이션 프레임 속도",
            .german: "Animationsrate",
            .french: "Fréquence d’animation",
            .spanish: "Frecuencia de animación",
            .italian: "Frequenza animazione",
            .portuguese: "Taxa de animação",
            .russian: "Частота анимации"
        ]
        let cjkLanguages: Set<AppLanguage> = [
            .simplifiedChinese,
            .traditionalChineseTaiwan,
            .traditionalChineseHongKong
        ]

        for language in allLanguages {
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageAnimationFrameRate, language: language),
                expectedTitles[language]
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageAnimationFrameRateUnit, language: language),
                cjkLanguages.contains(language) ? (language == .simplifiedChinese ? "帧/秒" : "幀/秒") : "FPS"
            )
            let estimate = tr(
                .keyDashboardMenuBarPageAnimationFrameRateCPUEstimate,
                arguments: ["8"],
                language: language
            )
            XCTAssertFalse(estimate.hasPrefix("⟦"))
            XCTAssertTrue(estimate.contains("8"))
            XCTAssertTrue(estimate.contains("%"))
            XCTAssertFalse(estimate.contains("–"))
            XCTAssertTrue(
                estimate.contains("（") || estimate.contains("("),
                "CPU estimate must mark itself as approximate in \(language.rawValue)"
            )
            let range = tr(
                .keyDashboardMenuBarPageAnimationFrameRateCPUEstimateRange,
                arguments: ["8", "13"],
                language: language
            )
            XCTAssertFalse(range.hasPrefix("⟦"))
            XCTAssertTrue(range.contains("8"))
            XCTAssertTrue(range.contains("13"))
            XCTAssertTrue(range.contains("%"))
            XCTAssertTrue(range.contains("–"))
            XCTAssertTrue(
                range.contains("（") || range.contains("("),
                "CPU estimate range must mark itself as approximate in \(language.rawValue)"
            )
        }

        XCTAssertEqual(
            tr(
                .keyDashboardMenuBarPageAnimationFrameRateCPUEstimate,
                arguments: ["8"],
                language: .simplifiedChinese
            ),
            "大约占用 CPU 单核 8%（仅供参考）"
        )
        XCTAssertEqual(
            tr(
                .keyDashboardMenuBarPageAnimationFrameRateCPUEstimate,
                arguments: ["8"],
                language: .english
            ),
            "About 8% of one CPU core (estimate only)"
        )
        XCTAssertEqual(
            tr(
                .keyDashboardMenuBarPageAnimationFrameRateCPUEstimateRange,
                arguments: ["8", "13"],
                language: .simplifiedChinese
            ),
            "大约占用 CPU 单核 8%–13%（仅供参考）"
        )
        XCTAssertEqual(
            tr(
                .keyDashboardMenuBarPageAnimationFrameRateCPUEstimateRange,
                arguments: ["8", "13"],
                language: .english
            ),
            "About 8%–13% of one CPU core (estimate only)"
        )
        XCTAssertEqual(
            tr(
                .keyDashboardMenuBarPageAnimationFrameRateDescription,
                language: .simplifiedChinese
            ),
            "帧率越低越省电、占用越少；帧率越高动画越顺，但占用更高"
        )
        XCTAssertEqual(
            tr(
                .keyDashboardMenuBarPageAnimationFrameRateDescription,
                language: .english
            ),
            "Lower frame rates use less power and CPU. Higher frame rates look smoother, but use more"
        )
    }

    func testAnimationFrameRateCPUEstimateMarksPercentForEmphasisAcrossLanguages() {
        for language in allLanguages {
            let single = DashboardMenuBarPage.animationFrameRateSubtitleContent(
                mode: .efficient,
                fps: 24,
                language: language
            )
            XCTAssertEqual(
                single.emphasisGroups.count,
                1,
                "single-core estimate must bold the percent in \(language.rawValue)"
            )
            guard let singleRange = single.emphasisGroups.first else { continue }
            let singleToken = (single.text as NSString).substring(with: singleRange)
            XCTAssertTrue(
                singleToken.contains("4") && singleToken.contains("%"),
                "\(language.rawValue) single emphasis should be 4%: \(singleToken)"
            )
            XCTAssertFalse(
                single.text.hasSuffix(".") || single.text.hasSuffix("。") || single.text.hasSuffix("．")
            )

            let range = DashboardMenuBarPage.animationFrameRateSubtitleContent(
                mode: .synchronized,
                fps: 24,
                language: language
            )
            XCTAssertEqual(
                range.emphasisGroups.count,
                1,
                "range estimate must bold the percent span in \(language.rawValue)"
            )
            guard let rangeEmphasis = range.emphasisGroups.first else { continue }
            let rangeToken = (range.text as NSString).substring(with: rangeEmphasis)
            XCTAssertTrue(
                rangeToken.contains("%") && rangeToken.contains("–"),
                "\(language.rawValue) range emphasis should keep the percent span: \(rangeToken)"
            )
        }
    }

    func testTaskAnimationTitleAndSubtitleAreLocalizedAcrossAllLanguages() {
        let expected: [AppLanguage: (title: String, subtitle: String)] = [
            .simplifiedChinese: (
                "任务运行时图标动画",
                "任务运行时在菜单栏播放图标动画；若设备性能较弱，可关闭以减少资源占用"
            ),
            .traditionalChineseTaiwan: (
                "任務執行時圖示動畫",
                "任務執行時在選單列播放圖示動畫；若裝置效能較弱，可以關閉以減少資源用量"
            ),
            .traditionalChineseHongKong: (
                "任務執行時圖示動畫",
                "任務執行時在選單列播放圖示動畫；若裝置效能較弱，可以關閉以減少資源用量"
            ),
            .japanese: (
                "タスク実行時のアイコンアニメーション",
                "タスク実行中にメニューバーでアイコンをアニメーション表示します；デバイスの性能が低い場合は、オフにしてリソース使用量を減らせます"
            ),
            .english: (
                "Task icon animation while running",
                "Play the icon animation in the menu bar while a task runs; turn it off to reduce resource use on lower-performance devices"
            ),
            .korean: (
                "작업 실행 중 아이콘 애니메이션",
                "작업 실행 중 메뉴 막대에서 아이콘 애니메이션을 재생합니다; 기기 성능이 낮다면 끄면 리소스 사용량을 줄일 수 있습니다"
            ),
            .spanish: (
                "Animación del icono durante la tarea",
                "Reproduce la animación del icono en la barra de menús mientras se ejecuta una tarea; desactívala para reducir el uso de recursos en dispositivos de menor rendimiento"
            ),
            .german: (
                "Symbolanimation während der Aufgabe",
                "Gibt die Symbolanimation während einer Aufgabe in der Menüleiste wieder; auf leistungsschwächeren Geräten kann sie deaktiviert werden, um Ressourcen zu sparen"
            ),
            .french: (
                "Animation de l’icône pendant une tâche",
                "Anime l’icône dans la barre des menus pendant une tâche ; désactivez-la pour réduire l’utilisation des ressources sur les appareils moins performants"
            ),
            .portuguese: (
                "Animação do ícone durante a tarefa",
                "Reproduz a animação do ícone na barra de menus enquanto uma tarefa é executada; desative-a para reduzir a utilização de recursos em dispositivos com menor desempenho"
            ),
            .russian: (
                "Анимация значка во время выполнения задачи",
                "Воспроизводит анимацию значка в строке меню во время выполнения задачи; на устройствах с низкой производительностью её можно отключить, чтобы снизить использование ресурсов"
            ),
            .italian: (
                "Animazione dell’icona durante l’attività",
                "Riproduce l’animazione dell’icona nella barra dei menu durante un’attività; disattivala per ridurre l’uso delle risorse sui dispositivi meno potenti"
            )
        ]

        for language in allLanguages {
            let expectedCopy = expected[language]!
            XCTAssertEqual(
                tr(
                    .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunning,
                    language: language
                ),
                expectedCopy.title
            )
            XCTAssertEqual(
                tr(
                    .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunningDescription,
                    language: language
                ),
                expectedCopy.subtitle
            )
        }
    }

    func testAllTypedKeysExistInEveryBundledLanguage() throws {
        let localizableKeys = LocalizationKey.allCases.filter { $0.stringsTable == "Localizable" }
        let expectedKeys = Set(localizableKeys.map(\.rawKey))
        XCTAssertEqual(expectedKeys.count, localizableKeys.count)
        XCTAssertEqual(expectedKeys.count, 1005)
        let copyPrefix = "status.item.controller."
        for key in ["copy_link", "copy_version_number"] {
            XCTAssertTrue(expectedKeys.contains(copyPrefix + key))
        }
        for key in ["copy_release_link", "copy_pr_link", "copy_commit_link", "copy_version"] {
            XCTAssertFalse(expectedKeys.contains(copyPrefix + key))
        }
        let newLanguages: Set<AppLanguage> = [.portuguese, .russian, .italian]

        func keySequence(from text: String) -> [String] {
            text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("\""),
                      let equals = trimmed.range(of: "\" = ") else {
                    return nil
                }
                return String(trimmed.dropFirst().prefix(through: trimmed.index(before: equals.lowerBound)))
            }
        }

        let englishURL = try XCTUnwrap(
            testBundle.url(forResource: "en", withExtension: "lproj")
        ).appendingPathComponent("Localizable.strings")
        let englishData = try Data(contentsOf: englishURL)
        let englishText = try XCTUnwrap(
            String(data: englishData, encoding: .utf16) ?? String(data: englishData, encoding: .utf8)
        )
        let expectedKeySequence = keySequence(from: englishText)

        for (directory, language) in resourceDirectories {
            let resourceURL = try XCTUnwrap(
                testBundle.url(forResource: directory, withExtension: "lproj")
            ).appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: resourceURL)
            let text = try XCTUnwrap(
                String(data: data, encoding: .utf16) ?? String(data: data, encoding: .utf8)
            )
            let actualKeySequence = keySequence(from: text)
            let actualKeys = Set(actualKeySequence)
            XCTAssertEqual(actualKeys, expectedKeys, "resource keys for \(language)")
            if newLanguages.contains(language) {
                XCTAssertEqual(actualKeySequence, expectedKeySequence, "resource key order for \(language)")
            }
        }
    }

    func testStatusItemUpdateBadgeCopyIsLocalizedAcrossEverySupportedLanguage() {
        let expected: [AppLanguage: String] = [
            .simplifiedChinese: "1 项更新",
            .traditionalChineseTaiwan: "1 項更新",
            .traditionalChineseHongKong: "1 項更新",
            .english: "1 Update",
            .japanese: "1件のアップデート",
            .korean: "업데이트 1개",
            .spanish: "1 actualización",
            .german: "1 Update",
            .french: "1 mise à jour",
            .portuguese: "1 atualização",
            .russian: "1 обновление",
            .italian: "1 aggiornamento"
        ]

        for language in allLanguages {
            let value = tr(
                .keyStatusItemControllerUpdateAvailableBadge,
                language: language
            )
            XCTAssertEqual(value, expected[language], "badge copy for \(language)")
            XCTAssertTrue(value.contains("1"))
            XCTAssertFalse(value.hasPrefix("⟦"))
        }
    }

    func testLaunchAtLoginCopyIsLocalizedAcrossAllTwelveLanguages() {
        let expected: [AppLanguage: (String, String, String)] = [
            .simplifiedChinese: ("登录时打开", "登录 Mac 后自动启动 BalanceBar", "请在“系统设置”>“通用”>“登录项与扩展”中允许 BalanceBar"),
            .traditionalChineseTaiwan: ("登入時打開", "登入 Mac 後自動啟動 BalanceBar", "請在「系統設定」>「一般」>「登入項目與延伸功能」中允許 BalanceBar"),
            .traditionalChineseHongKong: ("登入時打開", "登入 Mac 後自動啟動 BalanceBar", "請在「系統設定」>「一般」>「登入項目與延伸功能」中允許 BalanceBar"),
            .japanese: ("ログイン時に開く", "Macへのログイン後にBalanceBarを自動的に起動します", "「システム設定」>「一般」>「ログイン項目と機能拡張」で BalanceBar を許可してください"),
            .english: ("Open at Login", "Automatically start BalanceBar after you log in to your Mac", "Allow BalanceBar in System Settings > General > Login Items & Extensions"),
            .korean: ("로그인 시 열기", "Mac에 로그인한 후 BalanceBar를 자동으로 실행합니다", "시스템 설정 > 일반 > 로그인 항목 및 확장 프로그램에서 BalanceBar를 허용하세요"),
            .spanish: ("Abrir al iniciar sesión", "Abre BalanceBar automáticamente después de iniciar sesión en el Mac", "Permite BalanceBar en Ajustes del Sistema > General > Ítems de inicio y extensiones"),
            .german: ("Bei der Anmeldung öffnen", "BalanceBar nach der Anmeldung am Mac automatisch starten", "Erlaube BalanceBar unter Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen"),
            .french: ("Ouvrir avec la session", "Lancer automatiquement BalanceBar après la connexion au Mac", "Autorisez BalanceBar dans Réglages Système > Général > Ouverture et extensions"),
            .portuguese: ("Abrir ao iniciar sessão", "Inicia o BalanceBar automaticamente depois de iniciar sessão no Mac", "Permita o BalanceBar em Definições do Sistema > Geral > Início de sessão e extensões"),
            .russian: ("Открывать при входе", "Автоматически запускать BalanceBar после входа на Mac", "Разрешите BalanceBar в разделе Системные настройки > Основные > Объекты входа и расширения"),
            .italian: ("Apri al login", "Avvia automaticamente BalanceBar dopo l’accesso al Mac", "Consenti BalanceBar in Impostazioni di Sistema > Generali > Elementi login ed estensioni")
        ]

        for language in resourceDirectories.values {
            guard let expectedCopy = expected[language] else {
                XCTFail("Missing expected Launch at Login copy for \(language)")
                continue
            }
            let title = tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin, language: language)
            let description = tr(
                .keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription,
                language: language
            )
            let approvalDescription = tr(
                .keyDashboardGeneralAndRefreshPagesLaunchAtLoginRequiresApproval,
                arguments: macOS27Names([.general, .loginItems], system: language, language: language),
                language: language
            )
            XCTAssertEqual(title, expectedCopy.0, "Launch at Login title for \(language)")
            XCTAssertEqual(description, expectedCopy.1, "Launch at Login description for \(language)")
            XCTAssertEqual(
                approvalDescription,
                expectedCopy.2,
                "Launch at Login approval description for \(language)"
            )
            XCTAssertFalse(title.hasPrefix("⟦"))
            XCTAssertFalse(description.hasPrefix("⟦"))
            XCTAssertFalse(approvalDescription.hasPrefix("⟦"))
        }
    }

    func testStartupCopyMatchesTheProductCopyAcrossAllTwelveLanguages() {
        let expected: [AppLanguage: (String, String, String, String, String, String)] = [
            .simplifiedChinese: ("启动", "静默启动", "启动 BalanceBar 时不打开主窗口", "随 ChatGPT 启动", "若 BalanceBar 尚未运行，会随着 ChatGPT 启动时自动启动", "请在“系统设置”>“通用”>“登录项与扩展”>“后台 App 活动”中打开 BalanceBar"),
            .traditionalChineseTaiwan: ("啟動", "靜默啟動", "啟動 BalanceBar 時不開啟主視窗", "隨 ChatGPT 啟動", "若 BalanceBar 尚未執行，會隨著 ChatGPT 啟動時自動啟動", "請在「系統設定」>「一般」>「登入項目與延伸功能」>「背景 App 活動」中開啟 BalanceBar"),
            .traditionalChineseHongKong: ("啟動", "靜默啟動", "啟動 BalanceBar 時不開啟主視窗", "隨 ChatGPT 啟動", "若 BalanceBar 尚未執行，會隨著 ChatGPT 啟動時自動啟動", "請在「系統設定」>「一般」>「登入項目與延伸功能」>「背景 App 活動」中開啟 BalanceBar"),
            .japanese: ("起動", "サイレント起動", "BalanceBarの起動時にメインウインドウを開きません", "ChatGPTと一緒に起動", "BalanceBarが実行中でなければ、ChatGPTの起動時に自動的に起動します", "システム設定 > 一般 > ログイン項目と機能拡張 > アプリのバックグラウンドでのアクティビティでBalanceBarをオンにしてください"),
            .english: ("Startup", "Launch silently", "Start BalanceBar without opening the main window", "Launch with ChatGPT", "If BalanceBar is not already running, it will launch automatically when ChatGPT starts", "Turn on BalanceBar under System Settings > General > Login Items & Extensions > Background App Activity"),
            .korean: ("시작", "조용히 실행", "BalanceBar를 실행할 때 메인 창을 열지 않습니다", "ChatGPT와 함께 실행", "BalanceBar가 실행 중이 아니면 ChatGPT가 시작될 때 자동으로 실행됩니다", "시스템 설정 > 일반 > 로그인 항목 및 확장 프로그램 > 백그라운드 앱 활동에서 BalanceBar를 켜세요"),
            .spanish: ("Inicio", "Inicio silencioso", "Inicia BalanceBar sin abrir la ventana principal", "Iniciar con ChatGPT", "Si BalanceBar aún no está en ejecución, se iniciará automáticamente cuando se abra ChatGPT", "Activa BalanceBar en Ajustes del Sistema > General > Ítems de inicio y extensiones > Actividad de apps en segundo plano"),
            .german: ("Start", "Im Hintergrund starten", "BalanceBar starten, ohne das Hauptfenster zu öffnen", "Mit ChatGPT starten", "Wenn BalanceBar noch nicht läuft, wird es beim Start von ChatGPT automatisch gestartet", "Aktiviere BalanceBar unter Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen > App-Hintergrundaktivitäten"),
            .french: ("Démarrage", "Lancement silencieux", "Lancer BalanceBar sans ouvrir la fenêtre principale", "Lancer avec ChatGPT", "Si BalanceBar n’est pas déjà en cours d’exécution, il sera automatiquement lancé au démarrage de ChatGPT", "Activez BalanceBar dans Réglages Système > Général > Ouverture et extensions > Activité des apps en arrière-plan"),
            .portuguese: ("Arranque", "Início silencioso", "Inicia o BalanceBar sem abrir a janela principal", "Iniciar com o ChatGPT", "Se o BalanceBar ainda não estiver em execução, será iniciado automaticamente quando o ChatGPT for iniciado", "Ative o BalanceBar em Definições do Sistema > Geral > Início de sessão e extensões > Atividade de aplicações em segundo plano"),
            .russian: ("Запуск", "Тихий запуск", "Запускать BalanceBar без открытия главного окна", "Запускать вместе с ChatGPT", "Если BalanceBar ещё не запущен, он автоматически запустится при запуске ChatGPT", "Включите BalanceBar в Системных настройках > Основные > Объекты входа и расширения > Активность фоновых приложений"),
            .italian: ("Avvio", "Avvio silenzioso", "Avvia BalanceBar senza aprire la finestra principale", "Avvia con ChatGPT", "Se BalanceBar non è già in esecuzione, verrà avviato automaticamente all’avvio di ChatGPT", "Attiva BalanceBar in Impostazioni di Sistema > Generali > Elementi login ed estensioni > Attività delle app in background")
        ]

        for language in resourceDirectories.values {
            guard let expectedCopy = expected[language] else {
                XCTFail("Missing Startup copy for \(language)")
                continue
            }
            let actual = [
                tr(.keyDashboardGeneralAndRefreshPagesStartup, language: language),
                tr(.keyDashboardGeneralAndRefreshPagesSilentLaunch, language: language),
                tr(.keyDashboardGeneralAndRefreshPagesSilentLaunchDescription, language: language),
                tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT, language: language),
                tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTDescription, language: language),
                tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTRequiresApproval,
                   arguments: macOS27Names([.general, .loginItems, .backgroundAppActivity], system: language, language: language),
                   language: language)
            ]
            XCTAssertEqual(actual, [expectedCopy.0, expectedCopy.1, expectedCopy.2, expectedCopy.3, expectedCopy.4, expectedCopy.5], "Startup copy for \(language)")
            XCTAssertTrue(actual.allSatisfy { !$0.hasPrefix("⟦") })
        }
    }

    func testNewLanguageResourcesRejectKnownMechanicalHybridFragments() throws {
        let newLanguages: [AppLanguage] = [.portuguese, .russian, .italian]
        let forbiddenFragments = [
            "Tibo's",
            "AbrirAI",
            "Abrir o status da OpenAI",
            "ApriAI",
            "Apri lo stato di OpenAI",
            "Вверхdates",
            "Para cimadates",
            "Sudates",
            "Открыть статус OpenAI",
            "%1$@ остаток",
            "Следит за этим провайдером",
            "Следит за текущим провайдером",
            "от -10,0 pt уже",
            "Интервал резервной проверки CC Switch",
            "Intervalo de verificação de backup",
            "Redefine em %1$@",
            "Ora del ripristino non disponibile",
            "Intervallo di verifica di riserva",
            "Dopo una ricarica, mantiene rossa",
            "Escolha se deseja verificar as versões Estável",
            "evita eventos do sistema perdidos",
            "As alterações de provedor são sincronizadas imediatamente",
            "Hora da redefinição",
            "Após uma recarga, mantém",
            "резервной проверки",
            "синхронизируются событиями",
            "больше недоступен в CC Switch",
            "versioni Stabile o Beta",
            "controllo di riserva",
            "vengono sincronizzate immediatamente dagli eventi",
            "Visualizzazione dell'ora di ripristino",
            "Ora del ripristino",
            "Attuale provider",
            "Disponibile provider",
            "Доступно провайдер",
            "Stato sincronizzazione",
            "Ora del ripristino Visualizzazione",
            "Tra 6 s",
            "Tra 12 s",
            "Tra 30 s",
            "Через 6 с",
            "Через 12 с",
            "Через 30 с",
            "Follows CC Switch automatically",
            "Too many requests",
            "Restore Defaults",
            "Quick Links",
            "Changes apply",
            "No live data",
            "received yet",
            "OpenCodex switch did",
            "database verification",
            "Contact ",
            "maintainer",
            "Every "
        ]

        for (directory, language) in resourceDirectories where newLanguages.contains(language) {
            let resourceURL = try XCTUnwrap(
                testBundle.url(forResource: directory, withExtension: "lproj")
            ).appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: resourceURL)
            let text = try XCTUnwrap(
                String(data: data, encoding: .utf16) ?? String(data: data, encoding: .utf8)
            )
            let values = Dictionary(
                uniqueKeysWithValues: text.split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.hasPrefix("\""),
                          let separator = trimmed.range(of: "\" = \""),
                          trimmed.hasSuffix("\";") else {
                        return nil
                    }
                    let keyStart = trimmed.index(after: trimmed.startIndex)
                    let keyEnd = trimmed.index(before: separator.lowerBound)
                    let valueStart = separator.upperBound
                    let valueEnd = trimmed.index(trimmed.endIndex, offsetBy: -2)
                    return (
                        String(trimmed[keyStart...keyEnd]),
                        String(trimmed[valueStart..<valueEnd])
                    )
                }
            )
            for key in LocalizationKey.allCases where key.stringsTable == "Localizable" {
                let value = try XCTUnwrap(values[key.rawKey], "missing raw value for \(language.rawValue) key \(key.rawKey)")
                for fragment in forbiddenFragments {
                    XCTAssertFalse(
                        value.localizedCaseInsensitiveContains(fragment),
                        "\(language.rawValue) key \(key.rawKey) contains suspicious fragment \(fragment): \(value)"
                    )
                }
            }
        }
    }

    func testIssue252ReviewedCopyMatchesApprovedNativeWording() {
        let store = LocalizationResourceStore(bundle: testBundle)
        let reviewedCopy: [(AppLanguage, LocalizationKey, [String], String)] = [
            (
                .portuguese,
                .keyAppPreferencesOpenaiStatus,
                [],
                "Status da OpenAI"
            ),
            (
                .portuguese,
                .keyLocalizationFollowSystem,
                [],
                "Usar o idioma do sistema"
            ),
            (
                .portuguese,
                .keySnapshotUpdatedValueFollowsCcSwitchAutomatically,
                ["19:30"],
                "Atualizado: 19:30 · Sincronização automática com o CC Switch"
            ),
            (
                .portuguese,
                .keyDashboardGeneralAndRefreshPagesCcSwitchFallbackPolling,
                [],
                "Intervalo de verificação alternativa do CC Switch"
            ),
            (
                .portuguese,
                .keyDashboardGeneralAndRefreshPagesUpdateChannelDescription,
                [],
                "Escolha se deseja verificar as versões estáveis ou beta"
            ),
            (
                .portuguese,
                .keyDashboardGeneralAndRefreshPagesFileMonitoringIsAlwaysActivePollingPreventsMissedSystemEvents,
                [],
                "O monitoramento de arquivos está sempre ativo; a verificação periódica evita a perda de eventos do sistema"
            ),
            (
                .portuguese,
                .keyDashboardGeneralAndRefreshPagesProviderChangesAreStillTriggeredImmediatelyByCcSwitchDatabaseEventsThisIntervalIsOnlyTheFallbackCheckFrequency,
                [],
                "As alterações de provedor continuam sendo detectadas imediatamente graças aos eventos do banco de dados do CC Switch; este intervalo define apenas a frequência da verificação alternativa."
            ),
            (
                .portuguese,
                .keyLunaReserveResetValue,
                ["1h30m"],
                "Redefinição em 1h30m"
            ),
            (
                .portuguese,
                .keyDashboardMenuBarPageQuotaResetDisplayTarget,
                [],
                "Horário de redefinição"
            ),
            (
                .portuguese,
                .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
                [],
                "Após uma recarga, a barra de progresso permanece vermelha enquanto o saldo estiver abaixo deste valor"
            ),
            (
                .portuguese,
                .keyLunaReserveResetUnavailable,
                [],
                "Horário de redefinição indisponível"
            ),
            (
                .portuguese,
                .keyDashboardProviderPagesFollowingThisProvider,
                [],
                "Sincronização automática com este provedor"
            ),
            (
                .portuguese,
                .keyDashboardProviderPagesFollowingCurrentProvider,
                [],
                "Sincronização automática com o provedor atual"
            ),
            (
                .russian,
                .keyAppPreferencesOpenaiStatus,
                [],
                "Статус OpenAI"
            ),
            (
                .russian,
                .keyLocalizationFollowSystem,
                [],
                "Использовать язык системы"
            ),
            (
                .russian,
                .keySnapshotUpdatedValueFollowsCcSwitchAutomatically,
                ["19:30"],
                "Обновлено: 19:30 · Автоматическая синхронизация с CC Switch"
            ),
            (
                .russian,
                .keyDashboardGeneralAndRefreshPagesCcSwitchFallbackPolling,
                [],
                "Интервал альтернативной проверки CC Switch"
            ),
            (
                .russian,
                .keyDashboardGeneralAndRefreshPagesProviderChangesAreStillTriggeredImmediatelyByCcSwitchDatabaseEventsThisIntervalIsOnlyTheFallbackCheckFrequency,
                [],
                "Изменения провайдера по-прежнему обнаруживаются сразу благодаря событиям базы данных CC Switch; этот интервал задаёт только частоту альтернативной проверки."
            ),
            (
                .russian,
                .keySnapshotValueRemainingValueValue,
                ["OpenAI", "87", "7-Day Quota"],
                "OpenAI: осталось 87% (7-Day Quota)"
            ),
            (
                .russian,
                .keyDashboardMenuBarPageAdjustsMenuBarWidthFrom100PtNarrowTo100PtWideDefault0Pt,
                [],
                "Настройка расстояния до других значков строки меню: от уменьшения на 10,0 pt до увеличения на 10,0 pt; по умолчанию — 0 pt"
            ),
            (
                .russian,
                .keyDashboardProviderPagesFollowingThisProvider,
                [],
                "Автоматическая синхронизация с этим провайдером"
            ),
            (
                .russian,
                .keyDashboardProviderPagesFollowingCurrentProvider,
                [],
                "Автоматическая синхронизация с текущим провайдером"
            ),
            (
                .russian,
                .keyDashboardProviderPagesThisProviderDisappearedFromCcSwitch,
                [],
                "Этот провайдер больше не отображается в CC Switch"
            ),
            (
                .italian,
                .keyAppPreferencesOpenaiStatus,
                [],
                "Stato di OpenAI"
            ),
            (
                .italian,
                .keyLocalizationFollowSystem,
                [],
                "Usa la lingua di sistema"
            ),
            (
                .italian,
                .keySnapshotUpdatedValueFollowsCcSwitchAutomatically,
                ["19:30"],
                "Aggiornato: 19:30 · Sincronizzazione automatica con CC Switch"
            ),
            (
                .italian,
                .keyDashboardProviderPagesFollowingThisProvider,
                [],
                "Sincronizzazione automatica con questo provider"
            ),
            (
                .italian,
                .keyDashboardProviderPagesFollowingCurrentProvider,
                [],
                "Sincronizzazione automatica con il provider corrente"
            ),
            (
                .italian,
                .keyDashboardGeneralAndRefreshPagesCcSwitchFallbackPolling,
                [],
                "Intervallo di verifica alternativa di CC Switch"
            ),
            (
                .italian,
                .keyDashboardGeneralAndRefreshPagesUpdateChannelDescription,
                [],
                "Scegli se verificare le versioni stabili o beta"
            ),
            (
                .italian,
                .keyDashboardGeneralAndRefreshPagesProviderChangesAreStillTriggeredImmediatelyByCcSwitchDatabaseEventsThisIntervalIsOnlyTheFallbackCheckFrequency,
                [],
                "Le modifiche al provider vengono rilevate immediatamente grazie agli eventi del database di CC Switch; questo intervallo determina solo la frequenza del controllo alternativo."
            ),
            (
                .italian,
                .keyDashboardMenuBarPageQuotaResetDisplayMode,
                [],
                "Visualizzazione dell'orario di ripristino"
            ),
            (
                .italian,
                .keyDashboardMenuBarPageQuotaResetDisplayTarget,
                [],
                "Orario di ripristino"
            ),
            (
                .italian,
                .keyDashboardMenuBarPageLunaReserveResetTime,
                ["Riserva Luna"],
                "Orario di ripristino di Riserva Luna"
            ),
            (
                .italian,
                .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
                [],
                "Dopo una ricarica, la barra di avanzamento rimane rossa finché il saldo resta inferiore a questo importo"
            ),
            (
                .italian,
                .keyLunaReserveResetUnavailable,
                [],
                "Orario di ripristino non disponibile"
            )
        ]

        for (language, key, arguments, expected) in reviewedCopy {
            XCTAssertEqual(
                store.localized(key: key, language: language, arguments: arguments),
                expected,
                "reviewed copy for \(language.rawValue) key \(key.rawKey)"
            )
        }
    }

    func testIssue254ConfirmedCopyKeepsProviderSwitchSyncBalanceAndValueSemantics() {
        let store = LocalizationResourceStore(bundle: testBundle)

        func assertTranslation(
            _ language: AppLanguage,
            _ key: LocalizationKey,
            arguments: [String] = [],
            equals expected: String
        ) {
            XCTAssertEqual(
                store.localized(key: key, language: language, arguments: arguments),
                expected,
                "Issue #254 copy for \(language.rawValue) key \(key.rawKey)"
            )
        }

        let switchPromptKeys: [LocalizationKey] = [
            .keyDashboardProviderPagesSelectThisProviderToDisplayDetailedResetInformation,
            .keyDashboardProviderPagesSelectThisProviderToDisplayDetailedResetInformation2
        ]
        let switchPrompts: [(AppLanguage, String)] = [
            (.english, "Switch to this provider to view detailed quota reset times"),
            (.japanese, "このプロバイダーに切り替えると、クォータのリセット時刻を詳しく確認できます"),
            (.korean, "이 서비스 제공자로 전환하면 할당량 재설정 시간을 자세히 볼 수 있습니다"),
            (.spanish, "Cambia a este proveedor para consultar en detalle los tiempos de restablecimiento de la cuota"),
            (.french, "Basculez vers ce fournisseur pour consulter les heures de réinitialisation détaillées du quota"),
            (.german, "Zu diesem Anbieter wechseln, um detaillierte Kontingent-Rücksetzzeiten anzuzeigen")
        ]
        for (language, expected) in switchPrompts {
            for key in switchPromptKeys {
                assertTranslation(language, key, equals: expected)
            }
        }

        let syncCopy: [(AppLanguage, String, String, String)] = [
            (.english, "Automatically syncing with this provider", "Automatically syncing with the current provider", "Updated: 19:30 · Automatically syncing with CC Switch"),
            (.japanese, "このサービスプロバイダーと自動同期中", "現在のサービスプロバイダーと自動同期中", "更新：19:30 · CC Switch と自動同期中"),
            (.korean, "이 서비스 제공자와 자동으로 동기화 중", "현재 서비스 제공자와 자동으로 동기화 중", "업데이트: 19:30 · CC Switch와 자동으로 동기화 중"),
            (.spanish, "Sincronización automática con este proveedor", "Sincronización automática con el proveedor actual", "Actualizado: 19:30 · Sincronización automática con CC Switch"),
            (.french, "Synchronisation automatique avec ce fournisseur", "Synchronisation automatique avec le fournisseur actuel", "Mis à jour : 19:30 · Synchronisation automatique avec CC Switch"),
            (.german, "Automatische Synchronisierung mit diesem Anbieter", "Automatische Synchronisierung mit dem aktuellen Anbieter", "Aktualisiert: 19:30 · Automatische Synchronisierung mit CC Switch")
        ]
        for (language, thisProvider, currentProvider, snapshot) in syncCopy {
            assertTranslation(language, .keyDashboardProviderPagesFollowingThisProvider, equals: thisProvider)
            assertTranslation(language, .keyDashboardProviderPagesFollowingCurrentProvider, equals: currentProvider)
            assertTranslation(
                language,
                .keySnapshotUpdatedValueFollowsCcSwitchAutomatically,
                arguments: ["19:30"],
                equals: snapshot
            )
        }

        assertTranslation(.japanese, .keySnapshotRemainingBalance, equals: "残りの残高")

        assertTranslation(.korean, .keyDashboardProviderPagesThisProviderIsNoLongerAvailable, equals: "이 서비스 제공자는 더 이상 사용할 수 없습니다")
        assertTranslation(.korean, .keyDashboardProviderPagesThisProviderDisappearedFromCcSwitch, equals: "이 서비스 제공자는 더 이상 CC Switch에 없습니다")
        assertTranslation(
            .korean,
            .keyDashboardProviderPagesCurrentBalanceSyncStatusAndCodexProvider,
            equals: "현재 잔액, 동기화 상태 및 Codex 서비스 제공자 표시"
        )
        assertTranslation(.korean, .keyLunaReserveStatusLoading, equals: "불러오는 중…")

        let valuePositionCopy: [(AppLanguage, String, String)] = [
            (.spanish, "Posición vertical del valor", "Ajusta con precisión la posición vertical del valor"),
            (.french, "Position verticale de la valeur", "Ajuste précisément la position verticale de la valeur"),
            (.german, "Vertikale Position des Werts", "Vertikale Position des Werts fein einstellen")
        ]
        for (language, title, subtitle) in valuePositionCopy {
            assertTranslation(language, .keyDashboardMenuBarPageAmountOffset, equals: title)
            assertTranslation(
                language,
                .keyDashboardMenuBarAmountVerticalPositionDetail,
                equals: subtitle
            )
        }

        assertTranslation(
            .spanish,
            .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
            equals: "Después de una recarga, la barra de progreso permanece roja mientras el saldo sea inferior a este valor."
        )
        assertTranslation(
            .french,
            .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
            equals: "Après une recharge, la barre de progression reste rouge tant que le solde est inférieur à cette valeur."
        )
        assertTranslation(
            .german,
            .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
            equals: "Nach einer Aufladung bleibt der Fortschrittsbalken rot, solange das Guthaben unter diesem Wert liegt."
        )
        assertTranslation(.german, .keyLocalizationFollowSystem, equals: "Systemsprache verwenden")
        assertTranslation(.german, .keyDashboardMenuBarPageIconDisplayMode, equals: "Anzeige der Menüleiste")
    }

    func testIssue254KoreanVisibleProviderTerminologyUsesServiceProvider() {
        let store = LocalizationResourceStore(bundle: testBundle)
        let expectations: [(key: LocalizationKey, arguments: [String], expected: String)] = [
            (
                .keyAppTheCurrentCcSwitchValueProviderWasNotFound,
                ["Codex"],
                "현재 CC Switch Codex 서비스 제공자를 찾을 수 없습니다. CC Switch에서 서비스 제공자를 선택하세요"
            ),
            (.keySnapshotLoadingTheCurrentProvider, [], "현재 서비스 제공자를 불러오는 중…"),
            (.keyCCSwitchRepositoryProviderDoesNotExist, [], "서비스 제공자가 존재하지 않습니다"),
            (
                .keyCCSwitchRepositoryTheProviderSClaudeConfigurationIsIncomplete,
                [],
                "서비스 제공자의 Claude 구성이 완전하지 않습니다"
            ),
            (
                .keyCCSwitchRepositoryTheProviderSCodexConfigurationIsIncomplete,
                [],
                "서비스 제공자의 Codex 구성이 완전하지 않습니다"
            ),
            (.keyCCSwitchRepositoryUnableToSelectTheProvider, [], "서비스 제공자를 선택할 수 없습니다"),
            (.keyCCSwitchRepositoryUnableToSaveTheProviderSwitch, [], "서비스 제공자 전환을 저장할 수 없습니다"),
            (
                .keyDashboardGeneralAndRefreshPagesCurrentProviderValue,
                ["Codex"],
                "현재 서비스 제공자: Codex"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesRequestsTheCurrentProviderSBalanceWhileAnAgentIsRunning,
                [],
                "작업 실행 중 선택한 빈도로 선택한 서비스 제공자의 잔액을 새로 고칩니다"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesReloadTheCurrentProviderNow,
                [],
                "현재 서비스 제공자 데이터를 지금 새로 고침"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesProviderChangesAreStillTriggeredImmediatelyByCcSwitchDatabaseEventsThisIntervalIsOnlyTheFallbackCheckFrequency,
                [],
                "서비스 제공자 변경은 보통 즉시 동기화됩니다; 변경 알림을 받지 못하면 이 빈도로 다시 확인합니다."
            ),
            (
                .keyDashboardMenuPageShowTheCcSwitchProviderSubmenu,
                [],
                "메뉴에 CC Switch 서비스 제공자 빠른 전환 표시"
            ),
            (.keyStatusItemControllerNoCodexProviderFound, [], "Codex 서비스 제공자를 찾을 수 없음")
        ]

        for expectation in expectations {
            XCTAssertEqual(
                store.localized(
                    key: expectation.key,
                    language: .korean,
                    arguments: expectation.arguments
                ),
                expectation.expected,
                "Korean visible Provider terminology for \(expectation.key.rawKey)"
            )
        }
    }

    func testIssue254TraditionalChineseCopyKeepsBalanceProviderAndSyncSemantics() {
        let store = LocalizationResourceStore(bundle: testBundle)
        let languages: [AppLanguage] = [.traditionalChineseTaiwan, .traditionalChineseHongKong]
        let expectations: [(key: LocalizationKey, arguments: [String], expected: String)] = [
            (.keySnapshotBalanceStatus, [], "餘額狀態"),
            (.keySnapshotRemainingBalance, [], "剩餘餘額"),
            (
                .keySnapshotUpdatedValueFollowsCcSwitchAutomatically,
                ["19:30"],
                "更新：19:30 · 與 CC Switch 自動同步"
            ),
            (
                .keyDashboardProviderPagesFollowingThisProvider,
                [],
                "正在與此服務商自動同步"
            ),
            (
                .keyDashboardProviderPagesFollowingCurrentProvider,
                [],
                "正在與目前服務商自動同步"
            )
        ]

        for language in languages {
            for expectation in expectations {
                XCTAssertEqual(
                    store.localized(
                        key: expectation.key,
                        language: language,
                        arguments: expectation.arguments
                    ),
                    expectation.expected,
                    "Traditional Chinese semantic copy for \(language.rawValue) key \(expectation.key.rawKey)"
                )
            }
        }
    }

    func testOpenCodexUserFacingCopyIsAbsentAcrossAllTwelveLanguages() throws {
        let removedRawKeys = [
            "status.item.controller.opencodex_featured_models_are_not_available_yet",
            "status.item.controller.no_opencodex_featured_models_are_configured",
            "status.item.controller.opencodex_chosen_models_are_not_available_yet",
            "status.item.controller.no_opencodex_chosen_models_are_configured",
            "dashboard.menu.page.open_opencodex",
            "dashboard.advanced.page.opencodex"
        ]
        XCTAssertFalse(LocalizationKey.allCases.contains { removedRawKeys.contains($0.rawKey) })

        for (directory, language) in resourceDirectories {
            let resourceURL = try XCTUnwrap(
                testBundle.url(forResource: directory, withExtension: "lproj")
            ).appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: resourceURL)
            let raw = try XCTUnwrap(
                String(data: data, encoding: .utf16) ?? String(data: data, encoding: .utf8)
            )

            for rawKey in removedRawKeys {
                XCTAssertFalse(
                    raw.contains("\"\(rawKey)\" ="),
                    "OpenCodex localization key remains in \(directory) (\(language))"
                )
            }
            XCTAssertFalse(
                raw.localizedCaseInsensitiveContains("OpenCodex"),
                "OpenCodex copy remains in \(directory) (\(language))"
            )
        }
    }

    func testParameterizedContractsHoldAcrossAllTwelveLanguages() {
        let store = LocalizationResourceStore(bundle: testBundle)
        let languages: [AppLanguage] = [
            .simplifiedChinese, .traditionalChineseTaiwan, .traditionalChineseHongKong,
            .english, .japanese, .korean, .spanish, .portuguese, .french, .german,
            .russian, .italian
        ]
        let parameterizedCases: [(LocalizationKey, [String])] = [
            (.keyDashboardSearchNoResultsFor, ["ssss"]),
            (.keySnapshotValueValue, ["OpenAI", "87%"]),
            (.keySnapshotLastRefreshedValue, ["19:30"]),
            (.keySnapshotValueRemainingValueValue, ["OpenAI", "87", "7-Day Quota"]),
            (.keyDashboardGeneralAndRefreshPagesNewVersionAvailableValueValue, ["1.0", "1.1"]),
            (.keyDashboardGeneralAndRefreshPagesDownloadingValue, ["12.5"]),
            (.keyProviderRefreshCoordinatorOfficialValueValue, ["OpenAI", "network error"]),
            (.keyLunaReserveRemainingValue, ["45"]),
            (.keyLunaReserveResetValue, ["1h30m"])
        ]

        for language in languages {
            for (key, arguments) in parameterizedCases {
                let rendered = store.localized(key: key, language: language, arguments: arguments)
                XCTAssertFalse(rendered.hasPrefix("⟦"), "missing localized format for \(key) in \(language)")
                for argument in arguments {
                    XCTAssertTrue(rendered.contains(argument), "missing argument \(argument) for \(key) in \(language)")
                }
                for index in 1...arguments.count {
                    XCTAssertFalse(
                        rendered.contains("%\(index)$@"),
                        "unrendered placeholder %\(index)$@ for \(key) in \(language)"
                    )
                }
            }
        }
    }

    func testAllTwelveResourcesPreserveFormatAndSemanticMarkerContracts() throws {
        func loadRawValues(directory: String) throws -> [String: String] {
            let resourceURL = try XCTUnwrap(
                testBundle.url(forResource: directory, withExtension: "lproj")
            ).appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: resourceURL)
            let text = try XCTUnwrap(
                String(data: data, encoding: .utf16) ?? String(data: data, encoding: .utf8)
            )
            return Dictionary(
                uniqueKeysWithValues: text.split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.hasPrefix("\""),
                          let separator = trimmed.range(of: "\" = \""),
                          trimmed.hasSuffix("\";") else {
                        return nil
                    }
                    let keyStart = trimmed.index(after: trimmed.startIndex)
                    let keyEnd = trimmed.index(before: separator.lowerBound)
                    let valueStart = separator.upperBound
                    let valueEnd = trimmed.index(trimmed.endIndex, offsetBy: -2)
                    return (
                        String(trimmed[keyStart...keyEnd]),
                        String(trimmed[valueStart..<valueEnd])
                    )
                }
            )
        }

        let englishValues = try loadRawValues(directory: "en")
        let placeholderRegex = try NSRegularExpression(pattern: "%[0-9]+\\$@")
        let formattingMarkers = [
            "%%",
            "\\n",
            LocalizationSemanticMarker.lineBreakBeforeSemantic,
            LocalizationSemanticMarker.semanticStart,
            LocalizationSemanticMarker.semanticEnd,
            LocalizationSemanticMarker.atomicStart,
            LocalizationSemanticMarker.atomicEnd
        ]
        let newLanguages: Set<AppLanguage> = [.portuguese, .russian, .italian]

        func placeholderTokens(in value: String) -> [String] {
            let nsValue = value as NSString
            return placeholderRegex.matches(
                in: value,
                range: NSRange(location: 0, length: nsValue.length)
            ).map { nsValue.substring(with: $0.range) }.sorted()
        }

        func markerCount(_ marker: String, in value: String) -> Int {
            value.components(separatedBy: marker).count - 1
        }

        for (directory, language) in resourceDirectories {
            let values = try loadRawValues(directory: directory)
            for key in LocalizationKey.allCases where key.stringsTable == "Localizable" {
                let english = try XCTUnwrap(englishValues[key.rawKey])
                let localized = try XCTUnwrap(values[key.rawKey])
                XCTAssertEqual(
                    placeholderTokens(in: localized),
                    placeholderTokens(in: english),
                    "placeholder contract for \(key.rawKey) in \(language)"
                )
                for marker in formattingMarkers {
                    if marker == "%%" && !newLanguages.contains(language) {
                        continue
                    }
                    XCTAssertEqual(
                        markerCount(marker, in: localized),
                        markerCount(marker, in: english),
                        "format/semantic marker \(marker) for \(key.rawKey) in \(language)"
                    )
                }
            }
        }
    }

    func testNewLanguageBundlesLoadExplicitlyWithoutEnglishFallback() throws {
        let store = LocalizationResourceStore(bundle: testBundle)
        let expectations: [(AppLanguage, String, String)] = [
            (.traditionalChineseTaiwan, "zh-Hant-TW", "關於 BalanceBar"),
            (.traditionalChineseHongKong, "zh-Hant-HK", "關於 BalanceBar"),
            (.korean, "ko", "BalanceBar 정보"),
            (.spanish, "es", "Acerca de BalanceBar"),
            (.german, "de", "Über BalanceBar"),
            (.french, "fr", "À propos de BalanceBar")
        ]

        for (language, directory, aboutTitle) in expectations {
            XCTAssertNotNil(
                testBundle.url(forResource: directory, withExtension: "lproj"),
                "test bundle must package \(directory).lproj"
            )
            XCTAssertEqual(
                store.localized(key: .keyAppAboutBalancebar, language: language),
                aboutTitle,
                "explicit resource bundle lookup for \(language)"
            )
            XCTAssertFalse(
                store.localized(key: .keyAppAboutBalancebar, language: language).contains("⟦"),
                "new-language lookup must not expose an internal key"
            )
        }
    }

    func testNewLanguageMissingKeyFallsBackToEnglishAndMissingEnglishIsDiagnosable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BalanceBar-I181-Localization-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("en.lproj"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("ko.lproj"),
            withIntermediateDirectories: true
        )
        try "\"app.about_balancebar\" = \"English fallback\";\n".write(
            to: root.appendingPathComponent("en.lproj/Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )
        try "\"localization.follow_system\" = \"시스템 언어 사용\";\n".write(
            to: root.appendingPathComponent("ko.lproj/Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )

        let store = LocalizationResourceStore(resourceRoot: root)
        XCTAssertEqual(
            store.localized(key: .keyAppAboutBalancebar, language: .korean),
            "English fallback"
        )
        XCTAssertEqual(
            store.localized(key: .keyLocalizationFollowSystem, language: .korean),
            "시스템 언어 사용"
        )
        XCTAssertEqual(
            store.localized(key: .keyAppHideBalancebar, language: .korean),
            "⟦app.hide_balancebar⟧"
        )
        XCTAssertTrue(
            store.localized(key: .keyAppHideBalancebar, language: .korean).contains("app.hide_balancebar"),
            "missing English resources remain diagnosable"
        )
    }

    func testRegionalTraditionalChineseResourcesStayDistinctAndDoNotCrossFallback() throws {
        let store = LocalizationResourceStore(bundle: testBundle)
        XCTAssertEqual(
            store.localized(key: .keyLocalizationQuota, language: .traditionalChineseTaiwan),
            "額度"
        )
        XCTAssertEqual(
            store.localized(key: .keyLocalizationQuota, language: .traditionalChineseHongKong),
            "配額"
        )
        XCTAssertNotEqual(
            store.localized(key: .keyLocalizationQuota, language: .traditionalChineseTaiwan),
            store.localized(key: .keyLocalizationQuota, language: .traditionalChineseHongKong)
        )

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BalanceBar-I184-Regional-Fallback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in ["en.lproj", "zh-Hant.lproj"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(directory),
                withIntermediateDirectories: true
            )
        }
        try "\"app.about_balancebar\" = \"Legacy Taiwan resource\";\n".write(
            to: root.appendingPathComponent("zh-Hant.lproj/Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )
        try "\"app.about_balancebar\" = \"English fallback\";\n".write(
            to: root.appendingPathComponent("en.lproj/Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )

        let legacyStore = LocalizationResourceStore(resourceRoot: root)
        XCTAssertEqual(
            legacyStore.localized(key: .keyAppAboutBalancebar, language: .traditionalChineseTaiwan),
            "Legacy Taiwan resource"
        )
        XCTAssertEqual(
            legacyStore.localized(key: .keyAppAboutBalancebar, language: .traditionalChineseHongKong),
            "English fallback",
            "Hong Kong must not silently reuse a generic Taiwan resource"
        )
    }

    func testRefreshTerminologyUsesUnifiedTraditionalChineseValues() throws {
        let store = LocalizationResourceStore(bundle: testBundle)
        let expectations: [
            (key: LocalizationKey, surface: String, traditionalChineseTaiwan: String, traditionalChineseHongKong: String, simplifiedChinese: String, english: String, japanese: String)
        ] = [
            (
                .keySnapshotLastRefreshedValue,
                "Snapshot status summary",
                "最後刷新：10:00",
                "最後刷新：10:00",
                "上次刷新：10:00",
                "Last refreshed: 10:00",
                "最終更新：10:00"
            ),
            (
                .keySnapshotWaitingToRefresh,
                "Snapshot status summary",
                "等待刷新",
                "等待刷新",
                "等待刷新",
                "Waiting to Refresh",
                "更新待ち"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesRefreshNow,
                "Refresh settings button",
                "立即刷新",
                "立即刷新",
                "立即刷新",
                "Refresh Now",
                "今すぐ更新"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesRefresh,
                "Refresh settings title",
                "刷新",
                "刷新",
                "刷新",
                "Refresh",
                "更新"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesReloadTheCurrentProviderNow,
                "Refresh settings description",
                "立即刷新目前服務商資料",
                "立即刷新目前服務商資料",
                "立即刷新当前服务商数据",
                "Refresh the current provider's data now",
                "現在のプロバイダーのデータを今すぐ更新"
            ),
            (
                .keyDashboardGeneralAndRefreshPagesRefreshSettings,
                "Refresh settings title",
                "刷新設定",
                "刷新設定",
                "刷新设置",
                "Refresh Settings",
                "更新設定"
            ),
            (
                .keyDashboardMenuPageKeepOpenAfterRefresh,
                "Menu settings title",
                "刷新後保持選單開啟",
                "刷新後保持選單開啟",
                "刷新后保持菜单打开",
                "Keep the menu open after refresh",
                "更新後もメニューを開いたままにする"
            ),
            (
                .keyDashboardMenuPageReopenTheMenuAfterRefreshNow,
                "Menu settings description",
                "按一下「立即刷新」後自動重新開啟選單",
                "按一下「立即刷新」後自動重新開啟選單",
                "点击“立即刷新”后自动重新打开菜单",
                "Reopen the menu after clicking “Refresh Now”",
                "「今すぐ更新」をクリックした後、メニューを自動的に再度開く"
            ),
            (
                .keyDashboardProviderPagesRefreshNow,
                "Provider detail and quick-switch button",
                "立即刷新",
                "立即刷新",
                "立即刷新",
                "Refresh Now",
                "今すぐ更新"
            ),
            (
                .keyStatusItemControllerRefreshNow,
                "Menu bar refresh button",
                "立即刷新",
                "立即刷新",
                "立即刷新",
                "Refresh Now",
                "今すぐ更新"
            )
        ]

        for expectation in expectations {
            let arguments = expectation.key == .keySnapshotLastRefreshedValue ? ["10:00"] : []
            let values = [
                (AppLanguage.traditionalChineseTaiwan, expectation.traditionalChineseTaiwan),
                (AppLanguage.traditionalChineseHongKong, expectation.traditionalChineseHongKong),
                (AppLanguage.simplifiedChinese, expectation.simplifiedChinese),
                (AppLanguage.english, expectation.english),
                (AppLanguage.japanese, expectation.japanese)
            ]
            for (language, expected) in values {
                XCTAssertEqual(
                    store.localized(key: expectation.key, language: language, arguments: arguments),
                    expected,
                    "unexpected \(expectation.surface) value for \(expectation.key.rawKey) in \(language)"
                )
            }
            XCTAssertFalse(
                expectation.traditionalChineseTaiwan.contains("重新整理") || expectation.traditionalChineseHongKong.contains("重新整理"),
                "confirmed Traditional Chinese values still contain the unconfirmed term for \(expectation.key.rawKey)"
            )
        }

        for directory in ["zh-Hant-TW", "zh-Hant-HK"] {
            let resourceURL = try XCTUnwrap(
                testBundle.url(forResource: directory, withExtension: "lproj")
            ).appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: resourceURL)
            let resource = try XCTUnwrap(
                String(data: data, encoding: .utf16) ?? String(data: data, encoding: .utf8)
            )
            XCTAssertFalse(
                resource.contains("重新整理"),
                "the \(directory) resource must not retain the unconfirmed refresh term"
            )
        }
    }

    func testStatusLinkSettingsUseViewStatusTerminologyAcrossLanguages() {
        let expected: [AppLanguage: (title: String, subtitle: String)] = [
            .simplifiedChinese: ("查看状态", "自定义“查看状态”链接"),
            .traditionalChineseTaiwan: ("檢視狀態", "自訂「檢視狀態」連結"),
            .traditionalChineseHongKong: ("檢視狀態", "自訂「檢視狀態」連結"),
            .japanese: ("ステータスを表示", "「ステータスを表示」リンクをカスタマイズ"),
            .english: ("View Status", "Customize “View Status” links"),
            .korean: ("상태 보기", "‘상태 보기’ 링크 사용자 지정"),
            .spanish: ("Ver estado", "Personalizar los enlaces de «Ver estado»"),
            .german: ("Status anzeigen", "Links für „Status anzeigen“ anpassen"),
            .french: ("Voir l’état", "Personnaliser les liens « Voir l’état »"),
            .portuguese: ("Ver status", "Personalizar links de “Ver status”"),
            .russian: ("Просмотреть статус", "Настроить ссылки «Просмотреть статус»"),
            .italian: ("Visualizza stato", "Personalizza i link «Visualizza stato»")
        ]

        for language in allLanguages {
            XCTAssertEqual(
                tr(.keyDashboardMenuPageViewStatus, language: language),
                expected[language]?.title,
                "status-link title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuPageShowCustomizableServiceStatusLinks, language: language),
                expected[language]?.subtitle,
                "status-link subtitle for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuPageShowCustomizableServiceStatusLinks2, language: language),
                expected[language]?.subtitle,
                "status-link auxiliary subtitle for \(language)"
            )
        }
    }

    func testDashboardTaskOrientedSectionTitlesAreLocalizedAcrossAllLanguages() {
        let expected: [AppLanguage: (quotaAndReset: String, iconAndTaskStatus: String, layout: String, behavior: String, menuBehavior: String, statusLinks: String, iconDisplayMode: String)] = [
            .simplifiedChinese: ("额度与重置", "图标与动画", "布局", "行为", "菜单行为", "状态链接", "菜单栏显示"),
            .traditionalChineseTaiwan: ("配額與重設", "圖示與動畫", "版面", "行為", "選單行為", "狀態連結", "選單列顯示"),
            .traditionalChineseHongKong: ("配額與重設", "圖示與動畫", "版面", "行為", "選單行為", "狀態連結", "選單列顯示"),
            .japanese: ("クォータとリセット", "アイコンとアニメーション", "レイアウト", "動作", "メニューの動作", "ステータスリンク", "メニューバーの表示"),
            .english: ("Quota & Reset", "Icon & Animation", "Layout", "Behavior", "Menu Behavior", "Status Links", "Menu bar display"),
            .korean: ("할당량 및 재설정", "아이콘 및 애니메이션", "레이아웃", "동작", "메뉴 동작", "상태 링크", "메뉴 막대 표시"),
            .spanish: ("Cuota y reinicio", "Icono y animación", "Diseño", "Comportamiento", "Comportamiento del menú", "Enlaces de estado", "Visualización de la barra de menús"),
            .german: ("Kontingent und Zurücksetzung", "Symbol und Animation", "Layout", "Verhalten", "Menüverhalten", "Statuslinks", "Anzeige der Menüleiste"),
            .french: ("Quota et réinitialisation", "Icône et animation", "Disposition", "Comportement", "Comportement du menu", "Liens d’état", "Affichage de la barre des menus"),
            .portuguese: ("Cota e redefinição", "Ícone e animação", "Layout", "Comportamento", "Comportamento do menu", "Links de status", "Exibição da barra de menus"),
            .russian: ("Квота и сброс", "Значок и анимация", "Макет", "Поведение", "Поведение меню", "Ссылки статуса", "Отображение в строке меню"),
            .italian: ("Quota e ripristino", "Icona e animazione", "Disposizione", "Comportamento", "Comportamento del menu", "Collegamenti di stato", "Visualizzazione della barra dei menu")
        ]

        for language in allLanguages {
            let values = expected[language]
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageQuotaAndReset, language: language),
                values?.quotaAndReset,
                "quota/reset section title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageIconAndTaskStatus, language: language),
                values?.iconAndTaskStatus,
                "icon/task section title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageLayout, language: language),
                values?.layout,
                "layout section title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageBehavior, language: language),
                values?.behavior,
                "behavior section title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuPageMenuBehavior, language: language),
                values?.menuBehavior,
                "menu behavior section title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuPageStatusLinks, language: language),
                values?.statusLinks,
                "status links section title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageIconDisplayMode, language: language),
                values?.iconDisplayMode,
                "icon display title for \(language)"
            )
        }
    }

    func testMenuBarRightClickActionCopyIsLocalizedAcrossAllLanguages() {
        let expected: [AppLanguage: (title: String, subtitle: String, matchLeftClick: String, openMainWindow: String, openAgent: String, openCCSwitch: String)] = [
            .simplifiedChinese: (
                "右键点击",
                "选择右键点击菜单栏图标时执行的操作",
                "同左键",
                "打开主窗口",
                "打开 Agent",
                "打开 CC Switch"
            ),
            .traditionalChineseTaiwan: (
                "右鍵點擊",
                "選擇右鍵點擊選單列圖示時執行的操作",
                "同左鍵",
                "開啟主視窗",
                "開啟 Agent",
                "開啟 CC Switch"
            ),
            .traditionalChineseHongKong: (
                "右鍵點擊",
                "選擇右鍵點擊選單列圖示時執行的操作",
                "同左鍵",
                "開啟主視窗",
                "開啟 Agent",
                "開啟 CC Switch"
            ),
            .japanese: (
                "右クリック",
                "メニューバーのアイコンを右クリックしたときの動作を選択",
                "左クリックと同じ",
                "メインウインドウを開く",
                "Agent を開く",
                "CC Switch を開く"
            ),
            .english: (
                "Right-click",
                "Choose what happens when you right-click the menu bar icon",
                "Same as Left-Click",
                "Open Main Window",
                "Open Agent",
                "Open CC Switch"
            ),
            .korean: (
                "오른쪽 클릭",
                "메뉴 막대 아이콘을 오른쪽 클릭했을 때 수행할 동작을 선택",
                "왼쪽 클릭과 동일",
                "주 윈도우 열기",
                "Agent 열기",
                "CC Switch 열기"
            ),
            .spanish: (
                "Clic derecho",
                "Elige qué ocurre al hacer clic derecho en el icono de la barra de menús",
                "Igual que el clic izquierdo",
                "Abrir ventana principal",
                "Abrir Agent",
                "Abrir CC Switch"
            ),
            .german: (
                "Rechtsklick",
                "Wählen Sie, was beim Rechtsklick auf das Menüleistensymbol geschehen soll",
                "Wie Linksklick",
                "Hauptfenster öffnen",
                "Agent öffnen",
                "CC Switch öffnen"
            ),
            .french: (
                "Clic droit",
                "Choisissez l’action effectuée lors d’un clic droit sur l’icône de la barre des menus",
                "Identique au clic gauche",
                "Ouvrir la fenêtre principale",
                "Ouvrir Agent",
                "Ouvrir CC Switch"
            ),
            .portuguese: (
                "Clique com o botão direito",
                "Escolha o que acontece ao clicar com o botão direito no ícone da barra de menus",
                "Igual ao clique esquerdo",
                "Abrir janela principal",
                "Abrir o Agent",
                "Abrir o CC Switch"
            ),
            .russian: (
                "Щелчок правой кнопкой",
                "Выберите действие при щелчке правой кнопкой по значку в строке меню",
                "Как левая кнопка",
                "Открыть главное окно",
                "Открыть Agent",
                "Открыть CC Switch"
            ),
            .italian: (
                "Clic destro",
                "Scegli cosa succede quando fai clic con il pulsante destro sull'icona nella barra dei menu",
                "Come il clic sinistro",
                "Apri finestra principale",
                "Apri Agent",
                "Apri CC Switch"
            )
        ]

        for language in allLanguages {
            let values = expected[language]
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageRightClick, language: language),
                values?.title,
                "right-click title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageRightClickDescription, language: language),
                values?.subtitle,
                "right-click subtitle for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageRightClickMatchLeftClick, language: language),
                values?.matchLeftClick,
                "match-left-click option for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageRightClickOpenMainMenu, language: language),
                values?.openMainWindow,
                "open-main-window option for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageRightClickOpenAgent, language: language),
                values?.openAgent,
                "open-agent option for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageRightClickOpenCCSwitch, language: language),
                values?.openCCSwitch,
                "open-cc-switch option for \(language)"
            )
        }
    }

    func testMenuBarReverseMouseButtonsCopyIsLocalizedAcrossAllLanguages() {
        let expected: [AppLanguage: (title: String, subtitle: String)] = [
            .simplifiedChinese: (
                "反转左右按键",
                "开启后，左键执行所选操作，右键打开菜单"
            ),
            .traditionalChineseTaiwan: (
                "反轉左右按鍵",
                "開啟後，左鍵執行所選操作，右鍵打開選單"
            ),
            .traditionalChineseHongKong: (
                "反轉左右按鍵",
                "開啟後，左鍵執行所選操作，右鍵打開選單"
            ),
            .japanese: (
                "左右クリックを入れ替え",
                "オンにすると、左クリックで上の操作を実行し、右クリックでメニューを開きます"
            ),
            .english: (
                "Reverse left and right click",
                "When on, left-click runs the action above and right-click opens the menu"
            ),
            .korean: (
                "좌우 클릭 전환",
                "켜면 왼쪽 클릭이 위에서 선택한 동작을 수행하고 오른쪽 클릭이 메뉴를 엽니다"
            ),
            .spanish: (
                "Invertir clic izquierdo y derecho",
                "Al activarlo, el clic izquierdo ejecuta la acción de arriba y el clic derecho abre el menú"
            ),
            .german: (
                "Links- und Rechtsklick tauschen",
                "Wenn aktiviert, führt der Linksklick die gewählte Aktion aus und der Rechtsklick öffnet das Menü"
            ),
            .french: (
                "Inverser les clics gauche et droit",
                "Une fois activé, le clic gauche exécute l’action ci-dessus et le clic droit ouvre le menu"
            ),
            .portuguese: (
                "Inverter clique esquerdo e direito",
                "Quando ativado, o clique esquerdo executa a ação acima e o clique direito abre o menu"
            ),
            .russian: (
                "Поменять кнопки мыши местами",
                "Если включено, левая кнопка выполняет выбранное действие, правая открывает меню"
            ),
            .italian: (
                "Inverti clic sinistro e destro",
                "Se attivo, il clic sinistro esegue l’azione sopra e il clic destro apre il menu"
            )
        ]

        for language in allLanguages {
            let values = expected[language]
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageReverseMouseButtons, language: language),
                values?.title,
                "reverse-mouse-buttons title for \(language)"
            )
            XCTAssertEqual(
                tr(.keyDashboardMenuBarPageReverseMouseButtonsDescription, language: language),
                values?.subtitle,
                "reverse-mouse-buttons subtitle for \(language)"
            )
        }
    }

    func testCodexQuotaWindowLabelsAreLocalizedAcrossAllSupportedLanguages() {
        let store = LocalizationResourceStore(bundle: testBundle)
        let languages: [AppLanguage] = [
            .simplifiedChinese,
            .traditionalChineseTaiwan,
            .traditionalChineseHongKong,
            .english,
            .japanese,
            .korean,
            .spanish,
            .german,
            .french
        ]

        for language in languages {
            let fiveHour = store.localized(
                key: .keyResponseParsers5HourQuota,
                language: language
            )
            let sevenDay = store.localized(
                key: .keyResponseParsers7DayQuota2,
                language: language
            )

            XCTAssertFalse(fiveHour.isEmpty, "missing 5-hour label for \(language)")
            XCTAssertFalse(sevenDay.isEmpty, "missing 7-day label for \(language)")
            XCTAssertFalse(fiveHour.hasPrefix("⟦"), "unresolved 5-hour label for \(language)")
            XCTAssertFalse(sevenDay.hasPrefix("⟦"), "unresolved 7-day label for \(language)")
        }
    }

    func testQuotaWindowPeriodCopyUsesCompactLocalizedUnitsAcrossAllSupportedLanguages() {
        let keys: [LocalizationKey] = [
            .keyResponseParsers5Hours,
            .keyResponseParsers7Days,
            .keyResponseParsers7Days2,
            .keyResponseParsers7Days3,
            .keyResponseParsers7Days4
        ]
        let expected: [AppLanguage: [String]] = [
            .simplifiedChinese: ["5时", "7日", "7日", "7日", "7日"],
            .traditionalChineseTaiwan: ["5時", "7日", "7日", "7日", "7日"],
            .traditionalChineseHongKong: ["5時", "7日", "7日", "7日", "7日"],
            .english: ["5h", "7d", "7d", "7d", "7d"],
            .japanese: ["5時", "7日", "7日", "7日", "7日"],
            .korean: ["5시", "7일", "7일", "7일", "7일"],
            .spanish: ["5h", "7d", "7d", "7d", "7d"],
            .german: ["5h", "7d", "7d", "7d", "7d"],
            .french: ["5h", "7d", "7d", "7d", "7d"],
            .portuguese: ["5h", "7d", "7d", "7d", "7d"],
            .russian: ["5ч", "7д", "7д", "7д", "7д"],
            .italian: ["5h", "7d", "7d", "7d", "7d"]
        ]

        for language in allLanguages {
            XCTAssertEqual(
                keys.map { tr($0, language: language) },
                expected[language],
                "compact quota window units for \(language)"
            )
        }
    }

    func testParameterizedResourcesRenderAndValidatePlaceholderContracts() {
        let store = LocalizationResourceStore(bundle: testBundle)
        XCTAssertEqual(
            store.localized(
                key: .keySnapshotValueRemainingValueValue,
                language: .english,
                arguments: ["OpenAI", "87", "7-Day Quota"]
            ),
            "OpenAI remaining: 87% (7-Day Quota)"
        )
        XCTAssertEqual(
            store.localized(
                key: .keyDashboardGeneralAndRefreshPagesDownloadingValue,
                language: .english,
                arguments: ["12.5"]
            ),
            "Downloading 12.5% …"
        )
        XCTAssertEqual(
            store.localized(
                key: .keySnapshotValueRemainingValueValue,
                language: .english,
                arguments: ["OpenAI"]
            ),
            "⟦snapshot.value_remaining_value_value⟧"
        )
    }

    func testPositionDescriptionsArePlainTranslatedCopyWithoutReadouts() {
        let store = LocalizationResourceStore(bundle: testBundle)
        let keys: [LocalizationKey] = [.keyDashboardMenuBarIconVerticalPositionDetail,
                                       .keyDashboardMenuBarAmountVerticalPositionDetail,
                                       .keyDashboardMenuBarItemSpacingDetail]
        for language in allLanguages {
            for key in keys {
                let subtitle = store.localizedSubtitle(key: key, language: language, arguments: [])
                XCTAssertFalse(subtitle.text.isEmpty || subtitle.text.hasPrefix("⟦"), "description for \(language): \(key)")
                XCTAssertTrue(subtitle.semanticGroups.isEmpty)
                XCTAssertTrue(subtitle.atomicGroups.isEmpty)
                XCTAssertFalse(subtitle.text.contains("\n"))
            }
        }
    }

    func testFutureSubtitleFixtureUsesTheSameResourceContractWithoutLanguageBranch() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BalanceBar-I178-Subtitle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("en.lproj")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = LocalizationKey.keyDashboardMenuBarItemSpacingDetail.rawKey
        let fixture = "\"\(key)\" = \"Future summary: [[balancebar.break-before-semantic]][[balancebar.semantic]]Zukunft value[[balancebar.atomic]]%1$@[[/balancebar.atomic]][[/balancebar.semantic]]\";\n"
        try fixture.write(
            to: directory.appendingPathComponent("Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )

        let subtitle = LocalizationResourceStore(resourceRoot: root).localizedSubtitle(
            key: .keyDashboardMenuBarItemSpacingDetail,
            language: .english,
            arguments: [" - 10.0 pt"]
        )
        XCTAssertEqual(subtitle.text, "Future summary: Zukunft value - 10.0 pt")
        XCTAssertEqual(subtitle.semanticGroups.count, 1)
        XCTAssertEqual(subtitle.atomicGroups.count, 1)
        XCTAssertEqual(subtitle.lineBreakBeforeSemanticGroups, subtitle.semanticGroups)
        XCTAssertEqual(
            (subtitle.text as NSString).substring(with: try XCTUnwrap(subtitle.semanticGroups.first)),
            "Zukunft value - 10.0 pt"
        )
        XCTAssertEqual(
            (subtitle.text as NSString).substring(with: try XCTUnwrap(subtitle.atomicGroups.first)),
            " - 10.0 pt"
        )
    }

    func testMissingSelectedKeyFallsBackToEnglishAndMissingEnglishIsDiagnosable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BalanceBar-I177-Localization-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("en.lproj"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("zh-Hans.lproj"),
            withIntermediateDirectories: true
        )
        try "\"app.about_balancebar\" = \"English fallback\";\n".write(
            to: root.appendingPathComponent("en.lproj/Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )
        try "".write(
            to: root.appendingPathComponent("zh-Hans.lproj/Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )

        let store = LocalizationResourceStore(resourceRoot: root)
        XCTAssertEqual(
            store.localized(key: .keyAppAboutBalancebar, language: .simplifiedChinese),
            "English fallback"
        )
        XCTAssertEqual(
            store.localized(key: .keyAppHideBalancebar, language: .simplifiedChinese),
            "⟦app.hide_balancebar⟧"
        )
    }

    func testMenuOverviewLinkPrefixWidthsAreStable() {
        XCTAssertEqual(AppLanguage.simplifiedChinese.overviewLinkPrefixWidth, 62)
        XCTAssertEqual(AppLanguage.traditionalChineseTaiwan.overviewLinkPrefixWidth, 62)
        XCTAssertEqual(AppLanguage.traditionalChineseHongKong.overviewLinkPrefixWidth, 62)
        XCTAssertEqual(AppLanguage.japanese.overviewLinkPrefixWidth, 72)
        XCTAssertEqual(AppLanguage.english.overviewLinkPrefixWidth, 72)
        XCTAssertEqual(AppLanguage.french.overviewLinkPrefixWidth, 72)
    }

    /// Production-path coverage: every concrete display language must produce
    /// its own copy (no English fallback) for the core menu and Dashboard
    /// labels that drive the language picker and application menus.
    func testCoreMenuAndDashboardStringsHaveNoWrongFallback() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        for language in allLanguages {
            AppLanguage.selected = language
            let expected: [String] = {
                switch language {
                case .simplifiedChinese:
                    return ["关于 BalanceBar", "跟随系统", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .traditionalChineseTaiwan, .traditionalChineseHongKong:
                    return ["關於 BalanceBar", "跟隨系統", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .japanese:
                    return ["BalanceBar について", "システムに従う", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .english:
                    return ["About BalanceBar", "Follow System", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .korean:
                    return ["BalanceBar 정보", "시스템 언어 사용", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .spanish:
                    return ["Acerca de BalanceBar", "Seguir el sistema", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .german:
                    return ["Über BalanceBar", "Systemsprache verwenden", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .french:
                    return ["À propos de BalanceBar", "Suivre le système", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .portuguese:
                    return ["Sobre o BalanceBar", "Usar o idioma do sistema", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .russian:
                    return ["О BalanceBar", "Использовать язык системы", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .italian:
                    return ["Informazioni su BalanceBar", "Usa la lingua di sistema", "简体中文", "繁體中文（台灣）", "繁體中文（香港）", "日本語", "한국어", "Español", "Deutsch", "Français"]
                case .system:
                    return []
                }
            }()
            XCTAssertEqual(
                tr(.keyAppAboutBalancebar),
                expected[0]
            )
            XCTAssertEqual(
                AppLanguage.system.localizedTitle,
                expected[1]
            )
            XCTAssertEqual(
                AppLanguage.simplifiedChinese.localizedTitle,
                expected[2]
            )
            XCTAssertEqual(
                AppLanguage.traditionalChineseTaiwan.localizedTitle,
                expected[3]
            )
            XCTAssertEqual(
                AppLanguage.traditionalChineseHongKong.localizedTitle,
                expected[4]
            )
            XCTAssertEqual(
                AppLanguage.japanese.localizedTitle,
                expected[5]
            )
            XCTAssertEqual(
                AppLanguage.korean.localizedTitle,
                expected[6]
            )
            XCTAssertEqual(
                AppLanguage.spanish.localizedTitle,
                expected[7]
            )
            XCTAssertEqual(
                AppLanguage.german.localizedTitle,
                expected[8]
            )
            XCTAssertEqual(
                AppLanguage.french.localizedTitle,
                expected[9]
            )
        }
    }
}

final class DefaultTextMatchesSimplifiedChineseTests: XCTestCase {
    func testDefaultTextMatchesSimplifiedChinese() throws {
        let bundle = Bundle(for: Self.self)
        let directory = try XCTUnwrap(bundle.url(forResource: "zh-Hans", withExtension: "lproj"))
        let data = try Data(contentsOf: directory.appendingPathComponent("Localizable.strings"))
        let strings = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        )

        let defaults = StatusSlotText.allCases.map { ($0.rawValue, $0.defaultText) }
            + RealtimeBoostText.allCases.map { ($0.rawValue, $0.defaultText) }
            + ModOnboardingText.allCases.map { ($0.rawValue, $0.defaultText) }
        for (key, defaultText) in defaults {
            let localized = try XCTUnwrap(strings[key], key)
            let normalized = localized.replacingOccurrences(
                of: #"%[0-9]+\$@"#, with: "%@", options: .regularExpression
            )
            XCTAssertEqual(defaultText, normalized, key)
        }
    }
}
