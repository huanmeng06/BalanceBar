import Foundation
import AppKit

enum AppLanguage: String, CaseIterable {
    case system
    case simplifiedChinese
    case traditionalChineseHongKong
    case traditionalChineseTaiwan
    case english
    case japanese
    case korean
    case spanish
    case portuguese
    case french
    case german
    case russian
    case italian

    /// Source compatibility for callers that used the pre-Issue-184 value.
    /// It intentionally does not appear in `allCases`, so the picker exposes
    /// only the two explicit regional choices.
    static let traditionalChinese: AppLanguage = .traditionalChineseTaiwan
    static let traditionalChineseTW: AppLanguage = .traditionalChineseTaiwan
    static let traditionalChineseHK: AppLanguage = .traditionalChineseHongKong

    private static let legacyTraditionalChineseRawValue = "traditionalChinese"

    init?(rawValue: String) {
        switch rawValue {
        case Self.legacyTraditionalChineseRawValue:
            self = .traditionalChineseTaiwan
        case "system":
            self = .system
        case "simplifiedChinese":
            self = .simplifiedChinese
        case "traditionalChineseTaiwan":
            self = .traditionalChineseTaiwan
        case "traditionalChineseHongKong":
            self = .traditionalChineseHongKong
        case "english":
            self = .english
        case "japanese":
            self = .japanese
        case "korean":
            self = .korean
        case "spanish":
            self = .spanish
        case "german":
            self = .german
        case "french":
            self = .french
        case "portuguese":
            self = .portuguese
        case "russian":
            self = .russian
        case "italian":
            self = .italian
        default:
            return nil
        }
    }

    static let preferenceKey = "appLanguage"

