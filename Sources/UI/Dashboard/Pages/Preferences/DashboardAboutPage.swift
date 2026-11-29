import AppKit
import Darwin

final class DashboardAboutPage {
    static let fallbackShortVersion = "0.11.14"
    static let githubRepositoryURL = URL(string: "https://github.com/huanmeng06/BalanceBar")!
    static let ccSwitchRepositoryURL = URL(string: "https://github.com/farion1231/cc-switch")!

    struct BuildVersion {
        enum Channel: String {
            case formal
            case beta
            case dev
        }

        let shortVersion: String?
        let isDevBuild: Bool
        let pullRequestNumber: Int?
        let sha: String?
        let releaseRunID: String?

        init(shortVersion: String?, isDevBuild: Bool, buildPR: String? = nil, buildSHA: String? = nil, releaseRunID: String? = nil) {
            self.shortVersion = shortVersion
            self.isDevBuild = isDevBuild
            if isDevBuild, let buildPR, buildPR.range(of: #"\A[0-9]+\z"#, options: .regularExpression) != nil,
               let number = Int(buildPR), number > 0 {
                pullRequestNumber = number
            } else {
                pullRequestNumber = nil
            }
            sha = isDevBuild ? buildSHA.flatMap {
                $0.range(of: #"\A[0-9a-fA-F]{7,}\z"#, options: .regularExpression) == nil ? nil : $0
            } : nil
            self.releaseRunID = isDevBuild ? nil : releaseRunID.flatMap {
                $0.range(of: #"\A[0-9]+\z"#, options: .regularExpression) == nil ? nil : $0
            }
        }

        init(bundle: Bundle, devBundleIdentifier: String) {
            let isDevBuild = bundle.bundleIdentifier == devBundleIdentifier
            self.init(
                shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                isDevBuild: isDevBuild,
                buildPR: isDevBuild ? bundle.object(forInfoDictionaryKey: "BalanceBarBuildPR") as? String : nil,
                buildSHA: isDevBuild ? bundle.object(forInfoDictionaryKey: "BalanceBarBuildSHA") as? String : nil,
                releaseRunID: bundle.object(forInfoDictionaryKey: "BalanceBarReleaseRunID") as? String
            )
        }

        var value: String {
            let base = number
            guard isDevBuild else { return base }
            if let pullRequestNumber { return "\(base) (Dev #\(pullRequestNumber))" }
            if let sha { return "\(base) (Dev \(sha.prefix(7)))" }
            return "\(base) (Dev)"
        }

        var title: String { tr(.keyDashboardAboutPageVersionValue, arguments: [value]) }

        var number: String { shortVersion ?? DashboardAboutPage.fallbackShortVersion }

        var channel: Channel? {
            guard let shortVersion, let version = AppSemanticVersion(shortVersion) else { return nil }
            if isDevBuild { return .dev }
            if version.isFormalRelease { return .formal }
            if version.isDevelopmentRelease { return .beta }
            return nil
        }

        var channelTitle: String? {
            switch channel {
            case .formal: return tr(.keyDashboardAboutPageFormal)
            case .beta: return "Beta"
            case .dev: return pullRequestNumber.map { "Dev #\($0)" } ?? "Dev"
            case nil: return nil
            }
        }

        var devPullRequest: URL? {
            pullRequestNumber.map { DashboardAboutPage.githubRepositoryURL.appendingPathComponent("pull/\($0)") }
        }

        var releaseTag: String? {
            guard channel == .formal || channel == .beta, let shortVersion,
                  let semanticVersion = AppSemanticVersion(shortVersion) else { return nil }
            return "v\(semanticVersion)"
        }

        var releaseNotesURL: URL {
            let releases = DashboardAboutPage.githubRepositoryURL.appendingPathComponent("releases")
            return releaseTag.map { releases.appendingPathComponent("tag/\($0)") } ?? releases
        }

        var buildDestination: URL? {
            let repository = DashboardAboutPage.githubRepositoryURL
            if let releaseRunID { return repository.appendingPathComponent("actions/runs/\(releaseRunID)") }
            if let devPullRequest { return devPullRequest }
            return sha.map { repository.appendingPathComponent("commit/\($0)") }
        }

        var buildDescription: String {
            if let releaseRunID { return "GitHub Actions #\(releaseRunID)" }
            let values = [pullRequestNumber.map { "PR #\($0)" }, sha.map { String($0.prefix(7)) }]
            return values.compactMap { $0 }.joined(separator: " · ")
        }

        static let environmentDescription: String = {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            var build = [CChar](repeating: 0, count: 64)
            var size = build.count
            let result = sysctlbyname("kern.osversion", &build, &size, nil, 0)
            let osBuild = result == 0 ? String(cString: build) : nil
            // hw.optional.arm64 reports the hardware even when translated by Rosetta.
            var arm64: Int32 = 0
            var architectureSize = MemoryLayout.size(ofValue: arm64)
            sysctlbyname("hw.optional.arm64", &arm64, &architectureSize, nil, 0)
            let version = "\(os.majorVersion).\(os.minorVersion)"
            return environmentDescription(
                osVersion: os.patchVersion == 0 ? version : "\(version).\(os.patchVersion)",
                osBuild: osBuild, architecture: arm64 == 1 ? "Apple Silicon" : "Intel"
            )
        }()

        var clipboardText: String {
            clipboardText(environment: Self.environmentDescription, language: AppLanguage.resolved.resourceLocalization)
        }

        func clipboardText(osVersion: String, osBuild: String?, architecture: String, language: String) -> String {
            clipboardText(environment: Self.environmentDescription(osVersion: osVersion, osBuild: osBuild, architecture: architecture), language: language)
        }

        private static func environmentDescription(osVersion: String, osBuild: String?, architecture: String) -> String {
            let osBuildLabel = osBuild.map { " (\($0))" } ?? ""
            return "macOS \(osVersion)\(osBuildLabel) · \(architecture)"
        }

        private func clipboardText(environment: String, language: String) -> String {
            let channelName = (isDevBuild ? Channel.dev : channel).map { " (\($0.rawValue))" } ?? ""
            let build = buildDescription.isEmpty ? "local" : (isDevBuild ? "Dev " : "") + buildDescription
            return """
            BalanceBar \(number)\(channelName)
            Build: \(build)
            \(environment)
            Language: \(language)
            """
        }
    }

    private weak var updateRow: DashboardAboutKeyValueRow?
    private weak var updateStatus: NSTextField?
    private weak var statusIndicator: DashboardAboutStatusIndicator?
    private weak var updateButton: NSButton?
    private weak var notesButton: NSButton?

    func make(
        bundle: Bundle = .main,
        devBundleIdentifier: String,
        relay: DashboardPreferencePageRelay,
        updateState: UpdateCheckState,
        forSearch: Bool = false,
        openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        writeClipboard: @escaping (String) -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        }
    ) -> NSView {
        let version = BuildVersion(bundle: bundle, devBundleIdentifier: devBundleIdentifier)
        let header = makeHeader(version: version, openURL: openURL)
        let versions = makeVersionSection(version: version, relay: relay, openURL: openURL) {
            writeClipboard(version.clipboardText)
        }
        let links = SettingsSectionView(
            title: tr(.keyDashboardAboutPageLinks),
            contentViews: makeLinkRows(bundle: bundle, version: version, openURL: openURL)
        )
        let footer = makeFooter(bundle: bundle, forSearch: forSearch, openURL: openURL)
        let sections = forSearch ? [versions, links, footer] : [header, versions, links, footer]
        let host = DashboardAboutHoverHost()
        let stack = DashboardSettingsComponents.makeSettingsPageContent(sections, stack: host)
        stack.spacing = 22
        stack.identifier = DashboardPageSearch.aboutContentIdentifier
        versions.cardView.followsIncreasedContrast = true
        links.cardView.followsIncreasedContrast = true
        refresh(updateState: updateState)
        host.installAboutHover()
        return stack
    }

    func refresh(updateState: UpdateCheckState) {
        guard let updateRow, let updateStatus, let updateButton, let notesButton else { return }
        let presentation = DashboardUpdatePresentation.make(for: updateState)
        updateStatus.stringValue = presentation.shortSubtitle
        updateRow.toolTip = presentation.fullSubtitle
        updateStatus.setAccessibilityHelp(presentation.fullSubtitle)
        statusIndicator?.kind = presentation.statusKind
        updateButton.title = presentation.buttonTitle
        updateButton.isEnabled = presentation.buttonEnabled
        updateButton.tag = presentation.performsInstall ? 1 : 0
        updateButton.bezelColor = presentation.performsInstall ? .controlAccentColor : nil
        notesButton.isHidden = !presentation.showsReleaseNotesButton
        notesButton.isEnabled = presentation.showsReleaseNotesButton
        updateRow.refreshControls()
    }

    private func makeVersionSection(
        version: BuildVersion, relay: DashboardPreferencePageRelay, openURL: @escaping (URL) -> Bool,
        copyVersion: @escaping () -> Void
    ) -> SettingsSectionView {
        let names = [tr(.keyDashboardAboutPageSoftwareUpdate), tr(.keyDashboardAboutPageBuild), tr(.keyDashboardAboutPageSystem)]
        let nameWidth = DashboardAboutKeyValueRow.nameWidth(for: names)
        let update = NSButton(title: "", target: relay, action: #selector(DashboardPreferencePageRelay.update(_:)))
        update.identifier = .init("about.update")
        update.bezelStyle = .rounded
        let notes = NSButton(
            title: tr(.keyDashboardGeneralAndRefreshPagesViewReleaseNotes),
            target: relay,
            action: #selector(DashboardPreferencePageRelay.openUpdateNotes(_:))
        )
        notes.identifier = .init("about.updateNotes")
        notes.bezelStyle = .rounded
        let controls = DashboardAdaptiveControlsStackView(views: [notes, update])
        controls.spacing = 6
        controls.detachesHiddenViews = true
        let indicator = DashboardAboutStatusIndicator()
        let status = DashboardAboutKeyValueRow.label("")
        status.identifier = .init("about.updateSubtitle")
        let updateValue = NSStackView(views: [indicator, status])
        updateValue.alignment = .centerY
        updateValue.spacing = 8
        let updateRow = DashboardAboutKeyValueRow(name: names[0], nameWidth: nameWidth, value: updateValue, controls: controls)
        self.updateRow = updateRow
        updateStatus = status
        statusIndicator = indicator
        updateButton = update
        notesButton = notes

        let buildValue: NSView
        if let destination = version.buildDestination {
            let title = version.isDevBuild ? version.buildDescription
                : tr(.keyDashboardAboutPageGithubActionsBuild, arguments: [version.releaseRunID ?? ""])
            let link = DashboardAboutActionButton.link(
                title, font: .systemFont(ofSize: 13), help: tr(.keyDashboardAboutPageGithubActionsBuildHelp), arrow: true
            ) { _ = openURL(destination) }
            link.identifier = .init("about.githubActionsRun")
            link.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            let description = DashboardAboutKeyValueRow.label(
                tr(version.isDevBuild ? .keyDashboardAboutPageDevBuild : .keyDashboardAboutPageReleaseBuild), lines: 2
            )
            description.font = .systemFont(ofSize: 12)
            description.textColor = .tertiaryLabelColor
            let build = NSStackView(views: [link, description])
            build.alignment = .centerY
            build.spacing = 8
            buildValue = build
        } else {
            let local = DashboardAboutKeyValueRow.label(tr(.keyDashboardAboutPageLocalBuild))
            local.identifier = .init("about.localBuild")
            buildValue = local
        }
        let buildRow = DashboardAboutKeyValueRow(name: names[1], nameWidth: nameWidth, value: buildValue)
        buildRow.identifier = .init("about.build")
        let system = DashboardAboutKeyValueRow.label(BuildVersion.environmentDescription, lines: 2)
        system.identifier = .init("about.environment")
        let systemRow = DashboardAboutKeyValueRow(name: names[2], nameWidth: nameWidth, value: system)
        let copy = ModCopyButton(toolTip: tr(.keyDashboardAboutPageCopyVersionHelp)) { button in
            copyVersion()
            button.flashCopied()
            NSAccessibility.post(
                element: button, notification: .announcementRequested,
                userInfo: [.announcement: tr(.keyDashboardAboutPageCopied), .priority: NSAccessibilityPriorityLevel.high.rawValue]
            )
        }
        copy.identifier = .init("about.copyVersion")
        copy.setAccessibilityLabel(tr(.keyDashboardAboutPageCopyVersion))
        return SettingsSectionView(
            title: tr(.keyDashboardAboutPageVersionAndUpdate),
            contentViews: [updateRow, buildRow, systemRow],
            headerAccessory: copy,
            headerAccessoryAffectsHeight: false
        )
    }

    private func makeHeader(version: BuildVersion, openURL: @escaping (URL) -> Bool) -> NSView {
        let icon = DashboardAboutIconView()
        let name = NSTextField(labelWithString: "BalanceBar")
        name.font = .systemFont(ofSize: 30, weight: .bold)
        let detail = DashboardAboutDescription(tr(.keyDashboardAboutPageACcSwitchBasedMenuBarBalanceViewer))
        detail.identifier = .init("about.description")
        let capsules = NSStackView(views: [DashboardAboutCapsule(title: version.number)])
        capsules.spacing = 6
        if let title = version.channelTitle {
            let color: NSColor? = version.isDevBuild ? .systemOrange : version.channel == .beta ? .systemBlue : nil
            let capsule = DashboardAboutCapsule(title: title, color: color, destination: version.devPullRequest, openURL: openURL)
            capsule.identifier = .init("about.channel")
            if let number = version.pullRequestNumber {
                capsule.button.setAccessibilityLabel(
                    tr(.keyDashboardAboutPageDevPullRequest, arguments: [String(number)])
                )
            }
            capsules.addArrangedSubview(capsule)
        }
        let header = NSStackView(views: [icon, name, detail, capsules])
        header.orientation = .vertical
        header.alignment = .centerX
        header.clipsToBounds = false
        header.edgeInsets = NSEdgeInsets(top: 22, left: 0, bottom: 0, right: 0)
        header.setCustomSpacing(-6, after: icon)
        header.setCustomSpacing(4, after: name)
        header.setCustomSpacing(10, after: detail)
        detail.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        let halo = DashboardAboutHaloView()
        halo.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(halo, positioned: .below, relativeTo: icon)
        NSLayoutConstraint.activate([
            halo.widthAnchor.constraint(equalToConstant: 420),
            halo.heightAnchor.constraint(equalToConstant: 260),
            halo.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            halo.centerYAnchor.constraint(equalTo: icon.centerYAnchor, constant: -30)
        ])
        return header
    }

    private func makeLinkRows(bundle: Bundle, version: BuildVersion, openURL: @escaping (URL) -> Bool) -> [NSView] {
        let github = bundle.url(forResource: "GitHub", withExtension: "svg").flatMap(NSImage.init(contentsOf:))
        let releasesDetail = version.releaseTag == nil ? tr(.keyDashboardAboutPageAllReleaseNotes)
            : tr(.keyDashboardAboutPageVersionReleaseNotes, arguments: [version.number])
        let repository = Self.githubRepositoryURL
        return [
            makeLinkRow("github", title: tr(.keyDashboardAboutPageGithubRepository),
                        detail: tr(.keyDashboardAboutPageGithubDetail), icon: .github(github),
                        destination: repository, openURL: openURL),
            makeLinkRow("releases", title: tr(.keyDashboardAboutPageReleaseNotes),
                        detail: releasesDetail, icon: .releaseNotes,
                        destination: version.releaseNotesURL, openURL: openURL),
            makeLinkRow("feedback", title: tr(.keyDashboardAboutPageFeedback),
                        detail: tr(.keyDashboardAboutPageFeedbackDetail), icon: .feedback,
                        destination: repository.appendingPathComponent("issues/new/choose"), openURL: openURL),
            makeLinkRow("ccSwitch", title: "CC Switch",
                        detail: tr(.keyDashboardAboutPageCCSwitchDetail), icon: .ccSwitch,
                        destination: Self.ccSwitchRepositoryURL, openURL: openURL)
        ]
    }

    private func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
    }

    private func makeLinkRow(
        _ identifier: String, title: String, detail: String, icon: DashboardAboutLinkIconView.Icon,
        destination: URL, openURL: @escaping (URL) -> Bool
    ) -> NSView {
        let mark = DashboardAboutLinkIconView(icon)
        let chevron = NSImageView(image: symbol("arrow.up.right") ?? NSImage())
        chevron.contentTintColor = .tertiaryLabelColor
        let row = SettingsRowView(title: title, detail: detail, accessoryView: chevron, leadingAccessory: mark)
        row.identifier = .init("about.\(identifier)Row")
        // Keep the card's row layout and dividers. Place the icon before the labels
        // and a single accessible link over the entire content of the row.
        row.detailLabel.setAccessibilityElement(false)
        row.titleLabel.setAccessibilityElement(false)
        chevron.setAccessibilityElement(false)
        let button = DashboardAboutActionButton.link("", font: .systemFont(ofSize: 13), accessibilityTitle: title, help: detail) {
            _ = openURL(destination)
        }
        button.identifier = .init("about.\(identifier)Link")
        button.highlightsRow = true
        button.onHover = { [weak chevron] hovered in
            chevron?.contentTintColor = hovered ? .secondaryLabelColor : .tertiaryLabelColor
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            button.topAnchor.constraint(equalTo: row.topAnchor),
            button.bottomAnchor.constraint(equalTo: row.bottomAnchor)
        ])
        return row
    }

