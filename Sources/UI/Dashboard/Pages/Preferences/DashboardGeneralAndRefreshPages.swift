import AppKit

extension UpdateChannel {
    func localizedTitle(using language: AppLanguage = .selected) -> String {
        switch self {
        case .stable:
            return tr(.keyDashboardGeneralAndRefreshPagesStable, language: language)
        case .beta:
            return tr(.keyDashboardGeneralAndRefreshPagesBetaTest, language: language)
        }
    }
}

struct DashboardUpdatePresentation: Equatable {
    enum StatusKind: Equatable { case idle, busy, upToDate, updateAvailable, failed }

    let statusKind: StatusKind
    let shortSubtitle: String
    let fullSubtitle: String
    var subtitle: String { fullSubtitle }
    let buttonTitle: String
    let buttonEnabled: Bool
    let performsInstall: Bool
    let showsReleaseNotesButton: Bool
    let showsUpdateBadge: Bool

    private init(statusKind: StatusKind, subtitle: String, shortSubtitle: String? = nil,
                 buttonTitle: String, buttonEnabled: Bool, performsInstall: Bool,
                 showsReleaseNotesButton: Bool, showsUpdateBadge: Bool) {
        self.statusKind = statusKind
        self.shortSubtitle = shortSubtitle ?? subtitle
        fullSubtitle = subtitle
        self.buttonTitle = buttonTitle
        self.buttonEnabled = buttonEnabled
        self.performsInstall = performsInstall
        self.showsReleaseNotesButton = showsReleaseNotesButton
        self.showsUpdateBadge = showsUpdateBadge
    }

    static func make(for state: UpdateCheckState, language: AppLanguage = .selected) -> DashboardUpdatePresentation {
        switch state {
        case .idle:
            return DashboardUpdatePresentation(
                statusKind: .idle,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesClickToCheckGithubReleases, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesCheckForUpdates, language: language),
                buttonEnabled: true,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .checking:
            return DashboardUpdatePresentation(
                statusKind: .busy,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesCheckingForUpdates, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesChecking, language: language),
                buttonEnabled: false,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .latest:
            return DashboardUpdatePresentation(
                statusKind: .upToDate,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesYouAreUpToDate, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesCheckForUpdates2, language: language),
                buttonEnabled: true,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .available(let current, let latest):
            return DashboardUpdatePresentation(
                statusKind: .updateAvailable,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesNewVersionAvailableValueValue, arguments: [String(describing: current), String(describing: latest)], language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesDownloadAndInstall, language: language),
                buttonEnabled: true,
                performsInstall: true,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .revalidating(let current, let latest):
            // A re-check over a retained update must keep the badge and the
            // release notes entry visible while it runs.
            return DashboardUpdatePresentation(
                statusKind: .busy,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesUpdateAvailableRevalidatingValueValue, arguments: [String(describing: current), String(describing: latest)], language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesChecking, language: language),
                buttonEnabled: false,
                performsInstall: false,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .recheckFailed(_, let latest, let failure):
            // The retained update stays installable; the failure text covers
            // this verification attempt only.
            let subtitle: String
            if let details = localizedUpdateCheckFailureDetails(for: failure, language: language) {
                subtitle = tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailedUpdateRetainedValueValueValue,
                    arguments: [String(describing: latest), details.reason, details.suggestion],
                    language: language
                )
            } else {
                subtitle = tr(.keyDashboardGeneralAndRefreshPagesUpdateCheckFailedTryAgain, language: language)
            }
            return DashboardUpdatePresentation(
                statusKind: .updateAvailable,
                subtitle: subtitle,
                shortSubtitle: tr(.keyDashboardAboutPageUpdateRecheckFailed, arguments: [latest.description], language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesDownloadAndInstall, language: language),
                buttonEnabled: true,
                performsInstall: true,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .downloading(_, _, let progress):
            return DashboardUpdatePresentation(
                statusKind: .busy,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesDownloadingTheNewVersion, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesDownloadingValue, arguments: [String(describing: progress)], language: language),
                buttonEnabled: false,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .automaticDownloading(_, _, let progress):
            return DashboardUpdatePresentation(
                statusKind: .busy,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesAutomaticUpdateDownloading, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesDownloadingValue, arguments: [String(describing: progress)], language: language),
                buttonEnabled: false,
                performsInstall: false,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .automaticIdleUpdated(let current):
            return DashboardUpdatePresentation(
                statusKind: .upToDate,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesAutomaticIdleUpdated, arguments: [current.description], language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesCheckForUpdates, language: language),
                buttonEnabled: true,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .automaticDownloadReady(_, let latest), .automaticReady(_, let latest):
            return DashboardUpdatePresentation(
                statusKind: .updateAvailable,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesAutomaticUpdateReady, arguments: [latest.description], language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesInstallNow, language: language),
                buttonEnabled: true,
                performsInstall: true,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .automaticDownloadFailed(_, _, let failure):
            let message = failure == .verificationFailed
                ? tr(.keyDashboardGeneralAndRefreshPagesAutomaticUpdateVerificationFailed, language: language)
                : tr(.keyDashboardGeneralAndRefreshPagesAutomaticUpdateDownloadFailed, language: language)
            return DashboardUpdatePresentation(
                statusKind: .failed,
                subtitle: message,
                shortSubtitle: localizedUpdateCheckFailureDetails(for: failure, language: language).map {
                    tr(.keyDashboardAboutPageUpdateFailed, arguments: [$0.reason], language: language)
                },
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesRetry, language: language),
                buttonEnabled: true,
                performsInstall: false,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .automaticInstallationFailed:
            return DashboardUpdatePresentation(
                statusKind: .failed,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesAutomaticUpdateInstallFailed, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesRetry, language: language),
                buttonEnabled: true,
                performsInstall: true,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .automaticNeedsManual:
            return DashboardUpdatePresentation(
                statusKind: .updateAvailable,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesAutomaticUpdateManual, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesDownloadAndInstall, language: language),
                buttonEnabled: true,
                performsInstall: true,
                showsReleaseNotesButton: true,
                showsUpdateBadge: true
            )
        case .installing(_, _, let progress):
            return DashboardUpdatePresentation(
                statusKind: .busy,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesInstallingTheNewVersion, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesInstallingValue, arguments: [String(describing: progress)], language: language),
                buttonEnabled: false,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .restarting:
            return DashboardUpdatePresentation(
                statusKind: .busy,
                subtitle: tr(.keyDashboardGeneralAndRefreshPagesInstalledRestarting, language: language),
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesRestarting, language: language),
                buttonEnabled: false,
                performsInstall: false,
                showsReleaseNotesButton: false,
                showsUpdateBadge: false
            )
        case .failed(let failure):
            let subtitle: String
            if let details = localizedUpdateCheckFailureDetails(for: failure, language: language) {
                subtitle = tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailedTryAgainReason,
                    arguments: [details.reason, details.suggestion],
                    language: language
                )
            } else {
                switch failure {
                case .assetUnavailable:
                    subtitle = tr(.keyDashboardGeneralAndRefreshPagesNoVerifiableInstallerIsAvailableTryAgain, language: language)
                case .verificationFailed:
                    subtitle = tr(.keyDashboardGeneralAndRefreshPagesDownloadVerificationFailedTheCurrentVersionWasNotChanged, language: language)
                case .installationFailed:
                    subtitle = tr(.keyDashboardGeneralAndRefreshPagesInstallationFailedTheCurrentVersionWasNotChanged, language: language)
                case .invalidCurrentVersion:
                    subtitle = tr(.keyDashboardGeneralAndRefreshPagesTheCurrentVersionCouldNotBeReadTryAgain, language: language)
                default:
                    subtitle = tr(.keyDashboardGeneralAndRefreshPagesUpdateCheckFailedTryAgain, language: language)
                }
            }
            return DashboardUpdatePresentation(
                statusKind: .failed,
                subtitle: subtitle,
                shortSubtitle: localizedUpdateCheckFailureDetails(for: failure, language: language).map {
                    tr(.keyDashboardAboutPageUpdateFailed, arguments: [$0.reason], language: language)
                },
                buttonTitle: tr(.keyDashboardGeneralAndRefreshPagesRetry, language: language),
                buttonEnabled: true,
                performsInstall: false,
                showsReleaseNotesButton: failure == .installationFailed,
                showsUpdateBadge: failure == .installationFailed
            )
        }
    }

    private static func localizedUpdateCheckFailureDetails(
        for failure: UpdateFailure,
        language: AppLanguage
    ) -> (reason: String, suggestion: String)? {
        switch failure {
        case .network:
            return (
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonNetwork,
                    language: language
                ),
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionNetwork,
                    language: language
                )
            )
        case .httpStatus(let statusCode):
            let reasonKey: LocalizationKey
            switch statusCode {
            case 403:
                reasonKey = .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonHttpForbiddenValue
            case 404:
                reasonKey = .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonHttpNotFoundValue
            case 429:
                reasonKey = .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonHttpTooManyRequestsValue
            case 500...599:
                reasonKey = .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonHttpServerErrorValue
            default:
                reasonKey = .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonHttpStatusValue
            }
            let suggestionKey: LocalizationKey = statusCode == 429
                ? .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionHttpTooManyRequests
                : .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionHttp
            return (
                tr(
                    reasonKey,
                    arguments: [String(statusCode)],
                    language: language
                ),
                tr(suggestionKey, language: language)
            )
        case .rateLimited(let retryAfter):
            let suggestion: String
            if let retryAfter {
                let minutes = Int((retryAfter / 60.0).rounded(.up))
                suggestion = tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionRateLimitedWaitValue,
                    arguments: [String(minutes)],
                    language: language
                )
            } else {
                suggestion = tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionHttpTooManyRequests,
                    language: language
                )
            }
            return (
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonRateLimited,
                    language: language
                ),
                suggestion
            )
        case .invalidResponse:
            return (
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonInvalidResponse,
                    language: language
                ),
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionInvalidResponse,
                    language: language
                )
            )
        case .invalidReleaseVersion:
            return (
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonInvalidReleaseVersion,
                    language: language
                ),
                tr(
                    .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionInvalidReleaseVersion,
                    language: language
                )
            )
        case .assetUnavailable, .downloadFailed, .verificationFailed, .installationFailed, .invalidCurrentVersion:
            return nil
        }
    }
}

/// Keeps a row's existing controls side by side at normal widths and stacks
/// those same controls only when the settings row cannot fit them. The update
/// actions and refresh interval pairs both use this layout contract; their
/// controls retain their existing style, targets, and dimensions.
final class DashboardAdaptiveControlsStackView: NSStackView, SettingsRowAccessoryLayout {
    private var availableRowWidth: CGFloat = .greatestFiniteMagnitude
    private(set) var stacksControlsVertically = false
    var allowsTextDrivenDedicatedRow = false
    var minimumInlineLabelWidth: CGFloat = 0
    /// Opt-in: also stack the controls once the row's label no longer fits beside them side by side.
    var stacksWhenLabelCannotFitBeside = false