    static var selected: AppLanguage {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: preferenceKey),
                  let language = AppLanguage(rawValue: rawValue) else {
                return .system
            }
            if rawValue == Self.legacyTraditionalChineseRawValue {
                UserDefaults.standard.set(language.rawValue, forKey: preferenceKey)
            }
            return language
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: preferenceKey)
        }
    }

    /// The concrete language BalanceBar should present right now: the explicit
    /// selection when one exists, otherwise the first macOS preferred language
    /// that BalanceBar supports (with English as the final fallback).
    static var resolved: AppLanguage {
        resolved(for: selected, preferredLanguages: Locale.preferredLanguages)
    }

    /// Maps a selection plus the system preferred-language list to one of the
    /// concrete display languages. `system` scans the preferred list in order;
    /// the first supported entry wins and an unsupported list falls back to
    /// English (the existing fallback strategy).
    static func resolved(for language: AppLanguage, preferredLanguages: [String]) -> AppLanguage {
        switch language {
        case .simplifiedChinese:
            return .simplifiedChinese
        case .traditionalChineseTaiwan:
            return .traditionalChineseTaiwan
        case .traditionalChineseHongKong:
            return .traditionalChineseHongKong
        case .japanese:
            return .japanese
        case .english:
            return .english
        case .korean:
            return .korean
        case .spanish:
            return .spanish
        case .german:
            return .german
        case .french:
            return .french
        case .portuguese:
            return .portuguese
        case .russian:
            return .russian
        case .italian:
            return .italian
        case .system:
            for preferred in preferredLanguages {
                let normalized = Self.normalizedPreferredLanguage(preferred)
                if let traditionalChinese = Self.traditionalChineseLanguage(for: normalized) {
                    return traditionalChinese
                }
                if normalized.hasPrefix("zh") {
                    return .simplifiedChinese
                }
                if normalized.hasPrefix("ja") {
                    return .japanese
                }
                if normalized.hasPrefix("ko") {
                    return .korean
                }
                if normalized.hasPrefix("es") {
                    return .spanish
                }
                if normalized.hasPrefix("de") {
                    return .german
                }
                if normalized.hasPrefix("fr") {
                    return .french
                }
                if normalized.hasPrefix("pt") {
                    return .portuguese
                }
                if normalized.hasPrefix("ru") {
                    return .russian
                }
                if normalized.hasPrefix("it") {
                    return .italian
                }
                if normalized.hasPrefix("en") {
                    return .english
                }
            }
            return .english
        }
    }

    /// The display language for one system language, or nil when BalanceBar has none.
    static func supported(_ identifier: String) -> AppLanguage? {
        let language = resolved(for: .system, preferredLanguages: [identifier])
        // English is also the answer for languages BalanceBar does not know.
        return language == .english && !normalizedPreferredLanguage(identifier).hasPrefix("en") ? nil : language
    }

    /// Fixed label width used by the menu-bar overview's localized link prefix
    /// so the Provider link starts at a consistent column in every language.
    var overviewLinkPrefixWidth: CGFloat {
        switch self {
        case .simplifiedChinese, .traditionalChineseTaiwan, .traditionalChineseHongKong:
            return 62
        case .english, .japanese, .korean, .spanish, .german, .french, .portuguese, .russian, .italian, .system:
            return 72
        }
    }

    var localizedTitle: String {
        localizedTitle(using: AppLanguage.resolved)
    }

    func localizedTitle(using language: AppLanguage) -> String {
        switch self {
        case .system:
            return tr(.keyLocalizationFollowSystem, language: language)
        case .simplifiedChinese:
            return tr(.keyLocalizationSimplifiedChineseName, language: language)
        case .traditionalChineseTaiwan:
            return tr(.keyLocalizationTraditionalChineseName, language: language)
        case .traditionalChineseHongKong:
            return tr(.keyLocalizationTraditionalChineseHongKongName, language: language)
        case .japanese:
            return tr(.keyLocalizationJapaneseName, language: language)
        case .english:
            return tr(.keyLocalizationEnglishName, language: language)
        case .korean:
            return tr(.keyLocalizationKoreanName, language: language)
        case .spanish:
            return tr(.keyLocalizationSpanishName, language: language)
        case .german:
            return tr(.keyLocalizationGermanName, language: language)
        case .french:
            return tr(.keyLocalizationFrenchName, language: language)
        case .portuguese:
            return tr(.keyLocalizationPortugueseName, language: language)
        case .russian:
            return tr(.keyLocalizationRussianName, language: language)
        case .italian:
            return tr(.keyLocalizationItalianName, language: language)
        }
    }

    var resourceLocalization: String {
        switch self {
        case .system:
            return AppLanguage.resolved.resourceLocalization
        case .simplifiedChinese:
            return "zh-Hans"
        case .traditionalChineseTaiwan:
            return "zh-Hant-TW"
        case .traditionalChineseHongKong:
            return "zh-Hant-HK"
        case .english:
            return "en"
        case .japanese:
            return "ja"
        case .korean:
            return "ko"
        case .spanish:
            return "es"
        case .german:
            return "de"
        case .french:
            return "fr"
        case .portuguese:
            return "pt"
        case .russian:
            return "ru"
        case .italian:
            return "it"
        }
    }

    private static func normalizedPreferredLanguage(_ identifier: String) -> String {
        identifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
    }

    private static func traditionalChineseLanguage(for normalized: String) -> AppLanguage? {
        guard normalized == "zh" || normalized.hasPrefix("zh-") else { return nil }
        let components = normalized.split(separator: "-").map(String.init)
        guard components.first == "zh" else { return nil }

        // Region wins over script because macOS can emit both
        // `zh-HK_Hant` and `zh-Hant-HK`.
        if components.contains("hk") || components.contains("mo") {
            return .traditionalChineseHongKong
        }
        if components.contains("tw") || components.contains("hant") {
            return .traditionalChineseTaiwan
        }
        return nil
    }
}

/// Names of things the user has to find in System Settings or a system dialog. macOS may run in another
/// language than BalanceBar, so the system's own name follows in parentheses then:
/// “提醒样式（Alert Style）”.
struct SystemSettingsWording {
    enum Term {
        case alertStyle
        case persistentStyle
        case allowedApps
        case general
        case loginItems
        case backgroundAppActivity
        /// The button in the keychain dialog.
        case alwaysAllow
    }