    private func makeFooter(bundle: Bundle, forSearch: Bool, openURL: @escaping (URL) -> Bool) -> NSView {
        let font = NSFont.systemFont(ofSize: 11.5)
        let license = DashboardAboutActionButton.link(
            "MIT License", font: font, muted: !forSearch,
            accessibilityTitle: tr(.keyDashboardAboutPageLicense) + ", MIT License"
        ) {}
        license.identifier = .init("about.license")
        license.onActivate = { [weak license] in
            guard let parent = license?.window else { return }
            let license = Self.licenseContent(in: bundle)
            Self.presentSheet(
                parent: parent, title: tr(.keyDashboardAboutPageLicense),
                text: license.text, monospaced: true, referenceURL: license.referenceURL, openURL: openURL
            )
        }
        let credits = DashboardAboutActionButton.link(tr(.keyDashboardAboutPageAcknowledgments), font: font, muted: !forSearch) {}
        credits.identifier = .init("about.acknowledgments")
        credits.onActivate = { [weak credits] in
            guard let parent = credits?.window else { return }
            let text = [
                LocalizationKey.keyDashboardAboutPageCreditsDependencies,
                .keyDashboardAboutPageCreditsCCSwitch,
                .keyDashboardAboutPageCreditsGitHub,
                .keyDashboardAboutPageCreditsThanks
            ].map { tr($0) }.joined(separator: "\n\n")
            Self.presentSheet(parent: parent, title: tr(.keyDashboardAboutPageAcknowledgments), text: text,
                              monospaced: false, referenceURL: nil, openURL: openURL)
        }
        if forSearch {
            return SettingsSectionView(title: "", contentViews: [
                SettingsRowView(title: tr(.keyDashboardAboutPageLicense), accessoryView: license),
                SettingsRowView(title: tr(.keyDashboardAboutPageAcknowledgments), accessoryView: credits)
            ])
        }
        let labels = ["·", Self.copyright, "·"].map {
            let label = DashboardAboutLabel(labelWithString: $0)
            label.font = font
            label.textColor = .tertiaryLabelColor
            return label
        }
        let inner = NSStackView(views: [license] + labels + [credits])
        inner.alignment = .firstBaseline
        inner.spacing = 6
        let footer = NSStackView(views: [inner])
        footer.orientation = .vertical
        footer.alignment = .centerX
        return footer
    }

