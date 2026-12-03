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
            return environmentDescription(
                osVersion: DashboardPlatformCapabilities.systemVersionDescription(os),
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
            searchID: .keyDashboardAboutPageLinks,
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
        status.revealSearchablePrefixLength = 0
        status.identifier = .init("about.updateSubtitle")
        let updateValue = NSStackView(views: [indicator, status])
        updateValue.alignment = .centerY
        updateValue.spacing = 8
        let updateRow = DashboardAboutKeyValueRow(name: names[0], nameWidth: nameWidth, value: updateValue, controls: controls)
        self.updateRow = updateRow
        updateRow.searchable(as: .keyDashboardAboutPageSoftwareUpdate)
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
        buildRow.searchable(as: .keyDashboardAboutPageBuild)
        buildRow.identifier = .init("about.build")
        let system = DashboardAboutKeyValueRow.label(BuildVersion.environmentDescription, lines: 2)
        system.identifier = .init("about.environment")
        let systemRow = DashboardAboutKeyValueRow(name: names[2], nameWidth: nameWidth, value: system)
        systemRow.searchable(as: .keyDashboardAboutPageSystem)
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
            searchID: .keyDashboardAboutPageVersionAndUpdate,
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
        let capsules = NSStackView(views: [
            DashboardAboutCapsule(title: version.number).searchable(as: .keyDashboardAboutPageVersionValue)
        ])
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
        row.searchable(as: "about.link.\(identifier)")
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
        license.searchable(as: .keyDashboardAboutPageLicense)
        license.onActivate = { [weak license] in
            guard let parent = license?.window else { return }
            let license = Self.licenseContent(in: bundle)
            Self.presentSheet(
                parent: parent, title: tr(.keyDashboardAboutPageLicense),
                text: license.text, monospaced: true, referenceURL: license.referenceURL, openURL: openURL
            )
        }
        let credits = DashboardAboutActionButton.link(tr(.keyDashboardAboutPageAcknowledgments), font: font, muted: !forSearch) {}
        credits.searchable(as: .keyDashboardAboutPageAcknowledgments)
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