    static let current = SystemSettingsWording()

    /// The system's languages in order. BalanceBar's own language choice does not change them.
    private let systemLanguages: [String]
    /// The strings System Settings shows, by localization.
    private let loadTable: (Term) -> [String: [String: Any]]?

    init(systemLanguages: [String]? = nil, loadTable: ((Term) -> [String: [String: Any]]?)? = nil) {
        self.systemLanguages = systemLanguages
            ?? CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
            ?? Locale.preferredLanguages
        self.loadTable = loadTable ?? Self.systemTable
    }

    func name(_ term: Term, language: AppLanguage = .resolved) -> String {
        let table = loadTable(term)
        let key = titleKey(term, table: table)
        let name = tr(key, language: language)
        guard let system = systemName(term, titleKey: key, table: table, language: language),
              Self.comparable(system) != Self.comparable(name) else { return name }
        switch language {
        case .simplifiedChinese, .traditionalChineseHongKong, .traditionalChineseTaiwan, .japanese:
            return "\(name)（\(system)）"
        default:
            return "\(name) (\(system))"
        }
    }

    /// Nil when System Settings runs in BalanceBar's language, or in one whose name is unknown.
    private func systemName(_ term: Term, titleKey: LocalizationKey, table: [String: [String: Any]]?, language: AppLanguage) -> String? {
        let localization = table.flatMap { Bundle.preferredLocalizations(from: Array($0.keys), forPreferences: systemLanguages).first }
        guard let identifier = localization ?? systemLanguages.first else { return nil }
        let supported = AppLanguage.supported(identifier)
        guard supported != language else { return nil }
        if let localization, let name = table?[localization]?[Self.systemKey(term)] as? String {
            return name.replacingOccurrences(of: "\u{A0}", with: " ")
        }
        return supported.map { tr(titleKey, language: $0) }
    }

    private func titleKey(_ term: Term, table: [String: [String: Any]]?) -> LocalizationKey {
        switch term {
        case .alertStyle: return .notificationTermAlertStyle
        case .allowedApps: return .notificationTermAllowedApps
        case .persistentStyle:
            if let table { return table["en"]?[Self.systemKey(term)] == nil ? .notificationTermAlerts : .notificationTermPersistent }
            if #available(macOS 26.0, *) { return .notificationTermPersistent }
            return .notificationTermAlerts
        case .general: return .systemSettingsTermGeneral
        case .loginItems:
            return Self.hasMacOS27Name(term, table: table) ? .systemSettingsTermLoginItemsAndExtensions : .systemSettingsTermLoginItems
        case .backgroundAppActivity:
            return Self.hasMacOS27Name(term, table: table) ? .systemSettingsTermBackgroundAppActivity : .systemSettingsTermAppBackgroundActivity
        case .alwaysAllow: return .systemSettingsTermAlwaysAllow
        }
    }

    /// The names were checked on macOS 27 only, so the version decides when the table is unreadable.
    private static func hasMacOS27Name(_ term: Term, table: [String: [String: Any]]?) -> Bool {
        if let table { return table["en"]?[systemKey(term)] != nil }
        if #available(macOS 27.0, *) { return true }
        return false
    }

    private static func systemKey(_ term: Term) -> String {
        switch term {
        case .alertStyle: return "Alert Style"
        case .persistentStyle: return "Persistent"
        case .allowedApps: return "ALLOWED_APPS"
        case .general: return "General"
        case .loginItems: return "Login Items & Extensions"
        case .backgroundAppActivity: return "Background App Activity"
        case .alwaysAllow: return "100267.title"
        }
    }