    func updateAvailableRowWidth(_ width: CGFloat) {
        let normalizedWidth = max(0, width)
        if abs(normalizedWidth - availableRowWidth) > 0.5 {
            availableRowWidth = normalizedWidth
        }
        updateOrientationIfNeeded()
    }

    /// Natural width of this accessory in its current orientation, composed
    /// from children rather than this stack's compressed `fittingSize`.
    var naturalAccessoryWidth: CGFloat {
        let visibleButtons = arrangedSubviews.filter { !$0.isHidden }
        let widths = visibleButtons.map(Self.naturalWidth(of:))
        if orientation == .vertical {
            return widths.max() ?? 0
        }
        return widths.reduce(0, +) + max(0, CGFloat(visibleButtons.count - 1)) * spacing
    }

    private var naturalHorizontalAccessoryWidth: CGFloat {
        let visibleButtons = arrangedSubviews.filter { !$0.isHidden }
        let buttonWidth = visibleButtons.reduce(CGFloat(0)) { total, view in
            max(total, Self.naturalWidth(of: view))
        }
        let totalWidth = visibleButtons.reduce(CGFloat(0)) { total, view in
            total + Self.naturalWidth(of: view)
        }
        return max(buttonWidth, totalWidth + max(0, CGFloat(visibleButtons.count - 1)) * spacing) + 1
    }

    override func layout() {
        updateOrientationIfNeeded()
        super.layout()
    }

    private func updateOrientationIfNeeded() {
        // Judged on the horizontal width, so stacking never feeds back into the decision.
        var horizontalLimit = naturalHorizontalAccessoryWidth
        if stacksWhenLabelCannotFitBeside {
            horizontalLimit += SettingsRowView.contentSpacing + minimumInlineLabelWidth
        }
        let wantsVertical = availableRowWidth > 0 && availableRowWidth + 0.5 < horizontalLimit
        let desiredOrientation: NSUserInterfaceLayoutOrientation = wantsVertical ? .vertical : .horizontal
        let orientationChanged = orientation != desiredOrientation
        let stackingChanged = stacksControlsVertically != wantsVertical
        if orientationChanged {
            orientation = desiredOrientation
            alignment = wantsVertical ? .trailing : .centerY
        }
        if stackingChanged {
            stacksControlsVertically = wantsVertical
        }
        if orientationChanged || stackingChanged {
            invalidateIntrinsicContentSize()
            superview?.needsLayout = true
            superview?.superview?.needsLayout = true
        }
    }

    override var intrinsicContentSize: NSSize {
        let visibleButtons = arrangedSubviews.filter { !$0.isHidden }
        guard !visibleButtons.isEmpty else { return .zero }
        if orientation == .vertical {
            return NSSize(
                width: naturalAccessoryWidth,
                height: visibleButtons.reduce(CGFloat(0)) { $0 + $1.fittingSize.height }
                    + max(0, CGFloat(visibleButtons.count - 1)) * spacing
            )
        }
        return NSSize(
            width: naturalAccessoryWidth,
            height: visibleButtons.map { $0.fittingSize.height }.max() ?? 0
        )
    }

    private static func naturalWidth(of view: NSView) -> CGFloat {
        if let stack = view as? NSStackView {
            let visible = stack.arrangedSubviews.filter { !$0.isHidden }
            let widths = visible.map(naturalWidth(of:))
            if stack.orientation == .vertical {
                return widths.max() ?? 0
            }
            return widths.reduce(0, +) + max(0, CGFloat(visible.count - 1)) * stack.spacing
        }
        let fitting = view.fittingSize.width
        return fitting.isFinite && fitting > 0 ? fitting : 0
    }

    func invalidateLayoutAfterContentChange() {
        // Button title and hidden-state changes can update the arranged views'
        // intrinsic sizes without invalidating this custom stack's cached row
        // width. Propagate the invalidation so the existing trailing anchor is
        // remeasured before the next window layout pass.
        updateOrientationIfNeeded()
        invalidateIntrinsicContentSize()
        needsLayout = true
        superview?.needsLayout = true
        superview?.superview?.needsLayout = true
    }
}

struct ClaudeTokenRefreshPresentation: Equatable {
    let isOn: Bool
    let dependencyEnabled: Bool
    let detail: String
    let linkPhrase: String?
    let statusLine: DashboardGeneralPage.ClaudeLoginLine?
}

final class ClaudeTokenRefreshSwitch: NSSwitch {
    var onToggle: ((Bool) -> Void)?
}

final class DashboardGeneralPage {
    struct Input {
        let preferences: AppPreferences
        let connectionSummaries: CCSwitchConnectionSummaries
        let relay: DashboardPreferencePageRelay
        let updateState: UpdateCheckState
        let showsAutomaticUpdateSettings: Bool
        let launchAtLoginState: LaunchAtLoginState
        let launchWithChatGPTState: LaunchWithChatGPTState
        let modSyncStatus: ModSyncStatus
        let modPanelState: ModPanelState
        let claudeLoginStatus: ClaudeLoginStatus
        let claudeTokenAutoRefresh: ClaudeTokenRefreshPresentation?
        let onClaudeTokenAutoRefresh: (Bool) -> Void
        let cachedAllowlistCountry: (String) -> String?

        init(
            preferences: AppPreferences,
            connectionSummaries: CCSwitchConnectionSummaries = .unknown,
            relay: DashboardPreferencePageRelay,
            updateState: UpdateCheckState,
            showsAutomaticUpdateSettings: Bool = UpdateSignatureVerifier().hasTrustedKeys,
            launchAtLoginState: LaunchAtLoginState = LaunchAtLoginState(status: .notRegistered),
            launchWithChatGPTState: LaunchWithChatGPTState = LaunchWithChatGPTState(status: .notRegistered),
            modSyncStatus: ModSyncStatus = .detecting,
            modPanelState: ModPanelState = .intro(dismissChecked: false),
            claudeLoginStatus: ClaudeLoginStatus = .unknown,
            claudeTokenAutoRefresh: ClaudeTokenRefreshPresentation? = nil,
            onClaudeTokenAutoRefresh: @escaping (Bool) -> Void = { _ in },
            cachedAllowlistCountry: @escaping (String) -> String? = { _ in nil }
        ) {
            self.preferences = preferences
            self.connectionSummaries = connectionSummaries
            self.relay = relay
            self.updateState = updateState
            self.showsAutomaticUpdateSettings = showsAutomaticUpdateSettings
            self.launchAtLoginState = launchAtLoginState
            self.launchWithChatGPTState = launchWithChatGPTState
            self.modSyncStatus = modSyncStatus
            self.modPanelState = modPanelState
            self.claudeLoginStatus = claudeLoginStatus
            self.claudeTokenAutoRefresh = claudeTokenAutoRefresh
            self.onClaudeTokenAutoRefresh = onClaudeTokenAutoRefresh
            self.cachedAllowlistCountry = cachedAllowlistCountry
        }
    }

    private var realtimeBoostRows: RealtimeBoostSettingsRows?

    private weak var timeZoneComboBox: DashboardTimeZoneComboBox?
    private weak var systemTimeZoneCheckbox: NSButton?

    private var updateSubtitleLabel: NSTextField?
    private weak var automaticDownloadSwitch: NSSwitch?
    private weak var automaticInstallSwitch: NSSwitch?
    private weak var automaticInstallRow: SettingsRowView?
    /// "Claude official calibration": dimmed while the IP allowlist keeps official requests off.
    private(set) var claudeCalibrationRow: SettingsRowView?
    private(set) var claudeCalibrationPopup: NSPopUpButton?
    private(set) var claudeTokenRefreshRow: SettingsRowView?
    private(set) var claudeTokenRefreshSwitch: ClaudeTokenRefreshSwitch?
    private var tokenRefreshPresentation: ClaudeTokenRefreshPresentation?
    private var tokenRefreshConfirmationGeneration = 0
    private var tokenRefreshConfirmationPending = false
    var scheduleTokenRefreshConfirmation: (TimeInterval, @escaping () -> Void) -> Void = { delay, action in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
    }
    var presentTokenRefreshAlert: (NSAlert, NSWindow, @escaping (NSApplication.ModalResponse) -> Void) -> Void = { alert, window, completion in
        alert.beginSheetModal(for: window, completionHandler: completion)
        // AppKit builds the native title and explanation during presentation. Leave them
        // readable, but only the command block’s copy button should offer copying.
        func disableSelection(in view: NSView) {
            if let label = view as? NSTextField, !label.isEditable { label.isSelectable = false }
            view.subviews.forEach(disableSelection(in:))
        }
        if let content = alert.window.contentView { disableSelection(in: content) }
    }
    /// The Claude card's section; its footnote summary toggles the comparison detail.
    private(set) var claudeSourcesSection: SettingsSectionView?
    private weak var claudeSourcesFootnoteLink: InlineRangeLinkTextField?
    private var claudeSourcesFootnoteInterval: TimeInterval = 0
    /// The search projection shows the detail open so matched words are on screen.
    private let expandsClaudeSourcesFootnote: Bool

    init(expandsClaudeSourcesFootnote: Bool = false) {
        self.expandsClaudeSourcesFootnote = expandsClaudeSourcesFootnote
    }
    private weak var claudeCalibrationLink: InlineRangeLinkTextField?
    private var claudeOfficialEnabled = true
    private(set) var claudeLoginStatus: ClaudeLoginStatus = .unknown
    private var claudeLoginTimeZone: TimeZone = .autoupdatingCurrent
    private var claudeLoginExpiryTimer: Timer?
    private weak var relay: DashboardPreferencePageRelay?
    private var updateButton: NSButton?
    private var updateNotesButton: NSButton?
    private var updateBadge: NSView?
    private weak var currentProviderDetailLabel: NSTextField?
    private weak var ccSwitchButton: NSButton?
    private var connectionSummaries: CCSwitchConnectionSummaries = .unknown
    private var launchAtLoginSwitch: NSSwitch?
    private var launchAtLoginSubtitleLabel: NSTextField?
    private var launchWithChatGPTSwitch: NSSwitch?
    private var launchWithChatGPTSubtitleLabel: NSTextField?
    private var launchWithChatGPTOpenSettingsButton: NSButton?
    private var launchWithChatGPTControls: DashboardAdaptiveControlsStackView?

    func make(_ input: Input) -> NSView {
        let modRows = RealtimeBoostSettingsRows(
            status: input.modSyncStatus, operation: input.modPanelState,
            onInstall: { [weak relay = input.relay] button in relay?.installModSync(button) },
            onShowDescription: { [weak relay = input.relay] button in relay?.manageModSync(button) })
        realtimeBoostRows = modRows
        let openButton = NSButton(
            title: Self.ccSwitchButtonTitle(installed: input.connectionSummaries.isCCSwitchInstalled),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.openCCSwitch(_:))
        )
        ccSwitchButton = openButton
        connectionSummaries = input.connectionSummaries
        let currentProviderRow = SettingsRowView(
            searchID: .keyDashboardGeneralAndRefreshPagesCcSwitch,
            title: tr(.keyDashboardGeneralAndRefreshPagesCcSwitch),
            detail: DashboardSettingsFormattedCopy.ccSwitchConnectionPlainText(input.connectionSummaries),
            accessoryView: openButton
        )
        currentProviderDetailLabel = currentProviderRow.detailLabel
        currentProviderRow.detailLabel.revealSearchablePrefixLength = 0
        applyConnectionSummaries()
        let system = SettingsSectionView(
            searchID: .keyDashboardGeneralDataSources,
            title: tr(.keyDashboardGeneralDataSources),
            contentViews: [currentProviderRow]
        )