    static func licenseContent(in bundle: Bundle) -> (text: String, referenceURL: URL?) {
        if let url = bundle.url(forResource: "LICENSE", withExtension: nil),
           let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
            return (text, nil)
        }
        return ("MIT License · \(copyright)", githubRepositoryURL.appendingPathComponent("blob/main/LICENSE"))
    }

    static var copyright: String {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        let years = year > 2026 ? "2026–\(year)" : "2026"
        return "© \(years) huanmeng06"
    }

    private static func presentSheet(
        parent: NSWindow, title: String, text: String, monospaced: Bool,
        referenceURL: URL?, openURL: @escaping (URL) -> Bool
    ) {
        guard parent.attachedSheet == nil else { return }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 330),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = title
        sheet.isReleasedWhenClosed = false
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = false
            textView.font = monospaced ? .monospacedSystemFont(ofSize: 11, weight: .regular) : .systemFont(ofSize: 13)
            textView.textColor = .labelColor
            textView.string = text
            textView.setAccessibilityLabel(title)
        }
        let done = DashboardAboutActionButton(title: tr(.keyDashboardAboutPageDone)) { [weak parent, weak sheet] in
            if let sheet { parent?.endSheet(sheet) }
        }
        done.bezelStyle = .rounded
        done.keyEquivalent = "\u{1b}"
        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.alignment = .centerY
        if let referenceURL {
            controls.addArrangedSubview(DashboardAboutActionButton.link("MIT License", font: .systemFont(ofSize: 13), arrow: true) {
                _ = openURL(referenceURL)
            })
        }
        controls.addView(done, in: .trailing)
        let stack = DashboardAboutHoverHost(views: [heading, scroll, controls])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = sheet.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            controls.widthAnchor.constraint(equalTo: scroll.widthAnchor)
        ])
        stack.installAboutHover()
        parent.beginSheet(sheet)
    }
}

