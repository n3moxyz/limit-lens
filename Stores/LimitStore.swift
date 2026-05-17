import AppKit
import Foundation

@MainActor
final class LimitStore: ObservableObject {
    @Published var codex = ProviderSnapshot.loading(.codex)
    @Published var claude = ProviderSnapshot.loading(.claude)
    @Published var selectedProvider: ProviderKind = .codex
    @Published var isRefreshing = false
    @Published var isDemoMode: Bool
    @Published var notificationPreferences: LimitNotificationPreferences {
        didSet {
            notificationPreferences.save()
        }
    }
    @Published var codexSetupStatus = CodexSetupStatus.checking
    @Published var codexSetupMessage: String?
    @Published var claudeSetupStatus = ClaudeSetupStatus.checking
    @Published var isInstallingClaudeBridge = false
    @Published var claudeSetupMessage: String?
    @Published var notificationStatusMessage: String?
    @Published var showsNotificationSettingsAction = false

    private let codexService = CodexLimitService()
    private let claudeService = ClaudeLimitService()
    private let demoService = DemoLimitService()
    private let routeEvaluator = SuggestedRouteEvaluator()
    private let resetNotificationService = ResetNotificationService()
    let launchAtLogin = LaunchAtLogin()
    private var usagePoller: UsagePoller?
    private var demoScenario: DemoLimitScenario = .scarce

    init() {
        let requestedDemoMode = ProcessInfo.processInfo.arguments.contains("--demo")
            || ProcessInfo.processInfo.environment["LIMIT_LENS_DEMO_MODE"] == "1"

        isDemoMode = requestedDemoMode
        notificationPreferences = LimitNotificationPreferences.load()
    }

    var selectedSnapshot: ProviderSnapshot {
        switch selectedProvider {
        case .codex: codex
        case .claude: claude
        }
    }

    var suggestedRoute: SuggestedRoute {
        routeEvaluator.evaluate(codex: codex, claude: claude)
    }

    var menuBarTitle: String {
        let codexPart: String
        if let used = codex.buckets.first(where: { $0.id == "codex" })?.windows.first?.usedPercent {
            codexPart = "Cdx \(Int(used.rounded()))%"
        } else {
            codexPart = "Cdx --"
        }

        let claudeWindows = claude.buckets.flatMap(\.windows)
        let claudeWindow = claudeWindows.first { $0.label.contains("Weekly all-model") }
            ?? claudeWindows.first { $0.label.contains("5-hour") }
        let claudePart: String
        if let used = claudeWindow?.usedPercent {
            claudePart = "Cl \(Int(used.rounded()))%"
        } else {
            claudePart = claude.state.isUsable ? "Cl live" : "Cl --"
        }

        return "\(codexPart)  \(claudePart)"
    }

    func start() {
        guard usagePoller == nil else { return }

        let poller = UsagePoller { [weak self] in
            await self?.performRefresh() ?? false
        }
        usagePoller = poller

        Task { await poller.start() }
    }

    func setPollingActive(_ active: Bool) {
        guard let usagePoller else { return }
        Task { await usagePoller.setActive(active) }
    }

    func setDemoMode(_ enabled: Bool) {
        guard isDemoMode != enabled else { return }

        isDemoMode = enabled
        demoScenario = .scarce

        Task {
            await refreshNow()
        }
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        updateNotificationPreferences { preferences in
            preferences.isEnabled = enabled
        }
    }

    func setUsageThresholdNotificationsEnabled(_ enabled: Bool) {
        updateNotificationPreferences { preferences in
            preferences.usageThresholdEnabled = enabled
        }
    }

    func setUsageThresholdPercent(_ percent: Int) {
        updateNotificationPreferences { preferences in
            preferences.usageThresholdPercent = percent
        }
    }

    func setResetWarningNotificationsEnabled(_ enabled: Bool) {
        updateNotificationPreferences { preferences in
            preferences.resetWarningEnabled = enabled
        }
    }

    func setResetWarningLeadHours(_ hours: Int) {
        updateNotificationPreferences { preferences in
            preferences.resetWarningLeadHours = hours
        }
    }

    func setResetWarningWindow(_ window: ResetWarningWindow, enabled: Bool) {
        updateNotificationPreferences { preferences in
            if enabled {
                preferences.resetWarningWindows.insert(window)
            } else {
                preferences.resetWarningWindows.remove(window)
            }
        }
    }

    func simulateDemoLimitPressure() {
        guard isDemoMode else { return }

        demoScenario = .limited
        applyDemoSnapshots(now: Date())
        notificationStatusMessage = "Queuing demo notification..."
        showsNotificationSettingsAction = false

        Task {
            let result = await resetNotificationService.deliverDemoLimitPressure()
            notificationStatusMessage = result.statusMessage
            showsNotificationSettingsAction = result.needsSettingsAction
            await syncResetNotifications()
        }
    }

    func simulateDemoResetAvailable() {
        guard isDemoMode else { return }

        demoScenario = .available
        applyDemoSnapshots(now: Date())
        notificationStatusMessage = "Queuing demo notification..."
        showsNotificationSettingsAction = false

        Task {
            let result = await resetNotificationService.deliverDemoResetAvailable()
            notificationStatusMessage = result.statusMessage
            showsNotificationSettingsAction = result.needsSettingsAction
            await syncResetNotifications()
        }
    }

    func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    func quitApplication() {
        NSApp.terminate(nil)
    }