    /// “允许的App” and “允许的 App” are the same name.
    private static func comparable(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace }
    }

    private static let notificationTable = readTable(
        "/System/Library/ExtensionKit/Extensions/NotificationsSettings.appex/Contents/Resources/Localizable.loctable")
    private static let focusTable = readTable(
        "/System/Library/PrivateFrameworks/FocusSettingsUI.framework/Versions/A/Resources/Localizable.loctable")
    private static let generalTable = readTable(
        "/System/Library/ExtensionKit/Extensions/GeneralSettings.appex/Contents/Resources/Localizable.loctable")
    private static let loginItemsTable = readTable(
        "/System/Library/ExtensionKit/Extensions/LoginItems.appex/Contents/Resources/Localizable.loctable")
    /// This table has regional English only.
    private static let keychainDialogTable = readTable(
        "/System/Library/Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle/Contents/Resources/ConfirmAccess.loctable",
        english: "en_GB")

    private static func systemTable(_ term: Term) -> [String: [String: Any]]? {
        switch term {
        case .alertStyle, .persistentStyle: return notificationTable
        case .allowedApps: return focusTable
        case .general, .loginItems: return generalTable
        case .backgroundAppActivity: return loginItemsTable
        case .alwaysAllow: return keychainDialogTable
        }
    }

    /// Nil when a system version keeps its strings elsewhere. BalanceBar's own translations cover that.
    private static func readTable(_ path: String, english: String = "en") -> [String: [String: Any]]? {
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let table = root.compactMapValues { $0 as? [String: Any] }.filter { $0.key != "LocProvenance" }
        return table[english] == nil ? nil : table
    }
}

/// A localized subtitle plus the semantic ranges declared by its resource.
///
/// Resources can wrap a static suffix and/or an interpolation in the
/// `LocalizationSemanticMarker` pair. The ranges are kept separately from
/// the rendered string so the settings subtitle component can decide whether
/// a group fits on the current line without matching any language-specific
/// text. A resource can also explicitly request a line break immediately
/// before a semantic group; the layout component turns that metadata into a
/// real line break without changing the logical localized text.
struct LocalizedSubtitle: Equatable {
    let text: String
    let semanticGroups: [NSRange]
    let atomicGroups: [NSRange]
    let lineBreakBeforeSemanticGroups: [NSRange]
    let emphasisGroups: [NSRange]

    init(
        text: String,
        semanticGroups: [NSRange] = [],
        atomicGroups: [NSRange] = [],
        lineBreakBeforeSemanticGroups: [NSRange] = [],
        emphasisGroups: [NSRange] = []
    ) {
        self.text = text
        self.semanticGroups = semanticGroups
        self.atomicGroups = atomicGroups
        self.lineBreakBeforeSemanticGroups = lineBreakBeforeSemanticGroups
        self.emphasisGroups = emphasisGroups
    }

    /// Compatibility-friendly aliases for callers that describe these as
    /// ranges rather than groups.
    var semanticGroupRanges: [NSRange] { semanticGroups }
    var atomicGroupRanges: [NSRange] { atomicGroups }
    var semanticLineBreakRanges: [NSRange] { lineBreakBeforeSemanticGroups }
}

/// Markup understood by `LocalizationResourceStore`. These markers are a
/// resource/interpolation contract, not visible user-facing text. A semantic
/// group moves as one unit when it fits on a complete line; an atomic group
/// remains bound when its containing semantic group is long enough to wrap.
enum LocalizationSemanticMarker {
    static let lineBreakBeforeSemantic = "[[balancebar.break-before-semantic]]"
    static let semanticStart = "[[balancebar.semantic]]"
    static let semanticEnd = "[[/balancebar.semantic]]"
    static let atomicStart = "[[balancebar.atomic]]"
    static let atomicEnd = "[[/balancebar.atomic]]"
}

/// Loads the explicit language sub-bundle instead of relying on the process
/// bundle's localization fallback. The latter follows macOS preferences and
/// cannot represent AppLanguage's runtime selection on macOS 14.
final class LocalizationResourceStore {
    private static let missingValuePrefix = "__balancebar_missing_localization__"

    private let bundle: Bundle
    private let resourceRoot: URL?
    private var bundleCache: [String: Bundle?] = [:]
    private let lock = NSLock()

    init(bundle: Bundle = .main, resourceRoot: URL? = nil) {
        self.bundle = bundle
        self.resourceRoot = resourceRoot
    }