final class DashboardAboutKeyValueRow: NSView {
    let nameLabel: NSTextField
    let valueView: NSView
    private let controls: DashboardAdaptiveControlsStackView?
    private let line: NSStackView
    private let body: NSStackView

    static func nameWidth(for names: [String]) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
        let widest = names.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        return min(120, max(64, ceil(widest)))
    }

    static func label(_ text: String, lines: Int = 1) -> NSTextField {
        let label = lines == 1 ? DashboardAboutLabel(labelWithString: text) : DashboardAboutLabel(wrappingLabelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .labelColor
        label.isSelectable = false
        label.maximumNumberOfLines = lines
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    init(name: String, nameWidth: CGFloat, value: NSView, controls: DashboardAdaptiveControlsStackView? = nil) {
        nameLabel = Self.label(name)
        valueView = value
        self.controls = controls
        line = NSStackView(views: [nameLabel, value])
        body = NSStackView(views: [line])
        super.init(frame: .zero)
        DashboardPageSearch.markSearchableRow(self)
        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.widthAnchor.constraint(equalToConstant: nameWidth).isActive = true
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line.alignment = .centerY
        line.spacing = 12
        body.orientation = .vertical
        body.alignment = .trailing
        body.spacing = 6
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            body.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            body.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
            body.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.widthAnchor.constraint(equalTo: body.widthAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        ])
        if let controls { line.addArrangedSubview(controls) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        arrangeControls()
        super.layout()
        let labels = (valueView as? NSStackView)?.arrangedSubviews ?? [valueView]
        for case let label as NSTextField in labels where label.maximumNumberOfLines > 1
            && label.bounds.width > 0 && label.preferredMaxLayoutWidth != label.bounds.width {
            label.preferredMaxLayoutWidth = label.bounds.width
            label.invalidateIntrinsicContentSize()
        }
    }

    func refreshControls() {
        controls?.invalidateLayoutAfterContentChange()
        arrangeControls()
        needsLayout = true
    }

    private func arrangeControls() {
        guard let controls, bounds.width > 0 else { return }
        let available = bounds.width - 32 - nameLabel.fittingSize.width - 12
        let controlsWidth = controls.arrangedSubviews.filter { !$0.isHidden }
            .map { $0.fittingSize.width }.reduce(0, +) + controls.spacing
        let goBelow = available < controlsWidth + 12 + 100
        if goBelow != (controls.superview === body) {
            controls.removeFromSuperview()
            (goBelow ? body : line).addArrangedSubview(controls)
        }
        controls.updateAvailableRowWidth(max(1, available))
    }
}

final class DashboardAboutStatusIndicator: NSView {
    private let spinner = NSProgressIndicator()
    private var optionsObserver: NSObjectProtocol?
    var kind: DashboardUpdatePresentation.StatusKind = .idle {
        didSet { updateIndicator() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        widthAnchor.constraint(equalToConstant: 12).isActive = true
        heightAnchor.constraint(equalToConstant: 12).isActive = true
        spinner.frame = NSRect(x: 0, y: 0, width: 12, height: 12)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityElement(false)
        addSubview(spinner)
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.needsDisplay = true }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateIndicator()
    }

    private func updateIndicator() {
        if kind == .busy, window != nil { spinner.startAnimation(nil) }
        else { spinner.stopAnimation(nil) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor
        switch kind {
        case .idle: color = .tertiaryLabelColor
        case .upToDate: color = .systemGreen
        case .updateAvailable: color = .systemOrange
        case .failed: color = .systemRed
        case .busy: return
        }
        let dot = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 8, height: 8))
        color.setFill()
        dot.fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.separatorColor.setStroke()
            dot.lineWidth = 1
            dot.stroke()
        }
    }
}

private final class DashboardAboutDescription: NSTextField {
    private let descriptionText: String

    init(_ text: String) {
        descriptionText = text
        super.init(frame: .zero)
        stringValue = text
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: 13)
        textColor = .secondaryLabelColor
        alignment = .center
        maximumNumberOfLines = 0
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        setAccessibilityLabel(text)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 0, newSize.width != preferredMaxLayoutWidth, let font else { return }
        preferredMaxLayoutWidth = newSize.width
        let width = NSAttributedString(string: descriptionText, attributes: [.font: font]).size().width
        if width > newSize.width,
           let comma = descriptionText.firstIndex(where: { $0 == "，" || $0 == "," }) {
            let split = descriptionText.index(after: comma)
            stringValue = String(descriptionText[..<split]) + "\n"
                + descriptionText[split...].trimmingCharacters(in: .whitespaces)
        } else {
            stringValue = descriptionText
        }
        invalidateIntrinsicContentSize()
    }
}

private final class DashboardAboutLabel: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

final class DashboardAboutLinkIconView: NSView {
    enum Icon {
        case github(NSImage?), releaseNotes, feedback, ccSwitch

        var image: NSImage? {
            let symbol: String
            switch self {
            case .github(let image): return image?.copy() as? NSImage
            case .releaseNotes: symbol = "doc.text"
            case .feedback: symbol = "exclamationmark.bubble"
            case .ccSwitch: symbol = "arrow.left.arrow.right"
            }
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        }