    func openCodexLoginInTerminal() {
        openTerminalCommand(
            filename: "limit-lens-codex-login.command",
            command: "codex login",
            completionMessage: "Return to Limit Lens and click Refresh Codex Setup."
        )
    }

    func openClaudeLoginInTerminal() {
        openTerminalCommand(
            filename: "limit-lens-claude-login.command",
            command: "claude auth login",
            completionMessage: "Return to Limit Lens and click Refresh Claude Setup."
        )
    }

    func refreshCodexSetupStatus() async {
        if let status = codexSetupStatus(from: codex) {
            codexSetupStatus = status
            return
        }

        codexSetupStatus = await codexService.fetchSetupStatus()
    }

    func refreshClaudeSetupStatus() async {
        claudeSetupStatus = await claudeService.fetchSetupStatus()
    }

    func refreshSetupStatuses() async {
        async let claudeStatus = claudeService.fetchSetupStatus()

        if let status = codexSetupStatus(from: codex) {
            codexSetupStatus = status
        } else {
            codexSetupStatus = await codexService.fetchSetupStatus()
        }

        claudeSetupStatus = await claudeStatus
    }

    func installClaudeStatuslineBridge() async {
        guard !isInstallingClaudeBridge else { return }

        isInstallingClaudeBridge = true
        claudeSetupMessage = "Installing Claude statusline bridge..."
        defer { isInstallingClaudeBridge = false }

        do {
            try await claudeService.installStatuslineBridge()
            claudeSetupMessage = "Bridge installed. Send one Claude Code message, then refresh."
            await refreshClaudeSetupStatus()
            await refreshNow()
        } catch {
            claudeSetupMessage = "Bridge install failed: \(error.localizedDescription)"
            await refreshClaudeSetupStatus()
        }
    }

    private func openTerminalCommand(filename: String, command: String, completionMessage: String) {
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        let script = """
        #!/bin/zsh
        \(command)
        echo
        echo "\(completionMessage)"
        """

        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
            NSWorkspace.shared.open(scriptURL)
        } catch {
            codexSetupMessage = "Could not open login: \(error.localizedDescription)"
            claudeSetupMessage = "Could not open login: \(error.localizedDescription)"
        }
    }

    func refreshNow() async {
        guard let usagePoller else {
            _ = await performRefresh()
            return
        }

        await usagePoller.refreshNow()
    }

    private func performRefresh() async -> Bool {
        guard !isRefreshing else { return true }

        let demoMode = isDemoMode
        isRefreshing = true
        defer { isRefreshing = false }

        if demoMode {
            applyDemoSnapshots(now: Date())
            await syncResetNotifications()
            return true
        }

        async let codexSnapshot = codexService.fetchSnapshot()
        async let claudeSnapshot = claudeService.fetchSnapshot()

        let codexResult = mergedSnapshot(current: codex, candidate: await codexSnapshot)
        let claudeResult = mergedSnapshot(current: claude, candidate: await claudeSnapshot)

        codex = codexResult.snapshot
        claude = claudeResult.snapshot
        await syncResetNotifications()

        return codexResult.accepted || claudeResult.accepted
    }

    private func applyDemoSnapshots(now: Date) {
        codex = demoService.codexSnapshot(now: now, scenario: demoScenario)
        claude = demoService.claudeSnapshot(now: now, scenario: demoScenario)
    }

    private func syncResetNotifications() async {
        await resetNotificationService.syncNotifications(
            codex: codex,
            claude: claude,
            preferences: notificationPreferences
        )
    }

    private func updateNotificationPreferences(
        _ update: (inout LimitNotificationPreferences) -> Void
    ) {
        var preferences = notificationPreferences
        update(&preferences)
        preferences = preferences.normalized()

        guard preferences != notificationPreferences else { return }

        notificationPreferences = preferences

        Task {
            await syncResetNotifications()
        }
    }

    private func codexSetupStatus(from snapshot: ProviderSnapshot) -> CodexSetupStatus? {
        guard snapshot.provider == .codex else {
            return nil
        }

        if snapshot.state.isUsable, !snapshot.buckets.isEmpty {
            return CodexSetupStatus(
                cliInstalled: true,
                signedIn: true,
                planType: snapshot.planType,
                bucketCount: snapshot.buckets.count,
                detail: nil
            )
        }

        return nil
    }

    private func mergedSnapshot(
        current: ProviderSnapshot,
        candidate: ProviderSnapshot
    ) -> (snapshot: ProviderSnapshot, accepted: Bool) {
        switch candidate.state {
        case .ready:
            return (candidate, true)
        case .loading:
            return (candidate, false)
        case .stale:
            return (candidate, candidate.hasUsableLimitData)
        case .unavailable, .failed:
            guard current.hasUsableLimitData else {
                return (candidate, false)
            }

            var stale = current
            let failure = candidate.state.message ?? candidate.headline
            stale.state = .stale(failure)
            stale.detail = "Showing last live data. Last refresh failed: \(failure)"
            stale.metrics = staleMetrics(current: current, candidate: candidate)
            return (stale, false)
        }
    }

    private func staleMetrics(current: ProviderSnapshot, candidate: ProviderSnapshot) -> [UsageMetric] {
        var metrics = current.metrics.filter { $0.id != "last-refresh-error" }
        metrics.insert(
            UsageMetric(
                id: "last-refresh-error",
                title: "Last refresh",
                value: candidate.state.label,
                detail: candidate.state.message ?? candidate.headline
            ),
            at: 0
        )
        return metrics
    }
}