    func localized(
        key: LocalizationKey,
        language: AppLanguage,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        localizedSubtitle(
            key: key,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages
        ).text
    }

    func localizedSubtitle(
        key: LocalizationKey,
        language: AppLanguage,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> LocalizedSubtitle {
        localizedSubtitle(
            rawKey: key.rawKey,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages,
            table: key.stringsTable
        )
    }

    /// Runtime-owned feature modules can keep their copy in the same bundled
    /// `.strings` resources without expanding the long-lived typed-key enum.
    /// This is useful for optional surfaces whose copy evolves independently
    /// from the stable settings catalog.
    func localized(
        rawKey: String,
        language: AppLanguage,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        localizedSubtitle(
            rawKey: rawKey,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages
        ).text
    }

    func localizedSubtitle(
        rawKey: String,
        language: AppLanguage,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages,
        table: String = "Notifications"
    ) -> LocalizedSubtitle {
        let resolvedLanguage = AppLanguage.resolved(
            for: language,
            preferredLanguages: preferredLanguages
        )
        let selected = value(
            for: rawKey,
            localization: resolvedLanguage.resourceLocalization,
            table: table
        )
        if let selected {
            if let rendered = render(selected, rawKey: rawKey, arguments: arguments) {
                return rendered
            }
            NSLog(
                "BalanceBar localization warning: invalid format for key %@ in %@",
                rawKey,
                resolvedLanguage.resourceLocalization
            )
        } else if resolvedLanguage != .english {
            NSLog(
                "BalanceBar localization warning: missing key %@ in %@; trying English",
                rawKey,
                resolvedLanguage.resourceLocalization
            )
        }

        if resolvedLanguage != .english,
           let english = value(
               for: rawKey,
               localization: AppLanguage.english.resourceLocalization,
               table: table
           ),
           let rendered = render(english, rawKey: rawKey, arguments: arguments) {
            return rendered
        }

        NSLog("BalanceBar localization error: missing or invalid English key %@", rawKey)
        return LocalizedSubtitle(text: "⟦\(rawKey)⟧")
    }

    private func value(for key: LocalizationKey, localization: String) -> String? {
        value(for: key.rawKey, localization: localization)
    }

    private func value(
        for rawKey: String,
        localization: String,
        table: String = "Localizable"
    ) -> String? {
        guard let localizedBundle = localizedBundle(for: localization) else {
            return nil
        }
        let missingValue = "\(Self.missingValuePrefix)\(localization)__\(rawKey)"
        let value = localizedBundle.localizedString(
            forKey: rawKey,
            value: missingValue,
            table: table
        )
        return value == missingValue ? nil : value
    }

    private func localizedBundle(for localization: String) -> Bundle? {
        lock.lock()
        if let cached = bundleCache[localization] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let lookupNames = Self.resourceLookupNames(for: localization)
        let resolvedBundle: Bundle?
        if let resourceRoot {
            var found: Bundle?
            for name in lookupNames {
                let path = resourceRoot
                    .appendingPathComponent("\(name).lproj", isDirectory: true)
                    .path
                if let candidate = Bundle(path: path) {
                    found = candidate
                    break
                }
            }
            resolvedBundle = found
        } else {
            var found: Bundle?
            for name in lookupNames {
                if let path = bundle.path(forResource: name, ofType: "lproj"),
                   let candidate = Bundle(path: path) {
                    found = candidate
                    break
                }
            }
            if found == nil {
                let candidateBundles = [
                    Bundle(for: LocalizationResourceStore.self)
                ] + Bundle.allBundles + Bundle.allFrameworks
                for candidateBundle in candidateBundles {
                    for name in lookupNames {
                        if let path = candidateBundle.path(forResource: name, ofType: "lproj"),
                           let candidate = Bundle(path: path) {
                            found = candidate
                            break
                        }
                    }
                    if found != nil { break }
                }
            }
            resolvedBundle = found
        }

        lock.lock()
        bundleCache[localization] = resolvedBundle
        lock.unlock()
        return resolvedBundle
    }

    private static func resourceLookupNames(for localization: String) -> [String] {
        switch localization {
        case "zh-Hant-TW":
            // Keep older bundles with one generic Traditional resource
            // readable as the Taiwan compatibility path.
            return ["zh-Hant-TW", "zh-TW", "zh-Hant"]
        case "zh-Hant-HK":
            // Never use generic zh-Hant for Hong Kong: that would silently
            // display Taiwan copy as Hong Kong copy.
            return ["zh-Hant-HK", "zh-HK_Hant", "zh-HK"]
        default:
            return [localization]
        }
    }

    private func render(
        _ format: String,
        key: LocalizationKey,
        arguments: [String]
    ) -> LocalizedSubtitle? {
        render(format, rawKey: key.rawKey, arguments: arguments)
    }

    private func render(
        _ format: String,
        rawKey: String,
        arguments: [String]
    ) -> LocalizedSubtitle? {
        guard let indices = placeholderIndices(in: format) else {
            return nil
        }
        let expectedIndices = arguments.isEmpty ? Set<Int>() : Set(1...arguments.count)
        guard indices == expectedIndices else {
            NSLog(
                "BalanceBar localization warning: placeholder mismatch for key %@ (indices=%@, arguments=%ld)",
                rawKey,
                String(describing: indices),
                arguments.count
            )
            return nil
        }
        guard !arguments.isEmpty || format.contains("%") else {
            return parseSemanticMarkers(in: format)
        }
        let cVarArguments: [CVarArg] = arguments.map { $0 as CVarArg }
        let rendered = String(format: format, arguments: cVarArguments)
        return parseSemanticMarkers(in: rendered)
    }

    private enum SemanticMarkerKind {
        case semantic
        case atomic
    }

    private struct SemanticMarkerFrame {
        let kind: SemanticMarkerKind
        let start: Int
        let lineBreakBefore: Bool
    }

    private func parseSemanticMarkers(in rendered: String) -> LocalizedSubtitle? {
        var output = ""
        var semanticGroups: [NSRange] = []
        var atomicGroups: [NSRange] = []
        var lineBreakBeforeSemanticGroups: [NSRange] = []
        var stack: [SemanticMarkerFrame] = []
        var lineBreakBeforeNextSemantic = false
        var index = rendered.startIndex

        while index < rendered.endIndex {
            if rendered[index...].hasPrefix(LocalizationSemanticMarker.lineBreakBeforeSemantic) {
                guard stack.isEmpty, !lineBreakBeforeNextSemantic else {
                    return nil
                }
                lineBreakBeforeNextSemantic = true
                index = rendered.index(
                    index,
                    offsetBy: LocalizationSemanticMarker.lineBreakBeforeSemantic.count
                )
                continue
            }
            if rendered[index...].hasPrefix(LocalizationSemanticMarker.semanticStart) {
                stack.append(SemanticMarkerFrame(
                    kind: .semantic,
                    start: output.utf16.count,
                    lineBreakBefore: lineBreakBeforeNextSemantic
                ))
                lineBreakBeforeNextSemantic = false
                index = rendered.index(
                    index,
                    offsetBy: LocalizationSemanticMarker.semanticStart.count
                )
                continue
            }
            if rendered[index...].hasPrefix(LocalizationSemanticMarker.atomicStart) {
                stack.append(SemanticMarkerFrame(
                    kind: .atomic,
                    start: output.utf16.count,
                    lineBreakBefore: false
                ))
                index = rendered.index(
                    index,
                    offsetBy: LocalizationSemanticMarker.atomicStart.count
                )
                continue
            }
            if rendered[index...].hasPrefix(LocalizationSemanticMarker.semanticEnd) {
                guard let frame = stack.popLast(), frame.kind == .semantic else {
                    return nil
                }
                let range = NSRange(
                    location: frame.start,
                    length: output.utf16.count - frame.start
                )
                guard range.length > 0 else { return nil }
                semanticGroups.append(range)
                if frame.lineBreakBefore {
                    lineBreakBeforeSemanticGroups.append(range)
                }
                index = rendered.index(
                    index,
                    offsetBy: LocalizationSemanticMarker.semanticEnd.count
                )
                continue
            }
            if rendered[index...].hasPrefix(LocalizationSemanticMarker.atomicEnd) {
                guard let frame = stack.popLast(), frame.kind == .atomic else {
                    return nil
                }
                let range = NSRange(
                    location: frame.start,
                    length: output.utf16.count - frame.start
                )
                guard range.length > 0 else { return nil }
                atomicGroups.append(range)
                index = rendered.index(
                    index,
                    offsetBy: LocalizationSemanticMarker.atomicEnd.count
                )
                continue
            }

            output.append(rendered[index])
            index = rendered.index(after: index)
        }

        guard stack.isEmpty, !lineBreakBeforeNextSemantic else { return nil }
        return LocalizedSubtitle(
            text: output,
            semanticGroups: semanticGroups,
            atomicGroups: atomicGroups,
            lineBreakBeforeSemanticGroups: lineBreakBeforeSemanticGroups
        )
    }

    private func placeholderIndices(in format: String) -> Set<Int>? {
        var indices = Set<Int>()
        var index = format.startIndex
        while index < format.endIndex {
            guard format[index] == "%" else {
                index = format.index(after: index)
                continue
            }
            let next = format.index(after: index)
            guard next < format.endIndex else { return nil }
            if format[next] == "%" {
                index = format.index(after: next)
                continue
            }

            var cursor = next
            var digits = ""
            while cursor < format.endIndex, format[cursor].isNumber {
                digits.append(format[cursor])
                cursor = format.index(after: cursor)
            }
            guard !digits.isEmpty,
                  cursor < format.endIndex,
                  format[cursor] == "$" else {
                return nil
            }
            cursor = format.index(after: cursor)
            guard cursor < format.endIndex, format[cursor] == "@" else {
                return nil
            }
            guard let parsed = Int(digits), parsed > 0 else { return nil }
            indices.insert(parsed)
            index = format.index(after: cursor)
        }
        return indices
    }
}

enum LocalizationRuntime {
    private static var currentStore = LocalizationResourceStore()