        func background(dark: Bool) -> NSColor {
            let components: (CGFloat, CGFloat, CGFloat)
            switch self {
            case .github: components = dark ? (90, 94, 102) : (58, 61, 66)
            case .releaseNotes: components = (10, 132, 255)
            case .feedback: components = (249, 123, 28)
            case .ccSwitch: components = (53, 173, 179)
            }
            return NSColor(srgbRed: components.0 / 255, green: components.1 / 255, blue: components.2 / 255, alpha: 1)
        }
    }

    private let icon: Icon
    private let face = CALayer()
    private let sheen = CAGradientLayer()
    private let topHighlight = CALayer()
    private var optionsObserver: NSObjectProtocol?

    init(_ icon: Icon) {
        self.icon = icon
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(false)
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        face.cornerRadius = 7
        face.cornerCurve = .continuous
        face.masksToBounds = true
        sheen.colors = [NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        sheen.locations = [0, 0.6]
        topHighlight.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
        face.addSublayer(sheen)
        face.addSublayer(topHighlight)
        layer?.addSublayer(face)

        let artwork = NSImageView()
        artwork.image = icon.image
        artwork.image?.isTemplate = true
        artwork.contentTintColor = .white
        artwork.imageScaling = .scaleProportionallyUpOrDown
        artwork.setAccessibilityElement(false)
        artwork.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 15),
            artwork.heightAnchor.constraint(equalToConstant: 15),
            artwork.centerXAnchor.constraint(equalTo: centerXAnchor),
            artwork.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateAppearance() }
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.frame = bounds
        sheen.frame = face.bounds
        let topIsMinY = face.isGeometryFlipped
        sheen.startPoint = CGPoint(x: 0.5, y: topIsMinY ? 0 : 1)
        sheen.endPoint = CGPoint(x: 0.5, y: topIsMinY ? 1 : 0)
        topHighlight.frame = CGRect(x: 0, y: topIsMinY ? 0 : bounds.height - 0.5, width: bounds.width, height: 0.5)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 7, cornerHeight: 7, transform: nil)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAppearance()
    }

    private func updateAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let scale = window?.backingScaleFactor ?? 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            face.backgroundColor = icon.background(dark: dark).cgColor
            face.borderColor = NSColor.separatorColor.cgColor
        }
        face.borderWidth = increasedContrast ? 1 : 0
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = increasedContrast ? 0 : 0.18
        layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        layer?.shadowRadius = 1
        face.contentsScale = scale
        sheen.contentsScale = scale
        topHighlight.contentsScale = scale
        CATransaction.commit()
    }
}

@MainActor
protocol DashboardAboutHoverTarget: NSView {
    var hoverRect: NSRect { get }
    var isHoverEnabled: Bool { get }
    func applyHover(_ hovered: Bool)
}

class DashboardAboutHoverHost: NSStackView {
    private(set) var hoverController: DashboardAboutHoverController?
    private var hoverTrackingArea: NSTrackingArea?

    func installAboutHover() {
        let controller = DashboardAboutHoverController(host: self)
        hoverController = controller
        func registerButtons(in view: NSView) {
            if let button = view as? DashboardAboutActionButton, button.isHoverEnabled {
                button.hoverController = controller
                controller.register(button)
            }
            view.subviews.forEach(registerButtons)
        }
        registerButtons(in: self)
        controller.connect(to: window)
        updateTrackingAreas()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hoverController?.connect(to: window)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard let hoverController else { return }
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let tracking = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeInActiveApp, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
            owner: self, userInfo: nil
        )
        addTrackingArea(tracking)
        hoverTrackingArea = tracking
        hoverController.refresh()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hoverController?.refresh()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverController?.refresh()
    }

    override func mouseMoved(with event: NSEvent) {
        if let hoverController { hoverController.refresh() } else { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        hoverController?.refresh()
        super.cursorUpdate(with: event)
    }

    override func layout() {
        super.layout()
        hoverController?.refreshAfterLayout()
    }
}

@MainActor
final class DashboardAboutHoverController {
    private struct WeakTarget {
        weak var view: (any DashboardAboutHoverTarget)?
    }

    private weak var host: NSView?
    private var targets: [WeakTarget] = []
    private var observers: [NSObjectProtocol] = []
    private var isLiveScrolling = false
    private var scrollIdleWork: DispatchWorkItem?
    private var lastClipOrigin: NSPoint?
    private var isResizing = false
    private var sheetIsOpening = false
    private var isRefreshing = false
    private weak var pressedTarget: (any DashboardAboutHoverTarget)?
    private(set) weak var hoveredTarget: (any DashboardAboutHoverTarget)?
    var pointerLocationForTesting: NSPoint?
    var appIsActiveForTesting: Bool?

    init(host: NSView) { self.host = host }

    deinit {
        scrollIdleWork?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func register(_ target: any DashboardAboutHoverTarget) {
        targets.append(WeakTarget(view: target))
    }

    func connect(to window: NSWindow?) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        scrollIdleWork?.cancel()
        scrollIdleWork = nil
        lastClipOrigin = nil
        isLiveScrolling = false
        isResizing = false
        sheetIsOpening = false
        pressedTarget = nil
        guard let window else {
            setTarget(nil)
            return
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observe(name, window) { $0.refresh() }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observe(name, NSApp) { $0.refresh() }
        }
        observe(NSWindow.willBeginSheetNotification, window) {
            $0.sheetIsOpening = true
            $0.refresh()
        }
        observe(NSWindow.didEndSheetNotification, window) {
            $0.sheetIsOpening = false
            $0.refresh()
        }
        observe(NSWindow.willStartLiveResizeNotification, window) {
            $0.isResizing = true
            $0.refresh()
        }
        observe(NSWindow.didEndLiveResizeNotification, window) {
            $0.isResizing = false
            $0.refresh()
        }
        if let scroll = host?.enclosingScrollView {
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            lastClipOrigin = clip.bounds.origin
            observe(NSView.boundsDidChangeNotification, clip) { [weak clip] controller in
                guard let origin = clip?.bounds.origin, origin != controller.lastClipOrigin else { return }
                controller.lastClipOrigin = origin
                controller.waitForScrollIdle()
            }
            observe(NSScrollView.willStartLiveScrollNotification, scroll) {
                $0.isLiveScrolling = true
                $0.refresh()
            }
            observe(NSScrollView.didEndLiveScrollNotification, scroll) {
                $0.isLiveScrolling = false
                $0.waitForScrollIdle()
            }
        }
        refresh()
    }