        let launchAtLoginSwitch = DashboardSettingsComponents.makeSwitch(
            identifier: LaunchAtLoginController.toggleIdentifier,
            isOn: input.launchAtLoginState.status == .enabled,
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.launchAtLogin(_:))
        )
        let launchAtLoginRow = SettingsRowView(
            searchID: .keyDashboardGeneralAndRefreshPagesLaunchAtLogin,
            title: tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin),
            detail: launchAtLoginSubtitle(for: input.launchAtLoginState),
            accessoryView: launchAtLoginSwitch
        )
        apply(
            input.launchAtLoginState,
            to: launchAtLoginSwitch,
            subtitle: launchAtLoginRow.detailLabel
        )

        let silentLaunchSwitch = DashboardSettingsComponents.makeSwitch(
            identifier: AppPreferences.silentLaunchKey,
            isOn: input.preferences.silentLaunch,
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.toggle(_:))
        )
        let silentLaunchRow = SettingsRowView(
            searchID: .keyDashboardGeneralAndRefreshPagesSilentLaunch,
            title: tr(.keyDashboardGeneralAndRefreshPagesSilentLaunch),
            detail: tr(.keyDashboardGeneralAndRefreshPagesSilentLaunchDescription),
            accessoryView: silentLaunchSwitch
        )

        let launchWithChatGPTSwitch = DashboardSettingsComponents.makeSwitch(
            identifier: LaunchWithChatGPTController.toggleIdentifier,
            isOn: input.launchWithChatGPTState.status == .enabled
                || input.launchWithChatGPTState.status == .requiresApproval,
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.launchWithChatGPT(_:))
        )
        let launchWithChatGPTOpenSettingsButton = NSButton(
            title: tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginOpenSettings),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.openLaunchWithChatGPTSettings(_:))
        )
        launchWithChatGPTOpenSettingsButton.bezelStyle = .rounded
        let launchWithChatGPTControls = DashboardAdaptiveControlsStackView(
            views: [launchWithChatGPTOpenSettingsButton, launchWithChatGPTSwitch]
        )
        launchWithChatGPTControls.orientation = .horizontal
        launchWithChatGPTControls.alignment = .centerY
        launchWithChatGPTControls.spacing = 8
        let launchWithChatGPTRow = SettingsRowView(
            searchID: .keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT,
            title: tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT),
            detail: launchWithChatGPTSubtitle(for: input.launchWithChatGPTState),
            accessoryView: launchWithChatGPTControls
        )
        apply(
            input.launchWithChatGPTState,
            to: launchWithChatGPTSwitch,
            subtitle: launchWithChatGPTRow.detailLabel,
            openSettingsButton: launchWithChatGPTOpenSettingsButton
        )

        let startup = SettingsSectionView(
            searchID: .keyDashboardGeneralAndRefreshPagesStartup,
            title: tr(.keyDashboardGeneralAndRefreshPagesStartup),
            contentViews: [launchAtLoginRow, launchWithChatGPTRow]
        )

        let intervalTitle = { (seconds: TimeInterval) in
            tr(.keyDashboardOfficialEverySeconds, arguments: [String(Int(seconds))])
        }
        // Values saved before the shared option list (1 s, 2 s) show the nearest available choice.
        let savedAPIInterval = input.preferences.codexUsageRefreshInterval
        let selectedAPIInterval = AppPreferences.refreshIntervalOptions
            .min { abs($0 - savedAPIInterval) < abs($1 - savedAPIInterval) } ?? savedAPIInterval
        let activeRefreshPopup = DashboardSettingsComponents.makeIntervalPopUpButton(
            values: AppPreferences.refreshIntervalOptions.map { ($0, intervalTitle($0)) },
            selected: selectedAPIInterval,
            identifier: "codexUsageRefreshInterval",
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.interval(_:))
        )
        let officialActivePopup = DashboardSettingsComponents.makeIntervalPopUpButton(
            values: AppPreferences.officialUsageRefreshIntervals.map { ($0, intervalTitle($0)) },
            selected: input.preferences.officialUsageRefreshInterval, identifier: "officialUsageRefreshInterval",
            target: input.relay, action: #selector(DashboardPreferencePageRelay.interval(_:)))
        let claudeCalibrationPopup = DashboardSettingsComponents.makeIntervalPopUpButton(
            values: AppPreferences.claudeCalibrationIntervals.map {
                ($0, tr(.keyClaudeRefreshEveryMinutes, arguments: [String(Int($0 / 60))]))
            },
            selected: input.preferences.claudeCalibrationInterval,
            identifier: AppPreferences.claudeCalibrationIntervalKey,
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.interval(_:))
        )
        // Both selector rows share one structure: a right-aligned selector of identical width.
        let refreshPopupWidth = ceil(max(
            108, activeRefreshPopup.fittingSize.width, officialActivePopup.fittingSize.width,
            claudeCalibrationPopup.fittingSize.width
        ))
        func refreshControls(_ popup: NSPopUpButton) -> NSStackView {
            popup.translatesAutoresizingMaskIntoConstraints = false
            for constraint in popup.constraints where constraint.firstAttribute == .width {
                constraint.priority = .defaultHigh
            }
            let preferredWidth = popup.widthAnchor.constraint(equalToConstant: refreshPopupWidth)
            preferredWidth.priority = .defaultHigh
            preferredWidth.isActive = true
            // The wrapper takes the row's accessory sizing, so the popup keeps
            // the shared preferred width.
            let controls = NSStackView(views: [popup])
            controls.orientation = .vertical
            controls.alignment = .trailing
            return controls
        }
        let refreshButton = NSButton(
            title: tr(.keyDashboardGeneralAndRefreshPagesRefreshNow),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.manualRefresh(_:))
        )
        // One "Refresh" heading over two cards: the shared Codex/API selectors, then the
        // Claude rows (calibration and the Mod status).
        let refreshing = SettingsSectionView(
            searchID: .keyDashboardGeneralAndRefreshPagesRefresh,
            title: tr(.keyDashboardGeneralAndRefreshPagesRefresh),
            contentViews: [
                SettingsRowView(
                    searchID: .keyDashboardOfficialQuotaRefreshFrequency,
                    title: tr(.keyDashboardOfficialQuotaRefreshFrequency),
                    detail: tr(.keyDashboardRefreshOfficialScope),
                    titleAccessory: DashboardRefreshPage.agentIconStrip(["CodexIcon", "GrokIdle"]),
                    accessoryView: refreshControls(officialActivePopup)
                ),
                SettingsRowView(
                    searchID: .keyDashboardGeneralAndRefreshPagesBalanceUpdatesDuringTasks,
                    title: tr(.keyDashboardGeneralAndRefreshPagesBalanceUpdatesDuringTasks),
                    detail: tr(.keyDashboardRefreshAPIScope),
                    titleAccessory: DashboardRefreshPage.agentIconStrip(["symbol:key"], pointSize: 18),
                    accessoryView: refreshControls(activeRefreshPopup)
                )
            ]
        )
        let calibrationLink = InlineRangeLinkTextField()
        let calibrationRow = SettingsRowView(
            searchID: .keyClaudeQuotaCalibration,
            title: tr(.keyClaudeQuotaCalibration),
            detail: tr(.keyClaudeQuotaCalibrationDetail),
            detailLabel: calibrationLink,
            titleAccessory: DashboardRefreshPage.agentIconStrip(["Claude"], tag: tr(.keyClaudeSourceTagAllClients)),
            accessoryView: refreshControls(claudeCalibrationPopup)
        )
        claudeCalibrationRow = calibrationRow
        claudeCalibrationLink = calibrationLink
        self.claudeCalibrationPopup = claudeCalibrationPopup
        relay = input.relay
        claudeLoginStatus = input.claudeLoginStatus
        claudeLoginTimeZone = input.preferences.effectiveDisplayTimeZone
        refreshClaudeOfficialEnabled(input.preferences.claudeEgressGuardEnabled)
        let tokenSwitch = ClaudeTokenRefreshSwitch()
        tokenSwitch.identifier = .init(AppPreferences.claudeTokenAutoRefreshEnabledKey)
        tokenSwitch.target = input.relay
        tokenSwitch.action = #selector(DashboardPreferencePageRelay.claudeTokenAutoRefresh(_:))
        let tokenRefreshRow = SettingsRowView(searchID: .keyClaudeTokenRefreshTitle,
                                              title: tr(.keyClaudeTokenRefreshTitle), detail: "",
                                              detailLabel: InlineRangeLinkTextField(),
                                              titleAccessory: DashboardRefreshPage.agentIconStrip(["Claude"]),
                                              accessoryView: tokenSwitch)
        let preferences = input.preferences
        let onTokenToggle = input.onClaudeTokenAutoRefresh
        let cachedAllowlistCountry = input.cachedAllowlistCountry
        tokenRefreshConfirmationGeneration += 1
        tokenRefreshConfirmationPending = false
        tokenSwitch.onToggle = { [weak self, weak tokenSwitch] enabled in
            guard let self, let tokenSwitch else { return }
            self.handleTokenRefreshToggle(enabled, sender: tokenSwitch, preferences: preferences,
                                          cachedCountry: cachedAllowlistCountry, save: onTokenToggle)
        }
        claudeTokenRefreshRow = tokenRefreshRow
        claudeTokenRefreshSwitch = tokenSwitch
        tokenRefreshPresentation = nil
        refreshClaudeTokenAutoRefresh(input.claudeTokenAutoRefresh ?? Self.claudeTokenRefreshPresentation(
            enabled: preferences.claudeTokenAutoRefreshEnabled, guardEnabled: preferences.claudeEgressGuardEnabled,
            allowedIPs: preferences.claudeEgressGuardAllowedIPs, mod: .detecting, state: .idle))
        let sourceFootnote = InlineRangeLinkTextField()
        let refreshingClaude = SettingsSectionView(
            searchID: .keyClaudeQuotaSourcesFootnote,
            title: "",
            contentViews: [
                calibrationRow,
                tokenRefreshRow,
                modRows.statusRow.searchable(as: .modCardRowTitle)
            ],
            footnoteDetail: "",
            footnoteLabel: sourceFootnote
        )
        claudeSourcesSection = refreshingClaude
        claudeSourcesFootnoteLink = sourceFootnote
        refreshingClaude.setFootnoteDetailExpanded(expandsClaudeSourcesFootnote, animated: false)
        refreshingClaude.onFootnoteDetailExpansionChanged = { [weak self] in
            guard let self else { return }
            self.refreshClaudeSourcesFootnote(calibrationInterval: self.claudeSourcesFootnoteInterval)
        }
        refreshClaudeSourcesFootnote(calibrationInterval: input.preferences.claudeCalibrationInterval)
        let refreshNow = SettingsSectionView(
            title: "",
            contentViews: [
                SettingsRowView(
                    searchID: .keyDashboardGeneralAndRefreshPagesBalanceData,
                    title: tr(.keyDashboardGeneralAndRefreshPagesBalanceData),
                    detail: tr(.keyDashboardGeneralAndRefreshPagesReloadTheCurrentProviderNow),
                    accessoryView: refreshButton
                )
            ]
        )

        let languagePopup = DashboardSettingsComponents.makePopUpButton(
            identifier: AppLanguage.preferenceKey,
            items: zip(
                AppLanguage.allCases,
                DashboardSettingsFormattedCopy.languageMenuTitles()
            ).map { language, title in
                DashboardSettingsComponents.PopUpItem(
                    title: title,
                    representedObject: language.rawValue
                )
            },
            selectedIndex: AppLanguage.allCases.firstIndex(of: AppLanguage.selected),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.language(_:)),
            ignoresScrollWheel: true
        )
        let updatePresentation = DashboardUpdatePresentation.make(for: input.updateState)
        let updateBadge = DashboardUpdateBadgeView()
        updateBadge.isHidden = !updatePresentation.showsUpdateBadge
        let updateButton = NSButton(
            title: updatePresentation.buttonTitle,
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.update(_:))
        )
        updateButton.identifier = NSUserInterfaceItemIdentifier("checkForUpdatesButton")
        updateButton.bezelStyle = .rounded
        let updateNotesButton = NSButton(
            title: tr(.keyDashboardGeneralAndRefreshPagesViewReleaseNotes),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.openUpdateNotes(_:))
        )
        updateNotesButton.identifier = NSUserInterfaceItemIdentifier("viewUpdateNotesButton")
        updateNotesButton.bezelStyle = .rounded
        apply(updatePresentation, to: updateNotesButton)
        let updateChannelPopup = DashboardSettingsComponents.makePopUpButton(
            identifier: AppPreferences.updateChannelKey,
            items: UpdateChannel.allCases.map {
                DashboardSettingsComponents.PopUpItem(
                    title: $0.localizedTitle(),
                    representedObject: $0.rawValue
                )
            },
            selectedIndex: UpdateChannel.allCases.firstIndex(of: input.preferences.updateChannel),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.updateChannel(_:))
        )
        updateChannelPopup.widthAnchor.constraint(equalToConstant: 112).isActive = true
        let updateChannelRow = SettingsRowView(
            searchID: .keyDashboardGeneralAndRefreshPagesUpdateChannel,
            title: tr(.keyDashboardGeneralAndRefreshPagesUpdateChannel),
            detail: tr(.keyDashboardGeneralAndRefreshPagesUpdateChannelDescription),
            accessoryView: updateChannelPopup
        )
        let updateControls = DashboardAdaptiveControlsStackView(views: [updateNotesButton, updateButton])
        updateControls.orientation = .horizontal
        updateControls.alignment = .centerY
        updateControls.spacing = 8
        updateControls.minimumInlineLabelWidth = SettingsRowView.minimumInlineLabelWidth
        updateControls.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateControls.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let updateRow = SettingsRowView(
            searchID: .keyDashboardGeneralAndRefreshPagesCheckForUpdates3,
            title: tr(.keyDashboardGeneralAndRefreshPagesCheckForUpdates3),
            detail: updatePresentation.subtitle,
            titleAccessory: updateBadge,
            accessoryView: updateControls
        )
        var appUpdateRows = [updateRow, updateChannelRow]
        if input.showsAutomaticUpdateSettings {
            let downloadSwitch = DashboardSettingsComponents.makeSwitch(
                identifier: AppPreferences.automaticDownloadKey,
                isOn: false,
                target: input.relay,
                action: #selector(DashboardPreferencePageRelay.toggle(_:))
            )
            automaticDownloadSwitch = downloadSwitch
            appUpdateRows.append(SettingsRowView(
                searchID: .keyDashboardGeneralAndRefreshPagesAutomaticDownload,
                title: tr(.keyDashboardGeneralAndRefreshPagesAutomaticDownload),
                detail: tr(.keyDashboardGeneralAndRefreshPagesAutomaticDownloadDescription),
                accessoryView: downloadSwitch
            ))
            let installSwitch = DashboardSettingsComponents.makeSwitch(
                identifier: AppPreferences.automaticInstallKey,
                isOn: false,
                target: input.relay,
                action: #selector(DashboardPreferencePageRelay.toggle(_:))
            )
            let installRow = SettingsRowView(
                searchID: .keyDashboardGeneralAndRefreshPagesAutomaticInstall,
                title: tr(.keyDashboardGeneralAndRefreshPagesAutomaticInstall),
                detail: tr(.keyDashboardGeneralAndRefreshPagesAutomaticInstallDescription),
                accessoryView: installSwitch
            )
            automaticInstallSwitch = installSwitch
            automaticInstallRow = installRow
            appUpdateRows.append(installRow)
            refreshAutomaticUpdatePreference(input.preferences)
        }
        updateRow.detailLabel.identifier = NSUserInterfaceItemIdentifier("checkForUpdatesSubtitle")
        updateRow.detailLabel.revealSearchablePrefixLength = 0
        apply(updatePresentation, to: updateButton, subtitle: updateRow.detailLabel)
        self.updateSubtitleLabel = updateRow.detailLabel
        self.updateButton = updateButton
        self.updateNotesButton = updateNotesButton
        self.updateBadge = updateBadge
        self.launchAtLoginSwitch = launchAtLoginSwitch
        self.launchAtLoginSubtitleLabel = launchAtLoginRow.detailLabel
        self.launchWithChatGPTSwitch = launchWithChatGPTSwitch
        self.launchWithChatGPTSubtitleLabel = launchWithChatGPTRow.detailLabel
        self.launchWithChatGPTOpenSettingsButton = launchWithChatGPTOpenSettingsButton
        self.launchWithChatGPTControls = launchWithChatGPTControls

        let timeZoneComboBox = DashboardTimeZoneComboBox(preferences: input.preferences, relay: input.relay)
        let systemTimeZoneCheckbox = NSButton(
            checkboxWithTitle: tr(.keyTimeZoneSystem),
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.followSystemTimeZone(_:))
        )
        systemTimeZoneCheckbox.identifier = NSUserInterfaceItemIdentifier(AppPreferences.displayTimeZoneKey + ".system")
        systemTimeZoneCheckbox.state = input.preferences.displayTimeZoneSelection == .system ? .on : .off
        let timeZoneControls = DashboardAdaptiveControlsStackView(views: [systemTimeZoneCheckbox, timeZoneComboBox])
        timeZoneControls.orientation = .horizontal
        timeZoneControls.alignment = .centerY
        timeZoneControls.spacing = 12
        timeZoneControls.minimumInlineLabelWidth = SettingsRowView.minimumInlineLabelWidth
        timeZoneControls.stacksWhenLabelCannotFitBeside = true
        timeZoneControls.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeZoneControls.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.timeZoneComboBox = timeZoneComboBox
        self.systemTimeZoneCheckbox = systemTimeZoneCheckbox
        let app = SettingsSectionView(
            searchID: .keyDashboardGeneralAndRefreshPagesApplication,
            title: tr(.keyDashboardGeneralAndRefreshPagesApplication),
            contentViews: [
                SettingsRowView(
                    searchID: .keyDashboardGeneralAndRefreshPagesLanguage,
                    title: tr(.keyDashboardGeneralAndRefreshPagesLanguage),
                    detail: tr(.keyDashboardGeneralAndRefreshPagesChangesApplyToTheEntireInterfaceImmediately),
                    accessoryView: languagePopup
                ),
                SettingsRowView(
                    searchID: .keyTimeZoneTitle,
                    title: tr(.keyTimeZoneTitle),
                    detail: tr(.keyTimeZoneDescription),
                    accessoryView: timeZoneControls
                )
            ]
        )
        let appUpdate = SettingsSectionView(
            title: "",
            contentViews: appUpdateRows
        )
        return DashboardSettingsComponents.makeSettingsPageContent(groups: [
            [system], [refreshing, refreshingClaude, refreshNow],
            [startup, SettingsSectionView(title: "", contentViews: [silentLaunchRow])],
            [app, appUpdate]
        ])
    }

    func refreshModSync(_ status: ModSyncStatus?, operation: ModPanelState?) {
        realtimeBoostRows?.update(status: status ?? .detecting, operation: operation ?? .intro(dismissChecked: false))
    }

    /// Footnote under the Claude card comparing official calibration and the Mod. Its first
    /// paragraph is the always-visible summary; the rest (which quotes the chosen interval)
    /// opens under it from an inline link. The copy is one localized string with "\n\n"
    /// between paragraphs.
    static func claudeSourcesFootnoteParts(
        calibrationInterval: TimeInterval, language: AppLanguage = .selected
    ) -> (summary: String, detail: String) {
        let full = tr(.keyClaudeQuotaSourcesFootnote, arguments: [String(Int(calibrationInterval / 60))], language: language)
        var paragraphs = full.components(separatedBy: "\n\n")
        let summary = paragraphs.removeFirst()
        return (summary, paragraphs.joined(separator: "\n"))
    }

    /// The summary with its trailing show/hide link; CJK full stops already carry their own gap.
    static func claudeSourcesFootnoteSummaryLine(
        _ summary: String, expanded: Bool, language: AppLanguage = .selected
    ) -> (text: String, link: String) {
        let link = tr(expanded ? .keyClaudeQuotaSourcesFootnoteHide : .keyClaudeQuotaSourcesFootnoteShow, language: language)
        let separator = summary.last.map { "。！？".contains($0) } == true ? "" : " "
        return (summary + separator + link, link)
    }

    /// Every rendering of the footnote, for the settings search corpus.
    static func claudeSourcesFootnoteSearchCopy() -> [String] {
        AppPreferences.claudeCalibrationIntervals.flatMap { interval -> [String] in
            let parts = claudeSourcesFootnoteParts(calibrationInterval: interval)
            return [
                claudeSourcesFootnoteSummaryLine(parts.summary, expanded: false).text,
                claudeSourcesFootnoteSummaryLine(parts.summary, expanded: true).text,
                parts.detail
            ]
        }
    }

    /// Rewrites the footnote in place, e.g. when the calibration interval changes.
    func refreshClaudeSourcesFootnote(calibrationInterval: TimeInterval) {
        claudeSourcesFootnoteInterval = calibrationInterval
        guard let section = claudeSourcesSection, let label = claudeSourcesFootnoteLink else { return }
        let parts = Self.claudeSourcesFootnoteParts(calibrationInterval: calibrationInterval)
        let line = Self.claudeSourcesFootnoteSummaryLine(parts.summary, expanded: section.isFootnoteDetailExpanded)
        section.setFootnoteDetailText(parts.detail)
        guard label.stringValue != line.text else { return }
        label.setContent(line.text, linkPhrase: line.link) { [weak self] in
            self?.toggleClaudeSourcesFootnote()
        }
        DashboardSettingsComponents.invalidateHostedSettingsRowHeight(for: label)
    }

    private func toggleClaudeSourcesFootnote() {
        guard let section = claudeSourcesSection else { return }
        section.setFootnoteDetailExpanded(!section.isFootnoteDetailExpanded, animated: true)
        onSearchableCopyChanged?()
    }

    func toggleClaudeSourcesFootnoteForTesting() { claudeSourcesFootnoteLink?.onActivate?() }
    var claudeSourcesFootnoteLinkForTesting: InlineRangeLinkTextField? { claudeSourcesFootnoteLink }

    /// The login line under the calibration row's description, worded like the Mod row's
    /// status line: a coloured dot, a status word, then " · "-joined facts and what to do.
    struct ClaudeLoginLine: Equatable {
        enum Tone: Equatable { case good, warning, neutral }
        let tone: Tone
        let text: String
    }

    private func handleTokenRefreshToggle(_ enabled: Bool, sender: NSSwitch, preferences: AppPreferences,
                                          cachedCountry: @escaping (String) -> String?, save: @escaping (Bool) -> Void) {
        guard let presentation = tokenRefreshPresentation, presentation.dependencyEnabled else { return }
        tokenRefreshConfirmationGeneration += 1
        tokenRefreshConfirmationPending = enabled && !presentation.isOn
        guard enabled else {
            if presentation.isOn { save(false) }
            return
        }
        guard !presentation.isOn else { return }
        let generation = tokenRefreshConfirmationGeneration
        scheduleTokenRefreshConfirmation(DashboardSettingsComponents.switchAnimationDuration) { [weak self, weak sender] in
            guard let self, let sender, self.tokenRefreshConfirmationGeneration == generation else { return }
            guard self.tokenRefreshPresentation?.dependencyEnabled == true, sender.state == .on,
                  let window = sender.window, window.attachedSheet == nil else {
                self.tokenRefreshConfirmationPending = false
                if sender.state != .off { sender.animator().state = .off }
                return
            }
            let ips = EgressIPAddress.sanitizedList(preferences.claudeEgressGuardAllowedIPs)
            if ips.isEmpty {
                sender.animator().state = .off
            }
            let alert = Self.claudeTokenRefreshAlert(ips: ips, cachedCountry: cachedCountry)
            self.presentTokenRefreshAlert(alert, window) { [weak self, weak sender] response in
                guard let self, let sender, self.tokenRefreshConfirmationGeneration == generation else { return }
                self.tokenRefreshConfirmationPending = false
                let accepted = response == .alertFirstButtonReturn
                if !ips.isEmpty, accepted, self.tokenRefreshPresentation?.dependencyEnabled == true,
                   sender.state == .on, EgressIPAddress.sanitizedList(preferences.claudeEgressGuardAllowedIPs) == ips {
                    save(true)
                    // A dependency can change just before the app handles the save. Do not
                    // leave the provisional ON state visible if the app declined it.
                    if self.tokenRefreshPresentation?.isOn == true { return }
                }
                if sender.state != .off { sender.animator().state = .off }
                if ips.isEmpty, accepted { self.relay?.openEgressGuardSettings(nil) }
            }
        }
    }

    static func claudeTokenRefreshPresentation(enabled: Bool, guardEnabled: Bool, allowedIPs: [String],
                                                mod: ClaudeTokenRefreshModAvailability, state: ClaudeTokenRefreshState,
                                                settingsConflict: @autoclosure () -> String? = nil,
                                                routeUnsupported: @autoclosure () -> Bool = false,
                                                now: Date = Date(), timeZone: TimeZone = .autoupdatingCurrent) -> ClaudeTokenRefreshPresentation {
        guard guardEnabled else {
            return .init(isOn: enabled, dependencyEnabled: false, detail: tr(.keyClaudeTokenRefreshOffDetail),
                         linkPhrase: tr(.keyClaudeQuotaCalibrationOffLink), statusLine: nil)
        }
        let detail = tr(.keyClaudeTokenRefreshDetail)
        let modStatus: LocalizationKey? = switch mod {
        case .detecting: .keyClaudeTokenRefreshModDetecting
        case .unavailable: .keyClaudeTokenRefreshModRequired
        case .unknown: .keyClaudeTokenRefreshModUnknown
        case .available: nil
        }
        if let modStatus {
            return .init(isOn: enabled, dependencyEnabled: false, detail: detail, linkPhrase: nil,
                         statusLine: .init(tone: .neutral, text: tr(modStatus)))
        }
        func dateText(_ key: LocalizationKey, _ date: Date) -> String {
            tr(key, arguments: [OfficialQuotaResetFormatter.bankedResetString(
                for: date, relativeTo: now, timeZone: timeZone, includeExpired: true) ?? ""])
        }
        func line(_ tone: ClaudeLoginLine.Tone, _ parts: [String]) -> ClaudeLoginLine {
            .init(tone: tone, text: parts.joined(separator: " · "))
        }
        let status: ClaudeLoginLine
        let on = tr(.keyClaudeTokenRefreshStatusOn)
        let armed = line(.good, [on, tr(.keyClaudeTokenRefreshStatusArmed)])
        if !enabled {
            status = line(.neutral, [tr(.keyClaudeTokenRefreshStatusOff)])
        } else if EgressIPAddress.sanitizedList(allowedIPs).isEmpty {
            status = line(.warning, [tr(.keyClaudeTokenRefreshStatusInactive), tr(.keyClaudeTokenRefreshReasonNoTargets)])
        } else {
            switch state {
            case .paused:
                status = line(.warning, [tr(.keyClaudeTokenRefreshStatusPaused), tr(.keyClaudeTokenRefreshReasonLoginInvalid)])
            case .running:
                status = line(.neutral, [on, tr(.keyClaudeTokenRefreshStatusRunning)])
            case .idle, .succeeded, .failed:
                if let variable = settingsConflict() {
                    status = line(.warning, [on, tr(.keyClaudeTokenRefreshReasonSettingsEnv, arguments: [variable])])
                } else if routeUnsupported() {
                    status = line(.warning, [on, tr(.keyClaudeTokenRefreshReasonRouteUnsupported)])
                } else if case let .succeeded(at) = state {
                    status = line(.good, [on, dateText(.keyClaudeTokenRefreshStatusSucceeded, at)])
                } else if case let .failed(failure, nextTryAt) = state {
                    switch failure {
                    case .settingsEnv, .routeUnsupported:
                        status = armed
                    default:
                        var parts = [tr(.keyClaudeTokenRefreshStatusFailed), tokenRefreshFailureText(failure)]
                        if let nextTryAt { parts.append(dateText(.keyClaudeTokenRefreshStatusNextTry, nextTryAt)) }
                        status = line(.warning, parts)
                    }
                } else {
                    status = armed
                }
            }
        }
        return .init(isOn: enabled, dependencyEnabled: true, detail: detail, linkPhrase: nil, statusLine: status)
    }

    private static func tokenRefreshFailureText(_ failure: ClaudeTokenRefreshFailure) -> String {
        switch failure {
        case .egress(.mismatch): return tr(.keyClaudeTokenRefreshReasonMismatch)
        case .egress(.unsupportedRegion): return tr(.keyClaudeTokenRefreshReasonUnsupportedRegion)
        case .egress(.noTargets): return tr(.keyClaudeTokenRefreshReasonNoTargets)
        case .egress: return tr(.keyClaudeTokenRefreshReasonCheckFailed)
        case .routeUnsupported: return tr(.keyClaudeTokenRefreshReasonRouteUnsupported)
        case let .settingsEnv(variable): return tr(.keyClaudeTokenRefreshReasonSettingsEnv, arguments: [variable])
        case .claudeNotFound: return tr(.keyClaudeTokenRefreshReasonClaudeNotFound)
        case .launchFailed: return tr(.keyClaudeTokenRefreshReasonCommandFailed, arguments: ["-"])
        case let .commandFailed(exitCode): return tr(.keyClaudeTokenRefreshReasonCommandFailed, arguments: [String(exitCode)])
        case .timedOut: return tr(.keyClaudeTokenRefreshReasonTimedOut)
        }
    }

    static func claudeTokenRefreshAlert(ips: [String], cachedCountry: (String) -> String? = { _ in nil }) -> NSAlert {
        let alert = NSAlert()
        // Set the icon explicitly: the default app icon can be omitted in a sheet.
        // NSAlert puts an explicit icon above the title, outside the accessory.
        alert.icon = BalanceBarAppIcon.image()
        alert.messageText = tr(ips.isEmpty ? .keyClaudeTokenRefreshEmptyTitle : .keyClaudeTokenRefreshConfirmTitle)
        alert.informativeText = tr(ips.isEmpty ? .keyClaudeTokenRefreshEmptyMessage : .keyClaudeTokenRefreshConfirmMessage)
        if !ips.isEmpty {
            let command = "claude plugin marketplace update balancebar-mods"
            let width = max(300, CopyableCommandBlockView.singleLineWidth(for: command))
            let block = CopyableCommandBlockView(command: command, width: width)
            let entries = ips.map { ip in
                let country = cachedCountry(ip).map { " " + IPCountryCode.displayTitle($0) } ?? ""
                return "• \(ip)\(country)"
            }.joined(separator: "\n")
            let allowlist = NSTextField(wrappingLabelWithString: tr(.keyClaudeTokenRefreshConfirmAllowlist,
                                                                    arguments: [entries]))
            allowlist.font = .systemFont(ofSize: NSFont.systemFontSize)
            allowlist.textColor = .labelColor
            // The accessory is wider than the native alert text. Inset only the
            // allowlist so its text aligns with the body; leave the command box full width.
            let textInset: CGFloat = 6
            let allowlistContainer = NSView()
            allowlist.preferredMaxLayoutWidth = width - 2 * textInset
            allowlist.translatesAutoresizingMaskIntoConstraints = false
            allowlistContainer.addSubview(allowlist)
            let accessory = NSStackView(views: [block, allowlistContainer])
            accessory.orientation = .vertical
            accessory.alignment = .leading
            accessory.spacing = 8
            NSLayoutConstraint.activate([
                block.widthAnchor.constraint(equalToConstant: width),
                allowlistContainer.widthAnchor.constraint(equalToConstant: width),
                allowlist.leadingAnchor.constraint(equalTo: allowlistContainer.leadingAnchor, constant: textInset),
                allowlist.trailingAnchor.constraint(equalTo: allowlistContainer.trailingAnchor, constant: -textInset),
                allowlist.topAnchor.constraint(equalTo: allowlistContainer.topAnchor),
                allowlist.bottomAnchor.constraint(equalTo: allowlistContainer.bottomAnchor),
            ])
            accessory.setFrameSize(NSSize(width: width, height: ceil(accessory.fittingSize.height)))
            alert.accessoryView = accessory
        }
        alert.addButton(withTitle: tr(ips.isEmpty ? .keyClaudeTokenRefreshEmptyOpenSettings : .keyClaudeTokenRefreshConfirmTurnOn))
            .keyEquivalent = "\r"
        let cancel = alert.addButton(withTitle: tr(.keyClaudeTokenRefreshConfirmCancel))
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        return alert
    }

    @discardableResult
    func refreshClaudeTokenAutoRefresh(_ presentation: ClaudeTokenRefreshPresentation) -> Bool {
        guard let row = claudeTokenRefreshRow, presentation != tokenRefreshPresentation else { return false }
        tokenRefreshPresentation = presentation
        row.setDependencyEnabled(presentation.dependencyEnabled)
        if tokenRefreshConfirmationPending, !presentation.dependencyEnabled || presentation.isOn {
            tokenRefreshConfirmationGeneration += 1
            tokenRefreshConfirmationPending = false
        }
        // An unrelated status redraw must not reverse the native slide while confirmation is pending.
        if !tokenRefreshConfirmationPending, let toggle = claudeTokenRefreshSwitch {
            let savedState: NSControl.StateValue = presentation.isOn ? .on : .off
            if toggle.state != savedState { toggle.animator().state = savedState }
        }
        let label = row.detailLabel as? InlineRangeLinkTextField
        label?.revealSearchablePrefixLength = nil
        if let link = presentation.linkPhrase {
            let detail = presentation.detail + "\n" + link
            row.updateDetail(detail)
            label?.setContent(detail, linkPhrase: link) { [weak self] in self?.relay?.openEgressGuardSettings(nil) }
        } else {
            label?.setContent("", linkPhrase: nil, onActivate: nil)
            if let status = presentation.statusLine {
                Self.applyStatusDetail(to: row, description: presentation.detail, line: status)
            } else {
                row.updateDetail(presentation.detail)
            }
        }
        return true
    }

    static func claudeLoginLine(_ status: ClaudeLoginStatus, now: Date = Date(),
                                timeZone: TimeZone = .autoupdatingCurrent) -> ClaudeLoginLine {
        func time(_ date: Date) -> String {
            tr(.keyClaudeLoginExpiresAt, arguments: [
                OfficialQuotaResetFormatter.bankedResetString(
                    for: date, relativeTo: now, timeZone: timeZone, includeExpired: true) ?? ""
            ])
        }
        func line(_ tone: ClaudeLoginLine.Tone, _ parts: [String]) -> ClaudeLoginLine {
            ClaudeLoginLine(tone: tone, text: parts.joined(separator: " · "))
        }
        let expired = [tr(.keyClaudeLoginStatusExpired)]
        switch status {
        case .unknown:
            return line(.neutral, [tr(.keyClaudeLoginStatusDetecting)])
        case .unreadable:
            return line(.warning, [tr(.keyClaudeLoginStatusUnreadable), tr(.keyClaudeLoginReasonKeychain),
                                   tr(.keyClaudeLoginActionRetry)])
        case .signedOut:
            return line(.neutral, [tr(.keyClaudeLoginStatusSignedOut), tr(.keyClaudeLoginActionSignIn)])
        case let .signedIn(expiresAt?) where expiresAt <= now,
             let .rejected(expiresAt?) where expiresAt <= now:
            // Expired by time: Claude Code renews the token the next time it is used.
            return line(.warning, expired + [time(expiresAt), tr(.keyClaudeLoginActionRenew)])
        case .rejected:
            // Refused before its expiry: the login itself was revoked.
            return line(.warning, expired + [tr(.keyClaudeLoginReasonRejected), tr(.keyClaudeLoginActionRelogin)])
        case let .signedIn(expiresAt):
            return line(.good, [tr(.keyClaudeLoginStatusSignedIn)] + (expiresAt.map { [time($0)] } ?? []))
        }
    }

    /// Every fixed piece of the login line, for the settings search corpus.
    static let claudeLoginSearchKeys: [LocalizationKey] = [
        .keyClaudeLoginStatusDetecting, .keyClaudeLoginStatusUnreadable, .keyClaudeLoginReasonKeychain,
        .keyClaudeLoginActionRetry, .keyClaudeLoginStatusSignedOut, .keyClaudeLoginActionSignIn,
        .keyClaudeLoginStatusExpired, .keyClaudeLoginActionRenew, .keyClaudeLoginReasonRejected,
        .keyClaudeLoginActionRelogin, .keyClaudeLoginStatusSignedIn
    ]

    /// New login facts (after each official request) or a new display time zone.
    /// Returns whether the shown login line changed.
    @discardableResult
    func refreshClaudeLogin(_ status: ClaudeLoginStatus, timeZone: TimeZone) -> Bool {
        guard status != claudeLoginStatus || timeZone != claudeLoginTimeZone else { return false }
        claudeLoginStatus = status
        claudeLoginTimeZone = timeZone
        guard claudeOfficialEnabled else { return false }
        applyClaudeLoginDetail()
        return true
    }

    /// Called when the page rewrites searchable copy by itself (the login line's expiry redraw,
    /// the footnote link's wording), so search can drop its stale index.
    var onSearchableCopyChanged: (() -> Void)?

    private func applyClaudeLoginDetail() {
        guard let row = claudeCalibrationRow else { return }
        let now = Date()
        let line = Self.claudeLoginLine(claudeLoginStatus, now: now, timeZone: claudeLoginTimeZone)
        Self.applyStatusDetail(to: row, description: tr(.keyClaudeQuotaCalibrationDetail), line: line)
        scheduleClaudeLoginExpiryRedraw(now: now)
    }

    private static func applyStatusDetail(to row: SettingsRowView, description: String, line: ClaudeLoginLine) {
        row.updateDetail(description + "\n" + RealtimeBoostSettingsRows.dotPrefix + line.text)
        let label = row.detailLabel
        label.revealSearchablePrefixLength = (description as NSString).length
        let font = label.font ?? .systemFont(ofSize: NSFont.smallSystemFontSize)
        let text = NSMutableAttributedString(string: label.stringValue, attributes: [
            .font: font, .foregroundColor: label.textColor ?? NSColor.secondaryLabelColor])
        let dotFont = NSFont.systemFont(ofSize: font.pointSize * 0.7)
        let dotColor: NSColor = switch line.tone {
        case .good: .systemGreen
        case .warning: .systemOrange
        case .neutral: .tertiaryLabelColor
        }
        text.addAttributes([
            .font: dotFont, .foregroundColor: dotColor,
            .baselineOffset: (font.capHeight - dotFont.capHeight) / 2,
        ], range: NSRange(location: (description as NSString).length + 1, length: 1))
        label.attributedStringValue = text
        row.invalidateAfterContentChange()
    }

    /// A signed-in line turns into the expired one when its time passes, even with no request
    /// in between (e.g. calibration paused while the Mod is live).
    private func scheduleClaudeLoginExpiryRedraw(now: Date) {
        claudeLoginExpiryTimer?.invalidate()
        claudeLoginExpiryTimer = nil
        guard case let .signedIn(expiresAt?) = claudeLoginStatus, expiresAt > now else { return }
        let timer = Timer(fire: expiresAt.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            guard let self, self.claudeOfficialEnabled else { return }
            self.applyClaudeLoginDetail()
            self.onSearchableCopyChanged?()
        }
        RunLoop.main.add(timer, forMode: .common)
        claudeLoginExpiryTimer = timer
    }

    /// With the IP allowlist off no official request is sent, so the calibration interval does
    /// nothing: the row is dimmed like a dependent System Settings control and says where to turn
    /// requests back on. The saved interval is kept.
    func refreshClaudeOfficialEnabled(_ enabled: Bool) {
        guard let row = claudeCalibrationRow else { return }
        row.setDependencyEnabled(enabled)
        claudeOfficialEnabled = enabled
        guard !enabled else {
            claudeCalibrationLink?.setContent("", linkPhrase: nil, onActivate: nil)
            applyClaudeLoginDetail()
            return
        }
        claudeLoginExpiryTimer?.invalidate()
        claudeLoginExpiryTimer = nil
        // The explanation, then on its own line a link to Settings › Advanced.
        let link = tr(.keyClaudeQuotaCalibrationOffLink)
        let detail = "\(tr(.keyClaudeQuotaCalibrationOffDetail))\n\(link)"
        row.detailLabel.revealSearchablePrefixLength = nil
        row.updateDetail(detail)
        claudeCalibrationLink?.setContent(detail, linkPhrase: link) { [weak self] in
            self?.relay?.openEgressGuardSettings(nil)
        }
    }

    var claudeCalibrationLinkForTesting: InlineRangeLinkTextField? { claudeCalibrationLink }

    func refreshDisplayTimeZone(_ selection: AppTimeZoneSelection) {
        systemTimeZoneCheckbox?.state = selection == .system ? .on : .off
        timeZoneComboBox?.apply(selection)
    }

    func refreshLaunchAtLogin(_ state: LaunchAtLoginState) {
        guard let launchAtLoginSwitch,
              let launchAtLoginSubtitleLabel
        else { return }
        apply(
            state,
            to: launchAtLoginSwitch,
            subtitle: launchAtLoginSubtitleLabel
        )
        launchAtLoginSwitch.superview?.needsLayout = true
        launchAtLoginSubtitleLabel.superview?.needsLayout = true
        launchAtLoginSubtitleLabel.superview?.superview?.needsLayout = true
    }

    func refreshLaunchWithChatGPT(_ state: LaunchWithChatGPTState) {
        guard let launchWithChatGPTSwitch,
              let launchWithChatGPTSubtitleLabel,
              let launchWithChatGPTOpenSettingsButton
        else { return }
        apply(
            state,
            to: launchWithChatGPTSwitch,
            subtitle: launchWithChatGPTSubtitleLabel,
            openSettingsButton: launchWithChatGPTOpenSettingsButton
        )
        launchWithChatGPTControls?.invalidateLayoutAfterContentChange()
        launchWithChatGPTSwitch.superview?.needsLayout = true
        launchWithChatGPTSubtitleLabel.superview?.needsLayout = true
        launchWithChatGPTSubtitleLabel.superview?.superview?.needsLayout = true
    }

    func refresh(updateState: UpdateCheckState) {
        let presentation = DashboardUpdatePresentation.make(for: updateState)
        guard let updateSubtitleLabel, let updateButton else { return }
        apply(presentation, to: updateButton, subtitle: updateSubtitleLabel)
        apply(presentation, to: updateNotesButton)
        updateBadge?.isHidden = !presentation.showsUpdateBadge
        (updateButton.superview as? DashboardAdaptiveControlsStackView)?.invalidateLayoutAfterContentChange()
    }

    func refreshAutomaticUpdatePreference(_ preferences: AppPreferences) {
        let channel = preferences.updateChannel
        let downloads = preferences.automaticDownloadEnabled(for: channel)
        automaticDownloadSwitch?.state = downloads ? .on : .off
        automaticInstallSwitch?.state = preferences.automaticInstallEnabled(for: channel) ? .on : .off
        automaticInstallRow?.setDependencyEnabled(downloads)
    }

    func refreshConnectionSummaries(_ summaries: CCSwitchConnectionSummaries) {
        connectionSummaries = summaries
        ccSwitchButton?.title = Self.ccSwitchButtonTitle(installed: summaries.isCCSwitchInstalled)
        applyConnectionSummaries()
    }

    private static func ccSwitchButtonTitle(installed: Bool) -> String {
        tr(installed ? .keyDashboardGeneralAndRefreshPagesOpenCcSwitch : .keyDashboardGeneralAndRefreshPagesDownloadCcSwitch)
    }

    private func applyConnectionSummaries() {
        guard let currentProviderDetailLabel else { return }
        currentProviderDetailLabel.attributedStringValue = DashboardSettingsFormattedCopy.ccSwitchConnectionDetail(connectionSummaries)
        // The three lines can grow from short 未知 text to wrapped provider
        // lists; re-run the row's wrapping-height machinery so card height
        // follows instead of clipping.
        if let row = SettingsRowView.enclosing(currentProviderDetailLabel) {
            row.invalidateAfterContentChange()
        } else {
            currentProviderDetailLabel.superview?.needsLayout = true
            currentProviderDetailLabel.superview?.superview?.needsLayout = true
        }
    }

    private func systemNames(_ terms: SystemSettingsWording.Term...) -> [String] {
        terms.map { SystemSettingsWording.current.name($0) }
    }

    private func launchAtLoginSubtitle(for state: LaunchAtLoginState) -> String {
        switch state.notice {
        case .none:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription)
        case .requiresApproval:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginRequiresApproval, arguments: systemNames(.general, .loginItems))
        case .operationFailed:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginOperationFailed, arguments: systemNames(.general, .loginItems))
        case .unavailable:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginUnavailable)
        }
    }

    private func launchWithChatGPTSubtitle(for state: LaunchWithChatGPTState) -> String {
        switch state.notice {
        case .none:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTDescription)
        case .requiresApproval:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTRequiresApproval,
                      arguments: systemNames(.general, .loginItems, .backgroundAppActivity))
        case .operationFailed:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTOperationFailed, arguments: systemNames(.general, .loginItems))
        case .unavailable:
            return tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTUnavailable)
        }
    }

    private func apply(
        _ state: LaunchAtLoginState,
        to launchAtLoginSwitch: NSSwitch,
        subtitle: NSTextField
    ) {
        switch state.status {
        case .enabled:
            launchAtLoginSwitch.state = .on
            launchAtLoginSwitch.isEnabled = true
        case .notRegistered:
            launchAtLoginSwitch.state = .off
            launchAtLoginSwitch.isEnabled = true
        case .requiresApproval:
            launchAtLoginSwitch.state = .on
            launchAtLoginSwitch.isEnabled = true
        case .notFound, .unknown:
            launchAtLoginSwitch.state = .off
            launchAtLoginSwitch.isEnabled = true
        }
        subtitle.revealSearchablePrefixLength = state.notice == .none ? nil : 0
        if let row = SettingsRowView.enclosing(subtitle) {
            row.updateDetail(launchAtLoginSubtitle(for: state))
        } else {
            subtitle.stringValue = launchAtLoginSubtitle(for: state)
            subtitle.invalidateIntrinsicContentSize()
        }
    }

    private func apply(
        _ state: LaunchWithChatGPTState,
        to launchWithChatGPTSwitch: NSSwitch,
        subtitle: NSTextField,
        openSettingsButton: NSButton
    ) {
        switch state.status {
        case .enabled, .requiresApproval:
            launchWithChatGPTSwitch.state = .on
            launchWithChatGPTSwitch.isEnabled = true
        case .notRegistered, .notFound, .unknown:
            launchWithChatGPTSwitch.state = .off
            launchWithChatGPTSwitch.isEnabled = true
        }
        openSettingsButton.isHidden = state.notice == .none
        subtitle.revealSearchablePrefixLength = state.notice == .none ? nil : 0
        if let row = SettingsRowView.enclosing(subtitle) {
            row.updateDetail(launchWithChatGPTSubtitle(for: state))
        } else {
            subtitle.stringValue = launchWithChatGPTSubtitle(for: state)
            subtitle.invalidateIntrinsicContentSize()
        }
    }

    private func apply(
        _ presentation: DashboardUpdatePresentation,
        to button: NSButton,
        subtitle: NSTextField
    ) {
        button.title = presentation.buttonTitle
        button.isEnabled = presentation.buttonEnabled
        button.tag = presentation.performsInstall ? 1 : 0
        if let row = SettingsRowView.enclosing(subtitle) {
            row.updateDetail(presentation.subtitle)
        } else {
            subtitle.stringValue = presentation.subtitle
        }
    }

    private func apply(
        _ presentation: DashboardUpdatePresentation,
        to button: NSButton?
    ) {
        guard let button else { return }
        button.isHidden = !presentation.showsReleaseNotesButton
        button.isEnabled = presentation.showsReleaseNotesButton
    }
}