    static func configure(bundle: Bundle = .main, resourceRoot: URL? = nil) {
        currentStore = LocalizationResourceStore(bundle: bundle, resourceRoot: resourceRoot)
    }

    static func localized(
        key: LocalizationKey,
        language: AppLanguage = .selected,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        currentStore.localized(
            key: key,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages
        )
    }

    static func localized(
        rawKey: String,
        language: AppLanguage = .selected,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        currentStore.localized(
            rawKey: rawKey,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages
        )
    }

    static func localizedSubtitle(
        key: LocalizationKey,
        language: AppLanguage = .selected,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> LocalizedSubtitle {
        currentStore.localizedSubtitle(
            key: key,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages
        )
    }

    static func localizedSubtitle(
        rawKey: String,
        language: AppLanguage = .selected,
        arguments: [String] = [],
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> LocalizedSubtitle {
        currentStore.localizedSubtitle(
            rawKey: rawKey,
            language: language,
            arguments: arguments,
            preferredLanguages: preferredLanguages
        )
    }
}

func tr(
    _ key: LocalizationKey,
    arguments: [String] = [],
    language: AppLanguage = .selected
) -> String {
    LocalizationRuntime.localized(key: key, language: language, arguments: arguments)
}

func tr(
    _ rawKey: String,
    arguments: [String] = [],
    language: AppLanguage = .selected
) -> String {
    LocalizationRuntime.localized(rawKey: rawKey, language: language, arguments: arguments)
}

func trSubtitle(
    _ key: LocalizationKey,
    arguments: [String] = [],
    language: AppLanguage = .selected
) -> LocalizedSubtitle {
    LocalizationRuntime.localizedSubtitle(
        key: key,
        language: language,
        arguments: arguments
    )
}