    private func observe(_ name: Notification.Name, _ object: AnyObject, action: @escaping (DashboardAboutHoverController) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            guard let self else { return }
            action(self)
        })
    }

    private func waitForScrollIdle() {
        scrollIdleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scrollIdleWork = nil
            self?.refresh()
        }
        scrollIdleWork = work
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func beginPress(on target: any DashboardAboutHoverTarget) {
        pressedTarget = target
        refresh()
    }

    func endPress(on target: any DashboardAboutHoverTarget) {
        if pressedTarget === target { pressedTarget = nil }
        refresh()
    }

    func refreshAfterLayout() {
        guard let host, let window = host.window else { return }
        let point = pointerLocationForTesting ?? window.mouseLocationOutsideOfEventStream
        if hoveredTarget != nil || host.visibleRect.contains(host.convert(point, from: nil)) { refresh() }
    }

    func refresh() {
        // Updating an attributed link can invalidate layout during a target change.
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard let host, let window = host.window, window.isKeyWindow,
              appIsActiveForTesting ?? NSApp.isActive,
              window.attachedSheet == nil, !sheetIsOpening,
              !window.inLiveResize, !isResizing, !isLiveScrolling, scrollIdleWork == nil,
              NSEvent.pressedMouseButtons == 0 || pressedTarget != nil || pointerLocationForTesting != nil,
              let content = window.contentView else {
            setTarget(nil)
            return
        }
        let point = pointerLocationForTesting ?? window.mouseLocationOutsideOfEventStream
        let contentPoint = content.superview?.convert(point, from: nil) ?? point
        guard let hit = content.hitTest(contentPoint), hit === host || hit.isDescendant(of: host) else {
            setTarget(nil)
            return
        }
        let target = targets.lazy.compactMap(\.view).first { target in
            target.isHoverEnabled && !target.isHiddenOrHasHiddenAncestor
                && (self.pressedTarget == nil || self.pressedTarget === target)
                && target.hoverRect.intersection(target.visibleRect).contains(target.convert(point, from: nil))
        }
        setTarget(target)
    }

    private func setTarget(_ target: (any DashboardAboutHoverTarget)?) {
        guard hoveredTarget !== target else { return }
        let previous = hoveredTarget
        hoveredTarget = target
        previous?.applyHover(false)
        target?.applyHover(true)
    }
}

class DashboardAboutActionButton: NSButton, DashboardAboutHoverTarget {
    var onActivate: () -> Void
    var highlightsRow = false { didSet { wantsLayer = highlightsRow } }
    var capsuleStyle = false
    var onHover: ((Bool) -> Void)?
    var onPress: (() -> Void)?
    private var linkFont: NSFont?
    private var mutedLink = false
    private var linkTitle: String?
    weak var hoverController: DashboardAboutHoverController?
    private(set) var pressed = false

    var isHoverEnabled: Bool { isEnabled && (linkTitle != nil || onHover != nil) }

    var hoverRect: NSRect {
        guard linkTitle != nil, !highlightsRow else { return bounds }
        let size = attributedTitle.size()
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2 - 2,
                      width: size.width, height: size.height + 4).intersection(bounds)
    }

    private var isPointerOver: Bool { hoverController?.hoveredTarget === self }

    init(title: String, action: @escaping () -> Void) {
        onActivate = action
        super.init(frame: .zero)
        self.title = title
        setButtonType(.momentaryPushIn)
        target = self
        self.action = #selector(activate)
        focusRingType = .default
    }

    required init?(coder: NSCoder) { nil }

    static func link(
        _ title: String, font: NSFont, muted: Bool = false,
        accessibilityTitle: String? = nil, help: String? = nil, arrow: Bool = false,
        action: @escaping () -> Void
    ) -> DashboardAboutActionButton {
        let button = DashboardAboutActionButton(title: title, action: action)
        button.linkTitle = title + (arrow ? " ↗" : "")
        button.linkFont = font
        button.mutedLink = muted
        button.font = font
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.setAccessibilityRole(.link)
        button.setAccessibilityLabel(accessibilityTitle ?? title)
        button.setAccessibilityHelp(help)
        button.toolTip = help
        button.updateLinkAppearance()
        return button
    }

    @objc func activate() {
        onActivate()
        hoverController?.refresh()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isHoverEnabled { addCursorRect(hoverRect, cursor: .pointingHand) }
    }

    override func mouseDown(with event: NSEvent) {
        let alreadyFocused = window?.firstResponder === self
        if capsuleStyle { refusesFirstResponder = true }
        if highlightsRow || capsuleStyle {
            pressed = true
            hoverController?.beginPress(on: self)
            updateLinkAppearance()
            onPress?()
        }
        defer {
            if capsuleStyle {
                refusesFirstResponder = false
                if !alreadyFocused, window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
            if pressed {
                pressed = false
                updateLinkAppearance()
                onPress?()
            }
            hoverController?.endPress(on: self)
        }
        super.mouseDown(with: event)
    }

    func applyHover(_ hovered: Bool) {
        updateLinkAppearance()
        onHover?(hovered)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLinkAppearance()
    }

    private func updateLinkAppearance() {
        guard let linkTitle, let linkFont else { return }
        if highlightsRow {
            guard let row = superview, let card = row.superview as? SettingsSectionCardView else {
                layer?.backgroundColor = nil
                return
            }
            let rows = card.arrangedSubviews.filter { $0 is SettingsRowView && !$0.isHidden }
            let first = row === rows.first
            let last = row === rows.last
            let flipped = layer?.isGeometryFlipped == true
            var corners: CACornerMask = []
            if flipped ? first : last { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
            if flipped ? last : first { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
            layer?.cornerRadius = corners.isEmpty ? 0 : SettingsSectionView.cornerRadius
            layer?.maskedCorners = corners
            layer?.cornerCurve = card.layer?.cornerCurve ?? .circular
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let opacity: CGFloat = pressed ? (dark ? 0.12 : 0.10) : (dark ? 0.07 : 0.05)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = isPointerOver || pressed ? NSColor.labelColor.withAlphaComponent(opacity).cgColor : nil
            }
            CATransaction.commit()
        } else {
            attributedTitle = NSAttributedString(string: linkTitle, attributes: [
                .font: linkFont,
                .foregroundColor: isPointerOver
                    ? (mutedLink ? NSColor.secondaryLabelColor : .labelColor)
                    : (mutedLink ? NSColor.tertiaryLabelColor : .secondaryLabelColor),
                .underlineStyle: isPointerOver ? NSUnderlineStyle.single.rawValue : 0
            ])
        }
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func draw(_ dirtyRect: NSRect) {
        guard capsuleStyle else { return super.draw(dirtyRect) }
        let title = attributedTitle
        let size = title.size()
        title.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        if capsuleStyle { return NSSize(width: size.width + 20, height: size.height) }
        if mutedLink { return NSSize(width: ceil(attributedTitle.size().width), height: size.height) }
        return size
    }

    override var alignmentRectInsets: NSEdgeInsets {
        guard mutedLink else { return super.alignmentRectInsets }
        var insets = super.alignmentRectInsets
        insets.left = 0
        insets.right = 0
        return insets
    }

    override var focusRingMaskBounds: NSRect { highlightsRow ? bounds.insetBy(dx: 2, dy: 2) : bounds }

    override func drawFocusRingMask() {
        if capsuleStyle {
            NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
        } else if highlightsRow {
            NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 5, yRadius: 5).fill()
        } else {
            super.drawFocusRingMask()
        }
    }

    override func keyDown(with event: NSEvent) {
        if accessibilityRole() == .link, event.charactersIgnoringModifiers == "\r" {
            performClick(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class DashboardAboutCapsule: NSView {
    let button: DashboardAboutActionButton
    private let tint: NSColor?
    private var optionsObserver: NSObjectProtocol?

    init(title: String, color: NSColor? = nil, destination: URL? = nil,
         openURL: ((URL) -> Bool)? = nil) {
        tint = color
        button = DashboardAboutActionButton(title: title + (destination == nil ? "" : " ↗")) {
            if let destination { _ = openURL?(destination) }
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        let value: NSView
        if destination != nil {
            button.isBordered = false
            button.capsuleStyle = true
            button.setAccessibilityRole(.link)
            button.setAccessibilityLabel(title)
            button.onHover = { [weak self] _ in self?.applyColors() }
            button.onPress = { [weak self] in self?.applyColors() }
            value = button
        } else {
            let label = NSTextField(labelWithString: title)
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            label.textColor = tint == nil ? .labelColor : .white
            value = label
        }
        value.translatesAutoresizingMaskIntoConstraints = false
        addSubview(value)
        let padding: CGFloat = destination == nil ? 10 : 0
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            value.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            value.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding)
        ])
        if destination != nil {
            value.topAnchor.constraint(equalTo: topAnchor).isActive = true
            value.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        } else {
            value.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.applyColors() }
        applyColors()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let background = tint ?? SettingsSectionCardView.fillColor(in: effectiveAppearance)
            let shade: CGFloat = button.pressed ? 0.16 : (button.hoverController?.hoveredTarget === button ? 0.08 : 0)
            layer?.backgroundColor = (shade == 0 ? background : background.shadow(withLevel: shade) ?? background).cgColor
            layer?.borderWidth = contrast || tint == nil ? 1 : 0
            layer?.borderColor = NSColor.separatorColor.cgColor
            if button.superview != nil {
                button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.white
                ])
            }
        }
    }
}