private extension String {
    func removingPrefix(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}

enum DashboardRefreshPage {
    struct Input {
        let preferences: AppPreferences
        let providerPollInterval: TimeInterval
        let relay: DashboardPreferencePageRelay
    }

    /// Reuses the menu bar's bundled agent SVGs as small marks after a row title.
    /// A `symbol:` prefix selects an SF Symbol instead of a bundled SVG.
    /// Claude keeps its brand orange; the monochrome marks follow the secondary label color.
    static func agentIconStrip(_ resourceNames: [String], tag: String) -> NSView {
        AgentIconTagAccessoryView(iconStrip: agentIconStrip(resourceNames), tag: tag)
    }

    static func agentIconStrip(_ resourceNames: [String], pointSize: CGFloat = 14) -> NSView {
        let iconSize = NSSize(width: pointSize, height: pointSize)
        let icons: [AgentIconStripView.Icon] = resourceNames.compactMap { name in
            if let symbol = name.removingPrefix("symbol:") {
                guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: pointSize - 2, weight: .regular)) else { return nil }
                // SF Symbols draw the key horizontally with the head on the left; tilt it so the
                // head sits upper right and the tip points lower left. Keep the symbol's own aspect.
                return AgentIconStripView.Icon(image: image, isTinted: true, rotationDegrees: -45)
            }
            guard let url = Bundle.main.url(forResource: name, withExtension: "svg") else { return nil }
            // GrokIdle.svg is a framed artboard; the menu bar crops it through GrokIdleIcon.
            guard let image = name == "GrokIdle"
                ? GrokIdleIcon.make(fromSVG: url, outputSize: iconSize)
                : NSImage(contentsOf: url) else { return nil }
            image.size = iconSize
            let tinted = name != "Claude"
            image.isTemplate = tinted
            return AgentIconStripView.Icon(image: image, isTinted: tinted)
        }
        return AgentIconStripView(icons: icons, iconSize: iconSize)
    }

    static func make(_ input: Input) -> NSView {
        let root = NSView()
        let header = DashboardSettingsComponents.makePageHeader(
            tr(.keyDashboardGeneralAndRefreshPagesRefreshSettings),
            subtitle: tr(.keyDashboardGeneralAndRefreshPagesFileMonitoringIsAlwaysActivePollingPreventsMissedSystemEvents)
        )
        let pollingTitle = NSTextField(labelWithString: tr(.keyDashboardGeneralAndRefreshPagesCcSwitchFallbackPolling))
        pollingTitle.font = .systemFont(ofSize: 13, weight: .medium)
        let pollingPopup = DashboardSettingsComponents.makeIntervalPopUpButton(
            values: [
                (1, tr(.keyDashboardGeneralAndRefreshPagesEvery1Sec2)),
                (3, tr(.keyDashboardGeneralAndRefreshPagesEvery3Sec2)),
                (5, tr(.keyDashboardGeneralAndRefreshPagesEvery5Sec2)),
                (10, tr(.keyDashboardGeneralAndRefreshPagesEvery10Sec2))
            ],
            selected: input.providerPollInterval,
            identifier: "providerPollInterval",
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.interval(_:))
        )
        let pollingRow = NSStackView(views: [pollingTitle, NSView(), pollingPopup])
        pollingRow.orientation = .horizontal
        pollingRow.alignment = .centerY

        let activityTitle = NSTextField(labelWithString: tr(.keyDashboardGeneralAndRefreshPagesCodexTaskStatusDetection))
        activityTitle.font = .systemFont(ofSize: 13, weight: .medium)
        let activityPopup = DashboardSettingsComponents.makeIntervalPopUpButton(
            values: [(0.25, tr(.keyDashboardGeneralAndRefreshPages025Sec)), (0.5, tr(.keyDashboardGeneralAndRefreshPages05Sec)), (1, tr(.keyDashboardGeneralAndRefreshPages1Sec))],
            selected: input.preferences.activityPollInterval,
            identifier: "activityPollInterval",
            target: input.relay,
            action: #selector(DashboardPreferencePageRelay.interval(_:))
        )
        let activityRow = NSStackView(views: [activityTitle, NSView(), activityPopup])
        activityRow.orientation = .horizontal
        activityRow.alignment = .centerY

        let note = NSTextField(wrappingLabelWithString: tr(.keyDashboardGeneralAndRefreshPagesProviderChangesAreStillTriggeredImmediatelyByCcSwitchDatabaseEventsThisIntervalIsOnlyTheFallbackCheckFrequency))
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [header, pollingRow, activityRow, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.setCustomSpacing(30, after: header)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 30),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
            pollingRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            activityRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        return root
    }
}