// AppKit delivers drag-out/drag-back tracking highlights through the cell.
private final class DashboardAboutIconCell: NSButtonCell {
    override func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView) {
        super.highlight(flag, withFrame: cellFrame, in: controlView)
        (controlView as? DashboardAboutIconButton)?.trackHighlight(flag)
    }
}

final class DashboardAboutIconButton: DashboardAboutActionButton {
    override class var cellClass: AnyClass? {
        get { DashboardAboutIconCell.self }
        set {}
    }

    weak var icon: DashboardAboutIconView?
    private var isTrackingMouse = false

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        beginMouseTracking()
        defer { endMouseTracking() }
        super.mouseDown(with: event)
    }

    func beginMouseTracking() {
        isTrackingMouse = true
        icon?.beginMousePress()
        hoverController?.beginPress(on: self)
        highlight(true)
    }

    func endMouseTracking() {
        highlight(false)
        isTrackingMouse = false
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        trackHighlight(flag)
    }

    fileprivate func trackHighlight(_ flag: Bool) {
        if isTrackingMouse { icon?.setPressed(flag) }
    }

    override func activate() {
        if isTrackingMouse { icon?.releaseMousePress() }
        else { icon?.activateFromKeyboard() }
        super.activate()
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case " ", "\r", "\u{3}":
            if isEnabled, !event.isARepeat { activate() }
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        icon?.activateFromAccessibility()
        return true
    }
}

private final class DashboardAboutSpinCompletion: NSObject, CAAnimationDelegate {
    let onStop: (Bool) -> Void

    init(onStop: @escaping (Bool) -> Void) { self.onStop = onStop }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { onStop(flag) }
}

final class DashboardAboutIconView: NSView {
    private let image = BalanceBarAppIcon.image()
    private let hapticPerformer: NSHapticFeedbackPerformer
    private let reduceMotion: () -> Bool
    let spinLayer = CALayer()
    let pressShade = CALayer()
    private let shadeMask = CALayer()
    private var optionsObserver: NSObjectProtocol?
    private var isHovering = false
    private var isPressed = false
    private var didSendPressFeedback = false
    private var spinGeneration = 0
    private var keyboardRelease: DispatchWorkItem?