/// AppKit owns the editable field and list. Only confirmed city matches commit;
/// every display update is applied to this same mounted control instance.
/// Menu header view for a continent section.
final class MenuHeaderView: NSView {
    private let background = NSView()
    private let label = NSTextField(labelWithString: "")
    private let accentBar = NSView()
    private let topSpacing: CGFloat = 4

    init(title: String, width: CGFloat = 240) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 32))
        autoresizingMask = [.width]
        wantsLayer = true

        [background, accentBar].forEach {
            $0.wantsLayer = true
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(background)
        addSubview(accentBar)

        label.attributedStringValue = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                .foregroundColor: NSColor.controlAccentColor,
                .kern: 1.2
            ]
        )
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor, constant: topSpacing),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),

            accentBar.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
            accentBar.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            accentBar.widthAnchor.constraint(equalToConstant: 3),
            accentBar.heightAnchor.constraint(equalToConstant: 14),

            label.leadingAnchor.constraint(equalTo: accentBar.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: background.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            background.layer?.backgroundColor = NSColor.controlAccentColor
                .withAlphaComponent(0.10).cgColor
            accentBar.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            accentBar.layer?.cornerRadius = 1.5
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private final class TimeZoneFallbackDisplayLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A native pop-up menu with custom, non-selectable continent headings.
/// City entries are the only menu items with actions.
final class DashboardTimeZoneComboBox: NSPopUpButton, SettingsRowAccessoryLayout, NSMenuDelegate {
    private let preferences: AppPreferences
    private weak var relay: DashboardPreferencePageRelay?
    private var applying = false
    private var menuBuilt = false
    private var displayedTitle = ""
    private let fallbackDisplayLabel = TimeZoneFallbackDisplayLabel(labelWithString: "")

    override var stringValue: String {
        get { displayedTitle }
        set { displayedTitle = newValue }
    }

    init(preferences: AppPreferences, relay: DashboardPreferencePageRelay) {
        self.preferences = preferences
        self.relay = relay
        super.init(frame: .zero, pullsDown: false)
        identifier = NSUserInterfaceItemIdentifier(AppPreferences.displayTimeZoneKey)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(lessThanOrEqualToConstant: 280).isActive = true
        let preferredWidth = widthAnchor.constraint(equalToConstant: 280)
        preferredWidth.priority = .defaultHigh
        preferredWidth.isActive = true
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityLabel(tr(.keyTimeZoneTitle))
        fallbackDisplayLabel.translatesAutoresizingMaskIntoConstraints = false
        fallbackDisplayLabel.alignment = .left
        fallbackDisplayLabel.lineBreakMode = .byTruncatingTail
        fallbackDisplayLabel.drawsBackground = true
        fallbackDisplayLabel.backgroundColor = .controlBackgroundColor
        fallbackDisplayLabel.isSelectable = false
        fallbackDisplayLabel.isHidden = true
        addSubview(fallbackDisplayLabel)
        NSLayoutConstraint.activate([
            fallbackDisplayLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            fallbackDisplayLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            fallbackDisplayLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        target = self
        action = #selector(selectTimeZone(_:))
        autoenablesItems = false
        menu?.delegate = self
        apply(preferences.displayTimeZoneSelection)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var completes: Bool { false }
    var minimumInlineLabelWidth: CGFloat { 120 }
    var naturalAccessoryWidth: CGFloat { 280 }
    func updateAvailableRowWidth(_ width: CGFloat) {}
    override var intrinsicContentSize: NSSize {
        NSSize(width: 280, height: super.intrinsicContentSize.height)
    }

    func apply(_ selection: AppTimeZoneSelection) {
        applying = true
        defer { applying = false }
        if !menuBuilt {
            removeAllItems()
            var currentContinent: String?
            for (continent, city) in TimeZoneCityCatalog.allByContinent {
                if currentContinent != continent {
                    menu?.addItem(makeHeaderItem(title: continent))
                    currentContinent = continent
                }
                let item = NSMenuItem(title: city.title, action: #selector(selectTimeZone(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = city.identifier
                menu?.addItem(item)
            }
            menuBuilt = true
        }
        // Never assign `title` to text absent from the menu: AppKit would
        // implicitly create a selectable menu item. For an internal fixed
        // offset fallback, update only the popup cell's displayed text.
        let identifier = selection.resolved().identifier
        if let item = menu?.items.first(where: { ($0.representedObject as? String) == identifier }) {
            fallbackDisplayLabel.isHidden = true
            select(item)
            displayedTitle = item.title
        } else {
            // The fallback value is not a menu item. Clear the previous city
            // selection so AppKit cannot report a stale selectedItem.
            select(nil)
            displayedTitle = TimeZoneCityCatalog.displayTitle(for: selection)
            fallbackDisplayLabel.stringValue = displayedTitle
            fallbackDisplayLabel.isHidden = false
        }
        // A fallback value only changes the presentation; the city menu must
        // remain usable so the user can choose a supported region immediately.
        isEnabled = selection != .system
        toolTip = selection.title()
    }

    func menuWillOpen(_ menu: NSMenu) {
        // Re-evaluate dynamic UTC offsets when the user opens the list, including
        // DST transitions that occurred while a manual region was selected.
        refreshDynamicMenuTitles()
        apply(preferences.displayTimeZoneSelection)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshDynamicMenuTitles()
    }

    private func refreshDynamicMenuTitles() {
        let titles = Dictionary(uniqueKeysWithValues: TimeZoneCityCatalog.all.map { ($0.identifier, $0.title) })
        for item in menu?.items ?? [] {
            guard let identifier = item.representedObject as? String,
                  let title = titles[identifier] else { continue }
            item.title = title
        }
    }

    private func makeHeaderItem(title: String) -> NSMenuItem {
        let item = NSMenuItem()
        item.title = title
        item.view = MenuHeaderView(title: title)
        item.isEnabled = false
        return item
    }

    @objc private func selectTimeZone(_ sender: NSMenuItem) {
        guard !applying, let identifier = sender.representedObject as? String else { return }
        let selection = AppTimeZoneSelection.region(identifier: identifier)
        guard selection != preferences.displayTimeZoneSelection else { return }
        relay?.onTimeZone?(selection)
    }
}

/// Loads the small bundled agent marks for inline text attachments. The same
/// resources and Grok crop rules as `DashboardRefreshPage.agentIconStrip`.
enum AgentMark {
    static func image(named resource: String, pointSize: CGFloat) -> NSImage? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "svg") else { return nil }
        let size = NSSize(width: pointSize, height: pointSize)
        // GrokIdle.svg is a framed artboard; the menu bar crops it too.
        let image = resource == "GrokIdle"
            ? GrokIdleIcon.make(fromSVG: url, outputSize: size)
            : NSImage(contentsOf: url)
        guard let image else { return nil }
        image.size = size
        image.isTemplate = false
        return image
    }
}

/// Renders one agent mark inside the CC Switch row's detail text. Monochrome
/// marks are re-tinted at draw time so they follow the label color across
/// light/dark appearances; Claude keeps its brand colors.
final class AgentMarkAttachmentCell: NSTextAttachmentCell {
    private let tintsWithLabel: Bool
    private let baselineOffset: CGFloat

    init(image: NSImage?, tintsWithLabel: Bool, baselineOffset: CGFloat = 0) {
        self.tintsWithLabel = tintsWithLabel
        self.baselineOffset = baselineOffset
        super.init(imageCell: image)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// NSTextAttachmentCell positions its image on the text baseline by
    /// default, which sits a 13pt mark visibly above the 12pt text mass. The
    /// formatter passes a negative offset to optically center the mark.
    override func cellBaselineOffset() -> CGPoint {
        CGPoint(x: 0, y: baselineOffset)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int) {
        render(in: cellFrame)
    }

    func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterRange charRange: NSRange, layoutManager: NSLayoutManager) {
        render(in: cellFrame)
    }

    private func render(in cellFrame: NSRect) {
        guard let image else { return }
        guard tintsWithLabel else {
            image.draw(in: cellFrame)
            return
        }
        let tinted = NSImage(size: image.size)
        tinted.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSColor.secondaryLabelColor.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceIn)
        tinted.unlockFocus()
        tinted.draw(in: cellFrame)
    }
}

/// Fixed-size row of small agent marks. Like the update badge it reports an exact intrinsic
/// size, so the settings row measures its title and detail text as if it were a plain label.
/// Title accessory for the Claude quota sources: the agent mark, then a small tag naming who the source is for.
final class AgentIconTagAccessoryView: NSView {
    static let spacing: CGFloat = 6
    let iconStrip: NSView
    let tagView: SourceAudienceTagView

    init(iconStrip: NSView, tag: String) {
        self.iconStrip = iconStrip
        tagView = SourceAudienceTagView(text: tag)
        super.init(frame: .zero)
        addSubview(iconStrip)
        addSubview(tagView)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        let icon = iconStrip.intrinsicContentSize
        let tag = tagView.intrinsicContentSize
        return NSSize(width: icon.width + Self.spacing + tag.width, height: max(icon.height, tag.height))
    }

    override func layout() {
        super.layout()
        let icon = iconStrip.intrinsicContentSize
        let tag = tagView.intrinsicContentSize
        iconStrip.frame = NSRect(x: 0, y: (bounds.height - icon.height) / 2, width: icon.width, height: icon.height)
        tagView.frame = NSRect(x: icon.width + Self.spacing, y: (bounds.height - tag.height) / 2,
                               width: tag.width, height: tag.height)
    }
}

/// A rounded capsule with short secondary text, e.g. "全端通用".
final class SourceAudienceTagView: NSView {
    static let horizontalPadding: CGFloat = 6
    static let height: CGFloat = 16
    let text: String
    private let tagHeight: CGFloat
    private let tagHorizontalPadding: CGFloat
    private let maximumWidth: CGFloat
    private var attributedText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
    }

    init(text: String, height: CGFloat = SourceAudienceTagView.height,
         horizontalPadding: CGFloat = SourceAudienceTagView.horizontalPadding, maximumWidth: CGFloat = .infinity) {
        self.text = text
        self.maximumWidth = maximumWidth
        tagHeight = height
        tagHorizontalPadding = horizontalPadding
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var isTruncated: Bool { ceil(attributedText.size().width) + tagHorizontalPadding * 2 > maximumWidth }

    override var intrinsicContentSize: NSSize {
        NSSize(width: min(maximumWidth, ceil(attributedText.size().width) + tagHorizontalPadding * 2), height: tagHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let label = attributedText
        let size = label.size()
        let y = (bounds.height - size.height) / 2
        guard size.width > bounds.width - tagHorizontalPadding * 2 + 1 else {
            label.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: y))
            return
        }
        label.draw(with: NSRect(x: tagHorizontalPadding, y: y, width: bounds.width - tagHorizontalPadding * 2, height: size.height),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

final class AgentIconStripView: NSView {
    struct Icon {
        let image: NSImage
        let isTinted: Bool
        var rotationDegrees: CGFloat = 0
    }

    private static let spacing: CGFloat = 4
    private let icons: [Icon]
    private let iconSize: NSSize

    init(icons: [Icon], iconSize: NSSize) {
        self.icons = icons
        self.iconSize = iconSize
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        let count = CGFloat(icons.count)
        let width = count * iconSize.width + max(0, count - 1) * Self.spacing
        return NSSize(width: width, height: iconSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        var x: CGFloat = 0
        let y = (bounds.height - iconSize.height) / 2
        for icon in icons {
            let natural = icon.image.size
            let fit = min(iconSize.width / max(natural.width, 1), iconSize.height / max(natural.height, 1))
            let drawSize = icon.rotationDegrees == 0
                ? iconSize
                : NSSize(width: natural.width * min(fit, 1), height: natural.height * min(fit, 1))
            let rect = NSRect(
                x: x + (iconSize.width - drawSize.width) / 2,
                // The tilted key's mass sits above its frame's center; nudge it down to the title's optical center.
                y: y + (iconSize.height - drawSize.height) / 2 - (icon.rotationDegrees == 0 ? 0 : 2),
                width: drawSize.width,
                height: drawSize.height
            )
            var drawable = icon.image
            if icon.isTinted {
                let tinted = icon.image.copy() as? NSImage ?? icon.image
                tinted.lockFocus()
                NSColor.secondaryLabelColor.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceIn)
                tinted.unlockFocus()
                tinted.isTemplate = false
                drawable = tinted
            }
            if icon.rotationDegrees != 0, let context = NSGraphicsContext.current {
                context.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: rect.midX, yBy: rect.midY)
                transform.rotate(byDegrees: icon.rotationDegrees)
                transform.translateX(by: -rect.midX, yBy: -rect.midY)
                transform.concat()
                drawable.draw(in: rect)
                context.restoreGraphicsState()
            } else {
                drawable.draw(in: rect)
            }
            x += iconSize.width + Self.spacing
        }
    }
}