    init(hapticPerformer: NSHapticFeedbackPerformer = NSHapticFeedbackManager.defaultPerformer,
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.hapticPerformer = hapticPerformer
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        wantsLayer = true
        spinLayer.contentsGravity = .resizeAspect
        shadeMask.contentsGravity = .resizeAspect
        pressShade.mask = shadeMask
        pressShade.backgroundColor = NSColor.black.cgColor
        pressShade.opacity = 0
        spinLayer.addSublayer(pressShade)
        layer?.addSublayer(spinLayer)
        updateArtwork()

        let button = DashboardAboutIconButton(title: "", action: {})
        button.icon = self
        button.identifier = .init("about.appIcon")
        button.isBordered = false
        button.setAccessibilityLabel("BalanceBar")
        button.onHover = { [weak self] hovering in self?.updateHover(hovering) }
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 140),
            heightAnchor.constraint(equalToConstant: 140),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateMotionPreference() }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        keyboardRelease?.cancel()
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        spinLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        spinLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        pressShade.frame = spinLayer.bounds
        shadeMask.frame = pressShade.bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelInteraction() }
        updateArtwork()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateArtwork()
    }

    private func updateArtwork() {
        let scale = window?.backingScaleFactor ?? 1
        var rect = CGRect(x: 0, y: 0, width: 140 * scale, height: 140 * scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinLayer.contentsScale = scale
        spinLayer.contents = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        shadeMask.contentsScale = scale
        shadeMask.contents = spinLayer.contents
        CATransaction.commit()
    }

    private var restingScale: Double { isHovering ? 1.04 : 1 }

    private func updateHover(_ hovering: Bool) {
        isHovering = hovering
        guard !isPressed, keyboardRelease == nil else { return }
        animateScale(to: restingScale, duration: 0.35, spring: .hover)
    }

    func beginMousePress() {
        cancelKeyboardPress()
        didSendPressFeedback = false
    }

    func setPressed(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        if pressed, !didSendPressFeedback {
            didSendPressFeedback = true
            hapticPerformer.perform(.generic, performanceTime: .now)
        }
        animateScale(to: pressed ? 0.94 : restingScale, duration: pressed ? 0.12 : 0.15)
        animateShade(to: pressed ? 0.08 : 0, duration: pressed ? 0.12 : 0.15)
    }

    func releaseMousePress() {
        release(landingFeedback: true)
    }

    func activateFromKeyboard() {
        guard !isPressed else { return }
        cancelKeyboardPress()
        if reduceMotion() { return }
        animateScale(to: 0.94, duration: 0.08)
        animateShade(to: 0.08, duration: 0.08)
        let work = DispatchWorkItem { [weak self] in
            self?.keyboardRelease = nil
            self?.release(landingFeedback: false)
        }
        keyboardRelease = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func activateFromAccessibility() {
        if keyboardRelease != nil {
            cancelKeyboardPress()
            animateScale(to: restingScale, duration: 0.1)
            animateShade(to: 0, duration: 0.1)
        }
        spin()
    }

    private func release(landingFeedback: Bool) {
        isPressed = false
        animateScale(to: restingScale, duration: 0, spring: .release)
        animateShade(to: 0, duration: 0.1)
        spin(landingFeedback: landingFeedback)
    }

    private func cancelKeyboardPress() {
        keyboardRelease?.cancel()
        keyboardRelease = nil
    }

    private func cancelSpin() {
        spinGeneration += 1
        spinLayer.removeAnimation(forKey: "spin")
    }

    private func cancelInteraction() {
        cancelKeyboardPress()
        cancelSpin()
        isPressed = false
        isHovering = false
        animateScale(to: 1, duration: 0)
        animateShade(to: 0, duration: 0)
    }

    func updateMotionPreference() {
        if reduceMotion() {
            cancelKeyboardPress()
            cancelSpin()
        }
        animateScale(to: isPressed ? 0.94 : restingScale, duration: 0)
        animateShade(to: isPressed ? 0.08 : 0, duration: 0)
    }

    private enum SpringStyle { case hover, release }

    private func animateScale(to target: Double, duration: CFTimeInterval, spring: SpringStyle? = nil) {
        let keyPath = "transform.scale"
        let previous = (spinLayer.presentation() ?? spinLayer).value(forKeyPath: keyPath)
        let reduced = reduceMotion()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinLayer.setValue(reduced ? 1 : target, forKeyPath: keyPath)
        CATransaction.commit()
        spinLayer.removeAnimation(forKey: "press")
        guard !reduced, duration > 0 || spring != nil else { return }
        let animation: CABasicAnimation
        if let spring {
            let bounce = CASpringAnimation(keyPath: keyPath)
            if spring == .release {
                // Keep the visible overshoot near 2%, with the spring settling within 0.45 s.
                bounce.mass = 1
                bounce.stiffness = 1680
                bounce.damping = 38
                bounce.duration = bounce.settlingDuration
            } else {
                bounce.damping = 14
                bounce.duration = duration
            }
            animation = bounce
        } else {
            animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = previous
        animation.toValue = target
        spinLayer.add(animation, forKey: "press")
    }

    private func animateShade(to opacity: Float, duration: CFTimeInterval) {
        let start = (pressShade.presentation() ?? pressShade).opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressShade.opacity = opacity
        CATransaction.commit()
        pressShade.removeAnimation(forKey: "press")
        guard !reduceMotion(), duration > 0 else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = start
        animation.toValue = opacity
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pressShade.add(animation, forKey: "press")
    }

    func spin(reduceMotion: Bool? = nil, landingFeedback: Bool = false) {
        guard !(reduceMotion ?? self.reduceMotion()) else { return }
        let start = spinLayer.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double ?? 0
        let fullTurn = 2 * Double.pi
        let finish = (start / fullTurn).rounded() * fullTurn - fullTurn
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = [start, finish - 0.012 * fullTurn, finish + 0.004 * fullTurn, finish]
        animation.keyTimes = [0, 0.80, 0.92, 1]
        animation.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut),
                                     CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        animation.duration = 0.9
        spinGeneration += 1
        let generation = spinGeneration
        if landingFeedback {
            animation.delegate = DashboardAboutSpinCompletion { [weak self] finished in
                guard let self, finished, generation == spinGeneration, window?.isVisible == true, !self.reduceMotion() else { return }
                spinGeneration += 1
                hapticPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        spinLayer.add(animation, forKey: "spin")
    }

}

private final class DashboardAboutHaloView: NSView {
    private let glow = CAGradientLayer()
    private let falloff = CAGradientLayer()
    private var windowObservers: [NSObjectProtocol] = []
    private var optionsObserver: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(false)
        glow.startPoint = CGPoint(x: 0.20, y: 0.5)
        glow.endPoint = CGPoint(x: 0.80, y: 0.5)
        falloff.type = .radial
        falloff.startPoint = CGPoint(x: 0.5, y: 0.5)
        falloff.endPoint = CGPoint(x: 1, y: 1)
        falloff.locations = [0, 0.30, 0.64, 1]
        falloff.colors = [1.0, 0.85, 0.32, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        glow.mask = falloff
        layer?.addSublayer(glow)
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.applyAppearance() }
        applyAppearance()
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    deinit {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.bounds = CGRect(origin: .zero, size: bounds.size)
        glow.position = CGPoint(x: bounds.midX, y: bounds.midY)
        falloff.frame = glow.bounds
        CATransaction.commit()
        syncAnimation()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.5 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.colors = [
            NSColor(srgbRed: 31 / 255, green: 181 / 255, blue: 176 / 255, alpha: (dark ? 0.26 : 0.38) * opacity).cgColor,
            NSColor(srgbRed: 245 / 255, green: 137 / 255, blue: 31 / 255, alpha: (dark ? 0.22 : 0.34) * opacity).cgColor
        ]
        CATransaction.commit()
        syncAnimation()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        if let window {
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
                windowObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.syncAnimation()
                })
            }
            if let clipView = enclosingScrollView?.contentView {
                clipView.postsBoundsChangedNotifications = true
                windowObservers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                    self?.syncAnimation()
                })
            }
        }
        syncAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncAnimation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncAnimation()
    }

    private func syncAnimation() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window, window.isKeyWindow, window.occlusionState.contains(.visible),
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else {
            glow.removeAnimation(forKey: "drift")
            return
        }
        guard glow.animation(forKey: "drift") == nil else { return }
        let drift = CABasicAnimation(keyPath: "transform")
        drift.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        drift.toValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(9, 6, 0), 1.08, 1.08, 1))
        drift.duration = 10
        drift.autoreverses = true
        drift.repeatCount = .infinity
        drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(drift, forKey: "drift")
    }
}
